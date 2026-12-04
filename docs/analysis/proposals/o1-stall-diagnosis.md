# O1 Diagnosis & UIT Proposal: Linux UIT Box-Wide Stalls

*Prepared 2026-12-04 (read-only forensic analysis of `~/.cache/shepherd/strata-evidence/`). Every claim below explicitly separates **Fact (directly measured from evidence files)** from **Inference / Hypothesis**. Nothing was executed on the remote UIT box.*

---

## 1. Executive Conclusion (Fact vs Inference)

- **Headline finding (Inference strongly supported by 6 independent clock proofs):** The 20–45 minute Linux UIT "box-wide stalls" are **NOT** Julia bugs, CPU starvation, disk I/O thrashing, precompile contention, or multi-gate overlap. They are **hypervisor / microVM idle-suspend pauses of the `/opt/sand/sand-host` sandbox container/VM** (`exec-daemon/node /opt/sand/sand-host/host-main.cjs`). When no foreground agent command is running, the sandbox freezes the entire guest VM (stopping guest `CLOCK_MONOTONIC` and `/proc/uptime` completely) after **~2–3 minutes (`120–181 s`)**, and only unfreezes for **2–3 minutes** every **~30 minutes** (median wake-to-wake `30.1 min`) when an external poll/heartbeat wakes it. Detached `nohup setsid` UIT gates therefore spend **~76.6% of wall clock completely frozen** (`10.73 h` frozen out of `14.01 h` on Dec 3–4).
- **Correction to `L01-pass2-stall-check.md` (Fact + Inference):**
  - **Fact:** `pr26-f8fc3eb/notes/L01-pass2-stall-check.md` (L36–37) observed `/proc/uptime = 64,374 s` at `~22:2x MST` on Dec 3 and inferred *"The box booted 04:17:55 MST Dec 3"* and *"Hypervisor pause: not supported by the counters"*.
  - **Fact:** In `pr137-bb2c56b/notes/progress.md`, `Xvfb :37` (`pid 44402`) was started at **`2026-12-02 07:22:24 MST`**. Yet in `pr26-f8fc3eb/baseline10/runs.tsv` at **`2026-12-03 21:55:24 MST`** (`138,780 s = 38.55 h` later), `ps -eo etime=` reports `pid 44402` elapsed time as **`17:16:32` (`62,192 s`)**.
  - **Inference:** The sandbox did NOT reboot at `04:17:55` Dec 3. Instead, **`76,588 s` (`21.27 h`, 55.2%) of wall time between Dec 2 07:22 and Dec 3 21:55 never elapsed in `/proc/uptime` or `CLOCK_MONOTONIC`**. Frozen vCPUs also record zero `/proc/stat` `steal`, `iowait`, PSI, and `cgroup nr_throttled` increments, explaining why those counters looked clean.

---

## 2. Quantitative Timeline & Characteristics (Facts From Evidence)

### 2.1 Six Independent Quantitative Proofs of Guest-Clock Freeze

1. **Single-stall `baseline10/runs.tsv` proof (`2026-12-03 21:55:59 -> 21:56:52 MST`):**
   - `pr26-f8fc3eb/baseline10/stalls.tsv` records one stall: `1796360194.3  22.0  21:56:34  load=2.16`.
   - Between `run 01` start (`21:55:59`) and `run 02` start (`21:56:52`), wall clock advanced **`53 s`**, yet `ps -eo etime=` on all 4 unrelated long-lived PIDs (`37241` `Xvfb :1`, `846107` `#24`, `863434` `host-main.cjs`, `1161880` `#23`) advanced only **`34–35 s`** (**`18–19 s` missing from `/proc/uptime`**).
   - Across all 9 non-stalled intervals (`00->01` and `02->10`), `dwall` matched `detime` 1:1 (`35/35`, `24/24`, `23/23`, `22/22`, `23/23`, `22/22`, `22/22`, `22/22`, `22/22` s).
2. **5.7-hour `pid 1161880` (`pr23-07f3142`) conservation law (`16:13:12 -> 21:55:24 MST` Dec 3):**
   - `pr23-07f3142/notes/progress.md` started `pid 1161880` at `16:13:12 MST`. At `21:55:24 MST` (`runs.tsv`), its wall age was **`20,532 s`**, but `ps etime` was **`55:53` (`3,353 s`)** — **`17,179 s` missing**.
   - Independently summing `#24`'s `LOCK-WAIT` excess (`dt - 60`, for gaps >75 s) in `pr24-5ee0784/logs/gate.out` over `[16:13:12, 21:55:24]` yields **`17,441 s`** (a 98.5% match; `-262 s` corresponds to ~15 s per poll cycle overhead).
