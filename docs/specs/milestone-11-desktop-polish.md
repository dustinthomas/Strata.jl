# Milestone 11 Behavioral PRD: Native Desktop Polish, Customization, Rich Widgets & Core Ergonomics

- **Status:** Approved Spec — Ready for Execution
- **Slice Plan:** [`docs/specs/milestone-11-slices.md`](./milestone-11-slices.md)
- **Scope:** Core (`src/types.jl`, `src/font_atlas.jl`, `src/ui_state.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_widgets.jl`, `src/ui_controls.jl`, `src/ui_overlays.jl`, `src/ui_chrome.jl`, `src/ui_table.jl`, `src/ui_plots.jl`, `src/ui_desktop.jl`, `src/ui_code_editor.jl`), Adapters (`src/ttf_atlas.jl`), Platform Shell (`src/sdl.jl`, `src/app_shell.jl`, `src/settings.jl`), E2E Replay Harness (`scripts/e2e_ui_replay.jl`, `./run.sh e2e-ui`), and `ADR-0012`
- **Foundation ADRs:** [`ADR-0001`](../adr/0001-static-dispatch-drawlist-aot.md) – [`ADR-0011`](../adr/0011-engineer-dev-mode-and-live-attach.md), plus planned `ADR-0012`

---

## 1. Problem Statement

`StaticGfx` already provides a zero-dependency Julia `1.12+` engine with `0 B/frame` steady-state allocations, 36-byte `DrawCommand` rendering across CPU / Tiled CPU / OpenGL 3.3 Core, `--trim=safe` native binaries, docking, `ShmBridge`, and Engineer Dev Mode. Four concrete gaps remain before `v0.1.0` feels like a complete native desktop & scientific UI toolkit:

1. **Native Desktop Feel:** Hovering interactive controls, text inputs, split dividers, or resize handles does not update the OS mouse cursor; there is no scoped `begin_disabled!` / `end_disabled!` state; `WidgetEntry.hover_t` / `active_t` are unused (missing smooth transitions and `--idle-wait` animation wakeup); popups/modals/toasts lack soft drop shadows; `ui_tooltip!` pops immediately with no dwell timer; and clipped labels/titles lack `…` ellipsis truncation.
2. **Theme & Font Customization:** `Theme` lacks density/shadow/spacing presets (`compact_theme()`, `high_contrast_theme()`), live `with_theme` / `scale_theme` (`Ctrl++` / `Ctrl+-` / `Ctrl+0`), INI persistence (`load_theme_ini` / `save_theme_ini`), and first-class `AppConfig` custom font paths (`font_path`, `mono_font_path`, `bold_font_path`).
3. **High-Value Desktop & Scientific Widgets:** Common desktop primitives (`ui_separator!`, `ui_badge!`, `ui_radio_group!`, `ui_range_slider!`, `begin_popover!`/`end_popover!`, `ui_text_wrapped!`) and scientific/Plot v4 capabilities (rotary `ui_knob!`, clickable legend series visibility toggle, `PLOT_STEP`/`PLOT_AREA` styles, shaded `y ± σ` error bands, and `export_plot_png!`) are missing.
4. **Core Ergonomics & Automated Interactive E2E Testing:** `TextBuffer` and `CodeBuffer` lack zero-alloc Undo/Redo (`Ctrl+Z`/`Ctrl+Y`) and Find (`Ctrl+F`); `begin_scroll!` is vertical-only; `begin_table! / table_row! / end_table!` lacks draggable column widths and row filtering; open menus/dropdowns/trees/tables lack full Up/Down/Enter/Escape keyboard navigation; and the repo needs a deterministic multi-frame synthetic `InputState` E2E replay harness (`./run.sh e2e-ui`).

---

## 2. Domain Glossary (Ubiquitous Language)

