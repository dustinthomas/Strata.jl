# Pure-Julia Zero-Dependency Trim-Safe PNG Decoder (Adapter Layer).
# Implements RFC 1950/1951 (zlib + stored/fixed/dynamic Huffman deflate) and
# PNG chunk/filter reconstruction (None, Sub, Up, Average, Paeth) -> Texture2D.

const _PNG_SIG = (0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a)
const _PNG_MAX_PIXELS = Int(1 << 28) # 268_435_456 pixels (hard upper ceiling, e.g. 16384x16384 = 1 GiB ARGB8888 Texture2D)
const _PNG_DEFAULT_MAX_PIXELS = 89_478_485 # Pillow Image.MAX_IMAGE_PIXELS (~89.5 MP)
const _PNG_DEFAULT_MAX_RAW = 4 * _PNG_DEFAULT_MAX_PIXELS # 357_913_940 bytes (~341 MiB, 4 B/px RGBA8 equivalent)
const _PNG_IDAT_OVERHEAD_SLACK = 4096 # Overhead slack for extra deflate blocks / Huffman headers
const _PNG_MAX_FILE_BYTES = Int(1 << 30) # 1 GiB upper bound on PNG file size
const _CL_ORDER = (17, 18, 19, 1, 9, 8, 10, 7, 11, 6, 12, 5, 13, 4, 14, 3, 15, 2, 16)
const _LEN_BASE = (3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258)
const _LEN_EXTR = (0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0)
const _DST_BASE = (1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577)
const _DST_EXTR = (0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13)

mutable struct _PngBitReader
    data::Vector{UInt8}
    pos::Int
    bitbuf::UInt32
    bitcnt::Int
end

_PngBitReader(data::Vector{UInt8}) = _PngBitReader(data, 1, UInt32(0), 0)

@inline function _br_fill!(br::_PngBitReader, n::Int)::Nothing
    @inbounds while br.bitcnt < n && br.pos <= length(br.data)
        br.bitbuf |= UInt32(br.data[br.pos]) << br.bitcnt
        br.pos += 1
        br.bitcnt += 8
    end
    return nothing
end

@inline function _br_read!(br::_PngBitReader, n::Int)::Int
    n == 0 && return 0
    _br_fill!(br, n)
    br.bitcnt < n && error("Truncated deflate stream")
    v = Int(br.bitbuf & ((UInt32(1) << n) - UInt32(1)))
    br.bitbuf >>= n
    br.bitcnt -= n
    return v
end

@inline function _br_align!(br::_PngBitReader)::Nothing
    drop = br.bitcnt & 7
    br.bitbuf >>= drop
    br.bitcnt -= drop
    return nothing
end

struct _HuffTable
    counts::Vector{Int}
    syms::Vector{Int}
end

function _build_huff(lengths::Vector{Int}, nsyms::Int)::_HuffTable
    counts = zeros(Int, 16)
    @inbounds for i in 1:nsyms
        l = lengths[i]
        l > 0 && (counts[l + 1] += 1)
    end
    offs = zeros(Int, 16)
    left = 1
    @inbounds for len in 1:15
        offs[len + 1] = left
        left += counts[len + 1]
    end
    syms = zeros(Int, nsyms)
    @inbounds for s in 0:(nsyms - 1)
        l = lengths[s + 1]
        if l > 0
            idx = offs[l + 1]
            offs[l + 1] = idx + 1
            syms[idx] = s
        end
    end
    return _HuffTable(counts, syms)
end

function _huff_decode!(br::_PngBitReader, ht::_HuffTable)::Int
    code = 0
    first = 0
    index = 0
    @inbounds for len in 1:15
        code |= _br_read!(br, 1)
        cnt = ht.counts[len + 1]
        if code - cnt < first
            return ht.syms[index + (code - first) + 1]
        end
        index += cnt
        first = (first + cnt) << 1
        code <<= 1
    end
    error("Invalid Huffman code")
end

function _build_fixed_tables()::Tuple{_HuffTable, _HuffTable}
    lit_lens = Vector{Int}(undef, 288)
    @inbounds begin
        for i in 1:144; lit_lens[i] = 8; end
        for i in 145:256; lit_lens[i] = 9; end
        for i in 257:280; lit_lens[i] = 7; end
        for i in 281:288; lit_lens[i] = 8; end
    end
    dst_lens = fill(5, 32)
    return (_build_huff(lit_lens, 288), _build_huff(dst_lens, 32))