3. **14.7-hour `pid 846107` (`pr24-5ee0784`) conservation law (`07:11:39 -> 21:55:24 MST` Dec 3):**
   - `pr24-5ee0784/logs/gate.out` started `pid 846107` at `07:11:39 MST`. At `21:55:24 MST` (`runs.tsv`), its wall age was **`53,025 s`**, but `ps etime` was **`06:07:48` (`22,068 s`)** — **`30,957 s` (`8.60 h`) missing**.
   - Subtracting the `15:11 -> 21:55` poller excess (`18,518 s`) leaves **`12,439 s` (`3.46 h`)** frozen during `07:11 -> 15:11` (`pr26-9b733cd` + `pr23-09fdcaf`). This is independently corroborated by `pr23-09fdcaf/scripts/run_gate.sh:136–137`, which logs `still waiting` every `90 x sleep 20 = 30.0 min` of awake time, yet `pr23-09fdcaf/notes/progress.md` recorded wall intervals of `124.1 m`, `80.3 m`, `63.6 m`, and `81.5 m` (53–76% frozen).
4. **38.55-hour `pid 44402` (`Xvfb :37`) lifetime proof (`2026-12-02 07:22:24 -> 2026-12-03 21:55:24 MST`):**
   - Wall age `138,780 s` (`38.55 h`) vs `ps etime` `62,192 s` (`17.28 h`) -> **`76,588 s` (`21.27 h`, 55.2%) missing**. Matches `sand-box-telemetry.log` supervisor restart at `2026-12-02 07:18–07:19` noted in `L01-pass2-stall-check.md`.
5. **GNU `timeout` non-firing proof:**
   - `pr24-4cea1b2/REPORT.md` (L110): `flake-timing-idle` ran under `timeout 900s` yet finished `rc=0` in **`1,549.9 s`** wall time without `timeout` firing.
   - `pr23-07f3142/logs/mut-A/M_seenByPidValue.meta`: ran under `timeout 360s` yet elapsed **`3,052.0 s`** wall time.
   - *Mechanism:* GNU `timeout` uses monotonic timers (`CLOCK_MONOTONIC`) that freeze during VM pause, whereas `date +%s` and Julia `time()` use `CLOCK_REALTIME` which jumps forward on resume — which is also why `test/test_shm_example.jl:1155` `(time() - t0) < 30.0` to fail falsely on `shm-example-3` and `mut2/L01`.
6. **14-hour duty-cycle periodicity (`pr24-5ee0784/logs/gate.out`, `2026-12-03 15:11:49 -> 2026-12-04 05:12:29 MST`, `50,440 s`):**
   - **35 stalls >75 s** totalling **`38,622 s` (`10.73 h` = 76.6% of wall time)**; min `18 s`, median `1,200 s`, max `2,085 s`.
   - **25 long stalls `>=600 s`:** min `629 s` (`10.5 m`), median `1,499 s` (`25.0 m`), max `2,085 s` (`34.8 m`).
   - **10 short stalls `<600 s`:** `[18, 34, 37, 117, 118, 131, 208, 265, 345, 508] s`.
   - **Awake windows between unattended stalls:** **120–181 s (`2.0–3.0 min`)** in >20 consecutive cycles; wake-to-wake median **`30.1 min`** (`[16.1–41.6 m]` excluding foreground-active windows).

### 2.2 Time-of-Day Hourly Breakdown (`pr24-5ee0784/logs/gate.out`, Dec 3 15:00 – Dec 4 04:00 MST)

