# CSS pixels in, physical framebuffer out. Layout and hit testing stay in
# logical units. The draw list is scaled into framebuffer pixels because
# Strata's execute! scale is not on the layer-cache path. Resize runs
# outside the frame: it reallocates the framebuffer and drops the cache.

import Strata: CMD_FILL_RECT, CMD_STROKE_RECT, CMD_FILL_ROUNDED_RECT, CMD_STROKE_ROUNDED_RECT,
               CMD_FILL_CIRCLE, CMD_STROKE_CIRCLE, CMD_STROKE_LINE,
               CMD_FILL_TRIANGLE, CMD_STROKE_TRIANGLE, CMD_GLYPH, CMD_SDF_GLYPH,
               CMD_SET_CLIP, CMD_IMAGE_QUAD, CMD_SPRITE_QUAD,
               CMD_FILL_GRADIENT_RECT, CMD_STROKE_GRADIENT_ROUNDED_RECT,
               CMD_DROP_SHADOW, CMD_GLOW_RECT, CMD_BLUR_BACKDROP,
               CMD_SET_ROUNDED_CLIP, CMD_SCROLL_HINT

const _DPR_MAX = 4.0f0
const _EDGE_MAX = Int32(8192)

@inline function _css_ok(v::Int32)::Bool
    return v > Int32(0) && v <= _EDGE_MAX
end

@inline function _dpr_use(dpr::Float32)::Float32
    (isfinite(dpr) && dpr > 0.0f0) || return 0.0f0
    return dpr > _DPR_MAX ? _DPR_MAX : dpr
end

@inline function _phys_edge(css::Int32, dpr::Float32)::Int32
    p = round(Int, Float32(css) * dpr)
    p < 1 && return Int32(0)
    p > Int(_EDGE_MAX) && return _EDGE_MAX
    return Int32(p)
end

@inline function _pack_phys(w::Int32, h::Int32)::Int32
    return Int32((UInt32(w) << 16) | UInt32(h))
end

@inline function _i8(b::UInt8)::Int
    v = Int(b)
    return v >= 128 ? v - 256 : v
end

@inline function _u8_scaled(b::UInt8, s::Float32)::UInt8
    v = round(Int, Float32(_i8(b)) * s)
    v > 127 && (v = 127)
    v < -128 && (v = -128)
    return v < 0 ? UInt8(v + 256) : UInt8(v)
end

# Spatial fields follow the draw-command map. Color bits, UVs, angles,
# grain, and saturation stay put. Shadow offsets are Int8 device pixels.
function _scale_cmd(cmd::DrawCommand, sx::Float32, sy::Float32)::DrawCommand
    k = cmd.kind
    s = 0.5f0 * (sx + sy)
    if k == CMD_FILL_RECT || k == CMD_IMAGE_QUAD || k == CMD_SPRITE_QUAD || k == CMD_SET_CLIP
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4, cmd.p5, cmd.aux, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_STROKE_RECT || k == CMD_FILL_ROUNDED_RECT
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4, cmd.p5, cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_STROKE_ROUNDED_RECT || k == CMD_SET_ROUNDED_CLIP
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * s, cmd.p5, cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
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
    elseif k == CMD_BLUR_BACKDROP
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * s, cmd.p5, cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_DROP_SHADOW
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * s, cmd.p5 * s, cmd.aux * s, cmd.color, k, cmd.extra,
                           _u8_scaled(cmd._pad1, sx), _u8_scaled(cmd._pad2, sy))
    elseif k == CMD_GLOW_RECT
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * s, cmd.p5 * s, cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    elseif k == CMD_SCROLL_HINT
        return DrawCommand(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy,
                           cmd.p4 * sx, cmd.p5 * sy, cmd.aux, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
    else
        return cmd
    end
end

function _scale_list!(list::DrawList, sx::Float32, sy::Float32)::Nothing
    (sx == 1.0f0 && sy == 1.0f0) && return nothing
    n = Int(list.count)
    cmds = list.commands
    @inbounds for i in 1:n
        cmds[i] = _scale_cmd(cmds[i], sx, sy)
    end
    return nothing
end

@inline function _lx(sx::Float32, x::Float32)::Float32
    return sx > 0.0f0 ? x / sx : x
end

@inline function _ly(sy::Float32, y::Float32)::Float32
    return sy > 0.0f0 ? y / sy : y
end

function _resize_state!(st, css_w::Int32, css_h::Int32, dpr::Float32, cmd_cap::Int)::Int32
    (_css_ok(css_w) && _css_ok(css_h)) || return Int32(0)
    use = _dpr_use(dpr)
    use == 0.0f0 && return Int32(0)
    pw = _phys_edge(css_w, use)
    ph = _phys_edge(css_h, use)
    (pw > Int32(0) && ph > Int32(0)) || return Int32(0)
    if st.css_w == css_w && st.css_h == css_h && st.fb.width == pw && st.fb.height == ph
        return _pack_phys(pw, ph)
    end
    st.css_w = css_w
    st.css_h = css_h
    st.sx = Float32(pw) / Float32(css_w)
    st.sy = Float32(ph) / Float32(css_h)
    st.fb = Framebuffer(Int(pw), Int(ph))
    st.cache = LayerCache(Int(pw), Int(ph); cmd_cap = cmd_cap)
    st.present_synced = false
    st.last_mode = MODE_FULL
    st.changed = true
    n = Int(pw) * Int(ph)
    WasmTarget.linear_mem_ensure!(Int32(n * 4 + 4 + 24 * 16))
    return _pack_phys(pw, ph)
end

function ev_resize(st::EVState, css_w::Int32, css_h::Int32, dpr::Float32)::Int32
    pw0 = Int32(st.fb.width)
    ph0 = Int32(st.fb.height)
    packed = _resize_state!(st, css_w, css_h, dpr, EV_LIST_CAP)
    if packed != Int32(0) && (Int32(st.fb.width) != pw0 || Int32(st.fb.height) != ph0)
        st.gl_latched = false
    end
    return packed
end
