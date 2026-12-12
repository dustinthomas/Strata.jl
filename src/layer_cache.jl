# CPU Raster Layer Cache (ADR-0017, ADR-0018, tracking issues #79, #80).
#
# Accelerates repeated CPU software rasterization (`execute_cached!`) via a 5-mode
# hierarchy: UNCHANGED -> SCROLL_BLIT -> DIRTY -> PREFIX -> FULL, with zero
# steady-state allocations (`0 B/frame`), zero dynamic dispatch, and bit-exact
# parity with `execute!`.

const _LAYER_CACHE_MERGE_GAP = Int32(16)
const _LAYER_CACHE_MAX_DIRTY = Int32(24)
const _EMPTY_CLIP = ClipRect(Int32(0), Int32(0), Int32(0), Int32(0))
const _EMPTY_LAYER_FB = UInt32[]
const _EMPTY_LAYER_ATLAS = UInt8[]

"""
    LayerCacheStats

Immutable `isbits` statistics snapshot returned by [`layer_cache_stats`](@ref) (`0 B` allocation).

# Fields
- `total_frames::UInt64`: total calls to [`execute_cached!`](@ref) since creation or [`reset!`](@ref).
- `unchanged_frames::UInt64`: frames short-circuited with zero rasterization work.
- `scroll_blit_frames::UInt64`: frames accelerated via scroll-region pixel blit + strip repaint.
- `dirty_frames::UInt64`: frames replayed only inside merged dirty rectangles.
- `prefix_frames::UInt64`: frames restored from the cached static-backdrop prefix snapshot.
- `full_frames::UInt64`: frames executed as a full raster pass.
- `last_dirty_rects::Int32`: number of dirty rectangles replayed on the most recent frame (`0` for non-dirty modes).
- `prefix_len::Int32`: command index where the cached prefix snapshot ends (`0` if none).
"""
struct LayerCacheStats
    total_frames::UInt64
    unchanged_frames::UInt64
    scroll_blit_frames::UInt64
    dirty_frames::UInt64
    prefix_frames::UInt64
    full_frames::UInt64
    last_dirty_rects::Int32
    prefix_len::Int32
end

"""
    LayerCache(; width = 0, height = 0, cmd_cap = 4096, backdrop_cmds = 0)
    LayerCache(width::Int, height::Int; cmd_cap = 4096, backdrop_cmds = 0)
    LayerCache(fb::Framebuffer; cmd_cap = 4096, backdrop_cmds = 0)

Preallocated CPU raster layer cache for [`execute_cached!`](@ref) (`0 B/frame` steady-state).

Retains the previous frame's [`DrawCommand`](@ref) stream, texture versions, font-atlas
state, and an optional static-backdrop pixel snapshot so subsequent frames can short-circuit
unchanged frames, replay only merged dirty rectangles (`16 px` merge gap, capped at `24`
rects then unioned), or restore from the prefix snapshot before falling back to a full pass.

Call `reset!(cache)` to invalidate cached pixels and zero all [`LayerCacheStats`](@ref) counters
while retaining preallocated buffer capacities (`0 B` allocation).
"""
mutable struct LayerCache
    prev_cmds::Vector{DrawCommand}
    prev_count::Int32
    prev_tex_objs::Vector{Texture2D}
    prev_tex_vers::Vector{UInt64}
    prev_tex_w::Vector{Int32}
    prev_tex_h::Vector{Int32}
    prev_tex_count::Int32
    tex_changed::Vector{Bool}

    last_fb_pixels::Vector{UInt32}
    fb_width::Int32
    fb_height::Int32
    last_use_clear::Bool
    last_clear_argb::UInt32

    atlas_pixels::Vector{UInt8}
    atlas_width::Int32
    atlas_height::Int32
    atlas_base_px::Float32
    atlas_spread_px::Float32
    atlas_loaded::Bool
    atlas_mono_loaded::Bool
    atlas_bold_loaded::Bool
    atlas_dirty_version::UInt32

    prefix_pixels::Vector{UInt32}
    prefix_len::Int32
    prefix_valid::Bool
    prefix_rect_clip::ClipRect
    prefix_rclip::ClipRect
    prefix_has_rclip::Bool
    backdrop_cmds::Int32

    dirty_rects::Vector{ClipRect}
    cmd_bounds::Vector{ClipRect}
    cmd_has_bounds::Vector{Bool}

    valid::Bool
    total_frames::UInt64
    unchanged_frames::UInt64
    scroll_blit_frames::UInt64
    dirty_frames::UInt64
    prefix_frames::UInt64
    full_frames::UInt64
    last_dirty_rects::Int32
end

function LayerCache(; width::Int = 0, height::Int = 0, cmd_cap::Int = 4096, backdrop_cmds::Int = 0)
    w = max(width, 0)
    h = max(height, 0)
    cap = max(cmd_cap, 16)
    bd = Int32(max(backdrop_cmds, 0))
    npix = w * h
    prefix_pix = npix > 0 ? Vector{UInt32}(undef, npix) : UInt32[]
    dirty = Vector{ClipRect}(undef, Int(_LAYER_CACHE_MAX_DIRTY))
    fill!(dirty, _EMPTY_CLIP)
    return LayerCache(
        Vector{DrawCommand}(undef, cap), Int32(0),
        Texture2D[], UInt64[], Int32[], Int32[], Int32(0), Bool[],
        _EMPTY_LAYER_FB, Int32(w), Int32(h), false, UInt32(0),
        _EMPTY_LAYER_ATLAS, Int32(0), Int32(0), 0.0f0, 0.0f0, false, false, false, UInt32(0),
        prefix_pix, Int32(0), false, _EMPTY_CLIP, _EMPTY_CLIP, false, bd,
        dirty, Vector{ClipRect}(undef, cap), falses(cap),
        false, UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0), Int32(0),
    )
end

LayerCache(width::Int, height::Int; cmd_cap::Int = 4096, backdrop_cmds::Int = 0) =
    LayerCache(; width = width, height = height, cmd_cap = cmd_cap, backdrop_cmds = backdrop_cmds)

LayerCache(fb::Framebuffer; cmd_cap::Int = 4096, backdrop_cmds::Int = 0) =
    LayerCache(; width = Int(fb.width), height = Int(fb.height), cmd_cap = cmd_cap, backdrop_cmds = backdrop_cmds)

"""
    layer_cache_stats(cache::LayerCache) -> LayerCacheStats

Return the current [`LayerCacheStats`](@ref) snapshot for `cache` (`0 B` allocation).
"""
@inline function layer_cache_stats(cache::LayerCache)::LayerCacheStats
    return LayerCacheStats(
        cache.total_frames,
        cache.unchanged_frames,
        cache.scroll_blit_frames,
        cache.dirty_frames,
        cache.prefix_frames,
        cache.full_frames,
        cache.last_dirty_rects,
        cache.prefix_len,
    )
end

function reset!(cache::LayerCache)::Nothing
    cache.valid = false
    cache.prefix_valid = false
    cache.prefix_len = Int32(0)
    cache.prev_count = Int32(0)
    cache.prev_tex_count = Int32(0)
    cache.last_fb_pixels = _EMPTY_LAYER_FB
    cache.atlas_pixels = _EMPTY_LAYER_ATLAS
    cache.last_use_clear = false
    cache.last_clear_argb = UInt32(0)
    cache.total_frames = UInt64(0)
    cache.unchanged_frames = UInt64(0)
    cache.scroll_blit_frames = UInt64(0)
    cache.dirty_frames = UInt64(0)
    cache.prefix_frames = UInt64(0)
    cache.full_frames = UInt64(0)
    cache.last_dirty_rects = Int32(0)
    return nothing
end

# ---------------------------------------------------------------------------
# Downstream override seams (pixel bulk ops & rect ops)
# ---------------------------------------------------------------------------

@inline function _layer_copy_full!(dst::Vector{UInt32}, src::Vector{UInt32}, n::Int)::Nothing
    @inbounds @simd for i in 1:n
        dst[i] = src[i]
    end
    return nothing
end

function _layer_copy_rect!(dst::Vector{UInt32}, src::Vector{UInt32}, fb_w::Int32, r::ClipRect)::Nothing
    (r.x0 >= r.x1 || r.y0 >= r.y1) && return nothing
    w = Int(fb_w)
    x0 = Int(r.x0)
    x1 = Int(r.x1) - 1
    @inbounds for y in Int(r.y0):(Int(r.y1) - 1)
        row_off = y * w
        @simd for x in x0:x1
            idx = row_off + x + 1
            dst[idx] = src[idx]
        end
    end
    return nothing
end

function _layer_fill_rect!(dst::Vector{UInt32}, fb_w::Int32, r::ClipRect, opaque_argb::UInt32)::Nothing
    (r.x0 >= r.x1 || r.y0 >= r.y1) && return nothing
    w = Int(fb_w)
    x0 = Int(r.x0)
    x1 = Int(r.x1) - 1
    @inbounds for y in Int(r.y0):(Int(r.y1) - 1)
        row_off = y * w
        @simd for x in x0:x1
            dst[row_off + x + 1] = opaque_argb
        end
    end
    return nothing
end

function _layer_scroll_blit!(pixels::Vector{UInt32}, fb_w::Int32, r::ClipRect, dy::Int32)::Nothing
    (r.x0 >= r.x1 || r.y0 >= r.y1 || dy == Int32(0)) && return nothing
    h = Int(r.y1 - r.y0)
    d = Int(dy)
    abs(d) >= h && return nothing
    w = Int(fb_w)
    x0 = Int(r.x0)
    x1 = Int(r.x1) - 1
    y0 = Int(r.y0)
    y1 = Int(r.y1)
    if d > 0
        @inbounds for y in y0:(y1 - d - 1)
            dst_off = y * w
            src_off = (y + d) * w
            @simd for x in x0:x1
                pixels[dst_off + x + 1] = pixels[src_off + x + 1]
            end
        end
    else
        @inbounds for y in (y1 - 1):-1:(y0 - d)
            dst_off = y * w
            src_off = (y + d) * w
            @simd for x in x0:x1
                pixels[dst_off + x + 1] = pixels[src_off + x + 1]
            end
        end
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Command equivalence, clip predicates, and full-viewport backdrop detection
# ---------------------------------------------------------------------------

@inline function _is_clip_cmd(k::CmdKind)::Bool
    return k == CMD_SET_CLIP || k == CMD_SET_ROUNDED_CLIP || k == CMD_RESET_CLIP
end

function _sync_tex_changed!(cache::LayerCache, texs::Vector{Texture2D}, tc::Int32)::Int
    n_cur = Int(tc)
    n_prev = Int(cache.prev_tex_count)
    max_tc = max(n_cur, n_prev)
    if length(cache.tex_changed) < max_tc
        resize!(cache.tex_changed, max(max_tc, 16))
    end
    changed = cache.tex_changed
    prev_objs = cache.prev_tex_objs
    prev_vers = cache.prev_tex_vers
    prev_w = cache.prev_tex_w
    prev_h = cache.prev_tex_h
    @inbounds for s in 1:max_tc
        if s > n_cur || s > n_prev
            changed[s] = true
        else
            t = texs[s]
            changed[s] = (t !== prev_objs[s]) ||
                         (t.version != prev_vers[s]) ||
                         (t.width != prev_w[s]) ||
                         (t.height != prev_h[s])
        end
    end
    return max_tc
end

# Bitwise command comparison (`===` / egal) is mandatory because glass gradient
# commands store `stop::ColorRGBA` in `p5` via `reinterpret(Float32, c.argb)`,
# which produces IEEE-754 NaN bit patterns for opaque colors with r >= 128.
@inline function _cmd_equiv(a::DrawCommand, b::DrawCommand, tex_changed::Vector{Bool}, max_tc::Int)::Bool
    a === b || return false
    k = b.kind
    if k == CMD_IMAGE_QUAD || k == CMD_SPRITE_QUAD
        slot = Int(b.extra) | (Int(b._pad1) << 8)
        if 1 <= slot <= max_tc
            return !@inbounds(tex_changed[slot])
        end
    end
    return true
end

@inline function _covers_viewport_rect(p0::Float32, p1::Float32, p2::Float32, p3::Float32,
                                       fb_w::Int32, fb_h::Int32)::Bool
    (isfinite(p0) && isfinite(p1) && isfinite(p2) && isfinite(p3) &&
     p2 > 0.0f0 && p3 > 0.0f0 && isfinite(p0 + p2) && isfinite(p1 + p3)) || return false
    return floor(p0 + 0.5f0) <= 0.0f0 &&
           floor(p1 + 0.5f0) <= 0.0f0 &&
           floor(p0 + p2 + 0.5f0) >= Float32(fb_w) &&
           floor(p1 + p3 + 0.5f0) >= Float32(fb_h)
end

