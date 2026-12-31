# OpenGL 3.3 Core GPU Backend dispatching on the EXACT SAME DrawList & SDFFontAtlas.
#
# Zero external Julia packages: loads OpenGL 3.3 function pointers once via
# SDL_GL_GetProcAddress into a concrete `GLProcs` struct, tessellates DrawList
# commands into a flat reusable `MeshBuffer` (0 heap allocs/frame), and submits
# 1–3 batched draw calls with real hardware MSAA, glScissor, and fwidth SDF text.

const SDL_WINDOW_OPENGL               = UInt32(0x00000002)
const SDL_WINDOW_HIDDEN               = UInt32(0x00000008)
const SDL_GL_RED_SIZE                 = Cint(0)
const SDL_GL_GREEN_SIZE               = Cint(1)
const SDL_GL_BLUE_SIZE                = Cint(2)
const SDL_GL_ALPHA_SIZE               = Cint(3)
const SDL_GL_DOUBLEBUFFER             = Cint(5)
const SDL_GL_MULTISAMPLEBUFFERS       = Cint(13)
const SDL_GL_MULTISAMPLESAMPLES       = Cint(14)
const SDL_GL_CONTEXT_MAJOR_VERSION    = Cint(17)
const SDL_GL_CONTEXT_MINOR_VERSION    = Cint(18)
const SDL_GL_CONTEXT_PROFILE_MASK     = Cint(21)
const SDL_GL_CONTEXT_PROFILE_CORE     = Cint(1)

const GL_TRIANGLES           = UInt32(0x0004)
const GL_UNSIGNED_BYTE       = UInt32(0x1401)
const GL_UNSIGNED_INT        = UInt32(0x1405)
const GL_FLOAT               = UInt32(0x1406)
const GL_ARRAY_BUFFER        = UInt32(0x8892)
const GL_ELEMENT_ARRAY_BUFFER = UInt32(0x8893)
const GL_STREAM_DRAW         = UInt32(0x88e0)
const GL_VERTEX_SHADER       = UInt32(0x8b31)
const GL_FRAGMENT_SHADER     = UInt32(0x8b30)
const GL_COMPILE_STATUS      = UInt32(0x8b81)
const GL_LINK_STATUS         = UInt32(0x8b82)
const GL_BLEND               = UInt32(0x0be2)
const GL_SRC_ALPHA           = UInt32(0x0302)
const GL_ONE_MINUS_SRC_ALPHA = UInt32(0x0303)
const GL_SCISSOR_TEST        = UInt32(0x0c11)
const GL_MULTISAMPLE         = UInt32(0x809d)
const GL_COLOR_BUFFER_BIT    = UInt32(0x4000)
const GL_TEXTURE_2D          = UInt32(0x0de1)
const GL_TEXTURE0            = UInt32(0x84c0)
const GL_TEXTURE1            = UInt32(0x84c1)
const GL_TEXTURE2            = UInt32(0x84c2)
const GL_TEXTURE3            = UInt32(0x84c3)
const GL_TEXTURE4            = UInt32(0x84c4)
const GL_RED                 = UInt32(0x1903)
const GL_RGBA                = UInt32(0x1908)
const GL_R8                  = UInt32(0x8229)
const GL_RGBA8               = UInt32(0x8058)
const GL_RGBA32F             = UInt32(0x8814)
const GL_BGRA                = UInt32(0x80e1)
const GL_UNSIGNED_INT_8_8_8_8_REV = UInt32(0x8367)
const GL_TEXTURE_MIN_FILTER  = UInt32(0x2801)
const GL_TEXTURE_MAG_FILTER  = UInt32(0x2800)
const GL_NEAREST             = Cint(0x2600)
const GL_LINEAR              = Cint(0x2601)
const GL_CLAMP_TO_EDGE       = Cint(0x812f)
const GL_TEXTURE_WRAP_S      = UInt32(0x2802)
const GL_TEXTURE_WRAP_T      = UInt32(0x2803)
const GL_UNPACK_ALIGNMENT    = UInt32(0x0cf5)
const GL_FRAMEBUFFER         = UInt32(0x8d40)
const GL_READ_FRAMEBUFFER    = UInt32(0x8ca8)
const GL_DRAW_FRAMEBUFFER    = UInt32(0x8ca9)
const GL_COLOR_ATTACHMENT0   = UInt32(0x8ce0)
const GL_FRAMEBUFFER_COMPLETE = UInt32(0x8cd5)
const GL_SCISSOR_BOX         = UInt32(0x0c10)
const GL_VIEWPORT            = UInt32(0x0ba2)
const GL_CURRENT_PROGRAM     = UInt32(0x8b8d)
const GL_VERTEX_ARRAY_BINDING = UInt32(0x85b5)
const GL_ACTIVE_TEXTURE      = UInt32(0x84e0)
const GL_TEXTURE_BINDING_2D  = UInt32(0x8069)
const GL_READ_FRAMEBUFFER_BINDING = UInt32(0x8caa)
const GL_DRAW_FRAMEBUFFER_BINDING = UInt32(0x8ca6)
const GL_FALSE               = UInt8(0)
const GL_TRUE                = UInt8(1)

# ---------------------------------------------------------------------------
# Flat Reusable Tessellation Buffer (24-byte `isbits` Vertex, 0 allocs/frame)
# ---------------------------------------------------------------------------

"""
    Vertex(x, y, u, v, color, mode)

24-byte `isbits` GPU vertex emitted by [`tessellate!`](@ref) into [`MeshBuffer`](@ref).
"""
struct Vertex
    x::Float32
    y::Float32
    u::Float32
    v::Float32
    color::UInt32 # packed ARGB8888 (swizzled .bgra in vertex shader)
    mode::Float32 # 0.0 = solid primitive, 1.0 = SDF atlas glyph
end

"""
    BatchCmd

Concrete `isbits` OpenGL draw-batch descriptor storing index range, scissor clip,
optional rounded-clip `SdfParams` table index (`rclip_param`, `-1` = none), and texture slot.

Nesting limitation (ADR-0015 D5): at most one rounded clip is active per batch; a nested
`CMD_SET_ROUNDED_CLIP` replaces any outer rounded clip and intersects its scissor bbox with
the active rect scissor (`CMD_SET_CLIP`), not with the outer rounded clip. `CMD_RESET_CLIP`
clears both the rect scissor and the rounded clip.
"""
struct BatchCmd
    index_offset::Int32
    index_count::Int32
    clip_x::Int32
    clip_y::Int32
    clip_w::Int32
    clip_h::Int32
    rclip_param::Int32
    tex_slot::UInt16
    has_clip::Bool
    blur_op::UInt8
end

# ---------------------------------------------------------------------------
# Per-Primitive SDF Parameter Table (ADR-0015 D4, 48-byte `isbits` / 3 RGBA32F texels)
# ---------------------------------------------------------------------------

const SDF_PARAM_CAPACITY = Int32(4096)
const SDF_PARAM_TEX_COLS = Int32(64)
const SDF_PARAM_TEX_ROWS = Int32(64)
const SDF_PARAM_TEX_W    = Int32(3) * SDF_PARAM_TEX_COLS # 192 texels (<= 1024 GL 3.3 min)
const SDF_PARAM_TEX_H    = SDF_PARAM_TEX_ROWS              # 64 rows -> 4096 params
const SDF_MODE_BASE      = 8.0f0
const SDF_FLAG_KNOCKOUT  = 1.0f0

"""
    SdfParams

48-byte `isbits` per-primitive SDF parameter record (3 `RGBA32F` texels) uploaded to
`uSdfParams` when `sdf_count > 0`. Unexported (ADR-0015 D4).
"""
struct SdfParams
    cx::Float32
    cy::Float32
    hx::Float32
    hy::Float32
    radius::Float32
    sigma::Float32
    spread::Float32
    flags::Float32
    dx::Float32
    dy::Float32
    aux0::Float32
    aux1::Float32
end

const _ZERO_SDF_PARAMS = SdfParams(
    0.0f0, 0.0f0, 0.0f0, 0.0f0,
    0.0f0, 1.0f-3, 0.0f0, 0.0f0,
    0.0f0, 0.0f0, 0.0f0, 0.0f0
)

@inline _sdf_mode_encode(param_idx::Int32)::Float32 = SDF_MODE_BASE + Float32(param_idx)
@inline _sdf_mode_decode(mode::Float32)::Int32 = unsafe_trunc(Int32, floor(mode - SDF_MODE_BASE + 0.5f0))
@inline function _sdf_texel_coords(param_idx::Int32)::Tuple{Int32, Int32}
    return ((param_idx & Int32(63)) * Int32(3), param_idx >> Int32(6))
end

@inline function _pack_shadow_sdf_params(x::Float32, y::Float32, w::Float32, h::Float32,
                                         rad::Float32, blur::Float32, spread::Float32,
                                         dx::Float32, dy::Float32, knockout::Bool)::SdfParams
    hx = w * 0.5f0
    hy = h * 0.5f0
    cx = x + hx
    cy = y + hy
    r = clamp(_glass_mag(rad), 0.0f0, max(min(hx, hy), 0.0f0))
    sigma = max(_glass_mag(blur) * 0.5f0, 1.0f-3)
    sp = isfinite(spread) ? spread : 0.0f0
    flags = knockout ? SDF_FLAG_KNOCKOUT : 0.0f0
    dx2 = isfinite(dx) ? dx : 0.0f0
    dy2 = isfinite(dy) ? dy : 0.0f0
    return SdfParams(cx, cy, hx, hy, r, sigma, sp, flags, dx2, dy2, 0.0f0, 0.0f0)
end

@inline function _pack_rclip_sdf_params(x::Float32, y::Float32, w::Float32, h::Float32,
                                        rad::Float32)::SdfParams
    hx = w * 0.5f0
    hy = h * 0.5f0
    cx = x + hx
    cy = y + hy
    r = clamp(_glass_mag(rad), 0.0f0, max(min(hx, hy), 0.0f0))
    return SdfParams(cx, cy, hx, hy, r, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0)
end

# ---------------------------------------------------------------------------
# Backdrop Blur Pool, Op Descriptors & Pure-Julia Helpers (ADR-0015 D6)
# ---------------------------------------------------------------------------

const MAX_BACKDROP_BLURS   = Int32(8)
const GLASS_BLUR_MAX_LEVELS = Int32(4)
const GLASS_BLUR_MAX_GRAIN  = 0.1f0
const SDF_BLUR_MODE_BASE    = 4104.0f0

@inline _sdf_blur_mode_encode(param_idx::Int32)::Float32 = SDF_BLUR_MODE_BASE + Float32(param_idx)
@inline _sdf_blur_mode_decode(mode::Float32)::Int32 = unsafe_trunc(Int32, floor(mode - SDF_BLUR_MODE_BASE + 0.5f0))
@inline _blur_clamp_grain(grain::Float32)::Float32 = clamp(_glass_mag(grain), 0.0f0, GLASS_BLUR_MAX_GRAIN)

@inline function _blur_select_levels(radius::Float32, quality::UInt8)::Int32
    r = _glass_mag(radius)
    r <= 0.0f0 && return Int32(0)
    base = r <= 16.0f0 ? Int32(2) : (r <= 40.0f0 ? Int32(3) : Int32(4))
    q = quality & 0x03
    cap = q == 0x00 ? Int32(3) : (q == 0x01 ? Int32(1) : (q == 0x02 ? Int32(2) : GLASS_BLUR_MAX_LEVELS))
    return min(min(base, cap), GLASS_BLUR_MAX_LEVELS)
end

@inline function _blur_kawase_offset(radius_px::Float32, levels::Int32)::Float32
    r = _glass_mag(radius_px)
    (levels <= Int32(0) || r <= 0.0f0) && return 0.0f0
    lv = min(levels, GLASS_BLUR_MAX_LEVELS)
    return clamp(r / Float32(Int32(2) << lv), 0.25f0, 3.0f0)
end

@inline function _pack_backdrop_sdf_params(x::Float32, y::Float32, w::Float32, h::Float32,
                                           rad::Float32, saturation::UInt8,
                                           grain::Float32, fallback_alpha::UInt8)::SdfParams
    hx = w * 0.5f0
    hy = h * 0.5f0
    cx = x + hx
    cy = y + hy
    r = clamp(_glass_mag(rad), 0.0f0, max(min(hx, hy), 0.0f0))
    sat = _unpack_saturation(saturation)
    gr = _blur_clamp_grain(grain)
    fb_a = Float32(fallback_alpha) * (1.0f0 / 255.0f0)
    return SdfParams(cx, cy, hx, hy, r, sat, gr, 0.0f0, fb_a, 0.0f0, 0.0f0, 0.0f0)
end

"""
    BlurOp

`isbits` descriptor for a single capturing `CMD_BLUR_BACKDROP` pass (and any sibling cards
reusing its snapshot via `GLASS_FLAG_REUSE`). Unexported (ADR-0015 D6).
"""
struct BlurOp
    x0::Float32
    y0::Float32
    x1::Float32
    y1::Float32
    blur_radius::Float32
    levels::Int32
    reuse_count::Int32
end

const _ZERO_BLUR_OP = BlurOp(0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, Int32(0), Int32(0))

"""
    GLGlassPool

`isbits` pool of 5 Dual-Kawase pyramid FBO/texture levels (`1:1` through `1/16`), plus the
fullscreen-triangle Kawase shader program and empty VAO. Created lazily on first backdrop
blur and reallocated only on resize / DPI change (ADR-0015 D6). Unexported.
"""
struct GLGlassPool
    fbos::NTuple{5, UInt32}
    texs::NTuple{5, UInt32}
    widths::NTuple{5, Int32}
    heights::NTuple{5, Int32}
    kawase_prog::UInt32
    empty_vao::UInt32
    u_src::Cint
    u_halfpixel::Cint
    u_offset::Cint
    u_pass_dir::Cint
    base_w::Int32
    base_h::Int32
    ready::Bool
    failed::Bool
end

const _EMPTY_GLASS_POOL = GLGlassPool(
    (UInt32(0), UInt32(0), UInt32(0), UInt32(0), UInt32(0)),
    (UInt32(0), UInt32(0), UInt32(0), UInt32(0), UInt32(0)),
    (Int32(0), Int32(0), Int32(0), Int32(0), Int32(0)),
    (Int32(0), Int32(0), Int32(0), Int32(0), Int32(0)),
    UInt32(0), UInt32(0),
    Cint(-1), Cint(-1), Cint(-1), Cint(-1),
    Int32(0), Int32(0), false, false
)

@inline function _glass_pool_dims(dw::Int32, dh::Int32)::Tuple{NTuple{5, Int32}, NTuple{5, Int32}}
    w0 = max(dw, Int32(1)); h0 = max(dh, Int32(1))
    w1 = max(cld(w0, Int32(2)), Int32(1)); h1 = max(cld(h0, Int32(2)), Int32(1))
    w2 = max(cld(w1, Int32(2)), Int32(1)); h2 = max(cld(h1, Int32(2)), Int32(1))
    w3 = max(cld(w2, Int32(2)), Int32(1)); h3 = max(cld(h2, Int32(2)), Int32(1))
    w4 = max(cld(w3, Int32(2)), Int32(1)); h4 = max(cld(h3, Int32(2)), Int32(1))
    return ((w0, w1, w2, w3, w4), (h0, h1, h2, h3, h4))
end

@inline function _glass_pool_needs_realloc(pool::GLGlassPool, dw::Int32, dh::Int32)::Bool
    (!pool.ready && !pool.failed) && return true
    return pool.base_w != dw || pool.base_h != dh
end

"""
    GLBlurState

`isbits` snapshot of OpenGL bindings touched by Dual-Kawase passes, used for explicit state
restoration (`program`, `VAO`, `viewport`, `active texture`, texture bindings, `scissor`,
`blend`). Unexported (ADR-0015 D6).
"""
struct GLBlurState
    program::UInt32
    vao::UInt32
    viewport_w::Int32
    viewport_h::Int32
    active_tex_unit::UInt32
    atlas_tex::UInt32
    image_tex::UInt32
    sdf_tex::UInt32
    backdrop_tex::UInt32
    has_scissor::Bool
    scissor_x::Cint
    scissor_y::Cint
    scissor_w::Cint
    scissor_h::Cint
    blend_enabled::Bool
end

@inline _blur_reach_down(offset::Float32, level::Int32)::Int32 =
    unsafe_trunc(Int32, ceil((offset + 3.0f0) * Float32(Int32(1) << level)))

@inline _blur_reach_up(offset::Float32, level::Int32)::Int32 =
    unsafe_trunc(Int32, ceil((offset + 3.0f0) * Float32(Int32(1) << (level + Int32(1)))))

@inline function _blur_total_margin(offset::Float32, levels::Int32)::Int32
    levels <= Int32(0) && return Int32(2)
    m = Int32(4)
    lv = min(levels, GLASS_BLUR_MAX_LEVELS)
    for k in Int32(0):(lv - Int32(1))
        m += _blur_reach_down(offset, k) + _blur_reach_up(offset, k)
    end
    return m
end

@inline function _blur_level_box(px0::Int32, py0::Int32, px1::Int32, py1::Int32,
                                 margin::Int32, dw::Int32, dh::Int32,
                                 lw::Int32, lh::Int32)::NTuple{4, Int32}
    bx0 = max(px0 - margin, Int32(0))
    by0 = max(py0 - margin, Int32(0))
    bx1 = min(px1 + margin, dw)
    by1 = min(py1 + margin, dh)
    sx = Float32(lw) / Float32(max(dw, Int32(1)))
    sy = Float32(lh) / Float32(max(dh, Int32(1)))
    x0 = clamp(unsafe_trunc(Int32, floor(Float32(bx0) * sx)), Int32(0), lw)
    y0 = clamp(unsafe_trunc(Int32, floor(Float32(by0) * sy)), Int32(0), lh)
    x1 = clamp(unsafe_trunc(Int32, ceil(Float32(bx1) * sx)), x0, lw)
    y1 = clamp(unsafe_trunc(Int32, ceil(Float32(by1) * sy)), y0, lh)
    return (x0, y0, x1, y1)
