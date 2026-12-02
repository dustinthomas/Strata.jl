# Milestone 5 Behavioral PRD & Slice Plan: Controls Instrumentation, Engineering Typography & `ui_canvas!`

- **Status:** Implemented
- **Slice Plan:** [`docs/specs/milestone-5-slices.md`](./milestone-5-slices.md)
- **Scope:** Core (`FontSlot`, Engineering Unicode `SDFFontAtlas` v2, `ui_canvas!` / `end_base!` / `begin_canvas!` / `end_canvas!` / `end_overlays!`, `ui_icons.jl`, `ui_controls.jl` with `ui_spinbox!`, `ui_gauge!`, `ui_led!`, `ui_segmented!`), Adapters (CPU / Tiled CPU / OpenGL 3.3 SDF v2 + `SGF2` disk cache), and Apps (`ParticleLife` canvas Z-order retrofit + flagship `ProcessHMI` Vacuum & Thermal P&ID Controller)
- **Foundation ADRs:** [`ADR-0001`](../adr/0001-static-dispatch-drawlist-aot.md), [`ADR-0002`](../adr/0002-flat-layout-retained-widget-state.md), [`ADR-0003`](../adr/0003-snapshot-bridge-and-engineering-plots.md), [`ADR-0004`](../adr/0004-app-shell-themes-tables.md), [`ADR-0005`](../adr/0005-textures-heatmaps-png-and-atlas-cache.md), [`ADR-0006`](../adr/0006-controls-typography-canvas.md)

---

## 1. Problem Statement

Milestones 1–4 proved that StaticGfx delivers a `3.5–4.2 MiB` zero-dependency native binary with `0 B/frame` allocations and `~7 ms` warm startup. To elevate StaticGfx from a developer graphics/UI toolkit into a **world-class engineering & controls dashboard library** (prior to Phase B desktop generalization), four Core gaps must be closed:

1. **ASCII-Only, Single-Weight Text:** Engineering and SCADA displays require Unicode symbols (`μ`, `Ω`, `°`, `±`, `Δ`, `π`, `²`, `³`, `×`, `÷`, `≤`, `≥`, `≈`, `→`, `•`, `—`) and **Bold** visual hierarchy alongside Regular & Monospace.
2. **Post-`end_frame!` Canvas Z-Order Hazard:** Custom 2D canvases (e.g., `ParticleLife` particles and clickable force matrix) currently draw *after* `end_frame!`, which risks overdrawing `Z_POPUP` tooltips, dropdowns, context menus, and `Z_MODAL` dialogs.
3. **Missing Controls & Instrumentation Primitives:** Controls HMIs require precision setpoint spinboxes (with scientific notation, unit suffixes, and controls-safe explicit commit vs. opt-in live mode), radial arc gauges with threshold zones, multi-state LED/interlock annunciators, segmented mode selectors, and crisp vector icons.
4. **No End-to-End P&ID Controls Showcase:** An integrated Vacuum & Thermal P&ID Process Controller HMI is needed to prove all controls, typography, icon, and `ui_canvas!` seams together at `0 B/frame` under `juliac --trim=safe`.

---

## 2. Domain Glossary (Ubiquitous Language)

