```@meta
CurrentModule = Strata
```

# [Theming & Design Tokens](@id guide_theming)

Strata separates the core 23-field [`Theme`](@ref) palette/metrics struct from [`ThemeTokens`](@ref), an `isbits` companion struct holding semantic surface/feedback colors, spacing, elevation shadows, glow, focus-ring width, animation speed, and alignment defaults.

## Theme Presets & Seed Derivation

Built-in presets (all `0 B` allocation):

- [`default_theme`](@ref) / [`dark_theme`](@ref) — dark engineering palette
- [`light_theme`](@ref) — high-contrast light palette
- [`compact_theme`](@ref) — denser dark palette for tool-heavy layouts
- [`high_contrast_theme`](@ref) — WCAG AAA high-contrast dark palette
- [`starship_theme`](@ref) — deep-space FUI/sci-fi palette with cyan accents

Use [`theme_from_seed`](@ref) to derive a complete theme from a single accent color (`dark = true|false`, `compact = true|false`), and [`wcag_contrast_ratio`](@ref) to check WCAG 2.1 contrast (`>= 4.5` for normal text, `>= 3.0` for large text/UI components).

```jldoctest
julia> using Strata

julia> th = starship_theme(); wcag_contrast_ratio(th.text, th.bg) >= 4.5f0
true
```

## Design Tokens (`ThemeTokens`) & `with_tokens`

Every [`UIContext`](@ref) stores `ui.tokens::ThemeTokens`, initialized by [`set_theme!`](@ref) via `theme_tokens(th)`. Override tokens non-destructively with [`with_tokens`](@ref) and apply them with [`set_tokens!`](@ref) (`0 B`):

- **Semantic colors:** `surface_elevated`, `surface_overlay`, `accent_subtle`, `danger_hover`, `danger_active`, `on_accent`, `on_danger`
- **Spacing scale:** `space_xs` (`4`), `space_sm` (`6`), `space_md` (`8`), `space_lg` (`14`)
- **Radius & focus:** `radius_lg`, `focus_ring_width` (fixed default `2.4` for every built-in theme; not derived from `border_width`)
- **Elevation & glow:** `shadow_color`, `shadow_blur_sm` (`4`), `shadow_blur_md` (`8`), `shadow_blur_lg` (`14`), `glow_color`, `glow_blur`
- **Motion & alignment:** `anim_speed`, `button_text_align`, `form_label_align`

## Elevation Scale

[`ElevationLevel`](@ref) (`ELEV_NONE`, `ELEV_SM`, `ELEV_MD`, `ELEV_LG`) maps to `(color, blur, y_offset)` via [`elevation_shadow`](@ref) (`0 B`). Overlay popups, dropdowns, tooltips, toasts, modals, and popovers read `ui.tokens.shadow_color` and `ui.tokens.shadow_blur_*`.

## Scoped Styling (`push_style!`, `push_theme!`, `with_style!`, `@with_style`)

- [`push_theme!`](@ref)`(ui, th)` (or `push_theme!(ui, th, tk)`) switches both `ui.theme` and `ui.tokens` on the style stack; pair with [`pop_style!`](@ref).
- [`push_style!`](@ref) / [`with_style!`](@ref) / [`@with_style`](@ref) override selected [`Theme`](@ref) fields and automatically refresh theme-derived tokens (`surface_elevated`, `surface_overlay`, `accent_subtle`, `danger_hover`, `danger_active`, `on_accent`, `on_danger`, `radius_lg`, `glow_color`) while preserving custom non-derived tokens (such as custom `space_*`, `shadow_*`, `focus_ring_width`, `anim_speed`, or alignment tokens) set via [`set_tokens!`](@ref).

## INI Persistence (`[theme]` & `[theme.tokens]`)

- [`save_theme_ini`](@ref)`(path, th)` and [`load_theme_ini`](@ref)`(path; base)` preserve the legacy `[theme]` format.
- `save_theme_ini(path, th, tk)` writes both `[theme]` and `[theme.tokens]`.
- [`load_theme_ini_tokens`](@ref)`(path; base)` returns `(th, tk)`, falling back to `theme_tokens(th)` when `[theme.tokens]` or individual keys are missing or invalid.

