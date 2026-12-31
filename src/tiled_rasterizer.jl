# Multithreaded Tile-Based Software Rasterizer.
#
# Divides the framebuffer into horizontal cache-friendly tiles (disjoint scanlines)
# so multiple worker threads write to non-overlapping pixel slices in parallel with
# ZERO lock contention, ZERO per-frame allocations, and pixel-for-pixel exact parity
# with single-threaded `execute!(fb, list, atlas)`.

"""
    TileWork(fb::Framebuffer; ntiles = max(Threads.nthreads() * 2, 8))

Preallocated horizontal tile workspace for [`execute_tiled!`](@ref) (`0 B/frame` steady-state).
"""
struct TileWork
    # Per-tile view of the shared pixel buffer with its own ClipRect!
    fb_views::Vector{Framebuffer}
    cmd_y0::Vector{Int32}
    cmd_y1::Vector{Int32}
    ntiles::Int32
end

function TileWork(fb::Framebuffer; ntiles::Int = max(Threads.nthreads() * 2, 8))
    nt = Int32(max(ntiles, 1))
    views = Vector{Framebuffer}(undef, Int(nt))
    for i in 1:Int(nt)
        views[i] = Framebuffer(fb.pixels, fb.width, fb.height, fb.clip)
    end
    return TileWork(views, Vector{Int32}(undef, 4096), Vector{Int32}(undef, 4096), nt)
end