| Term | Layer | Contract & Invariant |
| :--- | :--- | :--- |
| **`FontSlot`** | Core (`src/types.jl`, `src/font_atlas.jl`) | `@enum FontSlot::UInt8`: `FONT_REGULAR = 0x00`, `FONT_MONO = 0x01`, `FONT_BOLD = 0x02`, stored in `DrawCommand._pad1` (existing padding byte — `DrawCommand` stays `36` bytes `isbits`). |
| **Engineering Unicode Table** | Core (`src/font_atlas.jl`) + Adapter (`src/ttf_atlas.jl`) | Fixed `1..144` glyph index per `FontSlot`: `1..96` ASCII (`0x20..0x7f`) + `97..144` curated symbols (`° ± μ Ω Δ π σ α β γ λ θ φ ω ² ³ × ÷ ≤ ≥ ≈ ≠ ∞ → ← ↑ ↓ ↔ • — – … ✓ ✕` + reserved), decoded in O(1) directly from UTF-8 bytes with `0 B` alloc; disk cache bumped to `SGF2`. |
| **`CanvasStage`** | Core (`src/layout_engine.jl`, `src/ui_widgets.jl`) | Two-stage frame flush (`end_base!(ui, list)` → `begin_canvas!(ui, list, id)` / app draw / `end_canvas!(ui, list)` → `end_overlays!(ui, list)`). Guarantees custom graphics clip to their laid-out `Rect` inside `Z_BASE`, strictly under `Z_POPUP` and `Z_MODAL`. `end_frame!(ui, list)` remains unchanged (`end_base!` + `end_overlays!`). |
| **`IconKind`** | Core (`src/ui_icons.jl`) | Pure-Core `@enum IconKind::UInt8` geometric vector icons (`ICON_PLAY`, `ICON_PAUSE`, `ICON_STOP`, `ICON_SAVE`, `ICON_FOLDER`, `ICON_SETTINGS`, `ICON_RESET`, `ICON_ALERT`, `ICON_LOCK`, `ICON_UNLOCK`, `ICON_SUN`, `ICON_MOON`, `ICON_PLUS`, `ICON_MINUS`, `ICON_CHECK`, `ICON_CLOSE`, `ICON_VALVE`, `ICON_PUMP`, `ICON_ZOOM_IN`, `ICON_ZOOM_OUT`, `ICON_THERM`, `ICON_GAUGE`) rendered via `DrawList` primitives at `0 B/frame`. |
| **`SpinBoxState`** | Core (`src/ui_controls.jl`) | Caller-owned zero-alloc state (`TextBuffer(32)`, `editing`, `draft_dirty`, `last_val`) for `ui_spinbox!`. Defaults to controls-safe explicit commit (`live = false`: amber draft highlight, `Enter` commits, `Esc` reverts); supports `live = true`, `↑/↓` buttons, focused scroll-wheel (`Shift`=10×, `Ctrl`=0.1×), scientific notation (`2.5e-6`), and Unicode units (`Torr`, `°C`, `μm`, `Ω`). |
| **`GaugeConfig`** | Core (`src/ui_controls.jl`) | Concrete `struct` defining `min_val`, `max_val`, `warn_val`, `fault_val`, `units`, `label`, and `scientific::Bool` for `ui_gauge!`. |
| **`AnnunciatorState`** | Core (`src/ui_controls.jl`) | `@enum AnnunciatorState::UInt8`: `STATUS_OFF`, `STATUS_OK`, `STATUS_WARN`, `STATUS_FAULT`, `STATUS_LOCKED` for `ui_led!`. |
| **`ProcessHMIAppState`** | App (`examples/process_hmi/`) | Flagship Vacuum & Thermal P&ID Process Controller HMI (`./run.sh hmi`, `./run.sh hmi-trim`). |

---

## 3. Public Seams & Contracts

1. **Engineering Unicode & Bold SDF Typography (`src/types.jl`, `src/font_atlas.jl`, `src/ttf_atlas.jl`, `src/rasterizer.jl`, `src/tiled_rasterizer.jl`, `src/gl_backend.jl`):**
   - `FontSlot` (`FONT_REGULAR`, `FONT_MONO`, `FONT_BOLD`), `SDFFontAtlas.bold_loaded::Bool`, `SGF2` disk cache magic.
   - `default_system_bold_font_path()::String` and `load_sdf_font(path::String; base_px::Int = 40, atlas_size::Int = 2048, mono_path::String = "", bold_path::String = "", use_cache::Bool = true)::SDFFontAtlas`.
   - `bold::Bool = false` keyword parameter on `measure_text_width`, `draw_sdf_text!`, `ui_label!`, with zero-alloc UTF-8 decoding across all curated engineering symbols.

2. **First-Class `ui_canvas!` & 2-Stage Flush (`src/layout_engine.jl`, `src/ui_widgets.jl`):**
   - `ui_canvas!(ui::UIContext, id::WidgetID; width::Float32 = 240.0f0, height::Float32 = 180.0f0, weight::Float32 = 1.0f0)::Nothing`.
   - `end_base!(ui::UIContext, list::DrawList)::Nothing` — resolves layout and emits `Z_BASE` widgets.
   - `begin_canvas!(ui::UIContext, list::DrawList, id::WidgetID)::Tuple{Rect, Bool}` — returns `(rect, can_interact)` where `can_interact` checks `!ui.overlays.modal_active && !overlay_pointer_captured(ui.overlays) && ui.active_id == WIDGET_ID_NONE`, and pushes `ClipRect` for `rect`.
   - `end_canvas!(ui::UIContext, list::DrawList)::Nothing` — pops the canvas clip rect.
   - `end_overlays!(ui::UIContext, list::DrawList)::Nothing` — flushes `Z_POPUP` and `Z_MODAL` overlays strictly above all base widgets and canvases.
   - `end_frame!(ui::UIContext, list::DrawList)::Nothing` remains `(end_base!(ui, list); end_overlays!(ui, list))`.