## Theme Playground

Both the **Platform Showcase** (`examples/showcase.jl`, Tab 7) and **Widget Gallery** (`examples/widget_gallery.jl`, Tab 5) include a live **Theme Playground** tab for experimenting with presets, accent derivation, color targets, radii/scale/blur sliders, elevation levels, WCAG contrast badges, and INI export without affecting the surrounding app chrome.


## Chips, Button Groups & Cards

- [`ui_chip!`](@ref)`(ui, id, label; selected, closable, variant, size, icon)` emits a pill-shaped interactive tag returning `(clicked, closed)::Tuple{Bool, Bool}`. Selected chips use `accent_subtle` / `accent` tokens; when `closable = true`, the trailing close icon has its own hit rect (and `Delete`/`Backspace` closes when focused).
- [`begin_button_group!`](@ref) / [`end_button_group!`](@ref) connects adjacent buttons or chips horizontally or vertically (`vertical = true`). With `gap = 0.0f0`, inner corners collapse to square, double borders are omitted, and a single 1px divider separates siblings.
- [`begin_card!`](@ref) / [`end_card!`](@ref) opens a vertical surface container with `ui.tokens.radius_lg`, `surface` / `surface_elevated` fill, and [`ElevationLevel`](@ref) [`DropShadow`](@ref) (`ELEV_NONE` omits the shadow; `VARIANT_OUTLINE` draws a border with no shadow; `VARIANT_GLASS` delegates to [`draw_glass!`](@ref)).

## UI density

Call [`set_density!`](@ref) before building a frame. Each window has its own
setting. [`density_metrics`](@ref) returns logical pixels, so the same layout
works across displays with different pixel ratios.

```julia
set_density!(ui, DENSITY_COMPACT)
m = density_metrics(ui)
begin_vstack!(ui; gap = m.spacing)
ui_label!(ui, "Inventory"; size_px = m.body_font)
ui_button!(ui, widget_id("refresh"), "Refresh"; height = m.button_h)
end_container!(ui)
```

These values use the default theme at 100% zoom.

| Preset | Body font | Button height | Table row | Icon | Gap |
| --- | ---: | ---: | ---: | ---: | ---: |
| `DENSITY_COMPACT` | 16 | 28 | 22 | 14 | 4 |
| `DENSITY_STANDARD` (default) | 19 | 36 | 28 | 16 | 8 |
| `DENSITY_COMFORTABLE` | 21 | 40 | 36 | 20 | 12 |
| `DENSITY_TOUCH` | 22 | 48 | 48 | 24 | 16 |

The body font follows the theme's `font_md` and the gap follows `space_md`.
Changing the theme retains the density. Passing an explicit token set
replaces it. Use `with_tokens(ui.tokens; density = DENSITY_TOUCH)` for a
temporary override with `push_theme!` and `pop_style!`.

Stacks, grids and cards use the preset gap by default. Labels and medium
buttons use the body font. Input controls, popup items, tree rows and dock tabs
use the preset heights. Explicit widget dimensions and the XS, SM and LG button
sizes keep their own values. When overriding a virtualized table's `row_h`,
pass the same height to `begin_table!`, `table_row!` and `end_table!`.

### Saving a density preference

`save_theme_ini(path, ui.theme, ui.tokens)` writes `density` under
`[theme.tokens]`. Valid values are `compact`, `standard`, `comfortable` and
`touch`. Missing or unrecognized values select Standard. Restore the theme
before the tokens because `set_theme!` refreshes the other design tokens.

```julia
theme, tokens = load_theme_ini_tokens(path)
set_theme!(ui, theme)
set_tokens!(ui, tokens)
```

Try the Density menu in `examples/responsive_dashboard.jl`. On narrow
windows, open Systems to find it. Keyboard zoom changes text size and
retains the selected preset. The dashboard keeps the choice for the current
session and leaves your files alone.