@inline function _is_full_viewport_opaque(cmd::DrawCommand, fb_w::Int32, fb_h::Int32)::Bool
    k = cmd.kind
    if k == CMD_FILL_RECT
        color_a(cmd.color) == 0x000000ff || return false
        return _covers_viewport_rect(cmd.p0, cmd.p1, cmd.p2, cmd.p3, fb_w, fb_h)
    elseif k == CMD_FILL_ROUNDED_RECT
        color_a(cmd.color) == 0x000000ff || return false
        _covers_viewport_rect(cmd.p0, cmd.p1, cmd.p2, cmd.p3, fb_w, fb_h) || return false
        rad = clamp(cmd.aux, 0.0f0, min(cmd.p2 * 0.5f0, cmd.p3 * 0.5f0))
        return isfinite(rad) && rad < 0.5f0
    elseif k == CMD_FILL_GRADIENT_RECT
        color_a(cmd.color) == 0x000000ff || return false
        color_a(_f32_to_color(cmd.p5)) == 0x000000ff || return false
        _covers_viewport_rect(cmd.p0, cmd.p1, cmd.p2, cmd.p3, fb_w, fb_h) || return false
        return _glass_mag(cmd.p4) < 0.5f0
    end
    return false
end

@inline function _is_full_viewport_backdrop_cmd(cmd::DrawCommand, fb_w::Int32, fb_h::Int32)::Bool
    k = cmd.kind
    if k == CMD_FILL_RECT || k == CMD_FILL_ROUNDED_RECT || k == CMD_FILL_GRADIENT_RECT
        return _covers_viewport_rect(cmd.p0, cmd.p1, cmd.p2, cmd.p3, fb_w, fb_h)
    elseif k == CMD_BLUR_BACKDROP
        return _covers_viewport_rect(cmd.p0, cmd.p1, cmd.p2, cmd.p3, fb_w, fb_h)
    end
    return false
end

function _find_full_viewport_cover(cmds::Vector{DrawCommand}, n::Int, fb_w::Int32, fb_h::Int32)::Int32
    @inbounds for i in 1:n
        cmd = cmds[i]
        _is_clip_cmd(cmd.kind) && return Int32(0)
        _is_full_viewport_opaque(cmd, fb_w, fb_h) && return Int32(i)
    end
    return Int32(0)
end

function _detect_initial_backdrop_end(cmds::Vector{DrawCommand}, n::Int, fb_w::Int32, fb_h::Int32, cover_idx::Int32)::Int32
    k = cover_idx > Int32(0) ? Int(cover_idx) : 0
    @inbounds while k < n
        nxt = cmds[k + 1]
        _is_clip_cmd(nxt.kind) && break
        _is_full_viewport_backdrop_cmd(nxt, fb_w, fb_h) || break
        k += 1
    end
    return Int32(k)
end

# ---------------------------------------------------------------------------
# Conservative per-command bounding box
# ---------------------------------------------------------------------------

@inline function _rect_from_f32(x0_f::Float32, y0_f::Float32, x1_f::Float32, y1_f::Float32,
                                fb_w::Int32, fb_h::Int32)::ClipRect
    x0 = _clamp_i32_floor_inf(x0_f, Int32(0), fb_w)
    y0 = _clamp_i32_floor_inf(y0_f, Int32(0), fb_h)
    x1 = _clamp_i32_ceil_inf(x1_f, x0, fb_w)
    y1 = _clamp_i32_ceil_inf(y1_f, y0, fb_h)
    return ClipRect(x0, y0, x1, y1)
end

function _cmd_bounds(cmd::DrawCommand, atlas::SDFFontAtlas, fb_w::Int32, fb_h::Int32)::Tuple{Bool, ClipRect}
    (fb_w <= Int32(0) || fb_h <= Int32(0)) && return (true, _EMPTY_CLIP)
    k = cmd.kind
    if k == CMD_FILL_RECT || k == CMD_FILL_ROUNDED_RECT || k == CMD_IMAGE_QUAD || k == CMD_FILL_GRADIENT_RECT
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.p2) && isfinite(cmd.p3) &&
         isfinite(cmd.p0 + cmd.p2) && isfinite(cmd.p1 + cmd.p3)) || return (false, _EMPTY_CLIP)
        (cmd.p2 <= 0.0f0 || cmd.p3 <= 0.0f0) && return (true, _EMPTY_CLIP)
        if k != CMD_FILL_GRADIENT_RECT && color_a(cmd.color) == 0x00000000
            return (true, _EMPTY_CLIP)
        elseif k == CMD_FILL_GRADIENT_RECT && color_a(cmd.color) == 0x00000000 && color_a(_f32_to_color(cmd.p5)) == 0x00000000
            return (true, _EMPTY_CLIP)
        end
        return (true, _rect_from_f32(cmd.p0 - 1.0f0, cmd.p1 - 1.0f0, cmd.p0 + cmd.p2 + 1.0f0, cmd.p1 + cmd.p3 + 1.0f0, fb_w, fb_h))
    elseif k == CMD_STROKE_RECT
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.p2) && isfinite(cmd.p3) &&
         isfinite(cmd.aux) && isfinite(cmd.p0 + cmd.p2) && isfinite(cmd.p1 + cmd.p3)) || return (false, _EMPTY_CLIP)
        (cmd.p2 <= 0.0f0 || cmd.p3 <= 0.0f0 || cmd.aux <= 0.0f0 || color_a(cmd.color) == 0x00000000) && return (true, _EMPTY_CLIP)
        return (true, _rect_from_f32(cmd.p0 - 1.0f0, cmd.p1 - 1.0f0, cmd.p0 + cmd.p2 + 1.0f0, cmd.p1 + cmd.p3 + 1.0f0, fb_w, fb_h))
    elseif k == CMD_BLUR_BACKDROP
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.p2) && isfinite(cmd.p3) &&
         isfinite(cmd.p0 + cmd.p2) && isfinite(cmd.p1 + cmd.p3)) || return (false, _EMPTY_CLIP)
        (cmd.p2 <= 0.0f0 || cmd.p3 <= 0.0f0 || cmd._pad2 == 0x00) && return (true, _EMPTY_CLIP)
        return (true, _rect_from_f32(cmd.p0 - 1.0f0, cmd.p1 - 1.0f0, cmd.p0 + cmd.p2 + 1.0f0, cmd.p1 + cmd.p3 + 1.0f0, fb_w, fb_h))
    elseif k == CMD_STROKE_ROUNDED_RECT || k == CMD_STROKE_GRADIENT_ROUNDED_RECT
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.p2) && isfinite(cmd.p3) &&
         isfinite(cmd.p4) && isfinite(cmd.aux) && isfinite(cmd.p0 + cmd.p2) && isfinite(cmd.p1 + cmd.p3)) || return (false, _EMPTY_CLIP)
        sw = k == CMD_STROKE_GRADIENT_ROUNDED_RECT ? _glass_mag(cmd.aux) : cmd.aux
        (cmd.p2 <= 0.0f0 || cmd.p3 <= 0.0f0 || sw <= 0.0f0) && return (true, _EMPTY_CLIP)
        if k == CMD_STROKE_ROUNDED_RECT && color_a(cmd.color) == 0x00000000
            return (true, _EMPTY_CLIP)
        elseif k == CMD_STROKE_GRADIENT_ROUNDED_RECT && color_a(cmd.color) == 0x00000000 && color_a(_f32_to_color(cmd.p5)) == 0x00000000
            return (true, _EMPTY_CLIP)
        end
        pad = sw * 0.5f0 + 1.5f0
        return (true, _rect_from_f32(cmd.p0 - pad, cmd.p1 - pad, cmd.p0 + cmd.p2 + pad, cmd.p1 + cmd.p3 + pad, fb_w, fb_h))
    elseif k == CMD_SPRITE_QUAD
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.p2) && isfinite(cmd.p3) &&
         isfinite(cmd.aux) && isfinite(cmd.p0 + cmd.p2) && isfinite(cmd.p1 + cmd.p3)) || return (false, _EMPTY_CLIP)
        (cmd.p2 <= 0.0f0 || cmd.p3 <= 0.0f0 || color_a(cmd.color) == 0x00000000) && return (true, _EMPTY_CLIP)
        if cmd.aux == 0.0f0
            return (true, _rect_from_f32(cmd.p0 - 1.0f0, cmd.p1 - 1.0f0, cmd.p0 + cmd.p2 + 1.0f0, cmd.p1 + cmd.p3 + 1.0f0, fb_w, fb_h))
        end
        hw = cmd.p2 * 0.5f0
        hh = cmd.p3 * 0.5f0
        cx = cmd.p0 + hw
        cy = cmd.p1 + hh
        cs = abs(cos(cmd.aux))
        sn = abs(sin(cmd.aux))
        rx = cs * hw + sn * hh + 1.5f0
        ry = sn * hw + cs * hh + 1.5f0
        return (true, _rect_from_f32(cx - rx, cy - ry, cx + rx, cy + ry, fb_w, fb_h))
    elseif k == CMD_FILL_CIRCLE
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.p2)) || return (false, _EMPTY_CLIP)
        (cmd.p2 <= 0.0f0 || color_a(cmd.color) == 0x00000000) && return (true, _EMPTY_CLIP)
        r = cmd.p2 + 1.5f0
        return (true, _rect_from_f32(cmd.p0 - r, cmd.p1 - r, cmd.p0 + r, cmd.p1 + r, fb_w, fb_h))
    elseif k == CMD_STROKE_CIRCLE
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.p2) && isfinite(cmd.aux)) || return (false, _EMPTY_CLIP)
        (cmd.p2 <= 0.0f0 || cmd.aux <= 0.0f0 || color_a(cmd.color) == 0x00000000) && return (true, _EMPTY_CLIP)
        r = cmd.p2 + cmd.aux * 0.5f0 + 1.5f0
        return (true, _rect_from_f32(cmd.p0 - r, cmd.p1 - r, cmd.p0 + r, cmd.p1 + r, fb_w, fb_h))
    elseif k == CMD_STROKE_LINE
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.p2) && isfinite(cmd.p3) && isfinite(cmd.aux)) || return (false, _EMPTY_CLIP)
        (cmd.aux <= 0.0f0 || color_a(cmd.color) == 0x00000000) && return (true, _EMPTY_CLIP)
        pad = cmd.aux * 0.5f0 + 1.5f0
        return (true, _rect_from_f32(min(cmd.p0, cmd.p2) - pad, min(cmd.p1, cmd.p3) - pad,
                                     max(cmd.p0, cmd.p2) + pad, max(cmd.p1, cmd.p3) + pad, fb_w, fb_h))
    elseif k == CMD_FILL_TRIANGLE || k == CMD_STROKE_TRIANGLE
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.p2) && isfinite(cmd.p3) &&
         isfinite(cmd.p4) && isfinite(cmd.p5)) || return (false, _EMPTY_CLIP)
        if k == CMD_STROKE_TRIANGLE
            isfinite(cmd.aux) || return (false, _EMPTY_CLIP)
            cmd.aux <= 0.0f0 && return (true, _EMPTY_CLIP)
        end
        color_a(cmd.color) == 0x00000000 && return (true, _EMPTY_CLIP)
        pad = (k == CMD_STROKE_TRIANGLE ? cmd.aux * 0.5f0 : 0.0f0) + 1.5f0
        xmin = min(cmd.p0, min(cmd.p2, cmd.p4))
        ymin = min(cmd.p1, min(cmd.p3, cmd.p5))
        xmax = max(cmd.p0, max(cmd.p2, cmd.p4))
        ymax = max(cmd.p1, max(cmd.p3, cmd.p5))
        return (true, _rect_from_f32(xmin - pad, ymin - pad, xmax + pad, ymax + pad, fb_w, fb_h))
    elseif k == CMD_GLYPH
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.aux)) || return (false, _EMPTY_CLIP)
        (cmd.aux <= 0.0f0 || color_a(cmd.color) == 0x00000000) && return (true, _EMPTY_CLIP)
        cmd.aux > 1.0f6 && return (false, _EMPTY_CLIP)
        sc = max(unsafe_trunc(Int32, floor(cmd.aux + 0.5f0)), Int32(1))
        return (true, _rect_from_f32(cmd.p0 - 0.5f0, cmd.p1 - 0.5f0,
                                     cmd.p0 + 1.5f0 + Float32(5) * Float32(sc),
                                     cmd.p1 + 1.5f0 + Float32(7) * Float32(sc), fb_w, fb_h))
    elseif k == CMD_SDF_GLYPH
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.aux)) || return (false, _EMPTY_CLIP)
        (!atlas.loaded || cmd.aux <= 0.0f0 || color_a(cmd.color) == 0x00000000) && return (true, _EMPTY_CLIP)
        atlas.base_px <= 0.0f0 && return (false, _EMPTY_CLIP)
        m = glyph_metric(atlas, cmd.extra, cmd._pad1)
        !m.valid && return (true, _EMPTY_CLIP)
        sc = cmd.aux / atlas.base_px
        gx0 = cmd.p0 + m.bearing_x * sc
        gy0 = cmd.p1 - m.bearing_y * sc
        gw = Float32(m.pw) * sc
        gh = Float32(m.ph) * sc
        (isfinite(gx0) && isfinite(gy0) && isfinite(gw) && isfinite(gh) &&
         isfinite(gx0 + gw) && isfinite(gy0 + gh)) || return (false, _EMPTY_CLIP)
        return (true, _rect_from_f32(gx0, gy0, gx0 + gw, gy0 + gh, fb_w, fb_h))
    elseif k == CMD_DROP_SHADOW || k == CMD_GLOW_RECT
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.p2) && isfinite(cmd.p3) &&
         isfinite(cmd.p0 + cmd.p2) && isfinite(cmd.p1 + cmd.p3)) || return (false, _EMPTY_CLIP)
        (cmd.p2 <= 0.0f0 || cmd.p3 <= 0.0f0 || color_a(cmd.color) == 0x00000000) && return (true, _EMPTY_CLIP)
        sp = isfinite(cmd.p5) ? cmd.p5 : 0.0f0
        shx = cmd.p2 * 0.5f0 + sp
        shy = cmd.p3 * 0.5f0 + sp
        (!isfinite(shx) || !isfinite(shy) || shx <= 0.0f0 || shy <= 0.0f0) && return (true, _EMPTY_CLIP)
        dx = k == CMD_DROP_SHADOW ? _unpack_i8_px(cmd._pad1) : 0.0f0
        dy = k == CMD_DROP_SHADOW ? _unpack_i8_px(cmd._pad2) : 0.0f0
        scx = cmd.p0 + cmd.p2 * 0.5f0 + dx
        scy = cmd.p1 + cmd.p3 * 0.5f0 + dy
        (isfinite(scx) && isfinite(scy)) || return (false, _EMPTY_CLIP)
        b = _glass_mag(cmd.p4)
        pad = if b == 0.0f0
            0.52f0
        else
            sigma = max(b * 0.5f0, 1.0f-3)
            3.0f0 * sigma + 1.0f0
        end
        x0 = _clamp_i32_floor_inf(scx - shx - pad, Int32(0), fb_w)
        y0 = _clamp_i32_floor_inf(scy - shy - pad, Int32(0), fb_h)
        x1 = _clamp_i32_ceil_inf(scx + shx + pad, x0, fb_w)
        y1 = _clamp_i32_ceil_inf(scy + shy + pad, y0, fb_h)
        (x0 >= x1 || y0 >= y1) && return (true, _EMPTY_CLIP)
        if (cmd.extra & GLASS_FLAG_KNOCKOUT) != 0x00
            rc = clamp(_glass_mag(cmd.aux), 0.0f0, min(cmd.p2 * 0.5f0, cmd.p3 * 0.5f0))
            hole = _shadow_knockout_hole(cmd.p0, cmd.p1, cmd.p2, cmd.p3, rc, x0, y0, x1, y1)
            if hole.x0 < hole.x1 && hole.y0 < hole.y1
                if hole.x0 <= x0 && hole.x1 >= x1 && hole.y0 <= y0 && hole.y1 >= y1
                    return (true, _EMPTY_CLIP)
                end
                if hole.x0 <= x0 && hole.x1 >= x1
                    hole.y0 <= y0 && (y0 = max(y0, hole.y1))
                    hole.y1 >= y1 && (y1 = min(y1, hole.y0))
                end
                if hole.y0 <= y0 && hole.y1 >= y1
                    hole.x0 <= x0 && (x0 = max(x0, hole.x1))
                    hole.x1 >= x1 && (x1 = min(x1, hole.x0))
                end
                (x0 >= x1 || y0 >= y1) && return (true, _EMPTY_CLIP)
            end
        end
        return (true, ClipRect(x0, y0, x1, y1))
    elseif k == CMD_SCROLL_HINT
        return (true, _EMPTY_CLIP)
    else
        # Clip commands or unknown CmdKind have no standalone dirty bounds
        return (false, _EMPTY_CLIP)
    end
