<p align="center"><img src="docs/src/assets/logo.png" alt="Strata logo" width="220"></p>

# Strata

[![CI](https://github.com/dustinthomas/Strata.jl/actions/workflows/ci.yml/badge.svg)](https://github.com/dustinthomas/Strata.jl/actions/workflows/ci.yml)
[![Windows CI](https://github.com/dustinthomas/Strata.jl/actions/workflows/windows.yml/badge.svg)](https://github.com/dustinthomas/Strata.jl/actions/workflows/windows.yml)
[![macOS CI](https://github.com/dustinthomas/Strata.jl/actions/workflows/macos.yml/badge.svg)](https://github.com/dustinthomas/Strata.jl/actions/workflows/macos.yml)
[![Coverage](https://codecov.io/gh/dustinthomas/Strata.jl/graph/badge.svg)](https://codecov.io/gh/dustinthomas/Strata.jl)
[![Docs](https://img.shields.io/badge/docs-stable-blue.svg)](https://dustinthomas.github.io/Strata.jl/stable/)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![Julia 1.12+](https://img.shields.io/badge/Julia-1.12+-9558B2.svg)](https://julialang.org/)

> [!NOTE]
> **API stability (1.0+).** Strata follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html) for its public API—names exported by `using Strata`, names marked `public`, and the exports of `Strata.Dev` and `Strata.Shm`. Unexported internals may change in any release. Bug reports and feature requests are welcome on the [issue tracker](https://github.com/dustinthomas/Strata.jl/issues).

Strata is a Julia 1.12+ library for immediate-mode windows and 2D drawing. You describe widgets and shapes each frame; Strata lays them out, keeps widget state, and draws the same command list with a software rasterizer or with OpenGL 3.3. It includes real OpenGL 3.3 frosted glass (Dual Kawase backdrop blur, analytic SDF drop shadow/glow, gradient fills and specular rims, and rounded clipping) with deterministic CPU/Tiled tint fallback, `0 B/frame` steady-state rendering, and `juliac --experimental --trim=safe` native compilation. SDL2 and FreeType 2 binaries are provided automatically via `SDL2_jll` and `FreeType2_jll` (with no other package dependencies).

<p align="center"><img src="docs/src/assets/manual/app_demo.png" alt="Interactive demo: controls, a live plot, and a layout workspace" width="720"></p>

## Install

Julia 1.12 or newer is required (`Project.toml` sets `julia = "1.12"`; required Linux CI runs Julia 1.12, while Julia 1.13 runs as allowed-to-fail).

**Registered install (General registry):**

```julia
using Pkg
Pkg.add("Strata")
```

**Track the development branch (`master`):**

```julia
using Pkg
Pkg.add(url = "https://github.com/dustinthomas/Strata.jl")
# or: Pkg.add(name = "Strata", rev = "master")
```

**From a local clone:**

```bash
julia --startup-file=no --project=. -e 'using Pkg; Pkg.instantiate()'
```

(`--project=.` uses the checkout directly; no `Pkg.add` is needed.)

### Linux

`SDL2_jll`, `FreeType2_jll`, and bundled fallback fonts ([`assets/fonts/`](assets/fonts/), DejaVu Sans / DejaVu Sans Mono; Regular and Mono only, with bold falling back to Regular) work out of the box for `Pkg.add("Strata")` — system SDL2/FreeType packages are not required for `Pkg` installs. System TrueType fonts (such as DejaVu Sans or Noto Sans) are used when installed. Windowed OpenGL 3.3 (`BACKEND_GL`, the default) requires `libGL` + a GPU or Mesa driver and a display server; `BACKEND_CPU` runs without OpenGL and headlessly (`--headless --backend=cpu`).

Standalone `juliac --trim=safe` builds (`lib_source = "system"`) and contributor test suites (`./run.sh test`, `Pkg.test()`) require system SDL2, FreeType, fonts, and a C compiler (`gcc`). See the [Linux package list](docs/src/reference.md#linux-packages) for Ubuntu/Debian, Fedora, Rocky Linux, Arch, and openSUSE commands.

**Native Wayland on Linux:** Julia's `SDL2_jll` artifact is built without a Wayland video driver, so windows fall back to XWayland on Wayland compositors (Hyprland, Sway, GNOME), where tiled or fractional-scaled windows can look stretched or blurry. Install system `libSDL2-2.0.so.0` (SDL2 ≥ 2.0.22 or `sdl2-compat`, built with Wayland) and `libfreetype.so.6`. For plain `Pkg` runs, create a project-level `LocalPreferences.toml` next to the active environment's `Project.toml`:

```toml
[Strata]
lib_source = "system"
```

and **restart Julia** (compile-time preference). Standalone `--trim=safe` builds (`scripts/trim_build_helper.jl`) already write the same `lib_source = "system"` key into their temporary build project automatically, so native Wayland works in both modes once system SDL2 is installed. Depending on your distro's SDL2 build, Wayland is selected automatically when `WAYLAND_DISPLAY` is set or enabled by setting `SDL_VIDEODRIVER=wayland`.

**Custom SDL2/FreeType overrides (`Preferences.jl`):** In the default `lib_source = "jll"` mode, you can point `FreeType2_jll` and `SDL2_jll` at custom local builds, then **restart Julia**:

```julia
using Pkg
Pkg.add("Preferences")
using Preferences, Strata
set_preferences!(Strata.FreeType2_jll, "libfreetype_path" => "/path/to/libfreetype.so.6"; force = true)
set_preferences!(Strata.SDL2_jll, "libsdl2_path" => "/path/to/libSDL2-2.0.so.0"; force = true)
# Restart Julia after setting these compile-time preferences.
```

(In `lib_source = "system"` mode, `SDL2_jll` and `FreeType2_jll` are not loaded.)

### Windows

`Pkg.add("Strata")` loads `SDL2.dll` and `freetype.dll` automatically via `SDL2_jll` and `FreeType2_jll` — no manual DLL staging or `STRATA_LIBFREETYPE` is needed. OpenGL enables per-monitor-v2 Windows DPI scaling (`SDL_WINDOWS_DPI_SCALING`) for visible windows. See [Windows Setup](docs/src/windows_setup.md) for custom `Preferences.jl` overrides and trim-only `.\run.ps1 setup-deps` / `build\win-deps` / `STRATA_LIBFREETYPE`. Windows CI ([`.github/workflows/windows.yml`](.github/workflows/windows.yml), `windows-latest`) runs `Pkg.test()` (`windows-tests`), golden visual regression, and headless CPU zero-allocation checks (`windows-app`). A failing Windows job fails the Windows CI workflow.

### macOS

macOS is **not yet fully supported** and has so far been tested only in CI on GitHub-hosted `macos-15` runners, not on real Mac hardware (real Mac hardware testing is coming). macOS CI ([`.github/workflows/macos.yml`](.github/workflows/macos.yml), `macos-15`) runs `Pkg.test()` (`macos-tests`) and `./run.sh trim` + `./run.sh gallery-trim` (`macos-trim`). A failing macOS job fails the macOS CI workflow. A job cancelled because no hosted runner was acquired is re-run automatically, up to three attempts, by [`.github/workflows/macos-retry.yml`](.github/workflows/macos-retry.yml). Test failures, timeouts, and concurrency cancellations are not re-run. `Pkg` installs load `SDL2_jll` and `FreeType2_jll`; `--trim=safe` builds look for `libSDL2-2.0.0.dylib` and `libfreetype.6.dylib`; native file dialogs use `osascript`.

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

Each `./run.sh` app target runs `build/strata_*` when that executable already exists, and otherwise runs the Julia file. On Windows the matching launcher is `.\run.ps1` and the executable name ends in `.exe` (except `showcase`, `showcase-trim`, `meridian`, `meridian-trim`, and `package`, which are `./run.sh`/POSIX-only; on Windows run `examples/showcase.jl` or `scripts/build_showcase_trimmed.jl` directly via `julia`). Add `--headless --backend=cpu --frames=20` to run without a window. `./run.sh demo` defaults to the CPU backend; `--backend=gl` selects OpenGL. The other launchers below pass `--backend=gl` for you (and `--idle-wait` where the table shows it).

| App | `./run.sh` | Julia |
| :--- | :--- | :--- |
| Interactive demo | `./run.sh demo` | `julia --startup-file=no --project=. examples/demo.jl` |
| Widget gallery | `./run.sh gallery` | `julia --startup-file=no --project=. examples/widget_gallery.jl --backend=gl --idle-wait` |
| Meridian solar production | `./run.sh meridian` | `julia --startup-file=no --project=. examples/meridian.jl` |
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

That writes `build/strata_demo` (on Windows, `build\strata_demo.exe`). The other apps have matching `./run.sh` targets: `gallery-trim`, `showcase-trim`, `meridian-trim`, `rga-trim`, `vacuum-trim`, `vtools-trim`, `plife-trim`, `hmi-trim`, `studio-trim`, and `shm-lab-trim` (`.\run.ps1` implements all of these except `showcase-trim` and `meridian-trim` and `package`).

| Command | Purpose |
| :--- | :--- |
| `./run.sh meridian-trim` | Build the standalone solar production dashboard and check CPU, tiled CPU and OpenGL frame allocations. |
| `./run.sh showcase` | Complete Platform Showcase (`examples/showcase.jl`). The launcher adds `--backend=gl --idle-wait`, and uses `build/strata_showcase` when that executable exists. |
| `./run.sh showcase-trim` | Build `build/strata_showcase` with `juliac --trim=safe` and smoke-check headless CPU and OpenGL. |
| `./run.sh package <app>` | Package a `--trim=safe` app and its Julia runtime libraries into `build/dist/` (`scripts/package_app.jl`). |

## Standalone Binaries & Release Bundles

**Linux & macOS (POSIX):** `./run.sh package <app>` ([`scripts/package_app.jl`](scripts/package_app.jl)) stages a `--trim=safe` binary, its Julia runtime libraries (`lib/` and `lib/julia/`), bundled `assets/fonts/`, and a top-level launcher script setting `LD_LIBRARY_PATH` (Linux) or `DYLD_LIBRARY_PATH` (macOS; tested so far only in CI on GitHub-hosted runners, not on real Mac hardware — real Mac hardware testing is coming) into `build/dist/<bin>-<os>-<arch>.tar.gz` (host OS/driver libraries such as `libSDL2`, `libfreetype`, `libGL`, `libX11`, and `libwayland` are excluded so host drivers are used). [`.github/workflows/release.yml`](.github/workflows/release.yml) runs on a `v*` tag push (or a manual dispatch). It builds on `ubuntu-24.04`, waits for the GitHub Release, and attaches four `linux-x86_64` archives: `strata_demo-linux-x86_64.tar.gz`, `strata_gallery-linux-x86_64.tar.gz`, `strata_studio-linux-x86_64.tar.gz`, and `strata_hmi-linux-x86_64.tar.gz`. To run one on another Linux machine, extract it and run `./<bin_name>` (needs host `libSDL2-2.0.so.0`, `libfreetype.so.6`, OpenGL 3.3 for `BACKEND_GL` or `--backend=cpu`, and compatible `glibc`; `JULIA_CPU_TARGET` is not overridden by the build scripts).

**Windows:** [`.github/workflows/release.yml`](.github/workflows/release.yml) attaches `strata-demos-windows-x86_64.zip` (standalone `PackageCompiler` demo apps built by `.\run.ps1 build-apps` / [`scripts/build_apps.jl`](scripts/build_apps.jl)), while `scripts/package_app.jl` remains POSIX-only. To run a locally built `--trim=safe` `build\*.exe` on another Windows machine, ship `SDL2.dll`, `freetype.dll` (next to the `.exe` or via `STRATA_LIBFREETYPE`), Julia 1.12's runtime DLLs from `Sys.BINDIR` (on `PATH` or beside the `.exe`), and system fonts or `assets/fonts/` beside or one directory above the `.exe`.

## Platforms & CI

- **Linux:** Required CI ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)) runs on `ubuntu-24.04` with Julia 1.12 (`unit-tests`, `examples-and-app`, `trim-matrix`, `crap`, aggregated by `gauntlet`), plus allowed-to-fail `julia-1-13` and `coverage` jobs. Docs deploy via [`.github/workflows/docs.yml`](.github/workflows/docs.yml). The six-distro matrix ([`.github/workflows/linux-matrix.yml`](.github/workflows/linux-matrix.yml)) runs on `workflow_dispatch` or `v*` tags.
- **Windows:** Use `.\run.ps1` from a clone (`.\run.ps1 setup-deps` stages `build\win-deps` and sets `STRATA_LIBFREETYPE` for trim builds; `run.ps1` prepends Julia 1.12's `Sys.BINDIR` to `PATH` when launching `build\*.exe`). CI runs on `windows-latest` ([`.github/workflows/windows.yml`](.github/workflows/windows.yml)) without `continue-on-error`. A failing Windows job fails the Windows CI workflow. See [docs/src/windows_setup.md](docs/src/windows_setup.md).
- **macOS:** Not yet fully supported; tested so far only in CI on GitHub-hosted `macos-15` runners, not on real Mac hardware (real Mac hardware testing is coming). CI runs on `macos-15` ([`.github/workflows/macos.yml`](.github/workflows/macos.yml)) without `continue-on-error`. A failing macOS job fails the macOS CI workflow. Jobs cancelled because no hosted runner was acquired are re-run automatically, up to three attempts ([`.github/workflows/macos-retry.yml`](.github/workflows/macos-retry.yml)). Test failures, timeouts, and concurrency cancellations are not re-run.

## More to read

- [User manual](https://dustinthomas.github.io/Strata.jl/stable/) (build a local copy with `./run.sh docs`)
- [Getting Started](docs/src/getting_started.md), [Glassmorphism](docs/src/guides/glassmorphism.md), [examples](docs/src/examples.md), [Windows setup](docs/src/windows_setup.md)
- [Feature catalog and command list](docs/src/reference.md) (the longer material that used to live in this file)
- [Changelog](CHANGELOG.md), [contributing](CONTRIBUTING.md), [Apache-2.0 license](LICENSE), [bundled DejaVu fonts license](assets/fonts/LICENSE). See [CHANGELOG.md](CHANGELOG.md) for what shipped in each registered release; the development branch (`master`) includes the newest unreleased features while remaining Milestone 13 cross-platform CI/packaging items are still in progress.
- Internals: [docs/ONTOLOGY.md](docs/ONTOLOGY.md), [docs/adr/](docs/adr/), [docs/specs/](docs/specs/)