end

function _read_dynamic_tables!(br::_PngBitReader)::Tuple{_HuffTable, _HuffTable}
    hlit = _br_read!(br, 5) + 257
    hdist = _br_read!(br, 5) + 1
    hclen = _br_read!(br, 4) + 4
    cl_lens = zeros(Int, 19)
    @inbounds for i in 1:hclen
        cl_lens[_CL_ORDER[i]] = _br_read!(br, 3)
    end
    cl_ht = _build_huff(cl_lens, 19)
    total = hlit + hdist
    lens = zeros(Int, total)
    i = 1
    @inbounds while i <= total
        sym = _huff_decode!(br, cl_ht)
        if sym < 16
            lens[i] = sym
            i += 1
        else
            rep_val = sym == 16 ? (i > 1 ? lens[i - 1] : 0) : 0
            rep = sym == 16 ? (3 + _br_read!(br, 2)) :
                  sym == 17 ? (3 + _br_read!(br, 3)) : (11 + _br_read!(br, 7))
            for _ in 1:rep
                i > total && break
                lens[i] = rep_val
                i += 1
            end
        end
    end
    return (_build_huff(lens[1:hlit], hlit), _build_huff(lens[(hlit + 1):total], hdist))
end

function _inflate_stored!(br::_PngBitReader, out::Vector{UInt8}, max_out::Int)::Nothing
    _br_align!(br)
    len = _br_read!(br, 16)
    nlen = _br_read!(br, 16)
    (len ⊻ 0xffff) == nlen || error("Corrupt stored deflate block")
    len > max_out - length(out) && error("PNG inflate output exceeds expected size")
    @inbounds for _ in 1:len
        push!(out, UInt8(_br_read!(br, 8)))
    end
    return nothing
end

function _inflate_huffman!(br::_PngBitReader, out::Vector{UInt8},
                          lit_ht::_HuffTable, dst_ht::_HuffTable, max_out::Int)::Nothing
    @inbounds while true
        sym = _huff_decode!(br, lit_ht)
        if sym < 256
            length(out) >= max_out && error("PNG inflate output exceeds expected size")
            push!(out, UInt8(sym))
        elseif sym == 256
            return nothing
        else
            lidx = sym - 256
            (lidx < 1 || lidx > 29) && error("Invalid deflate length code")
            mlen = _LEN_BASE[lidx] + _br_read!(br, _LEN_EXTR[lidx])
            mlen > max_out - length(out) && error("PNG inflate output exceeds expected size")
            dsym = _huff_decode!(br, dst_ht) + 1
            (dsym < 1 || dsym > 30) && error("Invalid deflate distance code")
            dist = _DST_BASE[dsym] + _br_read!(br, _DST_EXTR[dsym])
            dist > length(out) && error("Invalid deflate back-reference")
            for _ in 1:mlen
                push!(out, out[length(out) - dist + 1])
            end
        end
    end
end

function _zlib_inflate(zdata::Vector{UInt8}, max_out::Int, verify::Bool = true)::Vector{UInt8}
    length(zdata) < 6 && error("Truncated zlib stream")
    max_out < 0 && error("PNG inflate output exceeds expected size")
    cmf = zdata[1]
    flg = zdata[2]
    ((Int(cmf) << 8) | Int(flg)) % 31 == 0 || error("Invalid zlib header")
    (cmf & 0x0f) == 0x08 || error("Unsupported zlib method")
    (flg & 0x20) != 0x00 && error("Unsupported zlib preset dictionary")
    br = _PngBitReader(zdata, 3, UInt32(0), 0)
    out = UInt8[]
    sizehint!(out, min(max_out, min(length(zdata), typemax(Int) >> 2) * 4))
    while true
        bfinal = _br_read!(br, 1)
        btype = _br_read!(br, 2)
        if btype == 0
            _inflate_stored!(br, out, max_out)
        elseif btype == 1
            lht, dht = _build_fixed_tables()
            _inflate_huffman!(br, out, lht, dht, max_out)
        elseif btype == 2
            lht, dht = _read_dynamic_tables!(br)
            _inflate_huffman!(br, out, lht, dht, max_out)
        else
            error("Invalid deflate block type")
        end
        bfinal == 1 && break
    end
    if verify
        _br_align!(br)
        (br.bitcnt >> 3) + (length(zdata) - br.pos + 1) < 4 &&
            error("Truncated zlib Adler-32 trailer")
        expected_adler = (UInt32(_br_read!(br, 8)) << 24) |
                         (UInt32(_br_read!(br, 8)) << 16) |
                         (UInt32(_br_read!(br, 8)) << 8) |
                         UInt32(_br_read!(br, 8))
        _png_adler32(out) == expected_adler || error("Invalid zlib Adler-32 checksum")
    end
    return out