3. **Pure-Core Vector Icons (`src/ui_icons.jl`):**
   - `draw_icon!(list::DrawList, icon::IconKind, x::Float32, y::Float32, size::Float32, color::ColorRGBA)::Nothing`
   - `ui_icon!(ui::UIContext, icon::IconKind; size::Float32 = 16.0f0, color::ColorRGBA = ui.theme.text)::Nothing`
   - `ui_icon_button!(ui::UIContext, id::WidgetID, icon::IconKind, label::String = ""; size::Float32 = 16.0f0, min_w::Float32 = 34.0f0, height::Float32 = 30.0f0, weight::Float32 = 0.0f0)::Bool`

4. **Precision Controls & Instrumentation (`src/ui_controls.jl`):**
   - `SpinBoxState(initial::Float64 = 0.0)`
   - `ui_spinbox!(ui::UIContext, id::WidgetID, st::SpinBoxState, val::Float64, min_v::Float64, max_v::Float64; step::Float64 = 1.0, units::String = "", scientific::Bool = false, live::Bool = false, width::Float32 = 180.0f0, height::Float32 = 28.0f0)::Tuple{Float64, Bool}`
   - `ui_gauge!(ui::UIContext, id::WidgetID, val::Float64, cfg::GaugeConfig; width::Float32 = 140.0f0, height::Float32 = 120.0f0, weight::Float32 = 0.0f0)::Nothing`
   - `ui_led!(ui::UIContext, label::String, state::AnnunciatorState; size::Float32 = 12.0f0, mono::Bool = false)::Nothing`
   - `ui_segmented!(ui::UIContext, id::WidgetID, labels::Vector{String}, active::Int32; height::Float32 = 28.0f0, weight::Float32 = 0.0f0)::Int32`

---

## 4. Quantitative Invariants

- **Zero external dependencies** in `Project.toml`.
- **`sizeof(DrawCommand) == 36` (`isbits`)** — `FontSlot` uses existing padding byte `_pad1`.
- **`0 B/frame` steady-state allocations** (`@allocated == 0`, `max_frame_alloc_bytes=0`) across Unicode SDF text, `ui_canvas!`, `ui_icons`, `ui_spinbox!`, `ui_gauge!`, `ui_led!`, `ui_segmented!`, and `ProcessHMI` on CPU, Tiled CPU, OpenGL 3.3, and `juliac --trim=safe`.
- **Zero dynamic dispatch** (`code_typed`) on Core hot paths.
- **Core `CRAP <= 30.0`** (`0` hotspots) and **Clean Architecture Dependency Rule** passing across all Core modules.
- **Trim-safe live stepping:** No spawned background Julia `Task`s in `juliac --trim=safe` `@main` entrypoints; live simulation/HMI stepping runs via `run_app!(...; step_fn = ...)` over `SnapshotBridge`.

---

## 5. Acceptance Criteria

- **AC-1 (Engineering Unicode + Bold):** Strings containing `μ`, `Ω`, `°`, `±`, `Δ`, `²`, `→`, `≤`, `≥` render crisply in Regular, Bold, and Mono across CPU, Tiled CPU, and OpenGL 3.3 (`SGF2` cache hit/miss parity) at `0 B/frame`.
- **AC-2 (`ui_canvas!` Z-Order):** `ParticleLife` and `ProcessHMI` draw inside `begin_canvas!`/`end_canvas!` between `end_base!` and `end_overlays!`; `Z_POPUP` context menus, tooltips, and `Z_MODAL` dialogs strictly overdraw canvases and block pointer passthrough.
- **AC-3 (Vector Icons):** All `IconKind` variants render cleanly across CPU/Tiled/GL at `0 B/frame` without external image assets.
- **AC-4 (`ui_spinbox!`):** Supports `live = false` (draft amber highlight, `Enter` commit, `Esc` revert) and `live = true`, `↑/↓` steppers, focused scroll-wheel (`Shift`=10×, `Ctrl`=0.1×), scientific notation, and unit suffixes at `0 B/frame`.
- **AC-5 (`ui_gauge!`, `ui_led!`, `ui_segmented!`):** Radial arc gauge, multi-state LED annunciators, and segmented selector render with `0 B/frame` and `0` dynamic dispatch.
- **AC-6 (`ProcessHMI` Flagship App):** `examples/process_hmi.jl` (`./run.sh hmi`, `./run.sh hmi-trim`) renders an interactive Vacuum & Thermal P&ID schematic in `ui_canvas!` (chamber, turbo/roughing pumps, clickable interlocked valves), live gauges, LEDs, spinboxes, icon toolbar, and `ui_plot!` at `0 B/frame` with verified `sim_steps_delta >= 20`.

---

## 6. Tracer-Bullet Vertical Slice DAG