end

"""
    MeshBuffer(vcap = 65536, icap = 196608, bcap = 128, sdf_cap = 4096)

Reusable flat vertex/index/batch buffer for zero-allocation OpenGL tessellation via [`tessellate!`](@ref).

# Stable fields

None. [`tessellate!`](@ref) fills the mesh and [`reset_mesh!`](@ref) clears it.

# Do not read or construct positionally

Vertex, index, and batch storage are tessellator scratch. Do not build a `MeshBuffer` by field position.
"""
mutable struct MeshBuffer
    vertices::Vector{Vertex}
    vcount::Int32
    indices::Vector{UInt32}
    icount::Int32
    batches::Vector{BatchCmd}
    bcount::Int32
    sdf_params::Vector{SdfParams}
    sdf_count::Int32
    sdf_overflow_count::Int32
    cur_clip_x::Int32
    cur_clip_y::Int32
    cur_clip_w::Int32
    cur_clip_h::Int32
    cur_has_clip::Bool
    cur_rect_clip::ClipRect
    cur_has_rect_clip::Bool
    cur_rclip_bbox::ClipRect
    cur_has_rclip::Bool
    cur_rclip_param::Int32
    cur_rclip_params::SdfParams
    cur_tex_slot::UInt16
    batch_start_idx::Int32
    blur_ops::Vector{BlurOp}
    blur_count::Int32
    blur_reuse_count::Int32
    blur_fallback_count::Int32
    cur_blur_op::UInt8
end

function MeshBuffer(vcap::Int = 65536, icap::Int = 196608, bcap::Int = 128, sdf_cap::Int = Int(SDF_PARAM_CAPACITY))
    zero_clip = ClipRect(Int32(0), Int32(0), Int32(0), Int32(0))
    MeshBuffer(
        Vector{Vertex}(undef, vcap), Int32(0),
        Vector{UInt32}(undef, icap), Int32(0),
        Vector{BatchCmd}(undef, bcap), Int32(0),
        fill(_ZERO_SDF_PARAMS, clamp(sdf_cap, 0, Int(SDF_PARAM_CAPACITY))), Int32(0), Int32(0),
        Int32(0), Int32(0), Int32(0), Int32(0), false,
        zero_clip, false, zero_clip, false, Int32(-1), _ZERO_SDF_PARAMS,
        UInt16(0), Int32(0),
        fill(_ZERO_BLUR_OP, Int(MAX_BACKDROP_BLURS)), Int32(0), Int32(0), Int32(0), 0x00
    )
end

"""
    reset_mesh!(m::MeshBuffer)

Reset vertex, index, batch, SDF param, and backdrop blur counts in `m` to zero without freeing capacity (`0 B` allocation).
"""
@inline function reset_mesh!(m::MeshBuffer)::Nothing
    zero_clip = ClipRect(Int32(0), Int32(0), Int32(0), Int32(0))
    m.vcount = Int32(0)
    m.icount = Int32(0)
    m.bcount = Int32(0)
    m.sdf_count = Int32(0)
    m.sdf_overflow_count = Int32(0)
    m.cur_has_clip = false
    m.cur_rect_clip = zero_clip
    m.cur_has_rect_clip = false
    m.cur_rclip_bbox = zero_clip
    m.cur_has_rclip = false
    m.cur_rclip_param = Int32(-1)
    m.cur_rclip_params = _ZERO_SDF_PARAMS
    m.cur_tex_slot = UInt16(0)
    m.batch_start_idx = Int32(0)
    m.blur_count = Int32(0)
    m.blur_reuse_count = Int32(0)
    m.blur_fallback_count = Int32(0)
    m.cur_blur_op = 0x00
    return nothing
end

@inline function _push_sdf_param!(m::MeshBuffer, p::SdfParams)::Int32
    idx = m.sdf_count
    if Int(idx) >= length(m.sdf_params)
        m.sdf_overflow_count += Int32(1)
        return Int32(-1)
    end
    @inbounds m.sdf_params[Int(idx) + 1] = p
    m.sdf_count = idx + Int32(1)
    return idx
end

@inline function _ensure_verts!(m::MeshBuffer, extra::Int)::Nothing
    need = Int(m.vcount) + extra
    if need > length(m.vertices)
        resize!(m.vertices, max(need, length(m.vertices) * 2))
    end
    return nothing
end

@inline function _ensure_indices!(m::MeshBuffer, extra::Int)::Nothing
    need = Int(m.icount) + extra
    if need > length(m.indices)
        resize!(m.indices, max(need, length(m.indices) * 2))
    end
    return nothing
end

@inline function _push_v!(m::MeshBuffer, x::Float32, y::Float32, u::Float32, v::Float32, col::UInt32, mode::Float32)::UInt32
    idx = Int(m.vcount)
    @inbounds m.vertices[idx + 1] = Vertex(x, y, u, v, col, mode)
    m.vcount = Int32(idx + 1)
    return UInt32(idx)
end

@inline function _push_tri!(m::MeshBuffer, i0::UInt32, i1::UInt32, i2::UInt32)::Nothing
    c = Int(m.icount)
    @inbounds begin
        m.indices[c + 1] = i0
        m.indices[c + 2] = i1
        m.indices[c + 3] = i2
    end
    m.icount = Int32(c + 3)
    return nothing
end

@inline function _flush_batch!(m::MeshBuffer)::Nothing
    cnt = m.icount - m.batch_start_idx
    cnt <= Int32(0) && return nothing
    b = Int(m.bcount) + 1
    if b > length(m.batches)
        resize!(m.batches, max(b, length(m.batches) * 2))
    end
    @inbounds m.batches[b] = BatchCmd(
        m.batch_start_idx, cnt,
        m.cur_clip_x, m.cur_clip_y, m.cur_clip_w, m.cur_clip_h,
        m.cur_rclip_param,
        m.cur_tex_slot, m.cur_has_clip, m.cur_blur_op
    )
    m.bcount = Int32(b)
    m.batch_start_idx = m.icount
    m.cur_blur_op = 0x00
    return nothing
end

@inline function _tess_quad!(m::MeshBuffer, x0::Float32, y0::Float32, x1::Float32, y1::Float32,
                             u0::Float32, v0::Float32, u1::Float32, v1::Float32,
                             col::UInt32, mode::Float32)::Nothing
    _ensure_verts!(m, 4)
    _ensure_indices!(m, 6)
    a = _push_v!(m, x0, y0, u0, v0, col, mode)
    b = _push_v!(m, x1, y0, u1, v0, col, mode)
    c = _push_v!(m, x1, y1, u1, v1, col, mode)
    d = _push_v!(m, x0, y1, u0, v1, col, mode)
    _push_tri!(m, a, b, c)
    _push_tri!(m, a, c, d)
    return nothing
end

@inline function _tess_rot_quad!(m::MeshBuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                                 u0::Float32, v0::Float32, u1::Float32, v1::Float32,
                                 angle::Float32, col::UInt32, mode::Float32)::Nothing
    if angle == 0.0f0
        return _tess_quad!(m, x, y, x + w, y + h, u0, v0, u1, v1, col, mode)
    end
    hw = w * 0.5f0
    hh = h * 0.5f0
    cx = x + hw
    cy = y + hh
    c = cos(angle)
    s = sin(angle)
    dx0 = -hw * c + hh * s
    dy0 = -hw * s - hh * c
    dx1 =  hw * c + hh * s
    dy1 =  hw * s - hh * c
    _ensure_verts!(m, 4)
    _ensure_indices!(m, 6)
    va = _push_v!(m, cx + dx0, cy + dy0, u0, v0, col, mode)
    vb = _push_v!(m, cx + dx1, cy + dy1, u1, v0, col, mode)
    vc = _push_v!(m, cx - dx0, cy - dy0, u1, v1, col, mode)
    vd = _push_v!(m, cx - dx1, cy - dy1, u0, v1, col, mode)
    _push_tri!(m, va, vb, vc)
    _push_tri!(m, va, vc, vd)
    return nothing
end

@inline function _tess_line!(m::MeshBuffer, x0::Float32, y0::Float32, x1::Float32, y1::Float32,
                             width::Float32, col::UInt32)::Nothing
    width <= 0.0f0 && return nothing
    dx = x1 - x0
    dy = y1 - y0
    len = sqrt(dx * dx + dy * dy)
    len < 1.0f-5 && return nothing
    hw = width * 0.5f0
    nx = (-dy / len) * hw
    ny = (dx / len) * hw
    _ensure_verts!(m, 4)
    _ensure_indices!(m, 6)
    a = _push_v!(m, x0 + nx, y0 + ny, 0.0f0, 0.0f0, col, 0.0f0)
    b = _push_v!(m, x1 + nx, y1 + ny, 0.0f0, 0.0f0, col, 0.0f0)
    c = _push_v!(m, x1 - nx, y1 - ny, 0.0f0, 0.0f0, col, 0.0f0)
    d = _push_v!(m, x0 - nx, y0 - ny, 0.0f0, 0.0f0, col, 0.0f0)
    _push_tri!(m, a, b, c)
    _push_tri!(m, a, c, d)
    return nothing
end

function _tess_fill_circle!(m::MeshBuffer, cx::Float32, cy::Float32, r::Float32, col::UInt32)::Nothing
    r <= 0.0f0 && return nothing
    segs = clamp(unsafe_trunc(Int, floor(r * 0.85f0)) + 12, 14, 48)
    _ensure_verts!(m, segs + 1)
    _ensure_indices!(m, segs * 3)
    center = _push_v!(m, cx, cy, 0.0f0, 0.0f0, col, 0.0f0)
    dtheta = 6.2831853f0 / Float32(segs)
    first_v = UInt32(m.vcount)
    for i in 0:(segs - 1)
        th = Float32(i) * dtheta
        _push_v!(m, cx + cos(th) * r, cy + sin(th) * r, 0.0f0, 0.0f0, col, 0.0f0)
    end
    for i in 0:(segs - 1)
        v0 = first_v + UInt32(i)
        v1 = first_v + UInt32(i + 1 == segs ? 0 : i + 1)
        _push_tri!(m, center, v0, v1)
    end
    return nothing
end

function _tess_stroke_circle!(m::MeshBuffer, cx::Float32, cy::Float32, r::Float32, width::Float32, col::UInt32)::Nothing
    (r <= 0.0f0 || width <= 0.0f0) && return nothing
    hw = width * 0.5f0
    r_in = max(r - hw, 0.0f0)
    r_out = r + hw
    segs = clamp(unsafe_trunc(Int, floor(r_out * 0.9f0)) + 16, 18, 64)
    _ensure_verts!(m, segs * 2)
    _ensure_indices!(m, segs * 6)
    dtheta = 6.2831853f0 / Float32(segs)
    base = UInt32(m.vcount)
    for i in 0:(segs - 1)
        th = Float32(i) * dtheta
        ct = cos(th); st = sin(th)
        _push_v!(m, cx + ct * r_in, cy + st * r_in, 0.0f0, 0.0f0, col, 0.0f0)
        _push_v!(m, cx + ct * r_out, cy + st * r_out, 0.0f0, 0.0f0, col, 0.0f0)
    end
    for i in 0:(segs - 1)
        j = (i + 1 == segs) ? 0 : (i + 1)
        in0  = base + UInt32(2 * i)
        out0 = base + UInt32(2 * i + 1)
        in1  = base + UInt32(2 * j)
        out1 = base + UInt32(2 * j + 1)
        _push_tri!(m, in0, out0, out1)
        _push_tri!(m, in0, out1, in1)
    end
    return nothing
end

function _tess_fill_rounded_rect!(m::MeshBuffer, x::Float32, y::Float32, w::Float32, h::Float32, rad::Float32, col::UInt32,
                                  sx::Float32 = 0.0f0, sy::Float32 = 0.0f0)::Nothing
    (w <= 0.0f0 || h <= 0.0f0) && return nothing
    if sx > 0.0f0 || sy > 0.0f0
        x, w = _px_snap_axis(x, w, sx)
        y, h = _px_snap_axis(y, h, sy)
        (w <= 0.0f0 || h <= 0.0f0) && return nothing
    end
    r = clamp(rad, 0.0f0, min(w * 0.5f0, h * 0.5f0))
    if r < 0.5f0
        _tess_quad!(m, x, y, x + w, y + h, 0.0f0, 0.0f0, 0.0f0, 0.0f0, col, 0.0f0)
        return nothing
    end
    arc = (sx > 0.0f0 || sy > 0.0f0) ?
          clamp(unsafe_trunc(Int, floor(r * max(sx, sy, 1.0f0) * 0.45f0)) + 4, 4, 24) :
          clamp(unsafe_trunc(Int, floor(r * 0.45f0)) + 4, 4, 12)
    n_ring = 4 * (arc + 1)
    _ensure_verts!(m, n_ring + 1)
    _ensure_indices!(m, n_ring * 3)
    center = _push_v!(m, x + w * 0.5f0, y + h * 0.5f0, 0.0f0, 0.0f0, col, 0.0f0)
    first_v = UInt32(m.vcount)
    # 4 corner centers in clockwise screen-space order: TR, BR, BL, TL
    corners = (
        (x + w - r, y + r,     -1.5707963f0), # top-right: -pi/2 .. 0
        (x + w - r, y + h - r,  0.0f0),       # bottom-right: 0 .. pi/2
        (x + r,     y + h - r,  1.5707963f0), # bottom-left: pi/2 .. pi
        (x + r,     y + r,      3.1415927f0), # top-left: pi .. 3pi/2
    )
    step = 1.5707963f0 / Float32(arc)
    for c_idx in 1:4
        cx, cy, a0 = corners[c_idx]
        for k in 0:arc
            ang = a0 + Float32(k) * step
            _push_v!(m, cx + cos(ang) * r, cy + sin(ang) * r, 0.0f0, 0.0f0, col, 0.0f0)
        end
    end
    for i in 0:(n_ring - 1)
        v0 = first_v + UInt32(i)
        v1 = first_v + UInt32(i + 1 == n_ring ? 0 : i + 1)
        _push_tri!(m, center, v0, v1)
    end
    return nothing
end

function _tess_stroke_rounded_rect!(m::MeshBuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                                    rad::Float32, width::Float32, col::UInt32,
                                    sx::Float32 = 0.0f0, sy::Float32 = 0.0f0)::Nothing
    (w <= 0.0f0 || h <= 0.0f0 || width <= 0.0f0) && return nothing
    if sx > 0.0f0 || sy > 0.0f0
        x, w = _px_snap_axis(x, w, sx)
        y, h = _px_snap_axis(y, h, sy)
        (w <= 0.0f0 || h <= 0.0f0) && return nothing
        s_stroke = (sx > 0.0f0 && sy > 0.0f0) ? min(sx, sy) : max(sx, sy)
        width = _px_snap_width(width, s_stroke)
    end
    r = clamp(rad, 0.0f0, min(w * 0.5f0, h * 0.5f0))
    hw = width * 0.5f0
    r_in = max(r - hw, 0.0f0)
    r_out = r + hw
    arc = (sx > 0.0f0 || sy > 0.0f0) ?
          clamp(unsafe_trunc(Int, floor(r * max(sx, sy, 1.0f0) * 0.45f0)) + 4, 4, 24) :
          clamp(unsafe_trunc(Int, floor(r * 0.45f0)) + 4, 4, 12)
    n_ring = 4 * (arc + 1)
    _ensure_verts!(m, n_ring * 2)
    _ensure_indices!(m, n_ring * 6)
    base = UInt32(m.vcount)
    corners = (
        (x + w - r, y + r,     -1.5707963f0),
        (x + w - r, y + h - r,  0.0f0),
        (x + r,     y + h - r,  1.5707963f0),
        (x + r,     y + r,      3.1415927f0),
    )
    step = 1.5707963f0 / Float32(arc)
    for c_idx in 1:4
        cx, cy, a0 = corners[c_idx]
        for k in 0:arc
            ang = a0 + Float32(k) * step
            ca = cos(ang); sa = sin(ang)
            _push_v!(m, cx + ca * r_in, cy + sa * r_in, 0.0f0, 0.0f0, col, 0.0f0)
            _push_v!(m, cx + ca * r_out, cy + sa * r_out, 0.0f0, 0.0f0, col, 0.0f0)
        end
    end
    for i in 0:(n_ring - 1)
        j = (i + 1 == n_ring) ? 0 : (i + 1)
        in0  = base + UInt32(2 * i)
        out0 = base + UInt32(2 * i + 1)
        in1  = base + UInt32(2 * j)
        out1 = base + UInt32(2 * j + 1)
        _push_tri!(m, in0, out0, out1)
        _push_tri!(m, in0, out1, in1)
    end
    return nothing
end

@inline function _grad_vertex_color(gp::_GradientParams, vx::Float32, vy::Float32)::UInt32
    return first(_gradient_eval_argb(gp, _gradient_t(gp, vx, vy)))
end

