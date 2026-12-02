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

That uses the checkout. You do not need `Pkg.add` for local work. The root project has no `[deps]` section. Test dependencies live in `test/Project.toml`. Docs dependencies live in `docs/Project.toml`.

System libraries are the same ones named in the [README](README.md):

- Text needs FreeType on every backend, including headless CPU, plus a TrueType font such as DejaVu Sans or Noto Sans.
- A window needs SDL2. The OpenGL backend needs OpenGL 3.3.
- A native executable also needs a C compiler (`gcc`).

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
- Add a changelog bullet only when the change is user-facing. Test-only changes get no bullet. Do not edit `Project.toml` `version` except in a release pull request ([RELEASING.md](RELEASING.md)).
- Keep `jldoctest` examples headless: no SDL window and no OpenGL context. Put each exported symbol's docstring in the one `src/*.jl` file that defines it.

The Clean Architecture dependency rule is enforced by the test suite in `test/runtests.jl`. Layout of the layers is described in [docs/src/dev/architecture.md](docs/src/dev/architecture.md).
