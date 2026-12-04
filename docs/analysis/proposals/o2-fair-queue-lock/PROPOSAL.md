# O2 Proposal: Fair FIFO Scheduler, Two-Class Lock, and Per-Worker Depots

*Prepared 2026-12-04. Targets the Linux UIT box (`/workspace/reviews/` and `/workspace/strata-stress/*/scripts/`), which is owned by UIT and lives outside the `Strata.jl` repository. Nothing was modified on the UIT box.*

---

## 1. Root Causes (Measured From Evidence)

1. **Single-lock polling starvation (`22h 00m 50s` wasted on PR #24):**
   - `pr24-5ee0784/scripts/run_gate.sh` (L48–L116, L168–L204) waits in a `sleep 60` `QUEUE-WAIT`/`LOCK-WAIT` + `fuser` loop *before* calling `flock`. Both `#26 @ f8fc3eb` and `#23 @ 07f3142` called `flock` directly and jumped ahead while `#24` slept, leaving `#24` at `0` tests run from `2026-12-03 07:11:39 MST` through `2026-12-04 05:12:29 MST` (`79,250 s`).
   - `#26 @ a05024b` (`queue_run_gate.sh` L9–L17) had to implement a delicate two-phase `Phase A (no fd) / Phase B (5 s poll)` workaround to avoid deadlocking `#24`'s `fuser` check.
2. **Shared writable depot pidfile contention (`16` waits on PR #23 `09fdcaf`):**
   - `pr23-09fdcaf` ran `JOBS=2` sharing a single `$ROOT/depots/main`, producing **16 occurrences** of `Strata Being precompiled by another process (pidfile: .../depots/main/compiled/v1.12/Strata/G4FiG_y7c8b.ji.pidfile)` across `mut-A` (`12`) and `mut-B` (`4`).
   - Subsequent gates (`pr26-9b733cd`, `pr26-f8fc3eb`, `pr26-a05024b`, `pr23-07f3142`) dropped to `JOBS=1`, serializing 94–121 mutant runs.
3. **O1 constraint — VM-pause wall-clock jumps:**
   - O1 proved the UIT sandbox pauses for `20–35 min` at a time, freezing `CLOCK_MONOTONIC` while `CLOCK_REALTIME` jumps forward. Any lock/queue using wall-clock lease timeouts would falsely evict live holders on resume.

---

## 2. Design

### 2.1 `uit_queue.py` (Fair FIFO + Two-Class + VM-Pause-Proof)

- **Monotonic FIFO tickets:** `seq.txt` assigns strictly increasing integers (`000001`, `000002`, ...) under a millisecond `meta.lock`. Wall-clock timestamps (`created_wall_iso`) are informational only and never used for ordering or eviction.
- **Kernel `flock(2)` liveness (zero wall-clock timeouts):** Each queued ticket holds `LOCK_EX` on `tickets/<seq>-<pid>.lock`; each active holder holds `LOCK_EX` on `holders/<slot>.lock`. Kernel `flock` is automatically released on process exit, `SIGKILL`, or OOM, and **never** released during a 30-minute or 10-hour VM pause.
- **Two lock classes with phase-fair barrier:**
  - `exclusive`: granted iff `0` live holders exist, this ticket has the lowest live `seq`, and Code Review is clear (`BOX-BUSY-CODE-REVIEW-*.txt` never modified/deleted). Used for CPU-load stress (`m12-load`), `baseline10`, `0 B/frame` / IPC probes, `Pkg.test`, `sims`, and process-spawning mutant confirmation (`JOBS=2`).
  - `shared` (up to `--max-shared=2` concurrent): granted iff `0` live `exclusive` holders exist, live `shared` holders `< max_shared`, **no live `exclusive` ticket has a lower `seq`** (preventing exclusive starvation), and Code Review is clear. Used for pure unit mutants (`JOBS=4`), `docs`, `trim` builds, and static checks.
- **Strict `FD_CLOEXEC` hygiene:** Every queue/lock FD has `os.set_inheritable(fd, False)` and child processes launch with `close_fds=True`, preventing inherited-FD `fuser` self-deadlocks.
- **Legacy bridge:** `--legacy-lock /workspace/reviews/.heavy.lock` is acquired for `exclusive` runs during incremental rollout so unmigrated gates cannot collide.

### 2.2 Per-Worker Depots (`env.sh` + `run_mutants.sh`)

- `run_mutants.sh` uses a POSIX FIFO slot-token pool (`1..JOBS`) and exports `GATE_DEPOT_FIRST="$R/depots/w$slot"` into each worker subshell.
- `env.sh` prepends `$GATE_DEPOT_FIRST:` ahead of `$ROOT/depots/main:...`, so each worker writes `.ji` files to its own isolated depot layer while reading the gate's pre-warmed `$ROOT/depots/main` and fallback depots read-only — eliminating `.ji` pidfile races completely.
- Pure-logic mutant pass runs at `JOBS=4`; process-spawning / confirmation pass (`mut2` / `mut-B`) stays capped at `JOBS=2` with `setsid` + `STRATA_UIT_TAG` + private `HOME`/`TMPDIR`.

---

## 3. How UIT Applies This Proposal

1. Copy `uit_queue.py` to `/workspace/reviews/uit_queue.py` (`chmod +x`).
2. Inspect live status anytime with `python3 /workspace/reviews/uit_queue.py status`.
3. Apply the 4 patches in `patches/` to the gate template scripts:
   - `patches/env.sh.patch` -> `scripts/env.sh`
   - `patches/run_mutants_pr26.sh.patch` -> `scripts/run_mutants.sh` (PR #26-style gates)
   - `patches/run_mutants_pr23.sh.patch` -> `scripts/run_mutants.sh` (PR #23-style gates)
   - `patches/run_gate_pr26.sh.patch` -> `scripts/run_gate.sh` (replaces `queue_run_gate.sh` / raw `flock` and switches `JOBS=1` -> `4`/`2`)
4. Once all active legacy gates finish, `--legacy-lock` can be dropped and `run_gate.sh` can split its `shared` vs `exclusive` phases into separate `uit_queue.py run --class ...` calls.

---

## 4. Estimated Impact (Labelled Estimate With Arithmetic)

- **Queue starvation eliminated:** Saves **5.8 h – 22.0 h** of idle wait per queued PR (measured waits: `#24` `79,250 s = 22.0 h`, `#23 @ 09fdcaf` `20,970 s = 5.8 h`, `#23 @ 07f3142` `20,835 s = 5.8 h`).
- **PR #26 non-stalled mutant wall time (`JOBS=1 -> 4` + `2`):**
  - *Arithmetic:* 91 pass1 (`22.0 s` med -> `~2,002 s`) + ~30 non-stalled pass2 (`~900 s`) = `~2,902 s` (`48.4 min`) at `JOBS=1`. At `JOBS=4` pass1 / `JOBS=2` pass2 (estimated `3.2–3.5x` scaling on 8 vCPU), wall time drops to **`~14–16 min`**, saving **~32–34 min** (estimate, before `O4`/`O6`).
- **PR #23 non-stalled mutant wall time (`JOBS=1 -> 4` with per-worker depots):**
  - *Arithmetic:* 94 runs A+B (`52 s` med x 94 = `4,888 s = 81.5 min` at `JOBS=1`; `1,494 + 2,057 = 3,551 s = 59.2 min` at `JOBS=2` with 16 pidfile waits on `09fdcaf`) -> **`~22–25 min`** at `JOBS=4` with per-worker depots, saving **~34–59 min** (estimate).

---

## 5. Quality Bar, Uninspected Scope & Heavy Verification Needed

- **Quality bar unchanged:** Every mutant still runs in its own isolated temp tree, `HOME`, `TMPDIR`, and writable depot layer, with identical `Test Failed`-only classification; load-sensitive checks stay `exclusive`; spawn mutants stay capped at `JOBS=2`.
- **Could not inspect directly:** Live `/workspace/reviews/`, active Code Review scripts under `/workspace/rev*`, and live UIT runner templates outside `~/.cache/shepherd/strata-evidence/`.
- **Heavy slot needed on UIT box:** 1 idle stall-free slot to run `run_mutants.sh 4` (pure) + `run_mutants.sh 2` (spawn) on a real PR gate and confirm `0` `Being precompiled by another process` lines and measured wall-time scaling.
