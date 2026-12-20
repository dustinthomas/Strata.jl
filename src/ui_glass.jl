# Pure Core Glassmorphism Panels & Theme-Derived GlassStyle (ADR-0015 D8).
# Zero I/O, zero C/FFI, zero Framebuffer — 100% concrete, 0 B/frame, --trim=safe.

"""
    glass_style(theme::Theme; reuse_backdrop::Bool = false, blur_quality::UInt8 = 0x00) -> GlassStyle

Derive a theme-matched [`GlassStyle`](@ref) from `theme` without mutating or extending
[`Theme`](@ref) (`0 B` allocation).

Light themes (`_srgb_relative_luminance(theme.surface) >= 0.5`) produce a bright frosted
surface with softer slate shadows; dark themes produce a deeper translucent surface with
crisper top-left specular highlights. Pass `reuse_backdrop = true` for sibling glass cards
sharing the same backdrop snapshot in a layer.
"""
function glass_style(theme::Theme;
                     reuse_backdrop::Bool = false,
                     blur_quality::UInt8 = 0x00)::GlassStyle
    is_light = _srgb_relative_luminance(theme.surface) >= 0.5f0
    rad = _glass_mag(theme.radius_md)
    bw = theme.border_width <= 1.5f0 ? 1.0f0 : clamp(theme.border_width, 1.0f0, 2.0f0)
    if is_light
        return GlassStyle(
            tint = with_alpha(theme.surface, 0x9c),
            blur_radius = 16.0f0,
            saturation = 1.15f0,
            grain = 0.01f0,
            radius = rad,
            border_hi = rgba(255, 255, 255, 210),
            border_lo = with_alpha(theme.border, 0x58),
            border_width = bw,
            shadow_color = rgba(15, 23, 42, 48),
            shadow_blur = 18.0f0,
            shadow_dx = 0.0f0,
            shadow_dy = 6.0f0,
            shadow_spread = 0.0f0,
            glow_color = rgba(0, 0, 0, 0),
            glow_blur = 0.0f0,
            glow_spread = 0.0f0,
            fallback_alpha = 0xe6,
            blur_quality = blur_quality,
            reuse_backdrop = reuse_backdrop,
        )
    end
    return GlassStyle(
        tint = with_alpha(theme.surface, 0x78),
        blur_radius = 16.0f0,
        saturation = 1.25f0,
        grain = 0.015f0,
        radius = rad,
        border_hi = rgba(255, 255, 255, 118),
        border_lo = rgba(255, 255, 255, 10),
        border_width = bw,
        shadow_color = rgba(0, 0, 0, 104),
        shadow_blur = 18.0f0,
        shadow_dx = 0.0f0,
        shadow_dy = 6.0f0,
        shadow_spread = 0.0f0,
        glow_color = rgba(0, 0, 0, 0),
        glow_blur = 0.0f0,
        glow_spread = 0.0f0,
        fallback_alpha = 0xdc,
        blur_quality = blur_quality,
        reuse_backdrop = reuse_backdrop,
    )
end