function _tess_fill_gradient_rect!(m::MeshBuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                                   rad::Float32, c0::ColorRGBA, c1::ColorRGBA,
                                   angle_q8::UInt8, sx::Float32, sy::Float32)::Nothing
    (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) ||
     w <= 0.0f0 || h <= 0.0f0 || !isfinite(x + w) || !isfinite(y + h)) && return nothing
    (color_a(c0) == 0x00000000 && color_a(c1) == 0x00000000) && return nothing

    x2, x2_end = sx > 0.0f0 ? _px_snap_span(x, x + w, sx) : (x, x + w)
    y2, y2_end = sy > 0.0f0 ? _px_snap_span(y, y + h, sy) : (y, y + h)
    w2 = x2_end - x2
    h2 = y2_end - y2
    (w2 <= 0.0f0 || h2 <= 0.0f0) && return nothing

    gp = _gradient_params(x2, y2, w2, h2, c0, c1, angle_q8)
    r = clamp(_glass_mag(rad), 0.0f0, min(w2 * 0.5f0, h2 * 0.5f0))
    if r < 0.5f0
        _ensure_verts!(m, 4)
        _ensure_indices!(m, 6)
        a = _push_v!(m, x2,     y2,     0.0f0, 0.0f0, _grad_vertex_color(gp, x2,     y2),     0.0f0)
        b = _push_v!(m, x2_end, y2,     0.0f0, 0.0f0, _grad_vertex_color(gp, x2_end, y2),     0.0f0)
        c = _push_v!(m, x2_end, y2_end, 0.0f0, 0.0f0, _grad_vertex_color(gp, x2_end, y2_end), 0.0f0)
        d = _push_v!(m, x2,     y2_end, 0.0f0, 0.0f0, _grad_vertex_color(gp, x2,     y2_end), 0.0f0)
        _push_tri!(m, a, b, c)
        _push_tri!(m, a, c, d)
        return nothing
    end

    arc = clamp(unsafe_trunc(Int, floor(r * 0.45f0)) + 4, 4, 12)
    n_ring = 4 * (arc + 1)
    _ensure_verts!(m, n_ring + 1)
    _ensure_indices!(m, n_ring * 3)
    ccol = first(_gradient_eval_argb(gp, 0.5f0))
    center = _push_v!(m, x2 + w2 * 0.5f0, y2 + h2 * 0.5f0, 0.0f0, 0.0f0, ccol, 0.0f0)
    first_v = UInt32(m.vcount)
    corners = (
        (x2 + w2 - r, y2 + r,      -1.5707963f0),
        (x2 + w2 - r, y2 + h2 - r,  0.0f0),
        (x2 + r,      y2 + h2 - r,  1.5707963f0),
        (x2 + r,      y2 + r,       3.1415927f0),
    )
    step = 1.5707963f0 / Float32(arc)
    for c_idx in 1:4
        cx, cy, a0 = corners[c_idx]
        for k in 0:arc
            ang = a0 + Float32(k) * step
            vx = cx + cos(ang) * r
            vy = cy + sin(ang) * r
            _push_v!(m, vx, vy, 0.0f0, 0.0f0, _grad_vertex_color(gp, vx, vy), 0.0f0)
        end
    end
    for i in 0:(n_ring - 1)
        v0 = first_v + UInt32(i)
        v1 = first_v + UInt32(i + 1 == n_ring ? 0 : i + 1)
        _push_tri!(m, center, v0, v1)
    end
    return nothing
end

function _tess_stroke_gradient_rounded_rect!(m::MeshBuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                                             rad::Float32, width::Float32, c0::ColorRGBA, c1::ColorRGBA,
                                             angle_q8::UInt8, sx::Float32, sy::Float32)::Nothing
    sw = _glass_mag(width)
    (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) ||
     w <= 0.0f0 || h <= 0.0f0 || !isfinite(x + w) || !isfinite(y + h) || sw <= 0.0f0) && return nothing
    (color_a(c0) == 0x00000000 && color_a(c1) == 0x00000000) && return nothing

    x2, w2 = _px_snap_axis(x, w, sx)
    y2, h2 = _px_snap_axis(y, h, sy)
    (w2 <= 0.0f0 || h2 <= 0.0f0) && return nothing
    s_stroke = (sx > 0.0f0 && sy > 0.0f0) ? min(sx, sy) : max(sx, sy)
    sw2 = _px_snap_width(sw, s_stroke)

    gp = _gradient_params(x2, y2, w2, h2, c0, c1, angle_q8)
    r = clamp(_glass_mag(rad), 0.0f0, min(w2 * 0.5f0, h2 * 0.5f0))
    hw = sw2 * 0.5f0
    r_in = max(r - hw, 0.0f0)
    r_out = r + hw
    arc = clamp(unsafe_trunc(Int, floor(r_out * 0.45f0)) + 4, 4, 12)
    n_ring = 4 * (arc + 1)
    _ensure_verts!(m, n_ring * 2)
    _ensure_indices!(m, n_ring * 6)
    base = UInt32(m.vcount)

    in_x0 = r >= hw ? (x2 + r)      : min(x2 + hw, x2 + w2 * 0.5f0)
    in_x1 = r >= hw ? (x2 + w2 - r) : max(x2 + w2 - hw, x2 + w2 * 0.5f0)
    in_y0 = r >= hw ? (y2 + r)      : min(y2 + hw, y2 + h2 * 0.5f0)
    in_y1 = r >= hw ? (y2 + h2 - r) : max(y2 + h2 - hw, y2 + h2 * 0.5f0)

    corners = (
        (x2 + w2 - r, y2 + r,      in_x1, in_y0, -1.5707963f0),
        (x2 + w2 - r, y2 + h2 - r, in_x1, in_y1,  0.0f0),
        (x2 + r,      y2 + h2 - r, in_x0, in_y1,  1.5707963f0),
        (x2 + r,      y2 + r,      in_x0, in_y0,  3.1415927f0),
    )
    step = 1.5707963f0 / Float32(arc)
    for c_idx in 1:4
        ocx, ocy, icx, icy, a0 = corners[c_idx]
        for k in 0:arc
            ang = a0 + Float32(k) * step
            ca = cos(ang); sa = sin(ang)
            vx_in = icx + ca * r_in; vy_in = icy + sa * r_in
            vx_out = ocx + ca * r_out; vy_out = ocy + sa * r_out
            _push_v!(m, vx_in,  vy_in,  0.0f0, 0.0f0, _grad_vertex_color(gp, vx_in,  vy_in),  0.0f0)
            _push_v!(m, vx_out, vy_out, 0.0f0, 0.0f0, _grad_vertex_color(gp, vx_out, vy_out), 0.0f0)
        end
    end
    for i in 0:(n_ring - 1)
        j = (i + 1 == n_ring) ? 0 : (i + 1)
        in0  = base + UInt32(2 * i)
        out0 = base + UInt32(2 * i + 1)
        in1  = base + UInt32(2 * j)
        out1 = base + UInt32(2 * j + 1)
        _push_tri!(m, in0, out0, out1)
        _push_tri!(m, in0, out1, in1)
    end
    return nothing
end

function _tess_sdf_shadow!(m::MeshBuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                           rad::Float32, blur::Float32, spread::Float32,
                           dx::Float32, dy::Float32, knockout::Bool, col::UInt32,
                           fb_w::Int32, fb_h::Int32)::Nothing
    color_a(ColorRGBA(col)) == 0x00000000 && return nothing
    (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) ||
     w <= 0.0f0 || h <= 0.0f0 || !isfinite(x + w) || !isfinite(y + h)) && return nothing
    (!isfinite(dx) || !isfinite(dy)) && return nothing
    (fb_w <= Int32(0) || fb_h <= Int32(0)) && return nothing

    sp = isfinite(spread) ? spread : 0.0f0
    hx = w * 0.5f0
    hy = h * 0.5f0
    shx = hx + sp
    shy = hy + sp
    (!isfinite(shx) || !isfinite(shy) || shx <= 0.0f0 || shy <= 0.0f0) && return nothing

    cx = x + hx
    cy = y + hy
    scx = cx + dx
    scy = cy + dy
    (!isfinite(scx) || !isfinite(scy)) && return nothing

    sigma = max(_glass_mag(blur) * 0.5f0, 1.0f-3)
    pad = 3.0f0 * sigma + 1.0f0
    qx0 = scx - shx - pad
    qy0 = scy - shy - pad
    qx1 = scx + shx + pad
    qy1 = scy + shy + pad

    if m.cur_has_clip
        clip_x0 = Float32(m.cur_clip_x)
        clip_x1 = Float32(m.cur_clip_x + m.cur_clip_w)
        clip_y0 = Float32(fb_h - (m.cur_clip_y + m.cur_clip_h))
        clip_y1 = Float32(fb_h - m.cur_clip_y)
    else
        clip_x0 = 0.0f0
        clip_y0 = 0.0f0
        clip_x1 = Float32(fb_w)
        clip_y1 = Float32(fb_h)
    end
    qx0 = isfinite(qx0) ? max(qx0, clip_x0) : clip_x0
    qy0 = isfinite(qy0) ? max(qy0, clip_y0) : clip_y0
    qx1 = isfinite(qx1) ? min(qx1, clip_x1) : clip_x1
    qy1 = isfinite(qy1) ? min(qy1, clip_y1) : clip_y1
    (qx0 >= qx1 || qy0 >= qy1) && return nothing

    r = clamp(_glass_mag(rad), 0.0f0, min(hx, hy))
    flags = knockout ? SDF_FLAG_KNOCKOUT : 0.0f0
    pidx = _push_sdf_param!(m, SdfParams(cx, cy, hx, hy, r, sigma, sp, flags, dx, dy, 0.0f0, 0.0f0))
    pidx < Int32(0) && return nothing

    _tess_quad!(m, qx0, qy0, qx1, qy1, 0.0f0, 0.0f0, 1.0f0, 1.0f0, col, _sdf_mode_encode(pidx))
    return nothing
end

function _tess_backdrop_blur!(m::MeshBuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                              rad::Float32, blur::Float32, grain::Float32, col::UInt32,
                              flags::UInt8, sat_u8::UInt8, fallback_alpha::UInt8,
                              fb_w::Int32, fb_h::Int32)::Nothing
    (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) ||
     w <= 0.0f0 || h <= 0.0f0 || !isfinite(x + w) || !isfinite(y + h)) && return nothing
    (fb_w <= Int32(0) || fb_h <= Int32(0)) && return nothing

    hx = w * 0.5f0
    hy = h * 0.5f0
    cx = x + hx
    cy = y + hy
    (!isfinite(hx) || !isfinite(hy) || !isfinite(cx) || !isfinite(cy)) && return nothing

    if m.cur_has_clip
        clip_x0 = Float32(m.cur_clip_x)
        clip_x1 = Float32(m.cur_clip_x + m.cur_clip_w)
        clip_y0 = Float32(fb_h - (m.cur_clip_y + m.cur_clip_h))
        clip_y1 = Float32(fb_h - m.cur_clip_y)
    else
        clip_x0 = 0.0f0
        clip_y0 = 0.0f0
        clip_x1 = Float32(fb_w)
        clip_y1 = Float32(fb_h)
    end
    qx0 = max(x, clip_x0)
    qy0 = max(y, clip_y0)
    qx1 = min(x + w, clip_x1)
    qy1 = min(y + h, clip_y1)
    (qx0 >= qx1 || qy0 >= qy1) && return nothing

    want_reuse = (flags & GLASS_FLAG_REUSE) != 0x00
    can_reuse = want_reuse && (m.blur_count > Int32(0))

    if !can_reuse && m.blur_count >= MAX_BACKDROP_BLURS
        m.blur_fallback_count += Int32(1)
        if fallback_alpha != 0x00
            fb_col = (col & 0x00ffffff) | (UInt32(fallback_alpha) << 24)
            _tess_fill_rounded_rect!(m, x, y, w, h, _glass_mag(rad), fb_col)
        end
        return nothing
    end

    pidx = _push_sdf_param!(m, _pack_backdrop_sdf_params(x, y, w, h, rad, sat_u8, grain, fallback_alpha))
    if pidx < Int32(0)
        m.blur_fallback_count += Int32(1)
        if fallback_alpha != 0x00
            fb_col = (col & 0x00ffffff) | (UInt32(fallback_alpha) << 24)
            _tess_fill_rounded_rect!(m, x, y, w, h, _glass_mag(rad), fb_col)
        end
        return nothing
    end

    if can_reuse
        idx = Int(m.blur_count)
        prev = @inbounds m.blur_ops[idx]
        @inbounds m.blur_ops[idx] = BlurOp(
            min(prev.x0, qx0), min(prev.y0, qy0),
            max(prev.x1, qx1), max(prev.y1, qy1),
            prev.blur_radius, prev.levels, prev.reuse_count + Int32(1)
        )
        m.blur_reuse_count += Int32(1)
        _tess_quad!(m, qx0, qy0, qx1, qy1, 0.0f0, 0.0f0, 1.0f0, 1.0f0, col, _sdf_blur_mode_encode(pidx))
        return nothing
    end

    _flush_batch!(m)
    quality = (flags >> GLASS_BLUR_QUALITY_SHIFT) & 0x03
    blur_r = _glass_mag(blur)
    levels = _blur_select_levels(blur_r, quality)
    cnt = m.blur_count
    @inbounds m.blur_ops[Int(cnt) + 1] = BlurOp(qx0, qy0, qx1, qy1, blur_r, levels, Int32(0))
    m.blur_count = cnt + Int32(1)
    m.cur_blur_op = UInt8(m.blur_count)
    _tess_quad!(m, qx0, qy0, qx1, qy1, 0.0f0, 0.0f0, 1.0f0, 1.0f0, col, _sdf_blur_mode_encode(pidx))
    return nothing
end

function _tess_bitmap_glyph!(m::MeshBuffer, gx::Float32, gy::Float32, scale::Float32, code::UInt8, col::UInt32)::Nothing
    bits = glyph_bitmap(code)
    bits == UInt64(0) && return nothing
    sc = Float32(max(unsafe_trunc(Int32, floor(scale + 0.5f0)), Int32(1)))
    bx = floor(gx + 0.5f0)
    by = floor(gy + 0.5f0)
    for row in 0:6
        rshift = row * 5
        py = by + Float32(row) * sc
        for col_i in 0:4
            if ((bits >> (rshift + col_i)) & UInt64(1)) != UInt64(0)
                px = bx + Float32(col_i) * sc
                _tess_quad!(m, px, py, px + sc, py + sc, 0.0f0, 0.0f0, 0.0f0, 0.0f0, col, 0.0f0)
            end
        end
    end
    return nothing
end

@inline function _set_rounded_clip_gl!(mesh::MeshBuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                                       rad::Float32, fb_w::Int32, fb_h::Int32)::Nothing
    rbox = _rounded_clip_bbox(x, y, w, h, fb_w, fb_h)
    eff = mesh.cur_has_rect_clip ? _intersect_clip(mesh.cur_rect_clip, rbox) : rbox
    new_cx = eff.x0
    new_cw = eff.x1 - eff.x0
    new_ch = eff.y1 - eff.y0
    new_cy = max(fb_h - eff.y1, Int32(0))

    hx = w * 0.5f0
    hy = h * 0.5f0
    cx = x + hx
    cy = y + hy
    valid_sdf = isfinite(x) && isfinite(y) && isfinite(w) && isfinite(h) &&
                w > 0.0f0 && h > 0.0f0 &&
                isfinite(cx) && isfinite(cy) && isfinite(hx) && isfinite(hy)

    if valid_sdf
        p = _pack_rclip_sdf_params(x, y, w, h, rad)
        if mesh.cur_has_rclip && mesh.cur_rclip_param >= Int32(0) &&
           mesh.cur_rclip_params == p &&
           mesh.cur_has_clip &&
           mesh.cur_clip_x == new_cx && mesh.cur_clip_y == new_cy &&
           mesh.cur_clip_w == new_cw && mesh.cur_clip_h == new_ch
            return nothing
        end
        _flush_batch!(mesh)
        mesh.cur_has_rclip = true
        mesh.cur_rclip_bbox = rbox
        mesh.cur_rclip_params = p
        mesh.cur_rclip_param = _push_sdf_param!(mesh, p) # -1 on overflow (+ increments sdf_overflow_count)
        mesh.cur_clip_x = new_cx
        mesh.cur_clip_y = new_cy
        mesh.cur_clip_w = new_cw
        mesh.cur_clip_h = new_ch
        mesh.cur_has_clip = true
    else
        if mesh.cur_has_rclip && mesh.cur_rclip_param == Int32(-1) &&
           mesh.cur_has_clip &&
           mesh.cur_clip_x == new_cx && mesh.cur_clip_y == new_cy &&
           mesh.cur_clip_w == new_cw && mesh.cur_clip_h == new_ch
            return nothing
        end
        _flush_batch!(mesh)
        mesh.cur_has_rclip = true
        mesh.cur_rclip_bbox = rbox
        mesh.cur_rclip_params = _ZERO_SDF_PARAMS
        mesh.cur_rclip_param = Int32(-1)
        mesh.cur_clip_x = new_cx
        mesh.cur_clip_y = new_cy
        mesh.cur_clip_w = new_cw
        mesh.cur_clip_h = new_ch
        mesh.cur_has_clip = true
    end
    return nothing
end

