# Strata (`Strata.jl`)

Julia `1.12+` GUI and 2D graphics library (runtime binaries via `SDL2_jll` and `FreeType2_jll`; no other package dependencies). Multiple dispatch over `isbits` primitives, zero steady-state frame allocations, and whole-program static compilation (`juliac --experimental --trim=safe`).

Human and AI-assisted contributions follow the same rules. Clone the repository and work on a topic branch. There is no required worktree path and no required branch name.

## Read first

- [CONTRIBUTING.md](CONTRIBUTING.md), including **Contributing with AI agents**
- [Invariants and testing](docs/src/dev/invariants_and_testing.md) (`0 B/frame`, trim, and the test map)
- [UI guardrails](docs/src/dev/ui_guardrails.md)
- [Architecture](docs/src/dev/architecture.md) and [domain ontology](docs/ONTOLOGY.md)
- [REVIEW.md](REVIEW.md) for pull-request verdicts
- [RELEASING.md](RELEASING.md) (releases are maintainer-driven)

## Hard invariants

1. **`isbits` hot paths.** Coordinates are `Float32`. Colors are packed ARGB8888 `UInt32`. Primitives, glyph metrics, vertices, batches, and 36-byte `DrawCommand` structs stay `isbits`.
2. **`0 B/frame`.** `step_demo!`, `begin_frame!`, `end_frame!`, `tessellate!`, `execute!`, and `render_demo!` allocate `0` bytes per steady-state frame (`@allocated == 0`).
3. **No dynamic dispatch on hot paths.** The `code_typed` audit in `test/runtests.jl` checks this.
4. **Trim and dependencies.** `Project.toml` allows only JLL binary dependencies (`SDL2_jll` and `FreeType2_jll`) for SDL2/FreeType; no other runtime `[deps]` are permitted. Revise is a weakdep only, loaded via `ext/StrataReviseExt.jl`, never by the core package or the trimmed binary. Standalone `--trim=safe` builds (`./run.sh trim`, `scripts/package_app.jl`) use a trim-only project with `lib_source = "system"` so JLLs are not loaded and direct system/Win32 `LoadLibraryExW` (`STRATA_LIBFREETYPE`, `build\win-deps`) loading is used. No `Threads.@spawn`, `Task`, or `sleep()` in `@main` entrypoints or SDL/OpenGL loops.
5. **Dependencies point inward only.** The Clean Architecture testset in `test/runtests.jl` enforces the layer map in [docs/src/dev/architecture.md](docs/src/dev/architecture.md).

## Gates

Run `./run.sh test` on every change, then the gates that match it (`./run.sh app`, `./run.sh e2e-ui`, `./run.sh trim` and the example `*-trim` targets, `./run.sh docs`). On Windows, run `.\run.ps1 gauntlet`. The path-to-command map is on the invariants page. CI runs the same checks as the Strata Test Gauntlet (`.github/workflows/ci.yml`) on `ubuntu-latest`.

One concern per pull request. The body contains `Fixes #N` when the pull request closes an issue. Add or update tests. Don't edit `CHANGELOG.md` in feature or fix PRs; add a one-line `Release note:` in the PR description for user-facing changes, and use the `changelog:changed` label for behavior changes. Do not bump `Project.toml` `version`, and do not edit `CHANGELOG.md` or golden images, unless that is the point of the pull request.
