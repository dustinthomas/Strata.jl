# O5: Remove exact-duplicate CI runs

Only runs with an identical command, environment and commit are removed. Runs that are merely similar are kept.

## Removed

| Run | Why it is an exact duplicate |
| :-- | :-- |
| `ci.yml` step `./run.sh docs` | `.github/workflows/docs.yml` runs the same `./run.sh docs` on the same triggers (`push`, `pull_request`, `workflow_dispatch`), on `ubuntu-latest` with Julia 1.12. |
| `ci.yml` line running `test/test_showcase_example.jl` | `test/runtests.jl` already includes `test_showcase_example.jl`, so `./run.sh test` and `Pkg.test()` cover it in the same project environment. |
| `cross-platform.yml` on `push` and `pull_request` | It only runs `ubuntu-latest` (`Pkg.test()`, `./run.sh trim`, `./run.sh gallery-trim`), which `ci.yml` already runs on every push and pull request. It stays available through `workflow_dispatch` until Windows and macOS runners are enabled. |

## Kept (similar, not identical)

- `ci.yml` `./run.sh test` and `./run.sh test-png-bounds` stay. `Pkg.test()` uses a sandboxed `JULIA_LOAD_PATH`, runs from `test/` and passes `--check-bounds=yes`, whereas `./run.sh test` does not, so they are not the same run.
- The example test files that `ci.yml` runs one by one (`test_shm_example.jl` and the other example suites) stay, because `test/runtests.jl` does not include them.

## Repository settings checked (read-only)

`master` has no branch protection. The only ruleset, "master protection", forbids deletion and non-fast-forward pushes and requires a pull request with 0 approvals. It has no required status checks, so the "Cross-Platform Matrix" workflow is not a required check and making it manual-only does not block merging.