end

# ---------------------------------------------------------------------------
# Dirty-rect merging (within 16 px) & cap (24 rects -> 1 union)
# ---------------------------------------------------------------------------

@inline function _rect_union(a::ClipRect, b::ClipRect)::ClipRect
    return ClipRect(min(a.x0, b.x0), min(a.y0, b.y0), max(a.x1, b.x1), max(a.y1, b.y1))
end

@inline function _rects_near(a::ClipRect, b::ClipRect, gap::Int32)::Bool
    g = Int(gap)
    return (Int(a.x0) <= Int(b.x1) + g) &&
           (Int(b.x0) <= Int(a.x1) + g) &&
           (Int(a.y0) <= Int(b.y1) + g) &&
           (Int(b.y0) <= Int(a.y1) + g)
end

@inline function _rects_overlap(a::ClipRect, b::ClipRect)::Bool
    return a.x0 < b.x1 && b.x0 < a.x1 && a.y0 < b.y1 && b.y0 < a.y1
end

function _add_dirty_rect!(rects::Vector{ClipRect}, count::Int32, collapsed::Bool, r::ClipRect,
                          merge_gap::Int32 = _LAYER_CACHE_MERGE_GAP)::Tuple{Int32, Bool}
    (r.x0 >= r.x1 || r.y0 >= r.y1) && return (count, collapsed)
    if collapsed
        @inbounds rects[1] = _rect_union(rects[1], r)
        return (Int32(1), true)
    end
    cur = r
    n = Int(count)
    j = 1
    @inbounds while j <= n
        rj = rects[j]
        if _rects_near(cur, rj, merge_gap)
            cur = _rect_union(cur, rj)
            rects[j] = rects[n]
            n -= 1
            j = 1
        else
            j += 1
        end
    end
    if n >= Int(_LAYER_CACHE_MAX_DIRTY)
        u = cur
        @inbounds for i in 1:n
            u = _rect_union(u, rects[i])
        end
        @inbounds rects[1] = u
        return (Int32(1), true)
    end
    n += 1
    @inbounds rects[n] = cur
    return (Int32(n), false)
end

@inline function _shadow_cmd_hole(cmd::DrawCommand, fb_w::Int32, fb_h::Int32)::ClipRect
    (cmd.extra & GLASS_FLAG_KNOCKOUT) == 0x00 && return _EMPTY_CLIP
    (fb_w <= Int32(0) || fb_h <= Int32(0)) && return _EMPTY_CLIP
    (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.p2) && isfinite(cmd.p3) &&
     cmd.p2 > 0.0f0 && cmd.p3 > 0.0f0 && isfinite(cmd.p0 + cmd.p2) && isfinite(cmd.p1 + cmd.p3)) || return _EMPTY_CLIP
    rc = clamp(_glass_mag(cmd.aux), 0.0f0, min(cmd.p2 * 0.5f0, cmd.p3 * 0.5f0))
    return _shadow_knockout_hole(cmd.p0, cmd.p1, cmd.p2, cmd.p3, rc, Int32(0), Int32(0), fb_w, fb_h)
end

function _add_cmd_dirty_rect!(rects::Vector{ClipRect}, count::Int32, collapsed::Bool,
                              cmd::DrawCommand, b_rect::ClipRect, eff_clip::ClipRect,
                              fb_w::Int32, fb_h::Int32)::Tuple{Int32, Bool}
    clipped = _intersect_clip(b_rect, eff_clip)
    (clipped.x0 >= clipped.x1 || clipped.y0 >= clipped.y1) && return (count, collapsed)
    if (cmd.kind == CMD_DROP_SHADOW || cmd.kind == CMD_GLOW_RECT) && (cmd.extra & GLASS_FLAG_KNOCKOUT) != 0x00
        hole = _intersect_clip(_shadow_cmd_hole(cmd, fb_w, fb_h), clipped)
        if (hole.x1 - hole.x0) > Int32(32) && (hole.y1 - hole.y0) > Int32(32)
            # Emit 4 non-overlapping perimeter strips with merge_gap = -1 so opposite strips
            # do not bridge across the hollow interior while matching strips from old/new still merge.
            count, collapsed = _add_dirty_rect!(rects, count, collapsed, ClipRect(clipped.x0, clipped.y0, clipped.x1, hole.y0), Int32(-1))
            count, collapsed = _add_dirty_rect!(rects, count, collapsed, ClipRect(clipped.x0, hole.y1, clipped.x1, clipped.y1), Int32(-1))
            count, collapsed = _add_dirty_rect!(rects, count, collapsed, ClipRect(clipped.x0, hole.y0, hole.x0, hole.y1), Int32(-1))
            count, collapsed = _add_dirty_rect!(rects, count, collapsed, ClipRect(hole.x1, hole.y0, clipped.x1, hole.y1), Int32(-1))
            return (count, collapsed)
        end
    end
    return _add_dirty_rect!(rects, count, collapsed, clipped)
end

@inline function _step_clip(cmd::DrawCommand, rc::ClipRect, rclip::ClipRect, has_rclip::Bool,
                            fb_w::Int32, fb_h::Int32,
                            full_clip::ClipRect)::Tuple{Bool, ClipRect, ClipRect, Bool, ClipRect, Bool}
    k = cmd.kind
    if k == CMD_SET_CLIP
        (isfinite(cmd.p0) && isfinite(cmd.p1) && isfinite(cmd.p2) && isfinite(cmd.p3) &&
         isfinite(cmd.p0 + cmd.p2) && isfinite(cmd.p1 + cmd.p3)) ||
            return (false, rc, rclip, has_rclip, rc, true)
        x0 = _clamp_i32_floor(cmd.p0, Int32(0), fb_w)
        y0 = _clamp_i32_floor(cmd.p1, Int32(0), fb_h)
        x1 = _clamp_i32_ceil(cmd.p0 + cmd.p2, x0, fb_w)
        y1 = _clamp_i32_ceil(cmd.p1 + cmd.p3, y0, fb_h)
        new_rc = ClipRect(x0, y0, x1, y1)
        eff = has_rclip ? _intersect_clip(new_rc, rclip) : new_rc
        return (true, new_rc, rclip, has_rclip, eff, true)
    elseif k == CMD_SET_ROUNDED_CLIP
        new_rclip = _rounded_clip_bbox(cmd.p0, cmd.p1, cmd.p2, cmd.p3, fb_w, fb_h)
        eff = _intersect_clip(rc, new_rclip)
        return (true, rc, new_rclip, true, eff, true)
    elseif k == CMD_RESET_CLIP
        return (true, full_clip, full_clip, false, full_clip, true)
    else
        eff = has_rclip ? _intersect_clip(rc, rclip) : rc
        return (true, rc, rclip, has_rclip, eff, false)
    end
end

