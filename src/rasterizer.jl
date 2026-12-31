# Pure-Julia zero-allocation software rasterizer with smooth SDF anti-aliasing
# and SWAR integer alpha blending.

"""
    Framebuffer(width::Int, height::Int)

Software ARGB8888 pixel buffer (`Vector{UInt32}`) with active [`ClipRect`](@ref)
for the CPU ([`execute!`](@ref)) and Tiled CPU ([`execute_tiled!`](@ref)) rasterizers.

# Stable fields

`pixels`, `width`, `height`, and `clip` are the buffer [`execute!`](@ref) writes. Read `pixels` after a frame when you need the image. Clear with [`clear!`](@ref).

# Do not read or construct positionally

Construct with `Framebuffer(width, height)`. Do not build one by field position.
"""
mutable struct Framebuffer
    pixels::Vector{UInt32}
    width::Int32
    height::Int32
    clip::ClipRect
end

function Framebuffer(width::Int, height::Int)
    w = Int32(width)
    h = Int32(height)
    pixels = Vector{UInt32}(undef, width * height)
    fill!(pixels, 0xff000000)
    return Framebuffer(pixels, w, h, ClipRect(Int32(0), Int32(0), w, h))
end

"""
    resize_framebuffer!(fb::Framebuffer, width::Int, height::Int)

Resize `fb` in-place to `width × height` pixels and reset its clip rectangle.
"""
function resize_framebuffer!(fb::Framebuffer, width::Int, height::Int)::Nothing
    w = Int32(max(width, 1))
    h = Int32(max(height, 1))
    n = Int(w) * Int(h)
    if length(fb.pixels) != n
        resize!(fb.pixels, n)
    end
    fb.width = w
    fb.height = h
    fb.clip = ClipRect(Int32(0), Int32(0), w, h)
    return nothing
end

@inline function reset_clip!(fb::Framebuffer)::Nothing
    fb.clip = ClipRect(Int32(0), Int32(0), fb.width, fb.height)
    return nothing
end

@inline function set_clip!(fb::Framebuffer, x::Float32, y::Float32, w::Float32, h::Float32)::Nothing
    x0 = clamp(unsafe_trunc(Int32, floor(x)), Int32(0), fb.width)
    y0 = clamp(unsafe_trunc(Int32, floor(y)), Int32(0), fb.height)
    x1 = clamp(unsafe_trunc(Int32, ceil(x + w)), x0, fb.width)
    y1 = clamp(unsafe_trunc(Int32, ceil(y + h)), y0, fb.height)
    fb.clip = ClipRect(x0, y0, x1, y1)
    return nothing
end

@inline function _intersect_clip(a::ClipRect, b::ClipRect)::ClipRect
    x0 = max(a.x0, b.x0)
    y0 = max(a.y0, b.y0)
    x1 = max(min(a.x1, b.x1), x0)
    y1 = max(min(a.y1, b.y1), y0)
    return ClipRect(x0, y0, x1, y1)
end

@inline function _rounded_clip_bbox(x::Float32, y::Float32, w::Float32, h::Float32,
                                    fb_w::Int32, fb_h::Int32)::ClipRect
    (fb_w <= Int32(0) || fb_h <= Int32(0)) && return ClipRect(Int32(0), Int32(0), Int32(0), Int32(0))
    (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) ||
     w <= 0.0f0 || h <= 0.0f0) && return ClipRect(Int32(0), Int32(0), Int32(0), Int32(0))
    x0 = _clamp_i32_floor_inf(x, Int32(0), fb_w)
    y0 = _clamp_i32_floor_inf(y, Int32(0), fb_h)
    x1 = _clamp_i32_ceil_inf(x + w, x0, fb_w)
    y1 = _clamp_i32_ceil_inf(y + h, y0, fb_h)
    return ClipRect(x0, y0, x1, y1)
end

"""
    clear!(fb::Framebuffer, color::ColorRGBA)

Fill all pixels of `fb` with opaque `color` and reset the scissor clip (`0 B` allocation).
"""
@inline function clear!(fb::Framebuffer, color::ColorRGBA)::Nothing
    fill!(fb.pixels, color.argb | 0xff000000)
    reset_clip!(fb)
    return nothing
end

# ---------------------------------------------------------------------------
# Fast exact SWAR ARGB8888 alpha blending
# ---------------------------------------------------------------------------

@inline function blend_argb(dst::UInt32, src::UInt32, alpha::UInt32)::UInt32
    alpha == 0x00000000 && return dst
    alpha == 0x000000ff && return src | 0xff000000
    inv_a = 0x000000ff - alpha
    rb_s = src & 0x00ff00ff
    rb_d = dst & 0x00ff00ff
    g_s = (src >> 8) & 0x000000ff
    g_d = (dst >> 8) & 0x000000ff
    t_rb = rb_s * alpha + rb_d * inv_a + 0x00800080
    rb_out = ((t_rb + ((t_rb >> 8) & 0x00ff00ff)) >> 8) & 0x00ff00ff
    t_g = g_s * alpha + g_d * inv_a + 0x00000080
    g_out = ((t_g + (t_g >> 8)) >> 8) & 0x000000ff
    return 0xff000000 | rb_out | (g_out << 8)
end

@inline function cov_alpha(base_alpha::UInt32, cov::Float32)::UInt32
    c = clamp(cov, 0.0f0, 1.0f0)
    return unsafe_trunc(UInt32, Float32(base_alpha) * c + 0.5f0)
end

@inline function fill_span!(pixels::Vector{UInt32}, row_off::Int, x0::Int32, x1::Int32, src::UInt32, alpha::UInt32)::Nothing
    x0 >= x1 && return nothing
    if alpha == 0x000000ff
        opaque = src | 0xff000000
        @inbounds @simd for x in Int(x0):(Int(x1) - 1)
            pixels[row_off + x + 1] = opaque
        end
    elseif alpha > 0x00000000
        @inbounds for x in Int(x0):(Int(x1) - 1)
            idx = row_off + x + 1
            pixels[idx] = blend_argb(pixels[idx], src, alpha)
        end
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Rect: Fill & Stroke
# ---------------------------------------------------------------------------