"""
    tessellate!(mesh::MeshBuffer, list::DrawList, atlas::SDFFontAtlas, fb_w::Int32, fb_h::Int32)

Tessellate an entire [`DrawList`](@ref) into indexed triangles and scissor batches inside `mesh`
(`0 B/frame` steady-state allocation). Dispatches on the exact same [`DrawCommand`](@ref) stream
used by the CPU software rasterizer.

Rounded clip (`CMD_SET_ROUNDED_CLIP`) limitation (ADR-0015 D5): nesting is non-stacking—the
innermost rounded clip wins and its bounding box is intersected with the active rect scissor
(`CMD_SET_CLIP`), not with an outer rounded clip. If the `SdfParams` table (`4096` entries)
overflows, `rclip_param` falls back to `-1` (rect scissor only) and increments
`mesh.sdf_overflow_count`.
"""
function tessellate!(mesh::MeshBuffer, list::DrawList, atlas::SDFFontAtlas, fb_w::Int32, fb_h::Int32)::Nothing
    return _tessellate_impl!(mesh, list, atlas, fb_w, fb_h, 0.0f0, 0.0f0)
end

"""
    tessellate!(mesh::MeshBuffer, list::DrawList, atlas::SDFFontAtlas, fb_w::Int32, fb_h::Int32, sx::Float32, sy::Float32)

Same as the 5-argument method, but snap SDF glyph pen origins and fill/stroke rect edges to
physical pixels, where `sx`/`sy` are the drawable-to-logical pixel ratios. A coordinate `v`
becomes `round(v * s) / s`; positive stroke widths become `max(round(t * s), 1) / s`, and a
non-empty rect never snaps to zero size. A non-finite or non-positive `sx`/`sy` disables
snapping on that axis (`0 B/frame`).
"""
function tessellate!(mesh::MeshBuffer, list::DrawList, atlas::SDFFontAtlas, fb_w::Int32, fb_h::Int32,
                     sx::Float32, sy::Float32)::Nothing
    return _tessellate_impl!(mesh, list, atlas, fb_w, fb_h, _px_snap_scale(sx), _px_snap_scale(sy))
end

# Physical-pixel snapping. A scale of 0 means "do not snap", so the 5-arg
# tessellate! (scale 0) keeps its exact fractional output.
@inline _px_snap_scale(s::Float32)::Float32 = (isfinite(s) && s > 0.0f0) ? s : 0.0f0

@inline function _px_snap(v::Float32, s::Float32)::Float32
    s > 0.0f0 || return v
    return round(v * s) / s
end

@inline function _px_snap_width(t::Float32, s::Float32)::Float32
    (s > 0.0f0 && t > 0.0f0) || return t
    return max(round(t * s), 1.0f0) / s
end

# Snap both edges of a span; a non-empty span keeps at least one physical pixel.
@inline function _px_snap_span(a::Float32, b::Float32, s::Float32)::Tuple{Float32, Float32}
    s > 0.0f0 || return (a, b)
    a2 = _px_snap(a, s)
    b2 = _px_snap(b, s)
    if b > a && b2 <= a2
        b2 = a2 + 1.0f0 / s
    end
    return (a2, b2)
end

# Origin and length of a rect axis after snapping both edges. Unsnapped input is
# returned bit-for-bit, so the 5-arg path never re-derives the length.
@inline function _px_snap_axis(a::Float32, len::Float32, s::Float32)::Tuple{Float32, Float32}
    s > 0.0f0 || return (a, len)
    a2, b2 = _px_snap_span(a, a + len, s)
    return (a2, b2 - a2)
end

function _tessellate_impl!(mesh::MeshBuffer, list::DrawList, atlas::SDFFontAtlas, fb_w::Int32, fb_h::Int32,
                           sx::Float32, sy::Float32, use_r8::Bool = true)::Nothing
    reset_mesh!(mesh)
    n = Int(list.count)
    cmds = list.commands
    @inbounds for i in 1:n
        cmd = cmds[i]
        k = cmd.kind
        k == CMD_SCROLL_HINT && continue
        col = cmd.color.argb
        if k == CMD_IMAGE_QUAD
            color_a(cmd.color) == 0x00000000 && continue
            slot = UInt16(cmd.extra) | (UInt16(cmd._pad1) << 8)
            if mesh.cur_tex_slot != slot
                _flush_batch!(mesh)
                mesh.cur_tex_slot = slot
            end
            _tess_quad!(mesh, cmd.p0, cmd.p1, cmd.p0 + cmd.p2, cmd.p1 + cmd.p3,
                        0.0f0, 0.0f0, 1.0f0, 1.0f0, col, 2.0f0)
            continue
        elseif k == CMD_SPRITE_QUAD
            color_a(cmd.color) == 0x00000000 && continue
            slot = UInt16(cmd.extra) | (UInt16(cmd._pad1) << 8)
            if mesh.cur_tex_slot != slot
                _flush_batch!(mesh)
                mesh.cur_tex_slot = slot
            end
            u0, v0 = _unpack_uv_pair(cmd.p4)
            u1, v1 = _unpack_uv_pair(cmd.p5)
            _tess_rot_quad!(mesh, cmd.p0, cmd.p1, cmd.p2, cmd.p3,
                            u0, v0, u1, v1, cmd.aux, col, 2.0f0)
            continue
        elseif k != CMD_SET_CLIP && k != CMD_RESET_CLIP && k != CMD_SET_ROUNDED_CLIP && mesh.cur_tex_slot != UInt16(0)
            _flush_batch!(mesh)
            mesh.cur_tex_slot = UInt16(0)
        end
        if k == CMD_FILL_RECT
            color_a(cmd.color) == 0x00000000 && continue
            fx0, fx1 = _px_snap_span(cmd.p0, cmd.p0 + cmd.p2, sx)
            fy0, fy1 = _px_snap_span(cmd.p1, cmd.p1 + cmd.p3, sy)
            _tess_quad!(mesh, fx0, fy0, fx1, fy1,
                        0.0f0, 0.0f0, 0.0f0, 0.0f0, col, 0.0f0)
        elseif k == CMD_STROKE_RECT
            color_a(cmd.color) == 0x00000000 && continue
            # tx is the width of the vertical bars (x axis), ty of the horizontal bars.
            tx = _px_snap_width(cmd.aux, sx)
            ty = _px_snap_width(cmd.aux, sy)
            x, w = _px_snap_axis(cmd.p0, cmd.p2, sx)
            y, h = _px_snap_axis(cmd.p1, cmd.p3, sy)
            _tess_quad!(mesh, x, y, x + w, y + min(ty, h), 0.0f0, 0.0f0, 0.0f0, 0.0f0, col, 0.0f0)
            if h > 2.0f0 * ty
                _tess_quad!(mesh, x, y + h - ty, x + w, y + h, 0.0f0, 0.0f0, 0.0f0, 0.0f0, col, 0.0f0)
                _tess_quad!(mesh, x, y + ty, x + min(tx, w), y + h - ty, 0.0f0, 0.0f0, 0.0f0, 0.0f0, col, 0.0f0)
                if w > 2.0f0 * tx
                    _tess_quad!(mesh, x + w - tx, y + ty, x + w, y + h - ty, 0.0f0, 0.0f0, 0.0f0, 0.0f0, col, 0.0f0)
                end
            end
        elseif k == CMD_FILL_ROUNDED_RECT
            color_a(cmd.color) == 0x00000000 && continue
            _tess_fill_rounded_rect!(mesh, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.aux, col, sx, sy)
        elseif k == CMD_STROKE_ROUNDED_RECT
            color_a(cmd.color) == 0x00000000 && continue
            _tess_stroke_rounded_rect!(mesh, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.p4, cmd.aux, col, sx, sy)
        elseif k == CMD_FILL_CIRCLE
            color_a(cmd.color) == 0x00000000 && continue
            _tess_fill_circle!(mesh, cmd.p0, cmd.p1, cmd.p2, col)
        elseif k == CMD_STROKE_CIRCLE
            color_a(cmd.color) == 0x00000000 && continue
            _tess_stroke_circle!(mesh, cmd.p0, cmd.p1, cmd.p2, cmd.aux, col)
        elseif k == CMD_STROKE_LINE
            color_a(cmd.color) == 0x00000000 && continue
            if (sx > 0.0f0 || sy > 0.0f0) && cmd.aux > 0.0f0 && (cmd.p0 == cmd.p2 || cmd.p1 == cmd.p3)
                if cmd.p0 == cmd.p2
                    w_px = _px_snap_width(cmd.aux, sx)
                    x_lo = sx > 0.0f0 ? _px_snap(cmd.p0 - w_px * 0.5f0, sx) : (cmd.p0 - w_px * 0.5f0)
                    y_lo, y_hi = _px_snap_span(min(cmd.p1, cmd.p3), max(cmd.p1, cmd.p3), sy)
                    _tess_quad!(mesh, x_lo, y_lo, x_lo + w_px, y_hi, 0.0f0, 0.0f0, 0.0f0, 0.0f0, col, 0.0f0)
                else
                    w_px = _px_snap_width(cmd.aux, sy)
                    y_lo = sy > 0.0f0 ? _px_snap(cmd.p1 - w_px * 0.5f0, sy) : (cmd.p1 - w_px * 0.5f0)
                    x_lo, x_hi = _px_snap_span(min(cmd.p0, cmd.p2), max(cmd.p0, cmd.p2), sx)
                    _tess_quad!(mesh, x_lo, y_lo, x_hi, y_lo + w_px, 0.0f0, 0.0f0, 0.0f0, 0.0f0, col, 0.0f0)
                end
            else
                _tess_line!(mesh, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.aux, col)
            end
        elseif k == CMD_FILL_TRIANGLE
            color_a(cmd.color) == 0x00000000 && continue
            _ensure_verts!(mesh, 3)
            _ensure_indices!(mesh, 3)
            a = _push_v!(mesh, cmd.p0, cmd.p1, 0.0f0, 0.0f0, col, 0.0f0)
            b = _push_v!(mesh, cmd.p2, cmd.p3, 0.0f0, 0.0f0, col, 0.0f0)
            c = _push_v!(mesh, cmd.p4, cmd.p5, 0.0f0, 0.0f0, col, 0.0f0)
            _push_tri!(mesh, a, b, c)
        elseif k == CMD_STROKE_TRIANGLE
            color_a(cmd.color) == 0x00000000 && continue
            _tess_line!(mesh, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.aux, col)
            _tess_line!(mesh, cmd.p2, cmd.p3, cmd.p4, cmd.p5, cmd.aux, col)
            _tess_line!(mesh, cmd.p4, cmd.p5, cmd.p0, cmd.p1, cmd.aux, col)
        elseif k == CMD_GLYPH
            color_a(cmd.color) == 0x00000000 && continue
            _tess_bitmap_glyph!(mesh, cmd.p0, cmd.p1, cmd.aux, cmd.extra, col)
        elseif k == CMD_SDF_GLYPH
            (color_a(cmd.color) == 0x00000000 || !atlas.loaded) && continue
            if use_r8 && sx > 0.0f0 && sy > 0.0f0 && abs(sx - sy) <= 0.02f0
                px = _r8_target_px(cmd.aux * 0.5f0 * (sx + sy))
                if px > Int32(0)
                    rm = _r8_glyph_metric!(atlas, cmd.extra, cmd._pad1, px, true)
                    if rm.valid
                        pen_px = round(cmd.p0 * sx)
                        pen_py = round(cmd.p1 * sy)
                        x0 = (pen_px + rm.bearing_x) / sx
                        y0 = (pen_py - rm.bearing_y) / sy
                        x1 = (pen_px + rm.bearing_x + Float32(rm.pw)) / sx
                        y1 = (pen_py - rm.bearing_y + Float32(rm.ph)) / sy
                        _tess_quad!(mesh, x0, y0, x1, y1, rm.u0, rm.v0, rm.u1, rm.v1, col, 3.0f0)
                        continue
                    elseif _r8_cache_lookup(atlas.cache.r8, cmd.extra, cmd._pad1, px) > Int32(0)
                        continue
                    end
                end
            end
            gm = glyph_metric(atlas, cmd.extra, cmd._pad1)
            !gm.valid && continue
            sc = cmd.aux / atlas.base_px
            x0 = _px_snap(cmd.p0, sx) + gm.bearing_x * sc
            y0 = _px_snap(cmd.p1, sy) - gm.bearing_y * sc
            x1 = x0 + Float32(gm.pw) * sc
            y1 = y0 + Float32(gm.ph) * sc
            _tess_quad!(mesh, x0, y0, x1, y1, gm.u0, gm.v0, gm.u1, gm.v1, col, 1.0f0)
        elseif k == CMD_SET_CLIP
            cx = clamp(unsafe_trunc(Int32, floor(cmd.p0)), Int32(0), fb_w)
            cy = clamp(unsafe_trunc(Int32, floor(cmd.p1)), Int32(0), fb_h)
            cw = clamp(unsafe_trunc(Int32, ceil(cmd.p2)), Int32(0), fb_w - cx)
            ch = clamp(unsafe_trunc(Int32, ceil(cmd.p3)), Int32(0), fb_h - cy)
            rect_clip = ClipRect(cx, cy, cx + cw, cy + ch)
            if mesh.cur_has_rclip
                eff = _intersect_clip(rect_clip, mesh.cur_rclip_bbox)
                new_cx = eff.x0
                new_cy = max(fb_h - eff.y1, Int32(0))
                new_cw = eff.x1 - eff.x0
                new_ch = eff.y1 - eff.y0
            else
                # OpenGL glScissor uses bottom-left origin!
                new_cx = cx
                new_cy = max(fb_h - (cy + ch), Int32(0))
                new_cw = cw
                new_ch = ch
            end
            if !mesh.cur_has_clip || mesh.cur_clip_x != new_cx || mesh.cur_clip_y != new_cy ||
               mesh.cur_clip_w != new_cw || mesh.cur_clip_h != new_ch
                _flush_batch!(mesh)
            end
            mesh.cur_rect_clip = rect_clip
            mesh.cur_has_rect_clip = true
            mesh.cur_clip_x = new_cx
            mesh.cur_clip_y = new_cy
            mesh.cur_clip_w = new_cw
            mesh.cur_clip_h = new_ch
            mesh.cur_has_clip = true
        elseif k == CMD_SET_ROUNDED_CLIP
            _set_rounded_clip_gl!(mesh, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.aux, fb_w, fb_h)
        elseif k == CMD_RESET_CLIP
            if mesh.cur_has_clip || mesh.cur_has_rect_clip || mesh.cur_has_rclip
                _flush_batch!(mesh)
            end
            mesh.cur_has_clip = false
            mesh.cur_has_rect_clip = false
            mesh.cur_has_rclip = false
            mesh.cur_rclip_param = Int32(-1)
            mesh.cur_rclip_params = _ZERO_SDF_PARAMS
            zero_clip = ClipRect(Int32(0), Int32(0), Int32(0), Int32(0))
            mesh.cur_rect_clip = zero_clip
            mesh.cur_rclip_bbox = zero_clip
        elseif k == CMD_FILL_GRADIENT_RECT
            _tess_fill_gradient_rect!(mesh, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.p4,
                                       cmd.color, _f32_to_color(cmd.p5), cmd.extra, sx, sy)
        elseif k == CMD_STROKE_GRADIENT_ROUNDED_RECT
            _tess_stroke_gradient_rounded_rect!(mesh, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.p4, cmd.aux,
                                                 cmd.color, _f32_to_color(cmd.p5), cmd.extra, sx, sy)
        elseif k == CMD_DROP_SHADOW
            _tess_sdf_shadow!(mesh, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.aux, cmd.p4, cmd.p5,
                              _unpack_i8_px(cmd._pad1), _unpack_i8_px(cmd._pad2),
                              (cmd.extra & GLASS_FLAG_KNOCKOUT) != 0x00, col, fb_w, fb_h)
        elseif k == CMD_GLOW_RECT
            _tess_sdf_shadow!(mesh, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.aux, cmd.p4, cmd.p5,
                              0.0f0, 0.0f0,
                              (cmd.extra & GLASS_FLAG_KNOCKOUT) != 0x00, col, fb_w, fb_h)
        elseif k == CMD_BLUR_BACKDROP
            _tess_backdrop_blur!(mesh, cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.aux, cmd.p4, cmd.p5,
                                 col, cmd.extra, cmd._pad1, cmd._pad2, fb_w, fb_h)
        end
    end
    _flush_batch!(mesh)
    return nothing
end

# ---------------------------------------------------------------------------
# OpenGL 3.3 Core Function Pointer Table & Driver Shell
# ---------------------------------------------------------------------------

