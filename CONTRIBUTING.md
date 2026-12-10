# Contributing to Strata

Thank you for contributing. Strata targets zero steady-state frame allocations (`0 B/frame`) and whole-program static compilation with `juliac --experimental --trim=safe`. Changes need to keep those properties.

## License

Contributions are licensed under the Apache License 2.0. Section 5 of [LICENSE](LICENSE) (Submission of Contributions) is the inbound rule: a contribution you send for inclusion is under this license, with no extra terms, unless you explicitly state otherwise. There is no contributor license agreement.

Report security issues privately as described in [SECURITY.md](SECURITY.md). Community standards are in [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

## Development setup

`Project.toml` sets `julia = "1.12"`. Use Julia 1.12 or newer.

From a clone:

```bash
julia --startup-file=no --project=. -e 'using Pkg; Pkg.instantiate()'
```

That uses the checkout. You do not need `Pkg.add` for local work. The root project `[deps]` contains only `FreeType2_jll` and `SDL2_jll` for runtime binaries (no other package dependencies). Test dependencies live in `test/Project.toml`. Docs dependencies live in `docs/Project.toml`.

Runtime binaries (`FreeType2_jll` and `SDL2_jll`) and fallback TrueType fonts (`assets/fonts/`) satisfy headless CPU runs and default library/font loading for `Pkg.add("Strata")`. However, contributor test runs (`./run.sh test`, `Pkg.test()`) and standalone `--trim=safe` builds (`lib_source = "system"`) require system FreeType/SDL2 packages and a C compiler (`gcc`), and windowed Linux runs require X11/XWayland (plus OpenGL 3.3 drivers for `BACKEND_GL`, and `zenity`/`kdialog`/`python3-gi` for native file dialogs).

On Ubuntu or Debian:

```bash
sudo apt-get install -y libsdl2-dev libfreetype6-dev fonts-dejavu-core gcc
```

Fedora, Rocky Linux, Arch, and openSUSE package names are in [docs/src/reference.md](docs/src/reference.md). Windows FreeType setup is in [docs/src/windows_setup.md](docs/src/windows_setup.md).

## Tests

```bash
./run.sh test
```

That is the full unit, invariant, dependency-rule, and static-dispatch suite.

Also run the checks that match the change:

- `./run.sh app` for golden images and the headless CPU zero-allocation check.
- `./run.sh trim` for a `juliac --experimental --trim=safe` build and smoke test.
- `./run.sh e2e-ui` for the deterministic UI replay.
- `./run.sh docs` when documentation or docstrings change.

## Pull requests

- Add or update tests for every change.
- Steady-state frames stay at `0 B/frame` (`@allocated == 0` for `begin_frame!`, `end_frame!`, `tessellate!`, `execute!`, and `render_demo!`).
- Code on the trim path stays trim-safe: no dynamic dispatch on that path, and no `Threads.@spawn`, `Task`, or `sleep()` in `@main` entrypoints or SDL/OpenGL event loops.
- Coordinates are `Float32`. Colors are packed ARGB8888 `UInt32`. Primitives, glyph metrics, vertices, batches, and the 36-byte `DrawCommand` stay `isbits`.
- Don't edit `CHANGELOG.md` in feature or fix PRs; add a one-line `Release note:` in the PR description for user-facing changes, and use the `changelog:changed` label for behavior changes. Do not edit `Project.toml` `version` except in a release pull request ([RELEASING.md](RELEASING.md)).
- Keep `jldoctest` examples headless: no SDL window and no OpenGL context. Put each exported symbol's docstring in the one `src/*.jl` file that defines it.

The Clean Architecture dependency rule is enforced by the test suite in `test/runtests.jl`. Layout of the layers is described in [docs/src/dev/architecture.md](docs/src/dev/architecture.md).

## Contributing with AI agents

The rules are the same for a person or an agent. Do not assume a private worktree layout, an issue tab, or a maintainer-only review bot.

Point the agent at this repository. It should read this file, [AGENTS.md](AGENTS.md), [REVIEW.md](REVIEW.md), and [docs/src/dev/architecture.md](docs/src/dev/architecture.md). The published guide is [Contributing with AI agents](docs/src/dev/contributing_with_agents.md). The `0 B/frame` and trim invariants, the path-to-command map, and the production-file-to-test map are in [docs/src/dev/invariants_and_testing.md](docs/src/dev/invariants_and_testing.md). UI authoring rules are in [docs/src/dev/ui_guardrails.md](docs/src/dev/ui_guardrails.md).

The agent must keep steady-state frames at `0 B/frame` and keep `juliac --experimental --trim=safe` green. Hot-path types stay `isbits`. Dependencies point inward only. Do not bump `Project.toml` `version`, and do not edit `CHANGELOG.md` or golden images, unless the pull request is explicitly for that.

Run `./run.sh test`, then the gates that match the change: `./run.sh app`, `./run.sh trim` and the example `*-trim` targets, `./run.sh e2e-ui`, and `./run.sh docs` when documentation changes. Run `./run.sh crap` when Core complexity changes. Run `./run.sh mutate <src/file.jl>` only when the change claims mutation-hardening. On Windows, run `.\run.ps1 gauntlet`. GitHub Actions runs the same checks as the Strata Test Gauntlet (`.github/workflows/ci.yml`) on `ubuntu-latest`.

One concern per pull request. The body contains `Fixes #N` when it closes an issue. Add or update tests. Don't edit `CHANGELOG.md` in feature or fix PRs; add a one-line `Release note:` in the PR description for user-facing changes, and use the `changelog:changed` label for behavior changes. Review follows [REVIEW.md](REVIEW.md): `APPROVE` or `CHANGES REQUESTED`.