end

@inline function _png_be32(b::AbstractVector{UInt8}, off::Int)::UInt32
    @inbounds return (UInt32(b[off]) << 24) | (UInt32(b[off + 1]) << 16) |
                     (UInt32(b[off + 2]) << 8) | UInt32(b[off + 3])
end

@inline function _png_paeth(a::Int, b::Int, c::Int)::Int
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    return (pa <= pb && pa <= pc) ? a : (pb <= pc ? b : c)
end

function _png_unfilter_row!(row::Vector{UInt8}, prev::Vector{UInt8}, ftype::UInt8, bpp::Int, row_bytes::Int)::Nothing
    if ftype == 0x00
        return nothing
    elseif ftype == 0x01
        @inbounds for i in (bpp + 1):row_bytes
            row[i] = UInt8((Int(row[i]) + Int(row[i - bpp])) & 0xff)
        end
    elseif ftype == 0x02
        @inbounds for i in 1:row_bytes
            row[i] = UInt8((Int(row[i]) + Int(prev[i])) & 0xff)
        end
    elseif ftype == 0x03
        @inbounds for i in 1:row_bytes
            a = i > bpp ? Int(row[i - bpp]) : 0
            row[i] = UInt8((Int(row[i]) + ((a + Int(prev[i])) >> 1)) & 0xff)
        end
    elseif ftype == 0x04
        @inbounds for i in 1:row_bytes
            a = i > bpp ? Int(row[i - bpp]) : 0
            b = Int(prev[i])
            c = i > bpp ? Int(prev[i - bpp]) : 0
            row[i] = UInt8((Int(row[i]) + _png_paeth(a, b, c)) & 0xff)
        end
    else
        error("Unsupported PNG scanline filter")
    end
    return nothing
end

function _png_row_to_argb!(pixels::Vector{UInt32}, y::Int, width::Int, row::Vector{UInt8},
                           ctype::UInt8, bdepth::UInt8, plte::Vector{UInt8}, trns::Vector{UInt8})::Nothing
    p_off = (y - 1) * width
    step = bdepth == UInt8(16) ? 2 : 1
    @inbounds for x in 1:width
        r = UInt8(0); g = UInt8(0); b = UInt8(0); a = UInt8(255)
        if ctype == UInt8(6) # RGBA
            o = (x - 1) * 4 * step + 1
            r = row[o]; g = row[o + step]; b = row[o + 2 * step]; a = row[o + 3 * step]
        elseif ctype == UInt8(2) # RGB
            o = (x - 1) * 3 * step + 1
            r = row[o]; g = row[o + step]; b = row[o + 2 * step]
        elseif ctype == UInt8(0) # Grayscale
            o = (x - 1) * step + 1
            v = row[o]; r = v; g = v; b = v
        elseif ctype == UInt8(4) # GrayAlpha
            o = (x - 1) * 2 * step + 1
            v = row[o]; r = v; g = v; b = v; a = row[o + step]
        elseif ctype == UInt8(3) # Indexed
            idx = Int(row[x])
            po = idx * 3 + 1
            po + 2 <= length(plte) || error("PNG palette index out of range")
            r = plte[po]; g = plte[po + 1]; b = plte[po + 2]
            if idx + 1 <= length(trns)
                a = trns[idx + 1]
            end
        end
        pixels[p_off + x] = (UInt32(a) << 24) | (UInt32(r) << 16) | (UInt32(g) << 8) | UInt32(b)
    end
    return nothing
end