@inline function _cmd_y_bounds(cmd::DrawCommand, atlas::SDFFontAtlas, fb_h::Int32)::Tuple{Int32, Int32}
    k = cmd.kind
    if k == CMD_FILL_RECT || k == CMD_STROKE_RECT || k == CMD_FILL_ROUNDED_RECT || k == CMD_IMAGE_QUAD
        y0 = unsafe_trunc(Int32, floor(cmd.p1 - 1.0f0))
        y1 = unsafe_trunc(Int32, ceil(cmd.p1 + cmd.p3 + 1.0f0))
        return (y0, y1)
    elseif k == CMD_SPRITE_QUAD
        if cmd.aux == 0.0f0
            return (unsafe_trunc(Int32, floor(cmd.p1 - 1.0f0)), unsafe_trunc(Int32, ceil(cmd.p1 + cmd.p3 + 1.0f0)))
        end
        hw = cmd.p2 * 0.5f0
        hh = cmd.p3 * 0.5f0
        cy = cmd.p1 + hh
        ry = abs(sin(cmd.aux)) * hw + abs(cos(cmd.aux)) * hh + 1.5f0
        return (unsafe_trunc(Int32, floor(cy - ry)), unsafe_trunc(Int32, ceil(cy + ry)))
    elseif k == CMD_STROKE_ROUNDED_RECT
        pad = cmd.aux * 0.5f0 + 1.5f0
        y0 = unsafe_trunc(Int32, floor(cmd.p1 - pad))
        y1 = unsafe_trunc(Int32, ceil(cmd.p1 + cmd.p3 + pad))
        return (y0, y1)
    elseif k == CMD_FILL_GRADIENT_RECT
        (!isfinite(cmd.p0) || !isfinite(cmd.p1) || !isfinite(cmd.p2) || !isfinite(cmd.p3) ||
         cmd.p2 <= 0.0f0 || cmd.p3 <= 0.0f0 || !isfinite(cmd.p0 + cmd.p2) || !isfinite(cmd.p1 + cmd.p3)) &&
            return (Int32(0), Int32(0))
        return (_clamp_i32_floor(cmd.p1 - 1.0f0, Int32(0), fb_h),
                _clamp_i32_ceil(cmd.p1 + cmd.p3 + 1.0f0, Int32(0), fb_h))
    elseif k == CMD_STROKE_GRADIENT_ROUNDED_RECT
        sw = _glass_mag(cmd.aux)
        (!isfinite(cmd.p0) || !isfinite(cmd.p1) || !isfinite(cmd.p2) || !isfinite(cmd.p3) ||
         cmd.p2 <= 0.0f0 || cmd.p3 <= 0.0f0 || !isfinite(cmd.p0 + cmd.p2) || !isfinite(cmd.p1 + cmd.p3) ||
         sw <= 0.0f0) && return (Int32(0), Int32(0))
        pad = sw * 0.5f0 + 1.5f0
        return (_clamp_i32_floor(cmd.p1 - pad, Int32(0), fb_h),
                _clamp_i32_ceil(cmd.p1 + cmd.p3 + pad, Int32(0), fb_h))
    elseif k == CMD_DROP_SHADOW || k == CMD_GLOW_RECT
        (!isfinite(cmd.p0) || !isfinite(cmd.p1) || !isfinite(cmd.p2) || !isfinite(cmd.p3) ||
         cmd.p2 <= 0.0f0 || cmd.p3 <= 0.0f0 || !isfinite(cmd.p0 + cmd.p2) || !isfinite(cmd.p1 + cmd.p3)) &&
            return (Int32(0), Int32(0))
        sp = isfinite(cmd.p5) ? cmd.p5 : 0.0f0
        shx = cmd.p2 * 0.5f0 + sp
        shy = cmd.p3 * 0.5f0 + sp
        (!isfinite(shx) || !isfinite(shy) || shx <= 0.0f0 || shy <= 0.0f0) && return (Int32(0), Int32(0))
        dy = k == CMD_DROP_SHADOW ? _unpack_i8_px(cmd._pad2) : 0.0f0
        scy = cmd.p1 + cmd.p3 * 0.5f0 + dy
        !isfinite(scy) && return (Int32(0), Int32(0))
        sigma = max(_glass_mag(cmd.p4) * 0.5f0, 1.0f-3)
        pad = 3.0f0 * sigma + 1.0f0
        return (_clamp_i32_floor_inf(scy - shy - pad, Int32(0), fb_h),
                _clamp_i32_ceil_inf(scy + shy + pad, Int32(0), fb_h))
    elseif k == CMD_BLUR_BACKDROP
        (!isfinite(cmd.p0) || !isfinite(cmd.p1) || !isfinite(cmd.p2) || !isfinite(cmd.p3) ||
         cmd.p2 <= 0.0f0 || cmd.p3 <= 0.0f0 || !isfinite(cmd.p0 + cmd.p2) || !isfinite(cmd.p1 + cmd.p3) ||
         cmd._pad2 == 0x00) && return (Int32(0), Int32(0))
        return (_clamp_i32_floor(cmd.p1 - 1.0f0, Int32(0), fb_h),
                _clamp_i32_ceil(cmd.p1 + cmd.p3 + 1.0f0, Int32(0), fb_h))
    elseif k == CMD_FILL_CIRCLE
        r = cmd.p2 + 1.5f0
        return (unsafe_trunc(Int32, floor(cmd.p1 - r)), unsafe_trunc(Int32, ceil(cmd.p1 + r)))
    elseif k == CMD_STROKE_CIRCLE
        r = cmd.p2 + cmd.aux * 0.5f0 + 1.5f0
        return (unsafe_trunc(Int32, floor(cmd.p1 - r)), unsafe_trunc(Int32, ceil(cmd.p1 + r)))
    elseif k == CMD_STROKE_LINE
        pad = cmd.aux * 0.5f0 + 1.5f0
        return (unsafe_trunc(Int32, floor(min(cmd.p1, cmd.p3) - pad)),
                unsafe_trunc(Int32, ceil(max(cmd.p1, cmd.p3) + pad)))
    elseif k == CMD_FILL_TRIANGLE || k == CMD_STROKE_TRIANGLE
        pad = (k == CMD_STROKE_TRIANGLE ? cmd.aux * 0.5f0 : 0.0f0) + 1.5f0
        ymin = min(cmd.p1, min(cmd.p3, cmd.p5))
        ymax = max(cmd.p1, max(cmd.p3, cmd.p5))
        return (unsafe_trunc(Int32, floor(ymin - pad)), unsafe_trunc(Int32, ceil(ymax + pad)))
    elseif k == CMD_GLYPH
        sc = max(unsafe_trunc(Int32, floor(cmd.aux + 0.5f0)), Int32(1))
        by = unsafe_trunc(Int32, floor(cmd.p1 + 0.5f0))
        return (by, by + Int32(7) * sc)
    elseif k == CMD_SDF_GLYPH
        if !atlas.loaded
            return (Int32(0), Int32(0))
        end
        px = _r8_target_px(cmd.aux)
        if px > Int32(0)
            rm = _r8_glyph_metric!(atlas, cmd.extra, cmd._pad1, px, true)
            if rm.valid
                pen_y = unsafe_trunc(Int32, floor(cmd.p1 + 0.5f0))
                gy0 = pen_y - unsafe_trunc(Int32, floor(rm.bearing_y + 0.5f0))
                return (gy0, gy0 + rm.ph)
            elseif _r8_cache_lookup(atlas.cache.r8, cmd.extra, cmd._pad1, px) > Int32(0)
                return (Int32(0), Int32(0))
            end
        end
        m = glyph_metric(atlas, cmd.extra, cmd._pad1)
        !m.valid && return (Int32(0), Int32(0))
        sc = cmd.aux / atlas.base_px
        gy0 = cmd.p1 - m.bearing_y * sc
        gh = Float32(m.ph) * sc
        return (unsafe_trunc(Int32, floor(gy0)), unsafe_trunc(Int32, ceil(gy0 + gh)))
    elseif k == CMD_SCROLL_HINT
        return (Int32(0), Int32(0))
    else
        # Clip commands affect all tiles
        return (Int32(0), fb_h)
    end
