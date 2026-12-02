# Milestone 11 Vertical Slice Plan: Native Desktop Polish, Customization, Rich Widgets & Core Ergonomics

- **PRD:** [`docs/specs/milestone-11-desktop-polish.md`](./milestone-11-desktop-polish.md)

## Slice Dependency DAG

```mermaid
flowchart LR
    S1["M11-S1: OS Mouse Cursors, Scoped Disabled State & ui_needs_redraw"] --> S2["M11-S2: hover_t/active_t Animations, Layered Shadows, Tooltip Dwell & Ellipsis"]
    S1 --> S3["M11-S3: Theme Presets, scale_theme, Ctrl+- Zoom, INI Themes & Custom Fonts"]
    S1 --> S6["M11-S6: Zero-Alloc Undo/Redo + Find, 2D Scroll, Resizable Table & Key Nav"]
    S2 --> S4["M11-S4: Desktop Widgets (Separator, Badge, Radio, RangeSlider, Popover, Wrapped Text)"]
    S3 --> S4
    S2 --> S5["M11-S5: Engineering Controls & Plot v4 (ui_knob!, Legend Toggle, Error Bands, Step/Area, PNG)"]
    S4 --> S7["M11-S7: E2E Replay Harness, Showcase Upgrades, ADR-0012, Docs & Validator"]
    S5 --> S7
    S6 --> S7
```

---

## Slice `M11-S1`: OS Mouse Cursors, Scoped `begin_disabled!` / `end_disabled!` & `ui_needs_redraw` *(Tracer-Bullet)*

- **Vertical Goal:** Add `CursorKind` tracking in `UIContext` wired to `SDL_CreateSystemCursor` / `SDL_SetCursor` in `sdl.jl`/`app_shell.jl`, add nested `begin_disabled!(ui, cond)` / `end_disabled!(ui)` with `NODE_FLAG_DISABLED` dimming and input/focus suppression, and expose `ui_needs_redraw(ui)` so `--idle-wait` apps wake at 60 Hz during active transitions/toasts and return to 0% idle CPU when settled.
- **Pre-Agreed Public Seam:** `CursorKind` (`CURSOR_ARROW`, `CURSOR_IBEAM`, `CURSOR_HAND`, `CURSOR_HRESIZE`, `CURSOR_VRESIZE`, `CURSOR_CROSSHAIR`, `CURSOR_NESW`, `CURSOR_NWSE`), `ui_cursor`, `ui_set_cursor!`, `ui_needs_redraw`, `begin_disabled!`, `end_disabled!`, `ui_is_disabled`.
- **Depends On:** None. *(Tracer-Bullet)*
- **File Ownership:** `src/types.jl`, `src/ui_state.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_widgets.jl`, `src/ui_controls.jl`, `src/ui_designer.jl`, `src/sdl.jl`, `src/app_shell.jl`, `src/StaticGfx.jl`, `test/test_m11_cursors_disabled.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m11_cursors_disabled.jl && ./run.sh test && ./run.sh app && ./run.sh hmi-trim` (`exit 0`, `@allocated == 0`, `sizeof(DrawCommand) == 36`, Core `CRAP <= 30.0`).

---

## Slice `M11-S2`: Smooth `hover_t` / `active_t` Micro-Animations, Layered Drop Shadows, Tooltip Dwell & Zero-Alloc `…` Ellipsis

- **Vertical Goal:** Wire `WidgetEntry.hover_t` and `active_t` for smooth ~100ms button/control hover/press transitions and animated `ui_toggle!` thumb sliding (setting `ui.animating = true` while in flight), add pure-Core multi-pass layered translucent `RoundedRect` shadows behind `Z_POPUP` and `Z_MODAL` overlays, add `delay_s = 0.35f0` hover dwell timing to `ui_tooltip!`, and implement zero-alloc `draw_sdf_text_ellipsis!` for clipped panel headers, buttons, dropdowns, and table cells.
- **Pre-Agreed Public Seam:** `draw_sdf_text_ellipsis!`, `ui_tooltip!(ui, target_id, text; delay_s = 0.35f0)`, `WidgetEntry.hover_t` / `active_t` transition helpers, `_emit_layered_shadow!`.
- **Depends On:** `M11-S1`. *(Parallel Lane A after S1)*
- **File Ownership:** `src/font_atlas.jl`, `src/ui_state.jl`, `src/layout_engine.jl`, `src/ui_overlays.jl`, `src/ui_widgets.jl`, `src/ui_chrome.jl`, `src/StaticGfx.jl`, `test/test_m11_anim_shadow.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m11_anim_shadow.jl && ./run.sh test && ./run.sh app && ./run.sh crap` (`exit 0`, `@allocated == 0`, `sizeof(DrawCommand) == 36`, Core `CRAP <= 30.0`).

