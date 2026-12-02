# Milestone 2: Engineering Tooling, Live Streaming & Desktop Ergonomics (`StaticGfx`)

- **Status:** Draft — Pending User Review
- **Related Slice Plan:** [`docs/specs/milestone-2-slices.md`](./milestone-2-slices.md)
- **Foundation ADRs:** [`ADR-0001`](../adr/0001-static-dispatch-drawlist-aot.md), [`ADR-0002`](../adr/0002-flat-layout-retained-widget-state.md)

---

## 1. Problem Statement & Vision

Milestone 1 established a `0 B/frame` Immediate-Mode GUI Core (`LayoutBuffer`, `WidgetStateStore`, `FocusState`, `OverlayQueue`, `--idle-wait`, `--trim=safe`) and proved it on a standalone RGA Spectrum Analyzer (`examples/rga_viewer.jl`). However, engineering desktop apps still have to hand-roll three critical pieces:

1. **Reusable 2D Plot Widget:** The interactive `Log10`/Linear spectrum plot, zoom/pan, and hover tooltip currently live inside `examples/rga/rga_plot.jl` instead of a reusable Core widget (`ui_plot!`).
2. **Live Streaming Compute Bridge:** Background simulation/DAQ/telemetry loops have no lock-free, zero-alloc `Snapshot{T}` bridge to feed 60+ FPS UI frames without tearing or GC pauses.
3. **Desktop & Multi-Line Ergonomics:** `InputState` lacks right-mouse pan, double-click reset, and `SDL_DROPFILE` drag-and-drop; `OverlayQueue` lacks `begin_modal!`/`end_modal!` on `Z_MODAL`; there is no multi-line scrollable `TextArea` / log viewer; and there is no zero-dependency trim-safe native Linux file/folder picker (`zenity`/`kdialog`).

**Milestone 2 Goal:** Deliver a reusable Core 2D engineering plot engine (`ui_plot!`), a lock-free double-buffered `Snapshot{T}` thread bridge, `Z_MODAL` dialogs, `SDL_DROPFILE` + right-click/double-click input, multi-line `ui_text_area!`, and a trim-safe native Linux file picker — proven end-to-end in Scene 4, an upgraded `examples/rga_viewer.jl`, and a new standalone `examples/vacuum_monitor.jl` (`./run.sh vacuum` + `--trim=safe`).

---

## 2. Ubiquitous Domain Glossary

| Term | Concrete Meaning & Invariants |
| :--- | :--- |
| **`Snapshot{T}` / `SnapshotBridge{T}`** | Wait-free single-producer / single-consumer triple-buffered atomic container (`slots::Tuple{T,T,T}` + packed `@atomic shared::UInt64`). Producer mutates `writer_buffer` and calls `publish!`; UI thread calls `acquire_latest!` at `0 B/frame` without locks. |
| **`PlotSeriesView`** | Concrete `isbits`/view descriptor (`name::String`, `xs::Vector{Float64}`, `ys::Vector{Float64}`, `color::ColorRGBA`, `kind::PlotKind` [`PLOT_LINE`, `PLOT_BAR`, `PLOT_SCATTER`], `fillto::Float64`). |
| **`PlotState`** | Retained per-plot interaction & scratch state (`is_zoomed`, `zoom_domain`, `box_dragging`, `panning`, `hover_valid`, pre-allocated `x_ticks`/`y_ticks` vectors) stored externally or in `LayoutBuffer` with `0 B/frame` steady state. |
| **`ui_plot!`** | Reusable Core 2D plot widget (`PLOT_LINE`, `PLOT_BAR`, `PLOT_SCATTER`, linear & `Log10` Y, wheel zoom, left-drag box zoom, right-drag / `Shift+Drag` pan, double-click reset, crosshair + floating tooltip). |
| **`begin_modal!` / `end_modal!`** | `Z_MODAL` overlay container capturing all underlying pointer/keyboard hits with dimmed backdrop, centered panel, and `Escape` dismissal. |
| **`ui_text_area!`** | Read-only or editable multi-line scrollable text/log viewer backed by pre-allocated `LogBuffer` / `TextBuffer`, clipped via `ScrollArea` at `0 B/frame`. |
| **`SDL_DROPFILE`** | SDL2 file drag-and-drop event decoded into `InputState.dropped_path_buf` (`dropped_len::Int32`, `has_dropped_file::Bool`) using `SDL_free` in Shell. |
| **Native File Picker** | Trim-safe Linux `zenity` / `kdialog` subprocess wrapper (`native_open_file`, `native_open_folder`) via libc `popen`/`pclose` (Shell layer, zero Julia `Project.toml` dependencies). |

---

## 3. Public Seams & Contracts

All Core APIs use concrete types, zero closures, zero I/O, and compile cleanly under `juliac --experimental --trim=safe`.

### Thread Bridge (`src/snapshot.jl` — Core)
- `SnapshotBridge(b1::T, b2::T, b3::T)` / `SnapshotBridge(init_fn)`
- `writer_buffer(b::SnapshotBridge{T})::T`
- `publish!(b::SnapshotBridge{T})::UInt64`
- `acquire_latest!(b::SnapshotBridge{T})::Tuple{T, UInt64, Bool}` *(returns `(front, seq, updated)` with `0` heap allocs)*

