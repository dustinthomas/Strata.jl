# Releasing Strata

Releases are cut only when the maintainer asks, from a green `master`.

## Rules
- Only a release PR changes `version` in `Project.toml` or edits `CHANGELOG.md`. Fix and feature PRs never do.
- Unfinished work stays unexported or behind a flag, so `master` is always releasable.
- Semver before 1.0: a breaking change bumps the minor version (0.1 → 0.2), and everything else bumps the patch.

## Steps
1. Confirm CI is green on `master` (tests, goldens, zero allocations, `--trim`).
2. Build the `CHANGELOG.md` entry from the PRs merged since the last tag, grouped as Breaking, Added, Fixed and Changed, each with its PR and issue link.
3. Open one release PR with the version bump and the changelog entry, then merge it after CI passes.
4. Comment `@JuliaRegistrator register` on the merge commit, with the release notes. Registrator is comment-triggered. Nothing in CI registers the package.
5. Once the General registry PR merges, TagBot (`.github/workflows/TagBot.yml`) creates the tag and the GitHub release. Never tag by hand. TagBot reads the `DOCUMENTER_KEY` secret, which is not set up yet.
6. Check that Documenter deployed the `stable` docs and this version's docs.

## Automation already in the repo
- `.github/workflows/TagBot.yml` runs JuliaRegistries TagBot on `ubuntu-latest`. After registration it creates the tag and the GitHub release. It does not register the package. The `DOCUMENTER_KEY` secret it uses is not set up yet.
- `.github/workflows/CompatHelper.yml` runs CompatHelper weekly on `ubuntu-latest`. It opens compatibility-bound pull requests. It does not register the package. It also uses `DOCUMENTER_KEY`, which is not set up yet.

## Before the first release
- `[compat]` for Julia is `1.12`. The package has no Julia package dependencies. Add a `[compat]` bound for each dependency if one is introduced. Test-only `Test` compat lives in `test/Project.toml`.
- Set up a `DOCUMENTER_KEY` deploy key. It is not configured yet, so TagBot cannot tag or publish a release and CompatHelper cannot open pull requests that trigger CI.
- Make the repo public.
