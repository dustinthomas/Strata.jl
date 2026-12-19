```@meta
CurrentModule = Strata
```

# [UI & Layout Guardrails](@id dev_ui_guardrails)

Rules for Core widgets (`src/ui_*.jl`, `src/layout_engine.jl`) and apps (`examples/**/*.jl`).

## Display scaling

Keep layout and hit testing in the same logical coordinates. UI scale changes theme sizes. Display density determines the number of physical pixels used to draw them. Applying the display ratio to both the theme and the renderer makes controls too large.

- On SDL, use the window size for layout and query both drawable edges on resize or display change. Compute each axis from its actual drawable and logical sizes so fractional rounding stays aligned.
- On the web, give the canvas a CSS size independent of its bitmap. Use the shared resize observer in `examples/web/element_viewer/host/dpr.mjs` and the conversion helpers in `examples/web/viewport.jl`. Map pointer positions through the displayed canvas rectangle into layout coordinates.
- Invalidate cached frames when either size changes. For example, a 1440 × 960 viewport at 100% and a 1152 × 768 viewport at 125% have the same bitmap but different layouts.
- Check text edges and click targets at 100%, 125%, 150%, 160% and 200%, including a return to 100%. Run the web smoke tests after rebuilding both demos.

## Layout sizing, fixed heights, and stretch

- Never hardcode a container `height` smaller than `panel_header_h + padding + worst_case_children`. `dark_theme()` and `light_theme()` use `panel_header_h = 40px` and `font_md = 19px`. Compute the worst-case content height, including the maximum dynamic item count and `1.5×` UI scale, or leave `height = 0.0f0` and wrap variable-height lists in `begin_scroll!`.
- Never put fixed-height widgets (`ui_color_picker!`, `begin_scroll!`, `ui_date_picker!`) inside a `weight > 0` `HStack` with the default `align = ALIGN_STRETCH`. `begin_hstack!` and `begin_vstack!` default to `ALIGN_STRETCH`, which stretches children on the cross axis unless the container sets `align = ALIGN_START` or `ALIGN_CENTER`.
- Intrinsic-width leaf pills (`ui_badge!`, `ui_led!`, action buttons) must not stretch to the full panel width. Keep `NODE_BADGE` unstretched in vertical stacks (`ALIGN_START`), or wrap inline pills in `begin_hstack!` or `begin_wrap!`.
- Popovers and modals need vertical headroom. Verify `height >= header + top_pad + bottom_pad + sum(child_h) + gaps` at `1.25×` UI scale so bottom buttons do not clip.
- Keep `ui_text_wrapped!` `width` at or below the parent inner width. Pass 1 measures wrapped line count against `width`, while Pass 2 wraps against the resolved `n.rect.w`. A `width` wider than the container underestimates vertical height.

## Measurement matches emission

Pass 1 measurement (`_measure_leaf`) must match Pass 2 geometry (`_emit_*`) exactly.

- Equal-width segmented controls (`ui_segmented!`) measure as `n * (max_bold_label_w + 24px)`, never `sum(non_bold_label_w + 20px)`.
- Tables (`begin_table!` / `table_row!`) use identical `fixed_w = cw` (when `weight == 0`), horizontal `padding`, and `gap` for headers and cells. Give at least one primary text column `weight = 1.0f0` so the table fills its container.
- Colorbars and axis labels (`ui_heatmap!`, `ui_plot!`) reserve padding for negative scientific strings (`"-9.99e-01"`, about `96px` of right pad on heatmaps).
- Breadcrumbs and inline rich spans (`ui_breadcrumbs!`, `ui_markdown!`) keep font size and horizontal padding symmetric across adjacent segments. Advance `cx` for leading pill padding before drawing background boxes.

## Drag and drop ids

Every `WidgetID` passed to `begin_drag_source!` or `begin_drop_target!` must be registered by a real `LayoutNode` in the same frame. Those calls hit-test `widget_rect(ui, _scoped_id(ui, id))` from `ui.store`. Pass the same `id` to the backing widget or panel (`ui_badge!(...; id = did)`, `begin_panel!(...; id = drop_id)`) and assert `widget_rect(ui, sid).w > 0` in tests.

## Scoped disabled state

Every `_emit_*!` function must read `dis = _node_disabled(n)` and wrap foreground, background, border, icon, chevron, and thumb colors in `_dim_disabled(col, dis)`. Do not leave `SpinBox`, `ProgressBar`, `IconButton`, `Segmented`, `TabBar`, `LED`, `Spinner`, or dropdown chevrons undimmed inside `begin_disabled!`.

## Theme contrast and surface opacity

- Never hardcode `theme.text` on top of `theme.accent` or `theme.accent_alt` fills. In `light_theme()`, `theme.text` is dark (`#0F172A`). Select foreground text, checkmark, and thumb color with `_contrast_on(bg, theme.text)` so Light, Dark, Compact, and High-Contrast stay readable.
- Modals and popovers draw with opaque surface alpha (`with_alpha(th.surface, 0xff)`) so widgets underneath do not show through.
- In `ui_confirm_dialog!` and `ui_input_dialog!`, style `Cancel` as neutral (`bg = th.surface_alt`, `border = th.border`) and the primary action with `th.accent` or `th.danger`.

## Sprites and enum dispatch

- Procedural circular or non-rectangular sprites rendered with rotation (`SpriteQuad`) fill exterior pixels with `rgba(0, 0, 0, 0)`.
- When `draw_icon!` or a similar helper dispatches on a `UInt8` enum range, tests must check that every `instances(IconKind)` (skipping `ICON_NONE`) reaches its intended helper, and `draw_icon!(list, ICON_NONE, ...)` emits 0 commands at `0 B`.
- Keep `Theme` at its 23 existing fields; design tokens belong in `ThemeTokens` (`UIContext.tokens`), overridden via `with_tokens` and `set_tokens!`.
- Use `ElevationLevel` (`ELEV_NONE`..`ELEV_LG`) and `elevation_shadow(ui.tokens, level)` for elevation shadows so overlays and cards respect `shadow_color` and `shadow_blur_*`.
- Keep `Align` for container cross-axis alignment; per-element text alignment uses `TextAlign` (`text_align` keyword, `control_size` on `ui_icon_button!`).

## Visual check before calling UI work done

Render and inspect all of the following before treating a UI or widget change as finished:

1. Default Dark theme across the screens the change touches.
2. Light theme (accent contrast and control thumbs).
3. Compact theme (dividers, segmented pills, panel heights).
4. Scoped-disabled state (every locked widget dimmed).
5. An open popover, confirm modal, and input modal (opaque surface, button hierarchy, no clipping).

## Review a component change

- Exercise short and long labels in narrow and wide layouts. Check the theme,
  typography, density, zoom and fractional display scale independently.
- Verify the hit target against the drawn bounds after resizing. Exercise
  hover, press, keyboard focus, dismissal and disabled states where applicable.
- For data views, inspect loading, empty, validation and failure states.
- Add a representative example or visual assertion. Run the allocation,
  dispatch and trim checks in the [testing map](invariants_and_testing.md).
  Compare the actual GL output for effects that use a CPU fallback.