"""
    rasterize!(fb::Framebuffer, primitive, style)
    rasterize!(fb::Framebuffer, g::SDFGlyph, s::Fill, atlas::SDFFontAtlas)
    rasterize!(fb::Framebuffer, r::Rect, tex::Texture2D, tint::ColorRGBA)

Directly rasterize a single primitive or [`Texture2D`](@ref) into `fb` (`0 B` allocation).
Normally invoked via [`execute!`](@ref).
"""
function rasterize!(fb::Framebuffer, r::Rect, s::Fill)::Nothing
    a = color_a(s.color)
    (a == 0x00000000 || r.w <= 0.0f0 || r.h <= 0.0f0) && return nothing
    c = fb.clip
    x0 = max(unsafe_trunc(Int32, floor(r.x + 0.5f0)), c.x0)
    y0 = max(unsafe_trunc(Int32, floor(r.y + 0.5f0)), c.y0)
    x1 = min(unsafe_trunc(Int32, floor(r.x + r.w + 0.5f0)), c.x1)
    y1 = min(unsafe_trunc(Int32, floor(r.y + r.h + 0.5f0)), c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    w = Int(fb.width)
    src = s.color.argb
    pixels = fb.pixels
    for y in Int(y0):(Int(y1) - 1)
        fill_span!(pixels, y * w, x0, x1, src, a)
    end
    return nothing
end

function rasterize!(fb::Framebuffer, r::Rect, s::Stroke)::Nothing
    t = s.width
    (t <= 0.0f0 || r.w <= 0.0f0 || r.h <= 0.0f0) && return nothing
    f = Fill(s.color)
    # Top, bottom, left, right strips without overlap
    rasterize!(fb, Rect(r.x, r.y, r.w, min(t, r.h)), f)
    if r.h > 2.0f0 * t
        rasterize!(fb, Rect(r.x, r.y + r.h - t, r.w, t), f)
        mid_h = r.h - 2.0f0 * t
        rasterize!(fb, Rect(r.x, r.y + t, min(t, r.w), mid_h), f)
        if r.w > 2.0f0 * t
            rasterize!(fb, Rect(r.x + r.w - t, r.y + t, t, mid_h), f)
        end
    elseif r.h > t
        rasterize!(fb, Rect(r.x, r.y + t, r.w, r.h - t), f)
    end
    return nothing
end

# ---------------------------------------------------------------------------
# RoundedRect: Hybrid Span + Smooth 2D SDF Anti-Aliasing
# ---------------------------------------------------------------------------

function rasterize!(fb::Framebuffer, r::RoundedRect, s::Fill)::Nothing
    a = color_a(s.color)
    (a == 0x00000000 || r.w <= 0.0f0 || r.h <= 0.0f0) && return nothing
    rad = clamp(r.radius, 0.0f0, min(r.w * 0.5f0, r.h * 0.5f0))
    if rad < 0.5f0
        return rasterize!(fb, Rect(r.x, r.y, r.w, r.h), s)
    end

    c = fb.clip
    x0 = max(unsafe_trunc(Int32, floor(r.x - 1.0f0)), c.x0)
    y0 = max(unsafe_trunc(Int32, floor(r.y - 1.0f0)), c.y0)
    x1 = min(unsafe_trunc(Int32, ceil(r.x + r.w + 1.0f0)), c.x1)
    y1 = min(unsafe_trunc(Int32, ceil(r.y + r.h + 1.0f0)), c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    cx = r.x + r.w * 0.5f0
    cy = r.y + r.h * 0.5f0
    bx = r.w * 0.5f0 - rad
    by = r.h * 0.5f0 - rad

    # Interior horizontal span bounds where SDF is guaranteed <= -1
    in_x0 = clamp(unsafe_trunc(Int32, ceil(r.x + rad)), x0, x1)
    in_x1 = clamp(unsafe_trunc(Int32, floor(r.x + r.w - rad)), in_x0, x1)
    in_y0 = clamp(unsafe_trunc(Int32, ceil(r.y + rad)), y0, y1)
    in_y1 = clamp(unsafe_trunc(Int32, floor(r.y + r.h - rad)), in_y0, y1)
    flat_x0 = clamp(unsafe_trunc(Int32, ceil(r.x + 1.0f0)), x0, x1)
    flat_x1 = clamp(unsafe_trunc(Int32, floor(r.x + r.w - 1.0f0)), flat_x0, x1)

    w = Int(fb.width)
    src = s.color.argb
    pixels = fb.pixels

    @inbounds for y in Int(y0):(Int(y1) - 1)
        row_off = y * w
        py = Float32(y) + 0.5f0
        dy = abs(py - cy) - by
        if y >= Int(in_y0) && y < Int(in_y1)
            # Middle band: left AA edge + fast solid interior span + right AA edge
            for x in Int(x0):(Int(flat_x0) - 1)
                px = Float32(x) + 0.5f0
                dx = abs(px - cx) - bx
                dist = max(dx, dy) - rad
                if dist < 0.5f0
                    eff_a = cov_alpha(a, 0.5f0 - dist)
                    idx = row_off + x + 1
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
            fill_span!(pixels, row_off, flat_x0, flat_x1, src, a)
            for x in Int(flat_x1):(Int(x1) - 1)
                px = Float32(x) + 0.5f0
                dx = abs(px - cx) - bx
                dist = max(dx, dy) - rad
                if dist < 0.5f0
                    eff_a = cov_alpha(a, 0.5f0 - dist)
                    idx = row_off + x + 1
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
        else
            # Top/bottom corner bands: left corner SDF, flat middle span, right corner SDF
            oy = max(dy, 0.0f0)
            oy2 = oy * oy
            for x in Int(x0):(Int(in_x0) - 1)
                px = Float32(x) + 0.5f0
                dx = abs(px - cx) - bx
                ox = max(dx, 0.0f0)
                dist = sqrt(ox * ox + oy2) + min(max(dx, dy), 0.0f0) - rad
                if dist < 0.5f0
                    eff_a = cov_alpha(a, 0.5f0 - dist)
                    idx = row_off + x + 1
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
            # Middle flat strip between left and right corner arcs
            if dy - rad <= -0.5f0
                fill_span!(pixels, row_off, in_x0, in_x1, src, a)
            elseif dy - rad < 0.5f0
                eff_a = cov_alpha(a, 0.5f0 - (dy - rad))
                fill_span!(pixels, row_off, in_x0, in_x1, src, eff_a)
            end
            for x in Int(in_x1):(Int(x1) - 1)
                px = Float32(x) + 0.5f0
                dx = abs(px - cx) - bx
                ox = max(dx, 0.0f0)
                dist = sqrt(ox * ox + oy2) + min(max(dx, dy), 0.0f0) - rad
                if dist < 0.5f0
                    eff_a = cov_alpha(a, 0.5f0 - dist)
                    idx = row_off + x + 1
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
        end
    end
    return nothing
end

function rasterize!(fb::Framebuffer, r::RoundedRect, s::Stroke)::Nothing
    a = color_a(s.color)
    (a == 0x00000000 || s.width <= 0.0f0 || r.w <= 0.0f0 || r.h <= 0.0f0) && return nothing
    rad = clamp(r.radius, 0.0f0, min(r.w * 0.5f0, r.h * 0.5f0))
    half_w = s.width * 0.5f0
    pad = half_w + 1.0f0

    c = fb.clip
    x0 = max(unsafe_trunc(Int32, floor(r.x - pad)), c.x0)
    y0 = max(unsafe_trunc(Int32, floor(r.y - pad)), c.y0)
    x1 = min(unsafe_trunc(Int32, ceil(r.x + r.w + pad)), c.x1)
    y1 = min(unsafe_trunc(Int32, ceil(r.y + r.h + pad)), c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    cx = r.x + r.w * 0.5f0
    cy = r.y + r.h * 0.5f0
    bx = r.w * 0.5f0 - rad
    by = r.h * 0.5f0 - rad

    # Flat interior bands where dx <= 0 (top/bottom edges) or dy <= 0 (left/right edges)
    in_x0 = clamp(unsafe_trunc(Int32, ceil(r.x + rad)), x0, x1)
    in_x1 = clamp(unsafe_trunc(Int32, floor(r.x + r.w - rad)), in_x0, x1)
    in_y0 = clamp(unsafe_trunc(Int32, ceil(r.y + rad)), y0, y1)
    in_y1 = clamp(unsafe_trunc(Int32, floor(r.y + r.h - rad)), in_y0, y1)

    # Skip the completely hollow interior rectangle!
    hole_x0 = clamp(unsafe_trunc(Int32, ceil(r.x + pad + rad * 0.35f0)), x0, x1)
    hole_x1 = clamp(unsafe_trunc(Int32, floor(r.x + r.w - pad - rad * 0.35f0)), hole_x0, x1)
    hole_y0 = clamp(unsafe_trunc(Int32, ceil(r.y + pad + rad * 0.35f0)), y0, y1)
    hole_y1 = clamp(unsafe_trunc(Int32, floor(r.y + r.h - pad - rad * 0.35f0)), hole_y0, y1)

    w = Int(fb.width)
    src = s.color.argb
    pixels = fb.pixels

    @inbounds for y in Int(y0):(Int(y1) - 1)
        row_off = y * w
        py = Float32(y) + 0.5f0
        dy = abs(py - cy) - by
        if y >= Int(in_y0) && y < Int(in_y1)
            if y >= Int(hole_y0) && y < Int(hole_y1) && hole_x0 < hole_x1
                for x in Int(x0):(Int(hole_x0) - 1)
                    px = Float32(x) + 0.5f0
                    dx = abs(px - cx) - bx
                    sd = max(dx, dy) - rad
                    dist = abs(sd) - half_w
                    if dist < 0.5f0
                        eff_a = cov_alpha(a, 0.5f0 - dist)
                        idx = row_off + x + 1
                        pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                    end
                end
                for x in Int(hole_x1):(Int(x1) - 1)
                    px = Float32(x) + 0.5f0
                    dx = abs(px - cx) - bx
                    sd = max(dx, dy) - rad
                    dist = abs(sd) - half_w
                    if dist < 0.5f0
                        eff_a = cov_alpha(a, 0.5f0 - dist)
                        idx = row_off + x + 1
                        pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                    end
                end
            else
                for x in Int(x0):(Int(x1) - 1)
                    px = Float32(x) + 0.5f0
                    dx = abs(px - cx) - bx
                    sd = max(dx, dy) - rad
                    dist = abs(sd) - half_w
                    if dist < 0.5f0
                        eff_a = cov_alpha(a, 0.5f0 - dist)
                        idx = row_off + x + 1
                        pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                    end
                end
            end
        else
            oy = max(dy, 0.0f0)
            oy2 = oy * oy
            for x in Int(x0):(Int(in_x0) - 1)
                px = Float32(x) + 0.5f0
                dx = abs(px - cx) - bx
                ox = max(dx, 0.0f0)
                sd = sqrt(ox * ox + oy2) + min(max(dx, dy), 0.0f0) - rad
                dist = abs(sd) - half_w
                if dist < 0.5f0
                    eff_a = cov_alpha(a, 0.5f0 - dist)
                    idx = row_off + x + 1
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
            if dy >= 0.0f0
                dist_mid = abs(dy - rad) - half_w
                if dist_mid < 0.5f0
                    eff_a = cov_alpha(a, 0.5f0 - dist_mid)
                    fill_span!(pixels, row_off, in_x0, in_x1, src, eff_a)
                end
            else
                for x in Int(in_x0):(Int(in_x1) - 1)
                    px = Float32(x) + 0.5f0
                    dx = abs(px - cx) - bx
                    sd = max(dx, dy) - rad
                    dist = abs(sd) - half_w
                    if dist < 0.5f0
                        eff_a = cov_alpha(a, 0.5f0 - dist)
                        idx = row_off + x + 1
                        pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                    end
                end
            end
            for x in Int(in_x1):(Int(x1) - 1)
                px = Float32(x) + 0.5f0
                dx = abs(px - cx) - bx
                ox = max(dx, 0.0f0)
                sd = sqrt(ox * ox + oy2) + min(max(dx, dy), 0.0f0) - rad
                dist = abs(sd) - half_w
                if dist < 0.5f0
                    eff_a = cov_alpha(a, 0.5f0 - dist)
                    idx = row_off + x + 1
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
        end
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Circle: Fast Squared-Distance Early-Out + Smooth SDF Edge AA
# ---------------------------------------------------------------------------

function rasterize!(fb::Framebuffer, circ::Circle, s::Fill)::Nothing
    a = color_a(s.color)
    (a == 0x00000000 || circ.radius <= 0.0f0) && return nothing
    r = circ.radius
    c = fb.clip
    x0 = max(unsafe_trunc(Int32, floor(circ.cx - r - 1.0f0)), c.x0)
    y0 = max(unsafe_trunc(Int32, floor(circ.cy - r - 1.0f0)), c.y0)
    x1 = min(unsafe_trunc(Int32, ceil(circ.cx + r + 1.0f0)), c.x1)
    y1 = min(unsafe_trunc(Int32, ceil(circ.cy + r + 1.0f0)), c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    r_out = r + 0.5f0
    r_in = max(r - 0.5f0, 0.0f0)
    r_out2 = r_out * r_out
    r_in2 = r_in * r_in

    w = Int(fb.width)
    src = s.color.argb
    opaque = src | 0xff000000
    is_opaque = (a == 0x000000ff)
    pixels = fb.pixels

    @inbounds for y in Int(y0):(Int(y1) - 1)
        row_off = y * w
        dy = (Float32(y) + 0.5f0) - circ.cy
        dy2 = dy * dy
        dy2 >= r_out2 && continue
        # Compute exact horizontal span for this scanline
        dx_max = sqrt(r_out2 - dy2)
        sx0 = max(unsafe_trunc(Int32, floor(circ.cx - dx_max)), x0)
        sx1 = min(unsafe_trunc(Int32, ceil(circ.cx + dx_max)), x1)
        for x in Int(sx0):(Int(sx1) - 1)
            dx = (Float32(x) + 0.5f0) - circ.cx
            d2 = dx * dx + dy2
            if d2 <= r_in2
                idx = row_off + x + 1
                pixels[idx] = is_opaque ? opaque : blend_argb(pixels[idx], src, a)
            elseif d2 < r_out2
                dist = sqrt(d2) - r
                eff_a = cov_alpha(a, 0.5f0 - dist)
                idx = row_off + x + 1
                pixels[idx] = blend_argb(pixels[idx], src, eff_a)
            end
        end
    end
    return nothing
end

function rasterize!(fb::Framebuffer, circ::Circle, s::Stroke)::Nothing
    a = color_a(s.color)
    (a == 0x00000000 || circ.radius <= 0.0f0 || s.width <= 0.0f0) && return nothing
    r = circ.radius
    half_w = s.width * 0.5f0
    r_outer = r + half_w + 0.5f0
    r_inner = max(r - half_w - 0.5f0, 0.0f0)
    r_outer2 = r_outer * r_outer
    r_inner2 = r_inner * r_inner

    c = fb.clip
    x0 = max(unsafe_trunc(Int32, floor(circ.cx - r_outer)), c.x0)
    y0 = max(unsafe_trunc(Int32, floor(circ.cy - r_outer)), c.y0)
    x1 = min(unsafe_trunc(Int32, ceil(circ.cx + r_outer)), c.x1)
    y1 = min(unsafe_trunc(Int32, ceil(circ.cy + r_outer)), c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    w = Int(fb.width)
    src = s.color.argb
    pixels = fb.pixels

    @inbounds for y in Int(y0):(Int(y1) - 1)
        row_off = y * w
        dy = (Float32(y) + 0.5f0) - circ.cy
        dy2 = dy * dy
        dy2 >= r_outer2 && continue
        dx_max = sqrt(r_outer2 - dy2)
        sx0 = max(unsafe_trunc(Int32, floor(circ.cx - dx_max)), x0)
        sx1 = min(unsafe_trunc(Int32, ceil(circ.cx + dx_max)), x1)
        for x in Int(sx0):(Int(sx1) - 1)
            dx = (Float32(x) + 0.5f0) - circ.cx
            d2 = dx * dx + dy2
            if d2 < r_outer2 && d2 > r_inner2
                dist = abs(sqrt(d2) - r) - half_w
                if dist < 0.5f0
                    eff_a = cov_alpha(a, 0.5f0 - dist)
                    idx = row_off + x + 1
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
        end
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Line: Smooth Anti-Aliased Capsule SDF
# ---------------------------------------------------------------------------

function rasterize!(fb::Framebuffer, l::Line, s::Stroke)::Nothing
    a = color_a(s.color)
    (a == 0x00000000 || s.width <= 0.0f0) && return nothing
    half_w = s.width * 0.5f0
    pad = half_w + 1.0f0

    c = fb.clip
    x0 = max(unsafe_trunc(Int32, floor(min(l.p0.x, l.p1.x) - pad)), c.x0)
    y0 = max(unsafe_trunc(Int32, floor(min(l.p0.y, l.p1.y) - pad)), c.y0)
    x1 = min(unsafe_trunc(Int32, ceil(max(l.p0.x, l.p1.x) + pad)), c.x1)
    y1 = min(unsafe_trunc(Int32, ceil(max(l.p0.y, l.p1.y) + pad)), c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    abx = l.p1.x - l.p0.x
    aby = l.p1.y - l.p0.y
    ab2 = abx * abx + aby * aby
    inv_ab2 = ab2 > 1.0f-8 ? (1.0f0 / ab2) : 0.0f0

    r_out = half_w + 0.5f0
    r_out2 = r_out * r_out
    w = Int(fb.width)
    src = s.color.argb
    pixels = fb.pixels

    @inbounds for y in Int(y0):(Int(y1) - 1)
        row_off = y * w
        py = Float32(y) + 0.5f0 - l.p0.y
        for x in Int(x0):(Int(x1) - 1)
            px = Float32(x) + 0.5f0 - l.p0.x
            t = clamp((px * abx + py * aby) * inv_ab2, 0.0f0, 1.0f0)
            dx = px - abx * t
            dy = py - aby * t
            d2 = dx * dx + dy * dy
            if d2 < r_out2
                dist = sqrt(d2) - half_w
                eff_a = cov_alpha(a, 0.5f0 - dist)
                idx = row_off + x + 1
                pixels[idx] = blend_argb(pixels[idx], src, eff_a)
            end
        end
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Triangle: Half-Space Edge-Function Rasterizer with Anti-Aliased Edges
# ---------------------------------------------------------------------------

function rasterize!(fb::Framebuffer, tri::Triangle, s::Fill)::Nothing
    a = color_a(s.color)
    a == 0x00000000 && return nothing
    p0 = tri.p0
    p1 = tri.p1
    p2 = tri.p2

    area = (p1.x - p0.x) * (p2.y - p0.y) - (p1.y - p0.y) * (p2.x - p0.x)
    abs(area) < 1.0f-4 && return nothing
    if area < 0.0f0
        p1, p2 = p2, p1
    end

    c = fb.clip
    x0 = max(unsafe_trunc(Int32, floor(min(p0.x, min(p1.x, p2.x)) - 1.0f0)), c.x0)
    y0 = max(unsafe_trunc(Int32, floor(min(p0.y, min(p1.y, p2.y)) - 1.0f0)), c.y0)
    x1 = min(unsafe_trunc(Int32, ceil(max(p0.x, max(p1.x, p2.x)) + 1.0f0)), c.x1)
    y1 = min(unsafe_trunc(Int32, ceil(max(p0.y, max(p1.y, p2.y)) + 1.0f0)), c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    # Normalized inward-pointing edge normals (signed distance in pixels)
    dx0 = p1.x - p0.x; dy0 = p1.y - p0.y; inv0 = 1.0f0 / max(sqrt(dx0*dx0 + dy0*dy0), 1.0f-6)
    dx1 = p2.x - p1.x; dy1 = p2.y - p1.y; inv1 = 1.0f0 / max(sqrt(dx1*dx1 + dy1*dy1), 1.0f-6)
    dx2 = p0.x - p2.x; dy2 = p0.y - p2.y; inv2 = 1.0f0 / max(sqrt(dx2*dx2 + dy2*dy2), 1.0f-6)

    a0 = -dy0 * inv0; b0 = dx0 * inv0; c0 = -(a0 * p0.x + b0 * p0.y)
    a1 = -dy1 * inv1; b1 = dx1 * inv1; c1 = -(a1 * p1.x + b1 * p1.y)
    a2 = -dy2 * inv2; b2 = dx2 * inv2; c2 = -(a2 * p2.x + b2 * p2.y)

    w = Int(fb.width)
    src = s.color.argb
    opaque = src | 0xff000000
    is_opaque = (a == 0x000000ff)
    pixels = fb.pixels

    fx0 = Float32(x0) + 0.5f0
    @inbounds for y in Int(y0):(Int(y1) - 1)
        row_off = y * w
        fy = Float32(y) + 0.5f0
        e0 = a0 * fx0 + b0 * fy + c0
        e1 = a1 * fx0 + b1 * fy + c1
        e2 = a2 * fx0 + b2 * fy + c2
        for x in Int(x0):(Int(x1) - 1)
            m = min(e0, min(e1, e2))
            if m >= 0.5f0
                idx = row_off + x + 1
                pixels[idx] = is_opaque ? opaque : blend_argb(pixels[idx], src, a)
            elseif m > -0.5f0
                eff_a = cov_alpha(a, m + 0.5f0)
                idx = row_off + x + 1
                pixels[idx] = blend_argb(pixels[idx], src, eff_a)
            end
            e0 += a0
            e1 += a1
            e2 += a2
        end
    end
    return nothing
end

function rasterize!(fb::Framebuffer, tri::Triangle, s::Stroke)::Nothing
    rasterize!(fb, Line(tri.p0, tri.p1), s)
    rasterize!(fb, Line(tri.p1, tri.p2), s)
    rasterize!(fb, Line(tri.p2, tri.p0), s)
    return nothing
end

# ---------------------------------------------------------------------------
# Glyph: Crisp Scaled 5x7 Pixel Font
# ---------------------------------------------------------------------------

function rasterize!(fb::Framebuffer, g::Glyph, s::Fill)::Nothing
    a = color_a(s.color)
    (a == 0x00000000 || g.scale <= 0.0f0) && return nothing
    bits = glyph_bitmap(g.code)
    bits == UInt64(0) && return nothing

    c = fb.clip
    sc = max(unsafe_trunc(Int32, floor(g.scale + 0.5f0)), Int32(1))
    bx = unsafe_trunc(Int32, floor(g.x + 0.5f0))
    by = unsafe_trunc(Int32, floor(g.y + 0.5f0))

    # Fast bounding reject
    (bx + Int32(5) * sc <= c.x0 || bx >= c.x1 || by + Int32(7) * sc <= c.y0 || by >= c.y1) && return nothing

    w = Int(fb.width)
    src = s.color.argb
    pixels = fb.pixels

    @inbounds for row in Int32(0):Int32(6)
        py0 = max(by + row * sc, c.y0)
        py1 = min(by + (row + Int32(1)) * sc, c.y1)
        py0 >= py1 && continue
        row_shift = row * Int32(5)
        for col in Int32(0):Int32(4)
            if ((bits >> (row_shift + col)) & UInt64(1)) != UInt64(0)
                px0 = max(bx + col * sc, c.x0)
                px1 = min(bx + (col + Int32(1)) * sc, c.x1)
                if px0 < px1
                    for y in Int(py0):(Int(py1) - 1)
                        fill_span!(pixels, y * w, px0, px1, src, a)
                    end
                end
            end
        end
    end
    return nothing
end

# ---------------------------------------------------------------------------
# SDFGlyph: Smooth Scalable TrueType SDF Sampling on Pure CPU
# ---------------------------------------------------------------------------

@inline function _smoothstep(edge0::Float32, edge1::Float32, x::Float32)::Float32
    t = clamp((x - edge0) / max(edge1 - edge0, 1.0f-5), 0.0f0, 1.0f0)
    return t * t * (3.0f0 - 2.0f0 * t)
end

function _rasterize_r8_glyph!(fb::Framebuffer, g::SDFGlyph, s::Fill, r8::R8GlyphCache, m::GlyphMetric)::Nothing
    a = color_a(s.color)
    (a == 0x00000000 || !m.valid || isempty(r8.pixels)) && return nothing
    pen_x = unsafe_trunc(Int32, floor(g.x + 0.5f0))
    pen_y = unsafe_trunc(Int32, floor(g.y + 0.5f0))
    gx0 = pen_x + unsafe_trunc(Int32, floor(m.bearing_x + 0.5f0))
    gy0 = pen_y - unsafe_trunc(Int32, floor(m.bearing_y + 0.5f0))
    c = fb.clip
    x0 = max(gx0, c.x0)
    y0 = max(gy0, c.y0)
    x1 = min(gx0 + m.pw, c.x1)
    y1 = min(gy0 + m.ph, c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    rw = Int(r8.width)
    rpix = r8.pixels
    w = Int(fb.width)
    src = s.color.argb
    pixels = fb.pixels
    opaque = (a == 0x000000ff)
    px_base = Int(m.px)
    py_base = Int(m.py)
    gx0_i = Int(gx0)
    gy0_i = Int(gy0)

    @inbounds for y in Int(y0):(Int(y1) - 1)
        row_off = y * w + 1
        rrow = (py_base + (y - gy0_i)) * rw + px_base + 1
        for x in Int(x0):(Int(x1) - 1)
            cov = UInt32(rpix[rrow + (x - gx0_i)])
            cov == 0x00000000 && continue
            idx = row_off + x
            if cov == 0x000000ff
                pixels[idx] = opaque ? src : blend_argb(pixels[idx], src, a)
            else
                eff_a = (a * cov + UInt32(127)) ÷ UInt32(255)
                if eff_a > 0x00000000
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
        end
    end
    return nothing
end

function rasterize!(fb::Framebuffer, g::SDFGlyph, s::Fill, atlas::SDFFontAtlas)::Nothing
    return _rasterize_sdf_glyph!(fb, g, s, atlas, true)
end

function _rasterize_sdf_glyph!(fb::Framebuffer, g::SDFGlyph, s::Fill, atlas::SDFFontAtlas, allow_page::Bool)::Nothing
    a = color_a(s.color)
    (a == 0x00000000 || !atlas.loaded || g.size_px <= 0.0f0) && return nothing
    px = _r8_target_px(g.size_px)
    if px > Int32(0)
        rm = _r8_glyph_metric!(atlas, g.code, g.slot, px, allow_page)
        if rm.valid
            _rasterize_r8_glyph!(fb, g, s, atlas.cache.r8, rm)
            return nothing
        elseif _r8_cache_lookup(atlas.cache.r8, g.code, g.slot, px) > Int32(0)
            return nothing
        end
    end
    m = glyph_metric(atlas, g.code, g.slot)
    !m.valid && return nothing

    scale = g.size_px / atlas.base_px
    gx0 = g.x + m.bearing_x * scale
    gy0 = g.y - m.bearing_y * scale
    gw = Float32(m.pw) * scale
    gh = Float32(m.ph) * scale

    c = fb.clip
    x0 = max(unsafe_trunc(Int32, floor(gx0)), c.x0)
    y0 = max(unsafe_trunc(Int32, floor(gy0)), c.y0)
    x1 = min(unsafe_trunc(Int32, ceil(gx0 + gw)), c.x1)
    y1 = min(unsafe_trunc(Int32, ceil(gy0 + gh)), c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    inv_scale = 1.0f0 / scale
    # Anti-aliasing transition width in normalized SDF [0, 1] units
    aa_half = clamp(0.65f0 / (2.0f0 * atlas.spread_px * scale), 0.015f0, 0.25f0)
    edge0 = 0.5f0 - aa_half
    edge1 = 0.5f0 + aa_half

    aw = Int(atlas.width)
    apix = atlas.pixels
    w = Int(fb.width)
    src = s.color.argb
    pixels = fb.pixels

    pw_m1 = Int(m.pw) - 1
    ph_m1 = Int(m.ph) - 1
    max_u = Float32(pw_m1)
    max_v = Float32(ph_m1)
    px_base = Int(m.px)
    py_base = Int(m.py)
    edge0_255 = edge0 * 255.0f0
    edge1_255 = edge1 * 255.0f0
    inv_span_255 = 1.0f0 / (edge1_255 - edge0_255)
    opaque = (a == 0x000000ff)
    x_bias = 0.5f0 - gx0
    y_bias = 0.5f0 - gy0

    @inbounds for y in Int(y0):(Int(y1) - 1)
        row_off = y * w + 1
        sv = clamp((Float32(y) + y_bias) * inv_scale - 0.5f0, 0.0f0, max_v)
        iy0 = unsafe_trunc(Int, floor(sv))
        iy1 = min(iy0 + 1, ph_m1)
        fy = sv - Float32(iy0)
        arow0 = (py_base + iy0) * aw + px_base + 1
        arow1 = (py_base + iy1) * aw + px_base + 1

        for x in Int(x0):(Int(x1) - 1)
            su = clamp((Float32(x) + x_bias) * inv_scale - 0.5f0, 0.0f0, max_u)
            ix0 = unsafe_trunc(Int, floor(su))
            ix1 = min(ix0 + 1, pw_m1)
            fx = su - Float32(ix0)

            s00 = Float32(apix[arow0 + ix0])
            s10 = Float32(apix[arow0 + ix1])
            s01 = Float32(apix[arow1 + ix0])
            s11 = Float32(apix[arow1 + ix1])
            top = s00 + (s10 - s00) * fx
            bot = s01 + (s11 - s01) * fx
            d255 = top + (bot - top) * fy

            if d255 > edge0_255
                idx = row_off + x
                if d255 >= edge1_255
                    pixels[idx] = opaque ? src : blend_argb(pixels[idx], src, a)
                else
                    t = (d255 - edge0_255) * inv_span_255
                    cov = t * t * (3.0f0 - 2.0f0 * t)
                    eff_a = cov_alpha(a, cov)
                    if eff_a > 0x00000000
                        pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                    end
                end
            end
        end
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Execute a Flat DrawList against a Framebuffer (Zero Dynamic Dispatch!)
# ---------------------------------------------------------------------------

function rasterize!(fb::Framebuffer, r::Rect, tex::Texture2D, tint::ColorRGBA)::Nothing
    tw = Int(tex.width)
    th = Int(tex.height)
    (r.w <= 0.0f0 || r.h <= 0.0f0 || tw <= 0 || th <= 0 || length(tex.pixels) < tw * th) && return nothing
    ta = color_a(tint)
    ta == 0x00000000 && return nothing
    c = fb.clip
    x0 = max(unsafe_trunc(Int32, floor(r.x)), c.x0)
    y0 = max(unsafe_trunc(Int32, floor(r.y)), c.y0)
    x1 = min(unsafe_trunc(Int32, ceil(r.x + r.w)), c.x1)
    y1 = min(unsafe_trunc(Int32, ceil(r.y + r.h)), c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    fb_w = Int(fb.width)
    pixels = fb.pixels
    tpix = tex.pixels
    inv_w = Float32(tw) / r.w
    inv_h = Float32(th) / r.h
    no_tint = (tint.argb == 0xffffffff)
    tr = color_r(tint)
    tg = color_g(tint)
    tb = color_b(tint)

    if no_tint && r.w == Float32(tw) && r.h == Float32(th) &&
       isfinite(r.x) && isfinite(r.y) && floor(r.x) == r.x && floor(r.y) == r.y &&
       abs(r.x) <= 1.0f6 && abs(r.y) <= 1.0f6 && tw <= 16384 && th <= 16384
        rx = Int(r.x)
        ry = Int(r.y)
        @inbounds for y in Int(y0):(Int(y1) - 1)
            src_row = clamp(y - ry, 0, th - 1) * tw
            dst_row = y * fb_w
            for x in Int(x0):(Int(x1) - 1)
                sp = tpix[src_row + clamp(x - rx, 0, tw - 1) + 1]
                sa = (sp >> 24) & 0x000000ff
                sa == 0x00000000 && continue
                idx = dst_row + x + 1
                pixels[idx] = sa == 0x000000ff ? sp : blend_argb(pixels[idx], sp, sa)
            end
        end
        return nothing
    end

    @inbounds for y in Int(y0):(Int(y1) - 1)
        sy = clamp(unsafe_trunc(Int, floor((Float32(y) + 0.5f0 - r.y) * inv_h)), 0, th - 1)
        src_row = sy * tw
        dst_row = y * fb_w
        for x in Int(x0):(Int(x1) - 1)
            sx = clamp(unsafe_trunc(Int, floor((Float32(x) + 0.5f0 - r.x) * inv_w)), 0, tw - 1)
            sp = tpix[src_row + sx + 1]
            sa = (sp >> 24) & 0x000000ff
            sa == 0x00000000 && continue
            if no_tint
                idx = dst_row + x + 1
                pixels[idx] = sa == 0x000000ff ? sp : blend_argb(pixels[idx], sp, sa)
            else
                sr = (((sp >> 16) & 0xff) * tr) ÷ 0x000000ff
                sg = (((sp >> 8) & 0xff) * tg) ÷ 0x000000ff
                sb = ((sp & 0xff) * tb) ÷ 0x000000ff
                ea = (sa * ta) ÷ 0x000000ff
                ea == 0x00000000 && continue
                mp = (ea << 24) | (sr << 16) | (sg << 8) | sb
                idx = dst_row + x + 1
                pixels[idx] = ea == 0x000000ff ? mp : blend_argb(pixels[idx], mp, ea)
            end
        end
    end
    return nothing
end

@inline function _blend_texel!(pixels::Vector{UInt32}, idx::Int, sp::UInt32,
                               no_tint::Bool, tr::UInt32, tg::UInt32, tb::UInt32, ta::UInt32)::Nothing
    sa = (sp >> 24) & 0x000000ff
    sa == 0x00000000 && return nothing
    if no_tint
        @inbounds pixels[idx] = sa == 0x000000ff ? sp : blend_argb(pixels[idx], sp, sa)
    else
        sr = (((sp >> 16) & 0xff) * tr) ÷ 0x000000ff
        sg = (((sp >> 8) & 0xff) * tg) ÷ 0x000000ff
        sb = ((sp & 0xff) * tb) ÷ 0x000000ff
        ea = (sa * ta) ÷ 0x000000ff
        ea == 0x00000000 && return nothing
        mp = (ea << 24) | (sr << 16) | (sg << 8) | sb
        @inbounds pixels[idx] = ea == 0x000000ff ? mp : blend_argb(pixels[idx], mp, ea)
    end
    return nothing
end

function rasterize!(fb::Framebuffer, r::Rect, tex::Texture2D,
                    u0::Float32, v0::Float32, u1::Float32, v1::Float32,
                    angle::Float32, tint::ColorRGBA)::Nothing
    tw = Int(tex.width)
    th = Int(tex.height)
    (r.w <= 0.0f0 || r.h <= 0.0f0 || tw <= 0 || th <= 0 || length(tex.pixels) < tw * th) && return nothing
    ta = color_a(tint)
    ta == 0x00000000 && return nothing
    c = fb.clip
    fb_w = Int(fb.width)
    pixels = fb.pixels
    tpix = tex.pixels
    no_tint = (tint.argb == 0xffffffff)
    tr = color_r(tint)
    tg = color_g(tint)
    tb = color_b(tint)
    du = u1 - u0
    dv = v1 - v0
    ftw = Float32(tw)
    fth = Float32(th)

    if angle == 0.0f0
        x0 = max(unsafe_trunc(Int32, floor(r.x)), c.x0)
        y0 = max(unsafe_trunc(Int32, floor(r.y)), c.y0)
        x1 = min(unsafe_trunc(Int32, ceil(r.x + r.w)), c.x1)
        y1 = min(unsafe_trunc(Int32, ceil(r.y + r.h)), c.y1)
        (x0 >= x1 || y0 >= y1) && return nothing
        inv_w = 1.0f0 / r.w
        inv_h = 1.0f0 / r.h
        @inbounds for y in Int(y0):(Int(y1) - 1)
            ty = (Float32(y) + 0.5f0 - r.y) * inv_h
            sy = clamp(unsafe_trunc(Int, floor((v0 + dv * ty) * fth)), 0, th - 1)
            src_row = sy * tw
            dst_row = y * fb_w
            for x in Int(x0):(Int(x1) - 1)
                tx = (Float32(x) + 0.5f0 - r.x) * inv_w
                sx = clamp(unsafe_trunc(Int, floor((u0 + du * tx) * ftw)), 0, tw - 1)
                _blend_texel!(pixels, dst_row + x + 1, tpix[src_row + sx + 1], no_tint, tr, tg, tb, ta)
            end
        end
        return nothing
    end

    hw = r.w * 0.5f0
    hh = r.h * 0.5f0
    cx = r.x + hw
    cy = r.y + hh
    cs = cos(angle)
    sn = sin(angle)
    rx = abs(cs) * hw + abs(sn) * hh
    ry = abs(sn) * hw + abs(cs) * hh
    x0 = max(unsafe_trunc(Int32, floor(cx - rx)), c.x0)
    y0 = max(unsafe_trunc(Int32, floor(cy - ry)), c.y0)
    x1 = min(unsafe_trunc(Int32, ceil(cx + rx)), c.x1)
    y1 = min(unsafe_trunc(Int32, ceil(cy + ry)), c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing
    inv_w = 1.0f0 / r.w
    inv_h = 1.0f0 / r.h
    @inbounds for y in Int(y0):(Int(y1) - 1)
        dy = (Float32(y) + 0.5f0) - cy
        dst_row = y * fb_w
        for x in Int(x0):(Int(x1) - 1)
            dx = (Float32(x) + 0.5f0) - cx
            lx = dx * cs + dy * sn
            ly = -dx * sn + dy * cs
            (abs(lx) > hw || abs(ly) > hh) && continue
            tx = (lx + hw) * inv_w
            ty = (ly + hh) * inv_h
            sx = clamp(unsafe_trunc(Int, floor((u0 + du * tx) * ftw)), 0, tw - 1)
            sy = clamp(unsafe_trunc(Int, floor((v0 + dv * ty) * fth)), 0, th - 1)
            _blend_texel!(pixels, dst_row + x + 1, tpix[sy * tw + sx + 1], no_tint, tr, tg, tb, ta)
        end
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Glassmorphism gradients (ADR-0015; unexported until PR 08)
# ---------------------------------------------------------------------------

@inline function _blend_grad_px!(pixels::Vector{UInt32}, row_off::Int, x::Int, y::Int,
                                 gp::_GradientParams, row_proj::Float32,
                                 dither::Bool, dist::Float32)::Nothing
    dist >= 0.5f0 && return nothing
    px = Float32(x) + 0.5f0
    t = clamp(((px - gp.cx) * gp.dx + row_proj) * gp.inv_span + 0.5f0, 0.0f0, 1.0f0)
    d = dither ? _glass_dither(x, y) : 0.0f0
    src, ga = _gradient_eval_argb(gp, t, d)
    ga == 0x00000000 && return nothing
    eff_a = dist <= -0.5f0 ? ga : cov_alpha(ga, 0.5f0 - dist)
    if eff_a > 0x00000000
        idx = row_off + x + 1
        @inbounds pixels[idx] = blend_argb(pixels[idx], src, eff_a)
    end
    return nothing
end

function _rasterize_gradient_fill!(fb::Framebuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                                   radius::Float32, c0::ColorRGBA, c1::ColorRGBA,
                                   angle_q8::UInt8, dither::Bool)::Nothing
    (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) ||
     w <= 0.0f0 || h <= 0.0f0 || !isfinite(x + w) || !isfinite(y + h)) && return nothing
    (color_a(c0) == 0x00000000 && color_a(c1) == 0x00000000) && return nothing

    rad = clamp(_glass_mag(radius), 0.0f0, min(w * 0.5f0, h * 0.5f0))
    gp = _gradient_params(x, y, w, h, c0, c1, angle_q8)
    c = fb.clip
    fb_w = Int(fb.width)
    pixels = fb.pixels

    if rad < 0.5f0
        x0 = _clamp_i32_floor(x + 0.5f0, c.x0, c.x1)
        y0 = _clamp_i32_floor(y + 0.5f0, c.y0, c.y1)
        x1 = _clamp_i32_floor(x + w + 0.5f0, x0, c.x1)
        y1 = _clamp_i32_floor(y + h + 0.5f0, y0, c.y1)
        (x0 >= x1 || y0 >= y1) && return nothing

        @inbounds for py_i in Int(y0):(Int(y1) - 1)
            row_off = py_i * fb_w
            row_proj = (Float32(py_i) + 0.5f0 - gp.cy) * gp.dy
            for px_i in Int(x0):(Int(x1) - 1)
                _blend_grad_px!(pixels, row_off, px_i, py_i, gp, row_proj, dither, -1.0f0)
            end
        end
        return nothing
    end

    x0 = _clamp_i32_floor(x - 1.0f0, c.x0, c.x1)
    y0 = _clamp_i32_floor(y - 1.0f0, c.y0, c.y1)
    x1 = _clamp_i32_ceil(x + w + 1.0f0, x0, c.x1)
    y1 = _clamp_i32_ceil(y + h + 1.0f0, y0, c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    cx = x + w * 0.5f0
    cy = y + h * 0.5f0
    bx = w * 0.5f0 - rad
    by = h * 0.5f0 - rad

    in_x0 = _clamp_i32_ceil(x + rad, x0, x1)
    in_x1 = _clamp_i32_floor(x + w - rad, in_x0, x1)
    flat_x0 = _clamp_i32_ceil(x + 1.0f0, x0, x1)
    flat_x1 = _clamp_i32_floor(x + w - 1.0f0, flat_x0, x1)

    @inbounds for py_i in Int(y0):(Int(y1) - 1)
        row_off = py_i * fb_w
        py = Float32(py_i) + 0.5f0
        dy = abs(py - cy) - by
        oy = max(dy, 0.0f0)
        oy2 = oy * oy
        row_proj = (py - gp.cy) * gp.dy
        if oy == 0.0f0
            for px_i in Int(x0):(Int(flat_x0) - 1)
                dx = abs(Float32(px_i) + 0.5f0 - cx) - bx
                _blend_grad_px!(pixels, row_off, px_i, py_i, gp, row_proj, dither, max(dx, dy) - rad)
            end
            for px_i in Int(flat_x0):(Int(flat_x1) - 1)
                _blend_grad_px!(pixels, row_off, px_i, py_i, gp, row_proj, dither, -1.0f0)
            end
            for px_i in Int(flat_x1):(Int(x1) - 1)
                dx = abs(Float32(px_i) + 0.5f0 - cx) - bx
                _blend_grad_px!(pixels, row_off, px_i, py_i, gp, row_proj, dither, max(dx, dy) - rad)
            end
        else
            for px_i in Int(x0):(Int(in_x0) - 1)
                dx = abs(Float32(px_i) + 0.5f0 - cx) - bx
                ox = max(dx, 0.0f0)
                dist = sqrt(ox * ox + oy2) + min(max(dx, dy), 0.0f0) - rad
                _blend_grad_px!(pixels, row_off, px_i, py_i, gp, row_proj, dither, dist)
            end
            d_mid = dy - rad
            if d_mid < 0.5f0
                for px_i in Int(in_x0):(Int(in_x1) - 1)
                    _blend_grad_px!(pixels, row_off, px_i, py_i, gp, row_proj, dither, d_mid)
                end
            end
            for px_i in Int(in_x1):(Int(x1) - 1)
                dx = abs(Float32(px_i) + 0.5f0 - cx) - bx
                ox = max(dx, 0.0f0)
                dist = sqrt(ox * ox + oy2) + min(max(dx, dy), 0.0f0) - rad
                _blend_grad_px!(pixels, row_off, px_i, py_i, gp, row_proj, dither, dist)
            end
        end
    end
    return nothing
end

function _rasterize_gradient_stroke!(fb::Framebuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                                     radius::Float32, width::Float32, c0::ColorRGBA, c1::ColorRGBA,
                                     angle_q8::UInt8, dither::Bool)::Nothing
    sw = _glass_mag(width)
    (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) ||
     w <= 0.0f0 || h <= 0.0f0 || !isfinite(x + w) || !isfinite(y + h) || sw <= 0.0f0) && return nothing
    (color_a(c0) == 0x00000000 && color_a(c1) == 0x00000000) && return nothing

    rad = clamp(_glass_mag(radius), 0.0f0, min(w * 0.5f0, h * 0.5f0))
    half_w = sw * 0.5f0
    pad = half_w + 1.0f0

    c = fb.clip
    x0 = _clamp_i32_floor(x - pad, c.x0, c.x1)
    y0 = _clamp_i32_floor(y - pad, c.y0, c.y1)
    x1 = _clamp_i32_ceil(x + w + pad, x0, c.x1)
    y1 = _clamp_i32_ceil(y + h + pad, y0, c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    gp = _gradient_params(x, y, w, h, c0, c1, angle_q8)
    cx = x + w * 0.5f0
    cy = y + h * 0.5f0
    bx = w * 0.5f0 - rad
    by = h * 0.5f0 - rad

    hole_x0 = _clamp_i32_ceil(x + pad + rad * 0.35f0, x0, x1)
    hole_x1 = _clamp_i32_floor(x + w - pad - rad * 0.35f0, hole_x0, x1)
    hole_y0 = _clamp_i32_ceil(y + pad + rad * 0.35f0, y0, y1)
    hole_y1 = _clamp_i32_floor(y + h - pad - rad * 0.35f0, hole_y0, y1)

    fb_w = Int(fb.width)
    pixels = fb.pixels

    @inbounds for py_i in Int(y0):(Int(y1) - 1)
        row_off = py_i * fb_w
        py = Float32(py_i) + 0.5f0
        dy = abs(py - cy) - by
        oy = max(dy, 0.0f0)
        oy2 = oy * oy
        row_proj = (py - gp.cy) * gp.dy
        in_hole_y = (py_i >= Int(hole_y0)) & (py_i < Int(hole_y1))
        px_i = Int(x0)
        x_end = Int(x1)
        while px_i < x_end
            if in_hole_y && px_i == Int(hole_x0) && hole_x0 < hole_x1
                px_i = Int(hole_x1)
                continue
            end
            dx = abs(Float32(px_i) + 0.5f0 - cx) - bx
            ox = max(dx, 0.0f0)
            sd = sqrt(ox * ox + oy2) + min(max(dx, dy), 0.0f0) - rad
            dist = abs(sd) - half_w
            _blend_grad_px!(pixels, row_off, px_i, py_i, gp, row_proj, dither, dist)
            px_i += 1
        end
    end
    return nothing
end

@inline function rasterize!(fb::Framebuffer, r::RoundedRect, s::GradientFill)::Nothing
    return _rasterize_gradient_fill!(fb, r.x, r.y, r.w, r.h, r.radius, s.start, s.stop,
                                     _pack_angle_q8(s.angle), s.dither)
end

@inline function rasterize!(fb::Framebuffer, r::RoundedRect, s::GradientStroke)::Nothing
    return _rasterize_gradient_stroke!(fb, r.x, r.y, r.w, r.h, r.radius, s.width,
                                       s.start, s.stop, _pack_angle_q8(s.angle), false)
end

# ---------------------------------------------------------------------------
# Glassmorphism analytic SDF shadows & glows (ADR-0015 D3/D7; unexported)
# ---------------------------------------------------------------------------

@inline function _shadow_knockout_hole(x::Float32, y::Float32, w::Float32, h::Float32, rc::Float32,
                                       x0::Int32, y0::Int32, x1::Int32, y1::Int32)::ClipRect
    inset = rc * 0.30f0 + 0.5f0
    hx0 = _clamp_i32_ceil_inf(x + inset, x0, x1)
    hy0 = _clamp_i32_ceil_inf(y + inset, y0, y1)
    hx1 = _clamp_i32_floor_inf(x + w - inset, hx0, x1)
    hy1 = _clamp_i32_floor_inf(y + h - inset, hy0, y1)
    return ClipRect(hx0, hy0, hx1, hy1)
end

function _rasterize_shadow!(fb::Framebuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                            radius::Float32, blur::Float32, spread::Float32,
                            dx::Float32, dy::Float32, color::ColorRGBA, knockout::Bool)::Nothing
    (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) ||
     w <= 0.0f0 || h <= 0.0f0 || !isfinite(x + w) || !isfinite(y + h)) && return nothing
    a = color_a(color)
    a == 0x00000000 && return nothing
    (!isfinite(dx) || !isfinite(dy)) && return nothing

    s = isfinite(spread) ? spread : 0.0f0
    r = _glass_mag(radius)
    b = _glass_mag(blur)

    chx = w * 0.5f0
    chy = h * 0.5f0
    ccx = x + chx
    ccy = y + chy
    scx = ccx + dx
    scy = ccy + dy
    shx = chx + s
    shy = chy + s
    (!isfinite(scx) || !isfinite(scy) || !isfinite(shx) || !isfinite(shy) ||
     shx <= 0.0f0 || shy <= 0.0f0) && return nothing

    rs = clamp(r + s, 0.0f0, min(shx, shy))
    rc = clamp(r, 0.0f0, min(chx, chy))
    sigma = max(b * 0.5f0, 1.0f-3)
    pad = 3.0f0 * sigma + 1.0f0

    c = fb.clip
    x0 = _clamp_i32_floor_inf(scx - shx - pad, c.x0, c.x1)
    y0 = _clamp_i32_floor_inf(scy - shy - pad, c.y0, c.y1)
    x1 = _clamp_i32_ceil_inf(scx + shx + pad, x0, c.x1)
    y1 = _clamp_i32_ceil_inf(scy + shy + pad, y0, c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    hole = knockout ? _shadow_knockout_hole(x, y, w, h, rc, x0, y0, x1, y1) : ClipRect(Int32(0), Int32(0), Int32(0), Int32(0))
    has_hole = knockout && hole.x0 < hole.x1 && hole.y0 < hole.y1

    fb_w = Int(fb.width)
    pixels = fb.pixels
    src = color.argb
    fa = Float32(a)

    # Use the reduced extents for strip bounds only. Pixel distances must
    # keep the Float32 operation order of _glass_rounded_box_sdf for dithering.
    s_bx = shx - rs
    s_by = shy - rs
    s_flat_x0 = _clamp_i32_ceil_inf(scx - s_bx, x0, x1)
    s_flat_x1 = _clamp_i32_floor_inf(scx + s_bx, s_flat_x0, x1)
    s_flat_y0 = _clamp_i32_ceil_inf(scy - s_by, y0, y1)
    s_flat_y1 = _clamp_i32_floor_inf(scy + s_by, s_flat_y0, y1)
    caster_y_lo = y - 0.5f0
    caster_y_hi = y + h + 0.5f0
    caster_x_lo = x - 0.5f0
    caster_x_hi = x + w + 0.5f0

    # Left/right vertical flat strips where qy_s <= 0, qx_s >= 0, and knock == 1.0f0:
    # d = qx_s - rs and fa * cov depend ONLY on px_i, so we compute _shadow_coverage
    # once per column per 32-row L2-friendly chunk instead of once per pixel.
    left_edge_x1 = _clamp_i32_floor_inf(scx - s_bx - 0.5f0, x0, x1)
    right_edge_x0 = _clamp_i32_ceil_inf(scx + s_bx + 0.5f0, left_edge_x1, x1)
    if knockout
        left_edge_x1 = min(left_edge_x1, _clamp_i32_floor_inf(x, x0, x1))
        right_edge_x0 = max(right_edge_x0, _clamp_i32_ceil_inf(x + w, left_edge_x1, x1))
    end
    if s_flat_y0 < s_flat_y1
        y_start = Int(s_flat_y0)
        y_stop = Int(s_flat_y1)
        @inbounds for yc0 in y_start:32:(y_stop - 1)
            yc1 = min(yc0 + 31, y_stop - 1)
            for px_i in Int(x0):(Int(left_edge_x1) - 1)
                px = Float32(px_i) + 0.5f0
                qx_s = abs(px - scx) - shx + rs
                fa_cov = fa * _shadow_coverage(qx_s - rs, sigma)
                if fa_cov > 0.0f0
                    px_u = px_i % UInt32
                    for py_i in yc0:yc1
                        h_d = _pcg_hash(px_u + _pcg_hash(py_i % UInt32))
                        dith = (Float32(h_d >> UInt32(9)) + 0.5f0) * (1.0f0 / 8388608.0f0) - 0.5f0
                        eff_a = _quant_u8(fa_cov + dith)
                        if eff_a > 0x00000000
                            idx = py_i * fb_w + px_i + 1
                            pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                        end
                    end
                end
            end
            for px_i in Int(right_edge_x0):(Int(x1) - 1)
                px = Float32(px_i) + 0.5f0
                qx_s = abs(px - scx) - shx + rs
                fa_cov = fa * _shadow_coverage(qx_s - rs, sigma)
                if fa_cov > 0.0f0
                    px_u = px_i % UInt32
                    for py_i in yc0:yc1
                        h_d = _pcg_hash(px_u + _pcg_hash(py_i % UInt32))
                        dith = (Float32(h_d >> UInt32(9)) + 0.5f0) * (1.0f0 / 8388608.0f0) - 0.5f0
                        eff_a = _quant_u8(fa_cov + dith)
                        if eff_a > 0x00000000
                            idx = py_i * fb_w + px_i + 1
                            pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                        end
                    end
                end
            end
        end
    end

    @inbounds for py_i in Int(y0):(Int(y1) - 1)
        row_off = py_i * fb_w + 1
        py = Float32(py_i) + 0.5f0
        py_hash = _pcg_hash(py_i % UInt32)
        qy_s = abs(py - scy) - shy + rs
        oy_s = max(qy_s, 0.0f0)
        oy_s2 = oy_s * oy_s
        no_knock_row = !knockout || (py <= caster_y_lo) || (py >= caster_y_hi)

        if no_knock_row && qy_s >= 0.0f0
            for px_i in Int(x0):(Int(s_flat_x0) - 1)
                px = Float32(px_i) + 0.5f0
                qx_s = abs(px - scx) - shx + rs
                ox_s = max(qx_s, 0.0f0)
                d = sqrt(ox_s * ox_s + oy_s2) - rs
                cov = _shadow_coverage(d, sigma)
                h_d = _pcg_hash((px_i % UInt32) + py_hash)
                dith = (Float32(h_d >> UInt32(9)) + 0.5f0) * (1.0f0 / 8388608.0f0) - 0.5f0
                eff_a = _quant_u8(fa * cov + dith)
                if eff_a > 0x00000000
                    idx = row_off + px_i
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
            if s_flat_x0 < s_flat_x1
                fa_cov = fa * _shadow_coverage(qy_s - rs, sigma)
                if fa_cov > 0.0f0
                    for px_i in Int(s_flat_x0):(Int(s_flat_x1) - 1)
                        h_d = _pcg_hash((px_i % UInt32) + py_hash)
                        dith = (Float32(h_d >> UInt32(9)) + 0.5f0) * (1.0f0 / 8388608.0f0) - 0.5f0
                        eff_a = _quant_u8(fa_cov + dith)
                        if eff_a > 0x00000000
                            idx = row_off + px_i
                            pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                        end
                    end
                end
            end
            for px_i in Int(s_flat_x1):(Int(x1) - 1)
                px = Float32(px_i) + 0.5f0
                qx_s = abs(px - scx) - shx + rs
                ox_s = max(qx_s, 0.0f0)
                d = sqrt(ox_s * ox_s + oy_s2) - rs
                cov = _shadow_coverage(d, sigma)
                h_d = _pcg_hash((px_i % UInt32) + py_hash)
                dith = (Float32(h_d >> UInt32(9)) + 0.5f0) * (1.0f0 / 8388608.0f0) - 0.5f0
                eff_a = _quant_u8(fa * cov + dith)
                if eff_a > 0x00000000
                    idx = row_off + px_i
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
        else
            in_hole_y = has_hole && py_i >= Int(hole.y0) && py_i < Int(hole.y1)
            qy_c = abs(py - ccy) - chy + rc
            oy_c = max(qy_c, 0.0f0)
            oy_c2 = oy_c * oy_c
            in_flat_y = (py_i >= Int(s_flat_y0)) && (py_i < Int(s_flat_y1))
            px_i = in_flat_y ? Int(left_edge_x1) : Int(x0)
            x_end = in_flat_y ? Int(right_edge_x0) : Int(x1)
            while px_i < x_end
                if in_hole_y && px_i == Int(hole.x0)
                    px_i = Int(hole.x1)
                    continue
                end
                px = Float32(px_i) + 0.5f0
                if no_knock_row || px <= caster_x_lo || px >= caster_x_hi
                    knock = 1.0f0
                else
                    qx_c = abs(px - ccx) - chx + rc
                    ox_c = max(qx_c, 0.0f0)
                    d_caster = (ox_c == 0.0f0 && oy_c == 0.0f0) ? (max(qx_c, qy_c) - rc) :
                               (sqrt(ox_c * ox_c + oy_c2) + min(max(qx_c, qy_c), 0.0f0) - rc)
                    knock = 1.0f0 - clamp(0.5f0 - d_caster, 0.0f0, 1.0f0)
                end
                if knock > 0.0f0
                    qx_s = abs(px - scx) - shx + rs
                    ox_s = max(qx_s, 0.0f0)
                    d = (ox_s == 0.0f0 && oy_s == 0.0f0) ? (max(qx_s, qy_s) - rs) :
                        (sqrt(ox_s * ox_s + oy_s2) + min(max(qx_s, qy_s), 0.0f0) - rs)
                    cov = _shadow_coverage(d, sigma)
                    h_d = _pcg_hash((px_i % UInt32) + py_hash)
                    dith = (Float32(h_d >> UInt32(9)) + 0.5f0) * (1.0f0 / 8388608.0f0) - 0.5f0
                    eff_a = _quant_u8(fa * cov * knock + dith)
                    if eff_a > 0x00000000
                        idx = row_off + px_i
                        pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                    end
                end
                px_i += 1
            end
        end
    end
    return nothing
end

@inline function rasterize!(fb::Framebuffer, sh::DropShadow, s::Fill)::Nothing
    return _rasterize_shadow!(fb, sh.x, sh.y, sh.w, sh.h, _glass_mag(sh.radius),
                              _glass_mag(sh.blur), isfinite(sh.spread) ? sh.spread : 0.0f0,
                              _unpack_i8_px(_pack_i8_px(sh.dx)), _unpack_i8_px(_pack_i8_px(sh.dy)),
                              s.color, sh.knockout)
end

@inline function rasterize!(fb::Framebuffer, g::GlowRect, s::Fill)::Nothing
    return _rasterize_shadow!(fb, g.x, g.y, g.w, g.h, _glass_mag(g.radius),
                              _glass_mag(g.blur), isfinite(g.spread) ? g.spread : 0.0f0,
                              0.0f0, 0.0f0, s.color, g.knockout)
end

function _rasterize_backdrop_fallback!(fb::Framebuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                                       radius::Float32, tint::ColorRGBA, fallback_alpha::UInt8)::Nothing
    fallback_alpha == 0x00 && return nothing
    (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) ||
     w <= 0.0f0 || h <= 0.0f0 || !isfinite(x + w) || !isfinite(y + h)) && return nothing

    a = UInt32(fallback_alpha)
    src = (tint.argb & 0x00ffffff) | (a << 24)
    rad = clamp(_glass_mag(radius), 0.0f0, min(w * 0.5f0, h * 0.5f0))
    c = fb.clip
    fb_w = Int(fb.width)
    pixels = fb.pixels

    if rad < 0.5f0
        x0 = _clamp_i32_floor(x + 0.5f0, c.x0, c.x1)
        y0 = _clamp_i32_floor(y + 0.5f0, c.y0, c.y1)
        x1 = _clamp_i32_floor(x + w + 0.5f0, x0, c.x1)
        y1 = _clamp_i32_floor(y + h + 0.5f0, y0, c.y1)
        (x0 >= x1 || y0 >= y1) && return nothing
        @inbounds for py_i in Int(y0):(Int(y1) - 1)
            fill_span!(pixels, py_i * fb_w, x0, x1, src, a)
        end
        return nothing
    end

    x0 = _clamp_i32_floor(x - 1.0f0, c.x0, c.x1)
    y0 = _clamp_i32_floor(y - 1.0f0, c.y0, c.y1)
    x1 = _clamp_i32_ceil(x + w + 1.0f0, x0, c.x1)
    y1 = _clamp_i32_ceil(y + h + 1.0f0, y0, c.y1)
    (x0 >= x1 || y0 >= y1) && return nothing

    cx = x + w * 0.5f0
    cy = y + h * 0.5f0
    bx = w * 0.5f0 - rad
    by = h * 0.5f0 - rad

    in_x0 = _clamp_i32_ceil(x + rad, x0, x1)
    in_x1 = _clamp_i32_floor(x + w - rad, in_x0, x1)
    in_y0 = _clamp_i32_ceil(y + rad, y0, y1)
    in_y1 = _clamp_i32_floor(y + h - rad, in_y0, y1)
    flat_x0 = _clamp_i32_ceil(x + 1.0f0, x0, x1)
    flat_x1 = _clamp_i32_floor(x + w - 1.0f0, flat_x0, x1)

    @inbounds for py_i in Int(y0):(Int(y1) - 1)
        row_off = py_i * fb_w
        py = Float32(py_i) + 0.5f0
        dy = abs(py - cy) - by
        if py_i >= Int(in_y0) && py_i < Int(in_y1)
            for px_i in Int(x0):(Int(flat_x0) - 1)
                px = Float32(px_i) + 0.5f0
                dx = abs(px - cx) - bx
                dist = max(dx, dy) - rad
                if dist < 0.5f0
                    eff_a = cov_alpha(a, 0.5f0 - dist)
                    idx = row_off + px_i + 1
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
            fill_span!(pixels, row_off, flat_x0, flat_x1, src, a)
            for px_i in Int(flat_x1):(Int(x1) - 1)
                px = Float32(px_i) + 0.5f0
                dx = abs(px - cx) - bx
                dist = max(dx, dy) - rad
                if dist < 0.5f0
                    eff_a = cov_alpha(a, 0.5f0 - dist)
                    idx = row_off + px_i + 1
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
        else
            oy = max(dy, 0.0f0)
            oy2 = oy * oy
            for px_i in Int(x0):(Int(in_x0) - 1)
                px = Float32(px_i) + 0.5f0
                dx = abs(px - cx) - bx
                ox = max(dx, 0.0f0)
                dist = sqrt(ox * ox + oy2) + min(max(dx, dy), 0.0f0) - rad
                if dist < 0.5f0
                    eff_a = cov_alpha(a, 0.5f0 - dist)
                    idx = row_off + px_i + 1
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
            if dy - rad <= -0.5f0
                fill_span!(pixels, row_off, in_x0, in_x1, src, a)
            elseif dy - rad < 0.5f0
                eff_a = cov_alpha(a, 0.5f0 - (dy - rad))
                fill_span!(pixels, row_off, in_x0, in_x1, src, eff_a)
            end
            for px_i in Int(in_x1):(Int(x1) - 1)
                px = Float32(px_i) + 0.5f0
                dx = abs(px - cx) - bx
                ox = max(dx, 0.0f0)
                dist = sqrt(ox * ox + oy2) + min(max(dx, dy), 0.0f0) - rad
                if dist < 0.5f0
                    eff_a = cov_alpha(a, 0.5f0 - dist)
                    idx = row_off + px_i + 1
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
        end
    end
    return nothing
end

@inline function rasterize!(fb::Framebuffer, b::BackdropBlur, s::Fill)::Nothing
    return _rasterize_backdrop_fallback!(fb, b.x, b.y, b.w, b.h, _glass_mag(b.radius), s.color, b.fallback_alpha)
end

const _EMPTY_TEXTURES = Texture2D[]

@inline function _dispatch_cmd!(fb::Framebuffer, cmd::DrawCommand, atlas::SDFFontAtlas,
                                textures::Vector{Texture2D} = _EMPTY_TEXTURES,
                                tex_count::Int32 = Int32(0),
                                allow_page::Bool = true)::Nothing
    k = cmd.kind
    if k == CMD_FILL_RECT
        rasterize!(fb, Rect(cmd.p0, cmd.p1, cmd.p2, cmd.p3), Fill(cmd.color))
    elseif k == CMD_STROKE_RECT
        rasterize!(fb, Rect(cmd.p0, cmd.p1, cmd.p2, cmd.p3), Stroke(cmd.color, cmd.aux))
    elseif k == CMD_FILL_ROUNDED_RECT
        rasterize!(fb, RoundedRect(cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.aux), Fill(cmd.color))
    elseif k == CMD_STROKE_ROUNDED_RECT
        rasterize!(fb, RoundedRect(cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.p4), Stroke(cmd.color, cmd.aux))
    elseif k == CMD_FILL_CIRCLE
        rasterize!(fb, Circle(cmd.p0, cmd.p1, cmd.p2), Fill(cmd.color))
    elseif k == CMD_STROKE_CIRCLE
        rasterize!(fb, Circle(cmd.p0, cmd.p1, cmd.p2), Stroke(cmd.color, cmd.aux))
    elseif k == CMD_STROKE_LINE
        rasterize!(fb, Line(Vec2(cmd.p0, cmd.p1), Vec2(cmd.p2, cmd.p3)), Stroke(cmd.color, cmd.aux))
    elseif k == CMD_FILL_TRIANGLE
        rasterize!(fb, Triangle(Vec2(cmd.p0, cmd.p1), Vec2(cmd.p2, cmd.p3), Vec2(cmd.p4, cmd.p5)), Fill(cmd.color))
    elseif k == CMD_STROKE_TRIANGLE
        rasterize!(fb, Triangle(Vec2(cmd.p0, cmd.p1), Vec2(cmd.p2, cmd.p3), Vec2(cmd.p4, cmd.p5)), Stroke(cmd.color, cmd.aux))
    elseif k == CMD_GLYPH
        rasterize!(fb, Glyph(cmd.p0, cmd.p1, cmd.aux, cmd.extra), Fill(cmd.color))
    elseif k == CMD_SDF_GLYPH
        _rasterize_sdf_glyph!(fb, SDFGlyph(cmd.p0, cmd.p1, cmd.aux, cmd.extra, cmd._pad1), Fill(cmd.color), atlas, allow_page)
    elseif k == CMD_IMAGE_QUAD
        slot = Int(cmd.extra) | (Int(cmd._pad1) << 8)
        if slot >= 1 && slot <= Int(tex_count)
            rasterize!(fb, Rect(cmd.p0, cmd.p1, cmd.p2, cmd.p3), @inbounds(textures[slot]), cmd.color)
        end
    elseif k == CMD_SPRITE_QUAD
        slot = Int(cmd.extra) | (Int(cmd._pad1) << 8)
        if slot >= 1 && slot <= Int(tex_count)
            u0, v0 = _unpack_uv_pair(cmd.p4)
            u1, v1 = _unpack_uv_pair(cmd.p5)
            rasterize!(fb, Rect(cmd.p0, cmd.p1, cmd.p2, cmd.p3), @inbounds(textures[slot]),
                       u0, v0, u1, v1, cmd.aux, cmd.color)
        end
    elseif k == CMD_SET_CLIP
        set_clip!(fb, cmd.p0, cmd.p1, cmd.p2, cmd.p3)
    elseif k == CMD_SET_ROUNDED_CLIP
        fb.clip = _intersect_clip(fb.clip, _rounded_clip_bbox(cmd.p0, cmd.p1, cmd.p2, cmd.p3, fb.width, fb.height))
    elseif k == CMD_RESET_CLIP
        reset_clip!(fb)
    elseif k == CMD_FILL_GRADIENT_RECT
        _rasterize_gradient_fill!(fb, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.p4,
                                  cmd.color, _f32_to_color(cmd.p5), cmd.extra,
                                  (cmd._pad1 & GLASS_FLAG_DITHER) != 0x00)
    elseif k == CMD_STROKE_GRADIENT_ROUNDED_RECT
        _rasterize_gradient_stroke!(fb, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.p4, cmd.aux,
                                    cmd.color, _f32_to_color(cmd.p5), cmd.extra,
                                    (cmd._pad1 & GLASS_FLAG_DITHER) != 0x00)
    elseif k == CMD_DROP_SHADOW
        _rasterize_shadow!(fb, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.aux, cmd.p4, cmd.p5,
                           _unpack_i8_px(cmd._pad1), _unpack_i8_px(cmd._pad2),
                           cmd.color, (cmd.extra & GLASS_FLAG_KNOCKOUT) != 0x00)
    elseif k == CMD_GLOW_RECT
        _rasterize_shadow!(fb, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.aux, cmd.p4, cmd.p5,
                           0.0f0, 0.0f0,
                           cmd.color, (cmd.extra & GLASS_FLAG_KNOCKOUT) != 0x00)
    elseif k == CMD_BLUR_BACKDROP
        _rasterize_backdrop_fallback!(fb, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.aux, cmd.color, cmd._pad2)
    end
    return nothing
end

@inline function _cpu_valid_scale(s::Float32)::Float32
    return (isfinite(s) && s > 0.0f0) ? s : 1.0f0
end

@inline function _scale_cmd(cmd::DrawCommand, sx::Float32, sy::Float32)::DrawCommand
    k = cmd.kind
    s = 0.5f0 * (sx + sy)
    if k == CMD_FILL_RECT || k == CMD_IMAGE_QUAD || k == CMD_SPRITE_QUAD || k == CMD_SET_CLIP
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4, cmd.p5, cmd.aux, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_STROKE_RECT || k == CMD_FILL_ROUNDED_RECT || k == CMD_BLUR_BACKDROP
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4, cmd.p5, cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_STROKE_ROUNDED_RECT
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * s, cmd.p5, cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_SET_ROUNDED_CLIP
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * s, cmd.p5, cmd.aux, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_FILL_CIRCLE
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * s, cmd.p3,
                           cmd.p4, cmd.p5, cmd.aux, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_STROKE_CIRCLE
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * s, cmd.p3,
                           cmd.p4, cmd.p5, cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_STROKE_LINE
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4, cmd.p5, cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_FILL_TRIANGLE
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * sx, cmd.p5 * sy, cmd.aux, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_STROKE_TRIANGLE
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * sx, cmd.p5 * sy, cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_GLYPH || k == CMD_SDF_GLYPH
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2, cmd.p3,
                           cmd.p4, cmd.p5, cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_FILL_GRADIENT_RECT
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * s, cmd.p5, cmd.aux, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_STROKE_GRADIENT_ROUNDED_RECT
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * s, cmd.p5, cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_DROP_SHADOW || k == CMD_GLOW_RECT
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * s, cmd.p5 * s, cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_SCROLL_HINT
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * sx, cmd.p5 * sy, cmd.aux, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    else
        return cmd
    end
end

@inline function _dispatch_cmd_scaled!(fb::Framebuffer, cmd::DrawCommand, atlas::SDFFontAtlas,
                                       textures::Vector{Texture2D}, tex_count::Int32,
                                       sx::Float32, sy::Float32,
                                       allow_page::Bool = true)::Nothing
    if cmd.kind == CMD_DROP_SHADOW
        s = 0.5f0 * (sx + sy)
        _rasterize_shadow!(fb, cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.aux * s, cmd.p4 * s, cmd.p5 * s,
                           _unpack_i8_px(cmd._pad1) * sx, _unpack_i8_px(cmd._pad2) * sy,
                           cmd.color, (cmd.extra & GLASS_FLAG_KNOCKOUT) != 0x00)
        return nothing
    end
    return _dispatch_cmd!(fb, _scale_cmd(cmd, sx, sy), atlas, textures, tex_count, allow_page)
end

"""
    execute!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas)
    execute!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas, scale_x::Float32, scale_y::Float32)
    execute!(fb::Framebuffer, list::DrawList)
    execute!(gl::GLBackend, list::DrawList, clear_color::ColorRGBA = rgba(11, 17, 32))

Execute all commands in `list` on the CPU [`Framebuffer`](@ref) or OpenGL 3.3 [`GLBackend`](@ref)
(`0 B/frame` steady-state allocation). See also [`execute_tiled!`](@ref).
The 5-argument CPU overload scales logical `DrawList` coordinates by `(scale_x, scale_y)` into
physical framebuffer pixels (with `1.0f0` fast-pathing byte-identically to the 3-argument method).

On CPU and Tiled CPU, `CMD_SET_ROUNDED_CLIP` applies bounding-box scissor clipping only
(corners are not masked, deliberately deterministic per ADR-0015 D5/D7). Nesting: the
innermost rounded clip wins and is intersected with the active rect scissor (`CMD_SET_CLIP`),
not with an outer rounded clip; `CMD_RESET_CLIP` clears both clips.
"""
function execute!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas)::Nothing
    n = Int(list.count)
    cmds = list.commands
    texs = list.textures
    tc = list.tex_count
    full_clip = ClipRect(Int32(0), Int32(0), fb.width, fb.height)
    rect_clip = fb.clip
    rclip = full_clip
    has_rclip = false
    @inbounds for i in 1:n
        cmd = cmds[i]
        k = cmd.kind
        if k == CMD_SET_CLIP
            x0 = clamp(unsafe_trunc(Int32, floor(cmd.p0)), Int32(0), fb.width)
            y0 = clamp(unsafe_trunc(Int32, floor(cmd.p1)), Int32(0), fb.height)
            x1 = clamp(unsafe_trunc(Int32, ceil(cmd.p0 + cmd.p2)), x0, fb.width)
            y1 = clamp(unsafe_trunc(Int32, ceil(cmd.p1 + cmd.p3)), y0, fb.height)
            rect_clip = ClipRect(x0, y0, x1, y1)
            fb.clip = has_rclip ? _intersect_clip(rect_clip, rclip) : rect_clip
        elseif k == CMD_SET_ROUNDED_CLIP
            rclip = _rounded_clip_bbox(cmd.p0, cmd.p1, cmd.p2, cmd.p3, fb.width, fb.height)
            has_rclip = true
            fb.clip = _intersect_clip(rect_clip, rclip)
        elseif k == CMD_RESET_CLIP
            rect_clip = full_clip
            rclip = full_clip
            has_rclip = false
            fb.clip = full_clip
        else
            _dispatch_cmd!(fb, cmd, atlas, texs, tc)
        end
    end
    return nothing
end

function execute!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas,
                  scale_x::Float32, scale_y::Float32)::Nothing
    sx = _cpu_valid_scale(scale_x)
    sy = _cpu_valid_scale(scale_y)
    if sx == 1.0f0 && sy == 1.0f0
        return execute!(fb, list, atlas)
    end
    n = Int(list.count)
    cmds = list.commands
    texs = list.textures
    tc = list.tex_count
    full_clip = ClipRect(Int32(0), Int32(0), fb.width, fb.height)
    rect_clip = fb.clip
    rclip = full_clip
    has_rclip = false
    @inbounds for i in 1:n
        cmd = cmds[i]
        k = cmd.kind
        if k == CMD_SET_CLIP
            cx = cmd.p0 * sx
            cy = cmd.p1 * sy
            cw = cmd.p2 * sx
            ch = cmd.p3 * sy
            x0 = clamp(unsafe_trunc(Int32, floor(cx)), Int32(0), fb.width)
            y0 = clamp(unsafe_trunc(Int32, floor(cy)), Int32(0), fb.height)
            x1 = clamp(unsafe_trunc(Int32, ceil(cx + cw)), x0, fb.width)
            y1 = clamp(unsafe_trunc(Int32, ceil(cy + ch)), y0, fb.height)
            rect_clip = ClipRect(x0, y0, x1, y1)
            fb.clip = has_rclip ? _intersect_clip(rect_clip, rclip) : rect_clip
        elseif k == CMD_SET_ROUNDED_CLIP
            rclip = _rounded_clip_bbox(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy, fb.width, fb.height)
            has_rclip = true
            fb.clip = _intersect_clip(rect_clip, rclip)
        elseif k == CMD_RESET_CLIP
            rect_clip = full_clip
            rclip = full_clip
            has_rclip = false
            fb.clip = full_clip
        else
            _dispatch_cmd_scaled!(fb, cmd, atlas, texs, tc, sx, sy)
        end
    end
    return nothing
end

const _EMPTY_ATLAS = empty_sdf_atlas()

function execute!(fb::Framebuffer, list::DrawList)::Nothing
    execute!(fb, list, _EMPTY_ATLAS)
    return nothing
end

# ---------------------------------------------------------------------------
# Headless PPM Image Export (for visual verification without SDL)
# ---------------------------------------------------------------------------

"""
    write_ppm(path::String, fb::Framebuffer)

Write `fb` to a binary `P6` PPM image file at `path` (useful for headless visual inspection).
"""
function write_ppm(path::String, fb::Framebuffer)::Nothing
    w = Int(fb.width)
    h = Int(fb.height)
    rgb = Vector{UInt8}(undef, w * h * 3)
    pixels = fb.pixels
    @inbounds for i in 1:(w * h)
        px = pixels[i]
        o = (i - 1) * 3
        rgb[o + 1] = UInt8((px >> 16) & 0xff)
        rgb[o + 2] = UInt8((px >> 8) & 0xff)
        rgb[o + 3] = UInt8(px & 0xff)
    end
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), path, "wb")
    fp == C_NULL && error("Failed to open PPM output path")
    try
        @ccall fprintf(fp::Ptr{Cvoid}, "P6\n%d %d\n255\n"::Cstring; Cint(w)::Cint, Cint(h)::Cint)::Cint
        GC.@preserve rgb begin
            ccall(:fwrite, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                  pointer(rgb), Csize_t(1), Csize_t(length(rgb)), fp)
        end
    finally
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    end
    return nothing
end