| Term | Layer | Contract & Invariant |
| :--- | :--- | :--- |
| **`CursorKind`** | Core (`src/types.jl`, `src/ui_state.jl`) + Shell (`src/sdl.jl`) | `UInt8` enum (`CURSOR_ARROW`, `CURSOR_IBEAM`, `CURSOR_HAND`, `CURSOR_HRESIZE`, `CURSOR_VRESIZE`, `CURSOR_CROSSHAIR`, `CURSOR_NESW`, `CURSOR_NWSE`) set by Core hit-testing and applied once per frame by `SDL_SetCursor` in Shell (`0 B/frame`). |
| **`DisabledScope`** | Core (`src/ui_state.jl`, `src/ui_containers.jl`) | Nested `disabled_depth::Int32` counter on `UIContext` (`begin_disabled!(ui, cond)` / `end_disabled!(ui)`) + `NODE_FLAG_DISABLED`; suppresses hit-testing, focus registration, and keyboard input while dimming emitted colors. |
| **`ui_needs_redraw(ui)`** | Core (`src/ui_state.jl`) + Shell (`src/app_shell.jl`) | Returns `true` when any `hover_t`/`active_t` transition, tooltip dwell timer, or toast lifetime is actively advancing so `--idle-wait` apps animate smoothly at ~60 Hz and return to 0% idle CPU when settled. |
| **`LayeredShadow`** | Core (`src/ui_overlays.jl`, `src/layout_engine.jl`) | Pure-Core 2–3 pass translucent `RoundedRect` drop shadow emitted behind `Z_POPUP` and `Z_MODAL` surfaces; preserves `sizeof(DrawCommand) == 36` and exact CPU/Tiled/GL parity. |
| **`EditHistory` / `EditOp`** | Core (`src/ui_state.jl`, `src/ui_widgets.jl`, `src/ui_code_editor.jl`) | Preallocated fixed-capacity ring of `isbits` `EditOp` descriptors + contiguous `Vector{UInt8}` byte slab for `TextBuffer` and `CodeBuffer` (`0 B` typing/undo/redo, bounded RAM, `--trim=safe`). |
| **`Theme` Presets & `scale_theme`** | Core (`src/ui_state.jl`) + Shell (`src/settings.jl`) | `with_theme`, `scale_theme`, `compact_theme()`, `high_contrast_theme()`, plus `load_theme_ini` / `save_theme_ini` over `SettingsStore`. |
| **`Popover`** | Core (`src/ui_overlays.jl`, `src/ui_widgets.jl`) | Click-anchored `Z_POPUP` container (`begin_popover!` / `end_popover!`) supporting arbitrary inner controls and click-outside/`Escape` dismissal. |
| **`RangeSlider` & `Knob`** | Core (`src/ui_widgets.jl`, `src/ui_controls.jl`) | Dual-thumb `[lo, hi]` interval slider (`ui_range_slider!`) and rotary dial (`ui_knob!`) with vertical drag + `Shift` fine-tune (`0 B/frame`). |
| **Plot v4 Extensions** | Core (`src/ui_plots.jl`) + Adapter (`src/png_export.jl`) | `PlotKind` (`PLOT_STEP`, `PLOT_AREA`), `PlotSeriesView.y_err`, `PlotState.hidden_mask::UInt32` toggled by legend click, and `export_plot_png!`. |
| **E2E Replay Harness** | Scripts (`scripts/e2e_ui_replay.jl`) | Deterministic multi-frame `InputState` sequence runner exercising hover dwell, cursor kinds, disabled scopes, popovers, range sliders, knobs, plot legend toggles, table column resize, undo/redo, and CPU/GL PNG capture (`./run.sh e2e-ui`). |

---

## 3. Hardened Design Decisions

