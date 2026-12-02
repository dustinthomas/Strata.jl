# Milestone 3 Behavioral PRD: App Platform, Ergonomics & Engineering Data UI

- **Status:** Draft — Pending Owner Review
- **Scope:** `StaticGfx` Shell (`run_app!`, HiDPI), Core (`Theme` presets, Dual-Slot Monospace SDF, `begin_table! / table_row! / end_table!`, `begin_context_menu!`, `ui_tooltip!`, Plot v2), and Downstream Apps (`rga_viewer`, `vacuum_monitor`, `vacuum_tools`)
- **Foundation ADRs:** [`ADR-0001`](../adr/0001-static-dispatch-drawlist-aot.md), [`ADR-0002`](../adr/0002-flat-layout-retained-widget-state.md), [`ADR-0003`](../adr/0003-snapshot-bridge-and-engineering-plots.md)

---

## 1. Problem Statement

Milestone 2 delivered zero-alloc `SnapshotBridge{T}`, `ui_plot!`, `Z_MODAL`, `LogBuffer`, and native pickers, proving `0 B/frame` across two standalone engineering apps. Four ergonomics and data-UI gaps now block rapid app development and polished desktop UX:

1. **Runner Boilerplate (~150 LOC per app):** Every app (`demo.jl`, `rga_viewer.jl`, `vacuum_monitor.jl`) duplicates CLI flag parsing (`--headless`, `--backend=...`, `--idle-wait`, `--frames`), SDL/GL/CPU/Tiled window setup, resize handling, FPS/RSS sampling, and headless zero-alloc reporting.
2. **HiDPI & Visual Polish:** Windows on HiDPI displays do not expose `dpi_scale` (`SDL_GL_GetDrawableSize` / `SDL_GetWindowSize` ratio), and only a single dark theme + single proportional font exist (causing jittery unaligned numeric columns in tables, metrics, and logs).
3. **Tabular & Contextual Data UI:** Engineering tools need virtualized sortable data tables (`begin_table! / table_row! / end_table!` at `0 B/frame` for 10k+ rows), right-click `Z_POPUP` context menus (`begin_context_menu!`), and hover tooltips (`ui_tooltip!`).
4. **Plot v2:** Multi-series plots lack an in-plot legend (`PlotSeriesView.label`), horizontal/vertical threshold reference lines (`PlotMarker`, e.g., alarm limits or target masses), and CSV export (`export_plot_csv`).

---

## 2. Domain Glossary (Ubiquitous Language)

| Term | Layer | Contract & Invariant |
| :--- | :--- | :--- |
| `AppConfig` / `run_app!` | Shell (`src/app_shell.jl`) | Typed, closure-free application runner parsing CLI args, managing CPU/Tiled/GL backends, HiDPI scaling, headless zero-alloc gate, and `--idle-wait`. |
| `dpi_scale` | Core (`InputState`) + Shell | `Float32` drawable-to-logical scale factor (`>= 1.0f0`), updated on window creation and resize. |
| `dark_theme()` / `light_theme()` / `set_theme!` | Core (`src/ui_state.jl`, `src/layout_engine.jl`) | Zero-alloc built-in `Theme` presets switchable at runtime (`ui.theme = ...`). |
| Dual-Slot `SDFFontAtlas` (`code \| 0x80`) | Core (`src/font_atlas.jl`) + Adapter (`src/ttf_atlas.jl`) | Packs proportional ASCII `32..126` (`1..127`) and monospace ASCII `32..126` (`128..255`, `b \| 0x80`) into a **single** `1024×1024` texture (`DrawCommand` stays 40 B `isbits`, `GLBackend` keeps 1 texture binding). |
| `TableColumn` / `TableState` / `begin_table!` / `table_row!` / `end_table!` | Core (`src/ui_table.jl`) | Virtualized sortable data table built on `scroll_visible_range`; supports clickable sort headers, row selection, and `mono` numeric cells at `0 B/frame`. |
| `begin_context_menu!` / `ui_menu_item!` / `end_context_menu!` | Core (`src/ui_overlays.jl`, `src/ui_widgets.jl`) | `Z_POPUP` context menu opened on right-click, clamped to viewport, dismissed on item click, outside click, or `Escape`. |
| `ui_tooltip!` | Core (`src/ui_overlays.jl`, `src/ui_widgets.jl`) | `Z_POPUP` hover tooltip attached to the immediately preceding widget's `WidgetID` rect. |
| `PlotMarker` / `export_plot_csv` | Core (`src/ui_plots.jl`) + Shell (`src/app_shell.jl`) | Horizontal/vertical reference line in `PlotConfig` + trim-safe Shell/App CSV exporter (`0` I/O in Core). |

---

## 3. Public Seams & Contracts

1. **Application Runner (`src/app_shell.jl`):**
   - `AppConfig(; title = "StaticGfx App", width = 1280, height = 800, backend = Int32(2), vsync = true, idle_wait = false, headless = false, frames = 20, mono_font = true)`
   - `run_app!(state::S, render_fn::F; config::AppConfig = AppConfig(), step_fn::G = _noop_step, args::Vector{String} = ARGS)::Cint`
   - Supports `--backend=cpu|tiled|gl`, `--headless`, `--no-vsync`, `--idle-wait`, `--frames=N`, `--width=W`, `--height=H`. Prints `max_frame_alloc_bytes=` in headless mode.

