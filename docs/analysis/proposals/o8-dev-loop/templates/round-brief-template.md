# Consolidated Round Brief Template (`<pr>-r<N>`)

- **PR / Branch:** `#<PR>` (`<branch>`)
- **Base Commit (`head_sha`):** `<sha>`
- **Round ID:** `<pr>-r<N>`
- **Sources Consolidated:** CR Static (`<status>`) | GitHub CI (`<status>`) | Linux UIT (`<status>`) | Windows (`<status>`)

## Blocking Checklist (fix all items in ONE commit)

### 1. CR / Architecture / Invariant Findings
- [ ] `<file>:<line>` — `<finding and exact required fix>`

### 2. CI / Unit / Platform Failures
- [ ] `<job/shard>` — `<command and failing assertion>`

### 3. Linux UIT Surviving Mutants (only `Test Failed` counts as kill)
- [ ] `<mutant_id>` (`<file>:<line>`) — `<mutation summary and needed assertion>`

### 4. Windows Failures
- [ ] `<step>` — `<error and fix>`

## Verification Before Push (Dev Agent)
1. Run targeted mapped tests during edits (`docs/src/dev/invariants_and_testing.md`).
2. Run additive fast sanity check: `./run.sh prepush --check-project-author`
3. Run required local gates once after all fixes are complete.
4. Push once and reply with `head_sha`, exact commands + exit codes, and checklist item mapping.
