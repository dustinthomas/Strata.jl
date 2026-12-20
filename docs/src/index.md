```@meta
CurrentModule = Strata
```

# Strata.jl

!!! note "API stability"
    Starting with `1.0.0`, Strata follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html) for its public API—names exported by `using Strata`, names marked `public`, and the exports of `Strata.Dev` and `Strata.Shm`. Unexported internals may change in any release. Bug reports and feature requests are welcome on the [issue tracker](https://github.com/dustinthomas/Strata.jl/issues).

**Strata** is a Julia `1.12+` GUI & 2D graphics library (runtime binaries via `SDL2_jll` and `FreeType2_jll`; no other package dependencies) combining multiple dispatch over `isbits` primitives, real OpenGL 3.3 frosted-glass surfaces (with CPU/Tiled tint fallback), **zero steady-state frame allocations (`0 B/frame`)**, and whole-program static AOT compilation (`juliac --experimental --trim=safe`).

![Strata Live Multi-App Showcase](assets/manual/hero_showcase.mp4)

Explore a synthetic seabed in [Pelagic](@ref demo_pelagic) or test cooling controls in [Flux](@ref demo_flux). Try [Orbital Studio](@ref demo_orbital_studio) to explore animated controls, glass panels and vector paths. All three demos run in your browser with WebGL 2.

[Try Meridian in your browser](@ref demo_meridian) to compare solar production with a forecast. The [gallery walkthrough](gallery/meridian.md) shows how the dashboard adapts its layout and themes. Open the [desktop inspection form](@ref meridian_inspection) to record an observation and try inline validation.

See [Fab operations](gallery/fab.md) for two [virtualized tables](@ref rich_tables) with pinned identifiers, status badges, progress bars and row menus.

## Architecture at a Glance

Strata separates pure UI/layout logic from rendering and windowing across three strict layers:

| Layer | Responsibility | Key Types & Functions |
| :--- | :--- | :--- |
| **Core** (zero I/O, zero FFI) | Immediate-mode 2-pass layout, retained `WidgetID` state, draw commands | [`UIContext`](@ref), [`DrawList`](@ref), [`Theme`](@ref), [`PlotConfig`](@ref), [`DockSpace`](@ref) |
| **Adapters** | Font atlas & rendering backends (CPU, Tiled CPU, OpenGL 3.3 Core, PNG) | [`SDFFontAtlas`](@ref), [`Framebuffer`](@ref), [`execute!`](@ref), [`export_png`](@ref) |
| **Platform Shell** | SDL2 windowing, input dispatch, multi-window, SHM worker & Dev Mode | [`AppConfig`](@ref), [`run_app!`](@ref), [`WindowManager`](@ref), [`ShmBridge`](@ref) |

## Names

`draw!` appends primitives. `push_cmd!` and `push_texture!` append raw draw-list slots. `push_node!`, `push_str!`, and `push_root_node!` append layout IR. `push_id!` is the id stack, `push_style!` is the theme stack, and `push_toast!`, `push_log_line!`, and `strip_push!` are domain queues. Those prefixes are layers. `push_cmd!` is not another spelling of `draw!`.

`reset!` is only [`DrawList`](@ref). `clear!` is only [`Framebuffer`](@ref). Other resets and clears stay qualified (`reset_clip!`, `reset_plot_zoom!`, `clear_log!`, `strip_clear!`).

Interactive leaves take a positional [`WidgetID`](@ref). Stateless leaves (`ui_label!`, `ui_spacer!`, `ui_progress!`, `ui_metric!`, `ui_rect!`) omit it. Containers take `id` as a keyword.

## Hello Strata

`run_app!` calls `render_fn(list, state, ui, width, height, metrics)` once per frame. This opens a 640×360 window on the default OpenGL backend:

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
            ui_label!(ui, "Immediate-mode Julia GUI with 0 B/frame steady-state rendering.")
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
run_app!(HelloState(Int32(3)), render_hello!; config = cfg)
```

![Hello Strata Rendered Output](assets/manual/hello_strata.png)

## Prerequisites & Installation

Julia `1.12+` is required (`Project.toml` sets `julia = "1.12"`; required Linux CI runs Julia 1.12, while Julia 1.13 runs as allowed-to-fail).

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

### Per-OS Prerequisites

- **Linux:** `SDL2_jll`, `FreeType2_jll`, and bundled fallback DejaVu fonts (`assets/fonts/`, Regular and Mono; bold falls back to Regular) work out of the box for `Pkg.add("Strata")`. Windowed OpenGL 3.3 ([`BACKEND_GL`](@ref), the default in [`AppConfig`](@ref) / [`run_app!`](@ref)) requires `libGL` + a GPU or Mesa driver and a display server; [`BACKEND_CPU`](@ref) runs without OpenGL and headlessly (`--headless --backend=cpu`). On Wayland compositors (Hyprland, Sway, GNOME), `SDL2_jll` falls back to XWayland; see [Getting Started](getting_started.md#Installation-and-Prerequisites) for the native Wayland `lib_source = "system"` setup. Standalone `--trim=safe` builds (`lib_source = "system"`) and contributor tests require system SDL2, FreeType, fonts, and `gcc` (package commands below and in [Feature Catalog](reference.md#Linux-Packages)).
- **Windows:** `Pkg.add("Strata")` loads `SDL2.dll` and `freetype.dll` automatically via JLLs, and OpenGL enables per-monitor-v2 DPI scaling (`SDL_WINDOWS_DPI_SCALING`). `STRATA_LIBFREETYPE` and `build\win-deps` are **trim-only**. CI runs on `windows-latest` ([`.github/workflows/windows.yml`](https://github.com/dustinthomas/Strata.jl/blob/master/.github/workflows/windows.yml)). A failing Windows job fails the Windows CI workflow. See [Windows Setup](windows_setup.md).
- **macOS:** Not yet fully supported; tested so far only in CI on GitHub-hosted `macos-15` runners, not on real Mac hardware (real Mac hardware testing is coming). CI runs on `macos-15` ([`.github/workflows/macos.yml`](https://github.com/dustinthomas/Strata.jl/blob/master/.github/workflows/macos.yml)) executing `Pkg.test()`, `./run.sh trim`, and `./run.sh gallery-trim`. A failing macOS job fails the macOS CI workflow.
- **Standalone `--trim=safe` & Release Bundles:** `./run.sh package <app>` (`scripts/package_app.jl`, POSIX-only) packages a trimmed binary with Julia runtime libraries and `assets/fonts/`. On a `v*` tag push, [`.github/workflows/release.yml`](https://github.com/dustinthomas/Strata.jl/blob/master/.github/workflows/release.yml) waits for the GitHub Release and attaches `linux-x86_64` `.tar.gz` bundles for `strata_demo`, `strata_gallery`, `strata_studio`, and `strata_hmi` (host `libSDL2-2.0.so.0`, `libfreetype.so.6`, and OpenGL 3.3 are still required on the target machine) as well as `strata-demos-windows-x86_64.zip` (standalone `PackageCompiler` Windows demo executables). See [AOT & SHM Worker Bridge](guides/aot_and_shm_bridge.md).

For standalone `--trim=safe` builds (and contributor test runs), install the system development packages:

```bash
# Ubuntu / Debian
sudo apt-get install -y libsdl2-dev libfreetype6-dev fonts-dejavu-core gcc

# Fedora
sudo dnf install -y SDL2-devel freetype-devel dejavu-sans-fonts dejavu-sans-mono-fonts gcc

# Rocky Linux / RHEL 9
sudo dnf install -y dnf-plugins-core epel-release && sudo dnf config-manager --set-enabled crb
sudo dnf install -y SDL2-devel freetype-devel dejavu-sans-fonts dejavu-sans-mono-fonts gcc

# Arch Linux
sudo pacman -S sdl2 freetype2 ttf-dejavu gcc

# openSUSE Tumbleweed
sudo zypper install -y SDL2-devel freetype2-devel dejavu-fonts gcc
```

Run the test suite or regenerate every screenshot and video in this manual locally:

```bash
./run.sh test         # Core, Adapter, Dependency Rule & 0 B/frame tests
./run.sh docs-assets  # Regenerate all User Manual PNGs & MP4s
./run.sh docs         # Build Documenter HTML + run doctests
./run.sh distro-test  # Verify across 6 Linux distros in Docker
```

## Where to Go Next

- **[Getting Started](getting_started.md):** Build your first interactive app in 3 incremental steps, toggle themes, and verify `0 B/frame` headlessly.
- **[Windows Setup](windows_setup.md):** JLL + `Preferences.jl` override for `Pkg` users, plus trim-only `STRATA_LIBFREETYPE` / `build\win-deps` for standalone `juliac --trim=safe` executables.
- **[Layout & Widgets](guides/layout_and_widgets.md):** Master containers, retained widgets, scoped styling, overlays, and custom 2D canvases.
- **[Glassmorphism](guides/glassmorphism.md):** Frosted-glass panels, Dual Kawase backdrop blur, analytic SDF shadows/glow, gradient rims, and rounded clips.
- **[Plots, Heatmaps & Data](guides/plots_and_data.md):** Build Dual-Y plots, streaming `StripBuffer` charts, colormapped heatmaps, tables, and editors.
- **[Docking & Multi-Window](guides/docking_and_multiwindow.md):** Split-tree `DockSpace` layouts, persistence, and `WindowManager`.
- **[AOT & SHM Worker Bridge](guides/aot_and_shm_bridge.md):** Compile `~3–4 MiB` `--trim=safe` binaries and stream stock-Julia workers over shared memory.
- **[Dev Mode, Designer & Studio](guides/dev_mode_and_studio.md):** Inspect live layout trees (`F12`), edit `.sgui` designs, and attach remotely.
- **[Examples Gallery](examples.md):** Explore all 10 reference applications shipped with Strata.
- **[Comparison: Strata vs. Other UI Frameworks](comparison.md):** Measured head-to-head benchmarks against Blazor WASM, Dear ImGui, egui, and Qt 6.

## Module Reference

```@docs
Strata
```
