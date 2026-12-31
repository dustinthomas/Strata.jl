# Zero-allocation binary GPU command-buffer export (`SGCB` v1.0) and reference decoder.
# Pure-Julia `@inbounds` little-endian byte packing (no raw pointers, no `unsafe_copyto!`)
# for WasmGC and `juliac --experimental --trim=safe` compatibility (ADR-0016).

const GPU_EXPORT_MAGIC             = UInt32(0x42434753) # "SGCB" in little-endian
const GPU_EXPORT_VERSION_MAJOR     = UInt16(1)
const GPU_EXPORT_VERSION_MINOR     = UInt16(0)
const GPU_EXPORT_HEADER_BYTES      = Int32(128)
const GPU_ATLAS_RECORD_BYTES       = Int32(48)
const GPU_TEXTURE_RECORD_BYTES     = Int32(32)
const GPU_BATCH_RECORD_BYTES       = Int32(48)
const GPU_VERTEX_RECORD_BYTES      = Int32(24)
const GPU_INDEX_RECORD_BYTES       = Int32(4)
const GPU_SDF_PARAM_RECORD_BYTES   = Int32(48)
const GPU_BLUR_OP_RECORD_BYTES     = Int32(72)
const GPU_EXT_ENTRY_BYTES          = Int32(16)
"""
    GPU_EXPORT_MAGIC
    GPU_EXPORT_VERSION_MAJOR
    GPU_EXPORT_VERSION_MINOR
    GPU_EXPORT_HEADER_BYTES
    GPU_ATLAS_RECORD_BYTES
    GPU_TEXTURE_RECORD_BYTES
    GPU_BATCH_RECORD_BYTES
    GPU_VERTEX_RECORD_BYTES
    GPU_INDEX_RECORD_BYTES
    GPU_SDF_PARAM_RECORD_BYTES
    GPU_BLUR_OP_RECORD_BYTES
    GPU_EXT_ENTRY_BYTES

Format magic (`"SGCB"`), SemVer version (`1.0`), and wire record byte sizes for `SGCB` v1.0.
"""
GPU_EXPORT_MAGIC, GPU_EXPORT_VERSION_MAJOR, GPU_EXPORT_VERSION_MINOR, GPU_EXPORT_HEADER_BYTES,
GPU_ATLAS_RECORD_BYTES, GPU_TEXTURE_RECORD_BYTES, GPU_BATCH_RECORD_BYTES,
GPU_VERTEX_RECORD_BYTES, GPU_INDEX_RECORD_BYTES, GPU_SDF_PARAM_RECORD_BYTES,
GPU_BLUR_OP_RECORD_BYTES, GPU_EXT_ENTRY_BYTES

const GPU_FRAME_FLAG_HAS_SDF_PARAMS    = UInt32(1) << 0
const GPU_FRAME_FLAG_HAS_BLUR_OPS      = UInt32(1) << 1
const GPU_FRAME_FLAG_ATLAS_LOADED      = UInt32(1) << 2
const GPU_FRAME_FLAG_ATLAS_DIRTY       = UInt32(1) << 3
const GPU_FRAME_FLAG_ATLAS_FULL_UPLOAD = UInt32(1) << 4
const GPU_FRAME_FLAG_HAS_EXTENSIONS    = UInt32(1) << 5
"""
    GPU_FRAME_FLAG_HAS_SDF_PARAMS
    GPU_FRAME_FLAG_HAS_BLUR_OPS
    GPU_FRAME_FLAG_ATLAS_LOADED
    GPU_FRAME_FLAG_ATLAS_DIRTY
    GPU_FRAME_FLAG_ATLAS_FULL_UPLOAD
    GPU_FRAME_FLAG_HAS_EXTENSIONS

Frame-level `UInt32` bitmask flags stored in [`GpuExportHeader`](@ref) `.flags`.
"""
GPU_FRAME_FLAG_HAS_SDF_PARAMS, GPU_FRAME_FLAG_HAS_BLUR_OPS, GPU_FRAME_FLAG_ATLAS_LOADED,
GPU_FRAME_FLAG_ATLAS_DIRTY, GPU_FRAME_FLAG_ATLAS_FULL_UPLOAD, GPU_FRAME_FLAG_HAS_EXTENSIONS

const GPU_BATCH_FLAG_HAS_CLIP    = UInt8(1) << 0
const GPU_BATCH_FLAG_HAS_RCLIP   = UInt8(1) << 1
const GPU_BATCH_FLAG_HAS_BLUR_OP = UInt8(1) << 2
const GPU_BATCH_FLAG_HAS_TEXTURE = UInt8(1) << 3
"""
    GPU_BATCH_FLAG_HAS_CLIP
    GPU_BATCH_FLAG_HAS_RCLIP
    GPU_BATCH_FLAG_HAS_BLUR_OP
    GPU_BATCH_FLAG_HAS_TEXTURE

Per-batch `UInt8` bitmask flags stored in [`GpuBatchRecord`](@ref) `.batch_flags`.
"""
GPU_BATCH_FLAG_HAS_CLIP, GPU_BATCH_FLAG_HAS_RCLIP, GPU_BATCH_FLAG_HAS_BLUR_OP, GPU_BATCH_FLAG_HAS_TEXTURE

const GPU_ATLAS_FLAG_LOADED      = UInt32(1) << 0
const GPU_ATLAS_FLAG_DIRTY       = UInt32(1) << 1
const GPU_ATLAS_FLAG_FULL_UPLOAD = UInt32(1) << 2
const GPU_ATLAS_FLAG_MONO_LOADED = UInt32(1) << 3
const GPU_ATLAS_FLAG_BOLD_LOADED = UInt32(1) << 4
"""
    GPU_ATLAS_FLAG_LOADED
    GPU_ATLAS_FLAG_DIRTY
    GPU_ATLAS_FLAG_FULL_UPLOAD
    GPU_ATLAS_FLAG_MONO_LOADED
    GPU_ATLAS_FLAG_BOLD_LOADED

Font atlas `UInt32` bitmask flags stored in [`GpuAtlasRecord`](@ref) `.atlas_flags`.
"""
GPU_ATLAS_FLAG_LOADED, GPU_ATLAS_FLAG_DIRTY, GPU_ATLAS_FLAG_FULL_UPLOAD,
GPU_ATLAS_FLAG_MONO_LOADED, GPU_ATLAS_FLAG_BOLD_LOADED

const GPU_TEX_FLAG_DIRTY   = UInt16(1) << 0
const GPU_TEX_FLAG_REALLOC = UInt16(1) << 1
const GPU_TEX_FLAG_INVALID = UInt16(1) << 2
"""
    GPU_TEX_FLAG_DIRTY
    GPU_TEX_FLAG_REALLOC
    GPU_TEX_FLAG_INVALID

Texture slot `UInt16` bitmask flags stored in [`GpuTextureRecord`](@ref) `.flags`.
"""
GPU_TEX_FLAG_DIRTY, GPU_TEX_FLAG_REALLOC, GPU_TEX_FLAG_INVALID

