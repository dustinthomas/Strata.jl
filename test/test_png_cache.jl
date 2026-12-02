@testset "M4-S3: Trim-Safe PNG Export & Disk-Cached SDF Font Atlas" begin
    # 1. Texture2D & Framebuffer PNG export
    tex = Texture2D(8, 6)
    for y in 1:6, x in 1:8
        texture_set_pixel!(tex, x, y, rgba(x * 30, y * 40, 128, 255))
    end
    fb = Framebuffer(16, 12)
    clear!(fb, rgba(11, 17, 32))
    fb_big = Framebuffer(160, 120)
    clear!(fb_big, rgba(30, 100, 30))

    mktempdir() do td
        p_tex = joinpath(td, "tex.png")
        @test export_png(p_tex, tex)
        bytes = read(p_tex)
        @test bytes[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        @test bytes[13:16] == UInt8['I', 'H', 'D', 'R']
        # Width=8, Height=6 big-endian
        @test bytes[20] == UInt8(8) && bytes[24] == UInt8(6)
        @test bytes[25] == UInt8(8) && bytes[26] == UInt8(6) # 8-bit RGBA
        # Verify IHDR CRC32
        ihdr_crc_expected = Strata._png_crc32(bytes, 13, 17)
        ihdr_crc_got = (UInt32(bytes[30]) << 24) | (UInt32(bytes[31]) << 16) | (UInt32(bytes[32]) << 8) | UInt32(bytes[33])
        @test ihdr_crc_expected == ihdr_crc_got
        @test bytes[end-7:end-4] == UInt8['I', 'E', 'N', 'D']

        p_fb = joinpath(td, "fb.png")
        @test export_png(p_fb, fb)
        @test isfile(p_fb) && filesize(p_fb) > 100

        p_big = joinpath(td, "big.png")
        @test export_png(p_big, fb_big)
        @test isfile(p_big) && filesize(p_big) > 76000
    end

    # Invalid paths return false cleanly without throwing
    @test !export_png("", fb)
    @test !export_png("/nonexistent_dir_xyz/out.png", fb)

    # 2. Disk-cached SDF Font Atlas round-trip (deterministic cache-miss -> write -> hit)
    fpath = default_system_font_path()
    if !isempty(fpath)
        mktempdir() do td
            withenv("TMPDIR" => td, "TEMP" => td, "TMP" => td) do
                cpath = Strata._sdf_cache_path(fpath, 32, 1024, default_system_mono_font_path(), default_system_bold_font_path())
                rm(cpath; force = true)
                a_nocache = load_sdf_font(fpath; base_px = 32, atlas_size = 1024, use_cache = false)
                a_warm = load_sdf_font(fpath; base_px = 32, atlas_size = 1024, use_cache = true)
                a_hit = load_sdf_font(fpath; base_px = 32, atlas_size = 1024, use_cache = true)
                @test a_hit.loaded && a_nocache.loaded
                @test a_hit.pixels == a_nocache.pixels
                @test a_hit.metrics == a_nocache.metrics
                @test a_hit.mono_loaded == a_nocache.mono_loaded
                @test a_hit.bold_loaded == a_nocache.bold_loaded
                @test a_warm.pixels == a_nocache.pixels
            end
        end
    end
end
