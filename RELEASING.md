# Releasing Strata

Releases are cut only when the maintainer asks, from a green `master`.

## Rules
- Only a release PR changes `version` in `Project.toml` (and `[compat]`, if needed) or edits `CHANGELOG.md`. Feature and fix PRs never do.
- Feature and fix PRs record user-facing changes with an optional one-line `Release note:` in the PR description. Add the `changelog:changed` label when a PR changes behavior users will notice.
- Unfinished work stays unexported or behind a flag, so `master` is always releasable.

## Package versioning
- Versions are Julia SemVer (`MAJOR.MINOR.PATCH`) in `Project.toml`. Git tags are `vX.Y.Z`.
- Before 1.0 (`0.x.y`): a breaking change bumps the minor version (`0.2` → `0.3`); new features and fixes bump the patch (`0.2.0` → `0.2.1`).
- From 1.0 on: breaking → major, new feature → minor, fix → patch. `1.0.0` is declared intentionally, in its own release.
- Tags are created only by TagBot, after the General registry PR merges. Never tag by hand.

## Documentation versioning (Documenter.jl)
- `deploydocs` in `docs/make.jl` sets `versions = ["stable" => "v^", "v#.#", "dev" => "dev"]`, `devbranch = "master"`, and `push_preview = false`.
  - `stable` points to the newest release. `v#.#` keeps the latest patch of each minor series, which matters before 1.0. `dev` follows `master`.
- `.github/workflows/docs.yml` sets `cancel-in-progress: ${{ !startsWith(github.ref, 'refs/tags/') }}`, so tag runs are never cancelled by each other while branch and PR runs still cancel superseded builds.
- **`DOCUMENTER_KEY` trigger requirement:** pushes and releases made with the default `GITHUB_TOKEN` do not trigger other workflows. TagBot pushes the `vX.Y.Z` tag with a write-enabled SSH deploy key stored in the `DOCUMENTER_KEY` secret, and creates the GitHub Release with `GITHUB_TOKEN`. The tag push triggers `.github/workflows/docs.yml` (versioned docs) and `.github/workflows/release.yml` (release bundles). `release.yml` waits until that Release is published (a draft does not count), then uploads the bundles onto it. Release creation stays with TagBot. No personal access token is required. If the tag was not pushed with `DOCUMENTER_KEY`, run both workflows by hand (`workflow_dispatch`).

## Release notes
- `CHANGELOG.md` follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/): `## [Unreleased]` plus `## [X.Y.Z] - YYYY-MM-DD` headings, with sections in this order (omit empty ones): `Breaking`, `Added`, `Changed`, `Deprecated`, `Fixed`, `Security`, `Removed`.
- Every PR labeled `changelog:changed` goes under `Changed`, with a one-line note on what users see differently.
- The bottom of the file keeps compare links in the form `[X.Y.Z]: https://github.com/dustinthomas/Strata.jl/compare/vPREV...vX.Y.Z`, and `[unreleased]` compares the latest tag to `HEAD`. If the previous version has no tag, use its release commit instead.
- The GitHub Release body is synced from the matching `CHANGELOG.md` section instead of keeping TagBot's raw list of merged PRs.

## Steps
1. Confirm CI is green on `master` (tests, goldens, zero allocations, `--trim`).
2. Pick the next version using the rules under **Package versioning**.
3. Build the `CHANGELOG.md` entry from the PRs merged since the last tag: their `Release note:` lines, `changelog:changed` labels, and PR titles. Group the bullets in the Keep a Changelog order above, each with its PR and issue link, and update the compare links.
4. Open one release PR with the version bump (and any `[compat]` update) and the changelog entry, then merge it after CI passes.
5. Comment `@JuliaRegistrator register` on the merge commit, with the release notes. Registrator is comment-triggered. Nothing in CI registers the package.
6. Once the General registry PR merges, TagBot (`.github/workflows/TagBot.yml`) creates the `vX.Y.Z` tag and the GitHub release. Never tag by hand.
7. Post-release verification:
   - `gh-pages` has a `vX.Y.Z` folder built from the tagged commit, and `stable` (and `vX.Y`, if present) points to it.
   - The release bundles are attached to the GitHub Release by `.github/workflows/release.yml`, which the `v*` tag push starts. The workflow waits until TagBot's Release is published (a draft does not count), then uploads the archives. If they are missing, re-run Release Bundles with `workflow_dispatch` on the tag after the Release exists (the workflow does not create a Release).
   - The GitHub Release body matches the `CHANGELOG.md` section for `X.Y.Z`; edit it if it still shows TagBot's raw PR list.

## Automation already in the repo
- `.github/workflows/TagBot.yml` runs JuliaRegistries TagBot on `ubuntu-24.04`. After registration it creates the tag and the GitHub release. It does not register the package. It uses `GITHUB_TOKEN` to publish the Release and `DOCUMENTER_KEY` (a write-enabled SSH deploy key) to push the tag. The deploy key is what lets TagBot tag commits that touch workflow files, and what starts the docs and release-bundle workflows. A personal access token is not required.
- `.github/workflows/CompatHelper.yml` runs CompatHelper weekly on `ubuntu-24.04`. It opens compatibility-bound pull requests. It does not register the package. It uses `GITHUB_TOKEN` and optionally `DOCUMENTER_KEY` (`COMPATHELPER_PRIV`).
- `.github/workflows/docs.yml` builds the docs and deploys `dev`, versioned, and `stable` docs to `gh-pages` on pushes to `master` and `v*` tags.
- `.github/workflows/release.yml` (Release Bundles) packages Linux bundles on a `v*` tag push, or on `workflow_dispatch` with a tag. The upload job waits for the GitHub Release that TagBot published and attaches the archives to it. It does not create a Release.

## Packaging & compat notes
- `[compat]` in `Project.toml` sets `julia = "1.12"` plus bounds for the JLL runtime dependencies (`SDL2_jll`, `FreeType2_jll`) and the `Revise` weakdep. Test-only `Test` compat lives in `test/Project.toml`.
- If `DOCUMENTER_KEY` is configured as a deploy key, TagBot can also tag commits that touch workflow files and CompatHelper PRs can trigger CI.
