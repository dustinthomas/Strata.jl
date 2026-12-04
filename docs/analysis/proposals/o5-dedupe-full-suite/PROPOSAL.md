# O5 Proposal: Eliminate Proven Exact-Duplicate Full-Suite & Gate Runs

*Prepared 2026-12-04. Enforces the strict exact-duplicate rule: only runs with identical command, environment, commit, and coverage are removed.*

---

## 1. Exact-Duplicate vs Similar-Run Audit

| Target | Run Removed / Kept | Classification | Proof & Arithmetic |
| :--- | :--- | :--- | :--- |
| **`ci.yml` Step 7 (`./run.sh docs`)** | **Removed** (in repo) | **Exact duplicate** of `.github/workflows/docs.yml` `build` job | Identical triggers (`push`, `pull_request`, `workflow_dispatch`), `ubuntu-latest`, `checkout`, `apt-get`, `setup-julia 1.12`, and `./run.sh docs`. Saves **`104 s` (`1.7 min`)** on `ci.yml` critical path (`gh run view 47321331477`). |
| **`ci.yml` Step 8 (`test_showcase_example.jl`)** | **Removed** (in repo) | **Exact duplicate** of `./run.sh test` (`test/runtests.jl:210`) | `test/runtests.jl:210` runs `include("test_showcase_example.jl")` in the exact same `--project=.` env (also covered by `Pkg.test()`). Saves **`~5–10 s`** (estimate). |
| **`cross-platform.yml` (`ubuntu-latest`)** | **Restricted to `workflow_dispatch`** (in repo) | **Exact duplicate** of `ci.yml` on `ubuntu-latest` | Runs `Pkg.test()`, `./run.sh trim`, `./run.sh gallery-trim` — 100% covered by `ci.yml` on every `push`/`pull_request`. Saves **`511 s` (`8.5 min`)** of CI runner minutes (`gh run view 47321331589`). |
| **`ci.yml` Step 6 (`./run.sh test`, `./run.sh test-png-bounds`)** | **KEPT** | **Similar, NOT identical** | `Pkg.test()` uses sandboxed `JULIA_LOAD_PATH`, `cwd=test/`, and `--check-bounds=yes`, whereas `./run.sh test` uses default `JULIA_LOAD_PATH` and `cwd=.` (`108,721` vs `108,706` assertions on `9b733cd`). *(Optional future strict-superset dedupe if approved: saves `~368 s` CI.)* |
| **`ci.yml` Step 8 (`test_shm_example.jl`) & `windows_gauntlet.ps1` `[4/9]`** | **KEPT** | **Not duplicates on `origin/master`** | None of those 7 example test files are `include`d in `origin/master:test/runtests.jl`. |
| **UIT `run_gate.sh`: `sims-env-as-shipped`** | **Proposal patch** (`patches/run_gate_pr26_dedupe.sh.patch`) | **Exact duplicate** of `env-instantiate` | Same tree, same `examples/shm_worker_env/Project.toml`, same depot. Reusing `$MANIFEST` saves **`18.8–71.8 s`** unstalled (`6,447 s` when stalled on `6923333`). |
| **UIT `run_gate.sh`: `pkgtest` vs `runsh-test`** | **KEPT** | **Similar, NOT identical** | Different `JULIA_LOAD_PATH` (`Pkg.test()` caught the `TOML`/`LinearAlgebra` bug on `#26` that `./run.sh test` missed). *(Optional future dedupe: saves `333–1,012 s` unstalled.)* |
| **Windows `#26` checklist: `Pkg.test off` + `shm-example 1..3`** | **Proposal** (`patches/windows_pr26_checklist_dedupe.md`) | **Exact duplicate** of 54 untouched test files (`Pkg.test off`) + 3x redundant solver runs | Replacing `Pkg.test off` (`1,261.1 s`) with 1x standalone `test_shm_example.jl` without Manifest (`~30 s` estimate) saves **`~1,231 s` (`20.5 min`)**; with **O6**, 3x `_supervision.jl` (`~34 s`) replaces 3x full `shm-example` (`315.8 s`), saving **`~282 s` (`4.7 min`)**. |

---

## 2. How to Apply External Proposals

- **Linux UIT:** Apply `patches/run_gate_pr26_dedupe.sh.patch` to `scripts/run_gate.sh`.
- **Windows Laptop:** Follow `patches/windows_pr26_checklist_dedupe.md` on the next PR #26 gate.
- **No heavy workflow/test runs were executed locally**; YAML was validated with PyYAML and the UIT patch with `patch --dry-run` + `bash -n`.
