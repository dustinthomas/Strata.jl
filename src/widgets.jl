# Composite GUI widgets demonstrating zero-cost extensibility via multiple dispatch.
# New widget types simply define `draw!(list::DrawList, widget, style)` and
# `hit_test(widget, point)` without modifying DrawList or Framebuffer.

"""
    DrawPanelStyle(bg, border, title_color, border_width, radius)

Visual style (`isbits`, [`AbstractStyle`](@ref)) for a composite [`DrawPanel`](@ref) widget.
"""
struct DrawPanelStyle <: AbstractStyle
    bg::ColorRGBA
    border::ColorRGBA
    title_color::ColorRGBA
    border_width::Float32
    radius::Float32
end

"""
    DrawPanel(rect::Rect, title::String)

Composite titled panel widget rendered via [`draw!`](@ref) and hit-tested via [`hit_test`](@ref).
"""
struct DrawPanel
    rect::Rect
    title::String
end

function draw!(list::DrawList, p::DrawPanel, s::DrawPanelStyle)::Nothing
    rr = RoundedRect(p.rect.x, p.rect.y, p.rect.w, p.rect.h, s.radius)
    draw!(list, rr, Fill(s.bg))
    draw!(list, rr, Stroke(s.border, s.border_width))
    # Subtle header divider
    header_y = p.rect.y + 34.0f0
    draw!(list, Line(Vec2(p.rect.x + 12.0f0, header_y), Vec2(p.rect.x + p.rect.w - 12.0f0, header_y)),
          Stroke(with_alpha(s.border, 0x90), 1.0f0))
    draw_text!(list, p.rect.x + 14.0f0, p.rect.y + 11.0f0, p.title, 2.0f0, s.title_color)
    return nothing
end

@inline hit_test(p::DrawPanel, pt::Vec2)::Bool = hit_test(p.rect, pt)

"""
    DrawButtonStyle(bg, bg_hover, bg_active, border, text_color, radius)

Visual style (`isbits`, [`AbstractStyle`](@ref)) for a composite [`DrawButton`](@ref) widget.
"""
struct DrawButtonStyle <: AbstractStyle
    bg::ColorRGBA
    bg_hover::ColorRGBA
    bg_active::ColorRGBA
    border::ColorRGBA
    text_color::ColorRGBA
    radius::Float32
end

"""
    DrawButton(rect::Rect, label::String, hovered::Bool, pressed::Bool)

Composite button widget rendered via [`draw!`](@ref) and hit-tested via [`hit_test`](@ref).
"""
struct DrawButton
    rect::Rect
    label::String
    hovered::Bool
    pressed::Bool
end

function draw!(list::DrawList, b::DrawButton, s::DrawButtonStyle)::Nothing
    bg = b.pressed ? s.bg_active : (b.hovered ? s.bg_hover : s.bg)
    rr = RoundedRect(b.rect.x, b.rect.y, b.rect.w, b.rect.h, s.radius)
    draw!(list, rr, Fill(bg))
    draw!(list, rr, Stroke(b.hovered ? with_alpha(s.border, 0xff) : s.border, b.hovered ? 2.0f0 : 1.2f0))
    # Center 5x7 text horizontally and vertically
    text_w = Float32(ncodeunits(b.label)) * 12.0f0 - 2.0f0
    tx = b.rect.x + (b.rect.w - text_w) * 0.5f0
    ty = b.rect.y + (b.rect.h - 14.0f0) * 0.5f0
    draw_text!(list, tx, ty, b.label, 2.0f0, s.text_color)
    return nothing
end

@inline hit_test(b::DrawButton, pt::Vec2)::Bool = hit_test(b.rect, pt)

"""
    DrawProgressBarStyle(track, fill, border, radius)

Visual style (`isbits`, [`AbstractStyle`](@ref)) for a [`DrawProgressBar`](@ref) widget.
"""
struct DrawProgressBarStyle <: AbstractStyle
    track::ColorRGBA
    fill::ColorRGBA
    border::ColorRGBA
    radius::Float32
end

"""
    DrawProgressBar(rect::Rect, value::Float32)

Composite progress bar widget (`value` clamped to `0.0f0..1.0f0`) rendered via [`draw!`](@ref).
"""
struct DrawProgressBar
    rect::Rect
    value::Float32 # 0.0f0 .. 1.0f0
end

function draw!(list::DrawList, pb::DrawProgressBar, s::DrawProgressBarStyle)::Nothing
    v = clamp(pb.value, 0.0f0, 1.0f0)
    rr = RoundedRect(pb.rect.x, pb.rect.y, pb.rect.w, pb.rect.h, s.radius)
    draw!(list, rr, Fill(s.track))
    fw = pb.rect.w * v
    if fw > 2.0f0
        draw!(list, RoundedRect(pb.rect.x, pb.rect.y, fw, pb.rect.h, min(s.radius, fw * 0.5f0)), Fill(s.fill))
    end
    draw!(list, rr, Stroke(s.border, 1.0f0))
    return nothing
end

"""
    DrawCrosshair(center::Vec2, radius::Float32, gap::Float32)

Composite targeting crosshair primitive rendered with [`Stroke`](@ref) via [`draw!`](@ref).
"""
struct DrawCrosshair
    center::Vec2
    radius::Float32
    gap::Float32
end

function draw!(list::DrawList, ch::DrawCrosshair, s::Stroke)::Nothing
    c = ch.center
    r = ch.radius
    g = ch.gap
    draw!(list, Circle(c.x, c.y, r * 0.65f0), s)
    draw!(list, Line(Vec2(c.x - r, c.y), Vec2(c.x - g, c.y)), s)
    draw!(list, Line(Vec2(c.x + g, c.y), Vec2(c.x + r, c.y)), s)
    draw!(list, Line(Vec2(c.x, c.y - r), Vec2(c.x, c.y - g)), s)
    draw!(list, Line(Vec2(c.x, c.y + g), Vec2(c.x, c.y + r)), s)
    return nothing
end