end

@inline function _cmd_y_bounds_scaled(cmd::DrawCommand, atlas::SDFFontAtlas, fb_h::Int32,
                                      sx::Float32, sy::Float32)::Tuple{Int32, Int32}
    if cmd.kind == CMD_DROP_SHADOW
        s = 0.5f0 * (sx + sy)
        p0 = cmd.p0 * sx; p1 = cmd.p1 * sy; p2 = cmd.p2 * sx; p3 = cmd.p3 * sy
        p4 = cmd.p4 * s;  p5 = cmd.p5 * s
        (!isfinite(p0) || !isfinite(p1) || !isfinite(p2) || !isfinite(p3) ||
         p2 <= 0.0f0 || p3 <= 0.0f0 || !isfinite(p0 + p2) || !isfinite(p1 + p3)) &&
            return (Int32(0), Int32(0))
        sp = isfinite(p5) ? p5 : 0.0f0
        shx = p2 * 0.5f0 + sp
        shy = p3 * 0.5f0 + sp
        (!isfinite(shx) || !isfinite(shy) || shx <= 0.0f0 || shy <= 0.0f0) && return (Int32(0), Int32(0))
        dy = _unpack_i8_px(cmd._pad2) * sy
        scy = p1 + p3 * 0.5f0 + dy
        !isfinite(scy) && return (Int32(0), Int32(0))
        sigma = max(_glass_mag(p4) * 0.5f0, 1.0f-3)
        pad = 3.0f0 * sigma + 1.0f0
        return (_clamp_i32_floor_inf(scy - shy - pad, Int32(0), fb_h),
                _clamp_i32_ceil_inf(scy + shy + pad, Int32(0), fb_h))
    end
    return _cmd_y_bounds(_scale_cmd(cmd, sx, sy), atlas, fb_h)
end

