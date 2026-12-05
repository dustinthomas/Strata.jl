# O4 Proposal: Zero Redundant `Strata` Precompile, Warm Depots, Cached `win-deps`, & Keyed Worker Sysimage

*Prepared 2026-12-04. Repo changes that apply cleanly to `origin/master` are implemented on branch `perf/o4-precompile-warm-depots`; `#26`-only changes are delivered here as a verified patch, and external test-environment helpers are kept outside the repo.*

---

## 1. Split Between `origin/master`, `#26`-Deferred, and External Test-Environment Parts

### Implemented on `origin/master` (`perf/o4-precompile-warm-depots`)
1. **`scripts/setup_windows_deps.ps1`:** Adds `-CacheDir` (default `$env:STRATA_WIN_DEPS_CACHE` or `%LOCALAPPDATA%\strata\win-deps-cache`) and `-NoCache`. Every cache root, explicit or default, gets a versioned `sdl2-2.30.11_ft-2.13.3` subdirectory with a `cache-manifest.txt` of SHA-256 hashes. `SDL2.dll` and `freetype.dll` are restored only when their contents match the manifest and the pinned SHA-256 (`-Sdl2Sha256`, `-FreetypeSha256`); DLLs already in `-DestDir` are cached only when their contents match the pins, and nothing is written to the cache until the `Libdl.dlopen` verification passes. The SDL2 release archive is checked against its SHA-256 (`-Sdl2ZipSha256`) and reused from `%TEMP%` when it matches; the extracted FreeType DLL is checked against its pin because the FreeType download is a generated tag archive. All paths use `-LiteralPath`.
2. **`scripts/sysimage_cache_key.jl` + `scripts/build_shm_worker_sysimage.jl`:** Adds a pure-Julia zero-dependency SHA-256 cache key (`compute_worker_sysimage_key`) over Julia `VERSION` and commit, `Sys.ARCH`, `Sys.KERNEL`, the CPU target and CPU name, the PackageCompiler version, the worker project's `Project.toml`, `Manifest.toml` and every file under its `src/`, and the build scripts (`build_shm_worker_sysimage.jl`, `sysimage_cache_key.jl`, `trim_build_helper.jl`). Adds `--cache-dir=`, `--worker-project=` (the project baked into the sysimage) and `--print-cache-key` flags (preserving `--check-only` for `test/test_m12_shm_v2.jl:390`). The build writes to a fresh path, and only a fresh, non-empty sysimage is installed and cached, so a skipped build (no PackageCompiler) never caches a stale file. Cache hits copy the prebuilt sysimage in `<1 s` instead of rebuilding (`607–1,537 s`, `9.5–12.6 GB` peak RSS).
3. **`test/test_o4_cache_scripts.jl`** (included by `test/runtests.jl`, so it runs with the normal suite on Linux and Windows): Lightweight unit tests for cache-key determinism/sensitivity, SHA-256 correctness (checked against fixed digests computed independently with Python `hashlib`) and the full key layout; `build_shm_worker_sysimage.jl` syntax plus its flag parsing, cache restore/save, stale-output and `--worker-project` behaviour, driven in a child Julia process with a stub `PackageCompiler` on `JULIA_LOAD_PATH` (no real build); and `setup_windows_deps.ps1` structure plus, wherever PowerShell is available (`pwsh`, and Windows PowerShell 5.1 on Windows), its cache restore/save, content checks, `-Force`, `-NoCache`, default cache locations, and dlopen-failure behaviour (stubbed `julia`, no network); without PowerShell those checks are recorded as visible skips. Child Julia processes use `Base.julia_cmd()`, and Julia snippets run from temporary `.jl` files with inputs passed via `ARGS`, never inline via `-e`, so Windows `julia` launchers that re-quote arguments cannot corrupt them.

### Deferred Because `#26` Is Unmerged
- `patches/test_shm_example_worker_src.jl.patch`: Updates lines `1138` and `1344` of `#26`'s `test/test_shm_example.jl` to honor `STRATA_SHM_WORKER_SRC` (matching lines `8`, `834`, `919`) so `N*`/`S*`/`Q04` worker-spawn mutants work against the fixed `--project=$R/work/base-run` tree. Cannot land on `master` until `#26` merges.

### External Test-Environment Helpers (Kept Outside the Repo)
These helpers belong to the external test environment, so they are kept outside the repo and are not part of this branch:
- A mutation-runner change that stages one `$R/work/base-run` tree and runs `examples/` mutants via `STRATA_SHM_WORKBENCH_SRC` / `STRATA_SHM_WORKER_SRC` against `--project=$R/work/base-run` (eliminating 121 redundant `Strata` precompiles).
- A 1-minute A/B benchmark for `--pkgimages=no` on a `src/` mutant (`#23`).
- A persistent `JULIA_DEPOT_PATH`, `STRATA_WIN_DEPS_CACHE`, and `STRATA_SYSIMAGE_CACHE` setup for a Windows test machine.

---

## 2. Estimated Impact (Labelled Estimate With Arithmetic)

- **PR #26 Linux mutants (zero `Strata` precompile):** **~29.6 min saved** at `JOBS=1` (`~7.5–10 min` wall at `JOBS=4` with O2).
  - *Arithmetic:* Measured `pr26-f8fc3eb` (ANSI-stripped `✓ Strata` line): 91 pass1 logs (`1,293.4 s`, med `13.9 s`) + 30 pass2 logs (`482.5 s`, med `14.1 s`) = **`1,775.9 s` (`29.6 min`)** of pure `Strata` precompile on untouched `src/`.
- **Windows `setup-deps` cache + warm depot:**
  - *Arithmetic:* Cached `win-deps` saves **`113.4–123.5 s` (~2.0 min)** per Windows gate (measured in a Windows PR #26 test log). Warm depot eliminates cold `instantiate` (`1,248.5 s` on `pr26a` vs `68.4 s` on `pr26b` = **`1,180.1 s = 19.7 min`** saved) and eliminates the **`~1,832 s`** cold worker precompile spike inside `Pkg.test on` (`3,114.4 s` vs `1,282.2 s`).
- **Cached worker-env sysimage (`--cache-dir`):** **~4.5–6.0 min saved** per Windows gate (estimate; exact Windows sysimage speedup is **unmeasured** — projected from Linux `shm-bench-results.md` where Lorenz cold switch dropped `8.8x`, `11,387 ms -> 1,301 ms`, applied to Windows `sims` `313 s` + `shm-example` solvers `~74 s`).

---

## 3. Unmeasured Items & Heavy Slots Needed

- **Unmeasured:** `--pkgimages=no` speedup on `src/` mutants (the external A/B benchmark needs 1 idle Linux benchmark slot); exact Windows speedup of the cached worker sysimage (needs 1 Windows run).
- **Quality bar unchanged:** `Strata` source is byte-identical across all `examples/` mutants, and Windows still runs 1x fresh temp-dir `Pkg.instantiate()` + 1x stock-Julia worker smoke check.
