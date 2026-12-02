# ADR 0012: Desktop Polish, Everyday Widgets, Plot v4, and Core Ergonomics

- **Status:** Accepted
- **Date:** 2026-11-26
- **PRD:** [`docs/specs/milestone-11-desktop-polish.md`](../specs/milestone-11-desktop-polish.md)

## Context

Following Milestone 10 (Live Engineer Dev Mode, Visual UI Builder, `.sgui` codegen, and live attach), StaticGfx already provided zero-allocation layout, scientific plots, docking, multi-window routing, and shared-memory IPC. However, desktop-grade ergonomics still lacked OS mouse cursor feedback, scoped widget disabling, smooth hover/press micro-animations, layered drop shadows on popups/modals, hover-dwell tooltips, theme presets and runtime scaling, everyday desktop widgets (`Separator`, `Badge`, `RadioGroup`, `RangeSlider`, `Popover`, `WrappedText`, `ui_knob!`), Plot v4 (`PLOT_STEP`, `PLOT_AREA`, error bands, clickable legend toggling, offscreen PNG export), zero-allocation buffer Undo/Redo + Find, 2D scrolling, and resizable table columns.

## Decision

1. **OS Mouse Cursors, Scoped Disabled State & `ui_needs_redraw` (`M11-S1`):**
   - `UIContext` tracks `cursor::CursorKind`, `disabled_stack`/`disabled_depth`, `animating`, `tooltip_hover_id`/`tooltip_hover_s`, and `ui_scale`.
   - `begin_disabled!(ui, cond)` / `end_disabled!(ui)` dims widget colors via `NODE_FLAG_DISABLED` and suppresses pointer hits, focus registration, and key handling with `0 B/frame`.
   - `src/sdl.jl` caches `SDL_CreateSystemCursor` handles in `SDLCursorCache` and applies `ui_cursor(ui)` per frame. `ui_needs_redraw(ui)` lets `--idle-wait` apps wake at ~60 Hz during active animations, hover-dwell timers, or toast lifetimes, then return to 0% idle CPU.

2. **Micro-Animations, Pure-Core Layered Shadows, Dwell Tooltips & Ellipsis (`M11-S2`):**
   - `WidgetEntry.hover_t` / `active_t` step smoothly via `state_step_anim!` for buttons and toggle thumbs, setting `ui.animating = true` while in flight.
   - `_emit_layered_shadow!` emits concentric translucent `RoundedRect` fills behind `Z_POPUP` and `Z_MODAL` surfaces (`OVERLAY_DROPDOWN`, `OVERLAY_TOOLTIP`, `OVERLAY_TOAST`, `NODE_MODAL`, `NODE_POPOVER`), preserving `sizeof(DrawCommand) == 36` and exact CPU/Tiled/GL parity.
   - `ui_tooltip!` defaults to `delay_s = 0.35f0` hover dwell; `draw_sdf_text_ellipsis!` truncates clipped text with `…` in `0 B`.

3. **Theme Presets, `scale_theme`, `Ctrl±`/`Ctrl+0` Zoom, INI Themes & Custom Fonts (`M11-S3`):**
   - Added `compact_theme()`, `high_contrast_theme()`, `scale_theme(th, factor)`, and `with_theme(th; ...)`.
   - Added trim-safe `save_theme_ini` / `load_theme_ini` in `src/settings.jl` (Shell) and `AppConfig` custom font paths + `ui_scale` + `Ctrl±`/`Ctrl+0` live zoom in `src/app_shell.jl`.

4. **Everyday Desktop Widgets (`M11-S4`):**
   - Added `ui_separator!`, `ui_badge!`, `ui_radio_group!`, `ui_range_slider!`, `begin_popover!` / `end_popover!` (root `NODE_POPOVER` with `Z_POPUP` capture and outside-click/`Escape` dismissal), and zero-alloc `ui_text_wrapped!` using `draw_sdf_text_range!`.

5. **Engineering Controls & Plot v4 (`M11-S5`):**
   - Added rotary `ui_knob!` (`NODE_KNOB`) with vertical drag + `Shift` fine-tuning.
   - Extended `ui_plots.jl` with `PLOT_STEP`, `PLOT_AREA`, `PlotSeriesView.y_err` shaded `y ± σ` error bands, and clickable legend rows toggling `PlotState.hidden_mask`.
   - Added `export_plot_png!` in `src/png_export.jl` (Adapter) to keep Core free of `Framebuffer` and I/O.

6. **Zero-Alloc `EditHistory`, 2D Scroll, Resizable Tables & Keyboard Nav (`M11-S6`):**
   - `EditHistory` preallocates a fixed ring of `isbits` `EditOp`s and a contiguous byte slab (`0 B` typing, `Ctrl+Z` undo, `Ctrl+Y` redo) for both `TextBuffer` and `CodeBuffer`, plus zero-alloc `code_buffer_find_next!`.
   - Extended `begin_scroll!` with `content_width` / `horizontal` 2D scrolling, added draggable `TableState.col_widths` with `CURSOR_HRESIZE`, and added keyboard navigation across open menus, dropdowns, trees, and tables.

7. **Deterministic E2E Replay (`M11-S7`):**
   - Added `scripts/e2e_ui_replay.jl` and `./run.sh e2e-ui` to verify multi-frame synthetic `InputState` sequences across CPU and OpenGL 3.3 Core with `0 B` steady-state allocations.

## Consequences

- Every Core addition maintains `CRAP <= 30.0`, `0 B/frame` steady-state allocations, static dispatch (`code_typed`), Clean Architecture inward-only boundaries, `sizeof(DrawCommand) == 36`, and `juliac --experimental --trim=safe` compatibility.
- Existing `PlotSeriesView` 11-arg positional and `_emit_plot_legend!` 5-arg call sites remain backward-compatible via forwarding overloads.