"""
    GLProcs

`isbits` table of OpenGL 3.3 Core function pointers loaded dynamically via `SDL_GL_GetProcAddress`.

# Stable fields

None. The backend loads this table. Application code does not call through it.

# Do not read or construct positionally

Every field is a raw function pointer. Do not build a `GLProcs` by field position.
"""
struct GLProcs
    glViewport::Ptr{Cvoid}
    glClearColor::Ptr{Cvoid}
    glClear::Ptr{Cvoid}
    glEnable::Ptr{Cvoid}
    glDisable::Ptr{Cvoid}
    glBlendFunc::Ptr{Cvoid}
    glScissor::Ptr{Cvoid}
    glFinish::Ptr{Cvoid}
    glGenVertexArrays::Ptr{Cvoid}
    glBindVertexArray::Ptr{Cvoid}
    glDeleteVertexArrays::Ptr{Cvoid}
    glGenBuffers::Ptr{Cvoid}
    glBindBuffer::Ptr{Cvoid}
    glBufferData::Ptr{Cvoid}
    glDeleteBuffers::Ptr{Cvoid}
    glEnableVertexAttribArray::Ptr{Cvoid}
    glVertexAttribPointer::Ptr{Cvoid}
    glCreateShader::Ptr{Cvoid}
    glShaderSource::Ptr{Cvoid}
    glCompileShader::Ptr{Cvoid}
    glGetShaderiv::Ptr{Cvoid}
    glDeleteShader::Ptr{Cvoid}
    glCreateProgram::Ptr{Cvoid}
    glAttachShader::Ptr{Cvoid}
    glLinkProgram::Ptr{Cvoid}
    glGetProgramiv::Ptr{Cvoid}
    glUseProgram::Ptr{Cvoid}
    glDeleteProgram::Ptr{Cvoid}
    glGetUniformLocation::Ptr{Cvoid}
    glUniform2f::Ptr{Cvoid}
    glUniform1i::Ptr{Cvoid}
    glDrawElements::Ptr{Cvoid}
    glGenTextures::Ptr{Cvoid}
    glBindTexture::Ptr{Cvoid}
    glDeleteTextures::Ptr{Cvoid}
    glTexParameteri::Ptr{Cvoid}
    glTexImage2D::Ptr{Cvoid}
    glTexSubImage2D::Ptr{Cvoid}
    glReadPixels::Ptr{Cvoid}
    glActiveTexture::Ptr{Cvoid}
    glPixelStorei::Ptr{Cvoid}
    glGenFramebuffers::Ptr{Cvoid}
    glBindFramebuffer::Ptr{Cvoid}
    glDeleteFramebuffers::Ptr{Cvoid}
    glFramebufferTexture2D::Ptr{Cvoid}
    glCheckFramebufferStatus::Ptr{Cvoid}
    glBlitFramebuffer::Ptr{Cvoid}
    glDrawArrays::Ptr{Cvoid}
    glUniform1f::Ptr{Cvoid}
    glUniform4f::Ptr{Cvoid}
    glGetIntegerv::Ptr{Cvoid}
    glIsEnabled::Ptr{Cvoid}
end

function _gl_proc(name::String)::Ptr{Cvoid}
    p = @_sdl_ccall(:SDL_GL_GetProcAddress, Ptr{Cvoid}, (Cstring,), name)
    p == C_NULL && error("SDL_GL_GetProcAddress failed")
    return p
end

function load_gl_procs()::GLProcs
    GLProcs(
        _gl_proc("glViewport"),
        _gl_proc("glClearColor"),
        _gl_proc("glClear"),
        _gl_proc("glEnable"),
        _gl_proc("glDisable"),
        _gl_proc("glBlendFunc"),
        _gl_proc("glScissor"),
        _gl_proc("glFinish"),
        _gl_proc("glGenVertexArrays"),
        _gl_proc("glBindVertexArray"),
        _gl_proc("glDeleteVertexArrays"),
        _gl_proc("glGenBuffers"),
        _gl_proc("glBindBuffer"),
        _gl_proc("glBufferData"),
        _gl_proc("glDeleteBuffers"),
        _gl_proc("glEnableVertexAttribArray"),
        _gl_proc("glVertexAttribPointer"),
        _gl_proc("glCreateShader"),
        _gl_proc("glShaderSource"),
        _gl_proc("glCompileShader"),
        _gl_proc("glGetShaderiv"),
        _gl_proc("glDeleteShader"),
        _gl_proc("glCreateProgram"),
        _gl_proc("glAttachShader"),
        _gl_proc("glLinkProgram"),
        _gl_proc("glGetProgramiv"),
        _gl_proc("glUseProgram"),
        _gl_proc("glDeleteProgram"),
        _gl_proc("glGetUniformLocation"),
        _gl_proc("glUniform2f"),
        _gl_proc("glUniform1i"),
        _gl_proc("glDrawElements"),
        _gl_proc("glGenTextures"),
        _gl_proc("glBindTexture"),
        _gl_proc("glDeleteTextures"),
        _gl_proc("glTexParameteri"),
        _gl_proc("glTexImage2D"),
        _gl_proc("glTexSubImage2D"),
        _gl_proc("glReadPixels"),
        _gl_proc("glActiveTexture"),
        _gl_proc("glPixelStorei"),
        _gl_proc("glGenFramebuffers"),
        _gl_proc("glBindFramebuffer"),
        _gl_proc("glDeleteFramebuffers"),
        _gl_proc("glFramebufferTexture2D"),
        _gl_proc("glCheckFramebufferStatus"),
        _gl_proc("glBlitFramebuffer"),
        _gl_proc("glDrawArrays"),
        _gl_proc("glUniform1f"),
        _gl_proc("glUniform4f"),
        _gl_proc("glGetIntegerv"),
        _gl_proc("glIsEnabled"),
    )
end

const _GL_VERT_SRC        = gpu_shader_source(GPU_SHADER_MAIN_VERT, GPU_SHADER_GL330)
const _GL_FRAG_SRC        = gpu_shader_source(GPU_SHADER_MAIN_FRAG, GPU_SHADER_GL330)
const _GL_KAWASE_VERT_SRC = gpu_shader_source(GPU_SHADER_KAWASE_VERT, GPU_SHADER_GL330)
const _GL_KAWASE_FRAG_SRC = gpu_shader_source(GPU_SHADER_KAWASE_FRAG, GPU_SHADER_GL330)

"""
    GLBackend

OpenGL 3.3 Core rendering backend (SDL2 GL context, shader program, VAO/VBO/EBO,
SDF font atlas texture, and [`MeshBuffer`](@ref)). Create via [`gl_create_backend`](@ref)
and destroy via [`gl_destroy!`](@ref).

# Stable fields

None. Create with [`gl_create_backend`](@ref), draw with [`tessellate!`](@ref) and [`execute!`](@ref), and destroy with [`gl_destroy!`](@ref).

# Do not read or construct positionally

Window pointers, GL object names, uniform locations, and scratch buffers are driver state. Do not read them and do not build a `GLBackend` by field position. New state belongs in an internal side table, not a new field.
"""
mutable struct GLBackend
    window::Ptr{Cvoid}
    context::Ptr{Cvoid}
    procs::GLProcs
    program::UInt32
    vao::UInt32
    vbo::UInt32
    ebo::UInt32
    atlas_tex::UInt32
    sdf_tex::UInt32
    u_viewport::Cint
    u_atlas::Cint
    u_image::Cint
    u_sdf_params::Cint
    u_backdrop::Cint
    u_backdrop_ready::Cint
    u_rclip_param::Cint
    img_gl_ids::Vector{UInt32}
    img_w::Vector{Int32}
    img_h::Vector{Int32}
    img_ver::Vector{UInt64}
    img_objid::Vector{UInt}
    width::Int32
    height::Int32
    drawable_width::Int32
    drawable_height::Int32
    dpi_scale::Float32
    mesh::MeshBuffer
    atlas::SDFFontAtlas
    font_dirty_version::UInt32
    glass_pool::GLGlassPool
    event_buf::Vector{UInt8}
end

const _NULL_GL_PROCS = GLProcs(ntuple(_ -> C_NULL, fieldcount(GLProcs))...)

mutable struct _GLR8ExtTable
    keys::Vector{UInt}
    r8_tex::Vector{UInt32}
    u_r8_atlas::Vector{Cint}
    version::Vector{UInt32}
    w::Vector{Int32}
    h::Vector{Int32}
    count::Int
end

const _GL_R8_EXT = _GLR8ExtTable(
    zeros(UInt, _SIDE_TABLE_INIT_CAP),
    zeros(UInt32, _SIDE_TABLE_INIT_CAP),
    fill(Cint(-1), _SIDE_TABLE_INIT_CAP),
    zeros(UInt32, _SIDE_TABLE_INIT_CAP),
    zeros(Int32, _SIDE_TABLE_INIT_CAP),
    zeros(Int32, _SIDE_TABLE_INIT_CAP),
    0,
)

@inline function _gl_r8_find(k::UInt)::Int
    t = _GL_R8_EXT
    keys = t.keys
    cap = length(keys)
    mask = cap - 1
    idx0 = Int(k & UInt(mask))
    @inbounds for _ in 1:cap
        tk = keys[idx0 + 1]
        tk == k && return idx0 + 1
        tk == UInt(0) && return 0
        idx0 = (idx0 + 1) & mask
    end
    return 0
end

function _gl_r8_grow!()::Nothing
    t = _GL_R8_EXT
    old_keys = t.keys
    old_cap = length(old_keys)
    new_cap = old_cap * 2
    new_mask = new_cap - 1
    new_keys = zeros(UInt, new_cap)
    new_tex = zeros(UInt32, new_cap)
    new_u = fill(Cint(-1), new_cap)
    new_ver = zeros(UInt32, new_cap)
    new_w = zeros(Int32, new_cap)
    new_h = zeros(Int32, new_cap)
    @inbounds for i in 1:old_cap
        k = old_keys[i]
        k == UInt(0) && continue
        idx0 = Int(k & UInt(new_mask))
        while new_keys[idx0 + 1] != UInt(0)
            idx0 = (idx0 + 1) & new_mask
        end
        new_keys[idx0 + 1] = k
        new_tex[idx0 + 1] = t.r8_tex[i]
        new_u[idx0 + 1] = t.u_r8_atlas[i]
        new_ver[idx0 + 1] = t.version[i]
        new_w[idx0 + 1] = t.w[i]
        new_h[idx0 + 1] = t.h[i]
    end
    t.keys = new_keys
    t.r8_tex = new_tex
    t.u_r8_atlas = new_u
    t.version = new_ver
    t.w = new_w
    t.h = new_h
    return nothing
end

function _gl_r8_slot!(k::UInt)::Int
    t = _GL_R8_EXT
    if t.count * 4 >= length(t.keys) * 3
        _gl_r8_grow!()
    end
    keys = t.keys
    cap = length(keys)
    mask = cap - 1
    idx0 = Int(k & UInt(mask))
    @inbounds for _ in 1:cap
        tk = keys[idx0 + 1]
        tk == k && return idx0 + 1
        if tk == UInt(0)
            keys[idx0 + 1] = k
            t.r8_tex[idx0 + 1] = UInt32(0)
            t.u_r8_atlas[idx0 + 1] = Cint(-1)
            t.version[idx0 + 1] = UInt32(0)
            t.w[idx0 + 1] = Int32(0)
            t.h[idx0 + 1] = Int32(0)
            t.count += 1
            return idx0 + 1
        end
        idx0 = (idx0 + 1) & mask
    end
    return 0
end

function _gl_r8_delete!(k::UInt)::Nothing
    idx = _gl_r8_find(k)
    idx == 0 && return nothing
    t = _GL_R8_EXT
    keys = t.keys
    cap = length(keys)
    mask = cap - 1
    hole0 = idx - 1
    curr0 = (hole0 + 1) & mask
    @inbounds while true
        tk = keys[curr0 + 1]
        tk == UInt(0) && break
        if _side_table_should_shift(hole0, curr0, tk, mask)
            keys[hole0 + 1] = tk
            t.r8_tex[hole0 + 1] = t.r8_tex[curr0 + 1]
            t.u_r8_atlas[hole0 + 1] = t.u_r8_atlas[curr0 + 1]
            t.version[hole0 + 1] = t.version[curr0 + 1]
            t.w[hole0 + 1] = t.w[curr0 + 1]
            t.h[hole0 + 1] = t.h[curr0 + 1]
            hole0 = curr0
        end
        curr0 = (curr0 + 1) & mask
    end
    @inbounds begin
        keys[hole0 + 1] = UInt(0)
        t.r8_tex[hole0 + 1] = UInt32(0)
        t.u_r8_atlas[hole0 + 1] = Cint(-1)
        t.version[hole0 + 1] = UInt32(0)
        t.w[hole0 + 1] = Int32(0)
        t.h[hole0 + 1] = Int32(0)
    end
    t.count -= 1
    return nothing
end

# CPU-mode sentinel. `window` and `context` are `C_NULL`, GL names are zero, and no SDL or
# GL entry point runs. `gl_destroy!` always calls `SDL_Quit`, so skip it when `window` is `C_NULL`.
function _gl_inactive(atlas::SDFFontAtlas)::GLBackend
    return GLBackend(
        C_NULL, C_NULL, _NULL_GL_PROCS,
        UInt32(0), UInt32(0), UInt32(0), UInt32(0), UInt32(0), UInt32(0),
        Cint(-1), Cint(-1), Cint(-1), Cint(-1), Cint(-1), Cint(-1), Cint(-1),
        UInt32[], Int32[], Int32[], UInt64[], UInt[],
        Int32(0), Int32(0), Int32(0), Int32(0), 1.0f0,
        MeshBuffer(4, 4, 1, 0),
        atlas, UInt32(0), _EMPTY_GLASS_POOL, zeros(UInt8, 64),
    )
end

@inline _gl_is_live(gl::GLBackend)::Bool = gl.window != C_NULL

const _GL_WINDOW_ALLOW_HIGHDPI = UInt32(0x00002000)

function _gl_sync_drawable_size!(win::Ptr{Cvoid}, width::Int32, height::Int32)::Tuple{Int32, Int32, Float32}
    dw_ref = Ref{Cint}(0)
    dh_ref = Ref{Cint}(0)
    @_sdl_ccall(:SDL_GL_GetDrawableSize, Cvoid,
          (Ptr{Cvoid}, Ref{Cint}, Ref{Cint}), win, dw_ref, dh_ref)
    dw = dw_ref[] > Cint(0) ? Int32(dw_ref[]) : max(width, Int32(1))
    dh = dh_ref[] > Cint(0) ? Int32(dh_ref[]) : max(height, Int32(1))
    dpi = max(Float32(dw) / Float32(max(width, Int32(1))), 1.0f0)
    return (dw, dh, dpi)
end

function _compile_shader(procs::GLProcs, stype::UInt32, src::String)::UInt32
    sh = ccall(procs.glCreateShader, UInt32, (UInt32,), stype)
    GC.@preserve src begin
        p_ref = Ref{Ptr{UInt8}}(pointer(src))
        ccall(procs.glShaderSource, Cvoid, (UInt32, Cint, Ref{Ptr{UInt8}}, Ptr{Cint}), sh, Cint(1), p_ref, C_NULL)
    end
    ccall(procs.glCompileShader, Cvoid, (UInt32,), sh)
    ok = Ref{Cint}(0)
    ccall(procs.glGetShaderiv, Cvoid, (UInt32, UInt32, Ref{Cint}), sh, GL_COMPILE_STATUS, ok)
    ok[] == Cint(0) && error("OpenGL shader compilation failed")
    return sh
end