| Hour (MST) | Stall Count (>75 s) | Total Frozen Time | % of Hour Frozen | Context |
| :--- | :---: | :---: | :---: | :--- |
| `12-03 15:00` | 4 | `928 s` (`15.5 m`) | 26% | Foreground UT-11/UT-18/dev work active |
| `12-03 16:00` | 3 | `2,735 s` (`45.6 m`) | 76% | Unattended |
| `12-03 17:00` | 4 | `2,487 s` (`41.5 m`) | 69% | Unattended |
| `12-03 18:00` | 2 | `3,634 s` (`60.6 m`) | ~100% | Unattended (`L01` `2,069 s` gap) |
| `12-03 19:00` | 3 | `3,149 s` (`52.5 m`) | 87% | Unattended |
| `12-03 20:00` | 2 | `2,823 s` (`47.0 m`) | 78% | Unattended |
| `12-03 21:00` | 3 | `2,762 s` (`46.0 m`) | 77% | Unattended until `21:55` (`baseline10`) |
| `12-03 22:00` | 2 | `1,939 s` (`32.3 m`) | 54% | Awake `21:55–22:23` (`27.1 m` active), then unattended |
| `12-03 23:00` | 2 | `3,522 s` (`58.7 m`) | 98% | Unattended overnight |
| `12-04 00:00` | 2 | `2,703 s` (`45.0 m`) | 75% | Unattended overnight |
| `12-04 01:00` | 2 | `3,431 s` (`57.2 m`) | 95% | Unattended overnight |
| `12-04 02:00` | 2 | `3,459 s` (`57.6 m`) | 96% | Unattended overnight |
| `12-04 03:00` | 2 | `2,634 s` (`43.9 m`) | 73% | Unattended overnight |
| `12-04 04:00` | 2 | `2,416 s` (`40.3 m`) | 67% | Awake `04:01–04:24` (`23.1 m` `a05024b` prep), then unattended |

### 2.3 Step-Independence & Correlation Matrix (Facts From Evidence)

- **Step-independence:** Stalls hit every step type identically: `env-instantiate` (`6,447.1 s` on `pr26-6923333`), `crap` (`4,344.7 s` on `pr26-f8fc3eb`), `runsh-test` (`4,028.0 s`), `pkgtest` (`3,417.8 s` on `pr137-bb2c56b`, `3,290.5 s` on `pr26-f8fc3eb`), `mut-A/M_seenByPidValue` (`3,052.0 s`), `mut/M15` (`2,681.0 s`), `mut2/L01` (`2,069.0 s`), `flake-load-2` (`1,761.7 s`), `flake-timing-idle` (`1,549.9 s`), `shm-example-3` (`1,403.9 s` on `pr26-0761559`, `156.5 s` on `pr26-f8fc3eb`), and `#24`'s idle `bash` `sleep 60` loop.
- **Foreground agent activity vs detached gates (strong negative correlation):**
  - `pr23-216c813` (Dec 2 `14:42–16:09`): **0 long stalls** across 143 metas during active interactive work.
  - `21:55–22:23` Dec 3: **27.1 min continuous awake**, 0 long stalls while `baseline10` + `VERDICT-CORRECTED.md` + `L01-pass2-stall-check.md` ran in foreground.
  - `04:01–04:24` Dec 4: **23.1 min continuous awake**, 0 stalls during `pr26-a05024b` prep.
  - Unattended overnight (`22:23–04:01`): **76.6% frozen**, waking for `2.0–3.0 min` every `~30.1 min`.
- **Other gates / 3 gates queued at once:** Refuted as primary cause (`pr26-6923333` stalled `6,447 s` + `3,939 s` solo at `01:04–04:09` AM; `pr23-09fdcaf` ran cleanly with `#24` queued behind it).
- **Julia precompile:** Refuted (`shm-example-3` had `0` Precompiling lines; stalls hit bash `sleep 60`, `crap`, `Pkg.test`).
- **Code Review (`BOX-BUSY-CODE-REVIEW-*`):** Refuted (`crbusy=' ' cr=' '` on all 35 `LOCK-WAIT` stalls).
- **Self-hosted runner vs `sand-host`:** GitHub Actions (`ci.yml`) runs on `ubuntu-latest` (GitHub-hosted), not this box. The `53.1%` CPU node process (`pid 863434`) in `baseline10/runs.tsv` is `/exec-daemon/node /opt/sand/sand-host/host-main.cjs` (the sandbox daemon itself).
- **External ~30-minute pollers / heartbeats:** Strong match — wake-to-wake median `30.1 min` during unattended hours matches periodic external status polls waking the suspended sandbox for `2–3 min` before auto-suspend re-engages.

---

## 3. Ranked Hypotheses & Predictions

