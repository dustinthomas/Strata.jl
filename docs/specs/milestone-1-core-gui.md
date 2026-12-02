# Milestone 1: Core Interactive GUI Foundation (`StaticGfx` → `Strata`)

- **Status:** Accepted — Implemented (`M1-S1` through `M1-S6`)
- **Target Name:** `Strata` *(package/module remains `StaticGfx` through Milestone 1; renamed atomically in `M1-S7`)*
- **Roadmap Horizon:** `1. Engineering Dashboards → 2. Game Dev UI → 3. Qt-Class Desktop Apps`
- **Related Slice Plan:** [`docs/specs/milestone-1-slices.md`](./milestone-1-slices.md)
- **Foundation ADR:** [`docs/adr/0001-static-dispatch-drawlist-aot.md`](../adr/0001-static-dispatch-drawlist-aot.md)

---

## 1. Problem Statement & Vision

`StaticGfx` currently proves zero-allocation `isbits` rendering across three backends (single-threaded CPU, multithreaded tiled CPU, and OpenGL 3.3 Core) and compiles to a `2.7 MiB` standalone native binary under `juliac --experimental --trim=safe`. However, its prototype UI layer (`src/layout.jl`) uses nested `Tuple`-parametric types (`VStack{Tuple{...}}`):

1. **Compile-time & binary bloat:** Nested concrete `Tuple` trees do not scale to 50+ widget desktop screens, conditional panels, or runtime-variable lists.
2. **Missing desktop & tool primitives:** There is no keyboard focus ring (`Tab`/`Shift+Tab`), no `ScrollArea` or virtualized list, no `TextInput`, no `OverlayQueue` for dropdowns/popups, and no `SplitPane`, `TabBar`, `Checkbox`, `Toggle`, or interactive `Slider`.
3. **Desktop idle power & event parity:** The current `SDLWindow` and `GLBackend` loops duplicate event decoding (`CRAP = 240.0`) and spin continuously instead of supporting event-driven idle waiting.

**Milestone 1 Goal:** Replace the Tuple layout prototype with a single deep **Flat 2-Pass Immediate-Mode Layout Engine** (`Vector{LayoutNode}`, Clay style) backed by a **Retained `WidgetID` State Store** (egui style), keeping `0 B/frame` steady-state allocations, zero dynamic dispatch, and `100% --trim=safe` AOT compliance across CPU, Tiled CPU, and OpenGL 3.3 Core. Single-process concrete `Snapshot` compute bridging is deferred to Milestone 2 so Milestone 1 locks a rock-solid, zero-dependency interactive GUI core first.

---

## 2. Ubiquitous Domain Glossary

| Term | Concrete Meaning & Invariants |
| :--- | :--- |
| **`UIContext`** | Single per-app/per-frame orchestrator holding `LayoutBuffer`, `WidgetStateStore`, `FocusState`, `OverlayQueue`, `InputFrame`, `FontAtlas`, and `Theme`. |
| **`WidgetID`** | Stable `UInt64` FNV-1a hash identifying a widget across frames (derived from explicit string/int key + parent ID stack). |
| **`LayoutNode`** | Concrete `isbits` struct in a flat `Vector{LayoutNode}` representing a container (`HStack`, `VStack`, `ZStack`, `Panel`, `Scroll`, `Split`) or leaf (`Label`, `Button`, `TextInput`, `Slider`, etc.) for the current frame. |
| **`LayoutBuffer`** | Pre-allocated reusable arena of `LayoutNode`s + child-index links resolved in 2 linear passes (bottom-up intrinsic sizing, top-down rect placement) with `0` heap allocations. |
| **`WidgetStateStore`** | Open-addressed power-of-two flat table (`Vector{WidgetEntry}`) keyed by `WidgetID`, storing persistent scroll offsets, hover/press state, active popup flags, split ratios, and cursor blink timers. |
| **`FocusState`** | Tracks `focused_id::UInt64`, `active_id::UInt64`, and per-frame tab-order registration so `Tab` / `Shift+Tab` / `Enter` / `Space` / `Escape` operate deterministically. |
| **`InputFrame`** | Concrete `isbits` per-frame snapshot populated by the unified SDL2 event decoder (pointer position/buttons/wheel, key/modifiers, UTF-8 text input, clipboard triggers, window resize). |
| **`TextBuffer`** | Reusable mutable UTF-8 byte buffer (`Vector{UInt8}`) + cursor/selection byte indices, edited with `0` steady-state allocations. |
| **`OverlayQueue`** | Deferred Z-layer command buffer (`Z_BASE`, `Z_POPUP`, `Z_MODAL`) drawn after base layout and hit-tested in reverse Z-order so dropdowns/tooltips escape `ScrollArea` scissor clips. |
| **`FontAtlas`** | Pure Core `isbits`-metric data struct (`SDFFontAtlas`) + zero-alloc `measure_text_width` / `draw_sdf_*!` helpers, decoupled from FreeType FFI (`src/ttf_atlas.jl`). |
| **`Theme`** | Concrete `isbits` style palette struct (`ColorRGBA`, radii, padding, spacing, font sizes) passed via `UIContext` without dynamic dispatch. |