function _png_validate_ihdr(w_u32::UInt32, h_u32::UInt32, bdepth::UInt8, ctype::UInt8,
                            interlace::UInt8, cap_pixels::Int, cap_raw::Int)::NTuple{6, Int}
    interlace == 0x00 || error("Interlaced PNG is not supported")
    (w_u32 == UInt32(0) || h_u32 == UInt32(0)) && error("Missing or invalid PNG IHDR")
    (w_u32 > UInt32(cap_pixels) || h_u32 > UInt32(cap_pixels)) &&
        error("PNG dimensions exceed maximum supported size")
    w = Int(w_u32)
    h = Int(h_u32)
    npix, ov_pix = Base.Checked.mul_with_overflow(w, h)
    (ov_pix || npix > cap_pixels) && error("PNG dimensions exceed maximum supported size")
    (bdepth == UInt8(8) || bdepth == UInt8(16)) || error("Unsupported PNG bit depth")
    chans = ctype == UInt8(6) ? 4 :
            ctype == UInt8(2) ? 3 :
            ctype == UInt8(4) ? 2 :
            (ctype == UInt8(0) || ctype == UInt8(3)) ? 1 :
            error("Unsupported PNG color type")
    bpp = max(1, chans * (bdepth == UInt8(16) ? 2 : 1))
    row_bytes, ov_row = Base.Checked.mul_with_overflow(w, bpp)
    stride, ov_stride = Base.Checked.add_with_overflow(row_bytes, 1)
    expected_raw, ov_raw = Base.Checked.mul_with_overflow(h, stride)
    (ov_row || ov_stride || ov_raw) && error("PNG dimensions exceed maximum supported size")
    expected_raw > cap_raw && error("PNG raw scanline size exceeds max_raw")
    return (w, h, bpp, row_bytes, stride, expected_raw)
end

function _png_default_max_idat(expected_raw::Int)::Int
    nblocks = max(1, cld(expected_raw, 65535))
    overhead = 5 * nblocks + 6 + _PNG_IDAT_OVERHEAD_SLACK
    cap, ov = Base.Checked.add_with_overflow(expected_raw, overhead)
    return ov ? typemax(Int) : cap
end

function _png_resolve_caps(max_pixels::Integer, max_raw::Integer,
                           max_idat::Union{Nothing, Integer})::Tuple{Int, Int, Int}
    max_pixels <= 0 && error("max_pixels must be positive")
    max_raw <= 0 && error("max_raw must be positive")
    cap_pixels = max_pixels >= _PNG_MAX_PIXELS ? _PNG_MAX_PIXELS : Int(max_pixels)
    cap_raw = max_raw >= typemax(Int) ? typemax(Int) : Int(max_raw)
    cap_idat = 0
    if max_idat !== nothing
        max_idat <= 0 && error("max_idat must be positive")
        cap_idat = max_idat >= typemax(Int) ? typemax(Int) : Int(max_idat)
    end
    return (cap_pixels, cap_raw, cap_idat)
end

function _png_parse_header_bytes(hdr::AbstractVector{UInt8}, n::Int,
                                 cap_pixels::Int, cap_raw::Int,
                                 verify::Bool = true)::Tuple{Int, Int, Int, Int, Int, Int, UInt8, UInt8}
    n < 8 && error("Invalid PNG signature")
    @inbounds for i in 1:8
        hdr[i] == _PNG_SIG[i] || error("Invalid PNG signature")
    end
    n < 20 && error("Missing or invalid PNG IHDR")
    @inbounds(hdr[13] == UInt8('I') && hdr[14] == UInt8('H') &&
              hdr[15] == UInt8('D') && hdr[16] == UInt8('R')) ||
        error("Missing or invalid PNG IHDR")
    clen1 = Int(_png_be32(hdr, 9))
    clen1 == 13 || error("Missing or invalid PNG IHDR")
    17 + clen1 + 3 <= n || error("Missing or invalid PNG IHDR")
    w_u32 = _png_be32(hdr, 17)
    h_u32 = _png_be32(hdr, 21)
    bdepth = @inbounds hdr[25]
    ctype = @inbounds hdr[26]
    interlace = @inbounds hdr[29]
    w, h, bpp, row_bytes, stride, expected_raw =
        _png_validate_ihdr(w_u32, h_u32, bdepth, ctype, interlace, cap_pixels, cap_raw)
    if verify
        expected_crc = _png_be32(hdr, 30)
        _png_crc32(hdr, 13, 17) == expected_crc || error("Invalid PNG IHDR CRC-32")
    end
    return (w, h, bpp, row_bytes, stride, expected_raw, ctype, bdepth)
end

