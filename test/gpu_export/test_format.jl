# Binary GPU command-buffer (`SGCB` v1.0) format, dirty-tracking, validation & 0-alloc tests (ADR-0016, PR 03).

const _GF = Strata

@inline function _gf_le_u16(b::AbstractVector{UInt8}, off0::Int)::UInt16
    return UInt16(b[off0 + 1]) | (UInt16(b[off0 + 2]) << 8)
end

@inline function _gf_le_u32(b::AbstractVector{UInt8}, off0::Int)::UInt32
    return UInt32(b[off0 + 1]) | (UInt32(b[off0 + 2]) << 8) |
           (UInt32(b[off0 + 3]) << 16) | (UInt32(b[off0 + 4]) << 24)
end

@inline function _gf_le_i32(b::AbstractVector{UInt8}, off0::Int)::Int32
    return reinterpret(Int32, _gf_le_u32(b, off0))
end

@inline function _gf_le_f32(b::AbstractVector{UInt8}, off0::Int)::Float32
    return reinterpret(Float32, _gf_le_u32(b, off0))
end

@testset "SGCB v1.0 binary format, dirty tracking, validation & 0 B/frame" begin
    # 1. Unexported until PR 05
    exported = Set(names(Strata))
    for sym in (
        :GPU_EXPORT_MAGIC, :GPU_EXPORT_VERSION_MAJOR, :GPU_EXPORT_VERSION_MINOR,
        :GPU_EXPORT_HEADER_BYTES, :GpuExportHeader, :GpuAtlasRecord, :GpuTextureRecord,
        :GpuBatchRecord, :GpuBlurOpRecord, :GpuExtEntry, :GpuExportBuffer,
        :reset_gpu_export!, :gpu_export_frame!, :gpu_export_bytes,
        :gpu_atlas_pixels, :gpu_texture_pixels,
        :gpu_validate_buffer, :gpu_decode_header, :gpu_decode_atlas,
        :gpu_decode_texture, :gpu_decode_batch, :gpu_decode_vertex,
        :gpu_decode_index, :gpu_decode_sdf_param, :gpu_decode_blur_op,
        :gpu_decode_extension,
    )
        @test !(sym in exported)
        @test isdefined(Strata, sym)
    end

    # 2. isbits and exact wire sizes
    for (T, sz) in (
        (_GF.GpuExportHeader, 128),
        (_GF.GpuAtlasRecord, 48),
        (_GF.GpuTextureRecord, 32),
        (_GF.GpuBatchRecord, 48),
        (_GF.GpuBlurOpRecord, 72),
        (_GF.GpuExtEntry, 16),
    )
        @test isbitstype(T)
        @test sizeof(T) == sz
    end

    # 3. Byte-level DataView-style offset check + field-order BatchCmd vs GpuBatchRecord
    atlas = empty_sdf_atlas()
    list = DrawList(64)
    buf = _GF.GpuExportBuffer(; vcap = 1024, icap = 3072, bcap = 32, byte_cap = 32768)

    tex = Texture2D(4, 4)
    texture_set_pixel!(tex, 1, 1, rgba(10, 20, 30, 255))
    draw!(list, Rect(10.0f0, 20.0f0, 40.0f0, 30.0f0), Fill(rgba(255, 0, 0)))
    set_clip!(list, 5.0f0, 5.0f0, 50.0f0, 40.0f0)
    _GF.set_rounded_clip!(list, 8.0f0, 8.0f0, 44.0f0, 34.0f0, 6.0f0)
    draw!(list, Rect(12.0f0, 12.0f0, 16.0f0, 16.0f0), tex)
    draw_glass!(list, Rect(14.0f0, 14.0f0, 30.0f0, 20.0f0), glass_style(dark_theme()))
    reset_clip!(list)

    nbytes = _GF.gpu_export_frame!(buf, list, atlas, Int32(320), Int32(200);
                                   drawable_w = Int32(640), drawable_h = Int32(400),
                                   clear_color = rgba(1, 2, 3, 255))
    raw = _GF.gpu_export_bytes(buf)
    @test length(raw) == Int(nbytes)
    @test _GF.gpu_validate_buffer(raw)

    # Check raw header offsets directly
    @test _gf_le_u32(raw, 0) == _GF.GPU_EXPORT_MAGIC
    @test _gf_le_u16(raw, 4) == UInt16(1)
    @test _gf_le_u16(raw, 6) == UInt16(0)
    @test _gf_le_u32(raw, 8) == UInt32(128)
    @test _gf_le_u32(raw, 12) == UInt32(nbytes)
    @test _gf_le_u32(raw, 20) == rgba(1, 2, 3, 255).argb
    @test _gf_le_i32(raw, 24) == Int32(320)
    @test _gf_le_i32(raw, 28) == Int32(200)
    @test _gf_le_i32(raw, 32) == Int32(640)
    @test _gf_le_i32(raw, 36) == Int32(400)
    @test _gf_le_f32(raw, 40) == 2.0f0
    @test _gf_le_f32(raw, 44) == 2.0f0

    hdr = _GF.gpu_decode_header(raw)
    @test hdr.magic == _GF.GPU_EXPORT_MAGIC
    @test hdr.source_cmd_count == UInt32(length(list))
    @test hdr.vertex_count == UInt32(buf.mesh.vcount)
    @test hdr.index_count == UInt32(buf.mesh.icount)
    @test hdr.batch_count == UInt32(buf.mesh.bcount)
    @test hdr.sdf_param_count == UInt32(buf.mesh.sdf_count)
    @test hdr.blur_op_count == UInt32(buf.mesh.blur_count)
    @test hdr.texture_count == UInt32(1)
    @test hdr.atlas_offset == UInt32(128)
    @test hdr.extension_count == UInt32(0)

    # Check GpuBatchRecord field-order encoding (offset 28=tex_slot, 30=blur_op, 31=batch_flags)
    for bi in 1:Int(hdr.batch_count)
        boff = Int(hdr.batches_offset) + (bi - 1) * 48
        b = _GF.gpu_decode_batch(raw, hdr, bi)
        @test _gf_le_u16(raw, boff + 28) == b.tex_slot
        @test raw[boff + 30 + 1] == b.blur_op
        @test raw[boff + 31 + 1] == b.batch_flags
        @test b.phys_clip_x == ( (b.batch_flags & _GF.GPU_BATCH_FLAG_HAS_CLIP) != 0 ? Int32(floor(Float32(b.clip_x) * 2.0f0)) : Int32(0) )
    end

    # 4. Pixel-bytes seam & non-mutating atlas dirty tracking
    @test _GF.gpu_atlas_pixels(atlas) === atlas.pixels
    @test _GF.gpu_texture_pixels(list, 1) === tex.pixels
    @test isempty(_GF.gpu_texture_pixels(list, 0))
    @test isempty(_GF.gpu_texture_pixels(list, 99))
    @test (@allocated _GF.gpu_atlas_pixels(atlas)) == 0
    @test (@allocated _GF.gpu_texture_pixels(list, 1)) == 0

    # Real loaded atlas dirty-tracking without mutating atlas.cache
    real_atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
    real_atlas.cache.dirty_x = Int32(0)
    real_atlas.cache.dirty_y = Int32(120)
    real_atlas.cache.dirty_w = Int32(1024)
    real_atlas.cache.dirty_h = Int32(48)
    saved_ver = real_atlas.cache.dirty_version
    saved_dy = real_atlas.cache.dirty_y
    saved_dh = real_atlas.cache.dirty_h

    abuf = _GF.GpuExportBuffer(; vcap = 1024, icap = 3072, bcap = 32, byte_cap = 32768)
    _GF.gpu_export_frame!(abuf, list, real_atlas, Int32(320), Int32(200))
    ahdr1 = _GF.gpu_decode_header(_GF.gpu_export_bytes(abuf))
    ar1 = _GF.gpu_decode_atlas(_GF.gpu_export_bytes(abuf), ahdr1)
    @test (ar1.atlas_flags & _GF.GPU_ATLAS_FLAG_LOADED) != 0
    @test (ar1.atlas_flags & _GF.GPU_ATLAS_FLAG_DIRTY) != 0
    @test (ar1.atlas_flags & _GF.GPU_ATLAS_FLAG_FULL_UPLOAD) != 0
    @test ar1.byte_length == UInt32(Int(real_atlas.width) * Int(real_atlas.height))
    # Must NOT mutate atlas.cache
    @test real_atlas.cache.dirty_version == saved_ver
    @test real_atlas.cache.dirty_y == saved_dy
    @test real_atlas.cache.dirty_h == saved_dh

    # Second frame with same dirty_version -> clean
    _GF.gpu_export_frame!(abuf, list, real_atlas, Int32(320), Int32(200))
    ar2 = _GF.gpu_decode_atlas(_GF.gpu_export_bytes(abuf), _GF.gpu_decode_header(_GF.gpu_export_bytes(abuf)))
    @test (ar2.atlas_flags & _GF.GPU_ATLAS_FLAG_DIRTY) == 0
    @test (ar2.atlas_flags & _GF.GPU_ATLAS_FLAG_FULL_UPLOAD) == 0

    # Bump dirty_version -> sub-rect dirty
    real_atlas.cache.dirty_version += UInt32(1)
    _GF.gpu_export_frame!(abuf, list, real_atlas, Int32(320), Int32(200))
    ar3 = _GF.gpu_decode_atlas(_GF.gpu_export_bytes(abuf), _GF.gpu_decode_header(_GF.gpu_export_bytes(abuf)))
    @test (ar3.atlas_flags & _GF.GPU_ATLAS_FLAG_DIRTY) != 0
    @test (ar3.atlas_flags & _GF.GPU_ATLAS_FLAG_FULL_UPLOAD) == 0
    @test ar3.dirty_y == Int32(120)
    @test ar3.dirty_h == Int32(48)

    # 5. Texture dirty & realloc tracking
    _GF.gpu_export_frame!(abuf, list, real_atlas, Int32(320), Int32(200))
    tr_clean = _GF.gpu_decode_texture(_GF.gpu_export_bytes(abuf), _GF.gpu_decode_header(_GF.gpu_export_bytes(abuf)), 1)
    @test tr_clean.flags == UInt16(0)

    texture_mark_dirty!(tex)
    _GF.gpu_export_frame!(abuf, list, real_atlas, Int32(320), Int32(200))
    tr_dirty = _GF.gpu_decode_texture(_GF.gpu_export_bytes(abuf), _GF.gpu_decode_header(_GF.gpu_export_bytes(abuf)), 1)
    @test tr_dirty.flags == _GF.GPU_TEX_FLAG_DIRTY

    # 6. Determinism (steady-state clean re-export, including zeroed padding bytes)
    _GF.gpu_export_frame!(abuf, list, real_atlas, Int32(320), Int32(200))
    snap1 = copy(_GF.gpu_export_bytes(abuf))
    _GF.gpu_export_frame!(abuf, list, real_atlas, Int32(320), Int32(200))
    @test _GF.gpu_export_bytes(abuf) == snap1

    # 7. Untrusted / malformed buffer rejection
    @test !_GF.gpu_validate_buffer(UInt8[0x01, 0x02])
    bad = copy(raw)
    bad[1] = 0x00 # corrupt magic
    @test !_GF.gpu_validate_buffer(bad)

    bad = copy(raw)
    bad[5] = 0x02 # wrong version_major = 2
    @test !_GF.gpu_validate_buffer(bad)

    bad = copy(raw)
    bad[9] = 0x40 # header_bytes = 64 < 128
    @test !_GF.gpu_validate_buffer(bad)

    bad = copy(raw)
    # unaligned vertices_offset (offset 52)
    bad[53] |= 0x01
    @test !_GF.gpu_validate_buffer(bad)

    bad = copy(raw)
    # overflow vertex_count = 0xffffffff (offset 48)
    bad[49] = 0xff; bad[50] = 0xff; bad[51] = 0xff; bad[52] = 0xff
    @test !_GF.gpu_validate_buffer(bad)

    bad = copy(raw)
    # truncated total_bytes
    @test !_GF.gpu_validate_buffer(bad, length(bad) - 4)

    # Batch index out-of-range check
    bad = copy(raw)
    boff0 = Int(hdr.batches_offset)
    bad[boff0 + 5] = 0xff; bad[boff0 + 6] = 0xff; bad[boff0 + 7] = 0xff; bad[boff0 + 8] = 0x0f
    @test !_GF.gpu_validate_buffer(bad)

    # Unknown REQUIRED extension rejection
    ext_buf = vcat(raw, zeros(UInt8, 16))
    ext_off = length(raw)
    # patch total_bytes (offset 12), extension_count = 1 (offset 100), extension_offset (offset 104)
    _GF._ge_put_u32!(ext_buf, 13, UInt32(length(ext_buf)))
    _GF._ge_put_u32!(ext_buf, 101, UInt32(1))
    _GF._ge_put_u32!(ext_buf, 105, UInt32(ext_off))
    _GF._ge_put_u32!(ext_buf, ext_off + 1, UInt32(0x52545244)) # "DRTR"
    _GF._ge_put_u32!(ext_buf, ext_off + 5, UInt32(0))          # optional
    @test _GF.gpu_validate_buffer(ext_buf)
    _GF._ge_put_u32!(ext_buf, ext_off + 5, _GF.GPU_EXT_FLAG_REQUIRED)
    @test !_GF.gpu_validate_buffer(ext_buf)

    # 8. 0 B/frame steady state & zero dynamic dispatch
    _GF.reset_gpu_export!(buf)
    _GF.gpu_export_frame!(buf, list, real_atlas, Int32(320), Int32(200))
    _GF.gpu_export_frame!(buf, list, real_atlas, Int32(320), Int32(200))
    @test (@allocated _GF.gpu_export_frame!(buf, list, real_atlas, Int32(320), Int32(200))) == 0
    dec_bytes = _GF.gpu_export_bytes(buf)
    @test (@allocated _GF.gpu_validate_buffer(dec_bytes)) == 0
    dec_hdr = _GF.gpu_decode_header(dec_bytes)
    @test (@allocated _GF.gpu_decode_header(dec_bytes)) == 0
    @test (@allocated _GF.gpu_decode_atlas(dec_bytes, dec_hdr)) == 0
    @test (@allocated _GF.gpu_decode_texture(dec_bytes, dec_hdr, 1)) == 0
    @test (@allocated _GF.gpu_decode_batch(dec_bytes, dec_hdr, 1)) == 0
    @test (@allocated _GF.gpu_decode_vertex(dec_bytes, dec_hdr, 1)) == 0
    @test (@allocated _GF.gpu_decode_index(dec_bytes, dec_hdr, 1)) == 0
    @test (@allocated _GF.gpu_decode_sdf_param(dec_bytes, dec_hdr, 1)) == 0
    @test (@allocated _GF.gpu_decode_blur_op(dec_bytes, dec_hdr, 1)) == 0

    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(_GF.gpu_export_frame!, (_GF.GpuExportBuffer, DrawList, SDFFontAtlas, Int32, Int32, Int32, Int32, ColorRGBA, Bool))
        assert_zero_dynamic_dispatch(_GF.gpu_validate_buffer, (SubArray{UInt8, 1, Vector{UInt8}, Tuple{UnitRange{Int64}}, true}, Int))
        assert_zero_dynamic_dispatch(_GF.gpu_decode_header, (SubArray{UInt8, 1, Vector{UInt8}, Tuple{UnitRange{Int64}}, true},))
        assert_zero_dynamic_dispatch(_GF.gpu_decode_atlas, (SubArray{UInt8, 1, Vector{UInt8}, Tuple{UnitRange{Int64}}, true}, _GF.GpuExportHeader))
        assert_zero_dynamic_dispatch(_GF.gpu_decode_texture, (SubArray{UInt8, 1, Vector{UInt8}, Tuple{UnitRange{Int64}}, true}, _GF.GpuExportHeader, Int))
        assert_zero_dynamic_dispatch(_GF.gpu_decode_batch, (SubArray{UInt8, 1, Vector{UInt8}, Tuple{UnitRange{Int64}}, true}, _GF.GpuExportHeader, Int))
        assert_zero_dynamic_dispatch(_GF.gpu_decode_vertex, (SubArray{UInt8, 1, Vector{UInt8}, Tuple{UnitRange{Int64}}, true}, _GF.GpuExportHeader, Int))
        assert_zero_dynamic_dispatch(_GF.gpu_decode_index, (SubArray{UInt8, 1, Vector{UInt8}, Tuple{UnitRange{Int64}}, true}, _GF.GpuExportHeader, Int))
        assert_zero_dynamic_dispatch(_GF.gpu_decode_sdf_param, (SubArray{UInt8, 1, Vector{UInt8}, Tuple{UnitRange{Int64}}, true}, _GF.GpuExportHeader, Int))
        assert_zero_dynamic_dispatch(_GF.gpu_decode_blur_op, (SubArray{UInt8, 1, Vector{UInt8}, Tuple{UnitRange{Int64}}, true}, _GF.GpuExportHeader, Int))
        assert_zero_dynamic_dispatch(_GF.gpu_decode_extension, (SubArray{UInt8, 1, Vector{UInt8}, Tuple{UnitRange{Int64}}, true}, _GF.GpuExportHeader, Int))
    end
end