"""
    gl_create_backend(title::String, width::Int, height::Int, atlas::SDFFontAtlas; hidden = false, vsync = true) -> GLBackend

Create an SDL2 window with an OpenGL 3.3 Core context (4x MSAA), compile shaders,
and upload `atlas` to the GPU. Pass `hidden = true` for headless GPU rendering.
On Windows a visible window opts into per-monitor DPI scaling (`SDL_WINDOWS_DPI_SCALING=1`
before `SDL_Init`): window size and mouse coordinates stay logical, while the drawable and
`dpi_scale` follow the physical pixels. Set the `SDL_WINDOWS_DPI_SCALING` environment
variable to `0` to opt out.
"""
function gl_create_backend(title::String, width::Int, height::Int, atlas::SDFFontAtlas;
                           vsync::Bool = true, hidden::Bool = false)::GLBackend
    _sdl_phase_enable!()
    _sdl_arm_dpi_scaling!(hidden)
    _sdl_phase!("before_sdl_init_video")
    rc = @_sdl_ccall(:SDL_Init, Cint, (UInt32,), SDL_INIT_VIDEO)
    if rc != 0 && hidden && Sys.islinux()
        ccall(:setenv, Cint, (Cstring, Cstring, Cint), "SDL_VIDEODRIVER", "offscreen", Cint(0))
        @_sdl_ccall(:SDL_SetHint, Cint, (Cstring, Cstring), "SDL_VIDEODRIVER", "offscreen")
        rc = @_sdl_ccall(:SDL_Init, Cint, (UInt32,), SDL_INIT_VIDEO)
    end
    _SDL_PHASE_ON[] && _sdl_phase!("after_sdl_init_video rc=" * string(rc))
    rc != 0 && error("SDL_Init failed")

    @_sdl_ccall(:SDL_GL_SetAttribute, Cint, (Cint, Cint), SDL_GL_CONTEXT_MAJOR_VERSION, Cint(3))
    @_sdl_ccall(:SDL_GL_SetAttribute, Cint, (Cint, Cint), SDL_GL_CONTEXT_MINOR_VERSION, Cint(3))
    @_sdl_ccall(:SDL_GL_SetAttribute, Cint, (Cint, Cint), SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_CORE)
    @_sdl_ccall(:SDL_GL_SetAttribute, Cint, (Cint, Cint), SDL_GL_DOUBLEBUFFER, Cint(1))
    @_sdl_ccall(:SDL_GL_SetAttribute, Cint, (Cint, Cint), SDL_GL_MULTISAMPLEBUFFERS, Cint(1))
    @_sdl_ccall(:SDL_GL_SetAttribute, Cint, (Cint, Cint), SDL_GL_MULTISAMPLESAMPLES, Cint(4))

    wflags = SDL_WINDOW_OPENGL | SDL_WINDOW_RESIZABLE | _GL_WINDOW_ALLOW_HIGHDPI | (hidden ? SDL_WINDOW_HIDDEN : SDL_WINDOW_SHOWN)
    _sdl_phase!("before_sdl_create_window")
    win = @_sdl_ccall(:SDL_CreateWindow, Ptr{Cvoid},
                (Cstring, Cint, Cint, Cint, Cint, UInt32),
                title, SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
                Cint(width), Cint(height), wflags)
    if win == C_NULL
        # Retry without MSAA if driver rejects 4x MSAA
        @_sdl_ccall(:SDL_GL_SetAttribute, Cint, (Cint, Cint), SDL_GL_MULTISAMPLEBUFFERS, Cint(0))
        @_sdl_ccall(:SDL_GL_SetAttribute, Cint, (Cint, Cint), SDL_GL_MULTISAMPLESAMPLES, Cint(0))
        win = @_sdl_ccall(:SDL_CreateWindow, Ptr{Cvoid},
                    (Cstring, Cint, Cint, Cint, Cint, UInt32),
                    title, SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
                    Cint(width), Cint(height), wflags)
    end
    _sdl_phase!("after_sdl_create_window")
    win == C_NULL && error("SDL_CreateWindow (OpenGL) failed")

    _sdl_phase!("before_sdl_gl_create_context")
    ctx = @_sdl_ccall(:SDL_GL_CreateContext, Ptr{Cvoid}, (Ptr{Cvoid},), win)
    _sdl_phase!("after_sdl_gl_create_context")
    ctx == C_NULL && error("SDL_GL_CreateContext failed")
    @_sdl_ccall(:SDL_GL_SetSwapInterval, Cint, (Cint,), vsync ? Cint(1) : Cint(0))

    procs = load_gl_procs()

    vs = _compile_shader(procs, GL_VERTEX_SHADER, _GL_VERT_SRC)
    fs = _compile_shader(procs, GL_FRAGMENT_SHADER, _GL_FRAG_SRC)
    prog = ccall(procs.glCreateProgram, UInt32, ())
    ccall(procs.glAttachShader, Cvoid, (UInt32, UInt32), prog, vs)
    ccall(procs.glAttachShader, Cvoid, (UInt32, UInt32), prog, fs)
    ccall(procs.glLinkProgram, Cvoid, (UInt32,), prog)
    linked = Ref{Cint}(0)
    ccall(procs.glGetProgramiv, Cvoid, (UInt32, UInt32, Ref{Cint}), prog, GL_LINK_STATUS, linked)
    linked[] == Cint(0) && error("OpenGL program link failed")
    ccall(procs.glDeleteShader, Cvoid, (UInt32,), vs)
    ccall(procs.glDeleteShader, Cvoid, (UInt32,), fs)

    u_vp = ccall(procs.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "uViewport")
    u_at = ccall(procs.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "uAtlas")
    u_r8 = ccall(procs.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "uR8Atlas")
    u_im = ccall(procs.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "uImage")
    u_sdf = ccall(procs.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "uSdfParams")
    u_bd = ccall(procs.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "uBackdrop")
    u_bdr = ccall(procs.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "uBackdropReady")
    u_rclip = ccall(procs.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "uRClipParam")

    vao_ref = Ref{UInt32}(0); ccall(procs.glGenVertexArrays, Cvoid, (Cint, Ref{UInt32}), Cint(1), vao_ref)
    vbo_ref = Ref{UInt32}(0); ccall(procs.glGenBuffers, Cvoid, (Cint, Ref{UInt32}), Cint(1), vbo_ref)
    ebo_ref = Ref{UInt32}(0); ccall(procs.glGenBuffers, Cvoid, (Cint, Ref{UInt32}), Cint(1), ebo_ref)
    vao = vao_ref[]; vbo = vbo_ref[]; ebo = ebo_ref[]

    ccall(procs.glBindVertexArray, Cvoid, (UInt32,), vao)
    ccall(procs.glBindBuffer, Cvoid, (UInt32, UInt32), GL_ARRAY_BUFFER, vbo)
    ccall(procs.glBindBuffer, Cvoid, (UInt32, UInt32), GL_ELEMENT_ARRAY_BUFFER, ebo)

    stride = Cint(sizeof(Vertex)) # 24 bytes
    ccall(procs.glEnableVertexAttribArray, Cvoid, (UInt32,), UInt32(0))
    ccall(procs.glVertexAttribPointer, Cvoid, (UInt32, Cint, UInt32, UInt8, Cint, Ptr{Cvoid}),
          UInt32(0), Cint(2), GL_FLOAT, GL_FALSE, stride, Ptr{Cvoid}(0))
    ccall(procs.glEnableVertexAttribArray, Cvoid, (UInt32,), UInt32(1))
    ccall(procs.glVertexAttribPointer, Cvoid, (UInt32, Cint, UInt32, UInt8, Cint, Ptr{Cvoid}),
          UInt32(1), Cint(2), GL_FLOAT, GL_FALSE, stride, Ptr{Cvoid}(8))
    ccall(procs.glEnableVertexAttribArray, Cvoid, (UInt32,), UInt32(2))
    ccall(procs.glVertexAttribPointer, Cvoid, (UInt32, Cint, UInt32, UInt8, Cint, Ptr{Cvoid}),
          UInt32(2), Cint(4), GL_UNSIGNED_BYTE, GL_TRUE, stride, Ptr{Cvoid}(16))
    ccall(procs.glEnableVertexAttribArray, Cvoid, (UInt32,), UInt32(3))
    ccall(procs.glVertexAttribPointer, Cvoid, (UInt32, Cint, UInt32, UInt8, Cint, Ptr{Cvoid}),
          UInt32(3), Cint(1), GL_FLOAT, GL_FALSE, stride, Ptr{Cvoid}(20))

    # Upload SDF font atlas texture once
    tex_ref = Ref{UInt32}(0); ccall(procs.glGenTextures, Cvoid, (Cint, Ref{UInt32}), Cint(1), tex_ref)
    tex = tex_ref[]
    ccall(procs.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE0)
    ccall(procs.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, tex)
    ccall(procs.glPixelStorei, Cvoid, (UInt32, Cint), GL_UNPACK_ALIGNMENT, Cint(1))
    ccall(procs.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR)
    ccall(procs.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR)
    ccall(procs.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE)
    ccall(procs.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)
    apix = atlas.pixels
    GC.@preserve apix begin
        ccall(procs.glTexImage2D, Cvoid, (UInt32, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32, Ptr{UInt8}),
              GL_TEXTURE_2D, Cint(0), Cint(GL_R8), Cint(atlas.width), Cint(atlas.height),
              Cint(0), GL_RED, GL_UNSIGNED_BYTE, pointer(apix))
    end

    # Preallocate RGBA32F SDF param table texture (192x64 = 4096 params * 3 texels)
    sdf_ref = Ref{UInt32}(0); ccall(procs.glGenTextures, Cvoid, (Cint, Ref{UInt32}), Cint(1), sdf_ref)
    sdf_tex = sdf_ref[]
    ccall(procs.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE2)
    ccall(procs.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, sdf_tex)
    ccall(procs.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST)
    ccall(procs.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST)
    ccall(procs.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE)
    ccall(procs.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)
    ccall(procs.glTexImage2D, Cvoid, (UInt32, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32, Ptr{Cvoid}),
          GL_TEXTURE_2D, Cint(0), Cint(GL_RGBA32F), Cint(SDF_PARAM_TEX_W), Cint(SDF_PARAM_TEX_H),
          Cint(0), GL_RGBA, GL_FLOAT, C_NULL)
    ccall(procs.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, UInt32(0))

    # Preallocate 1x1 zero R8 glyph cache texture on GL_TEXTURE4
    r8_ref = Ref{UInt32}(0); ccall(procs.glGenTextures, Cvoid, (Cint, Ref{UInt32}), Cint(1), r8_ref)
    r8_tex = r8_ref[]
    ccall(procs.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE4)
    ccall(procs.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, r8_tex)
    ccall(procs.glPixelStorei, Cvoid, (UInt32, Cint), GL_UNPACK_ALIGNMENT, Cint(1))
    ccall(procs.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST)
    ccall(procs.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST)
    ccall(procs.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE)
    ccall(procs.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)
    zero_px = Ref{UInt8}(0x00)
    ccall(procs.glTexImage2D, Cvoid, (UInt32, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32, Ref{UInt8}),
          GL_TEXTURE_2D, Cint(0), Cint(GL_R8), Cint(1), Cint(1),
          Cint(0), GL_RED, GL_UNSIGNED_BYTE, zero_px)
    ccall(procs.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, UInt32(0))
    ccall(procs.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE0)

    ccall(procs.glEnable, Cvoid, (UInt32,), GL_BLEND)
    ccall(procs.glBlendFunc, Cvoid, (UInt32, UInt32), GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
    ccall(procs.glEnable, Cvoid, (UInt32,), GL_MULTISAMPLE)
    dw, dh, dpi = _gl_sync_drawable_size!(win, Int32(width), Int32(height))
    ccall(procs.glViewport, Cvoid, (Cint, Cint, Cint, Cint), Cint(0), Cint(0), Cint(dw), Cint(dh))
    sdl_start_text_input!()

    gl = GLBackend(
        win, ctx, procs, prog, vao, vbo, ebo, tex, sdf_tex,
        u_vp, u_at, u_im, u_sdf, u_bd, u_bdr, u_rclip,
        UInt32[], Int32[], Int32[], UInt64[], UInt[],
        Int32(width), Int32(height), dw, dh, dpi, MeshBuffer(), atlas,
        atlas.cache.dirty_version, _EMPTY_GLASS_POOL, zeros(UInt8, 64)
    )
    r8_slot = _gl_r8_slot!(_side_key(gl))
    @inbounds begin
        _GL_R8_EXT.r8_tex[r8_slot] = r8_tex
        _GL_R8_EXT.u_r8_atlas[r8_slot] = u_r8
        _GL_R8_EXT.version[r8_slot] = UInt32(0)
        _GL_R8_EXT.w[r8_slot] = Int32(1)
        _GL_R8_EXT.h[r8_slot] = Int32(1)
    end
    return gl
end

@inline function _gl_gen_fbo(p::GLProcs)::UInt32
    r = Ref{UInt32}(0)
    ccall(p.glGenFramebuffers, Cvoid, (Cint, Ref{UInt32}), Cint(1), r)
    return r[]
end

@inline function _gl_gen_tex(p::GLProcs)::UInt32
    r = Ref{UInt32}(0)
    ccall(p.glGenTextures, Cvoid, (Cint, Ref{UInt32}), Cint(1), r)
    return r[]
end

@inline function _gl_gen_vao(p::GLProcs)::UInt32
    r = Ref{UInt32}(0)
    ccall(p.glGenVertexArrays, Cvoid, (Cint, Ref{UInt32}), Cint(1), r)
    return r[]
end

function _gl_compile_shader_safe(procs::GLProcs, stype::UInt32, src::String)::UInt32
    sh = ccall(procs.glCreateShader, UInt32, (UInt32,), stype)
    sh == UInt32(0) && return UInt32(0)
    GC.@preserve src begin
        p_ref = Ref{Ptr{UInt8}}(pointer(src))
        ccall(procs.glShaderSource, Cvoid, (UInt32, Cint, Ref{Ptr{UInt8}}, Ptr{Cint}), sh, Cint(1), p_ref, C_NULL)
    end
    ccall(procs.glCompileShader, Cvoid, (UInt32,), sh)
    ok = Ref{Cint}(0)
    ccall(procs.glGetShaderiv, Cvoid, (UInt32, UInt32, Ref{Cint}), sh, GL_COMPILE_STATUS, ok)
    if ok[] == Cint(0)
        ccall(procs.glDeleteShader, Cvoid, (UInt32,), sh)
        return UInt32(0)
    end
    return sh
end

function _gl_create_kawase_program(procs::GLProcs)::UInt32
    vs = _gl_compile_shader_safe(procs, GL_VERTEX_SHADER, _GL_KAWASE_VERT_SRC)
    vs == UInt32(0) && return UInt32(0)
    fs = _gl_compile_shader_safe(procs, GL_FRAGMENT_SHADER, _GL_KAWASE_FRAG_SRC)
    if fs == UInt32(0)
        ccall(procs.glDeleteShader, Cvoid, (UInt32,), vs)
        return UInt32(0)
    end
    prog = ccall(procs.glCreateProgram, UInt32, ())
    if prog == UInt32(0)
        ccall(procs.glDeleteShader, Cvoid, (UInt32,), vs)
        ccall(procs.glDeleteShader, Cvoid, (UInt32,), fs)
        return UInt32(0)
    end
    ccall(procs.glAttachShader, Cvoid, (UInt32, UInt32), prog, vs)
    ccall(procs.glAttachShader, Cvoid, (UInt32, UInt32), prog, fs)
    ccall(procs.glLinkProgram, Cvoid, (UInt32,), prog)
    linked = Ref{Cint}(0)
    ccall(procs.glGetProgramiv, Cvoid, (UInt32, UInt32, Ref{Cint}), prog, GL_LINK_STATUS, linked)
    ccall(procs.glDeleteShader, Cvoid, (UInt32,), vs)
    ccall(procs.glDeleteShader, Cvoid, (UInt32,), fs)
    if linked[] == Cint(0)
        ccall(procs.glDeleteProgram, Cvoid, (UInt32,), prog)
        return UInt32(0)
    end
    return prog
end

function _gl_destroy_glass_pool!(p::GLProcs, pool::GLGlassPool)::GLGlassPool
    for k in 1:5
        fid = pool.fbos[k]
        if fid != UInt32(0)
            r = Ref{UInt32}(fid)
            ccall(p.glDeleteFramebuffers, Cvoid, (Cint, Ref{UInt32}), Cint(1), r)
        end
        tid = pool.texs[k]
        if tid != UInt32(0)
            r = Ref{UInt32}(tid)
            ccall(p.glDeleteTextures, Cvoid, (Cint, Ref{UInt32}), Cint(1), r)
        end
    end
    if pool.empty_vao != UInt32(0)
        r = Ref{UInt32}(pool.empty_vao)
        ccall(p.glDeleteVertexArrays, Cvoid, (Cint, Ref{UInt32}), Cint(1), r)
    end
    if pool.kawase_prog != UInt32(0)
        ccall(p.glDeleteProgram, Cvoid, (UInt32,), pool.kawase_prog)
    end
    return _EMPTY_GLASS_POOL
end

function _gl_allocate_glass_pool_levels!(p::GLProcs, fbos::NTuple{5, UInt32}, texs::NTuple{5, UInt32},
                                         ws::NTuple{5, Int32}, hs::NTuple{5, Int32})::Bool
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE3)
    ccall(p.glPixelStorei, Cvoid, (UInt32, Cint), GL_UNPACK_ALIGNMENT, Cint(4))
    ok = true
    for k in 1:5
        fid = fbos[k]
        tid = texs[k]
        w = ws[k]
        h = hs[k]
        if fid == UInt32(0) || tid == UInt32(0) || w <= Int32(0) || h <= Int32(0)
            ok = false
            break
        end
        ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, tid)
        ccall(p.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR)
        ccall(p.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR)
        ccall(p.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE)
        ccall(p.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)
        ccall(p.glTexImage2D, Cvoid, (UInt32, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32, Ptr{Cvoid}),
              GL_TEXTURE_2D, Cint(0), Cint(GL_RGBA8), Cint(w), Cint(h),
              Cint(0), GL_RGBA, GL_UNSIGNED_BYTE, C_NULL)
        ccall(p.glBindFramebuffer, Cvoid, (UInt32, UInt32), GL_FRAMEBUFFER, fid)
        ccall(p.glFramebufferTexture2D, Cvoid, (UInt32, UInt32, UInt32, UInt32, Cint),
              GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tid, Cint(0))
        status = ccall(p.glCheckFramebufferStatus, UInt32, (UInt32,), GL_FRAMEBUFFER)
        if status != GL_FRAMEBUFFER_COMPLETE
            ok = false
            break
        end
    end
    ccall(p.glBindFramebuffer, Cvoid, (UInt32, UInt32), GL_FRAMEBUFFER, UInt32(0))
    ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, UInt32(0))
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE0)
    return ok
end

function _gl_ensure_glass_pool!(gl::GLBackend)::Bool
    dw = gl.drawable_width
    dh = gl.drawable_height
    pool = gl.glass_pool
    if !_glass_pool_needs_realloc(pool, dw, dh)
        return pool.ready
    end
    p = gl.procs
    if dw <= Int32(0) || dh <= Int32(0)
        gl.glass_pool = _gl_destroy_glass_pool!(p, pool)
        gl.glass_pool = GLGlassPool(
            _EMPTY_GLASS_POOL.fbos, _EMPTY_GLASS_POOL.texs,
            _EMPTY_GLASS_POOL.widths, _EMPTY_GLASS_POOL.heights,
            UInt32(0), UInt32(0), Cint(-1), Cint(-1), Cint(-1), Cint(-1),
            dw, dh, false, true
        )
        return false
    end

    ws, hs = _glass_pool_dims(dw, dh)
    if pool.ready
        if _gl_allocate_glass_pool_levels!(p, pool.fbos, pool.texs, ws, hs)
            gl.glass_pool = GLGlassPool(
                pool.fbos, pool.texs, ws, hs,
                pool.kawase_prog, pool.empty_vao,
                pool.u_src, pool.u_halfpixel, pool.u_offset, pool.u_pass_dir,
                dw, dh, true, false
            )
            return true
        end
        gl.glass_pool = _gl_destroy_glass_pool!(p, pool)
        gl.glass_pool = GLGlassPool(
            _EMPTY_GLASS_POOL.fbos, _EMPTY_GLASS_POOL.texs,
            _EMPTY_GLASS_POOL.widths, _EMPTY_GLASS_POOL.heights,
            UInt32(0), UInt32(0), Cint(-1), Cint(-1), Cint(-1), Cint(-1),
            dw, dh, false, true
        )
        return false
    end

    gl.glass_pool = _gl_destroy_glass_pool!(p, pool)
    prog = _gl_create_kawase_program(p)
    empty_vao = _gl_gen_vao(p)
    fbos = (_gl_gen_fbo(p), _gl_gen_fbo(p), _gl_gen_fbo(p), _gl_gen_fbo(p), _gl_gen_fbo(p))
    texs = (_gl_gen_tex(p), _gl_gen_tex(p), _gl_gen_tex(p), _gl_gen_tex(p), _gl_gen_tex(p))
    if prog == UInt32(0) || empty_vao == UInt32(0) || !_gl_allocate_glass_pool_levels!(p, fbos, texs, ws, hs)
        tmp = GLGlassPool(fbos, texs, ws, hs, prog, empty_vao, Cint(-1), Cint(-1), Cint(-1), Cint(-1), dw, dh, false, true)
        _gl_destroy_glass_pool!(p, tmp)
        gl.glass_pool = GLGlassPool(
            _EMPTY_GLASS_POOL.fbos, _EMPTY_GLASS_POOL.texs,
            _EMPTY_GLASS_POOL.widths, _EMPTY_GLASS_POOL.heights,
            UInt32(0), UInt32(0), Cint(-1), Cint(-1), Cint(-1), Cint(-1),
            dw, dh, false, true
        )
        return false
    end
    u_src = ccall(p.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "uSrc")
    u_hp = ccall(p.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "uHalfPixel")
    u_off = ccall(p.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "uOffset")
    u_dir = ccall(p.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "uPassDir")
    gl.glass_pool = GLGlassPool(
        fbos, texs, ws, hs, prog, empty_vao,
        u_src, u_hp, u_off, u_dir,
        dw, dh, true, false
    )
    return true
