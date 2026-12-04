# O6 UIT Fast-Fail Shard Targeting Patch

This directory contains the host-side patch (`uit-fast-fail-shards.patch`) for
the external UI-testing harness (`scripts/run_mutants.sh`, `scripts/classify.sh`,
and `scripts/suspect.py`) to take advantage of the O6 split of
`test/test_shm_example.jl` into three standalone-runnable shards:

- `test/test_shm_example_unit.jl` — 13 pure-logic testsets (479 asserts, 0 subprocesses)
- `test/test_shm_example_solvers.jl` — 2 solver subprocess testsets (15 asserts with instantiated worker env; 7 pass + 1 visible `@test_skip` without)
- `test/test_shm_example_supervision.jl` — 2 parent-pid supervision testsets (30 asserts)

## Verified Mutant Prefix Routing (91 PR #26 Mutants)

Verified directly against actual kill lines rather than assuming prefix families
align with testsets:

| Primary Shard | Mutant IDs / Prefixes | Count | Notes |
| :--- | :--- | ---: | :--- |
| `test/test_shm_example_unit.jl` | `B5*`, `F*`, `L*`, `M*`, `N01`–`N03`, `P21`–`P24`, `Q05`–`Q07`, `R*`, `T*`, `U*`, `V04`–`V10` | 74 | `N01`–`N03` test `wb_sim_from_f64` guards (unit); `V04`–`V10` test `wb_de_solver` / `wb_ensure_*` via stub modules (unit); `P23` (`wb_lorenz_rhs!`) now fails fast in `unit` (`pure simulation pieces`) before solvers; `L01`/`L02`/`Q05`/`Q06` test `wb_reported_sim` (moved into unit). |
| `test/test_shm_example_solvers.jl` | `V01`, `V02`, `V03`, `P20` | 4 | `V01`–`V03` test `wb_load_de!` subprocess require paths; `P20` is targeted at the instantiated solver stepping testset (with fallback to `unit` if needed). |
| `test/test_shm_example_supervision.jl` | `N10`–`N19`, `S01`, `S02`, `Q04` | 13 | Parent-pid worker exit, `shm_spawn_worker` forwarding, and `WB_PARENT_CHECK_EVERY` check-period spy. |

## Fallback Guarantee (Zero False Survivors)

`run_mutants.sh` executes the primary shard first and stops early **only** if
that shard exits non-zero (not timeout/signal 124/137/143) with at least one
`Test Failed at ...test_shm_example(_unit|_solvers|_supervision)?.jl:<line>`
line **and** a `Test Summary:` line. If the primary shard passes (`rc=0`),
errors without a `Test Failed` assert (`ERRKILL`), or otherwise does not
produce a deterministic assert kill, `run_mutants.sh` automatically runs the
remaining two shards before finalizing `rc` and the combined log. Consequently,
every mutant that survives its primary shard is tested against all 17 testsets,
making false survivors mathematically impossible.

## `suspect.py` Fix

Previously `suspect.py` marked every line from `@testset "Shm worker exits when
its parent pid is dead"` through the end of `test/test_shm_example.jl` as
spawn-suspect, which erroneously swept the pure-logic `wb_reported_sim` testset
(`L01`, `L02`, `Q05`, `Q06`) into the spawn-suspect range and forced redundant
re-runs (and allowed a spawn-testset stall to abort before reaching `L01`).
With the split, `suspect.py` checks whether all failing sites lie in
`test_shm_example_supervision.jl:*`, and narrows the mandatory double-kill set
from `mid[0] in "NSV"` to `^(N1[0-9]_|S0?[0-9]|V0[123]_|Q04_)`, avoiding
unnecessary double-runs of pure-logic `N01`–`N03` and `V04`–`V10` mutants.

Note: `scripts/run_mutants.sh`, `scripts/classify.sh`, and `scripts/suspect.py`
are host-managed UI-testing harness files outside the repository tree; apply
`uit-fast-fail-shards.patch` with `GATE_ROOT` and `JULIA` exported in the gate
environment.
