# Foundation (b): Linux + Windows CI Matrix

> **Scope:** Foundation item `(b)` — automated **Linux + Windows CI** (**PR F2**; prerequisite PR `#31` `ae640d7` and PR `#32` `cc357e8` are already landed on `master`).
>
> **Scope change note:** macOS CI, `macos-latest` runners, and macOS portability work are **deferred until Mac hardware is available** (see [00-foundation-overview.md](00-foundation-overview.md#5-deferred-until-mac-hardware)).

---

## 1. Current State in Source

### 1.1 Existing GitHub Workflows (`.github/workflows/`)
- Every workflow in `.github/workflows/` runs exclusively on `ubuntu-latest`:
  - `ci.yml:14`, `cross-platform.yml:14`, `release.yml:25`, `docs.yml`, `linux-matrix.yml`, `CompatHelper.yml`, `TagBot.yml`.
- `cross-platform.yml:13-34` currently duplicates a subset of `ci.yml` (`Pkg.test()`, `./run.sh trim`, `./run.sh gallery-trim`) on `ubuntu-latest`.
- Merged PR `#31` (`perf/o5-dedupe-full-suite`, `ae640d7`) converted `cross-platform.yml` to `workflow_dispatch`-only until Windows runners are enabled.
- Merged PR `#32` (`perf/o7-shard-ci`, `cc357e8`) added `STRATA_TEST_SHARD` partitioning in `test/runtests.jl` and `test/test_ci_sharding.jl`, sharding `ci.yml` into `unit-tests` (3 shards), `trim-matrix` (3 shards), `crap`, and `gauntlet` (and merged PR `#33` / O6, `377b162`, split `test_shm_example.jl` into shards; merged PR `#37` / O10, `cc25cb8`, parallelized Windows gauntlet jobs and ported gauntlet checks to Julia; merged PR `#34` / O9, `7e34fee`, added the `STRATA_TEST_JOBS` local multi-worker test runner; merged PR `#35` / O4, `fe5fde7`, current `origin/master`, added Windows deps/worker-sysimage caching).
- Windows is currently tested only via manual local runs of `scripts/windows_gauntlet.ps1` and `run.ps1`.

### 1.2 Concrete Windows CI Blockers Found in Source
1. **Hardcoded `julia +1.12` (`run.ps1:170-171, 190-191`, `scripts/setup_windows_deps.ps1:57`, `scripts/windows_gauntlet.ps1:42-54`):**
   - `run.ps1:24, 59` already supports `$env:STRATA_JULIA`, but `run.ps1:170-171` hardcodes `$jExe = "julia"; $jVer = "+1.12"` (used by `app` at `:190-191`), and `scripts/setup_windows_deps.ps1:57` + `scripts/windows_gauntlet.ps1:42-54` invoke `julia +1.12` directly.
   - On `windows-latest` with `julia-actions/setup-julia@v2`, `julia` is installed without `juliaup` `+1.12` shims, so `+1.12` fails immediately.
2. **Headless OpenGL 3.3 Core on `windows-latest` (`src/gl_backend.jl:742-767`, `test/test_app_shell.jl:107`, `run.ps1:250`):**
   - Hosted `windows-latest` runners have no hardware GPU (only Microsoft GDI Generic GL 1.1), so `gl_create_backend` fails without a software OpenGL 3.3+ ICD (Mesa3D `opengl32.dll` llvmpipe).

---

## 2. Proposed Design (Single PR `F2`)

Dropping macOS collapses the previous two-PR split into **one clean PR (`F2`, ~205k context tokens)** that touches **zero `src/` files**:

### 2.1 PowerShell `STRATA_JULIA` Unification & Optional Mesa3D Staging
1. **Unify Julia invocation across PowerShell scripts (`run.ps1`, `scripts/setup_windows_deps.ps1`, `scripts/windows_gauntlet.ps1`):**
   - Extract a shared `Resolve-JuliaCmd` helper that:
     1. Uses `$env:STRATA_JULIA` if set,
     2. Else uses `julia +1.12` if `juliaup` is available,
     3. Else falls back to plain `julia` (matching `julia-actions/setup-julia@v2` on `windows-latest`).
   - Route `run.ps1` (`app` and all subcommands), `scripts/setup_windows_deps.ps1:57`, and `scripts/windows_gauntlet.ps1:42-54` through `Resolve-JuliaCmd`.
2. **Optional `-WithMesa` in `scripts/setup_windows_deps.ps1`:**
   - Add `-WithMesa` (and `-MesaSha256`) to download a pinned Mesa3D `opengl32.dll` (llvmpipe) release into `build\win-deps` with mandatory SHA-256 verification before copying.
   - Keep default `setup_windows_deps.ps1` behavior unchanged for local Windows machines with real GPUs.

### 2.2 Enable `windows-latest` in `.github/workflows/cross-platform.yml`
Builds on landed PR `#31` (O5, `ae640d7`), PR `#32` (O7, `cc357e8`), PR `#37` (O10, `cc25cb8`), PR `#34` (O9, `7e34fee`), and PR `#35` (O4, `fe5fde7`, current `origin/master`):
- **Triggers:** `push` (`[master, main]`), `pull_request`, `workflow_dispatch`.
- **Runner:** `windows-latest` (x64) only — Linux stays in `ci.yml` with zero duplication.
- **Job 1 — `unit-tests` (`windows-latest` × 3 shards):**
  - `actions/cache` for `~/.julia` depot and `build\win-deps` (align `scripts/setup_windows_deps.ps1` with landed PR `#35` / O4 (`fe5fde7`): cache Windows deps and worker sysimage, and coordinate `scripts/windows_gauntlet.ps1` and its `test_o10_windows_gauntlet.jl` patch fixture with landed PR `#37` / O10: parallel Windows gauntlet with gauntlet checks ported to Julia).
  - Run `scripts/setup_windows_deps.ps1 -WithMesa`, prepend `build\win-deps` to `PATH`, and set `STRATA_LIBFREETYPE`.
  - Execute `STRATA_TEST_SHARD=${{ matrix.shard }}/3` via `Pkg.test()` (target ~10–14 min wall time per shard).
- **Job 2 — `app-and-trim` (`windows-latest`):**
  - Run `run.ps1 app` (golden + zero-alloc CPU) and `run.ps1 e2e-ui --cpu-only`.
  - Run `trim`, `gallery-trim`, and `shm-lab-trim` on every PR; run the full 9-app `windows_gauntlet.ps1` trim matrix on `master` push / `workflow_dispatch`.
  - **GL fallback policy:** If Mesa3D `opengl32.dll` fails on a runner, gate GL-only checks behind an explicit `STRATA_NO_GL=1` flag that emits visible `@test_skip` (never silent skips!).

---

## 3. Risks & Unknowns

| Risk / Unknown | Status | Notes |
|---|---|---|
| **Mesa3D `opengl32.dll` on `windows-latest`** | **Unverified** | Must verify `gl_create_backend` + 4× MSAA fallback (`src/gl_backend.jl:754-762`) on `windows-latest`. |
| **`juliac --trim=safe` on `windows-latest`** | **Unverified** | Proven on a local Windows machine; GitHub's hosted `windows-latest` compiler/linker environment must be verified on the first CI run. |
| **Runner wall time** | Low risk | Sharding `Pkg.test()` across 3 Windows runners + warm depot cache keeps each job well under the 30-minute timeout. |

---

## 4. Test Plan & Mutant Killers

1. **PowerShell & Staging Unit Tests (`test/test_run_ps1_julia_bin_path.jl`):**
   - Verify `Resolve-JuliaCmd` honors `$env:STRATA_JULIA` when set and falls back cleanly without `+1.12` when `juliaup` is absent.
   - Verify `setup_windows_deps.ps1 -WithMesa` rejects a mismatching SHA-256 checksum before staging `opengl32.dll`.
2. **Mutant Killers:**
   - `CO-M1`: `Resolve-JuliaCmd` ignores `$env:STRATA_JULIA` -> killed by assertion in `test_run_ps1_julia_bin_path.jl`.
   - `CO-M2`: `run.ps1` `app` subcommand still hardcodes `+1.12` -> killed by `Resolve-JuliaCmd` coverage test.
   - `CO-M3`: `setup_windows_deps.ps1` skips SHA-256 verification on `-WithMesa` -> killed by mismatching-hash failure test.
3. **Live Gate Verification:**
   - First `cross-platform.yml` run on `windows-latest` passes `unit-tests` (3/3 shards) and `app-and-trim` with zero silent skips.

---

## 5. Windows, `--trim=safe`, Core CRAP, and Docs/CHANGELOG Impact

- **Core CRAP:** `F2` touches **zero `src/` files** (`CORE_FILES` untouched -> Core `CRAP <= 30` is mathematically unchanged).
- **`--trim=safe`:** Zero `src/` changes; exercises `trim`, `gallery-trim`, and `shm-lab-trim` on `windows-latest`.
- **Docs:** Update `docs/src/windows_setup.md` to document `-WithMesa` for headless/VM Windows environments.
- **`CHANGELOG.md`:** **Do NOT touch `CHANGELOG.md`** (CI and build-script tooling changes are not user-facing).