function _png_finish_decode(w::Int, h::Int, bpp::Int, row_bytes::Int, stride::Int,
                            expected_raw::Int, ctype::UInt8, bdepth::UInt8,
                            idat::Vector{UInt8}, plte::Vector{UInt8}, trns::Vector{UInt8},
                            got_plte::Bool, verify::Bool = true)::Texture2D
    if ctype == UInt8(3)
        got_plte || error("Missing PLTE chunk for indexed PNG")
        (isempty(plte) || length(plte) > 768 || (length(plte) % 3) != 0) &&
            error("Invalid PNG PLTE chunk length")
    end
    raw = _zlib_inflate(idat, expected_raw, verify)
    length(raw) < expected_raw && error("Truncated PNG image data")

    tex = Texture2D(w, h)
    prev = zeros(UInt8, row_bytes)
    cur = Vector{UInt8}(undef, row_bytes)
    @inbounds for y in 1:h
        off = (y - 1) * stride + 1
        ftype = raw[off]
        for i in 1:row_bytes
            cur[i] = raw[off + i]
        end
        _png_unfilter_row!(cur, prev, ftype, bpp, row_bytes)
        _png_row_to_argb!(tex.pixels, y, w, cur, ctype, bdepth, plte, trns)
        for i in 1:row_bytes
            prev[i] = cur[i]
        end
    end
    return tex
end

"""
    load_png(bytes::AbstractVector{UInt8}; max_pixels::Integer = 89_478_485, max_raw::Integer = 357_913_940, max_idat::Union{Nothing, Integer} = nothing, verify::Bool = true) -> Texture2D
    load_png(path::AbstractString; max_pixels::Integer = 89_478_485, max_raw::Integer = 357_913_940, max_idat::Union{Nothing, Integer} = nothing, verify::Bool = true) -> Texture2D

Decode a PNG image from raw bytes or a file path into an ARGB8888 [`Texture2D`](@ref)
using pure-Julia RFC 1951 deflate decompression and PNG scanline unfiltering (`--trim=safe`, zero external dependencies).

Default resource limits protect against decompression bombs on untrusted inputs:
- `max_pixels`: defaults to `89_478_485` (~89.5 MP, matching Pillow's `Image.MAX_IMAGE_PIXELS`); can be raised up to the hard ceiling `2^28 = 268_435_456`.
- `max_raw`: defaults to `357_913_940` (`4 * 89_478_485`, ~341 MiB); caps expected uncompressed scanline bytes `h * (row_bytes + 1)` and can be raised up to `typemax(Int)`.
- `max_idat`: defaults to `nothing`, which derives the total compressed `IDAT` byte cap from the `IHDR` scanline size `expected_raw` as `expected_raw + 5 * cld(expected_raw, 65535) + 6 + 4096` bytes; enforced incrementally while reading/streaming chunks before allocating or accumulating `IDAT` payloads, and can be overridden with any positive integer for trusted images.
- `verify`: defaults to `true`, verifying chunk CRC-32 checksums (`IHDR`, `PLTE`, `IDAT`, `tRNS`, `IEND`) and the zlib Adler-32 trailer (ignored ancillary chunks are skipped); pass `verify = false` to disable integrity checks.

Images exceeding `max_pixels` or `max_raw`, or overflowing `Int`, are rejected with an `ErrorException` as soon as `IHDR` is parsed, before accumulating `IDAT`, reading full files, decompressing, or allocating pixel buffers.
Deflate inflate output is capped at the exact expected scanline byte count `h * (row_bytes + 1)` and oversized streams are rejected immediately with an `ErrorException`.
Indexed-color PNGs (color type `3`) require a valid `PLTE` chunk before `IDAT` (length `3..768`, multiple of `3`) and in-range palette indices.
"""
@inline function _png_chunk_kind(t0::UInt8, t1::UInt8, t2::UInt8, t3::UInt8)::UInt8
    if t0 == UInt8('I') && t1 == UInt8('D') && t2 == UInt8('A') && t3 == UInt8('T')
        return UInt8(2)
    elseif t0 == UInt8('P') && t1 == UInt8('L') && t2 == UInt8('T') && t3 == UInt8('E')
        return UInt8(3)
    elseif t0 == UInt8('t') && t1 == UInt8('R') && t2 == UInt8('N') && t3 == UInt8('S')
        return UInt8(4)
    elseif t0 == UInt8('I') && t1 == UInt8('E') && t2 == UInt8('N') && t3 == UInt8('D')
        return UInt8(5)
    elseif t0 == UInt8('I') && t1 == UInt8('H') && t2 == UInt8('D') && t3 == UInt8('R')
        return UInt8(1)
    end
    return UInt8(0)