const GPU_PIXEL_FORMAT_R8       = UInt32(1)
const GPU_PIXEL_FORMAT_ARGB8888 = UInt32(2)
"""
    GPU_PIXEL_FORMAT_R8
    GPU_PIXEL_FORMAT_ARGB8888

Pixel format identifiers (`UInt32`) for [`GpuAtlasRecord`](@ref) (`R8`) and [`GpuTextureRecord`](@ref) (`ARGB8888`).
"""
GPU_PIXEL_FORMAT_R8, GPU_PIXEL_FORMAT_ARGB8888

const GPU_EXT_FLAG_REQUIRED = UInt32(1) << 0
"""
    GPU_EXT_FLAG_REQUIRED

Extension directory `UInt32` flag bit (`0x01`) in [`GpuExtEntry`](@ref); decoders must reject unknown required extensions.
"""
GPU_EXT_FLAG_REQUIRED

const _EMPTY_TEX_PIXELS = UInt32[]

"""
    GpuExportHeader

128-byte `isbits` header for the `SGCB` v1.0 binary GPU command-buffer container (ADR-0016 D1).
"""
struct GpuExportHeader
    magic::UInt32
    version_major::UInt16
    version_minor::UInt16
    header_bytes::UInt32
    total_bytes::UInt32
    flags::UInt32
    clear_color::UInt32
    viewport_w::Int32
    viewport_h::Int32
    drawable_w::Int32
    drawable_h::Int32
    dpi_scale_x::Float32
    dpi_scale_y::Float32
    vertex_count::UInt32
    vertices_offset::UInt32
    index_count::UInt32
    indices_offset::UInt32
    batch_count::UInt32
    batches_offset::UInt32
    sdf_param_count::UInt32
    sdf_params_offset::UInt32
    blur_op_count::UInt32
    blur_ops_offset::UInt32
    texture_count::UInt32
    textures_offset::UInt32
    atlas_offset::UInt32
    extension_count::UInt32
    extension_offset::UInt32
    source_cmd_count::UInt32
    sdf_overflow_count::UInt32
    blur_fallback_count::UInt32
    blur_reuse_count::UInt32
    reserved0::UInt32
end

"""
    GpuAtlasRecord

48-byte `isbits` SDF font atlas metadata and dirty-upload descriptor in `SGCB` v1.0.
"""
struct GpuAtlasRecord
    width::Int32
    height::Int32
    base_px::Float32
    spread_px::Float32
    dirty_version::UInt32
    atlas_flags::UInt32
    dirty_x::Int32
    dirty_y::Int32
    dirty_w::Int32
    dirty_h::Int32
    pixel_format::UInt32
    byte_length::UInt32
end

"""
    GpuTextureRecord

32-byte `isbits` texture slot descriptor in `SGCB` v1.0.
"""
struct GpuTextureRecord
    texture_id::UInt64
    version::UInt64
    slot::UInt16
    flags::UInt16
    width::Int32
    height::Int32
    pixel_format::UInt32
end

"""
    GpuBatchRecord

48-byte `isbits` draw-batch descriptor in `SGCB` v1.0, including logical and physical scissor boxes.
"""
struct GpuBatchRecord
    index_offset::Int32
    index_count::Int32
    clip_x::Int32
    clip_y::Int32
    clip_w::Int32
    clip_h::Int32
    rclip_param::Int32
    tex_slot::UInt16
    blur_op::UInt8
    batch_flags::UInt8
    phys_clip_x::Int32
    phys_clip_y::Int32
    phys_clip_w::Int32
    phys_clip_h::Int32
end

"""
    GpuBlurOpRecord

72-byte `isbits` Dual Kawase backdrop-blur pass descriptor in `SGCB` v1.0.
"""
struct GpuBlurOpRecord
    x0::Float32
    y0::Float32
    x1::Float32
    y1::Float32
    blur_radius::Float32
    offset::Float32
    levels::Int32
    pass_count::Int32
    margin_px::Int32
    reuse_count::Int32
    phys_x0::Int32
    phys_y0::Int32
    phys_x1::Int32
    phys_y1::Int32
    blit_x0::Int32
    blit_y0::Int32
    blit_x1::Int32
    blit_y1::Int32
end

"""
    GpuExtEntry

16-byte `isbits` extension directory entry in `SGCB` v1.0.
"""
struct GpuExtEntry
    tag::UInt32
    flags::UInt32
    byte_offset::UInt32
    byte_length::UInt32
end

"""
    GpuExportBuffer(; vcap = 65536, icap = 196608, bcap = 128, sdf_cap = 4096, byte_cap = 262144)

Reusable buffer owning a [`MeshBuffer`](@ref), preallocated output byte array, and
per-exporter atlas/texture dirty-tracking state (`0 B/frame` in steady state).

# Stable fields

None. Fill with `gpu_export_frame!` and read bytes with `gpu_export_bytes`.

# Do not read or construct positionally

The mesh and the byte slab are exporter scratch. Do not build a `GpuExportBuffer` by field position.
"""
mutable struct GpuExportBuffer
    mesh::MeshBuffer
    bytes::Vector{UInt8}
    byte_len::Int32
    atlas_uploaded::Bool
    last_atlas_version::UInt32
    tex_objids::Vector{UInt}
    tex_versions::Vector{UInt64}
    tex_w::Vector{Int32}
    tex_h::Vector{Int32}
end

function GpuExportBuffer(;
    vcap::Int = 65536,
    icap::Int = 196608,
    bcap::Int = 128,
    sdf_cap::Int = Int(SDF_PARAM_CAPACITY),
    byte_cap::Int = 262144,
)
    tcap = 16
    return GpuExportBuffer(
        MeshBuffer(vcap, icap, bcap, sdf_cap),
        Vector{UInt8}(undef, max(byte_cap, Int(GPU_EXPORT_HEADER_BYTES))),
        Int32(0),
        false,
        UInt32(0),
        zeros(UInt, tcap),
        zeros(UInt64, tcap),
        zeros(Int32, tcap),
        zeros(Int32, tcap),
    )
end

"""
    reset_gpu_export!(buf::GpuExportBuffer) -> Nothing

Reset `buf`'s exported byte length and atlas/texture dirty-tracking state without freeing
allocated capacity (`0 B` allocation).
"""
function reset_gpu_export!(buf::GpuExportBuffer)::Nothing
    reset_mesh!(buf.mesh)
    buf.byte_len = Int32(0)
    buf.atlas_uploaded = false
    buf.last_atlas_version = UInt32(0)
    fill!(buf.tex_objids, UInt(0))
    fill!(buf.tex_versions, UInt64(0))
    fill!(buf.tex_w, Int32(0))
    fill!(buf.tex_h, Int32(0))
    return nothing
