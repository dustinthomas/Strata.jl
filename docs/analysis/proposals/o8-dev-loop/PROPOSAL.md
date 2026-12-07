# Pre-Push Sanity Check & Local Dev-Loop Design Note

> **Status:** Design note for local developer tooling (`scripts/prepush_check.jl` and `./run.sh prepush`).
> **Scope:** `scripts/prepush_check.jl` is a strictly additive, advisory local sanity check. It never replaces or weakens `./run.sh test`, `./run.sh app`, `./run.sh trim`, `./run.sh crap`, or `.\run.ps1 gauntlet`.

---

## 1. Local Dev-Loop Workflow

During normal development, running fast targeted checks per edit and one cheap pre-push sanity check before full local gating catches common mistakes before spending minutes on full platform suites:

```mermaid
flowchart LR
    EDIT["Edit code and tests"] --> MAP["Run mapped test file"]
    MAP --> PREP["Run ./run.sh prepush"]
    PREP -->|Fail| EDIT
    PREP -->|Pass| LOCAL["Run local Linux or Windows gates"]
    LOCAL -->|Fail| EDIT
    LOCAL -->|Pass| PUSH["Push branch for review"]
```

---

## 2. Consolidated Round Batching & Machine-Readable Verdicts

When multiple review or platform-test findings arrive for the same commit:

1. Collect all blocking review, Linux, and Windows findings into a single checklist ([`templates/round-brief-template.md`](templates/round-brief-template.md)) anchored to one `head_sha`.
2. Address the full checklist in one commit, run `./run.sh prepush`, run the required local gates once, and push once.
3. Optional local/runner verdict summaries can follow [`templates/verdict-event.schema.json`](templates/verdict-event.schema.json) (`PASS`, `FAIL`, `ERROR`, `BLOCKED`).

---

## 3. What `./run.sh prepush` Checks (and Known Limits)

`scripts/prepush_check.jl` runs in **a few seconds** (measured `~2.6 s` in default changed-file mode, `~4.3 s` with `--all` across the repository) using only Julia's `TOML` standard library:

1. **Julia syntax parse (`Meta.parseall`):** Checks changed `.jl` files (diffed against `git merge-base <base> HEAD` plus staged, unstaged, and untracked new files, so a branch behind its base does not inspect base-only files; fails loudly if no base ref can be resolved unless `--all` is passed). Git invocations pass `--no-optional-locks` to avoid optional index locks, though `git diff --name-only` may still refresh `.git/index` stat info while leaving index content and staging untouched.
2. **Unconditional top-level dependency audit (`project-deps`):**
   - Scans unconditional top-level `using`/`import` statements (`:toplevel`, `:block`, `:module`) in `src/*.jl` against `Project.toml [deps]` and in `test/*.jl` against `Project.toml [deps]` + `test/Project.toml [deps]`.
   - Conditional imports inside `if`, `try`, `for`, `while`, `let`, `function`, or macro/quote bodies are ignored; `[extras]`/`[targets]`, `ext/`, `examples/`, and `docs/` are not scanned.
   - An intentional top-level import can be opted out with `# prepush:allow-dep` on the import line or the immediately preceding line.
3. **Whitespace & line endings (whole-file semantics):**
   - Inspects every line of each touched file ("fix the whole file you touch": even a one-line edit fails if the touched file has pre-existing trailing whitespace or a missing EOF newline).
   - Respects `core.autocrlf=true` working-tree normalization on tracked files while still failing CRLF or lone CR in staged/committed blobs, mixed CRLF/LF endings, lone CR, and un-normalized CRLF. Note: an **untracked** CRLF file under `core.autocrlf=true` is flagged until staged (`git add`), after which Git normalizes its index blob to LF and prepush passes (expected for new files on Windows); staged-blob inspection (`git cat-file blob :<path>`) also assumes standard repository paths not starting with `<digit>:` (since Git parses `:1:x.jl` as a stage-1 spec, and `:` is also illegal in filenames on Windows).
4. **`CHANGELOG.md` format:** Validates Keep-a-Changelog 1.1.0 headings and categories.
5. **Commit identity (`identity`):** Checks author/committer names, email validity, author == committer email, and optional `--expected-email` / `--check-project-author` match (redacting full email addresses in output).
6. **Secrets scan:** Scans `TEXT_EXTS` files for high-confidence token/key patterns (with `# prepush:allow-secret` opt-out; automated tests cover all 6 secret patterns and the allow-comment).
7. **Forbidden scratch artifacts:** Flags `rga_export.csv` anywhere in the repo and tracked/staged `.env`, `*.cov`, `*.lcov`, or `*.ppm` files.

---

## 4. Recommended Local Cadence & Verification

```bash
# 1. During iteration: run only the mapped test file from docs/src/dev/invariants_and_testing.md
julia --startup-file=no --project=. test/test_<mapped>.jl

# 2. Once before push (strictly additive fast sanity check;
#    optional identity pinning: --expected-email=<email>, STRATA_PREPUSH_EMAIL, or --check-project-author):
./run.sh prepush

# 3. Run the required local repo gates before pushing:
./run.sh test
```

The standalone Python test suite for `prepush_check.jl` is run directly via:

```bash
python3 test/test_o8_prepush_check.py
```

*(Run directly rather than `python3 -m unittest`, which collides with Python's stdlib `test` package; these Python tests are not wired into `test/runtests.jl` or `./run.sh test`.)*