---

## Slice `M11-S3`: Theme Presets, `with_theme` / `scale_theme`, Live `Ctrl±` Zoom, INI Themes & Custom Font Paths

- **Vertical Goal:** Add `compact_theme()`, `high_contrast_theme()`, `with_theme`, and `scale_theme(th, factor)`, add INI theme persistence (`load_theme_ini`, `save_theme_ini`) via `SettingsStore`, wire live `Ctrl++` / `Ctrl+-` / `Ctrl+0` UI scaling in `run_app!`, and expose `font_path`, `mono_font_path`, `bold_font_path`, and `ui_scale` on `AppConfig`.
- **Pre-Agreed Public Seam:** `compact_theme`, `high_contrast_theme`, `with_theme`, `scale_theme`, `load_theme_ini`, `save_theme_ini`, `AppConfig` (`font_path`, `mono_font_path`, `bold_font_path`, `ui_scale`).
- **Depends On:** `M11-S1`. *(Parallel Lane B after S1)*
- **File Ownership:** `src/ui_state.jl`, `src/settings.jl`, `src/ttf_atlas.jl`, `src/app_shell.jl`, `src/StaticGfx.jl`, `test/test_m11_theme_custom.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m11_theme_custom.jl && ./run.sh test && ./run.sh studio-trim` (`exit 0`, `@allocated == 0`, Core `CRAP <= 30.0`).

---

## Slice `M11-S4`: Everyday Desktop Widgets (`Separator`, `Badge`, `RadioGroup`, `RangeSlider`, `Popover`, `WrappedText`)

- **Vertical Goal:** Deliver six zero-alloc desktop widgets: `ui_separator!` (horizontal/vertical with optional centered label), `ui_badge!` (status pill), `ui_radio_group!` (vertical/horizontal mutually exclusive options with keyboard support), `ui_range_slider!` (dual-thumb `[lo, hi]` interval control), `begin_popover!` / `end_popover!` (click-anchored `Z_POPUP` container), and `ui_text_wrapped!` (zero-alloc greedy word wrapping).
- **Pre-Agreed Public Seam:** `ui_separator!`, `ui_badge!`, `ui_radio_group!`, `ui_range_slider!`, `begin_popover!`, `end_popover!`, `ui_text_wrapped!`.
- **Depends On:** `M11-S2`, `M11-S3`.
- **File Ownership:** `src/types.jl`, `src/layout_engine.jl`, `src/ui_overlays.jl`, `src/ui_widgets.jl`, `src/StaticGfx.jl`, `test/test_m11_widgets.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m11_widgets.jl && ./run.sh test && ./run.sh crap` (`exit 0`, `@allocated == 0`, `code_typed` clean, Core `CRAP <= 30.0`).

---

## Slice `M11-S5`: Engineering Controls & Plot v4 (`ui_knob!`, Legend Series Toggle, Error Bands, `PLOT_STEP`/`PLOT_AREA`, `export_plot_png!`)

- **Vertical Goal:** Add rotary `ui_knob!` (vertical drag + `Shift` fine-tune + optional units/arc readout) and upgrade `ui_plots.jl` to Plot v4: `PLOT_STEP` and `PLOT_AREA` series modes, optional `y_err` shaded `y ± σ` error bands, clickable legend rows toggling `PlotState.hidden_mask`, and Shell/Adapter `export_plot_png!` for offscreen high-res plot PNG export.
- **Pre-Agreed Public Seam:** `ui_knob!`, `PLOT_STEP`, `PLOT_AREA`, `PlotSeriesView(...; y_err = ...)`, `PlotState.hidden_mask`, `export_plot_png!`.
- **Depends On:** `M11-S2`. *(Parallel Lane C)*
- **File Ownership:** `src/ui_controls.jl`, `src/ui_plots.jl`, `src/png_export.jl`, `src/StaticGfx.jl`, `test/test_m11_plot_v4_knob.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m11_plot_v4_knob.jl && ./run.sh test && ./run.sh rga-trim && ./run.sh crap` (`exit 0`, `@allocated == 0`, Core `CRAP <= 30.0`).