function _diff_to_dirty_rects!(cache::LayerCache, cmds::Vector{DrawCommand},
                               n_cur::Int, n_prev::Int, p::Int, s::Int,
                               replay_start::Int,
                               init_rc::ClipRect, init_rclip::ClipRect, init_has_rclip::Bool,
                               atlas::SDFFontAtlas, fb_w::Int32, fb_h::Int32,
                               max_tc::Int)::Tuple{Bool, Int32}
    prev = cache.prev_cmds
    tex_changed = cache.tex_changed
    rects = cache.dirty_rects
    count = Int32(0)
    collapsed = false
    full_clip = ClipRect(Int32(0), Int32(0), fb_w, fb_h)

    rc_p = init_rc
    rclip_p = init_rclip
    has_rclip_p = init_has_rclip
    @inbounds for i in replay_start:p
        ok_p, rc_p, rclip_p, has_rclip_p, _, _ = _step_clip(cmds[i], rc_p, rclip_p, has_rclip_p, fb_w, fb_h, full_clip)
        ok_p || return (false, Int32(0))
    end

    if n_prev == n_cur
        rc_a = rc_p; rclip_a = rclip_p; has_rclip_a = has_rclip_p
        rc_b = rc_p; rclip_b = rclip_p; has_rclip_b = has_rclip_p
        @inbounds for i in (p + 1):n_cur
            if i > n_cur - s && rc_a == rc_b && rclip_a == rclip_b && has_rclip_a == has_rclip_b
                break
            end
            a = prev[i]
            b = cmds[i]
            ok_a, rc_a, rclip_a, has_rclip_a, eff_a, is_clip_a = _step_clip(a, rc_a, rclip_a, has_rclip_a, fb_w, fb_h, full_clip)
            ok_a || return (false, Int32(0))
            ok_b, rc_b, rclip_b, has_rclip_b, eff_b, is_clip_b = _step_clip(b, rc_b, rclip_b, has_rclip_b, fb_w, fb_h, full_clip)
            ok_b || return (false, Int32(0))

            if is_clip_a && is_clip_b
                continue
            elseif is_clip_a && !is_clip_b
                ok2, r2 = _cmd_bounds(b, atlas, fb_w, fb_h)
                ok2 || return (false, Int32(0))
                count, collapsed = _add_cmd_dirty_rect!(rects, count, collapsed, b, r2, eff_b, fb_w, fb_h)
            elseif !is_clip_a && is_clip_b
                ok1, r1 = _cmd_bounds(a, atlas, fb_w, fb_h)
                ok1 || return (false, Int32(0))
                count, collapsed = _add_cmd_dirty_rect!(rects, count, collapsed, a, r1, eff_a, fb_w, fb_h)
            elseif _cmd_equiv(a, b, tex_changed, max_tc)
                if eff_a == eff_b
                    continue
                end
                ok, r = _cmd_bounds(b, atlas, fb_w, fb_h)
                ok || return (false, Int32(0))
                count, collapsed = _add_cmd_dirty_rect!(rects, count, collapsed, a, r, eff_a, fb_w, fb_h)
                count, collapsed = _add_cmd_dirty_rect!(rects, count, collapsed, b, r, eff_b, fb_w, fb_h)
            else
                ok1, r1 = _cmd_bounds(a, atlas, fb_w, fb_h)
                ok1 || return (false, Int32(0))
                ok2, r2 = _cmd_bounds(b, atlas, fb_w, fb_h)
                ok2 || return (false, Int32(0))
                count, collapsed = _add_cmd_dirty_rect!(rects, count, collapsed, a, r1, eff_a, fb_w, fb_h)
                count, collapsed = _add_cmd_dirty_rect!(rects, count, collapsed, b, r2, eff_b, fb_w, fb_h)
            end
        end
    else
        rc_a = rc_p; rclip_a = rclip_p; has_rclip_a = has_rclip_p
        @inbounds for i in (p + 1):(n_prev - s)
            a = prev[i]
            ok_a, rc_a, rclip_a, has_rclip_a, eff_a, is_clip_a = _step_clip(a, rc_a, rclip_a, has_rclip_a, fb_w, fb_h, full_clip)
            ok_a || return (false, Int32(0))
            is_clip_a && continue
            ok, r = _cmd_bounds(a, atlas, fb_w, fb_h)
            ok || return (false, Int32(0))
            count, collapsed = _add_cmd_dirty_rect!(rects, count, collapsed, a, r, eff_a, fb_w, fb_h)
        end

        rc_b = rc_p; rclip_b = rclip_p; has_rclip_b = has_rclip_p
        @inbounds for i in (p + 1):(n_cur - s)
            b = cmds[i]
            ok_b, rc_b, rclip_b, has_rclip_b, eff_b, is_clip_b = _step_clip(b, rc_b, rclip_b, has_rclip_b, fb_w, fb_h, full_clip)
            ok_b || return (false, Int32(0))
            is_clip_b && continue
            ok, r = _cmd_bounds(b, atlas, fb_w, fb_h)
            ok || return (false, Int32(0))
            count, collapsed = _add_cmd_dirty_rect!(rects, count, collapsed, b, r, eff_b, fb_w, fb_h)
        end

        if rc_a != rc_b || rclip_a != rclip_b || has_rclip_a != has_rclip_b
            @inbounds for k in 0:(s - 1)
                (rc_a == rc_b && rclip_a == rclip_b && has_rclip_a == has_rclip_b) && break
                a = prev[n_prev - s + 1 + k]
                b = cmds[n_cur - s + 1 + k]
                ok_a, rc_a, rclip_a, has_rclip_a, eff_a, is_clip_a = _step_clip(a, rc_a, rclip_a, has_rclip_a, fb_w, fb_h, full_clip)
                ok_a || return (false, Int32(0))
                ok_b, rc_b, rclip_b, has_rclip_b, eff_b, is_clip_b = _step_clip(b, rc_b, rclip_b, has_rclip_b, fb_w, fb_h, full_clip)
                ok_b || return (false, Int32(0))
                (is_clip_a || is_clip_b) && continue
                if eff_a != eff_b
                    ok, r = _cmd_bounds(b, atlas, fb_w, fb_h)
                    ok || return (false, Int32(0))
                    count, collapsed = _add_cmd_dirty_rect!(rects, count, collapsed, a, r, eff_a, fb_w, fb_h)
                    count, collapsed = _add_cmd_dirty_rect!(rects, count, collapsed, b, r, eff_b, fb_w, fb_h)
                end
            end
        end
    end
    return (true, count)
end

# ---------------------------------------------------------------------------
# Clip-intersecting replay & bit-exact triangle edge stepping
# ---------------------------------------------------------------------------

function _dispatch_tri_fill_clipped!(fb::Framebuffer, cmd::DrawCommand, orig_clip_x0::Int32)::Nothing
    a = color_a(cmd.color)
    a == 0x00000000 && return nothing
    p0 = Vec2(cmd.p0, cmd.p1)
    p1 = Vec2(cmd.p2, cmd.p3)
    p2 = Vec2(cmd.p4, cmd.p5)
    area = (p1.x - p0.x) * (p2.y - p0.y) - (p1.y - p0.y) * (p2.x - p0.x)
    abs(area) < 1.0f-4 && return nothing
    if area < 0.0f0
        p1, p2 = p2, p1
    end

    tri_x0 = unsafe_trunc(Int32, floor(min(p0.x, min(p1.x, p2.x)) - 1.0f0))
    orig_x0 = max(tri_x0, orig_clip_x0)
    c = fb.clip
    if c.x0 <= orig_x0
        rasterize!(fb, Triangle(Vec2(cmd.p0, cmd.p1), Vec2(cmd.p2, cmd.p3), Vec2(cmd.p4, cmd.p5)), Fill(cmd.color))
        return nothing
    end

    y0 = max(unsafe_trunc(Int32, floor(min(p0.y, min(p1.y, p2.y)) - 1.0f0)), c.y0)
    x1 = min(unsafe_trunc(Int32, ceil(max(p0.x, max(p1.x, p2.x)) + 1.0f0)), c.x1)
    y1 = min(unsafe_trunc(Int32, ceil(max(p0.y, max(p1.y, p2.y)) + 1.0f0)), c.y1)
    (c.x0 >= x1 || y0 >= y1) && return nothing

    dx0 = p1.x - p0.x; dy0 = p1.y - p0.y; inv0 = 1.0f0 / max(sqrt(dx0 * dx0 + dy0 * dy0), 1.0f-6)
    dx1 = p2.x - p1.x; dy1 = p2.y - p1.y; inv1 = 1.0f0 / max(sqrt(dx1 * dx1 + dy1 * dy1), 1.0f-6)
    dx2 = p0.x - p2.x; dy2 = p0.y - p2.y; inv2 = 1.0f0 / max(sqrt(dx2 * dx2 + dy2 * dy2), 1.0f-6)

    a0 = -dy0 * inv0; b0 = dx0 * inv0; c0 = -(a0 * p0.x + b0 * p0.y)
    a1 = -dy1 * inv1; b1 = dx1 * inv1; c1 = -(a1 * p1.x + b1 * p1.y)
    a2 = -dy2 * inv2; b2 = dx2 * inv2; c2 = -(a2 * p2.x + b2 * p2.y)

    w = Int(fb.width)
    src = cmd.color.argb
    opaque = src | 0xff000000
    is_opaque = (a == 0x000000ff)
    pixels = fb.pixels
    cx0 = Int(c.x0)

    fx0 = Float32(orig_x0) + 0.5f0
    @inbounds for y in Int(y0):(Int(y1) - 1)
        row_off = y * w
        fy = Float32(y) + 0.5f0
        e0 = a0 * fx0 + b0 * fy + c0
        e1 = a1 * fx0 + b1 * fy + c1
        e2 = a2 * fx0 + b2 * fy + c2
        for x in Int(orig_x0):(Int(x1) - 1)
            if x >= cx0
                m = min(e0, min(e1, e2))
                if m >= 0.5f0
                    idx = row_off + x + 1
                    pixels[idx] = is_opaque ? opaque : blend_argb(pixels[idx], src, a)
                elseif m > -0.5f0
                    eff_a = cov_alpha(a, m + 0.5f0)
                    idx = row_off + x + 1
                    pixels[idx] = blend_argb(pixels[idx], src, eff_a)
                end
            end
            e0 += a0
            e1 += a1
            e2 += a2
        end
    end
    return nothing
end

function _execute_range_clipped!(fb::Framebuffer, cmds::Vector{DrawCommand},
                                 start_idx::Int, end_idx::Int,
                                 atlas::SDFFontAtlas, texs::Vector{Texture2D}, tc::Int32,
                                 outer_clip::ClipRect,
                                 init_rect_clip::ClipRect, init_rclip::ClipRect, init_has_rclip::Bool,
                                 cmd_bounds::Vector{ClipRect}, cmd_has_bounds::Vector{Bool})::Nothing
    full_clip = ClipRect(Int32(0), Int32(0), fb.width, fb.height)
    rect_clip = init_rect_clip
    rclip = init_rclip
    has_rclip = init_has_rclip
    eff_orig = has_rclip ? _intersect_clip(rect_clip, rclip) : rect_clip
    fb.clip = _intersect_clip(eff_orig, outer_clip)

    @inbounds for i in start_idx:end_idx
        cmd = cmds[i]
        k = cmd.kind
        if k == CMD_SET_CLIP
            x0 = clamp(unsafe_trunc(Int32, floor(cmd.p0)), Int32(0), fb.width)
            y0 = clamp(unsafe_trunc(Int32, floor(cmd.p1)), Int32(0), fb.height)
            x1 = clamp(unsafe_trunc(Int32, ceil(cmd.p0 + cmd.p2)), x0, fb.width)
            y1 = clamp(unsafe_trunc(Int32, ceil(cmd.p1 + cmd.p3)), y0, fb.height)
            rect_clip = ClipRect(x0, y0, x1, y1)
            eff_orig = has_rclip ? _intersect_clip(rect_clip, rclip) : rect_clip
            fb.clip = _intersect_clip(eff_orig, outer_clip)
        elseif k == CMD_SET_ROUNDED_CLIP
            rclip = _rounded_clip_bbox(cmd.p0, cmd.p1, cmd.p2, cmd.p3, fb.width, fb.height)
            has_rclip = true
            eff_orig = _intersect_clip(rect_clip, rclip)
            fb.clip = _intersect_clip(eff_orig, outer_clip)
        elseif k == CMD_RESET_CLIP
            rect_clip = full_clip
            rclip = full_clip
            has_rclip = false
            eff_orig = full_clip
            fb.clip = outer_clip
        else
            cur_clip = fb.clip
            (cur_clip.x0 >= cur_clip.x1 || cur_clip.y0 >= cur_clip.y1) && continue
            if cmd_has_bounds[i]
                _rects_overlap(cmd_bounds[i], cur_clip) || continue
            end
            if (k == CMD_DROP_SHADOW || k == CMD_GLOW_RECT) && (cmd.extra & GLASS_FLAG_KNOCKOUT) != 0x00
                hole = _shadow_cmd_hole(cmd, fb.width, fb.height)
                if hole.x0 <= cur_clip.x0 && hole.y0 <= cur_clip.y0 &&
                   hole.x1 >= cur_clip.x1 && hole.y1 >= cur_clip.y1
                    continue
                end
            end
            if k == CMD_FILL_TRIANGLE
                _dispatch_tri_fill_clipped!(fb, cmd, eff_orig.x0)
            else
                _dispatch_cmd!(fb, cmd, atlas, texs, tc)
            end
        end
    end
    return nothing
end

function _execute_range_with_snapshot!(fb::Framebuffer, cmds::Vector{DrawCommand},
                                       start_idx::Int, end_idx::Int,
                                       atlas::SDFFontAtlas, texs::Vector{Texture2D}, tc::Int32,
                                       init_rect_clip::ClipRect, init_rclip::ClipRect, init_has_rclip::Bool,
                                       cache::LayerCache, snap_at::Int, npix::Int)::Nothing
    full_clip = ClipRect(Int32(0), Int32(0), fb.width, fb.height)
    rect_clip = init_rect_clip
    rclip = init_rclip
    has_rclip = init_has_rclip
    fb.clip = has_rclip ? _intersect_clip(rect_clip, rclip) : rect_clip

    @inbounds for i in start_idx:end_idx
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

        if i == snap_at && npix > 0
            if length(cache.prefix_pixels) < npix
                resize!(cache.prefix_pixels, npix)
            end
            _layer_copy_full!(cache.prefix_pixels, fb.pixels, npix)
            cache.prefix_len = Int32(snap_at)
            cache.prefix_valid = true
            cache.prefix_rect_clip = rect_clip
            cache.prefix_rclip = rclip
            cache.prefix_has_rclip = has_rclip
        end
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Cache state synchronization helpers
# ---------------------------------------------------------------------------