2. **Themes & Monospace SDF (`src/ui_state.jl`, `src/font_atlas.jl`, `src/ttf_atlas.jl`):**
   - `dark_theme()::Theme`, `light_theme()::Theme`, `set_theme!(ui::UIContext, th::Theme)::Nothing`.
   - `default_system_mono_font_path()::String` and `load_sdf_font(path::String; base_px::Int = 40, atlas_size::Int = 1024, mono_path::String = "")::SDFFontAtlas`.
   - `mono::Bool = false` keyword parameter on `measure_text_width`, `draw_sdf_text!`, `ui_label!`, `ui_text_area!`. When `mono == true` and monospace glyphs are loaded, emits `SDFGlyph(..., b | 0x80)` (falling back to proportional if no mono font is present).

3. **Virtualized Sortable Table (`src/ui_table.jl`):**
   - `TableColumn(header::String; width::Float32 = 120.0f0, weight::Float32 = 0.0f0, align::Align = ALIGN_START, sortable::Bool = true, mono::Bool = false)`
   - `mutable struct TableState`: `sort_col::Int32`, `sort_asc::Bool`, `sort_changed::Bool`, `selected_row::Int32`, `hovered_row::Int32`.
   - `begin_table!(ui::UIContext, id::WidgetID, st::TableState, cols::Vector{TableColumn}, total_rows::Int; row_h::Float32 = 26.0f0, height::Float32 = 240.0f0, weight::Float32 = 1.0f0)::UnitRange{Int}`
   - `table_row!(ui::UIContext, st::TableState, row_idx::Int, cells::Vector{String}, cols::Vector{TableColumn})::Bool` (returns `true` if clicked).
   - `end_table!(ui::UIContext)::Nothing`

4. **Context Menus, Tooltips & Plot v2 (`src/ui_overlays.jl`, `src/ui_plots.jl`, `src/ui_widgets.jl`, `src/app_shell.jl`):**
   - `begin_context_menu!(ui::UIContext, id::WidgetID, target_id::WidgetID; width::Float32 = 180.0f0)::Bool`, `ui_menu_item!(ui::UIContext, id::WidgetID, label::String)::Bool`, `end_context_menu!(ui::UIContext)::Nothing`.
   - `ui_tooltip!(ui::UIContext, target_id::WidgetID, text::String)::Nothing`.
   - `struct PlotMarker` (`axis::UInt8` `0=X, 1=Y`, `value::Float64`, `color::ColorRGBA`, `label::String`), `PlotSeriesView(...; label::String = "")`, `PlotConfig(...; show_legend::Bool = true, markers::Vector{PlotMarker} = PlotMarker[])`, and `export_plot_csv(path::String, series::Vector{PlotSeriesView})::Bool` (in Shell `src/app_shell.jl`).

---

## 4. Quantitative Invariants

- **Zero external dependencies** in `Project.toml`.
- **40-byte `isbits` `DrawCommand`** and **1 `GLBackend` SDF texture binding** (dual-slot monospace uses `code | 0x80` in the existing 256-entry `SDFFontAtlas`).
- **`0 B/frame` steady-state allocations** (`@allocated == 0`, `max_frame_alloc_bytes=0`) across `run_app!`, `begin_table! / table_row! / end_table!` (10k+ rows), `begin_context_menu!`, `ui_tooltip!`, and Plot v2 on CPU, Tiled CPU, GL, and `juliac --trim=safe`.
- **Zero dynamic dispatch** (`code_typed`) on Core hot paths and `run_app!`.
- **Core `CRAP <= 30.0`** (`0` Core hotspots) and **Clean Architecture Dependency Rule** passing across all Core files.

---

## 5. Acceptance Criteria

- **AC-1 (`run_app!` + HiDPI):** Migrated apps (`rga_viewer`, `vacuum_monitor`) eliminate custom SDL/GL/CPU runner loops while preserving `0 B/frame` and `--trim=safe` (`./run.sh rga-trim`, `./run.sh vacuum-trim`).
- **AC-2 (Themes + Monospace):** `light_theme()` and `dark_theme()` switch cleanly at runtime; `mono = true` renders fixed-advance monospace glyphs from the single `1024×1024` atlas with zero extra GL draw calls.
- **AC-3 (`begin_table! / table_row! / end_table!`):** 10,000-row virtualized table renders `< 0.3 ms` at `0 B/frame`, sorts via header clicks (`st.sort_changed`), and tracks `selected_row` / `hovered_row`.
- **AC-4 (Context Menus & Tooltips):** Right-click opens `Z_POPUP` menu clamped to viewport; clicking outside or pressing `Escape` closes it without passing clicks through; `ui_tooltip!` displays cleanly above hovered widgets.
- **AC-5 (Plot v2):** In-plot legend renders labeled series, `PlotMarker` renders horizontal/vertical threshold lines, and `export_plot_csv` writes valid CSV files cleanly from Shell/App code.
- **AC-6 (`vacuum_tools` App):** New standalone `examples/vacuum_tools.jl` (`./run.sh vtools` & `./run.sh vtools-trim`) implements vacuum unit conversion (`Torr`, `mbar`, `Pa`, `atm`, `psi`, `mTorr`) and multi-gauge regime/calibration curves using `run_app!`, `begin_table! / table_row! / end_table!`, `ui_plot!`, `light_theme`/`dark_theme`, and monospace numbers at `0 B/frame`.

---

## 6. Explicit Non-Goals (Deferred to Milestone 4)

- `Texture2D` / `ImageQuad` arbitrary image & 2D heatmap rendering (`ui_heatmap!`)
- PNG image export (`export_png`)
- `ParticleLife` 2D simulation port
- Package rename from `StaticGfx` (deferred until `v0.1` public tag)