end

"""
    gpu_export_bytes(buf::GpuExportBuffer) -> SubArray{UInt8, 1}

Return a convenience `SubArray` view over `buf.bytes[1:Int(buf.byte_len)]`.
Note that retaining a `SubArray` wrapper allocates in Julia; for `0 B/frame` hot paths,
use the `Int32` byte count returned by [`gpu_export_frame!`](@ref) with `buf.bytes`.
"""
@inline function gpu_export_bytes(buf::GpuExportBuffer)
    return @view buf.bytes[1:Int(buf.byte_len)]
end

"""
    gpu_atlas_pixels(atlas::SDFFontAtlas) -> Vector{UInt8}

Return the backing 8-bit SDF pixel buffer for `atlas` (`0 B` allocation) so an external
executor can upload dirty atlas regions without traversing Julia fields.
"""
@inline gpu_atlas_pixels(atlas::SDFFontAtlas)::Vector{UInt8} = atlas.pixels

"""
    gpu_texture_pixels(list::DrawList, slot::Integer) -> Vector{UInt32}

Return the backing `ARGB8888` pixel buffer for 1-based texture `slot` in `list` (`0 B` allocation).
Returns an empty `Vector{UInt32}` if `slot` is out of range.
"""
@inline function gpu_texture_pixels(list::DrawList, slot::Integer)::Vector{UInt32}
    s = Int(slot)
    (s < 1 || s > Int(list.tex_count)) && return _EMPTY_TEX_PIXELS
    return @inbounds list.textures[s].pixels
end

# ---------------------------------------------------------------------------
# Pure `@inbounds` little-endian byte encoding / decoding helpers
# ---------------------------------------------------------------------------

@inline _ge_align8(n::Int)::Int = (n + 7) & ~7

@inline function _ge_zero_pad!(bytes::Vector{UInt8}, from::Int, to::Int)::Nothing
    @inbounds for i in from:to
        bytes[i] = 0x00
    end
    return nothing
end

@inline function _ge_put_u8!(bytes::Vector{UInt8}, off::Int, v::UInt8)::Int
    @inbounds bytes[off] = v
    return off + 1
end

@inline function _ge_put_u16!(bytes::Vector{UInt8}, off::Int, v::UInt16)::Int
    @inbounds begin
        bytes[off]     = UInt8(v & 0x00ff)
        bytes[off + 1] = UInt8((v >> 8) & 0x00ff)
    end
    return off + 2
end

@inline function _ge_put_u32!(bytes::Vector{UInt8}, off::Int, v::UInt32)::Int
    @inbounds begin
        bytes[off]     = UInt8(v & 0x000000ff)
        bytes[off + 1] = UInt8((v >> 8) & 0x000000ff)
        bytes[off + 2] = UInt8((v >> 16) & 0x000000ff)
        bytes[off + 3] = UInt8((v >> 24) & 0x000000ff)
    end
    return off + 4
end

@inline function _ge_put_u64!(bytes::Vector{UInt8}, off::Int, v::UInt64)::Int
    @inbounds begin
        bytes[off]     = UInt8(v & 0xff)
        bytes[off + 1] = UInt8((v >> 8) & 0xff)
        bytes[off + 2] = UInt8((v >> 16) & 0xff)
        bytes[off + 3] = UInt8((v >> 24) & 0xff)
        bytes[off + 4] = UInt8((v >> 32) & 0xff)
        bytes[off + 5] = UInt8((v >> 40) & 0xff)
        bytes[off + 6] = UInt8((v >> 48) & 0xff)
        bytes[off + 7] = UInt8((v >> 56) & 0xff)
    end
    return off + 8
end

@inline _ge_put_i32!(bytes::Vector{UInt8}, off::Int, v::Int32)::Int =
    _ge_put_u32!(bytes, off, reinterpret(UInt32, v))

@inline _ge_put_f32!(bytes::Vector{UInt8}, off::Int, v::Float32)::Int =
    _ge_put_u32!(bytes, off, reinterpret(UInt32, v))

@inline function _ge_get_u8(bytes::AbstractVector{UInt8}, off::Int)::UInt8
    return @inbounds bytes[off]
end

@inline function _ge_get_u16(bytes::AbstractVector{UInt8}, off::Int)::UInt16
    @inbounds return UInt16(bytes[off]) | (UInt16(bytes[off + 1]) << 8)
end

@inline function _ge_get_u32(bytes::AbstractVector{UInt8}, off::Int)::UInt32
    @inbounds return UInt32(bytes[off]) |
                     (UInt32(bytes[off + 1]) << 8) |
                     (UInt32(bytes[off + 2]) << 16) |
                     (UInt32(bytes[off + 3]) << 24)
end

@inline function _ge_get_u64(bytes::AbstractVector{UInt8}, off::Int)::UInt64
    @inbounds return UInt64(bytes[off]) |
                     (UInt64(bytes[off + 1]) << 8) |
                     (UInt64(bytes[off + 2]) << 16) |
                     (UInt64(bytes[off + 3]) << 24) |
                     (UInt64(bytes[off + 4]) << 32) |
                     (UInt64(bytes[off + 5]) << 40) |
                     (UInt64(bytes[off + 6]) << 48) |
                     (UInt64(bytes[off + 7]) << 56)
end

@inline _ge_get_i32(bytes::AbstractVector{UInt8}, off::Int)::Int32 =
    reinterpret(Int32, _ge_get_u32(bytes, off))

@inline _ge_get_f32(bytes::AbstractVector{UInt8}, off::Int)::Float32 =
    reinterpret(Float32, _ge_get_u32(bytes, off))

function _ge_ensure_tex_slots!(buf::GpuExportBuffer, nt::Int)::Nothing
    cur = length(buf.tex_objids)
    if nt > cur
        new_cap = max(nt, cur * 2)
        resize!(buf.tex_objids, new_cap)
        resize!(buf.tex_versions, new_cap)
        resize!(buf.tex_w, new_cap)
        resize!(buf.tex_h, new_cap)
        @inbounds for i in (cur + 1):new_cap
            buf.tex_objids[i] = UInt(0)
            buf.tex_versions[i] = UInt64(0)
            buf.tex_w[i] = Int32(0)
            buf.tex_h[i] = Int32(0)
        end
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Encoder
# ---------------------------------------------------------------------------

