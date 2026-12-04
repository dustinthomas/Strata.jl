# O3 Proposal: Provably Sound Verified Delta Mutant Gates, Byte-Identity Carry-Over, and `finalize.py` Fixes

*Prepared 2026-12-04. Repo-side tooling lives in `scripts/delta_gate.py` + `test/test_delta_gate.py`; UIT gate-script and `finalize.py` changes live here as exact unified diffs because UIT owns `/workspace/strata-stress/*/scripts/`.*

---

## 1. Provably Sound Carry-Over Invariant

`scripts/delta_gate.py` enforces **strict, fail-closed SHA-256 byte-identity** with zero heuristics:

1. **Non-test gate steps (`docs`, `run-app`, `e2e-ui`, `trim`, `shm-lab-trim`, `apps-10`, `sims`, `crap`):**
   - Carried over (`CARRY`) **ONLY IF** the prior gate recorded `rc=0` (`PASS`) for that step **AND** every file in that step's exact dependency closure (same file set, zero added/removed/modified bytes) is SHA-256 identical.
   - `pkgtest` is NEVER carried over if any `Project.toml`, `test/Project.toml`, `src/**`, `examples/**`, `test/**`, or `scripts/**` file changed.
   - `crap` is NOT carried over if any `test/**` file changed.
2. **Mutant kills (`CARRIED_KILLED`):**
   - Carried over **ONLY IF**:
     - (a) Previous status is confirmed `KILLED` solely by `"Test Failed"` assert(s) (NEVER `ERRKILL` / `Error During Test`, `TIMEOUT`, `SURVIVED`, `MISSING`, or unconfirmed `SUSPECT`);
     - (b) Every file in the mutant's source closure (`Project.toml`, all `src/**`, `target_file`, and all `examples/**` when `target_file` is under `examples/`) is SHA-256 byte-identical;
     - (c) `test/Project.toml` and EVERY killing test file in the mutant's log (`Test Failed at <file>:<line>`) are non-empty and SHA-256 byte-identical;
     - (d) When `--prev-mutants-dir` and `--curr-mutants-dir` are passed, the mutated target file bytes are SHA-256 identical.
   - Any missing metadata or empty `killing_test_files` **fails closed** (`RUN`).

---

## 2. `finalize.py` Bugs Fixed in `patches/`

1. **`shm-lab-trim` false failure (`pr26-9b733cd/VERDICT.md` L34, `finalize.py` L167–168 / L189–190):** `check_zero_alloc_headless` prints `sim=lorenz`, `sim=gray-scott`, `sim=spectrum` only on failure, so grepping for those strings caused false `FAIL`s.
2. **`sims` carry-over `FAIL` on `a05024b` (`finalize.py:260`):** Checked `if not sims_on:` without checking `if "sims" in CARRY:`.
3. **`sims` inverted `CARRY` branch & `TypeError` on `f8fc3eb` (`VERDICT-CORRECTED.md` L45–52, L105):** `if not sims_on and "sims" not in CARRY:` fell into `else:` when `sims` was carried over, and `finalize.py:288` missed `+` before `(f"docs, ...")`.
4. **`reqE` `ERRKILL` loophole (`finalize.py:112–113` / `L129–134`):** Accepted `ERRKILL` (`Error During Test`) for `reqE` mutants, contradicting the `Test Failed`-only rule. Removed in both patches.
5. **Verified `CARRIED_KILLED` support (`finalize_pr26_a05024b.py.patch`):** Reads `logs/carried-mutants.tsv` only when `logs/delta-plan.json` is present.

---

## 3. How UIT Applies This Proposal

1. `delta_gate.py` is committed in the repo (`scripts/delta_gate.py`), so `$ROOT/trees/run/scripts/delta_gate.py` is available inside every UIT run tree.
2. Apply the UIT patches in `patches/`:
   - `patches/finalize_pr26_a05024b.py.patch` -> `scripts/finalize.py` (current gate template)
   - `patches/finalize_pr26_f8fc3eb.py.patch` -> `scripts/finalize.py` (if patching an older `f8fc3eb`-style template)
   - `patches/run_gate_pr26_delta.sh.patch` -> `scripts/run_gate.sh`
3. Launch a test-only follow-up re-gate with `DELTA_FROM=/workspace/strata-stress/<prev_gate_dir> ./scripts/run_gate.sh`.

---

## 4. Estimated Impact (Labelled Estimate With Arithmetic)

- **Important distinction between O3 alone (monolithic test files) vs O3 + O6 (split test files):**
  - Under the **provably sound** rule, if a commit edits monolithic `test/test_shm_example.jl` (1,389 lines) or `test/test_m12_dnd_window.jl`, every mutant whose `Test Failed` came from that file must re-run until **O6** splits `test_shm_example.jl` into `_unit.jl`, `_solvers.jl`, and `_supervision.jl`.
  - **O3 alone** already saves:
    - All byte-identical build/app/sim/docs steps (`docs` `23.9 s`, `run-app` `10.6 s`, `e2e-ui` `5.3 s`, `trim` `35.8 s`, `shm-lab-trim` `18.3 s`, `4 sims + env` `50.7 s` = **`~145 s` Linux** unstalled; **`537.7 s = 9.0 min` Windows** on `pr26b` when carried over);
    - **`23–43 min`** of manual UT-11/UT-18 log-reconstruction audits caused by `finalize.py` bugs;
    - On multi-test-file PRs (or once **O6** splits `test_shm_example.jl`), **O3 + O6** cuts a 1-line `supervision` or `unit` follow-up from `94–121` mutant runs (`~48–81 min` unstalled, `3–6+ h` stalled) down to **2–15 delta mutants (`~3–10 min` unstalled, estimate)**, saving **~45–75 min** unstalled per follow-up commit.

---

## 5. Uninspected Scope & Heavy Verification Needed

- **Could not inspect directly:** Live UIT scripts on the remote box outside `~/.cache/shepherd/strata-evidence/`.
- **Heavy slot needed:** 1 idle UIT slot running `DELTA_FROM=<prev_gate>` on a real test-only follow-up commit to verify `delta-plan.json`, `carried-mutants.tsv`, and `finalize.py` end-to-end.
