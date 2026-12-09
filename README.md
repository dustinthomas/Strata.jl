<p align="center"><img src="docs/src/assets/logo.png" alt="Strata logo" width="220"></p>

# Strata

[![CI](https://github.com/dustinthomas/Strata.jl/actions/workflows/ci.yml/badge.svg)](https://github.com/dustinthomas/Strata.jl/actions/workflows/ci.yml)
[![Coverage](https://codecov.io/gh/dustinthomas/Strata.jl/graph/badge.svg)](https://codecov.io/gh/dustinthomas/Strata.jl)
[![Docs](https://img.shields.io/badge/docs-stable-blue.svg)](https://dustinthomas.github.io/Strata.jl/stable/)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![Julia 1.12+](https://img.shields.io/badge/Julia-1.12+-9558B2.svg)](https://julialang.org/)

> [!WARNING]
> **Pre-release.** Strata.jl is an early pre-release (0.x) moving quickly toward a stable 1.0. It is not yet recommended for production use: expect bugs, breaking changes, and frequent updates. Bug reports and feature requests are welcome on the [issue tracker](https://github.com/dustinthomas/Strata.jl/issues).

Strata is a Julia 1.12+ library for immediate-mode windows and 2D drawing. You describe widgets and shapes each frame; Strata lays them out, keeps widget state, and draws the same command list with a software rasterizer or with OpenGL 3.3. SDL2 and FreeType 2 binaries are provided automatically via `SDL2_jll` and `FreeType2_jll` (with no other package dependencies). A program can also be compiled to a native executable with `juliac --experimental --trim=safe`.

<p align="center"><img src="docs/src/assets/manual/app_demo.png" alt="Interactive demo: controls, a live plot, and a layout workspace" width="720"></p>

## Install

Julia 1.12 or newer is required (`Project.toml` sets `julia = "1.12"`; CI runs Julia 1.12 as required and Julia 1.13 as allowed-to-fail). Install from the General registry:

```julia
using Pkg
Pkg.add("Strata")
```

`SDL2_jll` and `FreeType2_jll` are installed automatically. To use a custom local build of SDL2 or FreeType instead of the JLL artifacts, install `Preferences` and set the `libfreetype_path` / `libsdl2_path` preferences on `FreeType2_jll` and `SDL2_jll`, then **restart Julia** for the change to take effect:

```julia
using Pkg
Pkg.add("Preferences")
using Preferences, Strata
set_preferences!(Strata.FreeType2_jll, "libfreetype_path" => "/path/to/libfreetype.so.6"; force = true)
set_preferences!(Strata.SDL2_jll, "libsdl2_path" => "/path/to/libSDL2-2.0.so.0"; force = true)
# Restart Julia after setting these compile-time preferences.
```

System TrueType fonts (such as DejaVu Sans or Noto Sans on Linux) are used for text when installed, falling back to the bundled DejaVu Sans / DejaVu Sans Mono fonts in [`assets/fonts/`](assets/fonts/) (`assets/fonts/LICENSE`; Regular and Mono only, with bold falling back to Regular). This bundled fallback works out of the box for `Pkg` installs, `scripts/package_app.jl` bundles, and binaries run in-place from `build/`; standalone `--trim=safe` binaries distributed on their own require system fonts or `assets/fonts/` staged beside or one directory above the executable. The OpenGL backend needs OpenGL 3.3. Building a native executable also needs a C compiler (`gcc`).

Fedora, Rocky Linux, Arch, and openSUSE package names are in the [reference catalog](docs/src/reference.md). The CPU rasterizer can run with `--headless` and no display. Windows FreeType setup is in [docs/src/windows_setup.md](docs/src/windows_setup.md).

From a clone of this repository, `--project=.` uses the checkout. You do not need `Pkg.add` for that.

## Quick start

`run_app!` calls your function once per frame as `render_fn(list, state, ui, width, height, metrics)`. Save this as `hello.jl`:

```julia
using Strata

mutable struct HelloState
    clicks::Int32
end

function render_hello!(list::DrawList, st::HelloState, ui::UIContext,
                       w::Float32, h::Float32, metrics::AppMetrics)
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 12.0f0, padding = Edges(20.0f0), weight = 1.0f0)
        begin_panel!(ui, "Hello Strata"; weight = 1.0f0)
            ui_label!(ui, "A small Julia window, drawn every frame.")
            ui_metric!(ui, "Clicks", Float32(st.clicks); is_int = true)
            ui_progress!(ui, 0.65f0)
            if ui_button!(ui, widget_id("hello_btn"), "Click Me"; min_w = 140.0f0)
                st.clicks += Int32(1)
            end
        end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    return nothing
end

cfg = AppConfig(; title = "Hello Strata", width = 640, height = 360)
run_app!(HelloState(Int32(0)), render_hello!; config = cfg)
```

From a clone:

```bash
julia --startup-file=no --project=. hello.jl
```

That opens a window on the default backend, OpenGL 3.3 (`BACKEND_GL`). Pass `backend = BACKEND_CPU` for the software rasterizer. To run without a window, pass `headless = true`, `backend = BACKEND_CPU`, and `frames = 5`. The longer tour is [Getting Started](docs/src/getting_started.md). Use the callback shape above with `run_app!`.

## Demos

Each `./run.sh` app target runs `build/strata_*` when that executable already exists, and otherwise runs the Julia file. On Windows the matching launcher is `.\run.ps1` and the executable name ends in `.exe` (except `showcase`, `showcase-trim`, and `package`, which are `./run.sh`/POSIX-only; on Windows run `examples/showcase.jl` or `scripts/build_showcase_trimmed.jl` directly via `julia`). Add `--headless --backend=cpu --frames=20` to run without a window. `./run.sh demo` defaults to the CPU backend; `--backend=gl` selects OpenGL. The other launchers below pass `--backend=gl` for you (and `--idle-wait` where the table shows it).

| App | `./run.sh` | Julia |
| :--- | :--- | :--- |
| Interactive demo | `./run.sh demo` | `julia --startup-file=no --project=. examples/demo.jl` |
| Widget gallery | `./run.sh gallery` | `julia --startup-file=no --project=. examples/widget_gallery.jl --backend=gl --idle-wait` |
| Complete platform showcase | `./run.sh showcase` | `julia --startup-file=no --project=. examples/showcase.jl --backend=gl --idle-wait` |
| RGA spectrum analyzer | `./run.sh rga` | `julia --startup-file=no --project=. examples/rga_viewer.jl --backend=gl --idle-wait` |
| Vacuum monitor | `./run.sh vacuum` | `julia --startup-file=no --project=. examples/vacuum_monitor.jl --backend=gl` |
| Vacuum unit converter | `./run.sh vtools` | `julia --startup-file=no --project=. examples/vacuum_tools.jl --backend=gl --idle-wait` |
| ParticleLife | `./run.sh plife` | `julia --startup-file=no --project=. examples/particle_life.jl --backend=gl` |
| Process HMI | `./run.sh hmi` | `julia --startup-file=no --project=. examples/process_hmi.jl --backend=gl` |
| Strata Studio | `./run.sh studio` | `julia --startup-file=no --project=. examples/studio_inspector.jl --backend=gl --idle-wait` |
| Shared-memory workbench | `./run.sh shm-lab` | `julia --startup-file=no --project=. examples/shm_workbench.jl --backend=gl` |

Pictures of each app are in the [examples gallery](docs/src/examples.md). `./run.sh help` and `.\run.ps1 help` list every target, including tests and native builds.

Native demo binary:

```bash
./run.sh trim
```

That writes `build/strata_demo` (on Windows, `build\strata_demo.exe`). The other apps have matching `./run.sh` targets: `gallery-trim`, `showcase-trim`, `rga-trim`, `vacuum-trim`, `vtools-trim`, `plife-trim`, `hmi-trim`, `studio-trim`, and `shm-lab-trim` (`.\run.ps1` implements all of these except `showcase-trim` and `package`).

| Command | Purpose |
| :--- | :--- |
| `./run.sh showcase` | Complete Platform Showcase (`examples/showcase.jl`). The launcher adds `--backend=gl --idle-wait`, and uses `build/strata_showcase` when that executable exists. |
| `./run.sh showcase-trim` | Build `build/strata_showcase` with `juliac --trim=safe` and smoke-check headless CPU and OpenGL. |
| `./run.sh package <app>` | Package a `--trim=safe` app and its Julia runtime libraries into `build/dist/` (`scripts/package_app.jl`). |

## Platforms

**Linux.** Test and docs workflows run on `ubuntu-latest` ([`.github/workflows/ci.yml`](.github/workflows/ci.yml), [`.github/workflows/docs.yml`](.github/workflows/docs.yml)). The six-distro matrix ([`.github/workflows/linux-matrix.yml`](.github/workflows/linux-matrix.yml): Ubuntu 24.04, Debian 12, Fedora 41, Rocky Linux 9, Arch, and openSUSE Tumbleweed) runs only on `workflow_dispatch` or a `v*` tag push. Day to day, `./run.sh` is the launcher. `Pkg` users load libraries from `SDL2_jll.libsdl2` and `FreeType2_jll.libfreetype` (overridable via `Preferences.jl`); `--trim=safe` standalone builds (`./run.sh trim`, `scripts/package_app.jl`) compile in a temporary project with `LocalPreferences.toml` setting `[Strata] lib_source = "system"` (a compile-time preference) and load system `libSDL2-2.0.so.0` and `libfreetype.so.6` directly.

**Windows.** Use `.\run.ps1` from the clone. `Pkg` users load `SDL2.dll` and `freetype.dll` automatically via `SDL2_jll` and `FreeType2_jll` (overridable via `Preferences.set_preferences!` on `Strata.SDL2_jll` / `Strata.FreeType2_jll` in `LocalPreferences.toml`, followed by a Julia restart). For standalone `--trim=safe` `.exe` builds (which compile with `lib_source = "system"` and no JLLs), `.\run.ps1 setup-deps` stages `SDL2.dll` and `freetype.dll` under `build\win-deps` and sets `STRATA_LIBFREETYPE` (or place `freetype.dll` / `libfreetype-6.dll` next to the `.exe`). See [docs/src/windows_setup.md](docs/src/windows_setup.md).

A `juliac --trim=safe` executable still needs the Julia 1.12 runtime DLLs. `run.ps1` looks up that Julia's `bin` directory (`Sys.BINDIR`) and puts it first on `PATH` before it starts `build\*.exe`, ahead of any older MinGW directory already on `PATH`. Those DLLs have to be on `PATH` or in the same folder as the executable. `STRATA_LIBFREETYPE` is a trim-only FreeType setting; it is not used by `Pkg.add` installs or the Julia runtime.

**macOS.** macOS is untested. The source still has macOS paths: `platform_os_symbol()` returns `:macos` on Apple systems, `Pkg` users load from `SDL2_jll.libsdl2` and `FreeType2_jll.libfreetype` (trim builds use `libSDL2-2.0.0.dylib` and `libfreetype.6.dylib`), and file dialogs are `osascript` commands. Automated workflows run on Linux.

## More to read

- [User manual](https://dustinthomas.github.io/Strata.jl/stable/) (build a local copy with `./run.sh docs`)
- [Getting Started](docs/src/getting_started.md), [examples](docs/src/examples.md), [Windows setup](docs/src/windows_setup.md)
- [Feature catalog and command list](docs/src/reference.md) (the longer material that used to live in this file)
- [Changelog](CHANGELOG.md), [contributing](CONTRIBUTING.md), [Apache-2.0 license](LICENSE), [bundled DejaVu fonts license](assets/fonts/LICENSE). Milestones 11 and 12, the Windows tooling, and #91 ship in 0.2.0; Milestone 13 is still in progress.
- Internals: [docs/ONTOLOGY.md](docs/ONTOLOGY.md), [docs/adr/](docs/adr/), [docs/specs/](docs/specs/)