"""
    gpu_export_frame!(buf::GpuExportBuffer, list::DrawList, atlas::SDFFontAtlas,
                      viewport_w::Int32, viewport_h::Int32,
                      drawable_w::Int32, drawable_h::Int32,
                      clear_color::ColorRGBA, snap_pixels::Bool) -> Int32
    gpu_export_frame!(buf::GpuExportBuffer, list::DrawList, atlas::SDFFontAtlas,
                      viewport_w::Int32, viewport_h::Int32;
                      clear_color = rgba(11, 17, 32),
                      drawable_w = viewport_w, drawable_h = viewport_h,
                      snap_pixels = true) -> Int32

Tessellate `list` into `buf.mesh` (using the 7-argument `tessellate!` overload with
`sx = drawable_w / viewport_w`, `sy = drawable_h / viewport_h` when `snap_pixels` is `true`)
and serialize the `SGCB` v1.0 binary command buffer into `buf.bytes` (`0 B/frame` in steady state).
Returns the total exported byte count.
"""
function gpu_export_frame!(buf::GpuExportBuffer, list::DrawList, atlas::SDFFontAtlas,
                           viewport_w::Int32, viewport_h::Int32,
                           drawable_w::Int32, drawable_h::Int32,
                           clear_color::ColorRGBA, snap_pixels::Bool)::Int32
    vw = max(viewport_w, Int32(1))
    vh = max(viewport_h, Int32(1))
    dw = max(drawable_w, Int32(1))
    dh = max(drawable_h, Int32(1))
    sx = Float32(dw) / Float32(vw)
    sy = Float32(dh) / Float32(vh)

    _tessellate_impl!(buf.mesh, list, atlas, vw, vh, snap_pixels ? sx : 0.0f0, snap_pixels ? sy : 0.0f0, false)
    m = buf.mesh

    n_verts = Int(m.vcount)
    n_inds  = Int(m.icount)
    n_batch = Int(m.bcount)
    n_sdf   = Int(m.sdf_count)
    n_blur  = Int(m.blur_count)
    n_tex   = Int(list.tex_count)

    atlas_off    = Int(GPU_EXPORT_HEADER_BYTES)
    textures_off = _ge_align8(atlas_off + Int(GPU_ATLAS_RECORD_BYTES))
    batches_off  = _ge_align8(textures_off + n_tex * Int(GPU_TEXTURE_RECORD_BYTES))
    verts_off    = _ge_align8(batches_off + n_batch * Int(GPU_BATCH_RECORD_BYTES))
    inds_off     = _ge_align8(verts_off + n_verts * Int(GPU_VERTEX_RECORD_BYTES))
    sdf_off      = _ge_align8(inds_off + n_inds * Int(GPU_INDEX_RECORD_BYTES))
    blurs_off    = _ge_align8(sdf_off + n_sdf * Int(GPU_SDF_PARAM_RECORD_BYTES))
    total_bytes  = _ge_align8(blurs_off + n_blur * Int(GPU_BLUR_OP_RECORD_BYTES))

    if total_bytes > length(buf.bytes)
        resize!(buf.bytes, max(total_bytes, length(buf.bytes) * 2))
    end
    bytes = buf.bytes

    # Atlas flags & dirty tracking (never mutates `atlas.cache`)
    c = atlas.cache
    atlas_loaded = atlas.loaded && atlas.width > Int32(0) && atlas.height > Int32(0) &&
                   length(atlas.pixels) >= Int(atlas.width) * Int(atlas.height)
    atlas_dirty = false
    atlas_full  = false
    dx = Int32(0); dy = Int32(0); dw_a = Int32(0); dh_a = Int32(0)
    if atlas_loaded
        if !buf.atlas_uploaded
            atlas_dirty = true
            atlas_full  = true
            dx = Int32(0); dy = Int32(0); dw_a = atlas.width; dh_a = atlas.height
        elseif buf.last_atlas_version != c.dirty_version
            atlas_dirty = true
            if c.dirty_h > Int32(0) && c.dirty_y >= Int32(0) && (c.dirty_y + c.dirty_h) <= atlas.height
                dx = Int32(0); dy = c.dirty_y; dw_a = atlas.width; dh_a = c.dirty_h
            else
                atlas_full = true
                dx = Int32(0); dy = Int32(0); dw_a = atlas.width; dh_a = atlas.height
            end
        end
        buf.atlas_uploaded = true
        buf.last_atlas_version = c.dirty_version
    end

    atlas_flags = UInt32(0)
    atlas_loaded      && (atlas_flags |= GPU_ATLAS_FLAG_LOADED)
    atlas_dirty       && (atlas_flags |= GPU_ATLAS_FLAG_DIRTY)
    atlas_full        && (atlas_flags |= GPU_ATLAS_FLAG_FULL_UPLOAD)
    atlas.mono_loaded && (atlas_flags |= GPU_ATLAS_FLAG_MONO_LOADED)
    atlas.bold_loaded && (atlas_flags |= GPU_ATLAS_FLAG_BOLD_LOADED)

    frame_flags = UInt32(0)
    n_sdf > 0    && (frame_flags |= GPU_FRAME_FLAG_HAS_SDF_PARAMS)
    n_blur > 0   && (frame_flags |= GPU_FRAME_FLAG_HAS_BLUR_OPS)
    atlas_loaded && (frame_flags |= GPU_FRAME_FLAG_ATLAS_LOADED)
    atlas_dirty  && (frame_flags |= GPU_FRAME_FLAG_ATLAS_DIRTY)
    atlas_full   && (frame_flags |= GPU_FRAME_FLAG_ATLAS_FULL_UPLOAD)

    # 1. Header (128 B at offset 0 -> 1-based index 1)
    p = 1
    p = _ge_put_u32!(bytes, p, GPU_EXPORT_MAGIC)
    p = _ge_put_u16!(bytes, p, GPU_EXPORT_VERSION_MAJOR)
    p = _ge_put_u16!(bytes, p, GPU_EXPORT_VERSION_MINOR)
    p = _ge_put_u32!(bytes, p, UInt32(GPU_EXPORT_HEADER_BYTES))
    p = _ge_put_u32!(bytes, p, UInt32(total_bytes))
    p = _ge_put_u32!(bytes, p, frame_flags)
    p = _ge_put_u32!(bytes, p, clear_color.argb)
    p = _ge_put_i32!(bytes, p, vw)
    p = _ge_put_i32!(bytes, p, vh)
    p = _ge_put_i32!(bytes, p, dw)
    p = _ge_put_i32!(bytes, p, dh)
    p = _ge_put_f32!(bytes, p, sx)
    p = _ge_put_f32!(bytes, p, sy)
    p = _ge_put_u32!(bytes, p, UInt32(n_verts))
    p = _ge_put_u32!(bytes, p, n_verts > 0 ? UInt32(verts_off) : UInt32(0))
    p = _ge_put_u32!(bytes, p, UInt32(n_inds))
    p = _ge_put_u32!(bytes, p, n_inds > 0 ? UInt32(inds_off) : UInt32(0))
    p = _ge_put_u32!(bytes, p, UInt32(n_batch))
    p = _ge_put_u32!(bytes, p, n_batch > 0 ? UInt32(batches_off) : UInt32(0))
    p = _ge_put_u32!(bytes, p, UInt32(n_sdf))
    p = _ge_put_u32!(bytes, p, n_sdf > 0 ? UInt32(sdf_off) : UInt32(0))
    p = _ge_put_u32!(bytes, p, UInt32(n_blur))
    p = _ge_put_u32!(bytes, p, n_blur > 0 ? UInt32(blurs_off) : UInt32(0))
    p = _ge_put_u32!(bytes, p, UInt32(n_tex))
    p = _ge_put_u32!(bytes, p, n_tex > 0 ? UInt32(textures_off) : UInt32(0))
    p = _ge_put_u32!(bytes, p, UInt32(atlas_off))
    p = _ge_put_u32!(bytes, p, UInt32(0)) # extension_count
    p = _ge_put_u32!(bytes, p, UInt32(0)) # extension_offset
    p = _ge_put_u32!(bytes, p, UInt32(max(list.count, Int32(0))))
    p = _ge_put_u32!(bytes, p, UInt32(max(m.sdf_overflow_count, Int32(0))))
    p = _ge_put_u32!(bytes, p, UInt32(max(m.blur_fallback_count, Int32(0))))
    p = _ge_put_u32!(bytes, p, UInt32(max(m.blur_reuse_count, Int32(0))))
    p = _ge_put_u32!(bytes, p, UInt32(0)) # reserved0

    # 2. Atlas record (48 B)
    p = atlas_off + 1
    atlas_byte_len = atlas_loaded ? UInt32(Int(atlas.width) * Int(atlas.height)) : UInt32(0)
    p = _ge_put_i32!(bytes, p, atlas.width)
    p = _ge_put_i32!(bytes, p, atlas.height)
    p = _ge_put_f32!(bytes, p, atlas.base_px)
    p = _ge_put_f32!(bytes, p, atlas.spread_px)
    p = _ge_put_u32!(bytes, p, c.dirty_version)
    p = _ge_put_u32!(bytes, p, atlas_flags)
    p = _ge_put_i32!(bytes, p, dx)
    p = _ge_put_i32!(bytes, p, dy)
    p = _ge_put_i32!(bytes, p, dw_a)
    p = _ge_put_i32!(bytes, p, dh_a)
    p = _ge_put_u32!(bytes, p, GPU_PIXEL_FORMAT_R8)
    p = _ge_put_u32!(bytes, p, atlas_byte_len)
    _ge_zero_pad!(bytes, p, textures_off)

    # 3. Texture records (32 B each)
    p = textures_off + 1
    if n_tex > 0
        _ge_ensure_tex_slots!(buf, n_tex)
        texs = list.textures
        @inbounds for i in 1:n_tex
            tex = texs[i]
            oid = objectid(tex)
            valid = tex.width > Int32(0) && tex.height > Int32(0) &&
                    length(tex.pixels) >= Int(tex.width) * Int(tex.height)
            tflags = UInt16(0)
            if !valid
                tflags |= GPU_TEX_FLAG_INVALID
            else
                if buf.tex_objids[i] != oid || buf.tex_w[i] != tex.width || buf.tex_h[i] != tex.height
                    tflags |= GPU_TEX_FLAG_REALLOC | GPU_TEX_FLAG_DIRTY
                elseif buf.tex_versions[i] != tex.version
                    tflags |= GPU_TEX_FLAG_DIRTY
                end
                buf.tex_objids[i] = oid
                buf.tex_w[i] = tex.width
                buf.tex_h[i] = tex.height
                buf.tex_versions[i] = tex.version
            end
            p = _ge_put_u64!(bytes, p, UInt64(oid))
            p = _ge_put_u64!(bytes, p, tex.version)
            p = _ge_put_u16!(bytes, p, UInt16(i))
            p = _ge_put_u16!(bytes, p, tflags)
            p = _ge_put_i32!(bytes, p, tex.width)
            p = _ge_put_i32!(bytes, p, tex.height)
            p = _ge_put_u32!(bytes, p, GPU_PIXEL_FORMAT_ARGB8888)
        end
    end
    _ge_zero_pad!(bytes, p, batches_off)

    # 4. Batch records (48 B each, encoded field-by-field)
    p = batches_off + 1
    if n_batch > 0
        batches = m.batches
        @inbounds for i in 1:n_batch
            bc = batches[i]
            bflags = UInt8(0)
            bc.has_clip                  && (bflags |= GPU_BATCH_FLAG_HAS_CLIP)
            bc.rclip_param >= Int32(0)   && (bflags |= GPU_BATCH_FLAG_HAS_RCLIP)
            bc.blur_op != 0x00           && (bflags |= GPU_BATCH_FLAG_HAS_BLUR_OP)
            bc.tex_slot != UInt16(0)     && (bflags |= GPU_BATCH_FLAG_HAS_TEXTURE)

            pcx = bc.has_clip ? unsafe_trunc(Int32, floor(Float32(bc.clip_x) * sx)) : Int32(0)
            pcy = bc.has_clip ? unsafe_trunc(Int32, floor(Float32(bc.clip_y) * sy)) : Int32(0)
            pcw = bc.has_clip ? unsafe_trunc(Int32, ceil(Float32(bc.clip_w) * sx)) : Int32(0)
            pch = bc.has_clip ? unsafe_trunc(Int32, ceil(Float32(bc.clip_h) * sy)) : Int32(0)

            p = _ge_put_i32!(bytes, p, bc.index_offset)
            p = _ge_put_i32!(bytes, p, bc.index_count)
            p = _ge_put_i32!(bytes, p, bc.clip_x)
            p = _ge_put_i32!(bytes, p, bc.clip_y)
            p = _ge_put_i32!(bytes, p, bc.clip_w)
            p = _ge_put_i32!(bytes, p, bc.clip_h)
            p = _ge_put_i32!(bytes, p, bc.rclip_param)
            p = _ge_put_u16!(bytes, p, bc.tex_slot)
            p = _ge_put_u8!(bytes, p, bc.blur_op)
            p = _ge_put_u8!(bytes, p, bflags)
            p = _ge_put_i32!(bytes, p, pcx)
            p = _ge_put_i32!(bytes, p, pcy)
            p = _ge_put_i32!(bytes, p, pcw)
            p = _ge_put_i32!(bytes, p, pch)
        end
    end
    _ge_zero_pad!(bytes, p, verts_off)

    # 5. Vertices (24 B each)
    p = verts_off + 1
    if n_verts > 0
        verts = m.vertices
        @inbounds for i in 1:n_verts
            v = verts[i]
            p = _ge_put_f32!(bytes, p, v.x)
            p = _ge_put_f32!(bytes, p, v.y)
            p = _ge_put_f32!(bytes, p, v.u)
            p = _ge_put_f32!(bytes, p, v.v)
            p = _ge_put_u32!(bytes, p, v.color)
            p = _ge_put_f32!(bytes, p, v.mode)
        end
    end
    _ge_zero_pad!(bytes, p, inds_off)

    # 6. Indices (4 B each)
    p = inds_off + 1
    if n_inds > 0
        inds = m.indices
        @inbounds for i in 1:n_inds
            p = _ge_put_u32!(bytes, p, inds[i])
        end
    end
    _ge_zero_pad!(bytes, p, sdf_off)

    # 7. SDF params (48 B each)
    p = sdf_off + 1
    if n_sdf > 0
        sdfs = m.sdf_params
        @inbounds for i in 1:n_sdf
            sp = sdfs[i]
            p = _ge_put_f32!(bytes, p, sp.cx)
            p = _ge_put_f32!(bytes, p, sp.cy)
            p = _ge_put_f32!(bytes, p, sp.hx)
            p = _ge_put_f32!(bytes, p, sp.hy)
            p = _ge_put_f32!(bytes, p, sp.radius)
            p = _ge_put_f32!(bytes, p, sp.sigma)
            p = _ge_put_f32!(bytes, p, sp.spread)
            p = _ge_put_f32!(bytes, p, sp.flags)
            p = _ge_put_f32!(bytes, p, sp.dx)
            p = _ge_put_f32!(bytes, p, sp.dy)
            p = _ge_put_f32!(bytes, p, sp.aux0)
            p = _ge_put_f32!(bytes, p, sp.aux1)
        end
    end
    _ge_zero_pad!(bytes, p, blurs_off)

    # 8. Dual Kawase blur ops (72 B each, matching native capture & pass math)
    p = blurs_off + 1
    if n_blur > 0
        blurs = m.blur_ops
        smax = max(sx, sy)
        @inbounds for i in 1:n_blur
            op = blurs[i]
            px0 = clamp(unsafe_trunc(Int32, floor(op.x0 * sx)), Int32(0), dw)
            px1 = clamp(unsafe_trunc(Int32, ceil(op.x1 * sx)), px0, dw)
            py0 = clamp(unsafe_trunc(Int32, floor(Float32(dh) - op.y1 * sy)), Int32(0), dh)
            py1 = clamp(unsafe_trunc(Int32, ceil(Float32(dh) - op.y0 * sy)), py0, dh)
            r_phys = op.blur_radius * smax
            offset = _blur_kawase_offset(r_phys, op.levels)
            margin_px = _blur_total_margin(offset, op.levels)
            blit_x0 = max(px0 - margin_px, Int32(0))
            blit_y0 = max(py0 - margin_px, Int32(0))
            blit_x1 = min(px1 + margin_px, dw)
            blit_y1 = min(py1 + margin_px, dh)
            pass_count = Int32(2) * op.levels

            p = _ge_put_f32!(bytes, p, op.x0)
            p = _ge_put_f32!(bytes, p, op.y0)
            p = _ge_put_f32!(bytes, p, op.x1)
            p = _ge_put_f32!(bytes, p, op.y1)
            p = _ge_put_f32!(bytes, p, op.blur_radius)
            p = _ge_put_f32!(bytes, p, offset)
            p = _ge_put_i32!(bytes, p, op.levels)
            p = _ge_put_i32!(bytes, p, pass_count)
            p = _ge_put_i32!(bytes, p, margin_px)
            p = _ge_put_i32!(bytes, p, op.reuse_count)
            p = _ge_put_i32!(bytes, p, px0)
            p = _ge_put_i32!(bytes, p, py0)
            p = _ge_put_i32!(bytes, p, px1)
            p = _ge_put_i32!(bytes, p, py1)
            p = _ge_put_i32!(bytes, p, blit_x0)
            p = _ge_put_i32!(bytes, p, blit_y0)
            p = _ge_put_i32!(bytes, p, blit_x1)
            p = _ge_put_i32!(bytes, p, blit_y1)
        end
    end
    _ge_zero_pad!(bytes, p, total_bytes)

    buf.byte_len = Int32(total_bytes)
    return Int32(total_bytes)
