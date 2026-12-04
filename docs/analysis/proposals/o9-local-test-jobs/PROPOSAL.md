# O9: Local Multi-Worker `test/runtests.jl` Runner (`STRATA_TEST_JOBS=N`) & Core-Only CRAP Skip Gate

> **Status:** Implemented on `perf/o9-local-test-jobs`.
> **Stack Dependency:** Stacked on `#32` (`perf/o7-shard-ci`, O7 CI sharding), which is stacked on `#31` (`perf/o5-dedupe-full-suite`, O5). Cannot merge before `#31` and `#32`. (`#23` is already merged to `master`.)

---

## 1. Opt-In Local Multi-Worker Runner (`STRATA_TEST_JOBS=N`)

- **Default (`STRATA_TEST_JOBS` unset or `1`):** `./run.sh test` runs `julia --startup-file=no --project=. test/runtests.jl` identically to before (same sequential order, same inline testsets, same runtime include-count guard).
- **Parallel (`STRATA_TEST_JOBS=N`, `N >= 2`):** `./run.sh test` launches `test/jobs_runner.jl`, which precompiles `Strata` once in the parent and spawns `N` worker Julia processes with isolated `TMPDIR`, `TEMP`, `TMP`, and `XDG_CACHE_HOME` per worker.
- **Composition with `STRATA_TEST_SHARD`:** If `STRATA_TEST_SHARD=k/M` is set, the shard bucket is selected first and `STRATA_TEST_JOBS=N` parallelizes within that shard's file list.
- **Serial Lane (`SERIAL_LANE_FILES` in `test/jobs_runner.jl`):**
  - Process/SHM/IPC tests (`test_m12_dnd_window.jl`, `test_shm_bridge.jl`, `test_m12_shm_v2.jl`, `test_shm_example.jl`)
  - Loopback TCP/UDP/PTY/dev-server tests (`test_dev_live_e2e.jl`, `test_io_poll.jl`)
  - SDL/GL/audio context tests (`test_app_shell.jl`, `test_sprites_audio.jl`)
  - Shared SDF/PNG disk-cache tests (`test_png_cache.jl`, `test_typography.jl`, `test_m13_unicode_atlas.jl`)
- **Output & Exit Code:** Worker stdout/stderr is buffered per worker and printed in deterministic lane order `1..N`, followed by a union summary. Any worker failure, error, missing summary, or file-count mismatch fails the run with a non-zero exit code.

### Measured Wall Time (`./run.sh test`, warm precompile, serialized under timing lock)

| Mode | Wall Time (s) | Speedup vs Default | Files Executed | Pass | Fail | Error | Broken |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Default sequential (`STRATA_TEST_JOBS` unset) | 298.85 s | 1.00x | 54 / 54 | 108,968 | 0 | 0 | 5 |
| `STRATA_TEST_JOBS=2 ./run.sh test` | 198.35 s | 1.51x | 54 / 54 | 108,966 | 0 | 0 | 5 |
| `STRATA_TEST_JOBS=3 ./run.sh test` | 172.03 s | 1.74x | 54 / 54 | 108,962 | 0 | 0 | 5 |
| `STRATA_TEST_JOBS=4 ./run.sh test` | 139.19 s | 2.15x | 54 / 54 | 108,956 | 0 | 0 | 5 |

*(Pass-count variation of ±12 across runs is from existing polling/window iteration `@test` loops; all 54/54 sharded files plus inline, CI sharding, and O9 self-tests executed with 0 failures, 0 errors, and 5 broken in every run.)*

---

## 2. Core-Change Skip Check (`scripts/crap_needs_run.jl`)

`scripts/crap_needs_run.jl --base=<ref> --head=<ref>` dynamically parses `CORE_FILES` from `scripts/crap_score.jl` (no duplication) and exits `0` (skip) **only** when:
1. Zero files in `src/<CORE_FILES>` are touched,
2. Zero lines are deleted in `test/`, and
3. None of `scripts/crap_score.jl`, `scripts/crap_needs_run.jl`, `Project.toml`, `Manifest.toml`, `test/Project.toml`, `test/runtests.jl`, or `src/Strata.jl` are changed.

Any error, missing ref, missing merge-base, or ambiguous diff fails safe (`exit 1`, run CRAP).

### Baseline `./run.sh crap` Verification

- Executed once on the `#23`-rebased O7 head: **382.89 s**, exit `0` (`Core: methods=851, avg_method_cov=94.3%, max_CRAP=28.1, hotspots(>30.0)=0`), confirming the old `:981` failure no longer blocks CRAP.
