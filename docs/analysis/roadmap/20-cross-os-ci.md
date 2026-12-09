# Foundation (b): Linux + Windows CI Matrix

> **Scope:** Foundation item `(b)` — automated **Linux + Windows CI** (**PR F2**; prerequisite PR `#31` `ae640d7` and PR `#32` `cc357e8` are already landed on `master`).
>
> **Scope change note:** macOS CI, `macos-latest` runners, and macOS portability work are **deferred until Mac hardware is available** (see [00-foundation-overview.md](00-foundation-overview.md#5-deferred-until-mac-hardware)).

---

## 1. Baseline & What `F2` Delivers

### 1.1 Pre-`F2` Baseline vs. This Branch
- Prior to `F2`, every workflow in `.github/workflows/` (`ci.yml:14`, `cross-platform.yml:14`, `release.yml:25`, `docs.yml`, `linux-matrix.yml`, `CompatHelper.yml`, `TagBot.yml`) ran exclusively on `ubuntu-latest`.
- Merged PR `#31` (`perf/o5-dedupe-full-suite`, `ae640d7`) converted `cross-platform.yml` to `workflow_dispatch`-only on `ubuntu-latest` until Windows runners were enabled.
- Merged PR `#32` (`perf/o7-shard-ci`, `cc357e8`) added `STRATA_TEST_SHARD` partitioning in `test/runtests.jl` and `test/test_ci_sharding.jl`, sharding `ci.yml` into `unit-tests` (3 shards), `trim-matrix` (3 shards), `crap`, and `gauntlet` (and merged PR `#33` / O6, `377b162`, split `test_shm_example.jl` into shards; merged PR `#37` / O10, `cc25cb8`, parallelized Windows gauntlet jobs and ported gauntlet checks to Julia; merged PR `#34` / O9, `7e34fee`, added the `STRATA_TEST_JOBS` local multi-worker test runner; merged PR `#35` / O4, `fe5fde7`, added Windows deps/worker-sysimage caching).
- `F2` enables the informational `windows-latest` matrix in `.github/workflows/cross-platform.yml` (`windows-unit-tests` × 3 shards and `windows-app-and-trim`), leaving `ci.yml` untouched on `ubuntu-latest` and leaving local `scripts/windows_gauntlet.ps1` for real Windows machines.

### 1.2 Windows CI Blockers Resolved by `F2`
1. **Hardcoded `julia +1.12` (`run.ps1`, `scripts/setup_windows_deps.ps1`, `scripts/windows_gauntlet.ps1`):**
   - Previously, `run.ps1`, `scripts/setup_windows_deps.ps1`, and `scripts/windows_gauntlet.ps1` hardcoded `julia +1.12` outside `$env:STRATA_JULIA`, which fails on `windows-latest` with `julia-actions/setup-julia@v2` (no `juliaup` `+1.12` shim).
   - `F2` extracts `Resolve-JuliaCmd` in all three scripts (`$env:STRATA_JULIA` -> `julia +1.12` when `juliaup` exists -> plain `julia`).
2. **Headless OpenGL 3.3 Core on `windows-latest` (`src/gl_backend.jl:742-767`, `test/test_app_shell.jl:107`):**
   - Hosted `windows-latest` runners have only Microsoft GDI Generic GL 1.1 (`System32\opengl32.dll`), so `gl_create_backend` fails without a software OpenGL 3.3+ ICD.
   - `F2` adds `-WithMesa` to `scripts/setup_windows_deps.ps1` (staging SHA-256-pinned `mmozeiko/build-mesa` `26.3.1` `opengl32.dll`) and exports `SDL_OPENGL_LIBRARY` to its full absolute path in `GITHUB_ENV` so SDL loads the staged `llvmpipe` DLL instead of `System32\opengl32.dll`.

---

## 2. Proposed Design (Single PR `F2`)

Dropping macOS collapses the previous two-PR split into **one clean PR (`F2`, ~205k context tokens)** that touches **zero `src/` files**:

### 2.1 PowerShell `STRATA_JULIA` Unification & Optional Mesa3D Staging
1. **Unify Julia invocation in `run.ps1`, `scripts/setup_windows_deps.ps1`, and `scripts/windows_gauntlet.ps1`:**
   - Extract a shared `Resolve-JuliaCmd` helper that:
     1. Uses `$env:STRATA_JULIA` if set,
     2. Else uses `julia +1.12` if `juliaup` is available,
     3. Else falls back to plain `julia` (matching `julia-actions/setup-julia@v2` on `windows-latest`).
   - Route `run.ps1` (`Ensure-JuliaBinPath`, `Invoke-Julia`, and `app` subcommand), `scripts/setup_windows_deps.ps1:270`, and `scripts/windows_gauntlet.ps1` example suites through `Resolve-JuliaCmd`.
2. **Optional `-WithMesa` in `scripts/setup_windows_deps.ps1`:**
   - Add `-WithMesa`, `-MesaSha256`, `-MesaZipSha256`, and `-MesaZipUrl` to download a pinned Mesa3D `opengl32.dll` (llvmpipe, `mmozeiko/build-mesa` `26.3.1`) into `build\win-deps` with mandatory SHA-256 verification before copying.
   - Keep default `setup_windows_deps.ps1` behavior unchanged for local Windows machines with real GPUs.

### 2.2 Enable Informational `windows-latest` in `.github/workflows/cross-platform.yml`
Builds on prerequisite PR `#31` (O5, `ae640d7`, which converted `cross-platform.yml` to `workflow_dispatch`-only on `ubuntu-latest`), PR `#32` (O7, `cc357e8`, which sharded `ci.yml`), PR `#37` (O10, `cc25cb8`), PR `#34` (O9, `7e34fee`), and PR `#35` (O4, `fe5fde7`, current `origin/master`):
- **Triggers:** `push` (`[master, main]`), `pull_request`, `workflow_dispatch`.
- **Informational-only policy:** Both Windows jobs set `continue-on-error: true` and include `Informational` in their job names. GitHub Actions is **never** a merge gate (testing on real Windows machines is the gate), and `ci.yml` remains unchanged.
- **Runner:** `windows-latest` (x64) only — Linux stays in `ci.yml` with zero duplication.
- **Job 1 — `windows-unit-tests` (`windows-latest` × 3 shards, `continue-on-error: true`):**
  - `actions/cache` for `~/.julia` depot and `build\win-deps` (aligned with `O4` `fe5fde7`).
  - Run `scripts/setup_windows_deps.ps1 -WithMesa`, prepend `build\win-deps` to `GITHUB_PATH`, and set `STRATA_LIBFREETYPE` and `SDL_OPENGL_LIBRARY` (full path to `build\win-deps\opengl32.dll`) in `GITHUB_ENV`.
  - Execute `STRATA_TEST_SHARD=${{ matrix.shard }}/3` via `Pkg.test()`.
- **Job 2 — `windows-app-and-trim` (`windows-latest`, `continue-on-error: true`):**
  - Run `run.ps1 app` (golden + zero-alloc CPU), `run.ps1 visual-check --cpu-only`, and `run.ps1 e2e-ui --cpu-only`.
  - Branch on `github.event_name`: run `trim`, `gallery-trim`, and `shm-lab-trim` on `pull_request`; run all 9 trim targets (`trim`, `gallery-trim`, `rga-trim`, `vacuum-trim`, `vtools-trim`, `plife-trim`, `hmi-trim`, `studio-trim`, `shm-lab-trim`) on `push` (`master`/`main`) and `workflow_dispatch`.

---

## 3. Risks & Unknowns

| Risk / Unknown | Status | Notes |
|---|---|---|
| **Mesa3D `opengl32.dll` on `windows-latest`** | **Unverified** | Must verify `gl_create_backend` + 4× MSAA fallback (`src/gl_backend.jl:754-762`) on `windows-latest`. |
| **`juliac --trim=safe` on `windows-latest`** | **Unverified** | Proven on a local Windows machine; GitHub's hosted `windows-latest` compiler/linker environment must be verified on the first CI run. |
| **Runner wall time** | Low risk | Sharding `Pkg.test()` across 3 Windows runners + warm depot cache keeps each job well under the 30-minute timeout. |

---

## 4. Test Plan & Mutant Killers

1. **PowerShell Unit Tests (`test/test_run_ps1_julia_bin_path.jl`):**
   - Verify `Resolve-JuliaCmd` honors `$env:STRATA_JULIA` when set, uses `julia +1.12` when `juliaup` is available, and falls back cleanly without `+1.12` when `juliaup` is absent.
   - Verify `run.ps1` (`app` subcommand) and `scripts/setup_windows_deps.ps1` route through `Resolve-JuliaCmd` rather than hardcoding `julia +1.12`.
2. **Live Informational Check:**
   - First `cross-platform.yml` run on `windows-latest` exercises `windows-unit-tests` (3/3 shards) and `windows-app-and-trim` (CPU-only).

---

## 5. Windows, `--trim=safe`, Core CRAP, and Docs/CHANGELOG Impact

- **Core CRAP:** `F2` touches **zero `src/` files** (`CORE_FILES` untouched -> Core `CRAP <= 30` is mathematically unchanged).
- **`--trim=safe`:** Zero `src/` changes; exercises `trim`, `gallery-trim`, and `shm-lab-trim` on `pull_request`, and all 9 trim targets on `push` / `workflow_dispatch` on `windows-latest`.
- **Docs:** Update `docs/src/windows_setup.md`, `CONTRIBUTING.md`, and `docs/src/dev/contributing_with_agents.md` to document `-WithMesa` for headless/VM Windows environments and state plainly that `cross-platform.yml` is informational only (not a merge gate; real Windows machines are the gate).
- **`CHANGELOG.md`:** **Do NOT touch `CHANGELOG.md`** (CI and build-script tooling changes are not user-facing).
