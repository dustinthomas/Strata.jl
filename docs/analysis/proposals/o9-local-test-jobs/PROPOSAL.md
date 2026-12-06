# O9: Local Multi-Worker `test/runtests.jl` Runner (`STRATA_TEST_JOBS=N`)

> **Status:** Implemented on `perf/o9-local-test-jobs`.
> **Stack Dependency:** `#31` (`perf/o5-dedupe-full-suite`), `#32` (`perf/o7-shard-ci`), `#26`, `#33`, and `#37` are all merged on `master` (and merged into this branch).

---

## 1. Opt-In Local Multi-Worker Runner (`STRATA_TEST_JOBS=N`)

- **Default (`STRATA_TEST_JOBS` unset, `""`, or `"1"`):** `./run.sh test` runs `julia --startup-file=no --project=. test/runtests.jl` identically to before (same sequential order, same inline testsets, same runtime include-count guard). Invalid `STRATA_TEST_JOBS` values (`0`, negative, non-numeric, or whitespace) are rejected by `run.sh` with an error to `stderr` and exit code `2`. On Windows, `run.ps1 test` stays sequential; `julia --startup-file=no --project=. test/jobs_runner.jl` can be invoked directly.
- **Parallel (`STRATA_TEST_JOBS=N`, `N >= 2`):** `./run.sh test` launches `test/jobs_runner.jl`, which precompiles `Strata` once in the parent (surfacing any precompile failure output to `stderr`) and spawns `N` worker Julia processes with isolated `TMPDIR`, `TEMP`, `TMP`, `XDG_CACHE_HOME`, `LOCALAPPDATA`, `HOME`, and `USERPROFILE` per worker (preserving `JULIA_DEPOT_PATH` so workers reuse precompiled packages). Subprocess stdout/stderr is redirected to per-worker log files (avoiding OS pipe deadlocks) and bounded by `STRATA_TEST_WORKER_TIMEOUT_S` (default `600 s`), killing the process tree on timeout (`kill(-pgid, 9)` on POSIX; `taskkill /F /T /PID` + `kill` on Windows).
- **Composition with `STRATA_TEST_SHARD`:** If `STRATA_TEST_SHARD=k/M` is set, the shard bucket is selected first and `STRATA_TEST_JOBS=N` parallelizes within that shard's file list. When the selected file set contains zero `SERIAL_LANE_FILES`, files are distributed across all `1..N` lanes so Lane 1 is non-empty and all `N` workers share the work.
- **Serial Lane (`SERIAL_LANE_FILES` in `test/jobs_runner.jl`):**
  - Process/SHM/IPC tests (`test_m12_dnd_window.jl`, `test_shm_bridge.jl`, `test_m12_shm_v2.jl`, `test_shm_example.jl`)
  - Loopback TCP/UDP/PTY/dev-server tests (`test_dev_live_e2e.jl`, `test_io_poll.jl`)
  - SDL/GL/audio context tests (`test_app_shell.jl`, `test_sprites_audio.jl`)
  - Shared SDF/PNG disk-cache tests (`test_png_cache.jl`, `test_typography.jl`, `test_m13_unicode_atlas.jl`)
- **Output & Exit Code:** Worker stdout/stderr is buffered per worker and printed in deterministic lane order `1..N`, followed by a union summary. Each worker also enforces a runtime include-count guard (`_included_files == _w_files` and non-empty). Any worker failure, error, signal termination, missing summary, or file-count mismatch fails the run with a non-zero exit code.

### Measured Wall Time (`./run.sh test`, warm precompile, serialized under timing lock)

| Mode | Wall Time (s) | Speedup vs Default | Files Executed | Pass | Fail | Error | Broken |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Default sequential (`STRATA_TEST_JOBS` unset) | 298.85 s | 1.00x | 54 / 54 | 108,968 | 0 | 0 | 5 |
| `STRATA_TEST_JOBS=2 ./run.sh test` | 198.35 s | 1.51x | 54 / 54 | 108,966 | 0 | 0 | 5 |
| `STRATA_TEST_JOBS=3 ./run.sh test` | 172.03 s | 1.74x | 54 / 54 | 108,962 | 0 | 0 | 5 |
| `STRATA_TEST_JOBS=4 ./run.sh test` | 139.19 s | 2.15x | 54 / 54 | 108,956 | 0 | 0 | 5 |

*(Pass-count variation of ±12 across runs is from existing polling/window iteration `@test` loops; all 54/54 sharded files at the time plus inline, CI sharding, and O9 self-tests executed with 0 failures, 0 errors, and 5 broken in every run. Subsequent `#26`, `#33`, and `#37` merges expanded the sharded file list to 57 files.)*

---

## 2. Core CRAP Gate Policy

PR CI and push CI **always run** the Core CRAP gate (`crap-coverage` -> `crap` via `./run.sh crap --lcov=...`) unconditionally, identically to `#32` (`e5b15d5d`). No CRAP skip heuristic is used.

### Baseline `./run.sh crap` Verification

- Executed once on the `#23`-rebased O7 head: **382.89 s**, exit `0` (`Core: methods=851, avg_method_cov=94.3%, max_CRAP=28.1, hotspots(>30.0)=0`), confirming the old `:981` failure no longer blocks CRAP.