1. **Idle-Wait Animation Wakeup (`ui_needs_redraw`):** `UIContext` tracks `animating::Bool` per frame. Any active `hover_t`/`active_t` interpolation (`abs(cur - target) > 1e-3`), pending tooltip dwell timer (`0 < dwell < delay`), or active `ToastQueue` sets `animating = true`. `run_app!` caps `SDL_WaitEventTimeout` to `16 ms` while `ui_needs_redraw(ui)` is true, then restores full `--idle-wait` sleep once settled.
2. **Pure-Core Drop Shadows (`sizeof(DrawCommand) == 36` preserved):** Rather than adding a new GPU shader or expanding `DrawCommand`, `_emit_shadow!` emits 2–3 concentric expanded `RoundedRect` fills with low alpha (`0x18`, `0x0e`) before `Z_POPUP` dropdowns, popovers, tooltips, toasts, and `Z_MODAL` panels.
3. **Preallocated `EditHistory` Ring + Byte Slab:** `TextBuffer` and `CodeBuffer` embed an `EditHistory` holding a fixed-capacity ring of `EditOp` (`kind`, `pos`, `len`, `slab_off`, `cursor_before`, `cursor_after`) and a preallocated `Vector{UInt8}` slab. Normal typing, `Backspace`/`Delete`, `Ctrl+Z`, and `Ctrl+Y` perform zero heap allocations.
4. **Zero-Alloc Ellipsis (`…`) Truncation:** `_draw_sdf_text_clipped!` / `draw_sdf_text_ellipsis!` measures UTF-8 glyph advances against `max_w` without constructing substrings (`0 B` allocation) and emits glyphs up to `max_w - ellipsis_w` followed by `'…'` (`0x2026`, already in `ENG_UNICODE_CP`).
5. **Core `CRAP <= 30.0` Discipline:** New widget families, Plot v4 renderers, and `EditHistory` operations are decomposed into small single-purpose helpers (`CC <= 12`) with comprehensive unit tests.

---

## 4. Public Seams & Contracts

1. **Cursors, Disabled Scope & Redraw (`M11-S1`):**
   - `CursorKind` (`CURSOR_ARROW`, `CURSOR_IBEAM`, `CURSOR_HAND`, `CURSOR_HRESIZE`, `CURSOR_VRESIZE`, `CURSOR_CROSSHAIR`, `CURSOR_NESW`, `CURSOR_NWSE`)
   - `ui_cursor(ui::UIContext)::CursorKind`, `ui_set_cursor!(ui::UIContext, c::CursorKind)`, `ui_needs_redraw(ui::UIContext)::Bool`
   - `begin_disabled!(ui::UIContext, disabled::Bool = true)`, `end_disabled!(ui::UIContext)`, `ui_is_disabled(ui::UIContext)::Bool`
2. **Micro-Animations, Shadows, Dwell & Ellipsis (`M11-S2`):**
   - `ui_tooltip!(ui, target_id, text; delay_s = 0.35f0)`
   - `draw_sdf_text_ellipsis!(list, atlas, x, y, text, size_px, color, max_w; mono=false, bold=false)`
   - `WidgetEntry.hover_t`, `WidgetEntry.active_t` smooth interpolation + layered `Z_POPUP`/`Z_MODAL` shadows
3. **Theme Customization & Custom Fonts (`M11-S3`):**
   - `compact_theme()`, `high_contrast_theme()`, `with_theme(th; kwargs...)`, `scale_theme(th, scale::Float32)`
   - `load_theme_ini(path::String; base::Theme = default_theme())::Theme`, `save_theme_ini(th::Theme, path::String)::Bool`
   - `AppConfig` fields: `font_path::String`, `mono_font_path::String`, `bold_font_path::String`, `ui_scale::Float32`
4. **Everyday Desktop Widgets (`M11-S4`):**
   - `ui_separator!(ui; vertical = false, label = "", thickness = 1.0f0)`
   - `ui_badge!(ui, text; color = ui.theme.accent, text_color = ...)`
   - `ui_radio_group!(ui, id, options::Vector{String}, selected::Int32; horizontal = false) -> Int32`
   - `ui_range_slider!(ui, id, label, lo::Float32, hi::Float32, min_v::Float32, max_v::Float32; width=220.0f0) -> Tuple{Float32, Float32}`
   - `begin_popover!(ui, id, anchor_id; width = 240.0f0, height = 180.0f0) -> Bool`, `end_popover!(ui)`
   - `ui_text_wrapped!(ui, text; size_px = ui.theme.font_sm, color = ui.theme.text, max_w = 0.0f0)`
