using Test
using Strata

@testset "PNG Decompression Bomb Limits & IDAT Cap (#80)" begin
    function _build_png80(w::Int, h::Int, bdepth::UInt8, ctype::UInt8,
                          chunks::Vector{Tuple{String, Vector{UInt8}}})
        out = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        function _chunk!(tag::String, payload::Vector{UInt8})
            len = UInt32(length(payload))
            append!(out, UInt8[(len >> 24) & 0xff, (len >> 16) & 0xff, (len >> 8) & 0xff, len & 0xff])
            start_i = length(out) + 1
            append!(out, codeunits(tag))
            append!(out, payload)
            crc = Strata._png_crc32(out, start_i, length(out) - start_i + 1)
            append!(out, UInt8[(crc >> 24) & 0xff, (crc >> 16) & 0xff, (crc >> 8) & 0xff, crc & 0xff])
        end
        ihdr = UInt8[(w >> 24) & 0xff, (w >> 16) & 0xff, (w >> 8) & 0xff, w & 0xff,
                     (h >> 24) & 0xff, (h >> 16) & 0xff, (h >> 8) & 0xff, h & 0xff,
                     bdepth, ctype, 0x00, 0x00, 0x00]
        _chunk!("IHDR", ihdr)
        for (tag, payload) in chunks
            _chunk!(tag, payload)
        end
        _chunk!("IEND", UInt8[])
        return out
    end

    function _expect_err_bytes80(bytes::Vector{UInt8}; kwargs...)::Bool
        try
            load_png(bytes; kwargs...)
            return false
        catch err
            return err isa ErrorException
        end
    end

    function _expect_err_path80(path::String; kwargs...)::Bool
        try
            load_png(path; kwargs...)
            return false
        catch err
            return err isa ErrorException
        end
    end

    function _catch_err_bytes80(bytes::Vector{UInt8}; kwargs...)
        try
            load_png(bytes; kwargs...)
            return nothing
        catch err
            return err
        end
    end

    function _catch_err_path80(path::String; kwargs...)
        try
            load_png(path; kwargs...)
            return nothing
        catch err
            return err
        end
    end

    @testset "Default max_pixels / max_raw & 16384x16384 Header Rejection" begin
        @test Strata._PNG_DEFAULT_MAX_PIXELS == 89_478_485
        @test Strata._PNG_DEFAULT_MAX_RAW == 4 * 89_478_485

        # Warm up JIT on tiny invalid input
        @test _expect_err_bytes80(UInt8[0x00])
        mktempdir() do td
            warm_p = joinpath(td, "warm.png")
            write(warm_p, UInt8[0x00])
            @test _expect_err_path80(warm_p)
        end

        # Crafted 16384x16384 RGBA8 PNG with 4 MiB IDAT payload (simulating decompression bomb)
        bomb_idat = zeros(UInt8, 4 * 1024 * 1024)
        bomb_16k = _build_png80(16384, 16384, UInt8(8), UInt8(6), [("IDAT", bomb_idat)])

        err_b = _catch_err_bytes80(bomb_16k)
        @test err_b isa ErrorException
        @test occursin("maximum supported size", err_b.msg)
        @test !occursin("Truncated", err_b.msg)
        @test (@allocated _expect_err_bytes80(bomb_16k)) < 65_536

        mktempdir() do td
            bomb_p = joinpath(td, "bomb16k.png")
            write(bomb_p, bomb_16k)
            err_p = _catch_err_path80(bomb_p)
            @test err_p isa ErrorException
            @test occursin("maximum supported size", err_p.msg)
            @test !occursin("Truncated", err_p.msg)
            @test (@allocated _expect_err_path80(bomb_p)) < 65_536
        end

        # Exact max_pixels default boundary: 89_478_486 vs 89_478_485 (Gray8)
        tiny_zlib = UInt8[0x78, 0x01, 0x01, 0x02, 0x00, 0xfd, 0xff, 0x00, 0x00, 0x00, 0x02, 0x00, 0x01]
        over_px = _build_png80(89_478_486, 1, UInt8(8), UInt8(0), [("IDAT", tiny_zlib)])
        at_px = _build_png80(89_478_485, 1, UInt8(8), UInt8(0), [("IDAT", tiny_zlib)])

        err_over_px = _catch_err_bytes80(over_px)
        @test err_over_px isa ErrorException && occursin("maximum supported size", err_over_px.msg)
        @test (@allocated _expect_err_bytes80(over_px)) < 65_536

        err_at_px = _catch_err_bytes80(at_px)
        @test err_at_px isa ErrorException && occursin("Truncated PNG image data", err_at_px.msg)

        # Derived default max_raw boundary:
        # 9459x9459 = 89_472_681 px (<= 89_478_485):
        #   RGBA16 -> expected_raw = 9459 * (9459 * 8 + 1) = 715_790_907 > 357_913_940 -> rejected with max_raw
        #   RGBA8  -> expected_raw = 9459 * (9459 * 4 + 1) = 357_900_183 <= 357_913_940 -> passes IHDR
        over_raw = _build_png80(9459, 9459, UInt8(16), UInt8(6), [("IDAT", tiny_zlib)])
        at_raw = _build_png80(9459, 9459, UInt8(8), UInt8(6), [("IDAT", tiny_zlib)])

        err_or_b = _catch_err_bytes80(over_raw)
        @test err_or_b isa ErrorException && occursin("max_raw", err_or_b.msg)
        @test (@allocated _expect_err_bytes80(over_raw)) < 65_536

        mktempdir() do td
            p_or = joinpath(td, "over_raw.png")
            write(p_or, over_raw)
            err_or_p = _catch_err_path80(p_or)
            @test err_or_p isa ErrorException && occursin("max_raw", err_or_p.msg)
            @test (@allocated _expect_err_path80(p_or)) < 65_536
        end

        err_ar = _catch_err_bytes80(at_raw)
        @test err_ar isa ErrorException && occursin("Truncated PNG image data", err_ar.msg)

        # Exact default max_raw boundary (357_913_940 vs 357_913_941) using tiny ~70-byte PNGs:
        # 22_369_621 x 4 RGBA8 -> npix = 89_478_484 <= 89_478_485, expected_raw = 4 * (22_369_621 * 4 + 1) = 357_913_940
        # 89_478_485 x 1 RGBA8 -> npix = 89_478_485 <= 89_478_485, expected_raw = 1 * (89_478_485 * 4 + 1) = 357_913_941
        exact_raw_at = _build_png80(22_369_621, 4, UInt8(8), UInt8(6), [("IDAT", tiny_zlib)])
        exact_raw_over = _build_png80(89_478_485, 1, UInt8(8), UInt8(6), [("IDAT", tiny_zlib)])
        err_era = _catch_err_bytes80(exact_raw_at)
        @test err_era isa ErrorException && occursin("Truncated PNG image data", err_era.msg)
        err_ero_b = _catch_err_bytes80(exact_raw_over)
        @test err_ero_b isa ErrorException && occursin("max_raw", err_ero_b.msg)
        @test (@allocated _expect_err_bytes80(exact_raw_over)) < 65_536
        mktempdir() do td
            p_era = joinpath(td, "exact_raw_at.png")
            p_ero = joinpath(td, "exact_raw_over.png")
            write(p_era, exact_raw_at)
            write(p_ero, exact_raw_over)
            err_era_p = _catch_err_path80(p_era)
            @test err_era_p isa ErrorException && occursin("Truncated PNG image data", err_era_p.msg)
            err_ero_p = _catch_err_path80(p_ero)
            @test err_ero_p isa ErrorException && occursin("max_raw", err_ero_p.msg)
            @test (@allocated _expect_err_path80(p_ero)) < 65_536
        end
        err_ero_raised = _catch_err_bytes80(exact_raw_over; max_raw = Strata._PNG_DEFAULT_MAX_RAW + 1)
        @test err_ero_raised isa ErrorException && occursin("Truncated PNG image data", err_ero_raised.msg)
    end

    @testset "IHDR-Scaled Total Compressed IDAT Byte Cap & Streaming" begin
        # Monotonic scaling with dimensions, color type, and bit depth; no Int overflow
        c_gray8 = Strata._png_default_max_idat(100 * (100 * 1 + 1))
        c_rgb8 = Strata._png_default_max_idat(100 * (100 * 3 + 1))
        c_rgba8 = Strata._png_default_max_idat(100 * (100 * 4 + 1))
        c_rgba16 = Strata._png_default_max_idat(100 * (100 * 8 + 1))
        @test c_gray8 < c_rgb8 < c_rgba8 < c_rgba16
        @test Strata._png_default_max_idat(typemax(Int) - 10) == typemax(Int)

        # 4x3 RGBA8 -> expected_raw = 3 * (4*4 + 1) = 51; cap = 51 + 5 + 6 + 4096 = 4158
        cap43 = Strata._png_default_max_idat(51)
        @test cap43 == 4158

        # Single 4 MiB garbage IDAT chunk behind 4x3 RGBA8 IHDR
        four_mib = zeros(UInt8, 4 * 1024 * 1024)
        idat_bomb = _build_png80(4, 3, UInt8(8), UInt8(6), [("IDAT", four_mib)])
        err_ib = _catch_err_bytes80(idat_bomb)
        @test err_ib isa ErrorException
        @test occursin("IDAT", err_ib.msg) && occursin("exceeds expected size", err_ib.msg)
        @test (@allocated _expect_err_bytes80(idat_bomb)) < 65_536

        mktempdir() do td
            p_ib = joinpath(td, "idat_bomb.png")
            write(p_ib, idat_bomb)
            err_ip = _catch_err_path80(p_ib)
            @test err_ip isa ErrorException
            @test occursin("IDAT", err_ip.msg) && occursin("exceeds expected size", err_ip.msg)
            @test (@allocated _expect_err_path80(p_ib)) < 65_536
        end

        # Multi-chunk IDAT stream crossing cap on chunk 3 (2048 + 2048 + 4 MiB)
        multi_bomb = _build_png80(4, 3, UInt8(8), UInt8(6), [
            ("IDAT", zeros(UInt8, 2048)),
            ("IDAT", zeros(UInt8, 2048)),
            ("IDAT", four_mib),
        ])
        @test _expect_err_bytes80(multi_bomb)
        @test (@allocated _expect_err_bytes80(multi_bomb)) < 65_536
        mktempdir() do td
            p_mb = joinpath(td, "multi_bomb.png")
            write(p_mb, multi_bomb)
            @test _expect_err_path80(p_mb)
            @test (@allocated _expect_err_path80(p_mb)) < 65_536
        end

        # Many-tiny-IDAT-chunks bomb (small ~65 KiB and ~160 KiB files; no large allocation)
        tiny_1b_chunks = [("IDAT", UInt8[0x00]) for _ in 1:5_000]
        many_tiny_1b = _build_png80(4, 3, UInt8(8), UInt8(6), tiny_1b_chunks)
        err_mt1 = _catch_err_bytes80(many_tiny_1b)
        @test err_mt1 isa ErrorException && occursin("IDAT", err_mt1.msg) && occursin("exceeds expected size", err_mt1.msg)
        @test (@allocated _expect_err_bytes80(many_tiny_1b)) < 65_536

        tiny_4b_chunks = [("IDAT", UInt8[0x00, 0x00, 0x00, 0x00]) for _ in 1:10_000]
        many_tiny_4b = _build_png80(4, 3, UInt8(8), UInt8(6), tiny_4b_chunks)
        err_mt4 = _catch_err_bytes80(many_tiny_4b)
        @test err_mt4 isa ErrorException && occursin("IDAT", err_mt4.msg) && occursin("exceeds expected size", err_mt4.msg)
        @test (@allocated _expect_err_bytes80(many_tiny_4b)) < 65_536

        mktempdir() do td
            p_mt1 = joinpath(td, "many_tiny_1b.png")
            p_mt4 = joinpath(td, "many_tiny_4b.png")
            write(p_mt1, many_tiny_1b)
            write(p_mt4, many_tiny_4b)
            err_mt1_p = _catch_err_path80(p_mt1)
            err_mt4_p = _catch_err_path80(p_mt4)
            @test err_mt1_p isa ErrorException && occursin("IDAT", err_mt1_p.msg) && occursin("exceeds expected size", err_mt1_p.msg)
            @test err_mt4_p isa ErrorException && occursin("IDAT", err_mt4_p.msg) && occursin("exceeds expected size", err_mt4_p.msg)
            @test (@allocated _expect_err_path80(p_mt1)) < 65_536
            @test (@allocated _expect_err_path80(p_mt4)) < 65_536
        end

        # Exact IDAT cap boundary: cap43 + 1 rejected (single & split)
        over_one_single = _build_png80(4, 3, UInt8(8), UInt8(6), [("IDAT", zeros(UInt8, cap43 + 1))])
        err_o1 = _catch_err_bytes80(over_one_single)
        @test err_o1 isa ErrorException && occursin("IDAT", err_o1.msg)

        over_one_split = _build_png80(4, 3, UInt8(8), UInt8(6), [
            ("IDAT", zeros(UInt8, cap43)),
            ("IDAT", UInt8[0x00]),
        ])
        err_os = _catch_err_bytes80(over_one_split)
        @test err_os isa ErrorException && occursin("IDAT", err_os.msg)

        # Valid 4x3 PNG: exact max_idat == idat_len succeeds, idat_len - 1 rejects
        tex43 = Texture2D(4, 3)
        for y in 1:3, x in 1:4
            texture_set_pixel!(tex43, x, y, rgba(x * 30, y * 40, 50, 255))
        end
        mktempdir() do td
            p43 = joinpath(td, "valid43.png")
            @test export_png(p43, tex43)
            b43 = read(p43)
            # Valid 4x3 stored zlib length = 2 (hdr) + 5 (blk) + 51 (raw) + 4 (adler) = 62
            idat_len = 62
            @test load_png(b43; max_idat = idat_len).pixels == tex43.pixels
            @test load_png(p43; max_idat = idat_len).pixels == tex43.pixels
            err_m1_b = _catch_err_bytes80(b43; max_idat = idat_len - 1)
            err_m1_p = _catch_err_path80(p43; max_idat = idat_len - 1)
            @test err_m1_b isa ErrorException && occursin("IDAT", err_m1_b.msg)
            @test err_m1_p isa ErrorException && occursin("IDAT", err_m1_p.msg)

            # Streaming ancillary skip: 2 MiB tEXt chunk before IDAT is skipped without buffering
            raw43 = UInt8[]
            for y in 1:3
                push!(raw43, 0x00)
                for x in 1:4
                    px = tex43.pixels[(y - 1) * 4 + x]
                    push!(raw43, UInt8((px >> 16) & 0xff), UInt8((px >> 8) & 0xff),
                                 UInt8(px & 0xff), UInt8((px >> 24) & 0xff))
                end
            end
            n43 = length(raw43)
            z43 = UInt8[0x78, 0x01, 0x01, UInt8(n43 & 0xff), UInt8((n43 >> 8) & 0xff),
                        UInt8((n43 ⊻ 0xffff) & 0xff), UInt8(((n43 ⊻ 0xffff) >> 8) & 0xff)]
            append!(z43, raw43)
            a43 = Strata._png_adler32(raw43)
            append!(z43, UInt8[(a43 >> 24) & 0xff, (a43 >> 16) & 0xff, (a43 >> 8) & 0xff, a43 & 0xff])

            big_text_png = _build_png80(4, 3, UInt8(8), UInt8(6), [
                ("tEXt", fill(UInt8('a'), 2 * 1024 * 1024)),
                ("IDAT", z43),
            ])
            p_text = joinpath(td, "big_text.png")
            write(p_text, big_text_png)
            # Warmup
            @test load_png(p_text).pixels == tex43.pixels
            alloc_text = @allocated load_png(p_text)
            @test alloc_text < 256_000

            # Indexed PNG (PLTE + tRNS) via both path and bytes
            plte2 = UInt8[255, 0, 0, 0, 255, 0]
            scan41 = UInt8[0x00, 0x00, 0x01, 0x01, 0x00]
            n41 = length(scan41)
            z41 = UInt8[0x78, 0x01, 0x01, UInt8(n41 & 0xff), UInt8((n41 >> 8) & 0xff),
                        UInt8((n41 ⊻ 0xffff) & 0xff), UInt8(((n41 ⊻ 0xffff) >> 8) & 0xff)]
            append!(z41, scan41)
            a41 = Strata._png_adler32(scan41)
            append!(z41, UInt8[(a41 >> 24) & 0xff, (a41 >> 16) & 0xff, (a41 >> 8) & 0xff, a41 & 0xff])
            idx_png = _build_png80(4, 1, UInt8(8), UInt8(3), [
                ("PLTE", plte2),
                ("tRNS", UInt8[128]),
                ("IDAT", z41),
            ])
            p_idx = joinpath(td, "indexed.png")
            write(p_idx, idx_png)
            @test load_png(p_idx).pixels == load_png(idx_png).pixels
        end
    end

    @testset "Explicit Limit Raising & Keyword Validation" begin
        tiny_zlib = UInt8[0x78, 0x01, 0x01, 0x02, 0x00, 0xfd, 0xff, 0x00, 0x00, 0x00, 0x02, 0x00, 0x01]
        png16k_gray8 = _build_png80(16384, 16384, UInt8(8), UInt8(0), [("IDAT", tiny_zlib)])
        png16k_rgba16 = _build_png80(16384, 16384, UInt8(16), UInt8(6), [("IDAT", tiny_zlib)])

        # Raising max_pixels allows 16384x16384 Gray8 past IHDR (expected_raw = 268_451_840 <= default max_raw)
        err_g8 = _catch_err_bytes80(png16k_gray8; max_pixels = 1 << 28)
        @test err_g8 isa ErrorException && occursin("Truncated PNG image data", err_g8.msg)

        # Raising both max_pixels and max_raw allows 16384x16384 RGBA16 past IHDR
        err_r16 = _catch_err_bytes80(png16k_rgba16; max_pixels = 1 << 28, max_raw = typemax(Int))
        @test err_r16 isa ErrorException && occursin("Truncated PNG image data", err_r16.msg)

        # Valid 4x3 RGBA8 PNG padded with empty stored deflate blocks so zlib stream > default max_idat (4158)
        tex43 = Texture2D(4, 3)
        for y in 1:3, x in 1:4
            texture_set_pixel!(tex43, x, y, rgba(x * 25, y * 35, 90, 255))
        end
        raw43 = UInt8[]
        for y in 1:3
            push!(raw43, 0x00)
            for x in 1:4
                px = tex43.pixels[(y - 1) * 4 + x]
                push!(raw43, UInt8((px >> 16) & 0xff), UInt8((px >> 8) & 0xff),
                             UInt8(px & 0xff), UInt8((px >> 24) & 0xff))
            end
        end
        padded_z = UInt8[0x78, 0x01]
        for _ in 1:900
            append!(padded_z, UInt8[0x00, 0x00, 0x00, 0xff, 0xff]) # 900 * 5 = 4500 bytes of empty stored blocks
        end
        n43 = length(raw43)
        append!(padded_z, UInt8[0x01, UInt8(n43 & 0xff), UInt8((n43 >> 8) & 0xff),
                                UInt8((n43 ⊻ 0xffff) & 0xff), UInt8(((n43 ⊻ 0xffff) >> 8) & 0xff)])
        append!(padded_z, raw43)
        a43 = Strata._png_adler32(raw43)
        append!(padded_z, UInt8[(a43 >> 24) & 0xff, (a43 >> 16) & 0xff, (a43 >> 8) & 0xff, a43 & 0xff])
        @test length(padded_z) > Strata._png_default_max_idat(n43)

        padded_png = _build_png80(4, 3, UInt8(8), UInt8(6), [("IDAT", padded_z)])
        err_pad_def = _catch_err_bytes80(padded_png)
        @test err_pad_def isa ErrorException && occursin("IDAT", err_pad_def.msg)

        dec_pad_b = load_png(padded_png; max_idat = length(padded_z))
        @test dec_pad_b.pixels == tex43.pixels

        mktempdir() do td
            p_pad = joinpath(td, "padded.png")
            write(p_pad, padded_png)
            err_pad_p = _catch_err_path80(p_pad)
            @test err_pad_p isa ErrorException && occursin("IDAT", err_pad_p.msg)
            dec_pad_p = load_png(p_pad; max_idat = length(padded_z))
            @test dec_pad_p.pixels == tex43.pixels

            # Invalid max_idat values
            for bad_id in (0, -1, Int32(0), Int32(-5))
                eb = _catch_err_bytes80(padded_png; max_idat = bad_id)
                ep = _catch_err_path80(p_pad; max_idat = bad_id)
                @test eb isa ErrorException && occursin("max_idat must be positive", eb.msg)
                @test ep isa ErrorException && occursin("max_idat must be positive", ep.msg)
            end

            # Non-Int Integer types for max_idat
            @test load_png(padded_png; max_idat = Int32(length(padded_z))).pixels == tex43.pixels
            @test load_png(p_pad; max_idat = UInt32(length(padded_z))).pixels == tex43.pixels
            @test load_png(padded_png; max_idat = UInt64(length(padded_z))).pixels == tex43.pixels
            @test load_png(p_pad; max_idat = typemax(UInt64)).pixels == tex43.pixels
        end
    end

    @testset "Existing Goldens & Repository PNG Assets Still Load" begin
        assets_dir = joinpath(@__DIR__, "..", "docs", "src", "assets")
        pngs = String[]
        for (root, _, files) in walkdir(assets_dir)
            for f in files
                endswith(f, ".png") && push!(pngs, joinpath(root, f))
            end
        end
        sort!(pngs)
        @test length(pngs) >= 20
        for p in pngs
            tex = load_png(p)
            @test tex.width > Int32(0)
            @test tex.height > Int32(0)
            @test length(tex.pixels) == Int(tex.width) * Int(tex.height)
        end
        # Spot check path vs bytes equality on a real asset
        first_tex_p = load_png(pngs[1])
        first_tex_b = load_png(read(pngs[1]))
        @test first_tex_p.width == first_tex_b.width
        @test first_tex_p.height == first_tex_b.height
        @test first_tex_p.pixels == first_tex_b.pixels

        # Round-trip a 256x128 Texture2D under default limits
        tex_rt = Texture2D(256, 128)
        for y in 1:128, x in 1:256
            texture_set_pixel!(tex_rt, x, y, rgba((x * 3) % 256, (y * 5) % 256, (x + y) % 256, 255))
        end
        mktempdir() do td
            p_rt = joinpath(td, "rt256.png")
            @test export_png(p_rt, tex_rt)
            @test load_png(p_rt).pixels == tex_rt.pixels
            @test load_png(read(p_rt)).pixels == tex_rt.pixels
        end
    end
end
