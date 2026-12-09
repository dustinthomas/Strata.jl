```@meta
CurrentModule = Strata
```

# [Contributing with AI Agents](@id dev_contributing_agents)

This repository welcomes human and AI-assisted contributions. The rules are the same either way. Do not assume a private worktree layout, an issue tab, or a maintainer-only review bot.

## Point an agent at the repository

Clone normally and work on a topic branch in that clone, or in the contributor's own worktree. There is no required sibling checkout path and no required branch name.

Read these before editing:

- [`CONTRIBUTING.md`](https://github.com/dustinthomas/Strata.jl/blob/master/CONTRIBUTING.md)
- [`AGENTS.md`](https://github.com/dustinthomas/Strata.jl/blob/master/AGENTS.md) (short project instructions for an agent)
- [`REVIEW.md`](https://github.com/dustinthomas/Strata.jl/blob/master/REVIEW.md)
- [Architecture & Internals](@ref dev_architecture)
- [Invariants & Testing](@ref dev_invariants)
- [UI & Layout Guardrails](@ref dev_ui_guardrails)

## Constraints

- Steady-state frames allocate `0` bytes (`@allocated == 0` for `begin_frame!`, `end_frame!`, `tessellate!`, `execute!`, and `render_demo!`).
- `juliac --experimental --trim=safe` stays green on the trim path.
- No dynamic dispatch on that path, and no `Threads.@spawn`, `Task`, or `sleep()` in `@main` entrypoints or SDL/OpenGL loops.
- Hot-path types stay `isbits` (`Float32` coordinates, packed ARGB8888 `UInt32` colors, 36-byte `DrawCommand`).
- Dependencies point inward only. `test/runtests.jl` enforces that.
- Do not bump `Project.toml` `version`, and do not edit `CHANGELOG.md` or golden images, unless the pull request is explicitly for that.

## What to run

Always run `./run.sh test`. Then run the checks that match the change. The path and claim map is on [Invariants & Testing](@ref dev_invariants).

- `./run.sh app` for golden images and the headless CPU zero-allocation check.
- `./run.sh trim` and the example `*-trim` targets when examples or the trim path change.
- `./run.sh e2e-ui` for UI behavior.
- `./run.sh docs` when documentation or docstrings change. The docs build uses `warnonly = false`.
- `./run.sh crap` when Core complexity changes. `./run.sh mutate <src/file.jl>` only when the change claims mutation-hardening.
- On Windows, `.\run.ps1 gauntlet`. See [Windows Setup](../windows_setup.md) and the Windows notes in [Feature Catalog](../reference.md).
- GitHub Actions runs the same idea as the Strata Test Gauntlet (`.github/workflows/ci.yml`) on `ubuntu-latest`, plus an informational-only `windows-latest` matrix in `.github/workflows/cross-platform.yml` (`continue-on-error: true`; GitHub Actions is never a merge gate—testing on real Windows machines is the gate).

UI changes also follow [UI & Layout Guardrails](@ref dev_ui_guardrails): disabled widgets dim, text on accent uses the contrast helper, modals are opaque, and Dark, Light, Compact, disabled, and dialog states are inspected before the work is called done.

## Pull requests

- One concern per pull request.
- The body contains `Fixes #N` when the pull request closes an issue.
- Add or update tests.
- A changelog bullet is only for a user-facing change.
- Review follows [`REVIEW.md`](https://github.com/dustinthomas/Strata.jl/blob/master/REVIEW.md): the verdict is `APPROVE` or `CHANGES REQUESTED`.

## Where to read more

Architecture and the domain ontology, the ADRs, and the milestone specs (historical design notes) are linked from [Architecture & Internals](@ref dev_architecture). Releases are maintainer-driven ([`RELEASING.md`](https://github.com/dustinthomas/Strata.jl/blob/master/RELEASING.md)).