function _store_frame_state!(cache::LayerCache, fb::Framebuffer, list::DrawList,
                             atlas::SDFFontAtlas, use_clear::Bool, clear_argb::UInt32)::Nothing
    n = Int(list.count)
    if length(cache.prev_cmds) < n
        resize!(cache.prev_cmds, max(n, length(cache.prev_cmds) * 2, 16))
    end
    cmds = list.commands
    prev = cache.prev_cmds
    @inbounds for i in 1:n
        prev[i] = cmds[i]
    end
    cache.prev_count = Int32(n)

    tc = Int(list.tex_count)
    if length(cache.prev_tex_objs) < tc
        new_cap = max(tc, 16)
        resize!(cache.prev_tex_objs, new_cap)
        resize!(cache.prev_tex_vers, new_cap)
        resize!(cache.prev_tex_w, new_cap)
        resize!(cache.prev_tex_h, new_cap)
    end
    texs = list.textures
    @inbounds for s in 1:tc
        t = texs[s]
        cache.prev_tex_objs[s] = t
        cache.prev_tex_vers[s] = t.version
        cache.prev_tex_w[s] = t.width
        cache.prev_tex_h[s] = t.height
    end
    cache.prev_tex_count = Int32(tc)

    cache.last_fb_pixels = fb.pixels
    cache.fb_width = fb.width
    cache.fb_height = fb.height
    cache.last_use_clear = use_clear
    cache.last_clear_argb = clear_argb

    cache.atlas_pixels = atlas.pixels
    cache.atlas_width = atlas.width
    cache.atlas_height = atlas.height
    cache.atlas_base_px = atlas.base_px
    cache.atlas_spread_px = atlas.spread_px
    cache.atlas_loaded = atlas.loaded
    cache.atlas_mono_loaded = atlas.mono_loaded
    cache.atlas_bold_loaded = atlas.bold_loaded
    cache.atlas_dirty_version = atlas.cache.dirty_version
    return nothing
end

@inline function _same_atlas(cache::LayerCache, atlas::SDFFontAtlas)::Bool
    return (cache.atlas_pixels === atlas.pixels) &&
           (cache.atlas_width == atlas.width) &&
           (cache.atlas_height == atlas.height) &&
           (cache.atlas_base_px === atlas.base_px) &&
           (cache.atlas_spread_px === atlas.spread_px) &&
           (cache.atlas_loaded == atlas.loaded) &&
           (cache.atlas_mono_loaded == atlas.mono_loaded) &&
           (cache.atlas_bold_loaded == atlas.bold_loaded) &&
           (cache.atlas_dirty_version == atlas.cache.dirty_version)
end