end

function _png_verify_chunk_crc(bytes::AbstractVector{UInt8}, pos::Int, d1::Int, clen::Int, n::Int)::Nothing
    d1 + 4 <= n || error("Truncated PNG chunk CRC-32")
    _png_crc32(bytes, pos + 4, 4 + clen) == _png_be32(bytes, d1 + 1) ||
        error("Invalid PNG chunk CRC-32")
    return nothing
end

function load_png(bytes::AbstractVector{UInt8};
                  max_pixels::Integer = _PNG_DEFAULT_MAX_PIXELS,
                  max_raw::Integer = _PNG_DEFAULT_MAX_RAW,
                  max_idat::Union{Nothing, Integer} = nothing,
                  verify::Bool = true)::Texture2D
    cap_pixels, cap_raw, cap_idat = _png_resolve_caps(max_pixels, max_raw, max_idat)
    n = length(bytes)
    w, h, bpp, row_bytes, stride, expected_raw, ctype, bdepth =
        _png_parse_header_bytes(bytes, n, cap_pixels, cap_raw, verify)
    effective_max_idat = cap_idat == 0 ? _png_default_max_idat(expected_raw) : cap_idat
    pos = 34
    idat = UInt8[]
    plte = UInt8[]
    trns = UInt8[]
    got_plte = false
    got_idat = false
    while pos + 7 <= n
        clen = Int(_png_be32(bytes, pos))
        t0, t1, t2, t3 = @inbounds (bytes[pos + 4], bytes[pos + 5], bytes[pos + 6], bytes[pos + 7])
        d0 = pos + 8
        clen > n - d0 + 1 && break
        d1 = d0 + clen - 1
        kind = _png_chunk_kind(t0, t1, t2, t3)
        if kind == UInt8(1)
            error("Duplicate PNG IHDR chunk")
        elseif kind == UInt8(2)
            got_idat = true
            clen > effective_max_idat - length(idat) &&
                error("PNG IDAT stream exceeds expected size cap")
            verify && _png_verify_chunk_crc(bytes, pos, d1, clen, n)
            old = length(idat)
            resize!(idat, old + clen)
            @inbounds for k in 1:clen; idat[old + k] = bytes[d0 + k - 1]; end
        elseif kind == UInt8(3)
            got_idat && error("PNG PLTE chunk must appear before IDAT")
            got_plte && error("Duplicate PNG PLTE chunk")
            (clen == 0 || clen > 768 || (clen % 3) != 0) && error("Invalid PNG PLTE chunk length")
            verify && _png_verify_chunk_crc(bytes, pos, d1, clen, n)
            plte = UInt8[bytes[i] for i in d0:d1]
            got_plte = true
        elseif kind == UInt8(4)
            verify && _png_verify_chunk_crc(bytes, pos, d1, clen, n)
            tlen = min(clen, 256)
            trns = UInt8[bytes[d0 + k - 1] for k in 1:tlen]
        elseif kind == UInt8(5)
            verify && _png_verify_chunk_crc(bytes, pos, d1, clen, n)
            break
        end
        pos = d1 + 5
    end
    return _png_finish_decode(w, h, bpp, row_bytes, stride, expected_raw,
                              ctype, bdepth, idat, plte, trns, got_plte, verify)
end

const _PNG_O_CLOEXEC = Sys.isapple() ? Cint(0x01000000) : Cint(0x00080000)
const _PNG_S_IFMT    = UInt32(0xf000)
const _PNG_S_IFREG   = UInt32(0x8000)

function _png_fd_is_regular(fd::Cint)::Bool
    sz = Int(ccall(:jl_sizeof_stat, Cint, ()))
    sz <= 0 && return false
    statbuf = Vector{UInt8}(undef, sz)
    rc = GC.@preserve statbuf ccall(:jl_fstat, Cint, (Cint, Ptr{UInt8}), fd, pointer(statbuf))
    rc == Cint(0) || return false
    mode = GC.@preserve statbuf ccall(:jl_stat_mode, UInt32, (Ptr{UInt8},), pointer(statbuf))
    return (mode & _PNG_S_IFMT) == _PNG_S_IFREG
