using Test
using Strata

@testset "M12-S3: Pure-Julia load_png" begin
    @testset "Pure-Julia load_png Round-Trip & Compressed PNGs" begin
        tex = Texture2D(12, 8)
        for y in 1:8, x in 1:12
            c = rgba((x * 20) % 256, (y * 30) % 256, ((x + y) * 15) % 256, (x + y) % 2 == 0 ? 255 : 180)
            texture_set_pixel!(tex, x, y, c)
        end
        tmp_dir = ""
        mktempdir() do td
            tmp_dir = td
            tmp_png = joinpath(td, "roundtrip.png")
            @test export_png(tmp_png, tex)

            dec_path = load_png(tmp_png)
            @test dec_path.width == tex.width
            @test dec_path.height == tex.height
            @test dec_path.pixels == tex.pixels

            raw_bytes = read(tmp_png)
            dec_bytes = load_png(raw_bytes)
            @test dec_bytes.width == tex.width
            @test dec_bytes.height == tex.height
            @test dec_bytes.pixels == tex.pixels
        end
        @test !ispath(tmp_dir)

        # Real compressed PNG from docs/src/assets/manual/ (fixed/dynamic Huffman + PNG filters)
        gallery_png = joinpath(@__DIR__, "..", "docs", "src", "assets", "manual", "app_gallery.png")
        if isfile(gallery_png)
            gtex = load_png(gallery_png)
            @test gtex.width > Int32(100)
            @test gtex.height > Int32(100)
            @test length(gtex.pixels) == Int(gtex.width) * Int(gtex.height)
        end

        # Synthetic BTYPE=1 (fixed Huffman) + PNG filters 1 (Sub), 2 (Up), 3 (Average), 4 (Paeth)
        function _push_bits_lsb!(bits::Vector{UInt8}, val::Int, n::Int)
            for i in 0:(n - 1)
                push!(bits, UInt8((val >> i) & 1))
            end
        end
        function _push_bits_msb!(bits::Vector{UInt8}, val::Integer, n::Int)
            for i in (n - 1):-1:0
                push!(bits, UInt8((val >> i) & 1))
            end
        end
        function _pack_bits(bits::Vector{UInt8})
            out = UInt8[]
            for i in 1:8:length(bits)
                b = UInt8(0)
                for j in 0:7
                    i + j <= length(bits) && (b |= (bits[i + j] << j))
                end
                push!(out, b)
            end
            return out
        end
        function _build_png(w::Int, h::Int, idat_zlib::Vector{UInt8})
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
                         0x08, 0x06, 0x00, 0x00, 0x00]
            _chunk!("IHDR", ihdr)
            _chunk!("IDAT", idat_zlib)
            _chunk!("IEND", UInt8[])
            return out
        end

        # 2x4 RGBA image using filter types 1, 2, 3, 4 on rows 1..4
        raw_scan = UInt8[
            0x01, 10, 20, 30, 255,  5, 5, 5, 0,       # row 1: Sub -> (10,20,30,255), (15,25,35,255)
            0x02, 2, 4, 6, 0,       3, 5, 7, 0,       # row 2: Up  -> (12,24,36,255), (18,30,42,255)
            0x03, 1, 2, 3, 0,       1, 2, 3, 0,       # row 3: Avg -> (7,14,21,127),  (13,24,34,191)
            0x04, 1, 1, 1, 0,       2, 2, 2, 0        # row 4: Paeth -> (8,15,22,127), (15,26,36,191)
        ]
        bits1 = UInt8[]
        _push_bits_lsb!(bits1, 1, 1) # BFINAL=1
        _push_bits_lsb!(bits1, 1, 2) # BTYPE=1 (fixed Huffman)
        for b in raw_scan
            if b <= 143
                _push_bits_msb!(bits1, 0x30 + Int(b), 8)
            else
                _push_bits_msb!(bits1, 0x190 + (Int(b) - 144), 9)
            end
        end
        _push_bits_msb!(bits1, 0, 7) # EOB 256
        zlib1 = UInt8[0x78, 0x9c]
        append!(zlib1, _pack_bits(bits1))
        a1 = Strata._png_adler32(raw_scan)
        append!(zlib1, UInt8[(a1 >> 24) & 0xff, (a1 >> 16) & 0xff, (a1 >> 8) & 0xff, a1 & 0xff])
        tex1 = load_png(_build_png(2, 4, zlib1))
        @test tex1.width == Int32(2) && tex1.height == Int32(4)
        _px(t, x, y) = ColorRGBA(t.pixels[(y - 1) * Int(t.width) + x])
        @test _px(tex1, 1, 1) == rgba(10, 20, 30, 255)
        @test _px(tex1, 2, 1) == rgba(15, 25, 35, 255)
        @test _px(tex1, 1, 2) == rgba(12, 24, 36, 255)
        @test _px(tex1, 2, 2) == rgba(18, 30, 42, 255)
        @test _px(tex1, 1, 3) == rgba(7, 14, 21, 127)
        @test _px(tex1, 2, 3) == rgba(13, 24, 34, 191)
        @test _px(tex1, 1, 4) == rgba(8, 15, 22, 127)
        @test _px(tex1, 2, 4) == rgba(15, 26, 36, 191)

        # Synthetic BTYPE=2 (dynamic Huffman) 1x1 RGBA image with pixel (0x00, 0x00, 0x00, 0x00)
        # Raw scanline: [0x00, 0x00, 0x00, 0x00, 0x00] (5 zeros + EOB 256)
        raw_dyn = UInt8[0x00, 0x00, 0x00, 0x00, 0x00]
        bits2 = UInt8[]
        _push_bits_lsb!(bits2, 1, 1)   # BFINAL=1
        _push_bits_lsb!(bits2, 2, 2)   # BTYPE=2 (dynamic Huffman)
        _push_bits_lsb!(bits2, 0, 5)   # HLIT=0 -> 257 lit/len codes
        _push_bits_lsb!(bits2, 0, 5)   # HDIST=0 -> 1 dist code
        _push_bits_lsb!(bits2, 15, 4)  # HCLEN=15 -> 19 CL codes
        # CL order: [16, 17, 18, 0, 8, 7, 9, 6, 5, 4, 3, 2, 10, 11, 12, 13, 14, 15, 1]
        # Canonical symbol order for len=2 on {0, 1, 17, 18}: 0=00, 1=01, 17=10, 18=11
        cl_lens = zeros(Int, 19)
        cl_lens[2] = 2; cl_lens[3] = 2; cl_lens[4] = 2; cl_lens[18] = 2
        for l in cl_lens
            _push_bits_lsb!(bits2, l, 3)
        end
        # Literal/len lengths (257): sym 0 -> len 1 (CL '1'=01), syms 1..255 (255 zeros) -> 138+117 via CL '18'=11, sym 256 -> len 1 (CL '1'=01)
        _push_bits_msb!(bits2, 0b01, 2)             # sym 0: len 1
        _push_bits_msb!(bits2, 0b11, 2); _push_bits_lsb!(bits2, 138 - 11, 7) # 138 zeros
        _push_bits_msb!(bits2, 0b11, 2); _push_bits_lsb!(bits2, 117 - 11, 7) # 117 zeros (total 255)
        _push_bits_msb!(bits2, 0b01, 2)             # sym 256: len 1
        # Dist lengths (1): sym 0 -> len 1 (CL '1'=01)
        _push_bits_msb!(bits2, 0b01, 2)
        # Encoded stream: lit 0 (code 0) x5, then EOB 256 (code 1)
        for _ in 1:5
            _push_bits_msb!(bits2, 0, 1)
        end
        _push_bits_msb!(bits2, 1, 1)
        zlib2 = UInt8[0x78, 0x9c]
        append!(zlib2, _pack_bits(bits2))
        a2 = Strata._png_adler32(raw_dyn)
        append!(zlib2, UInt8[(a2 >> 24) & 0xff, (a2 >> 16) & 0xff, (a2 >> 8) & 0xff, a2 & 0xff])
        tex2 = load_png(_build_png(1, 1, zlib2))
        @test tex2.width == Int32(1) && tex2.height == Int32(1)
        @test _px(tex2, 1, 1) == rgba(0, 0, 0, 0)

        @test_throws ErrorException load_png(UInt8[0x00, 0x01, 0x02, 0x03])
    end

    @testset "IHDR Dimension Overflow & Size Cap (#4)" begin
        function _build_ihdr_png(w::UInt32, h::UInt32, bdepth::UInt8, ctype::UInt8, idat_zlib::Vector{UInt8})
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
            _chunk!("IDAT", idat_zlib)
            _chunk!("IEND", UInt8[])
            return out
        end

        function _expect_png_error(bytes::Vector{UInt8})::Bool
            try
                load_png(bytes)
                return false
            catch err
                return err isa ErrorException
            end
        end

        # 8-byte stored zlib stream: large enough to bypass wrapped +4 size checks prior to fix
        zlib8 = UInt8[0x78, 0x01, 0x01, 0x08, 0x00, 0xf7, 0xff, 0, 0, 0, 0, 0, 0, 0, 0, 0x00, 0x08, 0x00, 0x01]
        warm_png = _build_ihdr_png(UInt32(4294967295), UInt32(4294967295), UInt8(8), UInt8(0), zlib8)
        @test _expect_png_error(warm_png)

        overflow_cases = [
            ("2863398913x2147418113 RGB (+4 wrap)", UInt32(2863398913), UInt32(2147418113), UInt8(8), UInt8(2)),
            ("2684272641x1718039348 RGBA (+4 wrap)", UInt32(2684272641), UInt32(1718039348), UInt8(8), UInt8(6)),
            ("4294967295x4294967295 Gray (negative wrap)", UInt32(4294967295), UInt32(4294967295), UInt8(8), UInt8(0)),
            ("4278190087x2147483653 Gray+Alpha (fuzz)", UInt32(4278190087), UInt32(2147483653), UInt8(8), UInt8(4)),
        ]
        for (label, w, h, bdepth, ctype) in overflow_cases
            bad = _build_ihdr_png(w, h, bdepth, ctype, zlib8)
            @test_throws ErrorException load_png(bad)
            @test _expect_png_error(bad)
            alloc = @allocated _expect_png_error(bad)
            @test alloc < 65_536
        end

        # Boundary / cap checks (2^28 = 268_435_456 pixels)
        for (w, h, ct) in [
            (UInt32(65536), UInt32(65536), UInt8(6)),
            (UInt32(16385), UInt32(16384), UInt8(0)),
            (UInt32(268435457), UInt32(1), UInt8(0)),
        ]
            over_cap = _build_ihdr_png(w, h, UInt8(8), ct, zlib8)
            err = try
                load_png(over_cap)
                nothing
            catch e
                e
            end
            @test err isa ErrorException
            @test occursin("maximum supported size", err.msg)
            @test (@allocated _expect_png_error(over_cap)) < 65_536
        end

        # Raised to hard cap (16384x16384 = 2^28) with tiny IDAT -> rejected as truncated, no Texture2D alloc
        at_cap = _build_ihdr_png(UInt32(16384), UInt32(16384), UInt8(8), UInt8(0), zlib8)
        err_cap = try
            load_png(at_cap; max_pixels = 1 << 28)
            nothing
        catch e
            e
        end
        @test err_cap isa ErrorException
        @test occursin("Truncated PNG image data", err_cap.msg)
        @test (@allocated _expect_png_error(at_cap)) < 65_536

        # Zero dimensions
        @test_throws ErrorException load_png(_build_ihdr_png(UInt32(0), UInt32(1), UInt8(8), UInt8(6), zlib8))
        @test_throws ErrorException load_png(_build_ihdr_png(UInt32(1), UInt32(0), UInt8(8), UInt8(6), zlib8))
    end

    @testset "Inflate Output Cap / Decompression Bomb (#5)" begin
        function _build_png5(w::Int, h::Int, bdepth::UInt8, ctype::UInt8, idat_zlib::Vector{UInt8})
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
            _chunk!("IDAT", idat_zlib)
            _chunk!("IEND", UInt8[])
            return out
        end

        function _expect_png5_error(bytes::Vector{UInt8})::Bool
            try
                load_png(bytes)
                return false
            catch err
                return err isa ErrorException
            end
        end

        function _catch_png5_error(bytes::Vector{UInt8})
            try
                load_png(bytes)
                return nothing
            catch err
                return err
            end
        end

        function _append_adler32_zeros!(out::Vector{UInt8}, n::Int)
            # For n zero bytes: s1 = 1, s2 = (n % 65521)
            a = (UInt32(n % 65521) << 16) | UInt32(1)
            push!(out, UInt8((a >> 24) & 0xff), UInt8((a >> 16) & 0xff),
                       UInt8((a >> 8) & 0xff), UInt8(a & 0xff))
            return out
        end

        function _zlib_stored(n::Int; block_size::Int = 65535)::Vector{UInt8}
            z = UInt8[0x78, 0x01]
            rem = n
            while true
                blk = min(rem, block_size)
                rem -= blk
                push!(z, rem == 0 ? 0x01 : 0x00)
                len = UInt16(blk)
                nlen = UInt16(len ⊻ 0xffff)
                push!(z, UInt8(len & 0xff), UInt8(len >> 8), UInt8(nlen & 0xff), UInt8(nlen >> 8))
                if blk > 0
                    old = length(z)
                    resize!(z, old + blk)
                    fill!(view(z, (old + 1):(old + blk)), 0x00)
                end
                rem == 0 && break
            end
            return _append_adler32_zeros!(z, n)
        end

        function _zlib_fixed_zeros(n::Int)::Vector{UInt8}
            out = UInt8[0x78, 0x9c]
            cur = UInt8(0)
            bitpos = 0
            @inline function _emit_bit!(b::Int)
                b != 0 && (cur |= UInt8(1) << bitpos)
                bitpos += 1
                if bitpos == 8
                    push!(out, cur)
                    cur = UInt8(0)
                    bitpos = 0
                end
            end
            @inline function _emit_lsb!(v::Integer, k::Int)
                for i in 0:(k - 1); _emit_bit!((Int(v) >> i) & 1); end
            end
            @inline function _emit_msb!(v::Integer, k::Int)
                for i in (k - 1):-1:0; _emit_bit!((Int(v) >> i) & 1); end
            end
            _emit_lsb!(1, 1) # BFINAL=1
            _emit_lsb!(1, 2) # BTYPE=1 (fixed Huffman)
            for _ in 1:n
                _emit_msb!(0x30, 8) # literal 0x00
            end
            _emit_msb!(0, 7) # EOB 256
            bitpos > 0 && push!(out, cur)
            return _append_adler32_zeros!(out, n)
        end

        function _zlib_zeros_dynamic(n::Int)::Vector{UInt8}
            @assert n >= 1
            out = UInt8[0x78, 0x9c]
            cur = UInt8(0)
            bitpos = 0
            @inline function _emit_bit!(b::Int)
                b != 0 && (cur |= UInt8(1) << bitpos)
                bitpos += 1
                if bitpos == 8
                    push!(out, cur)
                    cur = UInt8(0)
                    bitpos = 0
                end
            end
            @inline function _emit_lsb!(v::Integer, k::Int)
                for i in 0:(k - 1); _emit_bit!((Int(v) >> i) & 1); end
            end
            @inline function _emit_msb!(v::Integer, k::Int)
                for i in (k - 1):-1:0; _emit_bit!((Int(v) >> i) & 1); end
            end

            # BFINAL=1, BTYPE=2 (dynamic Huffman)
            _emit_lsb!(1, 1)
            _emit_lsb!(2, 2)
            _emit_lsb!(29, 5) # HLIT=29 -> 286 lit/len codes
            _emit_lsb!(0, 5)  # HDIST=0 -> 1 dist code
            _emit_lsb!(15, 4) # HCLEN=15 -> 19 CL codes

            # CL lengths in _CL_ORDER: len 2 at positions 2 (CL 17), 3 (CL 18), 16 (CL 2), 18 (CL 1)
            # Canonical CL codes: 1='00', 2='01', 17='10', 18='11'
            for i in 1:19
                l = (i == 2 || i == 3 || i == 16 || i == 18) ? 2 : 0
                _emit_lsb!(l, 3)
            end
            # Lit/len lengths (286): sym 0 -> len 2 (CL 2='01'), 255 zeros -> 138+117 (CL 18='11'),
            # sym 256 -> len 2 (CL 2='01'), 28 zeros (CL 18='11'), sym 285 -> len 1 (CL 1='00')
            _emit_msb!(0b01, 2)
            _emit_msb!(0b11, 2); _emit_lsb!(138 - 11, 7)
            _emit_msb!(0b11, 2); _emit_lsb!(117 - 11, 7)
            _emit_msb!(0b01, 2)
            _emit_msb!(0b11, 2); _emit_lsb!(28 - 11, 7)
            _emit_msb!(0b00, 2)
            # Dist length (1): dsym 0 -> len 1 (CL 1='00')
            _emit_msb!(0b00, 2)

            # Lit/len canonical codes: sym 285='0', sym 0='10', sym 256='11'; dist: dsym 0='0'
            # Emit 1 literal 0x00 ('10')
            _emit_msb!(0b10, 2)

            # Emit n_matches * (sym 285 + dsym 0) = 2 * n_matches zero bits in bulk
            n_matches, rem_lits = divrem(n - 1, 258)
            zero_bits = 2 * n_matches
            if zero_bits > 0
                if bitpos > 0
                    take = min(zero_bits, 8 - bitpos)
                    bitpos += take
                    zero_bits -= take
                    if bitpos == 8
                        push!(out, cur)
                        cur = UInt8(0)
                        bitpos = 0
                    end
                end
                full_bytes = zero_bits >> 3
                if full_bytes > 0
                    old = length(out)
                    resize!(out, old + full_bytes)
                    fill!(view(out, (old + 1):(old + full_bytes)), 0x00)
                end
                bitpos += (zero_bits & 7)
            end

            for _ in 1:rem_lits
                _emit_msb!(0b10, 2)
            end
            _emit_msb!(0b11, 2) # EOB 256
            bitpos > 0 && push!(out, cur)
            return _append_adler32_zeros!(out, n)
        end

        # 1. Self-check: dynamic Huffman generator produces genuine RFC 1951 back-referenced deflate
        @test Strata._zlib_inflate(_zlib_zeros_dynamic(10_000), 10_000) == zeros(UInt8, 10_000)

        # 2. 1 GiB decompression bomb (~1 MB PNG) on 1x1 8-bit grayscale (expected_raw = 2)
        bomb_zlib = _zlib_zeros_dynamic(1 << 30)
        bomb_png = _build_png5(1, 1, UInt8(8), UInt8(0), bomb_zlib)
        @test 900_000 < length(bomb_png) < 1_200_000
        # Warm up JIT
        @test _expect_png5_error(bomb_png)
        err_bomb = _catch_png5_error(bomb_png)
        @test err_bomb isa ErrorException
        @test occursin("exceeds expected size", err_bomb.msg)
        alloc_bomb = @allocated _expect_png5_error(bomb_png)
        @test alloc_bomb < 8 * 1024 * 1024

        # 3. Stored-block bomb (issue #5 original repro: 16 * 65535 = 1,048,560 bytes on 1x1 gray)
        stored_bomb = _build_png5(1, 1, UInt8(8), UInt8(0), _zlib_stored(16 * 65535))
        err_sb = _catch_png5_error(stored_bomb)
        @test err_sb isa ErrorException
        @test occursin("exceeds expected size", err_sb.msg)
        @test (@allocated _expect_png5_error(stored_bomb)) < 4 * 1024 * 1024

        # 4. Exact cap, cap + 1, and cap - 1 across all 3 deflate block types
        # 4a. Stored (BTYPE=0) on 1x1 gray (expected_raw = 2)
        tex_s = load_png(_build_png5(1, 1, UInt8(8), UInt8(0), _zlib_stored(2)))
        @test tex_s.width == Int32(1) && tex_s.height == Int32(1)
        @test ColorRGBA(tex_s.pixels[1]) == rgba(0, 0, 0, 255)
        err_s_over = _catch_png5_error(_build_png5(1, 1, UInt8(8), UInt8(0), _zlib_stored(3)))
        @test err_s_over isa ErrorException && occursin("exceeds expected size", err_s_over.msg)
        err_s_short = _catch_png5_error(_build_png5(1, 1, UInt8(8), UInt8(0), _zlib_stored(1)))
        @test err_s_short isa ErrorException && occursin("Truncated PNG image data", err_s_short.msg)

        # Multi-block stored: block 1 (2 bytes, BFINAL=0) + empty block 2 (0 bytes, BFINAL=1) -> ok
        z_mb_ok = UInt8[0x78, 0x01, 0x00, 0x02, 0x00, 0xfd, 0xff, 0x00, 0x00,
                        0x01, 0x00, 0x00, 0xff, 0xff]
        _append_adler32_zeros!(z_mb_ok, 2)
        tex_mb = load_png(_build_png5(1, 1, UInt8(8), UInt8(0), z_mb_ok))
        @test tex_mb.width == Int32(1) && tex_mb.height == Int32(1)
        # Multi-block stored: block 1 (2 bytes, BFINAL=0) + block 2 (1 byte, BFINAL=1) -> rejected
        z_mb_over = UInt8[0x78, 0x01, 0x00, 0x02, 0x00, 0xfd, 0xff, 0x00, 0x00,
                          0x01, 0x01, 0x00, 0xfe, 0xff, 0x00]
        _append_adler32_zeros!(z_mb_over, 3)
        err_mb = _catch_png5_error(_build_png5(1, 1, UInt8(8), UInt8(0), z_mb_over))
        @test err_mb isa ErrorException && occursin("exceeds expected size", err_mb.msg)

        # 4b. Fixed Huffman (BTYPE=1) on 1x1 RGBA (expected_raw = 5)
        tex_f = load_png(_build_png5(1, 1, UInt8(8), UInt8(6), _zlib_fixed_zeros(5)))
        @test tex_f.width == Int32(1) && tex_f.height == Int32(1)
        @test ColorRGBA(tex_f.pixels[1]) == rgba(0, 0, 0, 0)
        err_f_over = _catch_png5_error(_build_png5(1, 1, UInt8(8), UInt8(6), _zlib_fixed_zeros(6)))
        @test err_f_over isa ErrorException && occursin("exceeds expected size", err_f_over.msg)
        err_f_short = _catch_png5_error(_build_png5(1, 1, UInt8(8), UInt8(6), _zlib_fixed_zeros(4)))
        @test err_f_short isa ErrorException && occursin("Truncated PNG image data", err_f_short.msg)

        # 4c. Dynamic Huffman (BTYPE=2): literal boundary & back-reference boundary
        tex_d = load_png(_build_png5(1, 1, UInt8(8), UInt8(0), _zlib_zeros_dynamic(2)))
        @test tex_d.width == Int32(1) && tex_d.height == Int32(1)
        @test ColorRGBA(tex_d.pixels[1]) == rgba(0, 0, 0, 255)
        err_d_over = _catch_png5_error(_build_png5(1, 1, UInt8(8), UInt8(0), _zlib_zeros_dynamic(3)))
        @test err_d_over isa ErrorException && occursin("exceeds expected size", err_d_over.msg)
        err_d_short = _catch_png5_error(_build_png5(1, 1, UInt8(8), UInt8(0), _zlib_zeros_dynamic(1)))
        @test err_d_short isa ErrorException && occursin("Truncated PNG image data", err_d_short.msg)

        # Back-reference boundary: 1x130 gray (expected_raw = 260) uses 258-byte match -> ok
        tex_d260 = load_png(_build_png5(1, 130, UInt8(8), UInt8(0), _zlib_zeros_dynamic(260)))
        @test tex_d260.width == Int32(1) && tex_d260.height == Int32(130)
        # 1x129 gray (expected_raw = 258) with 259 bytes (1 lit + 258-byte match) -> cap+1 rejected
        err_d_match = _catch_png5_error(_build_png5(1, 129, UInt8(8), UInt8(0), _zlib_zeros_dynamic(259)))
        @test err_d_match isa ErrorException && occursin("exceeds expected size", err_d_match.msg)
    end

    @testset "Path handling: directories & AbstractString (#23)" begin
        tex = Texture2D(4, 3)
        for y in 1:3, x in 1:4
            texture_set_pixel!(tex, x, y, rgba(x * 40, y * 50, 100, 255))
        end
        mktempdir() do tmp_dir
            tmp_png = joinpath(tmp_dir, "valid.png")
            @test export_png(tmp_png, tex)

            sub_tex = load_png(SubString(tmp_png, 1))
            @test sub_tex.width == tex.width && sub_tex.height == tex.height && sub_tex.pixels == tex.pixels

            gen_tex = load_png(Test.GenericString(tmp_png))
            @test gen_tex.width == tex.width && gen_tex.height == tex.height && gen_tex.pixels == tex.pixels

            empty_dir = mktempdir(tmp_dir)
            for dpath in (tempdir(), ".", empty_dir)
                err = try
                    load_png(dpath)
                    nothing
                catch e
                    e
                end
                @test err isa ErrorException
                @test err isa ErrorException && occursin("Unable to read PNG file", err.msg)
            end

            empty_file = joinpath(tmp_dir, "empty.png")
            touch(empty_file)
            err_empty = try
                load_png(empty_file)
                nothing
            catch e
                e
            end
            @test err_empty isa ErrorException && occursin("Empty PNG file", err_empty.msg)

            for epath in ("", SubString("", 1, 0))
                err_ep = try
                    load_png(epath)
                    nothing
                catch e
                    e
                end
                @test err_ep isa ErrorException && occursin("Empty PNG file path", err_ep.msg)
            end

            missing_file = joinpath(tmp_dir, "does_not_exist.png")
            err_missing = try
                load_png(missing_file)
                nothing
            catch e
                e
            end
            @test err_missing isa ErrorException && occursin("Unable to open PNG file", err_missing.msg)
        end
    end

    @testset "POSIX FIFO non-blocking rejection (#48)" begin
        if !Sys.iswindows()
            tmp_dir = mktempdir()
            try
                fifo_path = joinpath(tmp_dir, "no_writer.png")
                run(`mkfifo $fifo_path`)
                warm_png = joinpath(tmp_dir, "warm.png")
                @test export_png(warm_png, Texture2D(2, 2))
                fifo_link = joinpath(tmp_dir, "link_fifo.png")
                symlink(fifo_path, fifo_link)

                proj = Base.active_project()
                child_script = """
                using Strata
                load_png(ARGS[1])
                println(stdout, "READY")
                flush(stdout)
                try
                    load_png(ARGS[2])
                    exit(2)
                catch e
                    if e isa ErrorException && occursin("Unable to read PNG file", e.msg)
                        exit(0)
                    else
                        exit(3)
                    end
                end
                """
                cmd = `$(Base.julia_cmd()) --startup-file=no --project=$proj -e $child_script -- $warm_png $fifo_path`
                out_pipe = Pipe()
                proc = run(pipeline(cmd; stdout = out_pipe, stderr = devnull); wait = false)
                close(out_pipe.in)

                # Wait for READY (up to 30 s for Julia startup & JIT)
                ready = false
                t_start = time()
                ready_task = @async begin
                    while !eof(out_pipe)
                        ln = readline(out_pipe)
                        if ln == "READY"
                            return true
                        end
                    end
                    return false
                end
                while !istaskdone(ready_task) && (time() - t_start) < 30.0
                    sleep(0.02)
                end
                if istaskdone(ready_task)
                    ready = fetch(ready_task)
                end
                @test ready

                # Strict 3.0 s deadline after READY
                timed_out = false
                if ready
                    t_wait = time()
                    while process_running(proc) && (time() - t_wait) < 3.0
                        sleep(0.02)
                    end
                    if process_running(proc)
                        timed_out = true
                        kill(proc, Base.SIGKILL)
                    end
                elseif process_running(proc)
                    timed_out = true
                    kill(proc, Base.SIGKILL)
                end
                wait(proc)
                close(out_pipe)
                @test !timed_out
                @test success(proc)

                if !timed_out
                    for fpath in (fifo_path, SubString(fifo_path, 1), fifo_link)
                        t_call = @elapsed begin
                            err = try
                                load_png(fpath)
                                nothing
                            catch e
                                e
                            end
                            @test err isa ErrorException && occursin("Unable to read PNG file", err.msg)
                        end
                        @test t_call < 1.0
                    end
                    if ispath("/dev/null")
                        err_dev = try
                            load_png("/dev/null")
                            nothing
                        catch e
                            e
                        end
                        @test err_dev isa ErrorException && occursin("Unable to read PNG file", err_dev.msg)
                    end
                    # Verify O_CLOEXEC (FD_CLOEXEC == 1) is set on opened fd
                    fp_clo, sz_clo, code_clo = Strata._open_regular_file(warm_png, Strata._PNG_MAX_FILE_BYTES)
                    @test code_clo == Strata.READ_FILE_OK
                    @test fp_clo != C_NULL
                    @test sz_clo > 0
                    try
                        fd_clo = ccall(:fileno, Cint, (Ptr{Cvoid},), fp_clo)
                        @test fd_clo >= Cint(0)
                        fd_flags = ccall(:fcntl, Cint, (Cint, Cint, Cint...), fd_clo, Cint(1)) # F_GETFD
                        @test (fd_flags & Cint(1)) == Cint(1) # FD_CLOEXEC
                    finally
                        ccall(:fclose, Cint, (Ptr{Cvoid},), fp_clo)
                    end
                end
            finally
                rm(tmp_dir; recursive = true, force = true)
            end
        end
    end

    @testset "Indexed PNG PLTE & Palette Index Validation (#24)" begin
        function _build_indexed_png(w::Int, h::Int, scan_rows::Vector{UInt8};
                                    plte::Union{Nothing, Vector{UInt8}} = nothing,
                                    trns::Union{Nothing, Vector{UInt8}} = nothing)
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
                         0x08, 0x03, 0x00, 0x00, 0x00]
            _chunk!("IHDR", ihdr)
            plte !== nothing && _chunk!("PLTE", plte)
            trns !== nothing && _chunk!("tRNS", trns)
            n = length(scan_rows)
            z = UInt8[0x78, 0x01, 0x01, UInt8(n & 0xff), UInt8((n >> 8) & 0xff),
                      UInt8((n ⊻ 0xffff) & 0xff), UInt8(((n ⊻ 0xffff) >> 8) & 0xff)]
            append!(z, scan_rows)
            a = Strata._png_adler32(scan_rows)
            append!(z, UInt8[(a >> 24) & 0xff, (a >> 16) & 0xff, (a >> 8) & 0xff, a & 0xff])
            _chunk!("IDAT", z)
            _chunk!("IEND", UInt8[])
            return out
        end

        function _catch_err(bytes::Vector{UInt8})
            try
                load_png(bytes)
                return nothing
            catch e
                return e
            end
        end

        # 1. Missing PLTE on 4x1 indexed PNG
        err_no_plte = _catch_err(_build_indexed_png(4, 1, UInt8[0x00, 0x00, 0x01, 0x02, 0x03]))
        @test err_no_plte isa ErrorException && occursin("Missing PLTE chunk", err_no_plte.msg)

        # 2. Empty PLTE (0 bytes)
        err_empty_plte = _catch_err(_build_indexed_png(4, 1, UInt8[0x00, 0x00, 0x00, 0x00, 0x00]; plte = UInt8[]))
        @test err_empty_plte isa ErrorException && occursin("PLTE", err_empty_plte.msg)

        # 3. Malformed PLTE (5 bytes, not a multiple of 3)
        err_mod3_plte = _catch_err(_build_indexed_png(4, 1, UInt8[0x00, 0x00, 0x00, 0x00, 0x00]; plte = UInt8[1, 2, 3, 4, 5]))
        @test err_mod3_plte isa ErrorException && occursin("PLTE", err_mod3_plte.msg)

        # 4. Oversized PLTE (771 bytes = 257 entries > 768)
        err_big_plte = _catch_err(_build_indexed_png(4, 1, UInt8[0x00, 0x00, 0x00, 0x00, 0x00]; plte = zeros(UInt8, 771)))
        @test err_big_plte isa ErrorException && occursin("PLTE", err_big_plte.msg)

        # 5. Out-of-range pixel index == entry count (idx=2 with 2-entry 6-byte PLTE)
        plte2 = UInt8[255, 0, 0, 0, 255, 0]
        err_idx_eq = _catch_err(_build_indexed_png(4, 1, UInt8[0x00, 0x00, 0x01, 0x02, 0x00]; plte = plte2))
        @test err_idx_eq isa ErrorException && occursin("palette index", err_idx_eq.msg)

        # 6. Out-of-range pixel index 0xff with 2-entry PLTE
        err_idx_ff = _catch_err(_build_indexed_png(4, 1, UInt8[0x00, 0x00, 0x01, 0x02, 0xff]; plte = plte2))
        @test err_idx_ff isa ErrorException && occursin("palette index", err_idx_ff.msg)

        # 7. Valid 4x1 indexed PNG with 2-entry PLTE and 1-entry tRNS
        tex_ok = load_png(_build_indexed_png(4, 1, UInt8[0x00, 0x00, 0x01, 0x01, 0x00]; plte = plte2, trns = UInt8[128]))
        @test tex_ok.width == Int32(4) && tex_ok.height == Int32(1)
        @test tex_ok.pixels == UInt32[
            rgba(255, 0, 0, 128).argb,
            rgba(0, 255, 0, 255).argb,
            rgba(0, 255, 0, 255).argb,
            rgba(255, 0, 0, 128).argb,
        ]

        # 8. Valid 256-entry PLTE (768 bytes) with index 0xff
        plte256 = UInt8[(i % 3 == 0 ? 10 : i % 3 == 1 ? 20 : 30) for i in 0:767]
        plte256[766] = 0xaa; plte256[767] = 0xbb; plte256[768] = 0xcc
        tex_256 = load_png(_build_indexed_png(1, 1, UInt8[0x00, 0xff]; plte = plte256))
        @test tex_256.pixels[1] == rgba(0xaa, 0xbb, 0xcc, 0xff).argb

        # Helper for custom chunk ordering (#49)
        function _build_indexed_chunks(w::Int, h::Int, chunks::Vector{Tuple{String, Vector{UInt8}}})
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
                         0x08, 0x03, 0x00, 0x00, 0x00]
            _chunk!("IHDR", ihdr)
            for (tag, payload) in chunks
                _chunk!(tag, payload)
            end
            _chunk!("IEND", UInt8[])
            return out
        end
        scan4x1 = UInt8[0x00, 0x00, 0x01, 0x01, 0x00]
        n4 = length(scan4x1)
        z4 = UInt8[0x78, 0x01, 0x01, UInt8(n4 & 0xff), UInt8((n4 >> 8) & 0xff),
                   UInt8((n4 ⊻ 0xffff) & 0xff), UInt8(((n4 ⊻ 0xffff) >> 8) & 0xff)]
        append!(z4, scan4x1)
        a4 = Strata._png_adler32(scan4x1)
        append!(z4, UInt8[(a4 >> 24) & 0xff, (a4 >> 16) & 0xff, (a4 >> 8) & 0xff, a4 & 0xff])

        # Control: PLTE before IDAT loads cleanly
        tex_before = load_png(_build_indexed_chunks(4, 1, [("PLTE", plte2), ("IDAT", z4)]))
        @test tex_before.width == Int32(4) && tex_before.height == Int32(1)

        # 9. PLTE after IDAT must be rejected (#49)
        err_plte_after = _catch_err(_build_indexed_chunks(4, 1, [("IDAT", z4), ("PLTE", plte2)]))
        @test err_plte_after isa ErrorException && occursin("PLTE", err_plte_after.msg)

        # 10. Valid PLTE before IDAT + duplicate PLTE after IDAT must be rejected (#49)
        err_plte_dup = _catch_err(_build_indexed_chunks(4, 1, [("PLTE", plte2), ("IDAT", z4), ("PLTE", plte2)]))
        @test err_plte_dup isa ErrorException && occursin("PLTE", err_plte_dup.msg)

        # 11. PLTE between two IDAT chunks must be rejected (#49)
        mid = length(z4) ÷ 2
        err_plte_mid = _catch_err(_build_indexed_chunks(4, 1, [("IDAT", z4[1:mid]), ("PLTE", plte2), ("IDAT", z4[(mid + 1):end])]))
        @test err_plte_mid isa ErrorException && occursin("PLTE", err_plte_mid.msg)

        # 12. Duplicate PLTE before IDAT (PLTE, PLTE, IDAT) must be rejected
        err_plte_dup_pre = _catch_err(_build_indexed_chunks(4, 1, [("PLTE", plte2), ("PLTE", plte2), ("IDAT", z4)]))
        @test err_plte_dup_pre isa ErrorException && occursin("Duplicate PNG PLTE", err_plte_dup_pre.msg)

        # 13. PLTE before IHDR must be rejected (without IHDR-first check, this would decode)
        function _build_chunks_raw(chunks::Vector{Tuple{String, Vector{UInt8}}})
            out = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
            for (tag, payload) in chunks
                len = UInt32(length(payload))
                append!(out, UInt8[(len >> 24) & 0xff, (len >> 16) & 0xff, (len >> 8) & 0xff, len & 0xff])
                start_i = length(out) + 1
                append!(out, codeunits(tag))
                append!(out, payload)
                crc = Strata._png_crc32(out, start_i, length(out) - start_i + 1)
                append!(out, UInt8[(crc >> 24) & 0xff, (crc >> 16) & 0xff, (crc >> 8) & 0xff, crc & 0xff])
            end
            return out
        end
        ihdr4x1 = UInt8[0, 0, 0, 4, 0, 0, 0, 1, 0x08, 0x03, 0x00, 0x00, 0x00]
        err_plte_before_ihdr = _catch_err(_build_chunks_raw([("PLTE", plte2), ("IHDR", ihdr4x1), ("IDAT", z4), ("IEND", UInt8[])]))
        @test err_plte_before_ihdr isa ErrorException && occursin("IHDR", err_plte_before_ihdr.msg)
    end

    @testset "Configurable max_pixels and max_raw Caps (#29)" begin
        function _build_png29(w::Int, h::Int, bdepth::UInt8, ctype::UInt8, idat_zlib::Vector{UInt8})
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
            _chunk!("IDAT", idat_zlib)
            _chunk!("IEND", UInt8[])
            return out
        end

        # 16384x16384 16-bit RGBA header (2^28 pixels, expected_raw = 2_147_500_032 bytes)
        zlib_tiny = UInt8[0x78, 0x01, 0x01, 0x08, 0x00, 0xf7, 0xff, 0, 0, 0, 0, 0, 0, 0, 0, 0x00, 0x08, 0x00, 0x01]
        png16k = _build_png29(16384, 16384, UInt8(16), UInt8(6), zlib_tiny)

        # Raising to hard cap 2^28 + typemax(Int) reaches inflate and fails with truncated data
        err_def = try
            load_png(png16k; max_pixels = 1 << 28, max_raw = typemax(Int))
            nothing
        catch e
            e
        end
        @test err_def isa ErrorException && occursin("Truncated PNG image data", err_def.msg)

        # Lower max_pixels rejects before inflate
        function _expect_err_kw(bytes::Vector{UInt8}; max_pixels::Int = 1 << 28, max_raw::Int = typemax(Int))
            try
                load_png(bytes; max_pixels = max_pixels, max_raw = max_raw)
                return false
            catch e
                return e isa ErrorException
            end
        end
        @test _expect_err_kw(png16k; max_pixels = 16_777_216)
        @test (@allocated _expect_err_kw(png16k; max_pixels = 16_777_216)) < 65_536
        err_mp = try
            load_png(png16k; max_pixels = 16_777_216)
            nothing
        catch e
            e
        end
        @test err_mp isa ErrorException && occursin("maximum supported size", err_mp.msg)

        # Lower max_raw rejects before inflate (with max_pixels raised above default)
        @test _expect_err_kw(png16k; max_pixels = 1 << 28, max_raw = 64 * 1024 * 1024)
        @test (@allocated _expect_err_kw(png16k; max_pixels = 1 << 28, max_raw = 64 * 1024 * 1024)) < 65_536
        err_mr = try
            load_png(png16k; max_pixels = 1 << 28, max_raw = 64 * 1024 * 1024)
            nothing
        catch e
            e
        end
        @test err_mr isa ErrorException && occursin("max_raw", err_mr.msg)

        # File path method forwards max_pixels and max_raw (including SubString)
        mktempdir() do tmp_dir
            p16k = joinpath(tmp_dir, "claim16k.png")
            write(p16k, png16k)
            @test_throws ErrorException load_png(p16k; max_pixels = 16_777_216)
            err_p16k_raw = try
                load_png(p16k; max_pixels = 1 << 28, max_raw = 64 * 1024 * 1024)
                nothing
            catch e
                e
            end
            @test err_p16k_raw isa ErrorException && occursin("max_raw", err_p16k_raw.msg)
            @test_throws ErrorException load_png(SubString(p16k, 1); max_pixels = 16_777_216)
            err_sub16k_raw = try
                load_png(SubString(p16k, 1); max_pixels = 1 << 28, max_raw = 64 * 1024 * 1024)
                nothing
            catch e
                e
            end
            @test err_sub16k_raw isa ErrorException && occursin("max_raw", err_sub16k_raw.msg)

            # Exact boundary on 4x3 8-bit RGBA (12 pixels, expected_raw = 3 * (4*4 + 1) = 51 bytes)
            tex43 = Texture2D(4, 3)
            for y in 1:3, x in 1:4
                texture_set_pixel!(tex43, x, y, rgba(x * 30, y * 40, 50, 255))
            end
            p43 = joinpath(tmp_dir, "ok43.png")
            @test export_png(p43, tex43)
            b43 = read(p43)

            @test load_png(b43; max_pixels = 12).pixels == tex43.pixels
            @test_throws ErrorException load_png(b43; max_pixels = 11)
            @test load_png(p43; max_pixels = 12).pixels == tex43.pixels
            @test_throws ErrorException load_png(p43; max_pixels = 11)

            @test load_png(b43; max_raw = 51).pixels == tex43.pixels
            @test_throws ErrorException load_png(b43; max_raw = 50)
            @test load_png(p43; max_raw = 51).pixels == tex43.pixels
            @test_throws ErrorException load_png(p43; max_raw = 50)

            # Edge cases: non-positive caps -> ErrorException; oversized max_pixels still clamped to 2^28
            @test_throws ErrorException load_png(b43; max_pixels = 0)
            @test_throws ErrorException load_png(b43; max_pixels = -1)
            @test_throws ErrorException load_png(b43; max_raw = 0)
            @test_throws ErrorException load_png(b43; max_raw = -1)
            @test_throws ErrorException load_png(p43; max_pixels = 0)
            @test_throws ErrorException load_png(p43; max_raw = -1)
            over_hard_cap = _build_png29(16385, 16384, UInt8(8), UInt8(0), zlib_tiny)
            @test_throws ErrorException load_png(over_hard_cap; max_pixels = 1 << 30)

            # Non-Int Integer caps (Int32, UInt32, UInt64, typemax(UInt64))
            @test load_png(b43; max_pixels = Int32(12), max_raw = UInt32(51)).pixels == tex43.pixels
            @test load_png(p43; max_pixels = UInt64(12), max_raw = typemax(UInt64)).pixels == tex43.pixels
            @test load_png(b43; max_pixels = typemax(UInt64), max_raw = Int32(51)).pixels == tex43.pixels
            @test_throws ErrorException load_png(b43; max_pixels = Int32(11))
            @test_throws ErrorException load_png(p43; max_raw = UInt32(50))
            @test_throws ErrorException load_png(b43; max_pixels = Int32(0))
            @test_throws ErrorException load_png(b43; max_pixels = Int32(-1))
            @test_throws ErrorException load_png(p43; max_raw = UInt32(0))
        end
    end

    @testset "Enforce max_pixels / max_raw before copying IDAT (#50)" begin
        function _build_multi_idat_png(w::Int, h::Int, bdepth::UInt8, ctype::UInt8, chunk_payload::Vector{UInt8}, nchunks::Int)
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
            for _ in 1:nchunks
                _chunk!("IDAT", chunk_payload)
            end
            _chunk!("IEND", UInt8[])
            return out
        end

        function _expect_err_bytes50(bytes::Vector{UInt8}; max_pixels::Int = 1 << 28, max_raw::Int = typemax(Int))::Bool
            try
                load_png(bytes; max_pixels = max_pixels, max_raw = max_raw)
                return false
            catch e
                return e isa ErrorException
            end
        end

        function _expect_err_path50(path::String; max_pixels::Int = 1 << 28, max_raw::Int = typemax(Int))::Bool
            try
                load_png(path; max_pixels = max_pixels, max_raw = max_raw)
                return false
            catch e
                return e isa ErrorException
            end
        end

        # 16384x16384 16-bit RGBA with 4 MiB of IDAT payload across 4 x 1 MiB IDAT chunks
        one_mib = zeros(UInt8, 1024 * 1024)
        big_png = _build_multi_idat_png(16384, 16384, UInt8(16), UInt8(6), one_mib, 4)

        # Warm up JIT on tiny input
        @test _expect_err_bytes50(UInt8[0x00])

        @test _expect_err_bytes50(big_png; max_pixels = 16_777_216)
        @test (@allocated _expect_err_bytes50(big_png; max_pixels = 16_777_216)) < 65_536
        err_bp = try
            load_png(big_png; max_pixels = 16_777_216)
            nothing
        catch e
            e
        end
        @test err_bp isa ErrorException && occursin("maximum supported size", err_bp.msg)

        @test _expect_err_bytes50(big_png; max_pixels = 1 << 28, max_raw = 64 * 1024 * 1024)
        @test (@allocated _expect_err_bytes50(big_png; max_pixels = 1 << 28, max_raw = 64 * 1024 * 1024)) < 65_536
        err_br = try
            load_png(big_png; max_pixels = 1 << 28, max_raw = 64 * 1024 * 1024)
            nothing
        catch e
            e
        end
        @test err_br isa ErrorException && occursin("max_raw", err_br.msg)

        # Path method must also reject before reading full 4 MiB file
        tmp_dir = mktempdir()
        try
            big_path = joinpath(tmp_dir, "big_16k.png")
            write(big_path, big_png)
            missing_path = joinpath(tmp_dir, "missing.png")
            @test _expect_err_path50(missing_path)

            @test _expect_err_path50(big_path; max_pixels = 16_777_216)
            @test (@allocated _expect_err_path50(big_path; max_pixels = 16_777_216)) < 65_536
            err_pp = try
                load_png(big_path; max_pixels = 16_777_216)
                nothing
            catch e
                e
            end
            @test err_pp isa ErrorException && occursin("maximum supported size", err_pp.msg)

            @test _expect_err_path50(big_path; max_pixels = 1 << 28, max_raw = 64 * 1024 * 1024)
            @test (@allocated _expect_err_path50(big_path; max_pixels = 1 << 28, max_raw = 64 * 1024 * 1024)) < 65_536
            err_pr = try
                load_png(big_path; max_pixels = 1 << 28, max_raw = 64 * 1024 * 1024)
                nothing
            catch e
                e
            end
            @test err_pr isa ErrorException && occursin("max_raw", err_pr.msg)
        finally
            rm(tmp_dir; recursive = true, force = true)
        end

        # Malformed PNG with 4 MiB IDAT before any IHDR must reject without copying IDAT
        no_ihdr = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        four_mib_len = UInt32(4 * 1024 * 1024)
        append!(no_ihdr, UInt8[(four_mib_len >> 24) & 0xff, (four_mib_len >> 16) & 0xff, (four_mib_len >> 8) & 0xff, four_mib_len & 0xff])
        append!(no_ihdr, codeunits("IDAT"))
        append!(no_ihdr, zeros(UInt8, 4 * 1024 * 1024))
        append!(no_ihdr, UInt8[0, 0, 0, 0])
        @test _expect_err_bytes50(no_ihdr)
        @test (@allocated _expect_err_bytes50(no_ihdr)) < 65_536
        err_nih = try
            load_png(no_ihdr)
            nothing
        catch e
            e
        end
        @test err_nih isa ErrorException && occursin("IHDR", err_nih.msg)

        # Non-IHDR-first file (tEXt + IHDR + 4 MiB IDAT) rejected by path loader before reading full file
        tmp_dir_ihdr = mktempdir()
        try
            text_first = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
            append!(text_first, UInt8[0, 0, 0, 4]); append!(text_first, codeunits("tEXt")); append!(text_first, codeunits("k\0v1")); append!(text_first, UInt8[0, 0, 0, 0])
            append!(text_first, UInt8[0, 0, 0, 13]); append!(text_first, codeunits("IHDR")); append!(text_first, UInt8[0, 0, 0, 1, 0, 0, 0, 1, 8, 0, 0, 0, 0]); append!(text_first, UInt8[0, 0, 0, 0])
            append!(text_first, UInt8[(four_mib_len >> 24) & 0xff, (four_mib_len >> 16) & 0xff, (four_mib_len >> 8) & 0xff, four_mib_len & 0xff])
            append!(text_first, codeunits("IDAT")); append!(text_first, zeros(UInt8, 4 * 1024 * 1024)); append!(text_first, UInt8[0, 0, 0, 0])
            p_text_first = joinpath(tmp_dir_ihdr, "text_first.png")
            write(p_text_first, text_first)
            @test _expect_err_path50(p_text_first)
            @test (@allocated _expect_err_path50(p_text_first)) < 65_536
            err_tf = try
                load_png(p_text_first)
                nothing
            catch e
                e
            end
            @test err_tf isa ErrorException && occursin("IHDR", err_tf.msg)
        finally
            rm(tmp_dir_ihdr; recursive = true, force = true)
        end

        # Short IHDR (< 13 bytes) as the last chunk must throw ErrorException (no out-of-bounds read)
        short_ihdr_last = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
                                0, 0, 0, 4, UInt8('I'), UInt8('H'), UInt8('D'), UInt8('R'),
                                0, 0, 0, 1, 0, 0, 0, 0]
        err_short_last = try
            load_png(short_ihdr_last)
            nothing
        catch e
            e
        end
        @test err_short_last isa ErrorException && occursin("IHDR", err_short_last.msg)

        # Short 12-byte IHDR whose CRC[1] == 0x00 followed by valid IDAT+IEND must also be rejected
        z1x1 = UInt8[0x78, 0x01, 0x01, 0x02, 0x00, 0xfd, 0xff, 0x00, 0x00, 0x00, 0x02, 0x00, 0x01]
        short_ihdr_12 = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
                              0, 0, 0, 12, UInt8('I'), UInt8('H'), UInt8('D'), UInt8('R'),
                              0, 0, 0, 1, 0, 0, 0, 1, 0x08, 0x00, 0x00, 0x00,
                              0x00, 0x00, 0x00, 0x00]
        append!(short_ihdr_12, UInt8[0, 0, 0, length(z1x1)]); append!(short_ihdr_12, codeunits("IDAT")); append!(short_ihdr_12, z1x1); append!(short_ihdr_12, UInt8[0, 0, 0, 0])
        append!(short_ihdr_12, UInt8[0, 0, 0, 0]); append!(short_ihdr_12, codeunits("IEND")); append!(short_ihdr_12, UInt8[0, 0, 0, 0])
        err_short_12 = try
            load_png(short_ihdr_12)
            nothing
        catch e
            e
        end
        @test err_short_12 isa ErrorException && occursin("IHDR", err_short_12.msg)

        # Duplicate IHDR (IHDR followed by IHDR) must be rejected
        ihdr1x1 = UInt8[0, 0, 0, 1, 0, 0, 0, 1, 0x08, 0x00, 0x00, 0x00, 0x00]
        dup_ihdr = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        for (tag, payload) in (("IHDR", ihdr1x1), ("IHDR", ihdr1x1), ("IDAT", z1x1), ("IEND", UInt8[]))
            len = UInt32(length(payload))
            append!(dup_ihdr, UInt8[(len >> 24) & 0xff, (len >> 16) & 0xff, (len >> 8) & 0xff, len & 0xff])
            start_i = length(dup_ihdr) + 1
            append!(dup_ihdr, codeunits(tag))
            append!(dup_ihdr, payload)
            crc = Strata._png_crc32(dup_ihdr, start_i, length(dup_ihdr) - start_i + 1)
            append!(dup_ihdr, UInt8[(crc >> 24) & 0xff, (crc >> 16) & 0xff, (crc >> 8) & 0xff, crc & 0xff])
        end
        err_dup_ihdr = try
            load_png(dup_ihdr)
            nothing
        catch e
            e
        end
        @test err_dup_ihdr isa ErrorException && occursin("Duplicate PNG IHDR", err_dup_ihdr.msg)

        # Truncated 13-byte IHDR in a 20-32 byte buffer/file (covers 17 + clen1 + 3 <= n guard)
        trunc_ihdr_24 = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
                              0, 0, 0, 13, UInt8('I'), UInt8('H'), UInt8('D'), UInt8('R'),
                              0, 0, 0, 1, 0, 0, 0, 1]
        err_trunc24 = try
            load_png(trunc_ihdr_24)
            nothing
        catch e
            e
        end
        @test err_trunc24 isa ErrorException && occursin("IHDR", err_trunc24.msg)

        trunc_ihdr_29 = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
                              0, 0, 0, 13, UInt8('I'), UInt8('H'), UInt8('D'), UInt8('R'),
                              0, 0, 0, 1, 0, 0, 0, 1, 0x08, 0x00, 0x00, 0x00, 0x00]
        err_trunc29 = try
            load_png(trunc_ihdr_29)
            nothing
        catch e
            e
        end
        @test err_trunc29 isa ErrorException && occursin("IHDR", err_trunc29.msg)

        # 13-byte first chunk that is NOT IHDR (covers tag check independently of clen1 == 13)
        non_ihdr_13 = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
                            0, 0, 0, 13, UInt8('t'), UInt8('E'), UInt8('X'), UInt8('t')]
        append!(non_ihdr_13, ihdr1x1)
        append!(non_ihdr_13, UInt8[0, 0, 0, 0])
        append!(non_ihdr_13, UInt8[0, 0, 0, length(z1x1)]); append!(non_ihdr_13, codeunits("IDAT")); append!(non_ihdr_13, z1x1); append!(non_ihdr_13, UInt8[0, 0, 0, 0])
        append!(non_ihdr_13, UInt8[0, 0, 0, 0]); append!(non_ihdr_13, codeunits("IEND")); append!(non_ihdr_13, UInt8[0, 0, 0, 0])
        err_non_ihdr_13 = try
            load_png(non_ihdr_13)
            nothing
        catch e
            e
        end
        @test err_non_ihdr_13 isa ErrorException && occursin("IHDR", err_non_ihdr_13.msg)

        tmp_dir_20_32 = mktempdir()
        try
            p_trunc24 = joinpath(tmp_dir_20_32, "trunc24.png")
            write(p_trunc24, trunc_ihdr_24)
            err_pt24 = try
                load_png(p_trunc24)
                nothing
            catch e
                e
            end
            @test err_pt24 isa ErrorException && occursin("IHDR", err_pt24.msg)

            p_non_ihdr_13 = joinpath(tmp_dir_20_32, "non_ihdr_13.png")
            write(p_non_ihdr_13, non_ihdr_13)
            err_pni13 = try
                load_png(p_non_ihdr_13)
                nothing
            catch e
                e
            end
            @test err_pni13 isa ErrorException && occursin("IHDR", err_pni13.msg)
        finally
            rm(tmp_dir_20_32; recursive = true, force = true)
        end
    end

    @testset "Header Guard & Truncated Prefix Matrix (#83)" begin
        function _zlib_stored83(raw::Vector{UInt8})::Vector{UInt8}
            n = length(raw)
            z = UInt8[0x78, 0x01, 0x01, UInt8(n & 0xff), UInt8((n >> 8) & 0xff),
                      UInt8((n ⊻ 0xffff) & 0xff), UInt8(((n ⊻ 0xffff) >> 8) & 0xff)]
            append!(z, raw)
            a = Strata._png_adler32(raw)
            append!(z, UInt8[(a >> 24) & 0xff, (a >> 16) & 0xff, (a >> 8) & 0xff, a & 0xff])
            return z
        end

        function _build_ihdr_custom83(w::UInt32, h::UInt32, bdepth::UInt8, ctype::UInt8,
                                      interlace::UInt8, idat_zlib::Vector{UInt8})::Vector{UInt8}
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
                         bdepth, ctype, 0x00, 0x00, interlace]
            _chunk!("IHDR", ihdr)
            _chunk!("IDAT", idat_zlib)
            _chunk!("IEND", UInt8[])
            return out
        end

        function _catch_err83(x)
            try
                load_png(x)
                return nothing
            catch e
                return e
            end
        end

        # 1. Truncated prefix sweep 0..40 bytes (bytes & file path): always ErrorException, never BoundsError
        tex43 = Texture2D(4, 3)
        for y in 1:3, x in 1:4
            texture_set_pixel!(tex43, x, y, rgba(x * 20, y * 30, 40, 255))
        end
        mktempdir() do td
            valid_p = joinpath(td, "valid_prefix.png")
            @test export_png(valid_p, tex43)
            valid_bytes = read(valid_p)
            @test length(valid_bytes) > 40

            for n in 0:min(40, length(valid_bytes) - 1)
                err_b = _catch_err83(valid_bytes[1:n])
                @test err_b isa ErrorException
                if n <= 7
                    @test occursin("Invalid PNG signature", err_b.msg)
                elseif n <= 32
                    @test occursin("Missing or invalid PNG IHDR", err_b.msg)
                elseif n == 33
                    @test occursin("Truncated zlib stream", err_b.msg)
                end

                pfx_p = joinpath(td, "pfx_$(n).png")
                write(pfx_p, valid_bytes[1:n])
                err_p = _catch_err83(pfx_p)
                @test err_p isa ErrorException
                if n == 0
                    @test occursin("Empty PNG file", err_p.msg)
                elseif n <= 7
                    @test occursin("Invalid PNG signature", err_p.msg)
                elseif n <= 32
                    @test occursin("Missing or invalid PNG IHDR", err_p.msg)
                elseif n == 33
                    @test occursin("Truncated zlib stream", err_p.msg)
                end
            end

            w_p, h_p, _, _, _, _, _, _ = Strata._png_parse_header_bytes(
                valid_bytes[1:33], 33, Strata._PNG_DEFAULT_MAX_PIXELS, Strata._PNG_DEFAULT_MAX_RAW
            )
            @test w_p == 4 && h_p == 3
        end

        # 2. Interlace byte guards (0x01 and 0xff) on an otherwise valid 1x1 Gray8 PNG
        z_2b = _zlib_stored83(UInt8[0x00, 0x00])
        for il in (0x01, 0xff)
            bad_il = _build_ihdr_custom83(UInt32(1), UInt32(1), UInt8(8), UInt8(0), il, z_2b)
            err_il = _catch_err83(bad_il)
            @test err_il isa ErrorException && occursin("Interlaced", err_il.msg)
        end
        mktempdir() do td
            p_il = joinpath(td, "interlaced.png")
            write(p_il, _build_ihdr_custom83(UInt32(1), UInt32(1), UInt8(8), UInt8(0), UInt8(1), z_2b))
            err_il_p = _catch_err83(p_il)
            @test err_il_p isa ErrorException && occursin("Interlaced", err_il_p.msg)
        end

        # 3. Bit depth guards (0, 1, 2, 4, 12, 32) + valid 16-bit decode control + invalid color types
        for bd in (0x00, 0x01, 0x02, 0x04, 0x0c, 0x20)
            bad_bd = _build_ihdr_custom83(UInt32(1), UInt32(1), bd, UInt8(0), UInt8(0), z_2b)
            err_bd = _catch_err83(bad_bd)
            @test err_bd isa ErrorException && occursin("bit depth", err_bd.msg)
        end
        mktempdir() do td
            p_bd = joinpath(td, "bd4.png")
            write(p_bd, _build_ihdr_custom83(UInt32(1), UInt32(1), UInt8(4), UInt8(0), UInt8(0), z_2b))
            err_bd_p = _catch_err83(p_bd)
            @test err_bd_p isa ErrorException && occursin("bit depth", err_bd_p.msg)
        end

        tex16 = load_png(_build_ihdr_custom83(UInt32(1), UInt32(1), UInt8(16), UInt8(0), UInt8(0), _zlib_stored83(UInt8[0x00, 0xab, 0xcd])))
        @test tex16.width == Int32(1) && tex16.height == Int32(1)
        @test ColorRGBA(tex16.pixels[1]) == rgba(0xab, 0xab, 0xab, 0xff)

        for ct in (0x01, 0x05, 0x07)
            bad_ct = _build_ihdr_custom83(UInt32(1), UInt32(1), UInt8(8), ct, UInt8(0), z_2b)
            err_ct = _catch_err83(bad_ct)
            @test err_ct isa ErrorException && occursin("color type", err_ct.msg)
        end

        # 4. Zero-dimension guards with matching-size valid IDAT (kills width-only and height-only mutants)
        bad_h0 = _build_ihdr_custom83(UInt32(3), UInt32(0), UInt8(8), UInt8(0), UInt8(0), _zlib_stored83(UInt8[]))
        err_h0 = _catch_err83(bad_h0)
        @test err_h0 isa ErrorException && occursin("IHDR", err_h0.msg)

        bad_w0 = _build_ihdr_custom83(UInt32(0), UInt32(1), UInt8(8), UInt8(0), UInt8(0), _zlib_stored83(UInt8[0x00]))
        err_w0 = _catch_err83(bad_w0)
        @test err_w0 isa ErrorException && occursin("IHDR", err_w0.msg)

        mktempdir() do td
            p_h0 = joinpath(td, "h0.png")
            write(p_h0, bad_h0)
            err_ph0 = _catch_err83(p_h0)
            @test err_ph0 isa ErrorException && occursin("IHDR", err_ph0.msg)

            p_w0 = joinpath(td, "w0.png")
            write(p_w0, bad_w0)
            err_pw0 = _catch_err83(p_w0)
            @test err_pw0 isa ErrorException && occursin("IHDR", err_pw0.msg)
        end

        # 5. Direct _fd_is_regular POSIX checks (regular file, directory, /dev/null, invalid fd)
        if !Sys.iswindows()
            @test !Strata._fd_is_regular(Cint(-1))
            mktempdir() do td
                reg_p = joinpath(td, "reg.bin")
                write(reg_p, UInt8[0x01])
                fd_reg = ccall(:open, Cint, (Cstring, Cint), reg_p, Cint(0))
                @test fd_reg >= Cint(0)
                try
                    @test Strata._fd_is_regular(fd_reg)
                finally
                    ccall(:close, Cint, (Cint,), fd_reg)
                end

                fd_dir = ccall(:open, Cint, (Cstring, Cint), td, Cint(0))
                @test fd_dir >= Cint(0)
                try
                    @test !Strata._fd_is_regular(fd_dir)
                finally
                    ccall(:close, Cint, (Cint,), fd_dir)
                end
            end
            if ispath("/dev/null")
                fd_null = ccall(:open, Cint, (Cstring, Cint), "/dev/null", Cint(0))
                @test fd_null >= Cint(0)
                try
                    @test !Strata._fd_is_regular(fd_null)
                finally
                    ccall(:close, Cint, (Cint,), fd_null)
                end
            end
        end
    end

end
