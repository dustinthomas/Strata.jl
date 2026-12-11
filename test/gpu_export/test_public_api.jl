# Public API visibility and end-to-end usage tests for GPU Command Export (ADR-0016, PR 05).

@testset "GPU Command Export public API & internal visibility" begin
    exported = Set(names(Strata))
    expected_public = (
        :GpuShaderKind, :GPU_SHADER_MAIN_VERT, :GPU_SHADER_MAIN_FRAG,
        :GPU_SHADER_KAWASE_VERT, :GPU_SHADER_KAWASE_FRAG,
        :GpuShaderTarget, :GPU_SHADER_ES300, :GPU_SHADER_GL330,
        :gpu_shader_source, :gpu_shader_filename,
        :GPU_EXPORT_MAGIC, :GPU_EXPORT_VERSION_MAJOR, :GPU_EXPORT_VERSION_MINOR, :GPU_EXPORT_HEADER_BYTES,
        :GPU_ATLAS_RECORD_BYTES, :GPU_TEXTURE_RECORD_BYTES, :GPU_BATCH_RECORD_BYTES,
        :GPU_VERTEX_RECORD_BYTES, :GPU_INDEX_RECORD_BYTES, :GPU_SDF_PARAM_RECORD_BYTES,
        :GPU_BLUR_OP_RECORD_BYTES, :GPU_EXT_ENTRY_BYTES,
        :GPU_FRAME_FLAG_HAS_SDF_PARAMS, :GPU_FRAME_FLAG_HAS_BLUR_OPS, :GPU_FRAME_FLAG_ATLAS_LOADED,
        :GPU_FRAME_FLAG_ATLAS_DIRTY, :GPU_FRAME_FLAG_ATLAS_FULL_UPLOAD, :GPU_FRAME_FLAG_HAS_EXTENSIONS,
        :GPU_BATCH_FLAG_HAS_CLIP, :GPU_BATCH_FLAG_HAS_RCLIP, :GPU_BATCH_FLAG_HAS_BLUR_OP, :GPU_BATCH_FLAG_HAS_TEXTURE,
        :GPU_ATLAS_FLAG_LOADED, :GPU_ATLAS_FLAG_DIRTY, :GPU_ATLAS_FLAG_FULL_UPLOAD,
        :GPU_ATLAS_FLAG_MONO_LOADED, :GPU_ATLAS_FLAG_BOLD_LOADED,
        :GPU_TEX_FLAG_DIRTY, :GPU_TEX_FLAG_REALLOC, :GPU_TEX_FLAG_INVALID,
        :GPU_PIXEL_FORMAT_R8, :GPU_PIXEL_FORMAT_ARGB8888, :GPU_EXT_FLAG_REQUIRED,
        :GpuExportHeader, :GpuAtlasRecord, :GpuTextureRecord, :GpuBatchRecord, :GpuBlurOpRecord, :GpuExtEntry,
        :GpuExportBuffer, :reset_gpu_export!, :gpu_export_frame!, :gpu_export_bytes,
        :gpu_atlas_pixels, :gpu_texture_pixels,
        :gpu_validate_buffer, :gpu_decode_header, :gpu_decode_atlas, :gpu_decode_texture,
        :gpu_decode_batch, :gpu_decode_vertex, :gpu_decode_index,
        :gpu_decode_sdf_param, :gpu_decode_blur_op, :gpu_decode_extension,
    )
    for sym in expected_public
        @test sym in exported
        @test isdefined(Strata, sym)
    end

    must_stay_internal = (
        :_load_es300_shader, :_glsl_es300_to_gl330,
        :_ge_align8, :_ge_zero_pad!, :_ge_put_u8!, :_ge_put_u16!, :_ge_put_u32!,
        :_ge_put_u64!, :_ge_put_i32!, :_ge_put_f32!,
        :_ge_get_u8, :_ge_get_u16, :_ge_get_u32, :_ge_get_u64, :_ge_get_i32, :_ge_get_f32,
        :_ge_valid_section, :_EMPTY_TEX_PIXELS,
    )
    for sym in must_stay_internal
        @test !(sym in exported)
        @test isdefined(Strata, sym)
    end

    # End-to-end public API check without Strata. prefix
    atlas = empty_sdf_atlas()
    list = DrawList(32)
    tex = Texture2D(2, 2)
    draw!(list, Rect(0.0f0, 0.0f0, 40.0f0, 20.0f0), Fill(rgba(255, 255, 255)))
    draw!(list, Rect(4.0f0, 4.0f0, 12.0f0, 12.0f0), tex)
    buf = GpuExportBuffer(; vcap = 256, icap = 512, bcap = 16, byte_cap = 16384)
    n = gpu_export_frame!(buf, list, atlas, Int32(64), Int32(64))
    @test n > Int32(0)
    @test gpu_validate_buffer(buf.bytes, Int(n))
    hdr = gpu_decode_header(buf.bytes)
    @test hdr.magic == GPU_EXPORT_MAGIC
    @test hdr.total_bytes == UInt32(n)
    @test gpu_atlas_pixels(atlas) === atlas.pixels
    @test gpu_texture_pixels(list, 1) === tex.pixels
    @test startswith(gpu_shader_source(GPU_SHADER_MAIN_FRAG), "#version 300 es")
    @test gpu_shader_filename(GPU_SHADER_KAWASE_FRAG) == "shaders/es300/kawase.frag.glsl"
    reset_gpu_export!(buf)
    @test buf.byte_len == Int32(0)
end