function _ensure_bounds_cap!(cache::LayerCache, n::Int)::Nothing
    if length(cache.cmd_bounds) < n
        new_cap = max(n, length(cache.cmd_bounds) * 2, 16)
        resize!(cache.cmd_bounds, new_cap)
        resize!(cache.cmd_has_bounds, new_cap)
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Scroll-blit acceleration (ADR-0018, tracking issue #80)
# ---------------------------------------------------------------------------

@inline function _shift_rect_y(r::ClipRect, delta_y::Int32, clamp_r::ClipRect)::ClipRect
    (r.x0 >= r.x1 || r.y0 >= r.y1) && return _EMPTY_CLIP
    return _intersect_clip(ClipRect(r.x0, r.y0 + delta_y, r.x1, r.y1 + delta_y), clamp_r)
end

@inline function _cmd_shifted_exact(a::DrawCommand, b::DrawCommand, dy::Float32,
                                    atlas::SDFFontAtlas, tex_changed::Vector{Bool}, max_tc::Int)::Bool
    k = b.kind
    a.kind == k || return false
    a.color === b.color || return false
    a.extra == b.extra || return false
    a._pad1 == b._pad1 || return false
    a._pad2 == b._pad2 || return false
    dy64 = Float64(dy)

    if k == CMD_FILL_RECT
        return a.p0 === b.p0 && a.p2 === b.p2 && a.p3 === b.p3 &&
               a.p4 === b.p4 && a.p5 === b.p5 && a.aux === b.aux &&
               floor(b.p1 + 0.5f0) === (floor(a.p1 + 0.5f0) - dy) &&
               floor(b.p1 + b.p3 + 0.5f0) === (floor(a.p1 + a.p3 + 0.5f0) - dy)
    elseif k == CMD_STROKE_RECT
        return a.p0 === b.p0 && a.p2 === b.p2 && a.p3 === b.p3 && a.aux === b.aux &&
               (Float64(a.p1) - Float64(b.p1)) === dy64 &&
               floor(b.p1 + 0.5f0) === (floor(a.p1 + 0.5f0) - dy) &&
               floor(b.p1 + b.p3 + 0.5f0) === (floor(a.p1 + a.p3 + 0.5f0) - dy) &&
               floor(b.p1 + b.aux + 0.5f0) === (floor(a.p1 + a.aux + 0.5f0) - dy) &&
               floor(b.p1 + b.p3 - b.aux + 0.5f0) === (floor(a.p1 + a.p3 - a.aux + 0.5f0) - dy)
    elseif k == CMD_FILL_ROUNDED_RECT || k == CMD_STROKE_ROUNDED_RECT || k == CMD_BLUR_BACKDROP
        return a.p0 === b.p0 && a.p2 === b.p2 && a.p3 === b.p3 &&
               a.p4 === b.p4 && a.p5 === b.p5 && a.aux === b.aux &&
               (Float64(a.p1) - Float64(b.p1)) === dy64 &&
               (Float64(a.p1 + a.p3) - Float64(b.p1 + b.p3)) === dy64 &&
               (Float64(a.p1 + a.p3 * 0.5f0) - Float64(b.p1 + b.p3 * 0.5f0)) === dy64
    elseif k == CMD_FILL_CIRCLE || k == CMD_STROKE_CIRCLE
        return a.p0 === b.p0 && a.p2 === b.p2 && a.aux === b.aux &&
               (Float64(a.p1) - Float64(b.p1)) === dy64
    elseif k == CMD_STROKE_LINE
        return a.p0 === b.p0 && a.p2 === b.p2 && a.aux === b.aux &&
               (Float64(a.p1) - Float64(b.p1)) === dy64 &&
               (Float64(a.p3) - Float64(b.p3)) === dy64
    elseif k == CMD_GLYPH
        return a.p0 === b.p0 && a.aux === b.aux &&
               floor(b.p1 + 0.5f0) === (floor(a.p1 + 0.5f0) - dy)
    elseif k == CMD_SDF_GLYPH
        (a.p0 === b.p0 && a.aux === b.aux && (Float64(a.p1) - Float64(b.p1)) === dy64) || return false
        (!atlas.loaded || b.aux <= 0.0f0 || atlas.base_px <= 0.0f0) && return true
        m = glyph_metric(atlas, b.extra, b._pad1)
        !m.valid && return true
        sc = b.aux / atlas.base_px
        by_sc = m.bearing_y * sc
        gy0_1 = a.p1 - by_sc
        gy0_2 = b.p1 - by_sc
        gh = Float32(m.ph) * sc
        return (Float64(gy0_1) - Float64(gy0_2)) === dy64 &&
               ceil(gy0_2 + gh) === (ceil(gy0_1 + gh) - dy) &&
               gy0_1 >= max(gh, 2.0f0) && gy0_2 >= max(gh, 2.0f0)
    elseif k == CMD_IMAGE_QUAD || k == CMD_SPRITE_QUAD
        slot = Int(b.extra) | (Int(b._pad1) << 8)
        if 1 <= slot <= max_tc && @inbounds(tex_changed[slot])
            return false
        end
        return a.p0 === b.p0 && a.p2 === b.p2 && a.p3 === b.p3 &&
               a.p4 === b.p4 && a.p5 === b.p5 && a.aux === b.aux &&
               (Float64(a.p1) - Float64(b.p1)) === dy64 &&
               (Float64(a.p1 + a.p3) - Float64(b.p1 + b.p3)) === dy64
    elseif k == CMD_FILL_GRADIENT_RECT || k == CMD_STROKE_GRADIENT_ROUNDED_RECT
        (b._pad1 & GLASS_FLAG_DITHER) == 0x00 || return false
        return a.p0 === b.p0 && a.p2 === b.p2 && a.p3 === b.p3 &&
               a.p4 === b.p4 && a.p5 === b.p5 && a.aux === b.aux &&
               (Float64(a.p1) - Float64(b.p1)) === dy64 &&
               (Float64(a.p1 + a.p3) - Float64(b.p1 + b.p3)) === dy64 &&
               (Float64(a.p1 + a.p3 * 0.5f0) - Float64(b.p1 + b.p3 * 0.5f0)) === dy64
    end
    return false
end

@inline function _cmd_shifted_pos_match(a::DrawCommand, b::DrawCommand, dy::Float32)::Bool
    k = b.kind
    (a.kind == k && !_is_clip_cmd(k) && k != CMD_SCROLL_HINT) || return false
    (a.p0 === b.p0 && a.p2 === b.p2 && a.extra == b.extra && a._pad1 == b._pad1) || return false
    if k == CMD_GLYPH
        return floor(b.p1 + 0.5f0) === (floor(a.p1 + 0.5f0) - dy)
    end
    return abs((b.p1 + dy) - a.p1) <= 1.0f-3
end

function _find_moved_scroll_hint(cmds::Vector{DrawCommand}, n::Int,
                                 prev::Vector{DrawCommand}, n_prev::Int,
                                 fb_w::Int32, fb_h::Int32,
                                 full_clip::ClipRect)::Tuple{Bool, Int, Int, Int, Int, ClipRect, Float32, Int32}
    found = false
    c_lo = 0; c_hi = 0; p_lo = 0; p_hi = 0
    best_R = _EMPTY_CLIP
    best_dy = 0.0f0
    best_dy_i = Int32(0)

    rc_c = full_clip; rclip_c = full_clip; has_rc_c = false
    @inbounds for i in 1:n
        cmd = cmds[i]
        ok_c, rc_c, rclip_c, has_rc_c, eff_c, _ = _step_clip(cmd, rc_c, rclip_c, has_rc_c, fb_w, fb_h, full_clip)
        ok_c || return (false, 0, 0, 0, 0, _EMPTY_CLIP, 0.0f0, Int32(0))
        if cmd.kind == CMD_SCROLL_HINT && cmd.extra == SCROLL_HINT_BEGIN
            rid = cmd.color.argb
            rid == UInt32(0) && continue
            # Find matching END in cmds
            hi = 0
            for j in (i + 1):n
                cj = cmds[j]
                if cj.kind == CMD_SCROLL_HINT && cj.color.argb == rid && cj.extra == SCROLL_HINT_END
                    hi = j
                    break
                end
            end
            hi == 0 && continue

            # Find unique matching BEGIN/END in prev
            plo = 0; phi = 0
            rc_p = full_clip; rclip_p = full_clip; has_rc_p = false
            eff_p_match = full_clip
            dup = false
            for j in 1:n_prev
                pj = prev[j]
                ok_p, rc_p, rclip_p, has_rc_p, eff_p, _ = _step_clip(pj, rc_p, rclip_p, has_rc_p, fb_w, fb_h, full_clip)
                ok_p || return (false, 0, 0, 0, 0, _EMPTY_CLIP, 0.0f0, Int32(0))
                if pj.kind == CMD_SCROLL_HINT && pj.color.argb == rid && pj.extra == SCROLL_HINT_BEGIN
                    if plo != 0
                        dup = true; break
                    end
                    plo = j
                    eff_p_match = eff_p
                end
            end
            (dup || plo == 0) && continue
            for j in (plo + 1):n_prev
                pj = prev[j]
                if pj.kind == CMD_SCROLL_HINT && pj.color.argb == rid && pj.extra == SCROLL_HINT_END
                    phi = j
                    break
                end
            end
            phi == 0 && continue

            pc = prev[plo]
            if pc.p0 === cmd.p0 && pc.p1 === cmd.p1 && pc.p2 === cmd.p2 && pc.p3 === cmd.p3 &&
               pc.p4 === cmd.p4 && eff_p_match == eff_c && pc.p5 !== cmd.p5
                found && return (false, 0, 0, 0, 0, _EMPTY_CLIP, 0.0f0, Int32(0))
                dy = cmd.p5 - pc.p5
                (isfinite(dy) && floor(dy) == dy && abs(dy) <= Float32(fb_h)) || return (false, 0, 0, 0, 0, _EMPTY_CLIP, 0.0f0, Int32(0))
                dy_i = unsafe_trunc(Int32, dy)
                R = _intersect_clip(_rounded_clip_bbox(cmd.p0, cmd.p1, cmd.p2, cmd.p3, fb_w, fb_h), eff_c)
                if dy_i == Int32(0) || abs(dy_i) >= (R.y1 - R.y0)
                    return (false, 0, 0, 0, 0, _EMPTY_CLIP, 0.0f0, Int32(0))
                end
                found = true
                c_lo = i; c_hi = hi; p_lo = plo; p_hi = phi
                best_R = R; best_dy = dy; best_dy_i = dy_i
            end
        end
    end
    return (found, c_lo, c_hi, p_lo, p_hi, best_R, best_dy, best_dy_i)
end

function _check_scroll_bg_invariance(cmds::Vector{DrawCommand}, cur_lo::Int,
                                     B_in::ClipRect, atlas::SDFFontAtlas,
                                     fb_w::Int32, fb_h::Int32,
                                     full_clip::ClipRect)::Tuple{Bool, ClipRect}
    B = B_in
    rc = full_clip; rclip = full_clip; has_rc = false
    @inbounds for i in 1:(cur_lo - 1)
        cmd = cmds[i]
        ok, rc, rclip, has_rc, eff, is_clip = _step_clip(cmd, rc, rclip, has_rc, fb_w, fb_h, full_clip)
        ok || return (false, _EMPTY_CLIP)
        (is_clip || cmd.kind == CMD_SCROLL_HINT) && continue
        has_b, br = _cmd_bounds(cmd, atlas, fb_w, fb_h)
        has_b || return (false, _EMPTY_CLIP)
        cr = _intersect_clip(br, eff)
        _rects_overlap(cr, B) || continue
        k = cmd.kind
        if k == CMD_FILL_RECT
            y0_r = floor(cmd.p1 + 0.5f0)
            y1_r = floor(cmd.p1 + cmd.p3 + 0.5f0)
            (y0_r <= Float32(B.y0) && y1_r >= Float32(B.y1)) || return (false, _EMPTY_CLIP)
        elseif k == CMD_FILL_ROUNDED_RECT || k == CMD_STROKE_ROUNDED_RECT || k == CMD_BLUR_BACKDROP
            rad_raw = (k == CMD_STROKE_ROUNDED_RECT) ? cmd.p4 : cmd.aux
            rad = clamp(_glass_mag(rad_raw), 0.0f0, min(cmd.p2 * 0.5f0, cmd.p3 * 0.5f0))
            extra_pad = (k == CMD_STROKE_ROUNDED_RECT) ? (_glass_mag(cmd.aux) * 0.5f0 + 1.5f0) : 1.0f0
            new_y0 = max(B.y0, _clamp_i32_ceil_inf(cmd.p1 + rad + extra_pad, B.y0, B.y1))
            new_y1 = min(B.y1, _clamp_i32_floor_inf(cmd.p1 + cmd.p3 - rad - extra_pad, new_y0, B.y1))
            B = ClipRect(B.x0, new_y0, B.x1, new_y1)
            (B.y0 >= B.y1) && return (false, _EMPTY_CLIP)
        elseif k == CMD_STROKE_RECT
            sw = cmd.aux
            new_y0 = max(B.y0, _clamp_i32_ceil_inf(cmd.p1 + sw + 1.0f0, B.y0, B.y1))
            new_y1 = min(B.y1, _clamp_i32_floor_inf(cmd.p1 + cmd.p3 - sw - 1.0f0, new_y0, B.y1))
            B = ClipRect(B.x0, new_y0, B.x1, new_y1)
            (B.y0 >= B.y1) && return (false, _EMPTY_CLIP)
        else
            return (false, _EMPTY_CLIP)
        end
    end
    return (true, B)
end

function _try_scroll_blit!(cache::LayerCache, fb::Framebuffer, list::DrawList,
                          atlas::SDFFontAtlas, replay_start::Int,
                          init_rc::ClipRect, init_rclip::ClipRect, init_has_rclip::Bool,
                          use_clear::Bool, clear_argb::UInt32, max_tc::Int)::Bool
    n = Int(list.count)
    n_prev = Int(cache.prev_count)
    cmds = list.commands
    prev = cache.prev_cmds
    tex_changed = cache.tex_changed
    fb_w = fb.width
    fb_h = fb.height
    full_clip = ClipRect(Int32(0), Int32(0), fb_w, fb_h)

    found, c_lo, c_hi, p_lo, p_hi, R, dy, dy_i = _find_moved_scroll_hint(cmds, n, prev, n_prev, fb_w, fb_h, full_clip)
    (found && c_lo >= replay_start && p_lo >= replay_start) || return false

    # Pre-scroll region: must have identical command count or no changes overlapping R
    rects = cache.dirty_rects
    count = Int32(0)
    collapsed = false

    p_lo == c_lo || return false
    rc_pre = init_rc; rclip_pre = init_rclip; has_rc_pre = init_has_rclip
    @inbounds for i in replay_start:(c_lo - 1)
        a = prev[i]
        b = cmds[i]
        ok_b, rc_pre, rclip_pre, has_rc_pre, eff_b, is_clip_b =
            _step_clip(b, rc_pre, rclip_pre, has_rc_pre, fb_w, fb_h, full_clip)
        ok_b || return false
        _cmd_equiv(a, b, tex_changed, max_tc) && continue
        (_is_clip_cmd(a.kind) || is_clip_b || a.kind == CMD_SCROLL_HINT || b.kind == CMD_SCROLL_HINT) && return false
        ok1, r1 = _cmd_bounds(a, atlas, fb_w, fb_h)
        ok2, r2 = _cmd_bounds(b, atlas, fb_w, fb_h)
        (ok1 && ok2) || return false
        cr1 = _intersect_clip(r1, eff_b)
        cr2 = _intersect_clip(r2, eff_b)
        (_rects_overlap(cr1, R) || _rects_overlap(cr2, R)) && return false
        count, collapsed = _add_dirty_rect!(rects, count, collapsed, cr1)
        count, collapsed = _add_dirty_rect!(rects, count, collapsed, cr2)
    end
    exit_rc = rc_pre; exit_rclip = rclip_pre; exit_has_rc = has_rc_pre
    exit_eff = exit_has_rc ? _intersect_clip(exit_rc, exit_rclip) : exit_rc

    # Ensure every pre-scroll command overlapping B is vertically translation-invariant
    bg_ok, B = _check_scroll_bg_invariance(cmds, c_lo, R, atlas, fb_w, fb_h, full_clip)
    (bg_ok && (B.y1 - B.y0) > abs(dy_i)) || return false

    if dy_i > Int32(0)
        B_src = ClipRect(B.x0, B.y0 + dy_i, B.x1, B.y1)
        B_dst = ClipRect(B.x0, B.y0, B.x1, B.y1 - dy_i)
        exposed = ClipRect(B.x0, B.y1 - dy_i, B.x1, B.y1)
    else
        B_src = ClipRect(B.x0, B.y0, B.x1, B.y1 + dy_i)
        B_dst = ClipRect(B.x0, B.y0 - dy_i, B.x1, B.y1)
        exposed = ClipRect(B.x0, B.y0, B.x1, B.y0 - dy_i)
    end
    count, collapsed = _add_dirty_rect!(rects, count, collapsed, exposed)
    if B.y0 > R.y0
        count, collapsed = _add_dirty_rect!(rects, count, collapsed, ClipRect(R.x0, R.y0, R.x1, B.y0))
    end
    if B.y1 < R.y1
        count, collapsed = _add_dirty_rect!(rects, count, collapsed, ClipRect(R.x0, B.y1, R.x1, R.y1))
    end

    # Verify no nested clip changes inside the scroll region
    @inbounds for i in (p_lo + 1):(p_hi - 1)
        _is_clip_cmd(prev[i].kind) && return false
    end
    @inbounds for i in (c_lo + 1):(c_hi - 1)
        _is_clip_cmd(cmds[i].kind) && return false
    end

    # Align commands inside (p_lo+1):(p_hi-1) and (c_lo+1):(c_hi-1)
    has_prev_inner = (p_lo + 1) <= (p_hi - 1)
    has_cur_inner = (c_lo + 1) <= (c_hi - 1)
    if has_prev_inner && has_cur_inner
        a_anchor = 0; b_anchor = 0
        tried = 0
        @inbounds for ib in (c_lo + 1):(c_hi - 1)
            cb_cmd = cmds[ib]
            cb_cmd.kind == CMD_SCROLL_HINT && continue
            ok_b, r_b = _cmd_bounds(cb_cmd, atlas, fb_w, fb_h)
            ok_b || return false
            _rects_overlap(_intersect_clip(r_b, R), B_dst) || continue
            tried += 1
            for ia in (p_lo + 1):(p_hi - 1)
                if _cmd_shifted_pos_match(prev[ia], cb_cmd, dy)
                    # Prefer 2-command confirmation if another command follows
                    if ib + 1 < c_hi && ia + 1 < p_hi && !_cmd_shifted_pos_match(prev[ia + 1], cmds[ib + 1], dy)
                        continue
                    end
                    a_anchor = ia; b_anchor = ib
                    break
                end
            end
            a_anchor > 0 && break
            tried >= 8 && break
        end
        # Fallback to single-command anchor if no 2-command anchor was found
        if a_anchor == 0
            tried = 0
            @inbounds for ib in (c_lo + 1):(c_hi - 1)
                cb_cmd = cmds[ib]
                cb_cmd.kind == CMD_SCROLL_HINT && continue
                ok_b, r_b = _cmd_bounds(cb_cmd, atlas, fb_w, fb_h)
                ok_b || return false
                _rects_overlap(_intersect_clip(r_b, R), B_dst) || continue
                tried += 1
                for ia in (p_lo + 1):(p_hi - 1)
                    if _cmd_shifted_pos_match(prev[ia], cb_cmd, dy)
                        a_anchor = ia; b_anchor = ib
                        break
                    end
                end
                a_anchor > 0 && break
                tried >= 8 && break
            end
        end
        a_anchor == 0 && return false

        a_start = a_anchor; b_start = b_anchor
        @inbounds while a_start > (p_lo + 1) && b_start > (c_lo + 1)
            if _cmd_shifted_pos_match(prev[a_start - 1], cmds[b_start - 1], dy)
                a_start -= 1; b_start -= 1
            else
                break
            end
        end

        # Unmatched head in prev -> shift old bounds into B_dst
        @inbounds for ia in (p_lo + 1):(a_start - 1)
            a = prev[ia]
            a.kind == CMD_SCROLL_HINT && continue
            ok1, r1 = _cmd_bounds(a, atlas, fb_w, fb_h)
            ok1 || return false
            count, collapsed = _add_dirty_rect!(rects, count, collapsed, _shift_rect_y(_intersect_clip(r1, B_src), -dy_i, B_dst))
        end
        # Unmatched head in cmds -> new bounds in R
        @inbounds for ib in (c_lo + 1):(b_start - 1)
            b = cmds[ib]
            b.kind == CMD_SCROLL_HINT && continue
            ok2, r2 = _cmd_bounds(b, atlas, fb_w, fb_h)
            ok2 || return false
            count, collapsed = _add_dirty_rect!(rects, count, collapsed, _intersect_clip(r2, R))
        end

        # Lockstep aligned span
        ia = a_start; ib = b_start
        @inbounds while ia < p_hi && ib < c_hi
            a = prev[ia]; b = cmds[ib]
            if !_cmd_shifted_exact(a, b, dy, atlas, tex_changed, max_tc)
                ok1, r1 = _cmd_bounds(a, atlas, fb_w, fb_h)
                ok2, r2 = _cmd_bounds(b, atlas, fb_w, fb_h)
                (ok1 && ok2) || return false
                count, collapsed = _add_dirty_rect!(rects, count, collapsed, _shift_rect_y(_intersect_clip(r1, B_src), -dy_i, B_dst))
                count, collapsed = _add_dirty_rect!(rects, count, collapsed, _intersect_clip(r2, R))
            end
            ia += 1; ib += 1
        end

        # Unmatched tails
        @inbounds while ia < p_hi
            a = prev[ia]
            if a.kind != CMD_SCROLL_HINT
                ok1, r1 = _cmd_bounds(a, atlas, fb_w, fb_h)
                ok1 || return false
                count, collapsed = _add_dirty_rect!(rects, count, collapsed, _shift_rect_y(_intersect_clip(r1, B_src), -dy_i, B_dst))
            end
            ia += 1
        end
        @inbounds while ib < c_hi
            b = cmds[ib]
            if b.kind != CMD_SCROLL_HINT
                ok2, r2 = _cmd_bounds(b, atlas, fb_w, fb_h)
                ok2 || return false
                count, collapsed = _add_dirty_rect!(rects, count, collapsed, _intersect_clip(r2, R))
            end
            ib += 1
        end
    elseif has_prev_inner
        @inbounds for ia in (p_lo + 1):(p_hi - 1)
            a = prev[ia]
            a.kind == CMD_SCROLL_HINT && continue
            ok1, r1 = _cmd_bounds(a, atlas, fb_w, fb_h)
            ok1 || return false
            count, collapsed = _add_dirty_rect!(rects, count, collapsed, _shift_rect_y(_intersect_clip(r1, B_src), -dy_i, B_dst))
        end
    elseif has_cur_inner
        @inbounds for ib in (c_lo + 1):(c_hi - 1)
            b = cmds[ib]
            b.kind == CMD_SCROLL_HINT && continue
            ok2, r2 = _cmd_bounds(b, atlas, fb_w, fb_h)
            ok2 || return false
            count, collapsed = _add_dirty_rect!(rects, count, collapsed, _intersect_clip(r2, R))
        end
    end

    # Post-scroll region: diff changes AND protect any overlay/scrollbar overlapping B
    n_post_p = n_prev - p_hi
    n_post_c = n - c_hi
    if n_post_p == n_post_c
        rc_a = exit_rc; rclip_a = exit_rclip; has_rc_a = exit_has_rc
        rc_b = exit_rc; rclip_b = exit_rclip; has_rc_b = exit_has_rc
        @inbounds for k in 1:n_post_c
            a = prev[p_hi + k]
            b = cmds[c_hi + k]
            ok_a, rc_a, rclip_a, has_rc_a, eff_a, is_ca = _step_clip(a, rc_a, rclip_a, has_rc_a, fb_w, fb_h, full_clip)
            ok_b, rc_b, rclip_b, has_rc_b, eff_b, is_cb = _step_clip(b, rc_b, rclip_b, has_rc_b, fb_w, fb_h, full_clip)
            (ok_a && ok_b) || return false
            if !is_ca && a.kind != CMD_SCROLL_HINT
                ok1, r1 = _cmd_bounds(a, atlas, fb_w, fb_h)
                ok1 || return false
                cr1 = _intersect_clip(r1, eff_a)
                if _rects_overlap(cr1, B_src)
                    count, collapsed = _add_dirty_rect!(rects, count, collapsed, _shift_rect_y(_intersect_clip(cr1, B_src), -dy_i, B_dst))
                end
                if !_cmd_equiv(a, b, tex_changed, max_tc) || eff_a != eff_b
                    count, collapsed = _add_dirty_rect!(rects, count, collapsed, cr1)
                end
            end
            if !is_cb && b.kind != CMD_SCROLL_HINT
                ok2, r2 = _cmd_bounds(b, atlas, fb_w, fb_h)
                ok2 || return false
                cr2 = _intersect_clip(r2, eff_b)
                if _rects_overlap(cr2, B) || !_cmd_equiv(a, b, tex_changed, max_tc) || eff_a != eff_b
                    count, collapsed = _add_dirty_rect!(rects, count, collapsed, cr2)
                end
            end
        end
    else
        rc_a = exit_rc; rclip_a = exit_rclip; has_rc_a = exit_has_rc
        @inbounds for ia in (p_hi + 1):n_prev
            a = prev[ia]
            ok_a, rc_a, rclip_a, has_rc_a, eff_a, is_ca = _step_clip(a, rc_a, rclip_a, has_rc_a, fb_w, fb_h, full_clip)
            ok_a || return false
            (is_ca || a.kind == CMD_SCROLL_HINT) && continue
            ok1, r1 = _cmd_bounds(a, atlas, fb_w, fb_h)
            ok1 || return false
            cr1 = _intersect_clip(r1, eff_a)
            count, collapsed = _add_dirty_rect!(rects, count, collapsed, _shift_rect_y(_intersect_clip(cr1, B_src), -dy_i, B_dst))
            count, collapsed = _add_dirty_rect!(rects, count, collapsed, cr1)
        end
        rc_b = exit_rc; rclip_b = exit_rclip; has_rc_b = exit_has_rc
        @inbounds for ib in (c_hi + 1):n
            b = cmds[ib]
            ok_b, rc_b, rclip_b, has_rc_b, eff_b, is_cb = _step_clip(b, rc_b, rclip_b, has_rc_b, fb_w, fb_h, full_clip)
            ok_b || return false
            (is_cb || b.kind == CMD_SCROLL_HINT) && continue
            ok2, r2 = _cmd_bounds(b, atlas, fb_w, fb_h)
            ok2 || return false
            count, collapsed = _add_dirty_rect!(rects, count, collapsed, _intersect_clip(r2, eff_b))
        end
    end

    (count == Int32(1) && @inbounds(rects[1]) == full_clip) && return false

    # Execute scroll blit + dirty-rect strip repaint
    _layer_scroll_blit!(fb.pixels, fb_w, B, dy_i)

    if count > Int32(0)
        _ensure_bounds_cap!(cache, n)
        cb = cache.cmd_bounds
        chb = cache.cmd_has_bounds
        rc_cur = init_rc
        rclip_cur = init_rclip
        has_rclip_cur = init_has_rclip
        @inbounds for i in replay_start:n
            _, rc_cur, rclip_cur, has_rclip_cur, eff_cur, is_clip_cur =
                _step_clip(cmds[i], rc_cur, rclip_cur, has_rclip_cur, fb_w, fb_h, full_clip)
            if is_clip_cur
                chb[i] = false
                cb[i] = _EMPTY_CLIP
            else
                has_b, b_rect = _cmd_bounds(cmds[i], atlas, fb_w, fb_h)
                chb[i] = has_b
                cb[i] = has_b ? _intersect_clip(b_rect, eff_cur) : _EMPTY_CLIP
            end
        end

        opaque_clear = clear_argb | 0xff000000
        @inbounds for d in 1:Int(count)
            dr = rects[d]
            if cache.prefix_valid
                _layer_copy_rect!(fb.pixels, cache.prefix_pixels, fb_w, dr)
            else
                _layer_fill_rect!(fb.pixels, fb_w, dr, opaque_clear)
            end
            _execute_range_clipped!(fb, cmds, replay_start, n, atlas, list.textures, list.tex_count,
                                    dr, init_rc, init_rclip, init_has_rclip, cb, chb)
        end
    end

    _store_frame_state!(cache, fb, list, atlas, use_clear, clear_argb)
    cache.scroll_blit_frames += UInt64(1)
    cache.last_dirty_rects = count
    reset_clip!(fb)
    return true
end

# ---------------------------------------------------------------------------
# Main 5-mode cached executor
# ---------------------------------------------------------------------------

function _execute_cached_impl!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas,
                              cache::LayerCache, use_clear::Bool, clear_argb::UInt32)::Nothing
    cache.total_frames += UInt64(1)
    fb_w = fb.width
    fb_h = fb.height
    npix = Int(fb_w) * Int(fb_h)
    if fb_w <= Int32(0) || fb_h <= Int32(0) || length(fb.pixels) < npix
        cache.valid = false
        cache.prefix_valid = false
        cache.prefix_len = Int32(0)
        cache.full_frames += UInt64(1)
        cache.last_dirty_rects = Int32(0)
        return nothing
    end

    n = Int(list.count)
    cmds = list.commands
    texs = list.textures
    tc = list.tex_count
    full_clip = ClipRect(Int32(0), Int32(0), fb_w, fb_h)

    cover_idx = use_clear ? Int32(0) : _find_full_viewport_cover(cmds, n, fb_w, fb_h)
    self_clearing = use_clear || (cover_idx > Int32(0))

    same_fb = (cache.last_fb_pixels === fb.pixels) && (cache.fb_width == fb_w) && (cache.fb_height == fb_h)
    same_atlas = _same_atlas(cache, atlas)
    same_clear = (cache.last_use_clear == use_clear) && (!use_clear || (cache.last_clear_argb == clear_argb))
    max_tc = _sync_tex_changed!(cache, texs, tc)

    can_incremental = cache.valid && same_fb && same_atlas && same_clear && self_clearing

    p = 0
    s = 0
    n_prev = Int(cache.prev_count)
    if can_incremental
        prev = cache.prev_cmds
        tex_changed = cache.tex_changed
        min_n = min(n, n_prev)
        @inbounds while p < min_n && _cmd_equiv(prev[p + 1], cmds[p + 1], tex_changed, max_tc)
            p += 1
        end
        if p == n && n == n_prev
            # 1. UNCHANGED short-circuit
            cache.unchanged_frames += UInt64(1)
            cache.last_dirty_rects = Int32(0)
            reset_clip!(fb)
            return nothing
        end
        @inbounds while s < (min_n - p) && _cmd_equiv(prev[n_prev - s], cmds[n - s], tex_changed, max_tc)
            s += 1
        end
    end

    # Prefix snapshot invariant: invalidate whenever common prefix shrinks below prefix_len or env changed
    if !can_incremental || p < Int(cache.prefix_len)
        cache.prefix_valid = false
        cache.prefix_len = Int32(0)
    end

    if can_incremental && (cache.prefix_valid || use_clear)
        replay_start = cache.prefix_valid ? (Int(cache.prefix_len) + 1) : 1
        init_rc = cache.prefix_valid ? cache.prefix_rect_clip : full_clip
        init_rclip = cache.prefix_valid ? cache.prefix_rclip : full_clip
        init_has_rclip = cache.prefix_valid ? cache.prefix_has_rclip : false

        if _try_scroll_blit!(cache, fb, list, atlas, replay_start, init_rc, init_rclip, init_has_rclip,
                             use_clear, clear_argb, max_tc)
            return nothing
        end

        dirty_ok, dirty_count = _diff_to_dirty_rects!(cache, cmds, n, n_prev, p, s,
                                                      replay_start, init_rc, init_rclip, init_has_rclip,
                                                      atlas, fb_w, fb_h, max_tc)
        is_full_dirty = (dirty_count == Int32(1)) && (cache.dirty_rects[1] == full_clip)
        if dirty_ok && !is_full_dirty
            # 2. DIRTY mode
            if dirty_count > Int32(0)
                _ensure_bounds_cap!(cache, n)
                cb = cache.cmd_bounds
                chb = cache.cmd_has_bounds
                rc_cur = init_rc
                rclip_cur = init_rclip
                has_rclip_cur = init_has_rclip
                @inbounds for i in replay_start:n
                    _, rc_cur, rclip_cur, has_rclip_cur, eff_cur, is_clip_cur =
                        _step_clip(cmds[i], rc_cur, rclip_cur, has_rclip_cur, fb_w, fb_h, full_clip)
                    if is_clip_cur
                        chb[i] = false
                        cb[i] = _EMPTY_CLIP
                    else
                        has_b, b_rect = _cmd_bounds(cmds[i], atlas, fb_w, fb_h)
                        chb[i] = has_b
                        cb[i] = has_b ? _intersect_clip(b_rect, eff_cur) : _EMPTY_CLIP
                    end
                end

                opaque_clear = clear_argb | 0xff000000
                @inbounds for d in 1:Int(dirty_count)
                    dr = cache.dirty_rects[d]
                    if cache.prefix_valid
                        _layer_copy_rect!(fb.pixels, cache.prefix_pixels, fb_w, dr)
                    else
                        _layer_fill_rect!(fb.pixels, fb_w, dr, opaque_clear)
                    end
                    _execute_range_clipped!(fb, cmds, replay_start, n, atlas, texs, tc,
                                            dr, init_rc, init_rclip, init_has_rclip, cb, chb)
                end
            end

            _store_frame_state!(cache, fb, list, atlas, use_clear, clear_argb)
            cache.dirty_frames += UInt64(1)
            cache.last_dirty_rects = dirty_count
            reset_clip!(fb)
            return nothing
        end
    end

    if can_incremental && cache.prefix_valid
        # 3. PREFIX mode
        _layer_copy_full!(fb.pixels, cache.prefix_pixels, npix)
        plen = Int(cache.prefix_len)
        snap_at = 0
        if cache.backdrop_cmds == Int32(0) && p > plen && p < n
            snap_at = p
        end
        _execute_range_with_snapshot!(fb, cmds, plen + 1, n, atlas, texs, tc,
                                      cache.prefix_rect_clip, cache.prefix_rclip, cache.prefix_has_rclip,
                                      cache, snap_at, npix)
        _store_frame_state!(cache, fb, list, atlas, use_clear, clear_argb)
        cache.prefix_frames += UInt64(1)
        cache.last_dirty_rects = Int32(0)
        reset_clip!(fb)
        return nothing
    end

    # 4. FULL mode
    if !self_clearing
        if use_clear
            clear!(fb, ColorRGBA(clear_argb))
        end
        execute!(fb, list, atlas)
        cache.valid = false
        cache.prefix_valid = false
        cache.prefix_len = Int32(0)
        cache.prev_count = Int32(0)
        cache.prev_tex_count = Int32(0)
        cache.full_frames += UInt64(1)
        cache.last_dirty_rects = Int32(0)
        reset_clip!(fb)
        return nothing
    end

    if use_clear
        clear!(fb, ColorRGBA(clear_argb))
    else
        reset_clip!(fb)
    end

    target_snap = if cache.backdrop_cmds > Int32(0)
        bd = min(Int(cache.backdrop_cmds), n)
        (!use_clear && bd < Int(cover_idx)) ? Int(cover_idx) : bd
    else
        Int(_detect_initial_backdrop_end(cmds, n, fb_w, fb_h, cover_idx))
    end

    _execute_range_with_snapshot!(fb, cmds, 1, n, atlas, texs, tc,
                                  full_clip, full_clip, false,
                                  cache, target_snap, npix)
    _store_frame_state!(cache, fb, list, atlas, use_clear, clear_argb)
    cache.valid = true
    cache.full_frames += UInt64(1)
    cache.last_dirty_rects = Int32(0)
    reset_clip!(fb)
    return nothing