---

## 3. Public Seams & Contracts

All public APIs use concrete types, zero closures, and zero varargs so every call site compiles statically under `juliac --experimental --trim=safe`.

### Frame Lifecycle
- `begin_frame!(ui::UIContext, viewport::Rect, dt::Float32)::Nothing`
- `end_frame!(ui::UIContext, list::DrawList)::Nothing`

### Containers
- `begin_hstack!(ui::UIContext; gap::Float32 = 8.0f0, padding::Edges = Edges(0.0f0), align::Align = ALIGN_STRETCH, weight::Float32 = 0.0f0)::Nothing`
- `begin_vstack!(ui::UIContext; gap::Float32 = 8.0f0, padding::Edges = Edges(0.0f0), align::Align = ALIGN_STRETCH, weight::Float32 = 0.0f0)::Nothing`
- `begin_zstack!(ui::UIContext; padding::Edges = Edges(0.0f0), weight::Float32 = 0.0f0)::Nothing`
- `begin_panel!(ui::UIContext, title::String; padding::Edges = Edges(12.0f0), weight::Float32 = 0.0f0)::Nothing`
- `end_container!(ui::UIContext)::Nothing`
- `begin_scroll!(ui::UIContext, id::WidgetID; height::Float32 = 0.0f0, weight::Float32 = 1.0f0)::Nothing`
- `end_scroll!(ui::UIContext)::Nothing`
- `scroll_visible_range(ui::UIContext, id::WidgetID, total_items::Int, item_h::Float32)::UnitRange{Int}`
- `begin_split!(ui::UIContext, id::WidgetID; vertical::Bool = false, default_ratio::Float32 = 0.35f0, min_px::Float32 = 120.0f0, weight::Float32 = 1.0f0)::Nothing`
- `split_second!(ui::UIContext)::Nothing`
- `end_split!(ui::UIContext)::Nothing`

### Interactive Widgets (Concrete Return Values)
- `ui_label!(ui::UIContext, text::String; size_px::Float32 = 16.0f0, color::ColorRGBA = ui.theme.text)::Nothing`
- `ui_button!(ui::UIContext, id::WidgetID, label::String; min_w::Float32 = 96.0f0, height::Float32 = 36.0f0)::Bool`
- `ui_checkbox!(ui::UIContext, id::WidgetID, label::String, checked::Bool)::Bool`
- `ui_toggle!(ui::UIContext, id::WidgetID, label::String, on::Bool)::Bool`
- `ui_slider!(ui::UIContext, id::WidgetID, label::String, value::Float32, min_v::Float32, max_v::Float32)::Float32`
- `ui_text_input!(ui::UIContext, id::WidgetID, buf::TextBuffer; placeholder::String = "", width::Float32 = 220.0f0)::Bool`
- `ui_dropdown!(ui::UIContext, id::WidgetID, selected::Int32, options::Vector{String}; width::Float32 = 200.0f0)::Int32`
- `ui_tab_bar!(ui::UIContext, id::WidgetID, active::Int32, labels::Vector{String})::Int32`

### Focus & Desktop Idle Seams
- `is_focused(ui::UIContext, id::WidgetID)::Bool`
- `request_focus!(ui::UIContext, id::WidgetID)::Nothing`
- `sdl_wait_or_poll_events!(shell, input::InputState, timeout_ms::Int32)::Nothing` *(shared across `SDLWindow` and `GLBackend`)*

---

## 4. Quantitative Invariants