end

@inline function _gl_resize_glass_pool!(gl::GLBackend, dw::Int32, dh::Int32)::Nothing
    pool = gl.glass_pool
    (!pool.ready && !pool.failed) && return nothing
    (pool.base_w == dw && pool.base_h == dh) && return nothing
    _gl_ensure_glass_pool!(gl)
    return nothing
end

"""
    gl_resize!(gl::GLBackend, width::Int32, height::Int32)

Update `gl`'s viewport dimensions and query the current HiDPI drawable scale.
"""
@inline function gl_resize!(gl::GLBackend, width::Int32, height::Int32)::Nothing
    gl.width = max(width, Int32(1))
    gl.height = max(height, Int32(1))
    dw, dh, dpi = _gl_sync_drawable_size!(gl.window, gl.width, gl.height)
    gl.drawable_width = dw
    gl.drawable_height = dh
    gl.dpi_scale = dpi
    _gl_resize_glass_pool!(gl, dw, dh)
    ccall(gl.procs.glViewport, Cvoid, (Cint, Cint, Cint, Cint), Cint(0), Cint(0), Cint(dw), Cint(dh))
    return nothing
end

function _gl_sync_textures!(gl::GLBackend, list::DrawList)::Nothing
    nt = Int(list.tex_count)
    nt <= 0 && return nothing
    p = gl.procs
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE1)
    ccall(p.glPixelStorei, Cvoid, (UInt32, Cint), GL_UNPACK_ALIGNMENT, Cint(4))
    @inbounds for i in 1:nt
        tex = list.textures[i]
        (tex.width <= Int32(0) || tex.height <= Int32(0) || length(tex.pixels) < Int(tex.width) * Int(tex.height)) && continue
        if i > length(gl.img_gl_ids)
            t_ref = Ref{UInt32}(0)
            ccall(p.glGenTextures, Cvoid, (Cint, Ref{UInt32}), Cint(1), t_ref)
            gid = t_ref[]
            push!(gl.img_gl_ids, gid)
            push!(gl.img_w, Int32(0))
            push!(gl.img_h, Int32(0))
            push!(gl.img_ver, UInt64(0))
            push!(gl.img_objid, UInt(0))
            ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, gid)
            ccall(p.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST)
            ccall(p.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST)
            ccall(p.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE)
            ccall(p.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)
        end
        gid = gl.img_gl_ids[i]
        oid = objectid(tex)
        if gl.img_objid[i] != oid || gl.img_w[i] != tex.width || gl.img_h[i] != tex.height
            ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, gid)
            pix = tex.pixels
            GC.@preserve pix begin
                ccall(p.glTexImage2D, Cvoid, (UInt32, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32, Ptr{UInt32}),
                      GL_TEXTURE_2D, Cint(0), Cint(GL_RGBA8), Cint(tex.width), Cint(tex.height),
                      Cint(0), GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, pointer(pix))
            end
            gl.img_w[i] = tex.width
            gl.img_h[i] = tex.height
            gl.img_ver[i] = tex.version
            gl.img_objid[i] = oid
        elseif gl.img_ver[i] != tex.version
            ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, gid)
            pix = tex.pixels
            GC.@preserve pix begin
                ccall(p.glTexSubImage2D, Cvoid, (UInt32, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32, Ptr{UInt32}),
                      GL_TEXTURE_2D, Cint(0), Cint(0), Cint(0), Cint(tex.width), Cint(tex.height),
                      GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, pointer(pix))
            end
            gl.img_ver[i] = tex.version
        end
    end
    return nothing
end

function _gl_sync_font_atlas!(gl::GLBackend)::Nothing
    a = gl.atlas
    c = a.cache
    (!a.loaded || gl.font_dirty_version == c.dirty_version) && return nothing
    p = gl.procs
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE0)
    ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, gl.atlas_tex)
    ccall(p.glPixelStorei, Cvoid, (UInt32, Cint), GL_UNPACK_ALIGNMENT, Cint(1))
    apix = a.pixels
    if c.dirty_h > Int32(0) && c.dirty_y >= Int32(0) && (c.dirty_y + c.dirty_h) <= a.height
        off = Int(c.dirty_y) * Int(a.width) + 1
        GC.@preserve apix begin
            ccall(p.glTexSubImage2D, Cvoid, (UInt32, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32, Ptr{UInt8}),
                  GL_TEXTURE_2D, Cint(0), Cint(0), Cint(c.dirty_y), Cint(a.width), Cint(c.dirty_h),
                  GL_RED, GL_UNSIGNED_BYTE, pointer(apix, off))
        end
    else
        GC.@preserve apix begin
            ccall(p.glTexSubImage2D, Cvoid, (UInt32, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32, Ptr{UInt8}),
                  GL_TEXTURE_2D, Cint(0), Cint(0), Cint(0), Cint(a.width), Cint(a.height),
                  GL_RED, GL_UNSIGNED_BYTE, pointer(apix))
        end
    end
    c.dirty_x = Int32(0); c.dirty_y = Int32(0); c.dirty_w = Int32(0); c.dirty_h = Int32(0)
    gl.font_dirty_version = c.dirty_version
    return nothing
end

function _gl_sync_r8_atlas!(gl::GLBackend)::Nothing
    r8 = gl.atlas.cache.r8
    isempty(r8.pixels) && return nothing
    slot = _gl_r8_find(_side_key(gl))
    slot == 0 && return nothing
    t = _GL_R8_EXT
    r8_tex = @inbounds t.r8_tex[slot]
    r8_tex == UInt32(0) && return nothing
    (@inbounds(t.version[slot]) == r8.dirty_version &&
     @inbounds(t.w[slot]) == r8.width &&
     @inbounds(t.h[slot]) == r8.height) && return nothing

    p = gl.procs
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE4)
    ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, r8_tex)
    ccall(p.glPixelStorei, Cvoid, (UInt32, Cint), GL_UNPACK_ALIGNMENT, Cint(1))
    rpix = r8.pixels
    if @inbounds(t.w[slot]) != r8.width || @inbounds(t.h[slot]) != r8.height
        GC.@preserve rpix begin
            ccall(p.glTexImage2D, Cvoid, (UInt32, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32, Ptr{UInt8}),
                  GL_TEXTURE_2D, Cint(0), Cint(GL_R8), Cint(r8.width), Cint(r8.height),
                  Cint(0), GL_RED, GL_UNSIGNED_BYTE, pointer(rpix))
        end
        @inbounds begin
            t.w[slot] = r8.width
            t.h[slot] = r8.height
        end
    elseif r8.dirty_h > Int32(0) && r8.dirty_y >= Int32(0) && (r8.dirty_y + r8.dirty_h) <= r8.height
        off = Int(r8.dirty_y) * Int(r8.width) + 1
        GC.@preserve rpix begin
            ccall(p.glTexSubImage2D, Cvoid, (UInt32, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32, Ptr{UInt8}),
                  GL_TEXTURE_2D, Cint(0), Cint(0), Cint(r8.dirty_y), Cint(r8.width), Cint(r8.dirty_h),
                  GL_RED, GL_UNSIGNED_BYTE, pointer(rpix, off))
        end
    else
        GC.@preserve rpix begin
            ccall(p.glTexSubImage2D, Cvoid, (UInt32, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32, Ptr{UInt8}),
                  GL_TEXTURE_2D, Cint(0), Cint(0), Cint(0), Cint(r8.width), Cint(r8.height),
                  GL_RED, GL_UNSIGNED_BYTE, pointer(rpix))
        end
    end
    r8.dirty_x = Int32(0); r8.dirty_y = Int32(0); r8.dirty_w = Int32(0); r8.dirty_h = Int32(0)
    @inbounds t.version[slot] = r8.dirty_version
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE0)
    return nothing
end

function _gl_sync_sdf_params!(gl::GLBackend)::Bool
    cnt = Int(gl.mesh.sdf_count)
    cnt <= 0 && return false
    p = gl.procs
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE2)
    ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, gl.sdf_tex)
    ccall(p.glPixelStorei, Cvoid, (UInt32, Cint), GL_UNPACK_ALIGNMENT, Cint(4))
    params = gl.mesh.sdf_params
    cols = Int(SDF_PARAM_TEX_COLS)
    rows = min(cld(cnt, cols), Int(SDF_PARAM_TEX_H))
    w_tex = cnt <= cols ? (cnt * 3) : Int(SDF_PARAM_TEX_W)
    GC.@preserve params begin
        ccall(p.glTexSubImage2D, Cvoid, (UInt32, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32, Ptr{SdfParams}),
              GL_TEXTURE_2D, Cint(0), Cint(0), Cint(0), Cint(w_tex), Cint(rows),
              GL_RGBA, GL_FLOAT, pointer(params))
    end
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE0)
    return true
end

function _gl_restore_blur_state!(p::GLProcs, st::GLBlurState)::Nothing
    ccall(p.glBindFramebuffer, Cvoid, (UInt32, UInt32), GL_FRAMEBUFFER, UInt32(0))
    ccall(p.glUseProgram, Cvoid, (UInt32,), st.program)
    ccall(p.glBindVertexArray, Cvoid, (UInt32,), st.vao)
    ccall(p.glViewport, Cvoid, (Cint, Cint, Cint, Cint), Cint(0), Cint(0), Cint(st.viewport_w), Cint(st.viewport_h))
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE3)
    ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, st.backdrop_tex)
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE2)
    ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, st.sdf_tex)
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE1)
    ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, st.image_tex)
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE0)
    ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, st.atlas_tex)
    ccall(p.glActiveTexture, Cvoid, (UInt32,), st.active_tex_unit)
    if st.has_scissor
        ccall(p.glEnable, Cvoid, (UInt32,), GL_SCISSOR_TEST)
        ccall(p.glScissor, Cvoid, (Cint, Cint, Cint, Cint), st.scissor_x, st.scissor_y, st.scissor_w, st.scissor_h)
    else
        ccall(p.glDisable, Cvoid, (UInt32,), GL_SCISSOR_TEST)
    end
    if st.blend_enabled
        ccall(p.glEnable, Cvoid, (UInt32,), GL_BLEND)
    else
        ccall(p.glDisable, Cvoid, (UInt32,), GL_BLEND)
    end
    return nothing
end

function _gl_run_backdrop_blur!(gl::GLBackend, op::BlurOp, sx::Float32, sy::Float32, st::GLBlurState)::Bool
    pool = gl.glass_pool
    pool.ready || return false
    dw = gl.drawable_width
    dh = gl.drawable_height
    (dw <= Int32(0) || dh <= Int32(0)) && return false

    px0 = clamp(unsafe_trunc(Int32, floor(op.x0 * sx)), Int32(0), dw)
    px1 = clamp(unsafe_trunc(Int32, ceil(op.x1 * sx)), px0, dw)
    py0 = clamp(unsafe_trunc(Int32, floor(Float32(dh) - op.y1 * sy)), Int32(0), dh)
    py1 = clamp(unsafe_trunc(Int32, ceil(Float32(dh) - op.y0 * sy)), py0, dh)
    (px0 >= px1 || py0 >= py1) && return false

    r_phys = op.blur_radius * max(sx, sy)
    N = min(Int(op.levels), Int(GLASS_BLUR_MAX_LEVELS))
    offset = _blur_kawase_offset(r_phys, op.levels)
    M0 = _blur_total_margin(offset, op.levels)
    bx0 = max(px0 - M0, Int32(0))
    by0 = max(py0 - M0, Int32(0))
    bx1 = min(px1 + M0, dw)
    by1 = min(py1 + M0, dh)
    (bx0 >= bx1 || by0 >= by1) && return false

    p = gl.procs
    ccall(p.glDisable, Cvoid, (UInt32,), GL_BLEND)
    ccall(p.glDisable, Cvoid, (UInt32,), GL_SCISSOR_TEST)
    ccall(p.glBindFramebuffer, Cvoid, (UInt32, UInt32), GL_READ_FRAMEBUFFER, UInt32(0))
    ccall(p.glBindFramebuffer, Cvoid, (UInt32, UInt32), GL_DRAW_FRAMEBUFFER, pool.fbos[1])
    ccall(p.glBlitFramebuffer, Cvoid,
          (Cint, Cint, Cint, Cint, Cint, Cint, Cint, Cint, UInt32, UInt32),
          Cint(bx0), Cint(by0), Cint(bx1), Cint(by1),
          Cint(bx0), Cint(by0), Cint(bx1), Cint(by1),
          GL_COLOR_BUFFER_BIT, UInt32(GL_NEAREST))

    if N > 0
        ccall(p.glUseProgram, Cvoid, (UInt32,), pool.kawase_prog)
        ccall(p.glBindVertexArray, Cvoid, (UInt32,), pool.empty_vao)
        ccall(p.glUniform1i, Cvoid, (Cint, Cint), pool.u_src, Cint(3))
        ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE3)
        ccall(p.glEnable, Cvoid, (UInt32,), GL_SCISSOR_TEST)

        m_cur = M0
        for k in 1:N
            m_cur = max(m_cur - _blur_reach_down(offset, Int32(k - 1)), Int32(2))
            src_w = pool.widths[k]
            src_h = pool.heights[k]
            dst_w = pool.widths[k + 1]
            dst_h = pool.heights[k + 1]
            ccall(p.glBindFramebuffer, Cvoid, (UInt32, UInt32), GL_DRAW_FRAMEBUFFER, pool.fbos[k + 1])
            ccall(p.glViewport, Cvoid, (Cint, Cint, Cint, Cint), Cint(0), Cint(0), Cint(dst_w), Cint(dst_h))
            sx0, sy0, sx1, sy1 = _blur_level_box(px0, py0, px1, py1, m_cur, dw, dh, dst_w, dst_h)
            ccall(p.glScissor, Cvoid, (Cint, Cint, Cint, Cint), Cint(sx0), Cint(sy0), Cint(sx1 - sx0), Cint(sy1 - sy0))
            ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, pool.texs[k])
            ccall(p.glUniform2f, Cvoid, (Cint, Float32, Float32), pool.u_halfpixel, 1.0f0 / Float32(src_w), 1.0f0 / Float32(src_h))
            ccall(p.glUniform1f, Cvoid, (Cint, Float32), pool.u_offset, offset)
            ccall(p.glUniform1i, Cvoid, (Cint, Cint), pool.u_pass_dir, Cint(0))
            ccall(p.glDrawArrays, Cvoid, (UInt32, Cint, Cint), GL_TRIANGLES, Cint(0), Cint(3))
        end

        for k in N:-1:1
            m_cur = max(m_cur - _blur_reach_up(offset, Int32(k - 1)), Int32(2))
            src_w = pool.widths[k + 1]
            src_h = pool.heights[k + 1]
            dst_w = pool.widths[k]
            dst_h = pool.heights[k]
            ccall(p.glBindFramebuffer, Cvoid, (UInt32, UInt32), GL_DRAW_FRAMEBUFFER, pool.fbos[k])
            ccall(p.glViewport, Cvoid, (Cint, Cint, Cint, Cint), Cint(0), Cint(0), Cint(dst_w), Cint(dst_h))
            sx0, sy0, sx1, sy1 = _blur_level_box(px0, py0, px1, py1, m_cur, dw, dh, dst_w, dst_h)
            ccall(p.glScissor, Cvoid, (Cint, Cint, Cint, Cint), Cint(sx0), Cint(sy0), Cint(sx1 - sx0), Cint(sy1 - sy0))
            ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, pool.texs[k + 1])
            ccall(p.glUniform2f, Cvoid, (Cint, Float32, Float32), pool.u_halfpixel, 0.5f0 / Float32(src_w), 0.5f0 / Float32(src_h))
            ccall(p.glUniform1f, Cvoid, (Cint, Float32), pool.u_offset, offset)
            ccall(p.glUniform1i, Cvoid, (Cint, Cint), pool.u_pass_dir, Cint(1))
            ccall(p.glDrawArrays, Cvoid, (UInt32, Cint, Cint), GL_TRIANGLES, Cint(0), Cint(3))
        end
    end

    _gl_restore_blur_state!(p, st)
    return true
end