end

"""
    execute_cached!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas, cache::LayerCache)
    execute_cached!(fb::Framebuffer, list::DrawList, cache::LayerCache)
    execute_cached!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas, cache::LayerCache, clear_color::ColorRGBA)
    execute_cached!(fb::Framebuffer, list::DrawList, cache::LayerCache, clear_color::ColorRGBA)

Execute `list` onto CPU [`Framebuffer`](@ref) `fb` using [`LayerCache`](@ref) `cache`,
producing bit-identical output to [`execute!`](@ref) (`0 B/frame` steady-state allocation)
when `fb.clip` starts as the full framebuffer (as after `Framebuffer(...)`, [`clear!`](@ref),
or [`reset_clip!`](@ref)) and any in-place [`Texture2D`](@ref) pixel writes are followed by
[`texture_mark_dirty!`](@ref). Incoming sub-rect scissors on `fb` are ignored and `fb.clip` is
reset to the full framebuffer on return (matching [`execute_tiled!`](@ref)); clip commands
inside `list` (`CMD_SET_CLIP`, `CMD_SET_ROUNDED_CLIP`, `CMD_RESET_CLIP`) execute with full
parity.

Selects the fastest valid mode in order:
1. **Unchanged:** short-circuits when commands, textures, atlas, framebuffer, and `clear_color` match.
2. **Scroll Blit:** when a single [`begin_scroll_hint!`](@ref)/[`end_scroll_hint!`](@ref) region
   scrolled vertically by an integer `dy` over a vertically invariant background, blits the kept
   interior in-place and repaints only the exposed strip, margins, non-invariant items, and overlays.
3. **Dirty:** clip-aware command diff into conservative bounding rectangles (clip changes stay in
   dirty mode; merged within `16 px`, capped at `24` rects then collapsed to one union), restores
   each rect from the prefix snapshot (or `clear_color`), and replays only intersecting commands.
4. **Prefix:** restores the full framebuffer from the cached static-backdrop snapshot and replays
   only the remaining commands when an unbounded/non-finite command or full-viewport dirty rect
   prevents dirty-rect diffing.
5. **Full:** executes the full command list and captures a fresh prefix snapshot.

The 3-arg and 4-arg overloads without `clear_color` require `list` to be self-clearing (contain
a full-viewport opaque cover command before any clip command); otherwise they fall back to full
execution. The 4-arg and 5-arg overloads with `clear_color` clear `fb` to `clear_color` before
evaluating `list` and work with any [`DrawList`](@ref).
"""
function execute_cached!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas, cache::LayerCache)::Nothing
    return _execute_cached_impl!(fb, list, atlas, cache, false, UInt32(0))
