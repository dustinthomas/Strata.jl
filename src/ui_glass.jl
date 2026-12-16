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