end

@inline function gpu_export_frame!(buf::GpuExportBuffer, list::DrawList, atlas::SDFFontAtlas,
                                   viewport_w::Int32, viewport_h::Int32;
                                   clear_color::ColorRGBA = rgba(11, 17, 32),
                                   drawable_w::Int32 = viewport_w,
                                   drawable_h::Int32 = viewport_h,
                                   snap_pixels::Bool = true)::Int32
    return gpu_export_frame!(buf, list, atlas, viewport_w, viewport_h,
                             drawable_w, drawable_h, clear_color, snap_pixels)
end

# ---------------------------------------------------------------------------
# Reference Decoder & Untrusted-Buffer Validator (`0 B/frame`)
# ---------------------------------------------------------------------------

"""
    gpu_decode_header(bytes::AbstractVector{UInt8}) -> GpuExportHeader

Decode the 128-byte [`GpuExportHeader`](@ref) from offset `0` of `bytes`.
Uses `@inbounds` without per-call bounds checks; call [`gpu_validate_buffer`](@ref) first on untrusted inputs.
"""
function gpu_decode_header(bytes::AbstractVector{UInt8})::GpuExportHeader
    return GpuExportHeader(
        _ge_get_u32(bytes, 1),
        _ge_get_u16(bytes, 5),
        _ge_get_u16(bytes, 7),
        _ge_get_u32(bytes, 9),
        _ge_get_u32(bytes, 13),
        _ge_get_u32(bytes, 17),
        _ge_get_u32(bytes, 21),
        _ge_get_i32(bytes, 25),
        _ge_get_i32(bytes, 29),
        _ge_get_i32(bytes, 33),
        _ge_get_i32(bytes, 37),
        _ge_get_f32(bytes, 41),
        _ge_get_f32(bytes, 45),
        _ge_get_u32(bytes, 49),
        _ge_get_u32(bytes, 53),
        _ge_get_u32(bytes, 57),
        _ge_get_u32(bytes, 61),
        _ge_get_u32(bytes, 65),
        _ge_get_u32(bytes, 69),
        _ge_get_u32(bytes, 73),
        _ge_get_u32(bytes, 77),
        _ge_get_u32(bytes, 81),
        _ge_get_u32(bytes, 85),
        _ge_get_u32(bytes, 89),
        _ge_get_u32(bytes, 93),
        _ge_get_u32(bytes, 97),
        _ge_get_u32(bytes, 101),
        _ge_get_u32(bytes, 105),
        _ge_get_u32(bytes, 109),
        _ge_get_u32(bytes, 113),
        _ge_get_u32(bytes, 117),
        _ge_get_u32(bytes, 121),
        _ge_get_u32(bytes, 125),
    )