end

function execute_cached!(fb::Framebuffer, list::DrawList, cache::LayerCache)::Nothing
    return _execute_cached_impl!(fb, list, _EMPTY_ATLAS, cache, false, UInt32(0))
end

function execute_cached!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas, cache::LayerCache, clear_color::ColorRGBA)::Nothing
    return _execute_cached_impl!(fb, list, atlas, cache, true, clear_color.argb)
end

function execute_cached!(fb::Framebuffer, list::DrawList, cache::LayerCache, clear_color::ColorRGBA)::Nothing
    return _execute_cached_impl!(fb, list, _EMPTY_ATLAS, cache, true, clear_color.argb)
end

# ---------------------------------------------------------------------------
# Retained Offscreen Layers (RetainedLayer, tracking issue #80)
# ---------------------------------------------------------------------------

function _layer_blit_opaque!(dst::Vector{UInt32}, dst_w::Int32,
                             src::Vector{UInt32}, src_w::Int32,
                             dst_x0::Int32, dst_y0::Int32,
                             src_x0::Int32, src_y0::Int32,
                             copy_w::Int32, copy_h::Int32)::Nothing
    (copy_w <= Int32(0) || copy_h <= Int32(0)) && return nothing
    dw = Int(dst_w)
    sw = Int(src_w)
    cw = Int(copy_w)
    ch = Int(copy_h)
    dx0 = Int(dst_x0)
    dy0 = Int(dst_y0)
    sx0 = Int(src_x0)
    sy0 = Int(src_y0)
    @inbounds for row in 0:(ch - 1)
        doff = (dy0 + row) * dw + dx0
        soff = (sy0 + row) * sw + sx0
        @simd for x in 1:cw
            sp = src[soff + x]
            sa = (sp >> 24) & 0x000000ff
            if sa == 0x000000ff
                dst[doff + x] = sp
            elseif sa > 0x00000000
                dst[doff + x] = blend_argb(dst[doff + x], sp, sa)
            end
        end
    end
    return nothing
end

function _layer_blit_alpha!(dst::Vector{UInt32}, dst_w::Int32,
                            src::Vector{UInt32}, src_w::Int32,
                            dst_x0::Int32, dst_y0::Int32,
                            src_x0::Int32, src_y0::Int32,
                            copy_w::Int32, copy_h::Int32,
                            alpha::UInt32)::Nothing
    (copy_w <= Int32(0) || copy_h <= Int32(0) || alpha == 0x00000000) && return nothing
    dw = Int(dst_w)
    sw = Int(src_w)
    cw = Int(copy_w)
    ch = Int(copy_h)
    dx0 = Int(dst_x0)
    dy0 = Int(dst_y0)
    sx0 = Int(src_x0)
    sy0 = Int(src_y0)
    @inbounds for row in 0:(ch - 1)
        doff = (dy0 + row) * dw + dx0
        soff = (sy0 + row) * sw + sx0
        for x in 1:cw
            sp = src[soff + x]
            sa = (sp >> 24) & 0x000000ff
            sa == 0x00000000 && continue
            ea = (sa * alpha) ÷ 0x000000ff
            ea == 0x00000000 && continue
            mp = (ea << 24) | (sp & 0x00ffffff)
            dst[doff + x] = ea == 0x000000ff ? mp : blend_argb(dst[doff + x], mp, ea)
        end
    end
    return nothing
end

"""
    RetainedLayer(width::Int, height::Int; cmd_cap = 4096, backdrop_cmds = 0)

Offscreen retained CPU framebuffer backed by a [`LayerCache`](@ref) and a zero-copy
[`Texture2D`](@ref) view (`0 B/frame` steady-state).

Render a sub-scene (such as a sliding drawer or virtualized table) into `layer` with
[`render_layer!`](@ref), then either composite directly onto a destination [`Framebuffer`](@ref)
with [`composite_layer!`](@ref) or draw via [`layer_texture`](@ref) into a parent [`DrawList`](@ref).

# Examples
```jldoctest
julia> using Strata

julia> layer = RetainedLayer(120, 80);

julia> list = DrawList(16);

julia> draw!(list, Rect(0f0, 0f0, 120f0, 80f0), Fill(rgba(20, 30, 50)));

julia> render_layer!(layer, list)
true

julia> render_layer!(layer, list)
false
```
"""
mutable struct RetainedLayer
    fb::Framebuffer
    cache::LayerCache
    tex::Texture2D
    dirty::Bool
    hits::UInt64
    renders::UInt64
end

function RetainedLayer(width::Int, height::Int; cmd_cap::Int = 4096, backdrop_cmds::Int = 0)
    w = max(width, 1)
    h = max(height, 1)
    fb = Framebuffer(w, h)
    cache = LayerCache(fb; cmd_cap = cmd_cap, backdrop_cmds = backdrop_cmds)
    tex = Texture2D(fb.pixels, fb.width, fb.height, UInt64(1))
    return RetainedLayer(fb, cache, tex, true, UInt64(0), UInt64(0))
end

"""
    resize_layer!(layer::RetainedLayer, width::Int, height::Int) -> Nothing

Resize `layer` in-place to `width × height` pixels and invalidate its cached state
(no-op with `0 B` allocation when dimensions already match).
"""
function resize_layer!(layer::RetainedLayer, width::Int, height::Int)::Nothing
    w = max(width, 1)
    h = max(height, 1)
    if Int(layer.fb.width) == w && Int(layer.fb.height) == h
        return nothing
    end
    resize_framebuffer!(layer.fb, w, h)
    layer.tex.pixels = layer.fb.pixels
    layer.tex.width = layer.fb.width
    layer.tex.height = layer.fb.height
    texture_mark_dirty!(layer.tex)
    layer.cache.valid = false
    layer.cache.prefix_valid = false
    layer.cache.prefix_len = Int32(0)
    layer.dirty = true
    return nothing
end

"""
    reset!(layer::RetainedLayer) -> Nothing

Invalidate `layer`'s cached state and zero `hits` / `renders` counters while retaining
preallocated buffers (`0 B` allocation).
"""
function reset!(layer::RetainedLayer)::Nothing
    reset!(layer.cache)
    layer.hits = UInt64(0)
    layer.renders = UInt64(0)
    layer.dirty = true
    texture_mark_dirty!(layer.tex)
    return nothing
end

"""
    layer_texture(layer::RetainedLayer) -> Texture2D

Return the zero-copy [`Texture2D`](@ref) view backed by `layer.fb.pixels` (`0 B` allocation).
"""
@inline layer_texture(layer::RetainedLayer)::Texture2D = layer.tex

"""
    render_layer!(layer::RetainedLayer, list::DrawList, atlas::SDFFontAtlas) -> Bool
    render_layer!(layer::RetainedLayer, list::DrawList) -> Bool
    render_layer!(layer::RetainedLayer, list::DrawList, atlas::SDFFontAtlas, clear_color::ColorRGBA) -> Bool
    render_layer!(layer::RetainedLayer, list::DrawList, clear_color::ColorRGBA) -> Bool

Execute `list` into `layer`'s offscreen [`Framebuffer`](@ref) via [`execute_cached!`](@ref)
(`0 B/frame` steady-state). Returns `true` if any pixels were re-rasterized (marking
[`layer_texture`](@ref)`(layer)` dirty) or `false` on an unchanged cache hit.
"""
function render_layer!(layer::RetainedLayer, list::DrawList, atlas::SDFFontAtlas)::Bool
    prev_unchanged = layer.cache.unchanged_frames
    execute_cached!(layer.fb, list, atlas, layer.cache)
    if layer.cache.unchanged_frames > prev_unchanged
        layer.dirty = false
        layer.hits += UInt64(1)
        return false
    end
    layer.dirty = true
    layer.renders += UInt64(1)
    texture_mark_dirty!(layer.tex)
    return true
end

function render_layer!(layer::RetainedLayer, list::DrawList)::Bool
    return render_layer!(layer, list, _EMPTY_ATLAS)
end

function render_layer!(layer::RetainedLayer, list::DrawList, atlas::SDFFontAtlas, clear_color::ColorRGBA)::Bool
    prev_unchanged = layer.cache.unchanged_frames
    execute_cached!(layer.fb, list, atlas, layer.cache, clear_color)
    if layer.cache.unchanged_frames > prev_unchanged
        layer.dirty = false
        layer.hits += UInt64(1)
        return false
    end
    layer.dirty = true
    layer.renders += UInt64(1)
    texture_mark_dirty!(layer.tex)
    return true
end

function render_layer!(layer::RetainedLayer, list::DrawList, clear_color::ColorRGBA)::Bool
    return render_layer!(layer, list, _EMPTY_ATLAS, clear_color)
end

"""
    composite_layer!(dst::Framebuffer, layer::RetainedLayer, x::Int32, y::Int32; alpha = 0xff) -> Nothing
    composite_layer!(dst::Framebuffer, layer::RetainedLayer, x::Int, y::Int; alpha = 0xff) -> Nothing
    composite_layer!(dst::Framebuffer, layer::RetainedLayer, x::Float32, y::Float32; alpha = 0xff) -> Nothing

Clip and composite `layer.fb` onto `dst` at integer position `(x, y)` (`0 B/frame` steady-state).
Non-integer `Float32` positions are floored to integer pixel coordinates (`floor(x)`, `floor(y)`),
and non-finite positions are ignored; at integer positions, produces bit-identical output to
drawing `layer_texture(layer)` at `(Float32(x), Float32(y))`.
"""
function composite_layer!(dst::Framebuffer, layer::RetainedLayer, x::Int32, y::Int32; alpha::UInt8 = 0xff)::Nothing
    alpha == 0x00 && return nothing
    lw = layer.fb.width
    lh = layer.fb.height
    (lw <= Int32(0) || lh <= Int32(0)) && return nothing
    c = dst.clip
    dx0 = max(x, c.x0)
    dy0 = max(y, c.y0)
    dx1 = min(x + lw, c.x1)
    dy1 = min(y + lh, c.y1)
    (dx0 >= dx1 || dy0 >= dy1) && return nothing

    sx0 = dx0 - x
    sy0 = dy0 - y
    cw = dx1 - dx0
    ch = dy1 - dy0
    if alpha == 0xff
        _layer_blit_opaque!(dst.pixels, dst.width, layer.fb.pixels, lw, dx0, dy0, sx0, sy0, cw, ch)
    else
        _layer_blit_alpha!(dst.pixels, dst.width, layer.fb.pixels, lw, dx0, dy0, sx0, sy0, cw, ch, UInt32(alpha))
    end
    return nothing
end

@inline function composite_layer!(dst::Framebuffer, layer::RetainedLayer, x::Int, y::Int; alpha::UInt8 = 0xff)::Nothing
    return composite_layer!(dst, layer, Int32(x), Int32(y); alpha = alpha)
end

@inline function composite_layer!(dst::Framebuffer, layer::RetainedLayer, x::Float32, y::Float32; alpha::UInt8 = 0xff)::Nothing
    isfinite(x) && isfinite(y) || return nothing
    return composite_layer!(dst, layer, unsafe_trunc(Int32, floor(x)), unsafe_trunc(Int32, floor(y)); alpha = alpha)
end
