using Test
using Strata

@testset "PNG Chunk CRC-32 & Zlib Adler-32 Verification (#84)" begin
    function _be32_put!(buf::Vector{UInt8}, off::Int, v::UInt32)
        buf[off]     = UInt8((v >> 24) & 0xff)
        buf[off + 1] = UInt8((v >> 16) & 0xff)
        buf[off + 2] = UInt8((v >> 8) & 0xff)
        buf[off + 3] = UInt8(v & 0xff)
        return buf
    end

    function _build_png84(w::Int, h::Int, bdepth::UInt8, ctype::UInt8,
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

    function _chunk_offsets84(bytes::Vector{UInt8})
        chunks = NamedTuple{(:tag, :len, :tag_off, :payload_off, :crc_off),
                            Tuple{String, Int, Int, Int, Int}}[]
        pos = 9
        n = length(bytes)
        while pos + 11 <= n
            clen = Int(Strata._png_be32(bytes, pos))
            tag = String(bytes[(pos + 4):(pos + 7)])
            tag_off = pos + 4
            payload_off = pos + 8
            crc_off = payload_off + clen
            push!(chunks, (tag = tag, len = clen, tag_off = tag_off,
                           payload_off = payload_off, crc_off = crc_off))
            pos = crc_off + 4
        end
        return chunks
    end

    function _recompute_chunk_crc!(bytes::Vector{UInt8}, tag_off::Int, clen::Int, crc_off::Int)
        crc = Strata._png_crc32(bytes, tag_off, 4 + clen)
        _be32_put!(bytes, crc_off, crc)
        return bytes
    end

    function _stored_zlib84(raw::Vector{UInt8})
        n = length(raw)
        @assert n <= 65535
        z = UInt8[0x78, 0x01, 0x01, UInt8(n & 0xff), UInt8((n >> 8) & 0xff),
                  UInt8((n ⊻ 0xffff) & 0xff), UInt8(((n ⊻ 0xffff) >> 8) & 0xff)]
        append!(z, raw)
        a = Strata._png_adler32(raw)
        append!(z, UInt8[(a >> 24) & 0xff, (a >> 16) & 0xff, (a >> 8) & 0xff, a & 0xff])
        return z
    end

    function _fixed_zlib_zeros84(n::Int)
        out = UInt8[0x78, 0x9c]
        cur = UInt8(0)
        bitpos = 0
        function _emit_bit!(b::Int)
            b != 0 && (cur |= UInt8(1) << bitpos)
            bitpos += 1
            if bitpos == 8
                push!(out, cur)
                cur = UInt8(0)
                bitpos = 0
            end
        end
        function _emit_lsb!(v::Integer, k::Int)
            for i in 0:(k - 1); _emit_bit!((Int(v) >> i) & 1); end
        end
        function _emit_msb!(v::Integer, k::Int)
            for i in (k - 1):-1:0; _emit_bit!((Int(v) >> i) & 1); end
        end
        _emit_lsb!(1, 1) # BFINAL=1
        _emit_lsb!(1, 2) # BTYPE=1
        for _ in 1:n
            _emit_msb!(0x30, 8) # literal 0x00
        end
        _emit_msb!(0, 7) # EOB 256
        bitpos > 0 && push!(out, cur)
        a = Strata._png_adler32(zeros(UInt8, n))
        append!(out, UInt8[(a >> 24) & 0xff, (a >> 16) & 0xff, (a >> 8) & 0xff, a & 0xff])
        return out
    end

    function _dynamic_zlib_zeros84(n::Int)
        out = UInt8[0x78, 0x9c]
        cur = UInt8(0)
        bitpos = 0
        function _emit_bit!(b::Int)
            b != 0 && (cur |= UInt8(1) << bitpos)
            bitpos += 1
            if bitpos == 8
                push!(out, cur)
                cur = UInt8(0)
                bitpos = 0
            end
        end
        function _emit_lsb!(v::Integer, k::Int)
            for i in 0:(k - 1); _emit_bit!((Int(v) >> i) & 1); end
        end
        function _emit_msb!(v::Integer, k::Int)
            for i in (k - 1):-1:0; _emit_bit!((Int(v) >> i) & 1); end
        end
        _emit_lsb!(1, 1)  # BFINAL=1
        _emit_lsb!(2, 2)  # BTYPE=2
        _emit_lsb!(0, 5)  # HLIT=0 -> 257
        _emit_lsb!(0, 5)  # HDIST=0 -> 1
        _emit_lsb!(15, 4) # HCLEN=15 -> 19
        cl_lens = zeros(Int, 19)
        cl_lens[2] = 2; cl_lens[3] = 2; cl_lens[4] = 2; cl_lens[18] = 2
        for l in cl_lens
            _emit_lsb!(l, 3)
        end
        _emit_msb!(0b01, 2)
        _emit_msb!(0b11, 2); _emit_lsb!(138 - 11, 7)
        _emit_msb!(0b11, 2); _emit_lsb!(117 - 11, 7)
        _emit_msb!(0b01, 2)
        _emit_msb!(0b01, 2)
        for _ in 1:n
            _emit_msb!(0, 1)
        end
        _emit_msb!(1, 1)
        bitpos > 0 && push!(out, cur)
        a = Strata._png_adler32(zeros(UInt8, n))
        append!(out, UInt8[(a >> 24) & 0xff, (a >> 16) & 0xff, (a >> 8) & 0xff, a & 0xff])
        return out
    end

    function _catch_err84(f)
        try
            f()
            return nothing
        catch e
            return e
        end
    end

    function _assert_rejected_both(td::String, name::String, bad::Vector{UInt8},
                                   expected_tex::Texture2D, msg_substr::String)
        eb = _catch_err84(() -> load_png(bad))
        @test eb isa ErrorException
        eb isa ErrorException && @test occursin(msg_substr, eb.msg)

        p = joinpath(td, name)
        write(p, bad)
        ep = _catch_err84(() -> load_png(p))
        @test ep isa ErrorException
        ep isa ErrorException && @test occursin(msg_substr, ep.msg)

        # verify = false allows decoding when structure is intact
        dec_b = load_png(bad; verify = false)
        dec_p = load_png(p; verify = false)
        @test dec_b.pixels == expected_tex.pixels
        @test dec_p.pixels == expected_tex.pixels
    end

    mktempdir() do td
        # Baseline 4x2 RGBA8 PNG via export_png
        tex_rgba = Texture2D(4, 2)
        for y in 1:2, x in 1:4
            texture_set_pixel!(tex_rgba, x, y, rgba(x * 40, y * 70, 90, 220))
        end
        p_rgba = joinpath(td, "rgba.png")
        @test export_png(p_rgba, tex_rgba)
        rgba_bytes = read(p_rgba)
        rgba_chunks = _chunk_offsets84(rgba_bytes)

        # Baseline 4x1 Indexed PNG with PLTE + tRNS
        plte2 = UInt8[255, 0, 0, 0, 255, 0]
        trns2 = UInt8[128, 255]
        scan41 = UInt8[0x00, 0x00, 0x01, 0x01, 0x00]
        idx_bytes = _build_png84(4, 1, UInt8(8), UInt8(3), [
            ("PLTE", plte2),
            ("tRNS", trns2),
            ("IDAT", _stored_zlib84(scan41)),
        ])
        tex_idx = load_png(idx_bytes)
        idx_chunks = _chunk_offsets84(idx_bytes)

        @testset "IHDR CRC-32 (bytes & path)" begin
            ihdr = rgba_chunks[1]
            @test ihdr.tag == "IHDR"

            bad_crc = copy(rgba_bytes)
            bad_crc[ihdr.crc_off + 3] ⊻= 0x01
            _assert_rejected_both(td, "ihdr_bad_crc.png", bad_crc, tex_rgba, "IHDR CRC-32")

            # Payload byte not checked by _png_validate_ihdr (compression method byte)
            bad_payload = copy(rgba_bytes)
            bad_payload[ihdr.payload_off + 10] = 0x01
            _assert_rejected_both(td, "ihdr_bad_payload.png", bad_payload, tex_rgba, "IHDR CRC-32")
        end

        @testset "IDAT CRC-32 single & multi-chunk (bytes & path)" begin
            idat = rgba_chunks[2]
            @test idat.tag == "IDAT"

            bad_crc = copy(rgba_bytes)
            bad_crc[idat.crc_off] ⊻= 0x01
            _assert_rejected_both(td, "idat_bad_crc.png", bad_crc, tex_rgba, "chunk CRC-32")

            # Flip pixel byte inside stored IDAT without updating CRC
            bad_pix = copy(rgba_bytes)
            bad_pix[idat.payload_off + 10] ⊻= 0x01
            eb = _catch_err84(() -> load_png(bad_pix))
            @test eb isa ErrorException && occursin("chunk CRC-32", eb.msg)
            p_bp = joinpath(td, "idat_bad_pix.png")
            write(p_bp, bad_pix)
            ep = _catch_err84(() -> load_png(p_bp))
            @test ep isa ErrorException && occursin("chunk CRC-32", ep.msg)

            # Multi-chunk IDAT (split zlib stream into 2 chunks)
            z_idx = _stored_zlib84(scan41)
            mid = length(z_idx) ÷ 2
            multi_bytes = _build_png84(4, 1, UInt8(8), UInt8(3), [
                ("PLTE", plte2),
                ("tRNS", trns2),
                ("IDAT", z_idx[1:mid]),
                ("IDAT", z_idx[(mid + 1):end]),
            ])
            @test load_png(multi_bytes).pixels == tex_idx.pixels
            mc = _chunk_offsets84(multi_bytes)
            idats = filter(c -> c.tag == "IDAT", mc)
            @test length(idats) == 2

            bad_c1 = copy(multi_bytes)
            bad_c1[idats[1].crc_off + 1] ⊻= 0x80
            _assert_rejected_both(td, "multi_idat_c1.png", bad_c1, tex_idx, "chunk CRC-32")

            bad_c2 = copy(multi_bytes)
            bad_c2[idats[2].crc_off + 2] ⊻= 0x40
            _assert_rejected_both(td, "multi_idat_c2.png", bad_c2, tex_idx, "chunk CRC-32")
        end

        @testset "PLTE CRC-32 (bytes & path)" begin
            plte_c = idx_chunks[2]
            @test plte_c.tag == "PLTE"

            bad_crc = copy(idx_bytes)
            bad_crc[plte_c.crc_off + 3] ⊻= 0x01
            _assert_rejected_both(td, "plte_bad_crc.png", bad_crc, tex_idx, "chunk CRC-32")

            bad_pay = copy(idx_bytes)
            bad_pay[plte_c.payload_off + 1] ⊻= 0x01
            eb = _catch_err84(() -> load_png(bad_pay))
            @test eb isa ErrorException && occursin("chunk CRC-32", eb.msg)
            p_pp = joinpath(td, "plte_bad_pay.png")
            write(p_pp, bad_pay)
            ep = _catch_err84(() -> load_png(p_pp))
            @test ep isa ErrorException && occursin("chunk CRC-32", ep.msg)
        end

        @testset "tRNS CRC-32 <= 256 and > 256 bytes (bytes & path)" begin
            trns_c = idx_chunks[3]
            @test trns_c.tag == "tRNS"

            bad_crc = copy(idx_bytes)
            bad_crc[trns_c.crc_off] ⊻= 0x01
            _assert_rejected_both(td, "trns_bad_crc.png", bad_crc, tex_idx, "chunk CRC-32")

            bad_pay = copy(idx_bytes)
            bad_pay[trns_c.payload_off] ⊻= 0x01
            eb = _catch_err84(() -> load_png(bad_pay))
            @test eb isa ErrorException && occursin("chunk CRC-32", eb.msg)

            # Oversized tRNS (300 bytes > 256-byte tlen slice): must hash all 300 bytes
            big_trns = fill(UInt8(200), 300)
            big_trns[1] = 128; big_trns[2] = 255
            big_trns_png = _build_png84(4, 1, UInt8(8), UInt8(3), [
                ("PLTE", plte2),
                ("tRNS", big_trns),
                ("IDAT", _stored_zlib84(scan41)),
            ])
            p_bt = joinpath(td, "big_trns_ok.png")
            write(p_bt, big_trns_png)
            @test load_png(big_trns_png).pixels == tex_idx.pixels
            @test load_png(p_bt).pixels == tex_idx.pixels

            btc = _chunk_offsets84(big_trns_png)[3]
            @test btc.tag == "tRNS" && btc.len == 300
            bad_tail = copy(big_trns_png)
            bad_tail[btc.payload_off + 280] ⊻= 0x01 # past 256-byte tlen slice
            _assert_rejected_both(td, "big_trns_bad_tail.png", bad_tail, tex_idx, "chunk CRC-32")
        end

        @testset "IEND CRC-32 & Truncated Chunk CRC (bytes & path)" begin
            iend_c = rgba_chunks[3]
            @test iend_c.tag == "IEND"
            bad_iend = copy(rgba_bytes)
            bad_iend[iend_c.crc_off + 3] ⊻= 0x01
            _assert_rejected_both(td, "iend_bad_crc.png", bad_iend, tex_rgba, "chunk CRC-32")

            # Strip IEND and last 2 bytes of IDAT CRC -> truncated chunk CRC
            idat_c = rgba_chunks[2]
            trunc_crc = rgba_bytes[1:(idat_c.crc_off + 1)]
            _assert_rejected_both(td, "trunc_idat_crc.png", trunc_crc, tex_rgba, "Truncated PNG chunk CRC-32")

            # Truncated IEND CRC (0..3 CRC bytes remaining) -> refused on bytes & path
            for keep in 0:3
                trunc_iend = rgba_bytes[1:(iend_c.crc_off - 1 + keep)]
                _assert_rejected_both(td, "trunc_iend_crc_$(keep).png", trunc_iend, tex_rgba,
                                      "Truncated PNG chunk CRC-32")
            end
        end

        @testset "Zlib Adler-32 Mismatch & Truncated Trailer (bytes & path)" begin
            # 1. Flip Adler-32 byte AND recompute IDAT CRC (chunk CRC is valid!)
            idat_c = rgba_chunks[2]
            bad_adler = copy(rgba_bytes)
            bad_adler[idat_c.crc_off - 1] ⊻= 0x01
            _recompute_chunk_crc!(bad_adler, idat_c.tag_off, idat_c.len, idat_c.crc_off)
            _assert_rejected_both(td, "bad_adler.png", bad_adler, tex_rgba, "Adler-32")

            # 2. Flip stored pixel byte AND recompute IDAT CRC -> caught ONLY by Adler-32
            bad_pix_crc_ok = copy(rgba_bytes)
            bad_pix_crc_ok[idat_c.payload_off + 10] ⊻= 0x01
            _recompute_chunk_crc!(bad_pix_crc_ok, idat_c.tag_off, idat_c.len, idat_c.crc_off)
            eb_p = _catch_err84(() -> load_png(bad_pix_crc_ok))
            @test eb_p isa ErrorException && occursin("Adler-32", eb_p.msg)
            p_bpc = joinpath(td, "bad_pix_crc_ok.png")
            write(p_bpc, bad_pix_crc_ok)
            ep_p = _catch_err84(() -> load_png(p_bpc))
            @test ep_p isa ErrorException && occursin("Adler-32", ep_p.msg)
            # With verify=false, the altered pixel is decoded
            @test load_png(bad_pix_crc_ok; verify = false).pixels != tex_rgba.pixels

            # 3. Non-byte-aligned Fixed Huffman (BTYPE=1) & Dynamic Huffman (BTYPE=2)
            tex1 = Texture2D(1, 1)
            tex1.pixels[1] = rgba(0, 0, 0, 0).argb
            for (label, z_good) in (("fixed", _fixed_zlib_zeros84(5)),
                                    ("dynamic", _dynamic_zlib_zeros84(5)))
                png_ok = _build_png84(1, 1, UInt8(8), UInt8(6), [("IDAT", z_good)])
                @test load_png(png_ok).pixels == tex1.pixels

                png_bad = copy(png_ok)
                ic = _chunk_offsets84(png_bad)[2]
                png_bad[ic.crc_off - 1] ⊻= 0x01
                _recompute_chunk_crc!(png_bad, ic.tag_off, ic.len, ic.crc_off)
                _assert_rejected_both(td, "bad_adler_$(label).png", png_bad, tex1, "Adler-32")
            end

            # Direct _zlib_inflate verify flag
            z_bad = _fixed_zlib_zeros84(5)
            z_bad[end] ⊻= 0x01
            e_zi = _catch_err84(() -> Strata._zlib_inflate(z_bad, 5))
            @test e_zi isa ErrorException && occursin("Adler-32", e_zi.msg)
            @test Strata._zlib_inflate(z_bad, 5, false) == zeros(UInt8, 5)

            # 4. Truncated Adler-32 trailer (0, 1, 2, 3 bytes instead of 4) with valid IDAT CRC
            z_full = _stored_zlib84(scan41)
            for keep in 0:3
                z_short = z_full[1:(length(z_full) - 4 + keep)]
                p_short = _build_png84(4, 1, UInt8(8), UInt8(3), [
                    ("PLTE", plte2),
                    ("tRNS", trns2),
                    ("IDAT", z_short),
                ])
                _assert_rejected_both(td, "trunc_adler_$(keep).png", p_short, tex_idx,
                                      "Truncated zlib Adler-32 trailer")
            end
        end

        @testset "AbstractVector view & Corrupt Ancillary Skip" begin
            v_ok = view(rgba_bytes, 1:length(rgba_bytes))
            @test load_png(v_ok).pixels == tex_rgba.pixels

            bad_v = copy(rgba_bytes)
            bad_v[rgba_chunks[2].crc_off] ⊻= 0x01
            e_v = _catch_err84(() -> load_png(view(bad_v, 1:length(bad_v))))
            @test e_v isa ErrorException && occursin("chunk CRC-32", e_v.msg)

            # Corrupt CRC on ignored ancillary tEXt chunk still decodes cleanly
            with_text = _build_png84(4, 1, UInt8(8), UInt8(3), [
                ("tEXt", Vector{UInt8}(codeunits("Comment\0hello"))),
                ("PLTE", plte2),
                ("tRNS", trns2),
                ("IDAT", _stored_zlib84(scan41)),
            ])
            tc = _chunk_offsets84(with_text)[2]
            @test tc.tag == "tEXt"
            with_text[tc.crc_off] ⊻= 0xff
            p_wt = joinpath(td, "corrupt_text_crc.png")
            write(p_wt, with_text)
            @test load_png(with_text).pixels == tex_idx.pixels
            @test load_png(p_wt).pixels == tex_idx.pixels
        end

        @testset "Single-Byte Flip Sweep (#84)" begin
            for (label, base_bytes) in (("rgba", rgba_bytes), ("indexed", idx_bytes))
                flips_tested = 0
                flips_rejected = 0
                for c in _chunk_offsets84(base_bytes)
                    for off in c.payload_off:(c.crc_off + 3)
                        mut = copy(base_bytes)
                        mut[off] ⊻= 0x01
                        flips_tested += 1
                        err = _catch_err84(() -> load_png(mut))
                        err isa ErrorException && (flips_rejected += 1)
                    end
                end
                @test flips_tested > 50
                @test flips_rejected == flips_tested
            end
        end

        @testset "Known-Answer Vectors & Independent Python/zlib PNG (#84)" begin
            # 1. RFC 1950 Adler-32 known-answer test + >65521 wraparound
            @test Strata._png_adler32(b"Wikipedia") == 0x11E60398
            @test Strata._png_adler32(fill(UInt8(0xff), 300)) == 0xB90F2AE4

            # 2. IEEE 802.3 CRC-32 known-answer test (shared helper for png_export & png_decode)
            @test Strata._png_crc32(b"123456789", 1, 9) == 0xCBF43926
            @test ~Strata._png_crc32_update(
                Strata._png_crc32_update(UInt32(0xffffffff), b"1234", 1, 4),
                b"56789", 1, 5,
            ) == 0xCBF43926

            # 3. 16x16 RGBA8 PNG produced independently by Python zlib.compress(level=9) + zlib.crc32
            #    (uncompressed scanline byte sum = 197,928 > 65521 so Adler-32 wraps during decode)
            py_png = UInt8[
                0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
                0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00, 0x10,
                0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0xf3, 0xff, 0x61, 0x00, 0x00, 0x00,
                0x23, 0x49, 0x44, 0x41, 0x54, 0x78, 0xda, 0x63, 0xf8, 0xcf, 0xd0, 0xf0,
                0xff, 0xd7, 0x96, 0x28, 0xb2, 0x31, 0x03, 0x25, 0x9a, 0x47, 0x0d, 0x18,
                0x35, 0x60, 0xd4, 0x80, 0xc1, 0x62, 0x00, 0xd7, 0x09, 0xa3, 0x2d, 0x00,
                0x8d, 0xee, 0x05, 0x56, 0x51, 0xac, 0xdd, 0x6e, 0x00, 0x00, 0x00, 0x00,
                0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
            ]
            expected_py_tex = Texture2D(16, 16)
            for y in 1:16, x in 1:16
                c = if x == 1 && y == 1
                    rgba(255, 0, 128, 255)
                elseif x == 16 && y == 16
                    rgba(10, 200, 50, 180)
                else
                    rgba(250, 180, 90, 255)
                end
                texture_set_pixel!(expected_py_tex, x, y, c)
            end

            p_py = joinpath(td, "py_zlib.png")
            write(p_py, py_png)
            dec_py_b = load_png(py_png)
            dec_py_p = load_png(p_py)
            @test dec_py_b.width == Int32(16) && dec_py_b.height == Int32(16)
            @test dec_py_b.pixels == expected_py_tex.pixels
            @test dec_py_p.pixels == expected_py_tex.pixels

            # Flip an IDAT CRC byte -> refused on bytes & path; accepted with verify = false
            py_bad_crc = copy(py_png)
            py_bad_crc[77] ⊻= 0x01
            _assert_rejected_both(td, "py_bad_crc.png", py_bad_crc, expected_py_tex, "chunk CRC-32")

            # Flip Adler-32 trailer byte with independently computed Python IDAT CRC (0x26abedf8)
            py_bad_adler = copy(py_png)
            py_bad_adler[76] ⊻= 0x01
            py_bad_adler[77] = 0x26
            py_bad_adler[78] = 0xab
            py_bad_adler[79] = 0xed
            py_bad_adler[80] = 0xf8
            _assert_rejected_both(td, "py_bad_adler.png", py_bad_adler, expected_py_tex, "Adler-32")
        end

        @testset "Resource Caps Enforced When verify = false (#84, #101)" begin
            for (src_label, src) in (("bytes", rgba_bytes), ("path", p_rgba))
                @test_throws ErrorException load_png(src; max_pixels = 1, verify = false)
                e_px = _catch_err84(() -> load_png(src; max_pixels = 1, verify = false))
                @test e_px isa ErrorException && occursin("maximum supported size", e_px.msg)

                @test_throws ErrorException load_png(src; max_raw = 1, verify = false)
                e_raw = _catch_err84(() -> load_png(src; max_raw = 1, verify = false))
                @test e_raw isa ErrorException && occursin("max_raw", e_raw.msg)

                @test_throws ErrorException load_png(src; max_idat = 1, verify = false)
                e_idat = _catch_err84(() -> load_png(src; max_idat = 1, verify = false))
                @test e_idat isa ErrorException && occursin("IDAT", e_idat.msg)
            end
        end
    end
end
