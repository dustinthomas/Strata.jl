# ADR-0004: App Platform (`run_app!`), Themes & Dual-Slot Monospace SDF, Virtualized Tables, and `Z_POPUP` Context Menus

- **Status:** Accepted (Milestone 3)
- **Date:** 2026-11-23

## Context

By Milestone 2, StaticGfx had a pure Core layout engine, `ui_plot!`, `SnapshotBridge{T}`, `Z_MODAL`, and `LogBuffer`, but every example app (`demo.jl`, `rga_viewer.jl`, `vacuum_monitor.jl`) duplicated ~150 lines of SDL2/GL/CPU runner loops, CLI argument parsing, and `/proc/self/statm` RSS sampling. Engineering UIs also lacked:
1. Built-in Light/Dark theme switching without per-frame allocations.
2. Monospace typography for tabular numbers and logs without adding a second OpenGL texture unit or breaking single-batch text rendering.
3. A virtualized, sortable `begin_table! / table_row! / end_table!` widget.
4. `Z_POPUP` context menus, hover tooltips, Plot v2 legends/markers, and trim-safe CSV export.

## Decision

1. **Shell App Harness (`src/app_shell.jl`):**
   - Introduce `AppConfig`, `AppMetrics`, `parse_app_args`, and `run_app!(state, render_fn; config, step_fn, args, print_stats, metrics)` in Shell to unify CPU, Tiled CPU, OpenGL 3.3, headless 0-alloc benchmarking, `--idle-wait`, and HiDPI drawable scaling (`dpi_scale` on `Window`/`GLBackend`/`InputState`).
   - Provide `export_plot_csv(path, series)` using trim-safe libc `fopen`/`fputs`/`fprintf`/`fclose` in Shell.
2. **Light/Dark Themes & Dual-Slot Monospace SDF (`src/ui_state.jl`, `src/font_atlas.jl`, `src/ttf_atlas.jl`):**
   - Provide `dark_theme()`, `light_theme()`, and `set_theme!(ui, theme)`.
   - Pack monospace ASCII `32..126` into slots `code | 0x80` (`128..255`) of the existing single `1024×1024` `SDFFontAtlas` via `default_system_mono_font_path()`, normalizing non-ASCII UTF-8 bytes before applying `0x80`. This preserves zero extra GL textures or draw calls.
3. **Virtualized Sortable `begin_table! / table_row! / end_table!` (`src/ui_table.jl`):**
   - Provide `TableColumn` (with `align` and `mono::Bool`), `TableState`, `begin_table!`, `table_row!`, and `end_table!`, reusing `scroll_visible_range` so 10,000+ rows render at `0 B/frame`.
4. **`Z_POPUP` Context Menus, Tooltips & Plot v2 (`src/ui_overlays.jl`, `src/ui_widgets.jl`, `src/ui_plots.jl`):**
   - `begin_context_menu!` / `ui_menu_item!` / `end_context_menu!` push a `Z_POPUP` `OVERLAY_MODAL_CAPTURE` rect followed by `OVERLAY_DROPDOWN` so outside clicks dismiss the menu without passing clicks through to background widgets.
   - `ui_tooltip!` pushes viewport-clamped `OVERLAY_TOOLTIP` items on `Z_POPUP`.
   - `PlotMarker`, `PlotSeriesView.label`, and `PlotConfig.show_legend` add in-plot legends and horizontal/vertical reference lines at `0 B/frame`.

## Consequences

- `rga_viewer`, `vacuum_monitor`, and `vacuum_tools` share `run_app!` and compile to standalone `--trim=safe` binaries (`3.4–4.1 MiB`) with `max_frame_alloc_bytes=0` on both CPU and GL.
- Core remains zero-I/O, zero-FFI, zero-dependency, `0 B/frame`, `0` dynamic dispatch (`code_typed`), and `CRAP <= 30.0`.
