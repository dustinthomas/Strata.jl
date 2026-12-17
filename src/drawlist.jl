# Multiple-dispatch API for pushing concrete primitives into a flat DrawList,
# plus multiple-dispatch hit testing for interactive GUI elements.

# ---------------------------------------------------------------------------
# draw!(list::DrawList, primitive, style) — statically dispatched
# ---------------------------------------------------------------------------

"""
    draw!(list::DrawList, primitive, style)
    draw!(list::DrawList, r::Rect, tex::Texture2D; tint = rgba(255, 255, 255))

Append a statically-dispatched draw command for `primitive` with `style` into `list` (`0 B` steady-state allocation).

Supported primitives include [`Rect`](@ref), [`RoundedRect`](@ref), [`Circle`](@ref), [`Line`](@ref),
[`Triangle`](@ref), [`Glyph`](@ref), [`SDFGlyph`](@ref), [`ImageQuad`](@ref), and composite widgets
([`DrawPanel`](@ref), [`DrawButton`](@ref), [`DrawProgressBar`](@ref), [`DrawCrosshair`](@ref)).

# Examples
```jldoctest
julia> list = DrawList(16);

julia> draw!(list, Rect(0f0, 0f0, 100f0, 40f0), Fill(rgba(255, 0, 0)));

julia> length(list)
1
```
"""
@inline function draw!(list::DrawList, r::Rect, s::Fill)::Nothing
    push_cmd!(list, DrawCommand(
        r.x, r.y, r.w, r.h, 0.0f0, 0.0f0, 0.0f0,
        s.color, CMD_FILL_RECT, 0x00, 0x00, 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, r::Rect, s::Stroke)::Nothing
    push_cmd!(list, DrawCommand(
        r.x, r.y, r.w, r.h, 0.0f0, 0.0f0, s.width,
        s.color, CMD_STROKE_RECT, 0x00, 0x00, 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, r::RoundedRect, s::Fill)::Nothing
    push_cmd!(list, DrawCommand(
        r.x, r.y, r.w, r.h, 0.0f0, 0.0f0, r.radius,
        s.color, CMD_FILL_ROUNDED_RECT, 0x00, 0x00, 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, r::RoundedRect, s::Stroke)::Nothing
    push_cmd!(list, DrawCommand(
        r.x, r.y, r.w, r.h, r.radius, 0.0f0, s.width,
        s.color, CMD_STROKE_ROUNDED_RECT, 0x00, 0x00, 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, c::Circle, s::Fill)::Nothing
    push_cmd!(list, DrawCommand(
        c.cx, c.cy, c.radius, 0.0f0, 0.0f0, 0.0f0, 0.0f0,
        s.color, CMD_FILL_CIRCLE, 0x00, 0x00, 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, c::Circle, s::Stroke)::Nothing
    push_cmd!(list, DrawCommand(
        c.cx, c.cy, c.radius, 0.0f0, 0.0f0, 0.0f0, s.width,
        s.color, CMD_STROKE_CIRCLE, 0x00, 0x00, 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, l::Line, s::Stroke)::Nothing
    push_cmd!(list, DrawCommand(
        l.p0.x, l.p0.y, l.p1.x, l.p1.y, 0.0f0, 0.0f0, s.width,
        s.color, CMD_STROKE_LINE, 0x00, 0x00, 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, t::Triangle, s::Fill)::Nothing
    push_cmd!(list, DrawCommand(
        t.p0.x, t.p0.y, t.p1.x, t.p1.y, t.p2.x, t.p2.y, 0.0f0,
        s.color, CMD_FILL_TRIANGLE, 0x00, 0x00, 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, t::Triangle, s::Stroke)::Nothing
    push_cmd!(list, DrawCommand(
        t.p0.x, t.p0.y, t.p1.x, t.p1.y, t.p2.x, t.p2.y, s.width,
        s.color, CMD_STROKE_TRIANGLE, 0x00, 0x00, 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, g::Glyph, s::Fill)::Nothing
    push_cmd!(list, DrawCommand(
        g.x, g.y, 0.0f0, 0.0f0, 0.0f0, 0.0f0, g.scale,
        s.color, CMD_GLYPH, g.code, 0x00, 0x00
    ))
    return nothing
end

"""
    set_clip!(list::DrawList, x::Float32, y::Float32, w::Float32, h::Float32)

Push a `CMD_SET_CLIP` scissor rectangle command into `list` (`0 B` allocation).
See also [`reset_clip!`](@ref).
"""
@inline function set_clip!(list::DrawList, x::Float32, y::Float32, w::Float32, h::Float32)::Nothing
    push_cmd!(list, DrawCommand(
        x, y, w, h, 0.0f0, 0.0f0, 0.0f0,
        ColorRGBA(0x00000000), CMD_SET_CLIP, 0x00, 0x00, 0x00
    ))
    return nothing
end

"""
    reset_clip!(list::DrawList)

Push a `CMD_RESET_CLIP` command into `list` to restore full-viewport scissor clipping (`0 B` allocation).
"""
@inline function reset_clip!(list::DrawList)::Nothing
    push_cmd!(list, DrawCommand(
        0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0,
        ColorRGBA(0x00000000), CMD_RESET_CLIP, 0x00, 0x00, 0x00
    ))
    return nothing
end

# ---------------------------------------------------------------------------
# Glassmorphism draw commands (ADR-0015, tracking issue #54)
# ---------------------------------------------------------------------------

@inline function draw!(list::DrawList, r::RoundedRect, s::GradientFill)::Nothing
    push_cmd!(list, DrawCommand(
        r.x, r.y, r.w, r.h, _glass_mag(r.radius), _color_to_f32(s.stop), 0.0f0,
        s.start, CMD_FILL_GRADIENT_RECT, _pack_angle_q8(s.angle),
        s.dither ? GLASS_FLAG_DITHER : 0x00, 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, r::RoundedRect, s::GradientStroke)::Nothing
    push_cmd!(list, DrawCommand(
        r.x, r.y, r.w, r.h, _glass_mag(r.radius), _color_to_f32(s.stop), _glass_mag(s.width),
        s.start, CMD_STROKE_GRADIENT_ROUNDED_RECT, _pack_angle_q8(s.angle), 0x00, 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, sh::DropShadow, s::Fill)::Nothing
    push_cmd!(list, DrawCommand(
        sh.x, sh.y, sh.w, sh.h, _glass_mag(sh.blur), isfinite(sh.spread) ? sh.spread : 0.0f0, _glass_mag(sh.radius),
        s.color, CMD_DROP_SHADOW, sh.knockout ? GLASS_FLAG_KNOCKOUT : 0x00,
        _pack_i8_px(sh.dx), _pack_i8_px(sh.dy)
    ))
    return nothing
end

@inline function draw!(list::DrawList, g::GlowRect, s::Fill)::Nothing
    push_cmd!(list, DrawCommand(
        g.x, g.y, g.w, g.h, _glass_mag(g.blur), isfinite(g.spread) ? g.spread : 0.0f0, _glass_mag(g.radius),
        s.color, CMD_GLOW_RECT, g.knockout ? GLASS_FLAG_KNOCKOUT : 0x00, 0x00, 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, b::BackdropBlur, s::Fill)::Nothing
    flags = (b.reuse ? GLASS_FLAG_REUSE : 0x00) |
            (min(b.quality, 0x03) << GLASS_BLUR_QUALITY_SHIFT)
    push_cmd!(list, DrawCommand(
        b.x, b.y, b.w, b.h, _glass_mag(b.blur), min(_glass_mag(b.grain), 1.0f0), _glass_mag(b.radius),
        s.color, CMD_BLUR_BACKDROP, flags, _pack_saturation(b.saturation), b.fallback_alpha
    ))
    return nothing
end

"""
    set_rounded_clip!(list::DrawList, x::Float32, y::Float32, w::Float32, h::Float32, radius::Float32)
    set_rounded_clip!(list::DrawList, c::RoundedClip)

Push a `CMD_SET_ROUNDED_CLIP` command into `list` (`0 B` allocation).
"""
@inline function set_rounded_clip!(list::DrawList, x::Float32, y::Float32, w::Float32, h::Float32, radius::Float32)::Nothing
    push_cmd!(list, DrawCommand(
        x, y, w, h, 0.0f0, 0.0f0, _glass_mag(radius),
        ColorRGBA(0x00000000), CMD_SET_ROUNDED_CLIP, 0x00, 0x00, 0x00
    ))
    return nothing
end

@inline function set_rounded_clip!(list::DrawList, c::RoundedClip)::Nothing
    return set_rounded_clip!(list, c.x, c.y, c.w, c.h, c.radius)
end

"""
    begin_scroll_hint!(list::DrawList, region_id::UInt32, r::Rect, scroll_x::Float32, scroll_y::Float32)

Push a `CMD_SCROLL_HINT` begin marker into `list` (`0 B` allocation) describing the
scrolled viewport `r` and current scroll offsets `(scroll_x, scroll_y)` for
[`execute_cached!`](@ref). Ignored by non-caching rasterizers and OpenGL.
See also [`end_scroll_hint!`](@ref).

# Examples
```jldoctest
julia> list = DrawList(8);

julia> begin_scroll_hint!(list, UInt32(1), Rect(0f0, 0f0, 200f0, 100f0), 0f0, 24f0);

julia> end_scroll_hint!(list, UInt32(1));

julia> length(list)
2
```
"""
@inline function begin_scroll_hint!(list::DrawList, region_id::UInt32, r::Rect,
                                    scroll_x::Float32, scroll_y::Float32)::Nothing
    push_cmd!(list, DrawCommand(
        r.x, r.y, r.w, r.h, scroll_x, scroll_y, 0.0f0,
        ColorRGBA(region_id), CMD_SCROLL_HINT, SCROLL_HINT_BEGIN, 0x00, 0x00
    ))
    return nothing
end

"""
    end_scroll_hint!(list::DrawList, region_id::UInt32)

Push a `CMD_SCROLL_HINT` end marker into `list` matching [`begin_scroll_hint!`](@ref)
(`0 B` allocation).
"""
@inline function end_scroll_hint!(list::DrawList, region_id::UInt32)::Nothing
    push_cmd!(list, DrawCommand(
        0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0,
        ColorRGBA(region_id), CMD_SCROLL_HINT, SCROLL_HINT_END, 0x00, 0x00
    ))
    return nothing
end

const _GLASS_SPECULAR_ANGLE = Float32(pi / 4)

@inline function _glass_tint_gradient(tint::ColorRGBA, has_blur::Bool)::Tuple{ColorRGBA, ColorRGBA}
    r = Int(color_r(tint))
    g = Int(color_g(tint))
    b = Int(color_b(tint))
    a = Int(color_a(tint))
    r_hi = UInt8(min(255, r + ((255 - r) * 46) >> 8))
    g_hi = UInt8(min(255, g + ((255 - g) * 46) >> 8))
    b_hi = UInt8(min(255, b + ((255 - b) * 46) >> 8))
    if has_blur
        a_hi = UInt8(clamp((a + 3) >> 2, 1, 48))
        return (rgba(r_hi, g_hi, b_hi, a_hi), rgba(UInt8(r), UInt8(g), UInt8(b), 0x00))
    end
    return (rgba(r_hi, g_hi, b_hi, UInt8(a)), tint)
end

@inline function _glass_has_shadow(style::GlassStyle)::Bool
    color_a(style.shadow_color) > 0x00 || return false
    return _glass_mag(style.shadow_blur) > 0.0f0 ||
           (isfinite(style.shadow_spread) && style.shadow_spread > 0.0f0) ||
           (isfinite(style.shadow_dx) && style.shadow_dx != 0.0f0) ||
           (isfinite(style.shadow_dy) && style.shadow_dy != 0.0f0)
end

@inline function _glass_has_glow(style::GlassStyle)::Bool
    color_a(style.glow_color) > 0x00 || return false
    return _glass_mag(style.glow_blur) > 0.0f0 ||
           (isfinite(style.glow_spread) && style.glow_spread > 0.0f0)
end

"""
    draw_glass!(list::DrawList, rect::Rect, style::GlassStyle) -> Nothing

Emit the frosted-glass primitive sequence for `rect` into `list` (`0 B` allocation):

1. Analytic drop shadow ([`DropShadow`](@ref), when `shadow_color` and shadow extent are non-zero)
2. Outer glow ([`GlowRect`](@ref), when `glow_color` and glow extent are non-zero)
3. Backdrop blur ([`BackdropBlur`](@ref), when `blur_radius > 0`)
4. Gradient tint sheen ([`GradientFill`](@ref), when `color_a(style.tint) > 0`)
5. Diagonal specular hairline border ([`GradientStroke`](@ref), when `border_width > 0` and border alpha is non-zero)

Zero-size or non-finite rects and zero-alpha/zero-size parts are skipped deterministically.
"""
function draw_glass!(list::DrawList, rect::Rect, style::GlassStyle)::Nothing
    (!isfinite(rect.x) || !isfinite(rect.y) || !isfinite(rect.w) || !isfinite(rect.h) ||
     rect.w <= 0.0f0 || rect.h <= 0.0f0) && return nothing
    rad = _glass_mag(style.radius)

    if _glass_has_shadow(style)
        draw!(list, DropShadow(rect.x, rect.y, rect.w, rect.h, rad,
                               style.shadow_blur, style.shadow_spread,
                               style.shadow_dx, style.shadow_dy, true),
              Fill(style.shadow_color))
    end
    if _glass_has_glow(style)
        draw!(list, GlowRect(rect.x, rect.y, rect.w, rect.h, rad,
                             style.glow_blur, style.glow_spread, true),
              Fill(style.glow_color))
    end
    has_blur = _glass_mag(style.blur_radius) > 0.0f0
    if has_blur
        draw!(list, BackdropBlur(rect.x, rect.y, rect.w, rect.h, rad,
                                 style.blur_radius, style.grain, style.saturation,
                                 style.fallback_alpha, style.blur_quality, style.reuse_backdrop),
              Fill(style.tint))
    end
    if color_a(style.tint) > 0x00
        c0, c1 = _glass_tint_gradient(style.tint, has_blur)
        draw!(list, RoundedRect(rect.x, rect.y, rect.w, rect.h, rad),
              GradientFill(c0, c1, 0.0f0, true))
    end
    if _glass_mag(style.border_width) > 0.0f0 && (color_a(style.border_hi) > 0x00 || color_a(style.border_lo) > 0x00)
        draw!(list, RoundedRect(rect.x, rect.y, rect.w, rect.h, rad),
              GradientStroke(style.border_hi, style.border_lo, style.border_width, _GLASS_SPECULAR_ANGLE))
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Zero-allocation text & numeric HUD drawing helpers
# ---------------------------------------------------------------------------

"""
    draw_text!(list::DrawList, x::Float32, y::Float32, text::String, scale::Float32, color::ColorRGBA) -> Float32

Draw ASCII `text` using the built-in 5×7 bitmap [`Glyph`](@ref) font at integer-rounded `scale`,
returning the ending `x` cursor position (`0 B` allocation).
"""
function draw_text!(list::DrawList, x::Float32, y::Float32, text::String, scale::Float32, color::ColorRGBA)::Float32
    cx = x
    sc = max(floor(scale + 0.5f0), 1.0f0)
    advance = 6.0f0 * sc
    style = Fill(color)
    n = ncodeunits(text)
    @inbounds for i in 1:n
        b = codeunit(text, i)
        if b != 0x20
            draw!(list, Glyph(cx, y, sc, b), style)
        end
        cx += advance
    end
    return cx
end

"""
    draw_int!(list::DrawList, x::Float32, y::Float32, val::Int32, scale::Float32, color::ColorRGBA) -> Float32

Draw a signed `Int32` directly into `list` using bitmap [`Glyph`](@ref) commands with `0 B` heap allocations,
returning the ending `x` coordinate.
"""
function draw_int!(list::DrawList, x::Float32, y::Float32, val::Int32, scale::Float32, color::ColorRGBA)::Float32
    cx = x
    advance = 6.0f0 * scale
    style = Fill(color)
    v = Int64(val)
    if v < 0
        draw!(list, Glyph(cx, y, scale, UInt8('-')), style)
        cx += advance
        v = -v
    end
    if v == 0
        draw!(list, Glyph(cx, y, scale, UInt8('0')), style)
        return cx + advance
    end
    # Find highest power of 10 (max 10 digits for Int32)
    div10 = Int64(1)
    while div10 * 10 <= v
        div10 *= 10
    end
    while div10 > 0
        digit = UInt8(div(v, div10))
        draw!(list, Glyph(cx, y, scale, UInt8('0') + digit), style)
        cx += advance
        v = rem(v, div10)
        div10 = div(div10, 10)
    end
    return cx
end

const _FIXED2_MAX_ABS = 2.1f7

@inline function _nonfinite_label(val::Float32)::String
    isnan(val) && return "NaN"
    return val < 0.0f0 ? "-Inf" : "Inf"
end

function _draw_bitmap_sci!(list::DrawList, x::Float32, y::Float32, val::Float32, scale::Float32, color::ColorRGBA)::Float32
    sc = max(floor(scale + 0.5f0), 1.0f0)
    adv = 6.0f0 * sc
    cx = x
    style = Fill(color)
    v = Float64(val)
    if v < 0.0
        draw!(list, Glyph(cx, y, sc, UInt8('-')), style)
        cx += adv
        v = -v
    end
    e = floor(Int, log10(v))
    mant = v / (10.0 ^ e)
    m_scaled = round(Int, mant * 100.0)
    if m_scaled >= 1000
        m_scaled = div(m_scaled, 10)
        e += 1
    end
    d0 = div(m_scaled, 100)
    d1 = div(rem(m_scaled, 100), 10)
    d2 = rem(m_scaled, 10)
    draw!(list, Glyph(cx, y, sc, UInt8('0') + UInt8(d0)), style); cx += adv
    draw!(list, Glyph(cx, y, sc, UInt8('.')), style); cx += adv
    draw!(list, Glyph(cx, y, sc, UInt8('0') + UInt8(d1)), style); cx += adv
    draw!(list, Glyph(cx, y, sc, UInt8('0') + UInt8(d2)), style); cx += adv
    draw!(list, Glyph(cx, y, sc, UInt8('e')), style); cx += adv
    draw!(list, Glyph(cx, y, sc, e >= 0 ? UInt8('+') : UInt8('-')), style); cx += adv
    ea = abs(e)
    if ea >= 10
        draw!(list, Glyph(cx, y, sc, UInt8('0') + UInt8(div(ea, 10))), style); cx += adv
        draw!(list, Glyph(cx, y, sc, UInt8('0') + UInt8(rem(ea, 10))), style); cx += adv
    else
        draw!(list, Glyph(cx, y, sc, UInt8('0')), style); cx += adv
        draw!(list, Glyph(cx, y, sc, UInt8('0') + UInt8(ea)), style); cx += adv
    end
    return cx
end

"""
    draw_fixed2!(list::DrawList, x::Float32, y::Float32, val::Float32, scale::Float32, color::ColorRGBA) -> Float32

Draw a `Float32` rounded to 2 decimal places into `list` using bitmap [`Glyph`](@ref) commands with `0 B` heap allocations,
returning the ending `x` coordinate.
"""
function draw_fixed2!(list::DrawList, x::Float32, y::Float32, val::Float32, scale::Float32, color::ColorRGBA)::Float32
    if !isfinite(val)
        return draw_text!(list, x, y, _nonfinite_label(val), scale, color)
    end
    if abs(val) >= _FIXED2_MAX_ABS
        return _draw_bitmap_sci!(list, x, y, val, scale, color)
    end
    cx = x
    advance = 6.0f0 * scale
    style = Fill(color)
    v = val
    if v < 0.0f0
        draw!(list, Glyph(cx, y, scale, UInt8('-')), style)
        cx += advance
        v = -v
    end
    hundredths = unsafe_trunc(Int32, floor(v * 100.0f0 + 0.5f0))
    whole = div(hundredths, Int32(100))
    frac = rem(hundredths, Int32(100))
    cx = draw_int!(list, cx, y, whole, scale, color)
    draw!(list, Glyph(cx, y, scale, UInt8('.')), style)
    cx += advance
    d1 = UInt8(div(frac, Int32(10)))
    d2 = UInt8(rem(frac, Int32(10)))
    draw!(list, Glyph(cx, y, scale, UInt8('0') + d1), style)
    cx += advance
    draw!(list, Glyph(cx, y, scale, UInt8('0') + d2), style)
    return cx + advance
end

# ---------------------------------------------------------------------------
# Multiple-dispatch Hit Testing (GUI interaction without OOP inheritance)
# ---------------------------------------------------------------------------

"""
    hit_test(shape, p::Vec2) -> Bool

Return `true` if point `p` lies inside `shape` (`0 B` allocation).

Dispatches statically over [`Rect`](@ref), [`RoundedRect`](@ref), [`Circle`](@ref),
[`Triangle`](@ref), [`ImageQuad`](@ref), [`DrawPanel`](@ref), and [`DrawButton`](@ref).

# Examples
```jldoctest
julia> hit_test(Rect(10f0, 20f0, 100f0, 50f0), Vec2(50f0, 40f0))
true

julia> hit_test(Circle(0f0, 0f0, 10f0), Vec2(12f0, 0f0))
false
```
"""
@inline function hit_test(r::Rect, p::Vec2)::Bool
    return p.x >= r.x && p.x <= r.x + r.w && p.y >= r.y && p.y <= r.y + r.h
end

@inline function hit_test(r::RoundedRect, p::Vec2)::Bool
    if p.x < r.x || p.x > r.x + r.w || p.y < r.y || p.y > r.y + r.h
        return false
    end
    rad = min(r.radius, min(r.w * 0.5f0, r.h * 0.5f0))
    cx = r.x + r.w * 0.5f0
    cy = r.y + r.h * 0.5f0
    qx = abs(p.x - cx) - (r.w * 0.5f0 - rad)
    qy = abs(p.y - cy) - (r.h * 0.5f0 - rad)
    ox = max(qx, 0.0f0)
    oy = max(qy, 0.0f0)
    return ox * ox + oy * oy <= rad * rad
end

@inline function hit_test(c::Circle, p::Vec2)::Bool
    dx = p.x - c.cx
    dy = p.y - c.cy
    return dx * dx + dy * dy <= c.radius * c.radius
end

@inline function draw!(list::DrawList, q::ImageQuad, s::Fill)::Nothing
    push_cmd!(list, DrawCommand(
        q.x, q.y, q.w, q.h, 0.0f0, 0.0f0, 0.0f0,
        s.color, CMD_IMAGE_QUAD,
        UInt8(q.tex_slot & 0x00ff), UInt8((q.tex_slot >> 8) & 0x00ff), 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, r::Rect, tex::Texture2D;
                       tint::ColorRGBA = rgba(255, 255, 255))::Nothing
    slot = push_texture!(list, tex)
    return draw!(list, ImageQuad(r.x, r.y, r.w, r.h, slot), Fill(tint))
end

@inline function draw!(list::DrawList, q::SpriteQuad, s::Fill)::Nothing
    push_cmd!(list, DrawCommand(
        q.x, q.y, q.w, q.h,
        _pack_uv_pair(q.u0, q.v0), _pack_uv_pair(q.u1, q.v1), q.angle,
        s.color, CMD_SPRITE_QUAD,
        UInt8(q.tex_slot & 0x00ff), UInt8((q.tex_slot >> 8) & 0x00ff), 0x00
    ))
    return nothing
end

@inline function draw!(list::DrawList, r::Rect, tex::Texture2D,
                       u0::Float32, v0::Float32, u1::Float32, v1::Float32;
                       angle::Float32 = 0.0f0, tint::ColorRGBA = rgba(255, 255, 255))::Nothing
    slot = push_texture!(list, tex)
    return draw!(list, SpriteQuad(r.x, r.y, r.w, r.h, slot, u0, v0, u1, v1, angle), Fill(tint))
end

@inline function hit_test(t::Triangle, p::Vec2)::Bool
    e0 = (t.p1.x - t.p0.x) * (p.y - t.p0.y) - (t.p1.y - t.p0.y) * (p.x - t.p0.x)
    e1 = (t.p2.x - t.p1.x) * (p.y - t.p1.y) - (t.p2.y - t.p1.y) * (p.x - t.p1.x)
    e2 = (t.p0.x - t.p2.x) * (p.y - t.p2.y) - (t.p0.y - t.p2.y) * (p.x - t.p2.x)
    has_neg = (e0 < 0.0f0) | (e1 < 0.0f0) | (e2 < 0.0f0)
    has_pos = (e0 > 0.0f0) | (e1 > 0.0f0) | (e2 > 0.0f0)
    return !(has_neg & has_pos)
end

@inline function hit_test(q::ImageQuad, p::Vec2)::Bool
    return p.x >= q.x && p.x <= q.x + q.w && p.y >= q.y && p.y <= q.y + q.h
end

@inline function hit_test(q::SpriteQuad, p::Vec2)::Bool
    if q.angle == 0.0f0
        return p.x >= q.x && p.x <= q.x + q.w && p.y >= q.y && p.y <= q.y + q.h
    end
    hw = q.w * 0.5f0
    hh = q.h * 0.5f0
    dx = p.x - (q.x + hw)
    dy = p.y - (q.y + hh)
    c = cos(q.angle)
    s = sin(q.angle)
    lx = dx * c + dy * s
    ly = -dx * s + dy * c
    return abs(lx) <= hw && abs(ly) <= hh
end

"""
    VectorPath(capacity = 64)

Reusable single-contour geometry. Construct once, then use [`move_to!`](@ref),
[`line_to!`](@ref), [`quadratic_to!`](@ref), [`cubic_to!`](@ref) and
[`close_path!`](@ref). Each operation returns `false` on invalid input or
insufficient capacity without partially appending a segment. Capacity counts
points including the initial move. Curves are flattened at insertion.

Use [`draw_path!`](@ref) to stroke an open or closed contour or fill a closed
strictly convex polygon. Use separate paths for separate contours.
"""
mutable struct VectorPath
    points::Vector{Vec2}
    count::Int
    closed::Bool
    function VectorPath(capacity::Int = 64)
        capacity >= 2 || throw(ArgumentError("a path requires at least two points"))
        new(Vector{Vec2}(undef, capacity), 0, false)
    end
end

@inline _valid_point(p::Vec2) = isfinite(p.x) && isfinite(p.y)

"""Start a new contour at `p`, discarding any previous geometry."""
function move_to!(path::VectorPath, p::Vec2)::Bool
    _valid_point(p) || return false
    path.points[1] = p
    path.count = 1
    path.closed = false
    return true
end

@inline function _can_append(path::VectorPath, n::Int)
    return !path.closed && path.count > 0 && 0 < n <= length(path.points) - path.count
end

"""Append a straight line from the current point to `p`."""
function line_to!(path::VectorPath, p::Vec2)::Bool
    _can_append(path, 1) && _valid_point(p) || return false
    path.count += 1
    path.points[path.count] = p
    return true
end

@inline function _path_lerp(a::Vec2, b::Vec2, t::Float32)
    return (1f0 - t) * a + t * b
end

@inline function _curve_point(a::Vec2, b::Vec2, c::Vec2, t::Float32)
    return _path_lerp(_path_lerp(a, b, t), _path_lerp(b, c, t), t)
end

@inline function _curve_point(a::Vec2, b::Vec2, c::Vec2, d::Vec2, t::Float32)
    return _path_lerp(_curve_point(a, b, c, t), _curve_point(b, c, d, t), t)
end

function _append_curve!(path::VectorPath, controls::NTuple{N,Vec2}, segments::Int) where N
    _can_append(path, segments) && all(_valid_point, controls) || return false
    start = path.points[path.count]
    for i in 1:segments-1
        point = _curve_point(start, controls..., Float32(i) / Float32(segments))
        _valid_point(point) || return false
        path.points[path.count + i] = point
    end
    path.count += segments
    path.points[path.count] = controls[end]
    return true
end

"""Append a quadratic Bézier from the current point via `control` to `stop` in `segments` lines (default 12)."""
quadratic_to!(path::VectorPath, control::Vec2, stop::Vec2, segments::Int = 12) =
    _append_curve!(path, (control, stop), segments)

"""Append a cubic Bézier via `a` and `b` to `stop` in `segments` lines (default 16)."""
cubic_to!(path::VectorPath, a::Vec2, b::Vec2, stop::Vec2, segments::Int = 16) =
    _append_curve!(path, (a, b, stop), segments)

"""Join the last point to the first without consuming capacity. Require at least three vertices."""
function close_path!(path::VectorPath)::Bool
    n = path.count
    n >= 3 || return false
    path.points[n] == path.points[1] && (n -= 1)
    n >= 3 || return false
    path.count = n
    path.closed = true
    return true
end

# Every other vertex must lie strictly on the same side of each edge.
# Checking only consecutive turns would also admit self-intersecting stars.
function _strictly_convex(path::VectorPath)::Bool
    direction = 0
    for i in 1:path.count
        j = i == path.count ? 1 : i + 1
        a, b = path.points[i], path.points[j]
        for k in 1:path.count
            (k == i || k == j) && continue
            c = path.points[k]
            cross = (Float64(b.x) - a.x) * (Float64(c.y) - a.y) -
                    (Float64(b.y) - a.y) * (Float64(c.x) - a.x)
            cross == 0 && return false
            side = cross > 0 ? 1 : -1
            direction != 0 && side != direction && return false
            direction = side
        end
    end
    return true
end

"""
    draw_path!(list, path, style) -> Bool

Append ordinary line or triangle commands without growing either buffer.
Return `false` without emitting commands if the list lacks room, the path
is incomplete, or a fill is concave, self-intersecting or degenerate.
Convexity validation is quadratic in the number of points for fills.
Strokes use independent line segments without dedicated join or cap styles.
"""
function draw_path!(list::DrawList, path::VectorPath, style::Stroke)::Bool
    n = path.count
    n >= 2 && isfinite(style.width) && style.width > 0f0 || return false
    edges = path.closed ? n : n - 1
    edges <= length(list.commands) - list.count || return false
    for i in 1:edges
        a = path.points[i]
        b = path.points[i == n ? 1 : i + 1]
        draw!(list, Line(a.x, a.y, b.x, b.y), style)
    end
    return true
end

function draw_path!(list::DrawList, path::VectorPath, style::Fill)::Bool
    n = path.count
    path.closed && n >= 3 && n - 2 <= length(list.commands) - list.count || return false
    _strictly_convex(path) || return false
    for i in 2:n-1
        draw!(list, Triangle(path.points[1], path.points[i], path.points[i + 1]), style)
    end
    return true
end