end

"""
    gpu_decode_atlas(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader) -> GpuAtlasRecord

Decode the 48-byte [`GpuAtlasRecord`](@ref) referenced by `hdr.atlas_offset`.
Uses `@inbounds` without per-call bounds checks; call [`gpu_validate_buffer`](@ref) first on untrusted inputs.
"""
function gpu_decode_atlas(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader)::GpuAtlasRecord
    base = Int(hdr.atlas_offset) + 1
    return GpuAtlasRecord(
        _ge_get_i32(bytes, base),
        _ge_get_i32(bytes, base + 4),
        _ge_get_f32(bytes, base + 8),
        _ge_get_f32(bytes, base + 12),
        _ge_get_u32(bytes, base + 16),
        _ge_get_u32(bytes, base + 20),
        _ge_get_i32(bytes, base + 24),
        _ge_get_i32(bytes, base + 28),
        _ge_get_i32(bytes, base + 32),
        _ge_get_i32(bytes, base + 36),
        _ge_get_u32(bytes, base + 40),
        _ge_get_u32(bytes, base + 44),
    )
end

"""
    gpu_decode_texture(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int) -> GpuTextureRecord

Decode the 1-based `idx`-th [`GpuTextureRecord`](@ref) from `bytes`.
Uses `@inbounds` without per-call bounds checks; call [`gpu_validate_buffer`](@ref) first and pass `1 <= idx <= hdr.texture_count`.
"""
function gpu_decode_texture(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int)::GpuTextureRecord
    base = Int(hdr.textures_offset) + (idx - 1) * Int(GPU_TEXTURE_RECORD_BYTES) + 1
    return GpuTextureRecord(
        _ge_get_u64(bytes, base),
        _ge_get_u64(bytes, base + 8),
        _ge_get_u16(bytes, base + 16),
        _ge_get_u16(bytes, base + 18),
        _ge_get_i32(bytes, base + 20),
        _ge_get_i32(bytes, base + 24),
        _ge_get_u32(bytes, base + 28),
    )