---

## Slice `M11-S6`: Zero-Alloc Buffer Undo/Redo + Find, 2D `ScrollArea`, Resizable Table Columns & Full Keyboard Navigation

- **Vertical Goal:** Add preallocated `EditHistory` op-ring + byte slab Undo/Redo (`Ctrl+Z`/`Ctrl+Y`) to `TextBuffer` and `CodeBuffer`, add `code_buffer_find_next!` (`Ctrl+F`), extend `begin_scroll!` with horizontal + vertical 2D scrolling, add draggable column dividers to `begin_table! / table_row! / end_table!`, and add Up/Down/Enter/Escape keyboard navigation across open menus, dropdowns, trees, and tables.
- **Pre-Agreed Public Seam:** `EditHistory`, `text_buffer_undo!`, `text_buffer_redo!`, `code_buffer_undo!`, `code_buffer_redo!`, `code_buffer_find_next!`, `begin_scroll!(...; content_width = 0.0f0, horizontal = false)`, `TableState.col_widths`.
- **Depends On:** `M11-S1`. *(Parallel Lane D)*
- **File Ownership:** `src/ui_state.jl`, `src/ui_containers.jl`, `src/ui_widgets.jl`, `src/ui_chrome.jl`, `src/ui_table.jl`, `src/ui_desktop.jl`, `src/ui_code_editor.jl`, `src/StaticGfx.jl`, `test/test_m11_ergonomics.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m11_ergonomics.jl && ./run.sh test && ./run.sh crap` (`exit 0`, `@allocated == 0` for typing/undo/redo/scroll/table, Core `CRAP <= 30.0`).

---

## Slice `M11-S7`: Interactive E2E Replay Harness (`./run.sh e2e-ui`), Showcase Upgrades, `ADR-0012`, Docs/Assets Refresh & Validator

- **Vertical Goal:** Build deterministic multi-frame synthetic `InputState` E2E replay harness (`scripts/e2e_ui_replay.jl`, `./run.sh e2e-ui`) + CPU/GL visual verification, adopt new Milestone 11 controls in `ProcessHMI` / `Studio` / `RGA` / `Vacuum` where natural (e.g., disabled interlock buttons, badges, separators, Plot v4 legend toggle, `ui_knob!`), author `ADR-0012`, update `docs/ONTOLOGY.md`, `.agents/rules/test-map.md`, `CHANGELOG.md`, regenerate `docs/src/assets/manual/` via `./run.sh docs-assets`, rebuild `./run.sh docs`, and pass independent `validator` audit.
- **Pre-Agreed Public Seam:** `./run.sh e2e-ui`, `scripts/e2e_ui_replay.jl`, `docs/adr/0012-desktop-polish-widgets-and-ergonomics.md`.
- **Depends On:** `M11-S4`, `M11-S5`, `M11-S6`.
- **File Ownership:** `scripts/e2e_ui_replay.jl`, `run.sh`, `examples/process_hmi/hmi_app.jl`, `examples/studio_inspector/studio_app.jl`, `examples/rga/rga_app.jl`, `examples/vacuum/vacuum_app.jl`, `docs/adr/0012-desktop-polish-widgets-and-ergonomics.md`, `docs/ONTOLOGY.md`, `docs/generate_assets.jl`, `docs/src/**`, `CHANGELOG.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml`.
- **Exact Verification Oracle:** `./run.sh test && ./run.sh app && ./run.sh e2e-ui && ./run.sh visual-check && ./run.sh docs-assets && ./run.sh docs && ./run.sh crap` + all 8 `*-trim` builds (`trim`, `rga-trim`, `vacuum-trim`, `vtools-trim`, `plife-trim`, `hmi-trim`, `studio-trim`, `shm-lab-trim`) + independent `validator` **`APPROVED`** (`exit 0`).
