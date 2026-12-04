# O8 Proposal: Parallel CR/CI/Windows, Consolidated Round Batching, and Event-Driven Verdict Handoffs

> **Status:** Proposal for outside-repo agentic orchestration, Lead Eng, and UIT/Windows runners.
> **Constraint:** No skills, sweep routines, `~/.grok`, `~/.gemini`, or `herdr` configurations were modified in this branch. Only the strictly additive repo script `scripts/prepush_check.jl` and `./run.sh prepush` live in the repository.

---

## 1. Evidence & Latency Breakdown

Measured timestamps and commit/brief counts from PR `#26` (`~39.1 h` total, `19` briefs, `23` first-parent commits) and PR `#23`/`#24` show that **`~11.8 hours` of pure non-compute / avoidable-round-trip latency** came from four sources:

1. **Serial gate pipeline (`CR -> Linux UIT -> Windows -> Lead Eng`):**
   - Static CR review needs zero UIT lock and can run in parallel with GitHub CI immediately on push.
   - Windows can run in parallel with Linux UIT as soon as CR static review returns `APPROVE` and CI is green (avoiding wasted Windows compute on rejected code while removing `1-2 h` of serial Windows wait from the critical path).
2. **Fragmented briefs within a single round:**
   - On Dec 3 (`13:46-14:06`), four separate briefs (`fix26-1350.txt`, `fix26-1405-addendum.txt`, `fix26-1410-addendum2.txt`, `fix26-1415-second.txt`) arrived over 20 minutes, causing two back-to-back full dev verifications (`8a83738` and `f8fc3eb`, `22 min` apart).
3. **Missing local shift-left sanity checks:**
   - `6923333 -> 0761559` burned `~3 h` on a `Pkg.test()` restricted `JULIA_LOAD_PATH` stdlib failure (`TOML`/`LinearAlgebra` missing from `test/Project.toml`) that `./run.sh test` did not catch locally.
4. **Polling & turn-wakeup gaps:**
   - `9b733cd` waited `1h 52m` (`05:19 -> 07:11`) for UIT pickup, `43 m` (`13:02 -> 13:45`) for UT-18 audit after auto-REPORT, and `5h 53m` (`22:08 -> 04:01`) between corrected verdict and a 1-line `30.0 -> 120.0` fix.

---

## 2. Parallel CR / CI / Linux UIT / Windows Topology

```mermaid
flowchart LR
    PUSH["Dev pushes commit<br/>(after ./run.sh prepush)"] --> CR["CR Static Review<br/>(zero lock)"]
    PUSH --> CI["GitHub CI<br/>(sharded O7)"]
    CR -->|APPROVE| PAR{{"Parallel Platform Gates"}}
    CI -->|Green| PAR
    CR -->|CHANGES REQUESTED| BATCH["Consolidate into 1 round brief"]
    CI -->|Red| BATCH
    PAR --> UIT["Linux UIT Gate<br/>(O2 FIFO + O3/O4)"]
    PAR --> WIN["Windows Gate<br/>(O5/O10)"]
    UIT -->|verdict-event.json| MERGE{"All Gates Green?"}
    WIN -->|verdict-event.json| MERGE
    MERGE -->|No| BATCH
    BATCH --> PUSH
    MERGE -->|Yes| LE["Lead Eng / Merge"]
```

**Execution rules:**
- **On push:** Launch `CR Static Review` and `GitHub CI` concurrently.
- **Gate for Windows & UIT:** Trigger `Windows` once `CR == APPROVE` and `CI == green` (or immediately in parallel with `Linux UIT` when both are ready) so Windows never wastes compute on CR-rejected commits and never sits serially behind Linux UIT.
- **On any failure:** Wait for the active parallel batch (`CR` + `CI`, or `UIT` + `Windows`) to finish or reach a deterministic verdict, then merge all findings into **one** consolidated brief before waking the dev agent.

---

