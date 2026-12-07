# Consolidated Round Brief Template (`<pr>-r<N>`)

- **PR / Branch:** `#<PR>` (`<branch>`)
- **Base Commit (`head_sha`):** `<sha>`
- **Round ID:** `<pr>-r<N>`
- **Sources Consolidated:** Static Review (`<status>`) | Linux Local (`<status>`) | Windows Local (`<status>`)

## Blocking Checklist (fix all items in ONE commit)

### 1. Review / Architecture / Invariant Findings
- [ ] `<file>:<line>` — `<finding and exact required fix>`

### 2. Unit / Platform Failures
- [ ] `<suite/platform>` — `<command and failing assertion>`

### 3. Windows Failures
- [ ] `<step>` — `<error and fix>`

## Verification Before Push
1. Run targeted mapped tests during edits (`docs/src/dev/invariants_and_testing.md`).
2. Run additive fast sanity check: `./run.sh prepush` (add `--expected-email=<email>`, `STRATA_PREPUSH_EMAIL`, or `--check-project-author` when pinning a specific author identity)
3. Run required local gates once after all fixes are complete.
4. Push once and reply with `head_sha`, exact commands + exit codes, and checklist item mapping.