### 2D Engineering Plot (`src/ui_plots.jl` — Core)
- `PlotKind` (`PLOT_LINE`, `PLOT_BAR`, `PLOT_SCATTER`), `PlotDomain`, `PlotSeriesView`, `PlotState`, `PlotConfig`
- `ui_plot!(ui::UIContext, id::WidgetID, ps::PlotState, series::Vector{PlotSeriesView}; config::PlotConfig = PlotConfig(), weight::Float32 = 1.0f0)::Bool` *(returns `true` if domain changed)*
- `draw_sdf_sci!(list, atlas, x, y, val, size_px, color)::Float32`
- `draw_sdf_log10_tick!(list, atlas, x, y, exp_val, size_px, color)::Float32`

### Modals, Multi-Line TextArea, & Input (`src/types.jl`, `src/ui_overlays.jl`, `src/ui_widgets.jl`, `src/sdl_events.jl`)
- `InputState` additions: `mouse_right_down::Bool`, `mouse_right_clicked::Bool`, `mouse_double_clicked::Bool`, `dropped_path_buf::Vector{UInt8}`, `dropped_len::Int32`, `input_dropped_path(input)::String`
- `begin_modal!(ui::UIContext, id::WidgetID, title::String; width::Float32 = 420.0f0, height::Float32 = 240.0f0)::Bool`
- `end_modal!(ui::UIContext)::Nothing`
- `LogBuffer` (`push_log_line!`, `clear_log!`) + `ui_text_area!(ui::UIContext, id::WidgetID, log::LogBuffer; height::Float32 = 160.0f0, weight::Float32 = 0.0f0)::Nothing`

### Native Linux File Picker (`src/sdl_events.jl` — Shell)
- `native_open_file(; title::String = "Open File", start_dir::String = "", filter_ext::String = "")::String`
- `native_open_folder(; title::String = "Select Folder", start_dir::String = "")::String`

---

## 4. Quantitative Invariants

1. **Zero Steady-State Allocations:** `@allocated == 0` per frame across `acquire_latest!`, `ui_plot!`, `ui_text_area!`, `begin_modal!`/`end_modal!`, and `end_frame!` across CPU, Tiled CPU, OpenGL 3.3 Core, and `--trim=safe`.
2. **Zero Dynamic Dispatch:** All hot Core functions pass `code_typed` with `0` dynamic calls.
3. **Clean Architecture Dependency Rule:** Core files (`src/snapshot.jl`, `src/ui_plots.jl`, `src/ui_overlays.jl`, `src/ui_widgets.jl`) contain zero `LIBSDL2`, `SDL_`, `popen`, `Framebuffer`, or `ccall`. Shell (`src/sdl_events.jl`) holds `SDL_DROPFILE` and `popen` file picker.
4. **AOT & Zero-Dependency Discipline:** `Project.toml` stays zero-dependency; `./run.sh trim`, `./run.sh rga-trim`, and `./run.sh vacuum-trim` compile cleanly under `juliac --experimental --trim=safe`.
5. **Core CRAP <= 30.0:** `./run.sh crap` reports `0` Core hotspots.

---

## 5. Testable Acceptance Criteria

- **AC-1 (`SnapshotBridge{T}`):** Background `@spawn` producer publishes 1,000+ updates while UI thread calls `acquire_latest!` with `0` allocations, zero torn reads, and clean shutdown.
- **AC-2 (`ui_plot!`):** Renders `PLOT_LINE`, `PLOT_BAR`, and `PLOT_SCATTER` in linear and `Log10` modes with `0 B/frame`; supports wheel zoom, box zoom, right-drag / `Shift+Drag` pan, double-click reset, and hover tooltip.
- **AC-3 (Input & `SDL_DROPFILE`):** `SDL_MOUSEBUTTONDOWN`/`UP` right-button (`button == 3`), `clicks >= 2` double-click, and `SDL_DROPFILE` (`0x1000`) decode accurately (C `offsetof` verified against `<SDL2/SDL_events.h>`).
- **AC-4 (`Z_MODAL` & `ui_text_area!`):** Active modal dims background, blocks clicks/keys to base widgets, closes on `Escape` or Close button; `ui_text_area!` renders clipped scrollable lines at `0 B/frame`.
- **AC-5 (Native File Picker):** `native_open_file` / `native_open_folder` compile cleanly under `--trim=safe` and gracefully return `""` on cancel or missing `zenity`/`kdialog`.
- **AC-6 (Proving Grounds):**
  - Scene 4 showcases live `SnapshotBridge` streaming telemetry into `ui_plot!` + `ui_text_area!` log drawer + `Z_MODAL` inspector modal at `0 B/frame`.
  - `examples/rga_viewer.jl` uses Core `ui_plot!`, right-drag pan, double-click reset, `SDL_DROPFILE`, and native `Open File` / `Folder` buttons (`build/staticgfx_rga` passes `--trim=safe` and `0 B/frame`).
  - `examples/vacuum_monitor.jl` (`./run.sh vacuum` & `./run.sh vacuum-trim`) streams simulated multi-channel vacuum gauge telemetry via `SnapshotBridge` into `ui_plot!` + `ui_text_area!` at `0 B/frame`.

---

## 6. Explicit Non-Goals (Milestone 2)

- **Multi-Window OS Chrome & Dockable Tab Tearing:** *(Milestone 3)*.
- **Full Editable Multi-Line Code Editor (syntax highlighting / soft-wrap / IME):** *(Milestone 3)*.
- **Direct Hardware Serial/VISA Drivers:** `examples/vacuum_monitor.jl` uses a deterministic background simulator thread; real serial/USB drivers belong in downstream apps.