## 3. Consolidated Single-Checklist Round Batching

Replace fragmented addendum briefs with a single round brief per review/gate cycle using [`templates/round-brief-template.md`](templates/round-brief-template.md):

1. Coordinator/Lead Eng assigns a monotonic `round_id` (e.g., `pr26-r4`) anchored to one `head_sha`.
2. Coordinator collects:
   - CR static findings (`file:line`),
   - CI failures (with job/shard),
   - UIT `FAIL` / surviving mutants (with `Test Failed` vs `Error During Test`),
   - Windows findings.
3. Dev agent addresses the entire checklist in **one** commit, runs targeted mapped tests during edits, runs `./run.sh prepush --check-project-author` (strictly additive) once before final gating, runs the required local gate once, and pushes once.

---

## 4. Targeted Dev-Loop + Strictly Additive `./run.sh prepush`

`scripts/prepush_check.jl` (invoked via `./run.sh prepush`) is **strictly additive**: it never replaces or weakens `./run.sh test`, `./run.sh app`, `./run.sh trim`, `./run.sh crap`, or platform gates. It fails early (measured `~2.4 s` in default changed-file mode, `~3.9 s` with `--all`) on:

1. Julia syntax parse errors (`Meta.parseall`) on changed `.jl` files (diffed against `git merge-base <base> HEAD` plus staged/unstaged/untracked files, so branches behind base do not check base-only files)
2. Sandboxed `Project.toml` & `test/Project.toml` unconditional top-level dependency audit (ignores conditional imports inside `if`/`try`/`for`/`while`/`let`/`function`; supports `# prepush:allow-dep` on the import line or immediately preceding line)
3. Merge conflict markers, CRLF line endings, trailing whitespace in code/config files, or missing EOF newlines
4. `CHANGELOG.md` Keep-a-Changelog format errors
5. Invalid/mismatched commit author/committer identity or placeholder domains (`--check-project-author` / `--expected-email`)
6. High-confidence secrets (tokens, private keys)
7. Forbidden scratch artifacts (`rga_export.csv` anywhere; `.env`, `*.cov`, `*.lcov`, `*.ppm`, `BOX-BUSY*` tracked or staged)

Recommended dev cadence:
```bash
# During iteration: run only the mapped test file from docs/src/dev/invariants_and_testing.md
julia --startup-file=no --project=. test/test_<mapped>.jl

# Once before push (strictly additive fast gate):
./run.sh prepush --check-project-author

# Then run the required repo gates before pushing:
./run.sh test
```

---

## 5. Event-Driven Verdict Handoff & Sweep-Routine Decoupling

Instead of waiting for 10-minute sweep pollers or manual log reconstruction (`43 m` to `5h 53m` gaps):

1. On `GATE-DONE`, the UIT runner (and Windows runner wrapper) writes a machine-readable JSON verdict conforming to [`templates/verdict-event.schema.json`](templates/verdict-event.schema.json) atomically (`tmp -> rename`).
2. The coordinator/shepherd event watcher wakes immediately on file creation/update (`inotify` / `Queue-Notify`), avoiding multi-hour idle gaps while keeping the sweep routine solely as a fallback safety net.

---

## 6. Ownership & What Remains Outside This Branch

| Component | Owner | Applied in `perf/o8-dev-loop`? |
| :--- | :--- | :--- |
| `scripts/prepush_check.jl` & `./run.sh prepush` | Repo (`perf/o8-dev-loop`) | Yes (implemented + tested) |
| Parallel CR/CI/Windows coordinator rules & herdr tab layout | Coordinator / Shepherd config (`~/.gemini`, `~/.grok`, `herdr`) | No (proposal only) |
| Sweep/poller decoupling & `verdict-event.json` emission | UIT runner & Shepherd scripts | No (proposal + JSON schema only) |
| Consolidated brief workflow | Lead Eng / Coordinator | No (proposal + template only) |
