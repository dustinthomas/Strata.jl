# O4 Proposal: Zero Redundant `Strata` Precompile, Warm Depots, Cached `win-deps`, & Keyed Worker Sysimage

*Prepared 2026-12-04. Repo changes that apply cleanly to `origin/master` are implemented on branch `perf/o4-precompile-warm-depots`; `#26`-only changes are delivered here as a verified patch, and external test-environment helpers are kept outside the repo.*

---

## 1. Split Between `origin/master`, `#26`-Deferred, and External Test-Environment Parts

### Implemented on `origin/master` (`perf/o4-precompile-warm-depots`)
1. **`scripts/setup_windows_deps.ps1`:** Adds `-CacheDir` (default `$env:STRATA_WIN_DEPS_CACHE` or `%LOCALAPPDATA%\strata\win-deps-cache\sdl2-2.30.11_ft-2.13.3`) and `-NoCache` with atomic `Restore-CachedDll` / `Save-CachedDll` for `SDL2.dll` and `freetype.dll`, preserving the `Libdl.dlopen` verification unchanged.
2. **`scripts/sysimage_cache_key.jl` + `scripts/build_shm_worker_sysimage.jl`:** Adds a pure-Julia zero-dependency SHA-256 cache key (`compute_worker_sysimage_key`) hashing `Julia VERSION` + `Sys.ARCH` + `Sys.KERNEL` + `Project.toml` + `Manifest.toml`, plus `--cache-dir=`, `--worker-project=`, and `--print-cache-key` flags (preserving `--check-only` for `test/test_m12_shm_v2.jl:390`). Cache hits copy the prebuilt sysimage in `<1 s` instead of rebuilding (`607–1,537 s`, `9.5–12.6 GB` peak RSS).
3. **`test/test_o4_cache_scripts.py`:** Lightweight unit tests for cache-key determinism/sensitivity, SHA-256 correctness (checked against Python `hashlib`) and key layout, `build_shm_worker_sysimage.jl` Julia syntax (parse errors fail the test), and `setup_windows_deps.ps1` structure plus, on Windows with `pwsh`, its cache restore/save, `-NoCache`, and `STRATA_WIN_DEPS_CACHE` default behaviour (stubbed `julia`, no network). Julia snippets run from temporary `.jl` files with inputs passed via `ARGS`, never inline via `-e`, so Windows `julia` launchers that re-quote arguments cannot corrupt them.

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