function _rasterize_tile!(vfb::Framebuffer, cmds::Vector{DrawCommand},
                          cmd_y0::Vector{Int32}, cmd_y1::Vector{Int32},
                          n::Int, ty0::Int32, ty1::Int32, atlas::SDFFontAtlas,
                          textures::Vector{Texture2D}, tex_count::Int32)::Nothing
    tile_clip = ClipRect(Int32(0), ty0, vfb.width, ty1)
    full_clip = ClipRect(Int32(0), Int32(0), vfb.width, vfb.height)
    rect_clip = full_clip
    rclip = full_clip
    has_rclip = false
    vfb.clip = tile_clip

    @inbounds for i in 1:n
        cmd = cmds[i]
        k = cmd.kind
        if k == CMD_SET_CLIP
            x0 = clamp(unsafe_trunc(Int32, floor(cmd.p0)), Int32(0), vfb.width)
            y0 = clamp(unsafe_trunc(Int32, floor(cmd.p1)), Int32(0), vfb.height)
            x1 = clamp(unsafe_trunc(Int32, ceil(cmd.p0 + cmd.p2)), x0, vfb.width)
            y1 = clamp(unsafe_trunc(Int32, ceil(cmd.p1 + cmd.p3)), y0, vfb.height)
            rect_clip = ClipRect(x0, y0, x1, y1)
            eff = has_rclip ? _intersect_clip(rect_clip, rclip) : rect_clip
            vfb.clip = _intersect_clip(eff, tile_clip)
        elseif k == CMD_SET_ROUNDED_CLIP
            rclip = _rounded_clip_bbox(cmd.p0, cmd.p1, cmd.p2, cmd.p3, vfb.width, vfb.height)
            has_rclip = true
            vfb.clip = _intersect_clip(_intersect_clip(rect_clip, rclip), tile_clip)
        elseif k == CMD_RESET_CLIP
            rect_clip = full_clip
            rclip = full_clip
            has_rclip = false
            vfb.clip = tile_clip
        else
            # Fast vertical tile-cull! Skips commands that don't touch this tile.
            if cmd_y1[i] <= ty0 || cmd_y0[i] >= ty1
                continue
            end
            (vfb.clip.y0 >= vfb.clip.y1 || vfb.clip.x0 >= vfb.clip.x1) && continue
            _dispatch_cmd!(vfb, cmd, atlas, textures, tex_count, false)
        end
    end
    return nothing
end

function _rasterize_tile_scaled!(vfb::Framebuffer, cmds::Vector{DrawCommand},
                                 cmd_y0::Vector{Int32}, cmd_y1::Vector{Int32},
                                 n::Int, ty0::Int32, ty1::Int32, atlas::SDFFontAtlas,
                                 textures::Vector{Texture2D}, tex_count::Int32,
                                 sx::Float32, sy::Float32)::Nothing
    tile_clip = ClipRect(Int32(0), ty0, vfb.width, ty1)
    full_clip = ClipRect(Int32(0), Int32(0), vfb.width, vfb.height)
    rect_clip = full_clip
    rclip = full_clip
    has_rclip = false
    vfb.clip = tile_clip

    @inbounds for i in 1:n
        cmd = cmds[i]
        k = cmd.kind
        if k == CMD_SET_CLIP
            cx = cmd.p0 * sx
            cy = cmd.p1 * sy
            cw = cmd.p2 * sx
            ch = cmd.p3 * sy
            x0 = clamp(unsafe_trunc(Int32, floor(cx)), Int32(0), vfb.width)
            y0 = clamp(unsafe_trunc(Int32, floor(cy)), Int32(0), vfb.height)
            x1 = clamp(unsafe_trunc(Int32, ceil(cx + cw)), x0, vfb.width)
            y1 = clamp(unsafe_trunc(Int32, ceil(cy + ch)), y0, vfb.height)
            rect_clip = ClipRect(x0, y0, x1, y1)
            eff = has_rclip ? _intersect_clip(rect_clip, rclip) : rect_clip
            vfb.clip = _intersect_clip(eff, tile_clip)
        elseif k == CMD_SET_ROUNDED_CLIP
            rclip = _rounded_clip_bbox(cmd.p0 * sx, cmd.p1 * sy, cmd.p2 * sx, cmd.p3 * sy, vfb.width, vfb.height)
            has_rclip = true
            vfb.clip = _intersect_clip(_intersect_clip(rect_clip, rclip), tile_clip)
        elseif k == CMD_RESET_CLIP
            rect_clip = full_clip
            rclip = full_clip
            has_rclip = false
            vfb.clip = tile_clip
        else
            if cmd_y1[i] <= ty0 || cmd_y0[i] >= ty1
                continue
            end
            (vfb.clip.y0 >= vfb.clip.y1 || vfb.clip.x0 >= vfb.clip.x1) && continue
            _dispatch_cmd_scaled!(vfb, cmd, atlas, textures, tex_count, sx, sy, false)
        end
    end
    return nothing
end

