# Strata UI & Layout Authoring Guardrails

Mandatory engineering rules for authoring Strata Core widgets (`src/ui_*.jl`, `src/layout_engine.jl`) and apps (`examples/**/*.jl`).

## 1. Layout Sizing, Fixed Heights & Stretch Traps
- **Never hardcode a container `height` smaller than `panel_header_h + padding + worst_case_children`:**
  `dark_theme()`/`light_theme()` use `panel_header_h = 40px` and `font_md = 19px`. Always compute worst-case content height (including maximum dynamic item count, e.g., all D&D items in one bucket, and `1.5×` UI scale) — or leave `height = 0.0f0` / wrap variable-height lists in `begin_scroll!`.
- **Never put fixed-height widgets (`ui_color_picker!`, `begin_scroll!`, `ui_date_picker!`) inside a `weight > 0` `HStack` with default `align = ALIGN_STRETCH`:**
  `begin_hstack!` / `begin_vstack!` default to `ALIGN_STRETCH`, which stretches children across the cross-axis unless `align = ALIGN_START`/`ALIGN_CENTER` is set on the container.
- **Intrinsic-width leaf pills (`ui_badge!`, `ui_led!`, action buttons) must not stretch to full panel width:**
  Keep `NODE_BADGE` unstretched in vertical stacks (`ALIGN_START`), or wrap inline pills in `begin_hstack!` / `begin_wrap!`.
- **Popovers & Modals must have safe vertical headroom:**
  Verify `height >= header + top_pad + bottom_pad + sum(child_h) + gaps` at `1.25×` UI scale so bottom buttons never clip or crowd borders.
- **Keep `ui_text_wrapped!` `width` ≤ parent inner width:**
  Pass 1 measures wrapped line count against `width`, while Pass 2 wraps against resolved `n.rect.w`; passing `width` wider than the container underestimates vertical height.

## 2. Measurement-to-Emission Parity (Zero Overflow / Zero Drift)
- **Pass 1 measurement (`_measure_leaf`) MUST match Pass 2 geometry (`_emit_*`) exactly:**
  - Equal-width segmented controls (`ui_segmented!`): measure as `n * (max_bold_label_w + 24px)`, never `sum(non_bold_label_w + 20px)`.
  - Tables (`begin_table!` / `table_row!`): headers and cells MUST use identical `fixed_w = cw` (when `weight == 0`), horizontal `padding`, and `gap`; give at least one primary text column `weight = 1.0f0` so tables fill their container.
  - Colorbars & axis labels (`ui_heatmap!`, `ui_plot!`): reserve padding for negative scientific strings (`"-9.99e-01"` ≈ `96px` right pad on heatmaps).
  - Breadcrumbs & inline rich spans (`ui_breadcrumbs!`, `ui_markdown!`): keep font size and horizontal padding symmetric across adjacent segments; advance `cx` for leading pill padding before drawing background boxes.

## 3. Drag & Drop (`begin_drag_source!` / `begin_drop_target!`) ID Contract
- **Every `WidgetID` passed to `begin_drag_source!` or `begin_drop_target!` MUST be registered by a real `LayoutNode` in the same frame:**
  `begin_drag_source!` and `begin_drop_target!` hit-test `widget_rect(ui, _scoped_id(ui, id))` from `ui.store`. Always pass the matching `id` to the backing widget/panel (`ui_badge!(...; id = did)`, `begin_panel!(...; id = drop_id)`) and assert `widget_rect(ui, sid).w > 0` in tests.

## 4. Scoped Disabled (`begin_disabled!`) Completeness Contract
- **Every `_emit_*!` function MUST read `dis = _node_disabled(n)` and wrap ALL foreground/background/border/icon/chevron/thumb colors in `_dim_disabled(col, dis)`:**
  Never leave `SpinBox`, `ProgressBar`, `IconButton`, `Segmented`, `TabBar`, `LED`, `Spinner`, or dropdown chevrons undimmed inside `begin_disabled!`.

## 5. Multi-Theme Contrast & Surface Opacity Contract
- **Never hardcode `theme.text` on top of `theme.accent` / `theme.accent_alt` fills:**
  In `light_theme()`, `theme.text` is dark (`#0F172A`). Always select foreground text/checkmark/thumb color via `_contrast_on(bg, theme.text)` so Light, Dark, Compact, and High-Contrast themes all maintain crisp contrast.
- **Modals and Popovers MUST draw with opaque surface alpha (`with_alpha(th.surface, 0xff)`):**
  Prevent underlying UI widgets from ghosting through floating dialogs.
- **Dialog Action Hierarchy:**
  In `ui_confirm_dialog!` and `ui_input_dialog!`, style `Cancel` as neutral (`bg = th.surface_alt, border = th.border`) and `OK`/primary action with `th.accent` (or `th.danger`).

## 6. Visual Asset & Enum Dispatch Hygiene
- **Transparent Sprite Corners:** Procedural circular/non-rectangular sprites rendered with rotation (`SpriteQuad`) must fill exterior pixels with `rgba(0, 0, 0, 0)`.
- **Enum Range Dispatch Tests:** Whenever `draw_icon!` or similar helpers dispatch on `UInt8(enum)` range boundaries, verify every `instances(IconKind)` routes to its intended helper.

## 7. Mandatory Visual Verification Gate Before Claiming UI Green
- Before declaring any UI or widget change complete, render and inspect:
  1. Default Dark theme across all tabs,
  2. Light theme (accent contrast & control thumbs),
  3. Compact theme (tight dividers, segmented pills, panel heights),
  4. Scoped-disabled (`Lock = ON`) state (every locked widget visually dimmed),
  5. Active Popover + Confirm Modal + Input Modal (opacity, button hierarchy, zero clipping).