function execute!(gl::GLBackend, list::DrawList, clear_color::ColorRGBA = rgba(11, 17, 32))::Nothing
    snap_x = Float32(gl.drawable_width) / Float32(max(gl.width, Int32(1)))
    snap_y = Float32(gl.drawable_height) / Float32(max(gl.height, Int32(1)))
    tessellate!(gl.mesh, list, gl.atlas, gl.width, gl.height, snap_x, snap_y)
    _gl_sync_font_atlas!(gl)
    _gl_sync_r8_atlas!(gl)
    _gl_sync_textures!(gl, list)

    p = gl.procs
    ccall(p.glDisable, Cvoid, (UInt32,), GL_SCISSOR_TEST)
    r = Float32(color_r(clear_color)) * (1.0f0 / 255.0f0)
    g = Float32(color_g(clear_color)) * (1.0f0 / 255.0f0)
    b = Float32(color_b(clear_color)) * (1.0f0 / 255.0f0)
    ccall(p.glClearColor, Cvoid, (Float32, Float32, Float32, Float32), r, g, b, 1.0f0)
    ccall(p.glClear, Cvoid, (UInt32,), GL_COLOR_BUFFER_BIT)

    m = gl.mesh
    m.bcount == Int32(0) && return nothing

    sdf_bound = _gl_sync_sdf_params!(gl)
    has_blurs = m.blur_count > Int32(0)
    pool_ok = has_blurs ? _gl_ensure_glass_pool!(gl) : false

    ccall(p.glUseProgram, Cvoid, (UInt32,), gl.program)
    ccall(p.glUniform2f, Cvoid, (Cint, Float32, Float32), gl.u_viewport, Float32(gl.width), Float32(gl.height))
    ccall(p.glUniform1i, Cvoid, (Cint, Cint), gl.u_atlas, Cint(0))
    ccall(p.glUniform1i, Cvoid, (Cint, Cint), gl.u_image, Cint(1))
    ccall(p.glUniform1i, Cvoid, (Cint, Cint), gl.u_sdf_params, Cint(2))
    r8_slot = _gl_r8_find(_side_key(gl))
    if r8_slot > 0
        u_r8 = @inbounds _GL_R8_EXT.u_r8_atlas[r8_slot]
        r8_tex = @inbounds _GL_R8_EXT.r8_tex[r8_slot]
        u_r8 >= Cint(0) && ccall(p.glUniform1i, Cvoid, (Cint, Cint), u_r8, Cint(4))
        if r8_tex != UInt32(0)
            ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE4)
            ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, r8_tex)
        end
    end
    if has_blurs
        ccall(p.glUniform1i, Cvoid, (Cint, Cint), gl.u_backdrop, Cint(3))
        ccall(p.glUniform1i, Cvoid, (Cint, Cint), gl.u_backdrop_ready, Cint(0))
    end
    ccall(p.glUniform1i, Cvoid, (Cint, Cint), gl.u_rclip_param, Cint(-1))
    ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE0)
    ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, gl.atlas_tex)
    ccall(p.glBindVertexArray, Cvoid, (UInt32,), gl.vao)

    verts = m.vertices
    inds = m.indices
    vbytes = Cptrdiff_t(Int(m.vcount) * sizeof(Vertex))
    ibytes = Cptrdiff_t(Int(m.icount) * sizeof(UInt32))
    GC.@preserve verts inds begin
        ccall(p.glBindBuffer, Cvoid, (UInt32, UInt32), GL_ARRAY_BUFFER, gl.vbo)
        ccall(p.glBufferData, Cvoid, (UInt32, Cptrdiff_t, Ptr{Vertex}, UInt32),
              GL_ARRAY_BUFFER, vbytes, pointer(verts), GL_STREAM_DRAW)
        ccall(p.glBindBuffer, Cvoid, (UInt32, UInt32), GL_ELEMENT_ARRAY_BUFFER, gl.ebo)
        ccall(p.glBufferData, Cvoid, (UInt32, Cptrdiff_t, Ptr{UInt32}, UInt32),
              GL_ELEMENT_ARRAY_BUFFER, ibytes, pointer(inds), GL_STREAM_DRAW)
    end

    batches = m.batches
    sx = Float32(gl.drawable_width) / Float32(max(gl.width, Int32(1)))
    sy = Float32(gl.drawable_height) / Float32(max(gl.height, Int32(1)))
    last_img = UInt16(0)
    last_rclip = Int32(-1)
    scissor_on = false
    last_scx = Cint(0)
    last_scy = Cint(0)
    last_scw = Cint(-1)
    last_sch = Cint(-1)
    @inbounds for i in 1:Int(m.bcount)
        bc = batches[i]
        if bc.tex_slot != UInt16(0) && bc.tex_slot != last_img && Int(bc.tex_slot) <= length(gl.img_gl_ids)
            ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE1)
            ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, gl.img_gl_ids[bc.tex_slot])
            last_img = bc.tex_slot
        end
        if bc.rclip_param != last_rclip
            ccall(p.glUniform1i, Cvoid, (Cint, Cint), gl.u_rclip_param, Cint(bc.rclip_param))
            last_rclip = bc.rclip_param
        end
        if bc.blur_op != 0x00
            op_idx = Int(bc.blur_op)
            if pool_ok && op_idx <= Int(m.blur_count)
                op = @inbounds m.blur_ops[op_idx]
                img_tex = (last_img != UInt16(0) && Int(last_img) <= length(gl.img_gl_ids)) ? @inbounds(gl.img_gl_ids[last_img]) : UInt32(0)
                scx = Cint(0); scy = Cint(0); scw = Cint(gl.drawable_width); sch = Cint(gl.drawable_height)
                if bc.has_clip
                    scx = unsafe_trunc(Cint, floor(Float32(bc.clip_x) * sx))
                    scy = unsafe_trunc(Cint, floor(Float32(bc.clip_y) * sy))
                    scw = unsafe_trunc(Cint, ceil(Float32(bc.clip_w) * sx))
                    sch = unsafe_trunc(Cint, ceil(Float32(bc.clip_h) * sy))
                end
                st = GLBlurState(
                    gl.program, gl.vao, gl.drawable_width, gl.drawable_height,
                    GL_TEXTURE0, gl.atlas_tex, img_tex,
                    sdf_bound ? gl.sdf_tex : UInt32(0), gl.glass_pool.texs[1],
                    bc.has_clip, scx, scy, scw, sch, true
                )
                blur_ok = _gl_run_backdrop_blur!(gl, op, sx, sy, st)
                if blur_ok
                    scissor_on = bc.has_clip
                    if bc.has_clip
                        last_scx = scx; last_scy = scy; last_scw = scw; last_sch = sch
                    end
                end
                ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE3)
                ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, blur_ok ? gl.glass_pool.texs[1] : UInt32(0))
                ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE0)
                ccall(p.glUniform1i, Cvoid, (Cint, Cint), gl.u_backdrop_ready, blur_ok ? Cint(1) : Cint(0))
                if !blur_ok
                    m.blur_fallback_count += Int32(1) + op.reuse_count
                end
            else
                ccall(p.glUniform1i, Cvoid, (Cint, Cint), gl.u_backdrop_ready, Cint(0))
                if op_idx <= Int(m.blur_count)
                    op = @inbounds m.blur_ops[op_idx]
                    m.blur_fallback_count += Int32(1) + op.reuse_count
                end
            end
        end
        if bc.has_clip
            if !scissor_on
                ccall(p.glEnable, Cvoid, (UInt32,), GL_SCISSOR_TEST)
                scissor_on = true
            end
            cx = unsafe_trunc(Cint, floor(Float32(bc.clip_x) * sx))
            cy = unsafe_trunc(Cint, floor(Float32(bc.clip_y) * sy))
            cw = unsafe_trunc(Cint, ceil(Float32(bc.clip_w) * sx))
            ch = unsafe_trunc(Cint, ceil(Float32(bc.clip_h) * sy))
            if cx != last_scx || cy != last_scy || cw != last_scw || ch != last_sch
                ccall(p.glScissor, Cvoid, (Cint, Cint, Cint, Cint), cx, cy, cw, ch)
                last_scx = cx; last_scy = cy; last_scw = cw; last_sch = ch
            end
        elseif scissor_on
            ccall(p.glDisable, Cvoid, (UInt32,), GL_SCISSOR_TEST)
            scissor_on = false
        end
        byte_off = Ptr{Cvoid}(UInt(bc.index_offset) * UInt(sizeof(UInt32)))
        ccall(p.glDrawElements, Cvoid, (UInt32, Cint, UInt32, Ptr{Cvoid}),
              GL_TRIANGLES, Cint(bc.index_count), GL_UNSIGNED_INT, byte_off)
    end
    if last_rclip != Int32(-1)
        ccall(p.glUniform1i, Cvoid, (Cint, Cint), gl.u_rclip_param, Cint(-1))
    end
    if has_blurs
        ccall(p.glUniform1i, Cvoid, (Cint, Cint), gl.u_backdrop_ready, Cint(0))
        ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE3)
        ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, UInt32(0))
        ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE0)
    end
    ccall(p.glDisable, Cvoid, (UInt32,), GL_SCISSOR_TEST)
    if sdf_bound
        ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE2)
        ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), GL_TEXTURE_2D, UInt32(0))
        ccall(p.glActiveTexture, Cvoid, (UInt32,), GL_TEXTURE0)
    end
    return nothing
end

"""
    gl_read_framebuffer!(gl::GLBackend, out_pixels::Vector{UInt32}) -> Bool

Read back the current OpenGL backbuffer into `out_pixels` (ARGB8888, top-to-bottom).
"""
function gl_read_framebuffer!(gl::GLBackend, out_pixels::Vector{UInt32})::Bool
    w = Int(gl.drawable_width)
    h = Int(gl.drawable_height)
    (w <= 0 || h <= 0) && return false
    length(out_pixels) != w * h && resize!(out_pixels, w * h)
    p = gl.procs
    ccall(p.glPixelStorei, Cvoid, (UInt32, Cint), UInt32(0x0d05), Cint(4)) # GL_PACK_ALIGNMENT
    GC.@preserve out_pixels begin
        ccall(p.glReadPixels, Cvoid, (Cint, Cint, Cint, Cint, UInt32, UInt32, Ptr{UInt32}),
              Cint(0), Cint(0), Cint(w), Cint(h), GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, pointer(out_pixels))
    end
    # Flip rows in-place (OpenGL bottom-left origin -> top-left ARGB8888)
    half_h = div(h, 2)
    @inbounds for y in 0:(half_h - 1)
        r_top = y * w
        r_bot = (h - 1 - y) * w
        for x in 1:w
            tmp = out_pixels[r_top + x]
            out_pixels[r_top + x] = out_pixels[r_bot + x]
            out_pixels[r_bot + x] = tmp
        end
    end
    return true
end

"""
    gl_finish!(gl::GLBackend)

Block until all queued OpenGL commands on `gl` have completed (`glFinish`).
"""
@inline function gl_finish!(gl::GLBackend)::Nothing
    ccall(gl.procs.glFinish, Cvoid, ())
    return nothing
end

"""
    gl_present!(gl::GLBackend)

Swap the front and back buffers of `gl`'s SDL2 OpenGL window (`SDL_GL_SwapWindow`).
"""
@inline function gl_present!(gl::GLBackend)::Nothing
    edge = _sdl_phase_edge!(_SDL_SWAP_MARKED)
    edge && _sdl_phase!("before_sdl_gl_swap_window")
    @_sdl_ccall(:SDL_GL_SwapWindow, Cvoid, (Ptr{Cvoid},), gl.window)
    edge && _sdl_phase!("after_sdl_gl_swap_window")
    return nothing
end

"""
    gl_create_secondary_window(title::String, width::Int, height::Int; hidden = false) -> Ptr{Cvoid}

Create a secondary SDL2 OpenGL window sharing the active OpenGL context and SDF atlas.
"""
function gl_create_secondary_window(title::String, width::Int, height::Int; hidden::Bool = false)::Ptr{Cvoid}
    wflags = SDL_WINDOW_OPENGL | SDL_WINDOW_RESIZABLE | _GL_WINDOW_ALLOW_HIGHDPI | (hidden ? SDL_WINDOW_HIDDEN : SDL_WINDOW_SHOWN)
    win = @_sdl_ccall(:SDL_CreateWindow, Ptr{Cvoid},
                (Cstring, Cint, Cint, Cint, Cint, UInt32),
                title, SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
                Cint(width), Cint(height), wflags)
    win == C_NULL && error("SDL_CreateWindow (secondary OpenGL) failed")
    return win
end

"""
    gl_make_current!(gl::GLBackend, sdl_win::Ptr{Cvoid}, width::Int32, height::Int32)

Bind `gl`'s OpenGL context to `sdl_win` and update the drawable size to `(width, height)`.
"""
function gl_make_current!(gl::GLBackend, sdl_win::Ptr{Cvoid}, width::Int32, height::Int32)::Nothing
    edge = _sdl_phase_edge!(_SDL_CURRENT_MARKED)
    edge && _sdl_phase!("before_sdl_gl_make_current")
    @_sdl_ccall(:SDL_GL_MakeCurrent, Cint, (Ptr{Cvoid}, Ptr{Cvoid}), sdl_win, gl.context)
    edge && _sdl_phase!("after_sdl_gl_make_current")
    gl.width = max(width, Int32(1))
    gl.height = max(height, Int32(1))
    dw, dh, dpi = _gl_sync_drawable_size!(sdl_win, gl.width, gl.height)
    gl.drawable_width = dw
    gl.drawable_height = dh
    gl.dpi_scale = dpi
    _gl_resize_glass_pool!(gl, dw, dh)
    ccall(gl.procs.glViewport, Cvoid, (Cint, Cint, Cint, Cint), Cint(0), Cint(0), Cint(dw), Cint(dh))
    return nothing
end

"""
    gl_swap_window!(sdl_win::Ptr{Cvoid})

Swap the OpenGL buffers of a specific `sdl_win` handle.
"""
@inline function gl_swap_window!(sdl_win::Ptr{Cvoid})::Nothing
    edge = _sdl_phase_edge!(_SDL_SWAP_MARKED)
    edge && _sdl_phase!("before_sdl_gl_swap_window")
    @_sdl_ccall(:SDL_GL_SwapWindow, Cvoid, (Ptr{Cvoid},), sdl_win)
    edge && _sdl_phase!("after_sdl_gl_swap_window")
    return nothing
end

"""
    gl_poll_events!(gl::GLBackend, input::InputState)

Poll pending SDL2 events for `gl` into `input` (`0 B` allocation).
"""
@inline function gl_poll_events!(gl::GLBackend, input::InputState)::Nothing
    sdl_poll_events_into!(gl.event_buf, input)
    return nothing
end

@inline function sdl_wait_or_poll_events!(gl::GLBackend, input::InputState, timeout_ms::Int32)::Bool
    return sdl_wait_or_poll_events_into!(gl.event_buf, input, timeout_ms)
end

"""
    gl_destroy!(gl::GLBackend)

Release OpenGL GPU resources, context, and SDL2 window owned by `gl`.
"""
function gl_destroy!(gl::GLBackend)::Nothing
    p = gl.procs
    for gid in gl.img_gl_ids
        if gid != UInt32(0)
            t = Ref(gid); ccall(p.glDeleteTextures, Cvoid, (Cint, Ref{UInt32}), Cint(1), t)
        end
    end
    empty!(gl.img_gl_ids)
    if gl.atlas_tex != UInt32(0)
        t = Ref(gl.atlas_tex); ccall(p.glDeleteTextures, Cvoid, (Cint, Ref{UInt32}), Cint(1), t)
        gl.atlas_tex = UInt32(0)
    end
    if gl.sdf_tex != UInt32(0)
        t = Ref(gl.sdf_tex); ccall(p.glDeleteTextures, Cvoid, (Cint, Ref{UInt32}), Cint(1), t)
        gl.sdf_tex = UInt32(0)
    end
    r8_k = _side_key(gl)
    r8_slot = _gl_r8_find(r8_k)
    if r8_slot > 0
        r8_tex = @inbounds _GL_R8_EXT.r8_tex[r8_slot]
        if r8_tex != UInt32(0)
            t = Ref(r8_tex); ccall(p.glDeleteTextures, Cvoid, (Cint, Ref{UInt32}), Cint(1), t)
        end
        _gl_r8_delete!(r8_k)
    end
    if gl.ebo != UInt32(0)
        b = Ref(gl.ebo); ccall(p.glDeleteBuffers, Cvoid, (Cint, Ref{UInt32}), Cint(1), b)
        gl.ebo = UInt32(0)
    end
    if gl.vbo != UInt32(0)
        b = Ref(gl.vbo); ccall(p.glDeleteBuffers, Cvoid, (Cint, Ref{UInt32}), Cint(1), b)
        gl.vbo = UInt32(0)
    end
    if gl.vao != UInt32(0)
        v = Ref(gl.vao); ccall(p.glDeleteVertexArrays, Cvoid, (Cint, Ref{UInt32}), Cint(1), v)
        gl.vao = UInt32(0)
    end
    if gl.program != UInt32(0)
        ccall(p.glDeleteProgram, Cvoid, (UInt32,), gl.program)
        gl.program = UInt32(0)
    end
    gl.glass_pool = _gl_destroy_glass_pool!(p, gl.glass_pool)
    if gl.context != C_NULL
        @_sdl_ccall(:SDL_GL_DeleteContext, Cvoid, (Ptr{Cvoid},), gl.context)
        gl.context = C_NULL
    end
    if gl.window != C_NULL
        @_sdl_ccall(:SDL_DestroyWindow, Cvoid, (Ptr{Cvoid},), gl.window)
        gl.window = C_NULL
    end
    @_sdl_ccall(:SDL_Quit, Cvoid, ())
    _platform_reap_pending!()
    return nothing
end