| Rank | Hypothesis | Evidence For / Against | Falsifiable Prediction |
| :---: | :--- | :--- | :--- |
| **H1 (Primary)** | `/opt/sand/sand-host` sandbox idle auto-suspend / microVM pause (~2–3 min after last foreground `exec-daemon` command; ignores `nohup setsid` background processes; woken ~2–3 min every ~30 min by external polls) | **For:** Explains all 6 clock proofs (`wall_age - etime`, `timeout` non-firing, `120–181 s` awake windows, `30.1 min` wake-to-wake, 0 stalls during foreground turns, zero `steal`/`nr_throttled`). | Keeping a lightweight foreground `exec-daemon` command alive eliminates >5 s `d_rt - d_mono` gaps; leaving only `nohup setsid` background work triggers a freeze within 2–3 min. |
| **H2 (Secondary)** | Brief VMM snapshot/checkpoint pause or host memory reclaim on resume (explains short `<600 s` stalls) | **For:** `baseline10` run `01` `22 s` lag had `18 s` missing `etime` + `mem_some=2.04 s` PSI. | `d_rt - d_mono > 2 s` during short stalls accompanied by `mem_some` PSI spike. |
| **H3 (Refuted for long stalls)** | Host CPU overcommit / hypervisor steal or cgroup CPU throttling | **Refuted:** `steal` grew only `10 s` in `6.5 h`, `cgroup nr_throttled=0`, and `/proc/uptime` itself froze. | Would show high `steal` or `throttled_usec` while `CLOCK_MONOTONIC` kept advancing. |
| **H4 (Refuted)** | Disk I/O saturation, Julia precompile races, multi-gate contention, or CR overlap | **Refuted:** `iowait` +`344 s`, `PSI io=475 s`, solo-gate stalls (`6923333`), 0-precompile stalls, `crbusy=' '`. | Would hit only I/O/precompile steps and keep `CLOCK_MONOTONIC` advancing 1:1 with wall time. |

---

## 4. Cheapest Discriminating Read-Only Checks for UIT / Lead Eng

Run on the UIT box (all read-only, zero heavy CPU, no lock required):

1. **Check 1 — Instant clock-divergence check (<1 s):**
   ```bash
   python3 -c 'import time; print("rt=", time.time(), "mono=", time.monotonic(), "boot=", time.clock_gettime(time.CLOCK_BOOTTIME)); print("uptime=", open("/proc/uptime").read().strip())'
   ps -eo pid,lstart,etime,args | grep -E 'Xvfb|host-main\.cjs|run_gate\.sh' | grep -v grep
   ```
   *(H1 predicts `time.time() - boot_wall_start >> mono` and `lstart` wall age `>> etime`.)*

2. **Check 2 — Sandbox / cgroup / kernel inspection (<5 s):**
   ```bash
   cat /sys/devices/system/clocksource/clocksource0/current_clocksource
   cat /proc/self/cgroup
   cat /sys/fs/cgroup/cpu.max /sys/fs/cgroup/memory.max /sys/fs/cgroup/cgroup.freeze 2>/dev/null || true
   dmesg -T 2>/dev/null | grep -iE 'clocksource|kvm|suspend|freeze|tsc|time|oom|watchdog|hung' | tail -n 50
   tail -n 100 /tmp/sand-box-telemetry.log 2>/dev/null || true
   journalctl -k --since "2026-12-02 07:00" --no-pager 2>/dev/null | tail -n 50 || true
   ```

3. **Check 3 — Instant resource & PSI snapshot (~10 s):**
   ```bash
   vmstat 1 5
   iostat -xz 1 3 2>/dev/null || true
   cat /proc/pressure/cpu /proc/pressure/io /proc/pressure/memory
   ```

4. **Check 4 — Definitive 10-minute A/B test (zero CPU):**
   - Run the upgraded `sampler.py` (logging `d_rt`, `d_mono`, `d_boot`) for **5 min with NO foreground `exec-daemon` command** (H1 predicts a freeze starting at `~2–3 min` where `d_rt >> d_mono`), then **5 min with a foreground `sleep 300` keepalive** (H1 predicts `0` freezes).

---

## 5. Concrete UIT Proposal (Patches for External UIT Scripts)

*Note: UIT owns `/workspace/strata-stress/*/scripts/`. Nothing was modified on the UIT box; UIT applies these patches if approved.*

### 5.1 Upgrade `sampler.py` to Separate VMM Pause from CPU/IO Stalls