end

function _png_open_nonblock(path_str::String)::Ptr{Cvoid}
    if Sys.iswindows()
        return ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), path_str, "rb")
    end
    fd = ccall(:open, Cint, (Cstring, Cint, Cint...), path_str,
               Cint(0) | PLATFORM_O_NONBLOCK | _PNG_O_CLOEXEC)
    fd < Cint(0) && return C_NULL
    if !_png_fd_is_regular(fd)
        ccall(:close, Cint, (Cint,), fd)
        error("Unable to read PNG file")
    end
    fp = ccall(:fdopen, Ptr{Cvoid}, (Cint, Cstring), fd, "rb")
    if fp == C_NULL
        ccall(:close, Cint, (Cint,), fd)
        return C_NULL
    end
    return fp
end

function _png_read_exact!(fp::Ptr{Cvoid}, buf::Vector{UInt8}, offset::Int, count::Int)::Nothing
    count == 0 && return nothing
    nread = Int(GC.@preserve buf ccall(:fread, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                                        pointer(buf) + offset, Csize_t(1), Csize_t(count), fp))
    (ccall(:ferror, Cint, (Ptr{Cvoid},), fp) != Cint(0) || nread != count) &&
        error("Unable to read PNG file")
    return nothing
end

function _png_skip_bytes!(fp::Ptr{Cvoid}, count::Int)::Nothing
    count <= 0 && return nothing
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(count), Cint(1)) == Cint(0) ||
        error("Unable to read PNG file")
    return nothing
end

function _png_read_verify_crc!(fp::Ptr{Cvoid}, chdr::Vector{UInt8},
                               payload::Vector{UInt8}, payload_off::Int, payload_len::Int,
                               extra_len::Int, crc_bytes::Int, crcbuf::Vector{UInt8},
                               scratch::Vector{UInt8}, verify::Bool)::Nothing
    if !verify
        _png_skip_bytes!(fp, extra_len + crc_bytes)
        return nothing
    end
    crc_bytes == 4 || error("Truncated PNG chunk CRC-32")
    crc = _png_crc32_update(UInt32(0xffffffff), chdr, 5, 4)
    if payload_len > 0
        crc = _png_crc32_update(crc, payload, payload_off + 1, payload_len)
    end
    rem = extra_len
    while rem > 0
        chunk_n = min(rem, length(scratch))
        _png_read_exact!(fp, scratch, 0, chunk_n)
        crc = _png_crc32_update(crc, scratch, 1, chunk_n)
        rem -= chunk_n
    end
    _png_read_exact!(fp, crcbuf, 0, 4)
    (~crc) == _png_be32(crcbuf, 1) || error("Invalid PNG chunk CRC-32")
    return nothing
end

function _png_stream_chunks!(fp::Ptr{Cvoid}, sz::Int,
                             effective_max_idat::Int,
                             verify::Bool)::Tuple{Vector{UInt8}, Vector{UInt8}, Vector{UInt8}, Bool}
    pos = 34
    idat = UInt8[]
    plte = UInt8[]
    trns = UInt8[]
    got_plte = false
    got_idat = false
    chdr = Vector{UInt8}(undef, 8)
    crcbuf = Vector{UInt8}(undef, 4)
    scratch = Vector{UInt8}(undef, 256)
    while pos + 7 <= sz
        _png_read_exact!(fp, chdr, 0, 8)
        clen = Int(_png_be32(chdr, 1))
        t0, t1, t2, t3 = @inbounds (chdr[5], chdr[6], chdr[7], chdr[8])
        d0 = pos + 8
        clen > sz - d0 + 1 && break
        d1 = d0 + clen - 1
        crc_bytes = (d1 + 4 <= sz) ? 4 : (sz - d1)
        kind = _png_chunk_kind(t0, t1, t2, t3)
        if kind == UInt8(1)
            error("Duplicate PNG IHDR chunk")
        elseif kind == UInt8(2)
            got_idat = true
            clen > effective_max_idat - length(idat) &&
                error("PNG IDAT stream exceeds expected size cap")
            old = length(idat)
            resize!(idat, old + clen)
            _png_read_exact!(fp, idat, old, clen)
            _png_read_verify_crc!(fp, chdr, idat, old, clen, 0, crc_bytes, crcbuf, scratch, verify)
        elseif kind == UInt8(3)
            got_idat && error("PNG PLTE chunk must appear before IDAT")
            got_plte && error("Duplicate PNG PLTE chunk")
            (clen == 0 || clen > 768 || (clen % 3) != 0) && error("Invalid PNG PLTE chunk length")
            plte = Vector{UInt8}(undef, clen)
            _png_read_exact!(fp, plte, 0, clen)
            got_plte = true
            _png_read_verify_crc!(fp, chdr, plte, 0, clen, 0, crc_bytes, crcbuf, scratch, verify)
        elseif kind == UInt8(4)
            tlen = min(clen, 256)
            trns = Vector{UInt8}(undef, tlen)
            _png_read_exact!(fp, trns, 0, tlen)
            _png_read_verify_crc!(fp, chdr, trns, 0, tlen, clen - tlen, crc_bytes, crcbuf, scratch, verify)
        elseif kind == UInt8(5)
            _png_read_verify_crc!(fp, chdr, chdr, 0, 0, clen, crc_bytes, crcbuf, scratch, verify)
            break
        else
            _png_skip_bytes!(fp, clen + crc_bytes)
        end
        pos = d1 + 5
    end
    return (idat, plte, trns, got_plte)