"""
    begin_glass_panel!(ui::UIContext, style::GlassStyle = glass_style(ui.theme); gap = 8.0f0, padding = Edges(14.0f0), align = ALIGN_STRETCH, weight = 0.0f0, width = 0.0f0, height = 0.0f0, clip = false, id = WIDGET_ID_NONE)

Open a frosted-glass vertical container (`NODE_GLASS_PANEL`) styled with `style`
(`0 B/frame`). Must be closed with [`end_container!`](@ref).

The glass surface (`draw_glass!`) is emitted for the panel's resolved rectangle before its
children. Set `clip = true` to push a scissor clip around the panel rectangle while its
children are emitted. `style` is stored in a preallocated [`LayoutBuffer`](@ref) table; if
more than `GLASS_STYLE_CAPACITY` glass panels are pushed in one frame, excess panels fall
back deterministically to `glass_style(ui.theme)` without allocating.
"""
function begin_glass_panel!(ui::UIContext, style::GlassStyle = glass_style(ui.theme);
                            gap::Float32 = 8.0f0,
                            padding::Edges = Edges(14.0f0),
                            align::Align = ALIGN_STRETCH,
                            weight::Float32 = 0.0f0,
                            width::Float32 = 0.0f0,
                            height::Float32 = 0.0f0,
                            clip::Bool = false,
                            id::WidgetID = WIDGET_ID_NONE)::Nothing
    gidx = _push_glass_style!(ui.layout, style)
    flags = clip ? NODE_FLAG_CLIP : 0x00
    idx = push_node!(ui.layout, _make_node(
        NODE_GLASS_PANEL;
        align = align,
        flags = flags,
        gap = _glass_mag(gap),
        padding = padding,
        id = _opt_scoped_id(ui, id),
        weight = _glass_mag(weight),
        fixed_w = _glass_mag(width),
        fixed_h = _glass_mag(height),
        tb_idx = gidx,
        radius = style.radius,
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    ui_glass_panel!(ui::UIContext, style::GlassStyle = glass_style(ui.theme); width = 0.0f0, height = 0.0f0, weight = 0.0f0, id = WIDGET_ID_NONE)

Emit a leaf frosted-glass surface (`NODE_GLASS_PANEL`) with no children (`0 B/frame`),
suitable as a [`begin_zstack!`](@ref) background behind foreground widgets:

```julia
begin_zstack!(ui; weight = 1.0f0)
    ui_glass_panel!(ui, glass_style(ui.theme))
    begin_vstack!(ui; padding = Edges(14.0f0))
        ui_label!(ui, "Overlay Content")
    end_container!(ui)
end_container!(ui)
```
"""
function ui_glass_panel!(ui::UIContext, style::GlassStyle = glass_style(ui.theme);
                         width::Float32 = 0.0f0,
                         height::Float32 = 0.0f0,
                         weight::Float32 = 0.0f0,
                         id::WidgetID = WIDGET_ID_NONE)::Nothing
    gidx = _push_glass_style!(ui.layout, style)
    w = _glass_mag(width)
    h = _glass_mag(height)
    push_node!(ui.layout, _make_node(
        NODE_GLASS_PANEL;
        id = _opt_scoped_id(ui, id),
        min_w = w,
        min_h = h,
        fixed_w = w,
        fixed_h = h,
        weight = _glass_mag(weight),
        tb_idx = gidx,
        radius = style.radius,
    ))
    return nothing
end

@inline function _panel_body(th::Theme, tokens::ThemeTokens, selected::Bool)
    selected || return GradientFill(tokens.surface_elevated, th.surface)
    tint = tokens.accent_subtle
    strength = Float32(color_a(tint)) / 255f0
    top = _lerp_rgba(tokens.surface_elevated, with_alpha(tint, UInt8(color_a(tokens.surface_elevated))), strength)
    bottom = _lerp_rgba(th.surface, with_alpha(tint, UInt8(color_a(th.surface))), 0.5f0 * strength)
    return GradientFill(top, bottom)
end

@inline function _panel_border(th::Theme, selected::Bool)
    selected || return GradientStroke(th.border, th.border, th.border_width, 0f0)
    top = _lerp_rgba(th.accent, th.text, 0.32f0)
    bottom = _lerp_rgba(th.accent, th.text, 0.20f0)
    return GradientStroke(top, bottom, th.border_width, 0f0)
end

"""
    PanelPaint(theme; tokens=theme_tokens(theme), elevation=ELEV_MD, selected=false, body, border, inset)

Layered paint for custom cards and controls. Use `draw!(list, rounded_rect, paint)`
to emit an exterior shadow, a gradient body, a border and an inner highlight.
Supply a [`GradientFill`](@ref) for the body and [`GradientStroke`](@ref) values
for both outlines. Zero width disables an outline. `ELEV_NONE` skips the shadow.
Drawing consumes at most four commands and leaves the current clip unchanged.

Set `selected = true` for an accent-tinted surface and outline. Explicit `body`
and `border` arguments override their respective defaults. To frame existing
content, call `draw!(list, rounded_rect, paint; fill_body = false)`. This skips
the gradient fill and keeps the exterior shadow and both strokes.

```julia
paint = PanelPaint(theme; body = GradientFill(theme.accent, theme.surface))
draw!(list, RoundedRect(8, 8, 140, 40, 8), paint)
```
"""
struct PanelPaint <: AbstractStyle
    body::GradientFill
    border::GradientStroke
    inset::GradientStroke
    shadow::ColorRGBA
    blur::Float32
    offset::Float32
end

function PanelPaint(th::Theme; tokens::ThemeTokens = theme_tokens(th),
                    elevation::ElevationLevel = ELEV_MD,
                    selected::Bool = false,
                    body::GradientFill = _panel_body(th, tokens, selected),
                    border::GradientStroke = _panel_border(th, selected),
                    inset::GradientStroke = GradientStroke(rgba(255,255,255,40), rgba(255,255,255,0), 1f0, 0f0))
    color, blur, offset = elevation_shadow(tokens, elevation)
    return PanelPaint(body, border, inset, color, blur, offset)
end

function draw!(list::DrawList, r::RoundedRect, paint::PanelPaint; fill_body::Bool = true)::Nothing
    limit = min(r.w, r.h) * 0.5f0
    isfinite(limit) && limit > 0f0 || return nothing
    radius = min(_glass_mag(r.radius), limit)
    outer = RoundedRect(r.x, r.y, r.w, r.h, radius)
    if paint.blur > 0f0 && color_a(paint.shadow) != 0x00
        draw!(list, DropShadow(r.x, r.y, r.w, r.h, radius, paint.blur, 0f0,
                               0f0, paint.offset, true), Fill(paint.shadow))
    end
    fill_body && draw!(list, outer, paint.body)
    width = min(_glass_mag(paint.border.width), limit)
    if width > 0f0
        b = paint.border
        draw!(list, outer, GradientStroke(b.start, b.stop, width, b.angle))
    end
    highlight = min(_glass_mag(paint.inset.width), limit - width)
    if highlight > 0f0
        inner = RoundedRect(r.x + width, r.y + width, r.w - 2width, r.h - 2width,
                            max(0f0, radius - width))
        h = paint.inset
        draw!(list, inner, GradientStroke(h.start, h.stop, highlight, h.angle))
    end
    return nothing
end

@enum SurfaceRole::UInt8 begin
    SURFACE_BACKGROUND
    SURFACE_CARD
    SURFACE_INSET
    SURFACE_TOOLBAR
    SURFACE_INTERACTIVE
    SURFACE_POPUP
    SURFACE_MODAL
    SURFACE_FLOATING_NAV
    SURFACE_SELECTED
end

"""
    SurfaceRole

Visual roles for [`surface_style`](@ref). Roles describe paint only. Use the
corresponding widgets and overlay APIs for interaction, focus and dismissal.
"""
SurfaceRole, SURFACE_BACKGROUND, SURFACE_CARD, SURFACE_INSET, SURFACE_TOOLBAR,
SURFACE_INTERACTIVE, SURFACE_POPUP, SURFACE_MODAL, SURFACE_FLOATING_NAV, SURFACE_SELECTED

@inline function _surface_defaults(th::Theme, tk::ThemeTokens, role::SurfaceRole)
    if role == SURFACE_BACKGROUND
        return (th.bg, 0f0, ELEV_NONE, 0f0)
    elseif role == SURFACE_INSET
        return (th.bg, th.radius_sm, ELEV_NONE, 0f0)
    elseif role == SURFACE_TOOLBAR
        return (th.surface_alt, th.radius_sm, ELEV_NONE, 0f0)
    elseif role == SURFACE_INTERACTIVE
        return (tk.surface_elevated, th.radius_md, ELEV_SM, 0f0)
    elseif role == SURFACE_POPUP
        return (tk.surface_overlay, th.radius_md, ELEV_MD, 0f0)
    elseif role == SURFACE_MODAL
        return (tk.surface_overlay, tk.radius_lg, ELEV_LG, 0f0)
    elseif role == SURFACE_FLOATING_NAV
        return (with_alpha(tk.surface_overlay, 0xd0), tk.radius_lg, ELEV_MD, 16f0)
    elseif role == SURFACE_SELECTED
        return (_panel_body(th, tk, true).start, th.radius_md, ELEV_NONE, 0f0)
    end
    return (th.surface, th.radius_md, ELEV_NONE, 0f0)
end

@inline function _surface_style(th::Theme, tk::ThemeTokens, role::SurfaceRole, defaults;
        tint::ColorRGBA = defaults[1], radius::Float32 = defaults[2],
        elevation::ElevationLevel = defaults[3], blur_radius::Float32 = defaults[4],
        border::ColorRGBA = role == SURFACE_SELECTED ? th.accent : th.border,
        border_width::Float32 = role == SURFACE_BACKGROUND ? 0f0 : th.border_width,
        glow_color::ColorRGBA = tk.glow_color, glow_blur::Float32 = 0f0,
        fallback_alpha::UInt8 = 0xe8)::GlassStyle
    shadow, blur, offset = elevation_shadow(tk, elevation)
    return GlassStyle(; tint, radius, blur_radius, border_width, border_hi = border,
                      border_lo = border, shadow_color = shadow, shadow_blur = blur,
                      shadow_dy = offset, glow_color, glow_blur, fallback_alpha)
end

"""
    surface_style(ui::UIContext, role::SurfaceRole; ...) -> GlassStyle
    surface_style(theme::Theme, role::SurfaceRole; tokens=theme_tokens(theme), ...) -> GlassStyle

Resolve a surface for [`begin_glass_panel!`](@ref), [`ui_glass_panel!`](@ref)
or [`draw_glass!`](@ref). The context overload uses its current theme and tokens.
Override `tint`, `radius`, `border`, `border_width`, `elevation`, `blur_radius`,
`glow_color`, `glow_blur` or `fallback_alpha` independently. Use Float32 lengths.

Only floating navigation requests backdrop blur by default. CPU renderers use
the fallback opacity for blurred surfaces. Glow is off until given a positive
blur length. A selected card uses an accent outline independently of focus.
"""
@inline function surface_style(th::Theme, role::SurfaceRole;
                               tokens::ThemeTokens = theme_tokens(th), kwargs...)::GlassStyle
    return _surface_style(th, tokens, role, _surface_defaults(th, tokens, role); kwargs...)
end

@inline surface_style(ui::UIContext, role::SurfaceRole; kwargs...) =
    surface_style(ui.theme, role; tokens = ui.tokens, kwargs...)