end

"""
    gpu_decode_batch(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int) -> GpuBatchRecord

Decode the 1-based `idx`-th [`GpuBatchRecord`](@ref) from `bytes`.
Uses `@inbounds` without per-call bounds checks; call [`gpu_validate_buffer`](@ref) first and pass `1 <= idx <= hdr.batch_count`.
"""
function gpu_decode_batch(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int)::GpuBatchRecord
    base = Int(hdr.batches_offset) + (idx - 1) * Int(GPU_BATCH_RECORD_BYTES) + 1
    return GpuBatchRecord(
        _ge_get_i32(bytes, base),
        _ge_get_i32(bytes, base + 4),
        _ge_get_i32(bytes, base + 8),
        _ge_get_i32(bytes, base + 12),
        _ge_get_i32(bytes, base + 16),
        _ge_get_i32(bytes, base + 20),
        _ge_get_i32(bytes, base + 24),
        _ge_get_u16(bytes, base + 28),
        _ge_get_u8(bytes, base + 30),
        _ge_get_u8(bytes, base + 31),
        _ge_get_i32(bytes, base + 32),
        _ge_get_i32(bytes, base + 36),
        _ge_get_i32(bytes, base + 40),
        _ge_get_i32(bytes, base + 44),
    )
end

"""
    gpu_decode_vertex(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int) -> Vertex

Decode the 1-based `idx`-th 24-byte [`Vertex`](@ref) from `bytes`.
Uses `@inbounds` without per-call bounds checks; call [`gpu_validate_buffer`](@ref) first and pass `1 <= idx <= hdr.vertex_count`.
"""
function gpu_decode_vertex(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int)::Vertex
    base = Int(hdr.vertices_offset) + (idx - 1) * Int(GPU_VERTEX_RECORD_BYTES) + 1
    return Vertex(
        _ge_get_f32(bytes, base),
        _ge_get_f32(bytes, base + 4),
        _ge_get_f32(bytes, base + 8),
        _ge_get_f32(bytes, base + 12),
        _ge_get_u32(bytes, base + 16),
        _ge_get_f32(bytes, base + 20),
    )
end

"""
    gpu_decode_index(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int) -> UInt32

Decode the 1-based `idx`-th `UInt32` index from `bytes`.
Uses `@inbounds` without per-call bounds checks; call [`gpu_validate_buffer`](@ref) first and pass `1 <= idx <= hdr.index_count`.
"""
@inline function gpu_decode_index(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int)::UInt32
    base = Int(hdr.indices_offset) + (idx - 1) * Int(GPU_INDEX_RECORD_BYTES) + 1
    return _ge_get_u32(bytes, base)
end

"""
    gpu_decode_sdf_param(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int) -> SdfParams

Decode the 1-based `idx`-th 48-byte `SdfParams` record from `bytes`.
Uses `@inbounds` without per-call bounds checks; call [`gpu_validate_buffer`](@ref) first and pass `1 <= idx <= hdr.sdf_param_count`.
"""
function gpu_decode_sdf_param(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int)::SdfParams
    base = Int(hdr.sdf_params_offset) + (idx - 1) * Int(GPU_SDF_PARAM_RECORD_BYTES) + 1
    return SdfParams(
        _ge_get_f32(bytes, base),
        _ge_get_f32(bytes, base + 4),
        _ge_get_f32(bytes, base + 8),
        _ge_get_f32(bytes, base + 12),
        _ge_get_f32(bytes, base + 16),
        _ge_get_f32(bytes, base + 20),
        _ge_get_f32(bytes, base + 24),
        _ge_get_f32(bytes, base + 28),
        _ge_get_f32(bytes, base + 32),
        _ge_get_f32(bytes, base + 36),
        _ge_get_f32(bytes, base + 40),
        _ge_get_f32(bytes, base + 44),
    )
end

"""
    gpu_decode_blur_op(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int) -> GpuBlurOpRecord

Decode the 1-based `idx`-th 72-byte [`GpuBlurOpRecord`](@ref) from `bytes`.
Uses `@inbounds` without per-call bounds checks; call [`gpu_validate_buffer`](@ref) first and pass `1 <= idx <= hdr.blur_op_count`.
"""
function gpu_decode_blur_op(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int)::GpuBlurOpRecord
    base = Int(hdr.blur_ops_offset) + (idx - 1) * Int(GPU_BLUR_OP_RECORD_BYTES) + 1
    return GpuBlurOpRecord(
        _ge_get_f32(bytes, base),
        _ge_get_f32(bytes, base + 4),
        _ge_get_f32(bytes, base + 8),
        _ge_get_f32(bytes, base + 12),
        _ge_get_f32(bytes, base + 16),
        _ge_get_f32(bytes, base + 20),
        _ge_get_i32(bytes, base + 24),
        _ge_get_i32(bytes, base + 28),
        _ge_get_i32(bytes, base + 32),
        _ge_get_i32(bytes, base + 36),
        _ge_get_i32(bytes, base + 40),
        _ge_get_i32(bytes, base + 44),
        _ge_get_i32(bytes, base + 48),
        _ge_get_i32(bytes, base + 52),
        _ge_get_i32(bytes, base + 56),
        _ge_get_i32(bytes, base + 60),
        _ge_get_i32(bytes, base + 64),
        _ge_get_i32(bytes, base + 68),
    )