5. **Engineering Controls & Plot v4 (`M11-S5`):**
   - `ui_knob!(ui, id, label, val::Float32, min_v::Float32, max_v::Float32; size = 64.0f0, units = "") -> Float32`
   - `PlotKind`: `PLOT_STEP`, `PLOT_AREA`
   - `PlotSeriesView(...; y_err = _EMPTY_PLOT_VALS)` + `PlotState.hidden_mask::UInt32` (clickable legend toggle)
   - `export_plot_png!(path::String, atlas::SDFFontAtlas, theme::Theme, series, cfg; width = 960, height = 540)::Bool`
6. **Core Ergonomics (`M11-S6`):**
   - `EditHistory`, `text_buffer_undo!(tb)`, `text_buffer_redo!(tb)`, `code_buffer_undo!(cb)`, `code_buffer_redo!(cb)`, `code_buffer_find_next!(cb, query; case_sensitive = false) -> Bool`
   - `begin_scroll!(...; content_width = 0.0f0, horizontal = false)`
   - `TableState.col_widths::Vector{Float32}` (resizable columns) + `filter` support
   - Full Up/Down/Enter/Escape keyboard navigation in open menus, dropdowns, trees, and tables
7. **Interactive E2E Replay (`M11-S7`):**
   - `./run.sh e2e-ui` (`scripts/e2e_ui_replay.jl`) + `docs/adr/0012-desktop-polish-widgets-and-ergonomics.md`

---

## 5. Quantitative Invariants

- **Zero External Dependencies:** `Project.toml` remains 100% dependency-free.
- **Concrete `isbits` Primitives:** `sizeof(DrawCommand) == 36`; all new `Theme`, `WidgetEntry`, `EditOp`, and widget state records remain concrete and `--trim=safe`.
- **Zero Steady-State Allocations:** `@allocated == 0` per frame across `begin_frame!`, `end_frame!`, `emit_layout!`, `execute!`, `tessellate!`, `EditHistory` typing/undo/redo, and all bundled apps.
- **Zero Dynamic Dispatch:** All hot paths pass `code_typed` static-dispatch audits in `test/runtests.jl`.
- **Clean Architecture Dependency Rule:** Core modules (`src/ui_*.jl`, `src/font_atlas.jl`, `src/layout_engine.jl`) contain zero I/O, zero `ccall`, and zero `Framebuffer`.
- **Core Quality & AOT Gate:** Core `CRAP <= 30.0` (`0` hotspots via `./run.sh crap`), and all 8 standalone `*-trim` builds pass.

---

## 6. Testable Acceptance Criteria

- **Given** a `SplitPane` divider, `TextInput`, `Button`, or `DesignScene` handle is hovered, **When** `end_frame!` runs, **Then** `ui_cursor(ui)` returns `CURSOR_HRESIZE`/`CURSOR_VRESIZE`, `CURSOR_IBEAM`, or `CURSOR_HAND` respectively (`0 B/frame`).
- **Given** `begin_disabled!(ui, true)` wraps a button/slider/checkbox, **When** clicked or tabbed, **Then** its value does not change, it is skipped from focus order, and its emitted colors are dimmed.
- **Given** `--idle-wait` is active and a button hover transition (`hover_t`) is in progress, **When** `ui_needs_redraw(ui)` is queried, **Then** it returns `true` until `hover_t` settles, then returns `false`.
- **Given** a `TextBuffer` or `CodeBuffer` receives edits, **When** `Ctrl+Z` and `Ctrl+Y` are triggered, **Then** edits undo and redo accurately at `0 B` heap allocation.
- **Given** a Plot v4 chart has multiple labeled series and a click lands on legend row 2, **When** `update_plot_interaction!` runs, **Then** series 2 toggles in `ps.hidden_mask` and is omitted from rendering while remaining `0 B/frame`.
- **Given** `./run.sh e2e-ui` executes, **When** all multi-frame interaction sequences complete, **Then** assertions pass for cursor states, dwell tooltips, popovers, range sliders, knobs, table column resize, undo/redo, and generated CPU/GL PNGs.

---

## 7. Explicit Non-Goals

- Native macOS and Windows GitHub Actions CI runner verification (requires external CI runners; deferred).
- `ShmBridge` Model 2 bundled `PackageCompiler` worker sysimage for third-party packages like `OrdinaryDiffEq.jl` (deferred to future packaging milestone).