| Slice | Vertical Goal | Pre-Agreed Public Seam | Depends On | File Ownership | Exact Verification Oracle |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **M5-S1** | **Engineering Unicode & Bold SDF Typography** across CPU, Tiled CPU & GL + `SGF2` disk cache | `FontSlot`, `bold::Bool`, `load_sdf_font(...; bold_path)`, UTF-8 symbol table `1..144` | — | `src/types.jl`, `src/font_atlas.jl`, `src/drawlist.jl`, `src/ttf_atlas.jl`, `src/rasterizer.jl`, `src/tiled_rasterizer.jl`, `src/gl_backend.jl`, `src/ui_widgets.jl`, `test/test_typography.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_typography.jl`, `./run.sh test`, `./run.sh app`, `./run.sh trim` (`exit 0`) |
| **M5-S2** | **First-Class `ui_canvas!` + 2-Stage Flush** + retrofit `ParticleLife` Z-order & overlay isolation | `ui_canvas!`, `end_base!`, `begin_canvas!`, `end_canvas!`, `end_overlays!` | — | `src/layout_engine.jl`, `src/ui_widgets.jl`, `src/StaticGfx.jl`, `examples/particle_life/plife_app.jl`, `test/test_canvas.jl`, `test/test_plife_example.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_canvas.jl`, `julia -t 4 --startup-file=no --project=. test/test_plife_example.jl`, `./run.sh plife-trim`, `./run.sh test` (`exit 0`) |
| **M5-S3** | **Pure-Core Vector Icons + Controls-Safe `ui_spinbox!`** (`live = false`/`true`, scientific, units) | `IconKind`, `draw_icon!`, `ui_icon!`, `ui_icon_button!`, `SpinBoxState`, `ui_spinbox!` | `M5-S1` | `src/ui_icons.jl`, `src/ui_controls.jl`, `src/StaticGfx.jl`, `test/test_controls.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_controls.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`, Core CRAP ≤ 30) |
| **M5-S4** | **Instrumentation Widgets:** Radial Gauge (`ui_gauge!`), LED (`ui_led!`), Segmented (`ui_segmented!`) | `GaugeConfig`, `ui_gauge!`, `AnnunciatorState`, `ui_led!`, `ui_segmented!` | `M5-S1`, `M5-S3` | `src/ui_controls.jl`, `src/StaticGfx.jl`, `src/demo_scenes.jl`, `test/test_controls.jl`, `test/visual_regression.jl` | `julia --startup-file=no --project=. test/test_controls.jl`, `./run.sh test`, `./run.sh app`, `./run.sh crap` (`exit 0`) |
| **M5-S5** | **Flagship Vacuum & Thermal P&ID Process Controller HMI** + `ADR-0006` + Docs + CI Parity | `ProcessHMIAppState`, `step_hmi!`, `build_hmi_frame!`, `./run.sh hmi`, `./run.sh hmi-trim` | `M5-S1..S4` | `examples/process_hmi.jl`, `examples/process_hmi/hmi_app.jl`, `scripts/build_hmi_trimmed.jl`, `test/test_hmi_example.jl`, `run.sh`, `docs/adr/0006-controls-typography-canvas.md`, `docs/ONTOLOGY.md`, `README.md`, `AGENTS.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml` | `julia --startup-file=no --project=. test/test_hmi_example.jl`, `./run.sh hmi-trim`, `./run.sh test`, `./run.sh app`, `./run.sh crap`, independent `validator` `APPROVED` (`exit 0`) |

---

## 7. Explicit Non-Goals (Queued for Milestone 6 & Phase B)

- **Milestone 6 (Pro Plotting, Workstation Chrome & Hardware I/O):**
  - Plot v3: Dual Y-axis, linked multi-plot crosshairs & X-zoom, interactive `C1`/`C2` cursors (`Δx`, `Δy`, `1/Δx`), 100k-point min-max envelope decimation.
  - Workstation Chrome: Menu Bar, Status Bar, Keyboard Shortcut Registry, Toast Notifications, Collapsible Accordion Sections, Trim-safe INI/TOML-lite Settings Persistence.
  - Trim-safe POSIX `poll()` live I/O (`src/io_poll.jl`) for TCP, UDP, and Linux Serial (`termios`).
- **Phase B (Milestones 7–8 — Generalized Desktop Qt Rival):**
  - `ui_tree!`, Grid & Form layouts, Scoped Styling (`push_style!`/`pop_style!`), Multi-line Text/Code Editor, Searchable ComboBox, Color Picker, Command Palette (`Ctrl+K`), Dockable/Tear-off Panes, Multi-Window, Cross-Platform Linux/Windows/macOS parity.