```diff
--- a/scripts/sampler.py
+++ b/scripts/sampler.py
@@ -16,13 +16,18 @@ def psi():
         except OSError: pass
     return " ".join(out)
-if not os.path.exists(sf): open(sf, "a").write("epoch\tlag_s\tlocal_time\tflag\tload1\n")
+if not os.path.exists(sf): open(sf, "a").write("epoch\tlag_s\tmono_lag_s\tvmm_pause_s\tlocal_time\tflag\tload1\n")
 if not os.path.exists(pf): open(pf, "a").write("epoch\tlocal_time\tload1/5/15\tpsi_total_s\tiowait_s\tsteal_s\n")
-prev = time.time(); nxt = prev
+prev = time.time(); prev_m = time.monotonic(); nxt = prev
 while True:
-    time.sleep(1.0); now = time.time(); lag = now - prev - 1.0; prev = now
+    time.sleep(1.0); now = time.time(); now_m = time.monotonic()
+    lag = now - prev - 1.0
+    mono_lag = now_m - prev_m - 1.0
+    vmm_pause = max(0.0, (now - prev) - (now_m - prev_m))
+    prev = now; prev_m = now_m
     lt = time.strftime("%H:%M:%S", time.localtime(now))
     if lag > 2.0:
-        open(sf, "a").write(f"{now:.1f}\t{lag:.1f}\t{lt}\t{'BIG' if lag > 5.0 else 'small'}\t{open('/proc/loadavg').read().split()[0]}\n")
+        open(sf, "a").write(f"{now:.1f}\t{lag:.1f}\t{mono_lag:.1f}\t{vmm_pause:.1f}\t{lt}\t{'BIG' if lag > 5.0 else 'small'}\t{open('/proc/loadavg').read().split()[0]}\n")
     if now >= nxt:
         io, st = cpu()
         open(pf, "a").write(f"{now:.1f}\t{lt}\t{'/'.join(open('/proc/loadavg').read().split()[:3])}\t{psi()}\t{io:.1f}\t{st:.1f}\n")
         nxt = now + 10.0
```

### 5.2 Step-Level Stall-Overlap Retry in `run_iso.sh` / `run_gate.sh`

- **Rule:** When any step or mutant exits non-zero AND `logs/stalls.tsv` shows `vmm_pause_s > 5.0` (or `lag_s > 5.0`) overlapping `[start_epoch, end_epoch]`, preserve the failed log as `logs/<name>.stall-attempt1.log`, log `STALL_RETRY <name>`, and re-run **only that step** (max 2 retries). Never alters any test assertion or mutant-kill rule.

### 5.3 Elimination & Interim Mitigation Options

- **Permanent fix:** Migrate Linux UIT off the auto-suspending `/opt/sand/sand-host` sandbox onto a dedicated non-suspending Linux host/VM.
- **Interim workaround (if Check 4 confirms H1):** Disable sandbox idle-suspend for the UIT box OR run a lightweight foreground keepalive (e.g., 60 s heartbeat) while `BOX-BUSY-UI-TESTER.txt` is held.
- **Deferred test-hardening note (future PR, NOT applied in O1):** In `test/test_shm_example.jl:1152`, using `time_ns()` (`CLOCK_MONOTONIC`) instead of `time()` (`CLOCK_REALTIME`) prevents a VMM wall-clock jump from tripping a false timeout while keeping identical deadline semantics.

---

## 6. What Could Not Be Inspected & Impact on O2–O10

- **Could not inspect directly (remote UIT box):** `/tmp/sand-box-telemetry.log`, `/proc/pressure/*`, `/sys/fs/cgroup/*`, `dmesg`, `journalctl`, `/opt/sand/sand-host/host-main.cjs`, and host hypervisor configuration.
- **Estimated before/after impact (estimate):**
  - *Arithmetic:* Removing the `76.6%` frozen time (`18,518 s` out of `24,360 s` on `pr26-f8fc3eb`, `38,622 s` out of `50,440 s` on `#24` `LOCK-WAIT`) cuts `pr26-f8fc3eb` from `24,277 s` (`6.74 h`) to **`~5,760 s` (`1.60 h`)** (estimate) before `O2`–`O6`, and cuts `pr23-07f3142` `mut-A` from `20,949 s` (`5.82 h`) to **`~2,700 s` (`45 min`)** (estimate).
- **Dependency impact on `O2`–`O10`:** Resolving `O1` first (even via interim keepalive after Check 4) immediately removes ~75% of Linux UIT wall time and enables clean, stall-free benchmarking for `O2` (`JOBS=4`/`2`) and `O4` (`--pkgimages=no` on `src/` mutants).