end

"""
    gpu_decode_extension(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int) -> GpuExtEntry

Decode the 1-based `idx`-th 16-byte [`GpuExtEntry`](@ref) from `bytes`.
Uses `@inbounds` without per-call bounds checks; call [`gpu_validate_buffer`](@ref) first and pass `1 <= idx <= hdr.extension_count`.
"""
function gpu_decode_extension(bytes::AbstractVector{UInt8}, hdr::GpuExportHeader, idx::Int)::GpuExtEntry
    base = Int(hdr.extension_offset) + (idx - 1) * Int(GPU_EXT_ENTRY_BYTES) + 1
    return GpuExtEntry(
        _ge_get_u32(bytes, base),
        _ge_get_u32(bytes, base + 4),
        _ge_get_u32(bytes, base + 8),
        _ge_get_u32(bytes, base + 12),
    )
end

@inline function _ge_valid_section(off::UInt32, count::UInt32, stride::Int32,
                                    hdr_bytes::UInt32, total_bytes::UInt32)::Bool
    count == UInt32(0) && return true
    off < hdr_bytes && return false
    (off & UInt32(7)) != UInt32(0) && return false
    end_u64 = UInt64(off) + UInt64(count) * UInt64(stride)
    return end_u64 <= UInt64(total_bytes)
end

"""
    gpu_validate_buffer(bytes::AbstractVector{UInt8}, len::Int = length(bytes)) -> Bool

Validate an untrusted `SGCB` v1.0 command buffer (`0 B` allocation), checking magic,
version, header size, 8-byte section alignment, overflow-safe bounds, cross-table indices,
and unknown `GPU_EXT_FLAG_REQUIRED` extensions.
"""
function gpu_validate_buffer(bytes::AbstractVector{UInt8}, len::Int = length(bytes))::Bool
    (len < Int(GPU_EXPORT_HEADER_BYTES) || length(bytes) < len) && return false
    hdr = gpu_decode_header(bytes)
    hdr.magic == GPU_EXPORT_MAGIC || return false
    hdr.version_major == GPU_EXPORT_VERSION_MAJOR || return false
    hdr.header_bytes >= UInt32(GPU_EXPORT_HEADER_BYTES) || return false
    hdr.header_bytes <= hdr.total_bytes || return false
    UInt64(hdr.total_bytes) <= UInt64(len) || return false
    (hdr.viewport_w >= Int32(1) && hdr.viewport_h >= Int32(1)) || return false
    (hdr.drawable_w >= Int32(1) && hdr.drawable_h >= Int32(1)) || return false

    _ge_valid_section(hdr.vertices_offset, hdr.vertex_count, GPU_VERTEX_RECORD_BYTES, hdr.header_bytes, hdr.total_bytes) || return false
    _ge_valid_section(hdr.indices_offset, hdr.index_count, GPU_INDEX_RECORD_BYTES, hdr.header_bytes, hdr.total_bytes) || return false
    _ge_valid_section(hdr.batches_offset, hdr.batch_count, GPU_BATCH_RECORD_BYTES, hdr.header_bytes, hdr.total_bytes) || return false
    _ge_valid_section(hdr.sdf_params_offset, hdr.sdf_param_count, GPU_SDF_PARAM_RECORD_BYTES, hdr.header_bytes, hdr.total_bytes) || return false
    _ge_valid_section(hdr.blur_ops_offset, hdr.blur_op_count, GPU_BLUR_OP_RECORD_BYTES, hdr.header_bytes, hdr.total_bytes) || return false
    _ge_valid_section(hdr.textures_offset, hdr.texture_count, GPU_TEXTURE_RECORD_BYTES, hdr.header_bytes, hdr.total_bytes) || return false
    _ge_valid_section(hdr.extension_offset, hdr.extension_count, GPU_EXT_ENTRY_BYTES, hdr.header_bytes, hdr.total_bytes) || return false

    if hdr.atlas_offset != UInt32(0)
        _ge_valid_section(hdr.atlas_offset, UInt32(1), GPU_ATLAS_RECORD_BYTES, hdr.header_bytes, hdr.total_bytes) || return false
        ar = gpu_decode_atlas(bytes, hdr)
        (ar.width >= Int32(0) && ar.height >= Int32(0)) || return false
        if ar.byte_length > UInt32(0)
            UInt64(ar.width) * UInt64(ar.height) == UInt64(ar.byte_length) || return false
        end
    end

    # Cross-table batch checks
    n_batch = Int(hdr.batch_count)
    idx_cap = UInt64(hdr.index_count)
    sdf_cap = UInt64(hdr.sdf_param_count)
    tex_cap = UInt64(hdr.texture_count)
    blur_cap = UInt64(hdr.blur_op_count)
    for i in 1:n_batch
        b = gpu_decode_batch(bytes, hdr, i)
        (b.index_offset >= Int32(0) && b.index_count >= Int32(0)) || return false
        UInt64(b.index_offset) + UInt64(b.index_count) <= idx_cap || return false
        b.rclip_param >= Int32(-1) || return false
        if b.rclip_param >= Int32(0)
            UInt64(b.rclip_param) < sdf_cap || return false
        end
        UInt64(b.tex_slot) <= tex_cap || return false
        UInt64(b.blur_op) <= blur_cap || return false
    end

    # Blur op sanity
    n_blur = Int(hdr.blur_op_count)
    for i in 1:n_blur
        bo = gpu_decode_blur_op(bytes, hdr, i)
        (bo.levels >= Int32(0) && bo.levels <= GLASS_BLUR_MAX_LEVELS) || return false
        bo.pass_count == Int32(2) * bo.levels || return false
        bo.reuse_count >= Int32(0) || return false
    end

    # Extension directory checks (v1.0 has no known required extensions)
    n_ext = Int(hdr.extension_count)
    for i in 1:n_ext
        ext = gpu_decode_extension(bytes, hdr, i)
        (ext.flags & GPU_EXT_FLAG_REQUIRED) != UInt32(0) && return false
        if ext.byte_length > UInt32(0)
            _ge_valid_section(ext.byte_offset, UInt32(1), Int32(0), hdr.header_bytes, hdr.total_bytes) || return false
            UInt64(ext.byte_offset) + UInt64(ext.byte_length) <= UInt64(hdr.total_bytes) || return false
        end
    end

    return true
end