1. **Zero Steady-State Heap Allocations:** `@allocated == 0` per frame across `begin_frame!` + layout + widget emit + `end_frame!` + `execute!` (CPU & GL) in steady state.
2. **Zero Dynamic Dispatch:** Hot layout solver, widget emit, and tessellation/rasterization functions pass `code_typed` with `0` dynamic calls.
3. **Clean Architecture Dependency Rule:** Core files (`types.jl`, `font.jl`, `font_atlas.jl`, `drawlist.jl`, `widgets.jl`, `ui_state.jl`, `layout_engine.jl`, `ui_containers.jl`, `ui_widgets.jl`, `ui_overlays.jl`) contain zero `LIBSDL2`, `SDL_`, `LIBFREETYPE`, `FT_`, `GLBackend`, `GLProcs`, `Framebuffer`, `ccall(`, or `@ccall` references (mechanically enforced in `test/runtests.jl`).
4. **Zero-Dependency AOT:** `Project.toml` remains zero-dependency; `./run.sh trim` compiles cleanly under `juliac --experimental --trim=safe`.
5. **Code Quality & Test Strength:** `./run.sh crap` maintains `Core CRAP <= 30.0` (`0` Core hotspots); critical pure-logic modules (`hit_test`, `layout_engine`, `TextBuffer`) hardened via `./run.sh mutate`.
6. **Layout Performance Budget:** `< 0.25 ms` single-thread CPU layout + `DrawList` emission for a 200-widget dashboard.

---

## 5. Testable Acceptance Criteria

- **AC-1 (Core Split):** `SDFFontAtlas` data types and zero-alloc text helpers reside in Core (`src/font_atlas.jl`) with zero FreeType FFI; `src/ttf_atlas.jl` holds only FreeType loading.
- **AC-2 (Flat 2-Pass Layout & Dynamic Loops):** `begin_frame!` / `end_frame!` resolve nested `HStack`/`VStack`/`ZStack`/`Panel` with plain `if`/`for` loops in `0 B/frame` and `0` dynamic dispatch.
- **AC-3 (Virtual Scroll):** `begin_scroll!` + `scroll_visible_range` renders a 10,000-row list in `< 0.25 ms` and `0 B/frame`, supporting mouse-wheel and scrollbar-thumb drag with exact scissor clipping.
- **AC-4 (Focus Ring & Keyboard Activation):** `Tab` / `Shift+Tab` cycle focus deterministically across visible focusable widgets; `Enter`/`Space` activate focused `Button`, `Checkbox`, `Toggle`, `TabBar`, and `Dropdown`.
- **AC-5 (`TextInput`):** `ui_text_input!` supports ASCII/UTF-8 insertion, backspace/delete, left/right/home/end cursor movement, `Shift` selection, and `Ctrl+A`/`C`/`V`/`X` clipboard operations in `0 B` steady-state allocations.
- **AC-6 (`SplitPane`):** `begin_split!` / `split_second!` / `end_split!` supports horizontal & vertical draggable dividers clamped to `min_px` with persistent ratio in `WidgetStateStore`.
- **AC-7 (`OverlayQueue` & `Dropdown`):** Opening a `ui_dropdown!` inside a clipped `ScrollArea` renders on `Z_POPUP` above all base widgets, captures pointer hits in reverse Z-order, and closes on selection, outside click, or `Escape`.
- **AC-8 (Backend Parity & `--trim=safe`):** All Scene 4 Milestone 1 widgets render identically on CPU, Tiled CPU, and OpenGL 3.3 Core, pass `./run.sh test`, `./run.sh app`, and `./run.sh trim` with exit `0`.
- **AC-9 (Desktop Idle Mode):** `--idle-wait` uses `SDL_WaitEventTimeout` so idle frames do not spin at 100% CPU when no animations or input events are active.

---

## 6. Explicit Non-Goals (Milestone 1)

- **Complex Text Shaping / RTL / IME:** HarfBuzz, FriBidi, emoji color bitmaps, and OS IME pre-edit windows *(Horizon 3)*.
- **OS Accessibility Tree:** AccessKit / AT-SPI bridge *(Horizon 3)*.
- **Multi-Window & Native OS Chrome:** Multi-window popups, OS menu bars, and native file dialogs *(Horizon 3)*.
- **Engineering Plots, Docking & Compute Bridge:** Live 2D waveforms, dockable tab tearing, and double-buffered `Snapshot` compute thread bridge *(Milestone 2)*.
- **Package Rename:** Renaming `StaticGfx` → `Strata` *(dedicated post-M1 slice `M1-S7`)*.

---

## 7. Open Risks & Mitigations

| Risk | Mitigation |
| :--- | :--- |
| **Linux x86_64 SDL2 ABI offsets** for `SDL_TextInputEvent`, `SDL_MouseWheelEvent`, `SDL_Keysym.mod` | Verify exact byte offsets against `<SDL2/SDL_events.h>` using a small C `offsetof` check during `M1-S3`. |
| **UTF-8 multi-byte cursor safety** in `TextBuffer` | Step cursor/backspace along valid UTF-8 codepoint boundaries and pre-allocate `TextBuffer` capacity (`resize!` only on rare overflow). |
| **Fixed-capacity `WidgetStateStore` exhaustion** | Use power-of-two open addressing with generation-counter LRU eviction so steady-state frames never reallocate. |