end

function _png_read_file_chunks(fp::Ptr{Cvoid}, cap_pixels::Int, cap_raw::Int,
                               cap_idat::Int, verify::Bool)::Tuple{Int, Int, Int, Int, Int, Int, UInt8, UInt8, Vector{UInt8}, Vector{UInt8}, Vector{UInt8}, Bool}
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(0), Cint(2)) == Cint(0) ||
        error("Unable to read PNG file")
    sz_raw = ccall(:ftell, Clong, (Ptr{Cvoid},), fp)
    (sz_raw < Clong(0) || sz_raw > Clong(_PNG_MAX_FILE_BYTES)) &&
        error("Unable to read PNG file")
    sz = Int(sz_raw)
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(0), Cint(0)) == Cint(0) ||
        error("Unable to read PNG file")
    if sz == 0
        probe = Ref{UInt8}(0x00)
        ccall(:fread, Csize_t, (Ref{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
              probe, Csize_t(1), Csize_t(1), fp)
        ccall(:ferror, Cint, (Ptr{Cvoid},), fp) != Cint(0) && error("Unable to read PNG file")
        error("Empty PNG file")
    end
    hdr_len = min(sz, 33)
    hdr = Vector{UInt8}(undef, hdr_len)
    _png_read_exact!(fp, hdr, 0, hdr_len)
    w, h, bpp, row_bytes, stride, expected_raw, ctype, bdepth =
        _png_parse_header_bytes(hdr, hdr_len, cap_pixels, cap_raw, verify)
    effective_max_idat = cap_idat == 0 ? _png_default_max_idat(expected_raw) : cap_idat
    idat, plte, trns, got_plte = _png_stream_chunks!(fp, sz, effective_max_idat, verify)
    return (w, h, bpp, row_bytes, stride, expected_raw, ctype, bdepth, idat, plte, trns, got_plte)
end

function load_png(path::AbstractString;
                  max_pixels::Integer = _PNG_DEFAULT_MAX_PIXELS,
                  max_raw::Integer = _PNG_DEFAULT_MAX_RAW,
                  max_idat::Union{Nothing, Integer} = nothing,
                  verify::Bool = true)::Texture2D
    cap_pixels, cap_raw, cap_idat = _png_resolve_caps(max_pixels, max_raw, max_idat)
    path_str = String(path)
    isempty(path_str) && error("Empty PNG file path")
    fp = _png_open_nonblock(path_str)
    if fp == C_NULL
        Sys.iswindows() && platform_is_dir(path_str) && error("Unable to read PNG file")
        error("Unable to open PNG file")
    end
    res = try
        _png_read_file_chunks(fp, cap_pixels, cap_raw, cap_idat, verify)
    finally
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    end
    w, h, bpp, row_bytes, stride, expected_raw, ctype, bdepth, idat, plte, trns, got_plte = res
    return _png_finish_decode(w, h, bpp, row_bytes, stride, expected_raw,
                              ctype, bdepth, idat, plte, trns, got_plte, verify)
end
