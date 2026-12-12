```@meta
CurrentModule = Strata
```

# Getting Started

This tutorial walks through building a complete interactive Strata application in three incremental steps, ending with headless `0 B/frame` verification.

![Interactive Getting Started Demo](assets/manual/getting_started_demo.mp4)

## Installation & Prerequisites

Julia `1.12+` is required:

```julia
using Pkg
Pkg.add("Strata")                                               # registered release (General registry)
# Pkg.add(url = "https://github.com/dustinthomas/Strata.jl")    # or track master
# Pkg.add(name = "Strata", rev = "master")
```

From a local clone, run `julia --startup-file=no --project=. -e 'using Pkg; Pkg.instantiate()'` and pass `--project=.` when launching Julia.

- **Linux:** `SDL2_jll`, `FreeType2_jll`, and bundled fallback DejaVu fonts (`assets/fonts/`) work out of the box for `Pkg.add("Strata")`. Windowed [`BACKEND_GL`](@ref) (the default in [`AppConfig`](@ref)) needs OpenGL 3.3 (`libGL` + GPU/Mesa driver); [`BACKEND_CPU`](@ref) and [`BACKEND_TILED`](@ref) run without OpenGL. Standalone `--trim=safe` builds require system SDL2, FreeType, fonts, and `gcc` (see [Feature Catalog](reference.md#Linux-Packages)).
  - **Native Wayland:** `SDL2_jll` is built without a Wayland driver, so windows fall back to XWayland on Wayland compositors (Hyprland, Sway, GNOME), where tiled/scaled windows can look stretched or blurry. Install system `libSDL2-2.0.so.0` (SDL2 ≥ 2.0.22 or `sdl2-compat`, built with Wayland) and `libfreetype.so.6`. For plain `Pkg` runs, add a project-level `LocalPreferences.toml` next to the environment's `Project.toml`:

    ```toml
    [Strata]
    lib_source = "system"
    ```

    and **restart Julia** (compile-time preference). Standalone `--trim=safe` builds (`scripts/trim_build_helper.jl`) already write the same `lib_source = "system"` key into their temporary build project automatically. Depending on your distro's SDL2 build, Wayland is auto-detected when `WAYLAND_DISPLAY` is set or enabled via `SDL_VIDEODRIVER=wayland`.
  - **Custom JLL overrides:** In the default `lib_source = "jll"` mode, use `Preferences.set_preferences!` on `Strata.FreeType2_jll` (`libfreetype_path`) and `Strata.SDL2_jll` (`libsdl2_path`) and **restart Julia** (not used when `lib_source = "system"`).
- **Windows:** `Pkg.add("Strata")` loads `SDL2.dll` and `freetype.dll` via JLLs automatically, and OpenGL enables per-monitor-v2 DPI scaling (`SDL_WINDOWS_DPI_SCALING`). CI runs on `windows-latest` ([`.github/workflows/windows.yml`](https://github.com/dustinthomas/Strata.jl/blob/master/.github/workflows/windows.yml)). A failing Windows job fails the Windows CI workflow. See [Windows Setup](windows_setup.md).
- **macOS:** Not yet fully supported; tested so far only in CI on GitHub-hosted `macos-15` runners, not on real Mac hardware (real Mac hardware testing is coming). CI runs on `macos-15` ([`.github/workflows/macos.yml`](https://github.com/dustinthomas/Strata.jl/blob/master/.github/workflows/macos.yml)) running `Pkg.test()`, `./run.sh trim`, and `./run.sh gallery-trim`. A failing macOS job fails the macOS CI workflow.

---

## Step 1: Window, Panel, Button & Metric

**Concept:** Define a mutable state struct for your app and a render function `render!(list, state, ui, width, height, metrics)`. Pass both to [`run_app!`](@ref) with an [`AppConfig`](@ref). Widget interactions (like [`ui_button!`](@ref)) return `true` on the frame they are clicked.

```julia
using Strata

mutable struct Step1State
    count::Int32
end

function render_step1!(list::DrawList, st::Step1State, ui::UIContext,
                       w::Float32, h::Float32, metrics::AppMetrics)
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 10.0f0, padding = Edges(16.0f0), weight = 1.0f0)
        begin_panel!(ui, "Step 1: Counter"; weight = 1.0f0)
            ui_metric!(ui, "Count", Float32(st.count); is_int = true)
            if ui_button!(ui, widget_id("gs1_inc"), "Increment"; min_w = 130.0f0)
                st.count += Int32(1)
            end
        end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    return nothing
end

run_app!(Step1State(Int32(5)), render_step1!; config = AppConfig(; title = "Step 1", width = 640, height = 360))
```

![Step 1 Counter Screenshot](assets/manual/gs_step1_counter.png)

**Key Takeaways:**
- [`widget_id`](@ref) hashes a string literal into a zero-allocation `WidgetID` (`UInt64`).
- Every `begin_*!` container must be paired with [`end_container!`](@ref).

---

## Step 2: Live Animation (`step_fn`) & Controls

**Concept:** Pass `step_fn = step_app!` to [`run_app!`](@ref) to advance simulation state with `dt::Float32` every frame. Combine [`ui_toggle!`](@ref), [`ui_slider!`](@ref), and [`ui_progress!`](@ref) to control the simulation live.

```julia
mutable struct Step2State
    count::Int32
    speed::Float32
    phase::Float32
    live::Bool
end

function step_step2!(st::Step2State, input::InputState, dt::Float32, w::Float32, h::Float32)
    st.live || return nothing
    st.phase = mod(st.phase + st.speed * dt, 1.0f0)
    return nothing
end

function render_step2!(list::DrawList, st::Step2State, ui::UIContext,
                       w::Float32, h::Float32, metrics::AppMetrics)
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 10.0f0, padding = Edges(16.0f0), weight = 1.0f0)
        begin_panel!(ui, "Step 2: Live Controls"; weight = 1.0f0)
            ui_metric!(ui, "Count", Float32(st.count); is_int = true)
            st.live = ui_toggle!(ui, widget_id("gs2_live"), "Live", st.live)
            st.speed = ui_slider!(ui, widget_id("gs2_spd"), "Speed", st.speed, 0.1f0, 3.0f0; width = 260.0f0)
            level = 0.5f0 + 0.5f0 * sin(st.phase * 2.0f0 * Float32(pi))
            ui_progress!(ui, level)
            if ui_button!(ui, widget_id("gs2_inc"), "Increment"; min_w = 130.0f0)
                st.count += Int32(1)
            end
        end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    return nothing
end

run_app!(
    Step2State(Int32(12), 1.4f0, 0.25f0, true),
    render_step2!;
    step_fn = step_step2!,
    config = AppConfig(; title = "Step 2", width = 640, height = 360),
)
```

![Step 2 Live Animated Screenshot](assets/manual/gs_step2_animated.png)

**Key Takeaways:**
- `step_fn(state, input, dt, width, height)` runs once per frame before the render function.
- `ui_slider!` and `ui_toggle!` return the updated value synchronously on the same frame.

---

## Step 3: Dark/Light Theme Toggle & Headless `0 B/frame` Verification

**Concept:** Switch `ui.theme` between [`dark_theme`](@ref) and [`light_theme`](@ref) at runtime via [`set_theme!`](@ref). You can also drive the entire render pipeline headlessly into a [`Framebuffer`](@ref) and assert `@allocated == 0` in CI.

```julia
mutable struct Step3State
    light::Bool
    speed::Float32
    count::Int32
end

function render_step3!(list::DrawList, st::Step3State, ui::UIContext,
                       w::Float32, h::Float32, metrics::AppMetrics)
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 10.0f0, padding = Edges(16.0f0), weight = 1.0f0)
        begin_panel!(ui, "Step 3: Theme Toggle (Light)"; weight = 1.0f0)
            ui_metric!(ui, "Count", Float32(st.count); is_int = true)
            new_light = ui_toggle!(ui, widget_id("gs3_lt"), "Light Theme", st.light)
            if new_light != st.light
                st.light = new_light
                set_theme!(ui, st.light ? light_theme() : dark_theme())
            end
            st.speed = ui_slider!(ui, widget_id("gs3_spd"), "Speed", st.speed, 0.1f0, 3.0f0; width = 260.0f0)
            ui_progress!(ui, 0.72f0)
        end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    return nothing
end
```

![Step 3 Light Theme Screenshot](assets/manual/gs_step3_light.png)

### Headless `0 B/frame` Check

```jldoctest
julia> using Strata

julia> list = DrawList();

julia> fb = Framebuffer(320, 180);

julia> atlas = empty_sdf_atlas();

julia> clear!(fb, rgba(15, 23, 42));

julia> reset!(list);

julia> draw!(list, RoundedRect(10.0f0, 10.0f0, 100.0f0, 40.0f0, 6.0f0), Fill(rgba(59, 130, 246)));

julia> execute!(fb, list, atlas);

julia> length(list.commands) > 0
true
```

**Key Takeaways:**
- [`AppConfig`](@ref) supports `backend = BACKEND_CPU`, `BACKEND_TILED`, or `BACKEND_GL`.
- Pass `--headless --backend=cpu --frames=20` to example apps (or use [`Framebuffer`](@ref) + [`execute!`](@ref)) to verify `0 B/frame` without a display. Non-demo apps default to OpenGL and fail with `SDL_Init failed` if `--backend=cpu` is omitted. `./run.sh demo` already defaults to CPU.