"""
    execute_tiled!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas, work::TileWork)
    execute_tiled!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas, work::TileWork, scale_x::Float32, scale_y::Float32)

Execute `list` into `fb` using horizontal cache tiles in `work` (`0 B/frame`).
When Julia runs with multiple threads (`-t auto`), tiles execute in parallel with
zero locks and pixel-for-pixel parity with [`execute!`](@ref).
The 6-argument overload scales logical `DrawList` coordinates by `(scale_x, scale_y)` into
physical framebuffer pixels (with `1.0f0` fast-pathing byte-identically to the 4-argument method).
"""
function execute_tiled!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas, work::TileWork)::Nothing
    n = Int(list.count)
    if length(work.cmd_y0) < n
        resize!(work.cmd_y0, max(n, length(work.cmd_y0) * 2))
        resize!(work.cmd_y1, length(work.cmd_y0))
    end

    cmds = list.commands
    cy0 = work.cmd_y0
    cy1 = work.cmd_y1
    fb_h = fb.height
    @inbounds for i in 1:n
        y0, y1 = _cmd_y_bounds(cmds[i], atlas, fb_h)
        cy0[i] = y0
        cy1[i] = y1
    end

    nt = Int(work.ntiles)
    views = work.fb_views
    # Ensure views point to current pixel buffer & dimensions (handles window resize)
    @inbounds for t in 1:nt
        v = views[t]
        v.pixels = fb.pixels
        v.width = fb.width
        v.height = fb.height
    end

    texs = list.textures
    tc = list.tex_count
    tile_h = cld(Int(fb_h), nt)
    if Threads.nthreads() > 1
        Threads.@threads :static for t in 1:nt
            ty0 = Int32((t - 1) * tile_h)
            ty1 = Int32(min(t * tile_h, Int(fb_h)))
            if ty0 < ty1
                @inbounds _rasterize_tile!(views[t], cmds, cy0, cy1, n, ty0, ty1, atlas, texs, tc)
            end
        end
    else
        for t in 1:nt
            ty0 = Int32((t - 1) * tile_h)
            ty1 = Int32(min(t * tile_h, Int(fb_h)))
            if ty0 < ty1
                @inbounds _rasterize_tile!(views[t], cmds, cy0, cy1, n, ty0, ty1, atlas, texs, tc)
            end
        end
    end
    reset_clip!(fb)
    return nothing
end

function execute_tiled!(fb::Framebuffer, list::DrawList, atlas::SDFFontAtlas, work::TileWork,
                        scale_x::Float32, scale_y::Float32)::Nothing
    sx = _cpu_valid_scale(scale_x)
    sy = _cpu_valid_scale(scale_y)
    if sx == 1.0f0 && sy == 1.0f0
        return execute_tiled!(fb, list, atlas, work)
    end
    n = Int(list.count)
    if length(work.cmd_y0) < n
        resize!(work.cmd_y0, max(n, length(work.cmd_y0) * 2))
        resize!(work.cmd_y1, length(work.cmd_y0))
    end

    cmds = list.commands
    cy0 = work.cmd_y0
    cy1 = work.cmd_y1
    fb_h = fb.height
    @inbounds for i in 1:n
        y0, y1 = _cmd_y_bounds_scaled(cmds[i], atlas, fb_h, sx, sy)
        cy0[i] = y0
        cy1[i] = y1
    end

    nt = Int(work.ntiles)
    views = work.fb_views
    @inbounds for t in 1:nt
        v = views[t]
        v.pixels = fb.pixels
        v.width = fb.width
        v.height = fb.height
    end

    texs = list.textures
    tc = list.tex_count
    tile_h = cld(Int(fb_h), nt)
    if Threads.nthreads() > 1
        Threads.@threads :static for t in 1:nt
            ty0 = Int32((t - 1) * tile_h)
            ty1 = Int32(min(t * tile_h, Int(fb_h)))
            if ty0 < ty1
                @inbounds _rasterize_tile_scaled!(views[t], cmds, cy0, cy1, n, ty0, ty1, atlas, texs, tc, sx, sy)
            end
        end
    else
        for t in 1:nt
            ty0 = Int32((t - 1) * tile_h)
            ty1 = Int32(min(t * tile_h, Int(fb_h)))
            if ty0 < ty1
                @inbounds _rasterize_tile_scaled!(views[t], cmds, cy0, cy1, n, ty0, ty1, atlas, texs, tc, sx, sy)
            end
        end
    end
    reset_clip!(fb)
    return nothing
end
