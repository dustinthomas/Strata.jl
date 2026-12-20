```@meta
CurrentModule = Strata
```

# [Glassmorphism & Frosted Surfaces](@id guide_glassmorphism)

Strata provides real-time frosted-glass surfaces on **OpenGL 3.3 Core** (Dual Kawase backdrop blur, analytic Gaussian-CDF SDF drop shadow and outer glow, two-stop linear gradient fills, diagonal specular hairline strokes, and rounded-rectangle SDF clipping) with deterministic **CPU / Tiled CPU** fallback, `0 B/frame` steady-state allocations, `isbits` types, and `juliac --experimental --trim=safe` safety ([ADR-0015](https://github.com/dustinthomas/Strata.jl/blob/master/docs/adr/0015-glassmorphism-primitives.md)).

## Choose a surface by role

Use [`surface_style`](@ref) to share a visual hierarchy between layout panels
and custom DrawList components. Pass the UI context to respect local tokens,
or pass a theme when drawing outside the layout engine.

```julia
begin_glass_panel!(ui, surface_style(ui, SURFACE_CARD))
    ui_label!(ui, "Active lots")
    begin_glass_panel!(ui, surface_style(ui, SURFACE_SELECTED))
        ui_label!(ui, "Lot 042")
    end_container!(ui)
end_container!(ui)

nav = surface_style(ui, SURFACE_FLOATING_NAV; radius = 18f0, fallback_alpha = 0xf0)
draw_glass!(list, nav_rect, nav)
```

| Role | Default appearance |
| --- | --- |
| `SURFACE_BACKGROUND` | Page tint, square corners and no border |
| `SURFACE_CARD` | Standard content with a border and no shadow |
| `SURFACE_INSET` | Page tint inside a small rounded border |
| `SURFACE_TOOLBAR` | Alternate surface with small corners |
| `SURFACE_INTERACTIVE` | Small shadow for an actionable card |
| `SURFACE_SELECTED` | Accent tint and outline, independent of keyboard focus |
| `SURFACE_POPUP` | Overlay tint with a medium shadow |
| `SURFACE_MODAL` | Large corners and the strongest shadow |
| `SURFACE_FLOATING_NAV` | Translucent overlay with medium shadow and backdrop blur |

Roles control paint only. Keep input handling on the widget and use the
overlay APIs for focus and dismissal. Set `glow_blur = ui.tokens.glow_blur`
to opt into the theme glow. Use `blur_radius = 0f0` to disable backdrop blur.
For blurred panels, check readability on both OpenGL and CPU. CPU and tiled
CPU use a tint with `fallback_alpha` in place of the blurred backdrop.

## Selected controls and opaque views

Use [`PanelPaint`](@ref) for a custom control surface when you want layered
edges without a backdrop blur. Pass the control's selection state to tint
the surface with the theme's `accent_subtle` token and outline it with the
accent color. Keep keyboard focus separate from selection. For instance,
a selected route stays tinted when the user tabs to the playback controls.

```julia
route = RoundedRect(12, 12, 144, 36, 8)
paint = PanelPaint(ui.theme; tokens = ui.tokens, selected = route_selected,
                   elevation = ELEV_NONE)
draw!(list, route, paint)
```

For an opaque map or chart, render its content first. Then frame it with
`fill_body = false` to skip the covered gradient. The outer shadow, border,
and inset remain visible. Set `elevation = ELEV_NONE` to omit the shadow.
The frame respects the current clip. Round the map's own corners when you
draw it, since drawing the frame does not clip earlier commands.

```julia
draw!(list, map_bounds, PanelPaint(ui.theme; tokens = ui.tokens); fill_body = false)
```

---

## 1. High-Level Glass Panels (`GlassStyle`)

**Concept:** Derive a theme-matched [`GlassStyle`](@ref) with [`glass_style`](@ref) (or construct [`GlassStyle`](@ref) directly), then wrap child widgets in [`begin_glass_panel!`](@ref) / [`end_container!`](@ref) (`NODE_GLASS_PANEL`) or place [`ui_glass_panel!`](@ref) inside a [`begin_zstack!`](@ref) behind foreground widgets.

```julia
using Strata

function render_glass!(list::DrawList, st::Nothing, ui::UIContext,
                       w::Float32, h::Float32, metrics::AppMetrics)
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_hstack!(ui; gap = 16.0f0, padding = Edges(24.0f0), weight = 1.0f0)
        # Container panel (capturing backdrop blur)
        style = glass_style(ui.theme)
        begin_glass_panel!(ui, style; gap = 8.0f0, padding = Edges(16.0f0), weight = 1.0f0)
            ui_label!(ui, "Primary Frosted Panel"; bold = true)
            ui_label!(ui, "Dual Kawase blur on GL, flat tint fallback on CPU.")
        end_container!(ui)

        # Sibling leaf card inside a ZStack reusing the previous blur snapshot
        card_style = glass_style(ui.theme; reuse_backdrop = true)
        begin_zstack!(ui; weight = 1.0f0)
            ui_glass_panel!(ui, card_style)
            begin_vstack!(ui; gap = 8.0f0, padding = Edges(16.0f0))
                ui_label!(ui, "Sibling Glass Card"; bold = true)
                ui_label!(ui, "Reuses backdrop snapshot (0 extra blurs).")
            end_container!(ui)
        end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    return nothing
end

run_app!(nothing, render_glass!; config = AppConfig(; title = "Glassmorphism", width = 720, height = 360))
```

**Key Takeaways:**
- `NODE_GLASS_PANEL` stores each panel's [`GlassStyle`](@ref) in a preallocated [`LayoutBuffer`](@ref) table (`0 B/frame`).
- Set `clip = true` on [`begin_glass_panel!`](@ref) to scissor children to the panel rectangle.

---

## 2. Low-Level Primitives & Headless Verification

**Concept:** [`draw_glass!`](@ref) emits a fixed 5-step command sequence into a [`DrawList`](@ref):

1. Analytic drop shadow ([`DropShadow`](@ref), when `shadow_color` and shadow extent are non-zero, with `knockout = true` so translucent glass is not darkened)
2. Outer glow ([`GlowRect`](@ref), when `glow_color` and glow extent are non-zero)
3. Backdrop blur ([`BackdropBlur`](@ref), when `blur_radius > 0`)
4. Two-stop linear gradient tint sheen ([`GradientFill`](@ref), when `color_a(style.tint) > 0`)
5. Diagonal specular hairline border ([`GradientStroke`](@ref), when `border_width > 0` and border alpha is non-zero)

You can also emit any primitive directly with `draw!` or push a rounded-rectangle clip with [`set_rounded_clip!`](@ref) ([`RoundedClip`](@ref)), cleared by [`reset_clip!`](@ref):

```jldoctest
julia> using Strata

julia> list = DrawList();

julia> fb = Framebuffer(160, 96);

julia> atlas = empty_sdf_atlas();

julia> style = glass_style(dark_theme());

julia> clear!(fb, rgba(15, 23, 42));

julia> reset!(list);

julia> set_rounded_clip!(list, RoundedClip(12.0f0, 12.0f0, 120.0f0, 64.0f0, 10.0f0));

julia> draw_glass!(list, Rect(12.0f0, 12.0f0, 120.0f0, 64.0f0), style);

julia> reset_clip!(list);

julia> execute!(fb, list, atlas);

julia> isbitstype(GlassStyle) && length(list.commands) > 0
true
```

---

## 3. Backend Support Matrix

| Feature / Primitive | OpenGL 3.3 Core (`BACKEND_GL`) | CPU (`BACKEND_CPU`) | Tiled CPU (`BACKEND_TILED`) |
| :--- | :--- | :--- | :--- |
| [`BackdropBlur`](@ref) | Pooled Dual Kawase FBO blur (saturation, frost grain, rounded SDF mask) | Rounded tint fill at `fallback_alpha` (no blur) | Rounded tint fill at `fallback_alpha` (no blur) |
| [`DropShadow`](@ref) & [`GlowRect`](@ref) | Analytic Gaussian-CDF rounded-box SDF (`knockout`, dither) | Analytic Gaussian-CDF SDF (pixel parity) | Analytic Gaussian-CDF SDF (byte-identical) |
| [`GradientFill`](@ref) & [`GradientStroke`](@ref) | 2-stop angled linear gradient + diagonal specular rim | 2-stop angled linear gradient + specular rim | 2-stop angled linear gradient + specular rim |
| [`RoundedClip`](@ref) / [`set_rounded_clip!`](@ref) | `smoothstep`/`fwidth` SDF alpha mask + bbox scissor (innermost-wins) | Bounding-box rect scissor (corners unmasked) | Bounding-box rect scissor (corners unmasked) |

CPU and Tiled CPU intentionally skip backdrop blur so tiles stay independent and output stays deterministic across thread counts.

---

## 4. Blur Budget, Reuse & Limits

- **Backdrop blur budget:** OpenGL caps capturing backdrop blurs at `8` per frame (`MAX_BACKDROP_BLURS`); extra panels fall back deterministically to `fallback_alpha`.
- **Snapshot reuse:** Pass `reuse_backdrop = true` (`glass_style(ui.theme; reuse_backdrop = true)`) so sibling cards in the same layer reuse the previous blur snapshot without extra FBO passes.
- **Quality cap:** `blur_quality` (`0x00` automatic by radius, or `0x01`–`0x03` capped Dual Kawase levels).
- **Per-frame panel table:** If more than `GLASS_STYLE_CAPACITY` glass panels are pushed in one frame, excess panels fall back deterministically to `glass_style(ui.theme)` without allocating.
- **API & Design Docs:** See [Primitives & DrawList](@ref), [Layout & State](@ref), and [ADR-0015](https://github.com/dustinthomas/Strata.jl/blob/master/docs/adr/0015-glassmorphism-primitives.md).
