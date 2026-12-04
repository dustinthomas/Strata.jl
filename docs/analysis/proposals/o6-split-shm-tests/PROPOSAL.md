# Proposal O6: Split `test_shm_example.jl` & Fast-Fail Mutant Targeting

## Motivation

`test/test_shm_example.jl` combined 17 testsets in one 1,389-line file:
13 pure-logic testsets (479 assertions, zero subprocesses), 2 solver-subprocess
testsets (15 assertions with an instantiated worker environment), and 2
parent-pid supervision testsets (30 assertions spawning worker processes).
Because pure-logic testsets (`per-sim plot config`, `pure simulation pieces`,
and `wb_reported_sim`) appeared after the solver and supervision testsets:

1. Pure-logic mutants (`L01`, `L02`, `Q05`, `Q06`, `P23`, `U*`, `B5b`–`B5d`) paid
   for the solver and parent-pid subprocesses before reaching their killing
   assertion.
2. External `suspect.py` heuristics that treated everything after the
   parent-pid testset as spawn-suspect misclassified pure-logic mutants
   (`wb_reported_sim`) as suspect and triggered unnecessary confirmation reruns.
3. `tools/mutate/mutate.jl` hardcoded `test/runtests.jl`, discarded stdout and
   stderr to `devnull`, and counted non-zero exits and timeouts as kills without
   checking for a deterministic `Test Failed` assertion.

## Changes Implemented

1. **Three standalone-runnable ShmWorkbench test shards + umbrella:**
   - `test/test_shm_example_unit.jl` — 13 pure-logic testsets (479 asserts, 0 subprocesses, including `wb_reported_sim`).
   - `test/test_shm_example_solvers.jl` — 2 solver subprocess testsets (15 asserts with instantiated worker env; 7 pass + 1 visible `@test_skip` without).
   - `test/test_shm_example_supervision.jl` — 2 parent-pid supervision testsets (30 asserts).
   - `test/test_shm_example.jl` — umbrella that bootstraps the worker/workbench sources once and includes `unit`, `solvers`, and `supervision` in order (zero method-overwrite warnings; `test/runtests.jl` still includes `test_shm_example.jl` once).
2. **`test/test_m12_dnd_window.jl` kept intact:**
   - Inspection showed the entire 3,810-line file sits inside a single outer `@testset "M12-S2: ..."`, interleaves fast ELF/pipe/predicate checks inside the Linux `mktempdir() do td` dark-mode block (sharing `td`, `stub`, `_wait_pid_dead`), and mutates 15+ shared `Strata._platform_test_*` module-level `Ref` globals while external gates reference exact line numbers. Splitting it would risk semantic and line-number drift for minimal gain, so it is intentionally left unchanged.
3. **`tools/mutate/mutate.jl` enhancements:**
   - Added `--test=<file>` (defaulting to `test/runtests.jl` so existing calls stay unchanged) and optional `--log-dir=<dir>`.
   - Captured subprocess stdout/stderr instead of discarding to `devnull`.
   - Added pure `classify_mutant_output(rc, timed_out, output)` classifying `:KILLED` **only** when a deterministic `Test Failed at ...` line and `Test Summary:` appear, `:ERROR` for `Error During Test` alone / load errors / crashes, `:TIMEOUT` for timeouts, and `:SURVIVED` for clean `rc == 0`.
   - Fixed `compute_mutation_score` so **only** `:KILLED` counts toward the score (never `:ERROR` or `:TIMEOUT`).
4. **Killer unit tests (`test/test_mutate_and_shm_shards.jl`):**
   - Verifies the umbrella includes each of the 3 shards exactly once, each shard contains its expected `@testset` count (`13 + 2 + 2 = 17`), and `test/runtests.jl` includes only the umbrella once.
   - Unit-tests `classify_mutant_output`, `compute_mutation_score`, `parse_mutate_args`, `resolve_test_relpath`, and live subprocess classification in `run_unit_suite_in`.
5. **External harness patch (`uit-fast-fail-shards.patch` + `README.md`):**
   - Provides a ready-to-apply patch for host-managed `run_mutants.sh`, `classify.sh`, and `suspect.py` implementing primary-shard fast-fail with mandatory fallback to all remaining shards before declaring `SURVIVED`.

## Measured Results (Linux, Julia 1.12.7, Warm `Strata`, N = 3 Locked Runs)

| Target | Testsets | Pass / Broken / Total | Run 1 (s) | Run 2 (s) | Run 3 (s) | Median (s) | Speedup vs Original |
| :--- | ---: | :--- | ---: | ---: | ---: | ---: | :--- |
| Original `test_shm_example.jl` (with worker env) | 17 | 524 / 0 / 524 | 20.619 | 20.675 | 20.631 | **20.631** | 1.00× (baseline) |
| Split `test_shm_example_unit.jl` alone | 13 | 479 / 0 / 479 | 5.073 | 5.078 | 5.049 | **5.073** | **4.07×** (−75.4%) |
| Split `test_shm_example_solvers.jl` alone | 2 | 15 / 0 / 15 | 8.209 | 8.206 | 8.181 | **8.206** | **2.51×** (−60.2%) |
| Split `test_shm_example_supervision.jl` alone | 2 | 30 / 0 / 30 | 8.970 | 8.901 | 8.951 | **8.951** | **2.30×** (−56.6%) |
| Split umbrella `test_shm_example.jl` (with worker env) | 17 | 524 / 0 / 524 | 20.694 | 20.691 | 20.619 | **20.691** | 1.00× (+0.06 s) |
| Pure-logic mutant `L01` vs original full file | — | KILLED (`Test Failed`) | 19.911 | 19.924 | 19.887 | **19.911** | 1.00× (baseline) |
| Pure-logic mutant `L01` vs `unit` shard alone | — | KILLED (`Test Failed`) | 6.413 | 6.410 | 6.423 | **6.413** | **3.10×** (−67.8%) |
| Pure-logic mutant `L01` vs split umbrella | — | KILLED (`Test Failed`) | 6.427 | 6.424 | 6.523 | **6.427** | **3.10×** (−67.7%) |

Count parity without an instantiated worker environment also matches exactly:
17 testsets, **516 Pass / 0 Fail / 0 Error / 1 Broken (visible `@test_skip`) / 517 Total** both before and after the split.

## Quality & Mutation Invariants

- All 18 representative ShmWorkbench/bridge mutants (`examples/shm_workbench/workbench_app.jl`, `examples/shm_worker.jl`, and `src/shm_bridge.jl`) spanning `unit` (9), `solvers` (4), and `supervision` (5) died by deterministic `Test Failed` with `0 Error During Test` against both the original file and the split umbrella.
- All 5 new-logic mutants (umbrella drops a shard, umbrella duplicates a shard, classifier treats `Error During Test` as kill, classifier treats timeout as kill, `--test` flag ignored) died by deterministic `Test Failed` with `0 Error During Test`.
- Dependency note: this branch is stacked on PR #26 (`feat/shm-workbench-sims` at `cefa382`) and must merge after PR #26.
