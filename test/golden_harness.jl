# Pure-Julia Per-Widget Golden-Image Diff Engine & Compact DEFLATE PNG Writer.
# Lives solely in test/ so src/ (--trim=safe, Core CRAP) is untouched.

using Strata

"""
    GoldenDiffStats

`isbits` summary of a pixel-buffer comparison between an actual and expected image.
When `size_mismatch` is `true`, no pixels were indexed. When `diff_pixels == 0`,
`first_x == 0` and `first_y == 0` (1-based coordinates are used when a diff is found).
"""
struct GoldenDiffStats
    width::Int32
    height::Int32
    total_pixels::Int64
    diff_pixels::Int64
    max_channel_diff::UInt8
    first_x::Int32
    first_y::Int32
    expected_argb::UInt32
    actual_argb::UInt32
    size_mismatch::Bool
end

@inline function _argb_max_channel_diff(a::UInt32, b::UInt32)::UInt8
    da = abs(Int((a >> 24) & 0xff) - Int((b >> 24) & 0xff))
    dr = abs(Int((a >> 16) & 0xff) - Int((b >> 16) & 0xff))
    dg = abs(Int((a >> 8) & 0xff) - Int((b >> 8) & 0xff))
    db = abs(Int(a & 0xff) - Int(b & 0xff))
    return UInt8(max(max(da, dr), max(dg, db)))
end

"""
    compare_pixels(actual, expected, wa, ha, we, he; channel_tol = 0, max_diff_frac = 0.0) -> Tuple{Bool, GoldenDiffStats}

Compare two ARGB8888 pixel buffers `actual` (`wa × ha`) and `expected` (`we × he`).
Rejects dimension mismatches immediately with `size_mismatch = true` without indexing out of bounds.
Checks R, G, B, and A channels independently: a pixel differs iff `max(|ΔR|, |ΔG|, |ΔB|, |ΔA|) > channel_tol`.
Passes iff `!size_mismatch && (diff_pixels / total_pixels) <= max_diff_frac`.
"""
function compare_pixels(
    actual::AbstractVector{UInt32},
    expected::AbstractVector{UInt32},
    wa::Integer,
    ha::Integer,
    we::Integer,
    he::Integer;
    channel_tol::Integer = 0,
    max_diff_frac::Real = 0.0,
)::Tuple{Bool, GoldenDiffStats}
    iwa = Int(wa)
    iha = Int(ha)
    iwe = Int(we)
    ihe = Int(he)
    if iwa != iwe || iha != ihe || iwa <= 0 || iha <= 0 ||
       length(actual) < iwa * iha || length(expected) < iwe * ihe
        stats = GoldenDiffStats(
            Int32(iwa), Int32(iha),
            Int64(max(0, iwe)) * Int64(max(0, ihe)),
            Int64(0), UInt8(0),
            Int32(0), Int32(0),
            UInt32(0), UInt32(0),
            true,
        )
        return (false, stats)
    end

    tol = UInt8(clamp(Int(channel_tol), 0, 255))
    total = Int64(iwa) * Int64(iha)
    diff_count = Int64(0)
    max_diff = UInt8(0)
    fx = Int32(0)
    fy = Int32(0)
    exp_first = UInt32(0)
    act_first = UInt32(0)

    @inbounds for y in 1:iha
        row_off = (y - 1) * iwa
        for x in 1:iwa
            idx = row_off + x
            apx = actual[idx]
            epx = expected[idx]
            if apx != epx
                cd = _argb_max_channel_diff(apx, epx)
                if cd > max_diff
                    max_diff = cd
                end
                if cd > tol
                    diff_count += Int64(1)
                    if fx == Int32(0)
                        fx = Int32(x)
                        fy = Int32(y)
                        exp_first = epx
                        act_first = apx
                    end
                end
            end
        end
    end

    ok = (Float64(diff_count) / Float64(total)) <= Float64(max_diff_frac)
    stats = GoldenDiffStats(
        Int32(iwa), Int32(iha),
        total, diff_count, max_diff,
        fx, fy, exp_first, act_first, false,
    )
    return (ok, stats)
end

"""
    build_diff_image(actual, expected, w, h; channel_tol = 0) -> Vector{UInt32}

Build an ARGB8888 visual diff image of size `w × h`:
- Matching pixels (`max_channel_diff <= channel_tol`) are dimmed to 25% grayscale luminance.
- Differing pixels are highlighted in bright magenta/red (`R = 255, G = 0, B = clamp(64 + 4 * max_ch_diff, 64, 255), A = 255`).
"""
function build_diff_image(
    actual::AbstractVector{UInt32},
    expected::AbstractVector{UInt32},
    w::Integer,
    h::Integer;
    channel_tol::Integer = 0,
)::Vector{UInt32}
    iw = Int(w)
    ih = Int(h)
    n = iw * ih
    (iw > 0 && ih > 0 && length(actual) >= n && length(expected) >= n) ||
        error("Invalid dimensions or buffer lengths for build_diff_image ($(iw)×$(ih))")

    tol = UInt8(clamp(Int(channel_tol), 0, 255))
    out = Vector{UInt32}(undef, n)

    @inbounds for i in 1:n
        apx = actual[i]
        epx = expected[i]
        cd = apx == epx ? UInt8(0) : _argb_max_channel_diff(apx, epx)
        if cd <= tol
            r = (epx >> 16) & UInt32(0xff)
            g = (epx >> 8) & UInt32(0xff)
            b = epx & UInt32(0xff)
            lum = (UInt32(77) * r + UInt32(150) * g + UInt32(29) * b) >> 8
            dim = lum >> 2
            out[i] = UInt32(0xff000000) | (dim << 16) | (dim << 8) | dim
        else
            b_val = UInt32(clamp(64 + 4 * Int(cd), 64, 255))
            out[i] = UInt32(0xffff0000) | b_val
        end
    end
    return out
end

# ---------------------------------------------------------------------------
# Compact Pure-Julia Fixed-Huffman + LZ77/RLE DEFLATE PNG Writer
# ---------------------------------------------------------------------------

const _GH_LEN_BASE = (3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258)
const _GH_LEN_EXTR = (0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0)
const _GH_DST_BASE = (1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577)
const _GH_DST_EXTR = (0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13)
const _GH_PNG_SIG = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]

mutable struct _DeflateBitWriter
    out::Vector{UInt8}
    bitbuf::UInt32
    bitcnt::Int
end

@inline function _bw_write_bits!(bw::_DeflateBitWriter, val::UInt32, nbits::Int)::Nothing
    nbits == 0 && return nothing
    bw.bitbuf |= (val & ((UInt32(1) << nbits) - UInt32(1))) << bw.bitcnt
    bw.bitcnt += nbits
    while bw.bitcnt >= 8
        push!(bw.out, UInt8(bw.bitbuf & UInt32(0xff)))
        bw.bitbuf >>= 8
        bw.bitcnt -= 8
    end
    return nothing
end

@inline function _bw_write_huff!(bw::_DeflateBitWriter, code::UInt32, nbits::Int)::Nothing
    rev = UInt32(0)
    c = code
    for _ in 1:nbits
        rev = (rev << 1) | (c & UInt32(1))
        c >>= 1
    end
    return _bw_write_bits!(bw, rev, nbits)
end

function _bw_flush!(bw::_DeflateBitWriter)::Nothing
    if bw.bitcnt > 0
        push!(bw.out, UInt8(bw.bitbuf & UInt32(0xff)))
        bw.bitbuf = UInt32(0)
        bw.bitcnt = 0
    end
    return nothing
end

@inline function _bw_emit_lit!(bw::_DeflateBitWriter, sym::Int)::Nothing
    if sym <= 143
        _bw_write_huff!(bw, UInt32(0x30 + sym), 8)
    elseif sym <= 255
        _bw_write_huff!(bw, UInt32(0x190 + (sym - 144)), 9)
    elseif sym <= 279
        _bw_write_huff!(bw, UInt32(sym - 256), 7)
    else
        _bw_write_huff!(bw, UInt32(0xc0 + (sym - 280)), 8)
    end
    return nothing
end

function _bw_emit_match!(bw::_DeflateBitWriter, mlen::Int, dist::Int)::Nothing
    # Length symbol (257..285)
    l_idx = 29
    if mlen < 258
        @inbounds for i in 1:28
            if mlen < _GH_LEN_BASE[i + 1]
                l_idx = i
                break
            end
        end
    end
    _bw_emit_lit!(bw, 256 + l_idx)
    @inbounds le = _GH_LEN_EXTR[l_idx]
    @inbounds le > 0 && _bw_write_bits!(bw, UInt32(mlen - _GH_LEN_BASE[l_idx]), le)

    # Distance symbol (0..29)
    d_idx = 30
    @inbounds for i in 1:29
        if dist < _GH_DST_BASE[i + 1]
            d_idx = i
            break
        end
    end
    _bw_write_huff!(bw, UInt32(d_idx - 1), 5)
    @inbounds de = _GH_DST_EXTR[d_idx]
    @inbounds de > 0 && _bw_write_bits!(bw, UInt32(dist - _GH_DST_BASE[d_idx]), de)
    return nothing
end

@inline function _lz_hash3(raw::Vector{UInt8}, pos::Int)::Int
    @inbounds h = ((UInt32(raw[pos]) << 10) ⊻ (UInt32(raw[pos + 1]) << 5) ⊻ UInt32(raw[pos + 2])) & UInt32(0xffff)
    return Int(h) + 1
end

function _lz_find_match(
    raw::Vector{UInt8},
    pos::Int,
    nraw::Int,
    head::Vector{Int32},
    prev::Vector{Int32},
)::Tuple{Int, Int}
    pos + 2 > nraw && return (0, 0)
    h = _lz_hash3(raw, pos)
    cand = Int(head[h])
    prev[(pos & 32767) + 1] = Int32(cand)
    head[h] = Int32(pos)

    max_len = min(258, nraw - pos + 1)
    best_len = 2
    best_dist = 0
    steps = 0
    @inbounds while cand > 0 && (pos - cand) <= 32768 && steps < 16
        steps += 1
        if best_len < max_len && raw[cand + best_len] == raw[pos + best_len] && raw[cand] == raw[pos]
            mlen = 0
            while mlen < max_len && raw[cand + mlen] == raw[pos + mlen]
                mlen += 1
            end
            if mlen > best_len
                best_len = mlen
                best_dist = pos - cand
                best_len == max_len && break
            end
        end
        cand = Int(prev[(cand & 32767) + 1])
    end
    return best_len >= 3 ? (best_len, best_dist) : (0, 0)
end

function _zlib_deflate_fixed(raw::Vector{UInt8})::Vector{UInt8}
    nraw = length(raw)
    out = UInt8[0x78, 0x9c]
    sizehint!(out, max(64, nraw ÷ 4))
    bw = _DeflateBitWriter(out, UInt32(0), 0)
    # BFINAL = 1, BTYPE = 01 (fixed Huffman) -> 3 bits LSB-first = 0b011
    _bw_write_bits!(bw, UInt32(0x03), 3)

    head = zeros(Int32, 65536)
    prev = zeros(Int32, 32768)
    pos = 1
    @inbounds while pos <= nraw
        mlen, dist = _lz_find_match(raw, pos, nraw, head, prev)
        if mlen >= 3
            _bw_emit_match!(bw, mlen, dist)
            lim = min(pos + mlen - 1, nraw - 2)
            for k in (pos + 1):lim
                h = _lz_hash3(raw, k)
                prev[(k & 32767) + 1] = head[h]
                head[h] = Int32(k)
            end
            pos += mlen
        else
            _bw_emit_lit!(bw, Int(raw[pos]))
            pos += 1
        end
    end
    _bw_emit_lit!(bw, 256)
    _bw_flush!(bw)

    adler = _gh_adler32(raw)
    push!(out, UInt8((adler >> 24) & 0xff), UInt8((adler >> 16) & 0xff), UInt8((adler >> 8) & 0xff), UInt8(adler & 0xff))
    return out
end

function _gh_adler32(data::Vector{UInt8})::UInt32
    s1 = UInt32(1)
    s2 = UInt32(0)
    modv = UInt32(65521)
    @inbounds for b in data
        s1 = (s1 + UInt32(b)) % modv
        s2 = (s2 + s1) % modv
    end
    return (s2 << 16) | s1
end

function _gh_crc32(tag::NTuple{4, UInt8}, payload::Vector{UInt8})::UInt32
    crc = UInt32(0xffffffff)
    for b in tag
        crc ⊻= UInt32(b)
        for _ in 1:8
            crc = (crc & UInt32(1)) != UInt32(0) ? ((crc >> 1) ⊻ UInt32(0xedb88320)) : (crc >> 1)
        end
    end
    @inbounds for b in payload
        crc ⊻= UInt32(b)
        for _ in 1:8
            crc = (crc & UInt32(1)) != UInt32(0) ? ((crc >> 1) ⊻ UInt32(0xedb88320)) : (crc >> 1)
        end
    end
    return ~crc
end

function _gh_write_be32(io::IO, v::UInt32)::Nothing
    write(io, UInt8((v >> 24) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff))
    return nothing
end

function _gh_write_chunk(io::IO, tag::NTuple{4, UInt8}, payload::Vector{UInt8})::Nothing
    _gh_write_be32(io, UInt32(length(payload)))
    write(io, tag[1], tag[2], tag[3], tag[4])
    isempty(payload) || write(io, payload)
    _gh_write_be32(io, _gh_crc32(tag, payload))
    return nothing
end

"""
    write_compact_png(path, pixels, width, height) -> Bool

Write an ARGB8888 `pixels` buffer (`width × height`) as a compact fixed-Huffman + LZ77/RLE
DEFLATE PNG file at `path`. Round-trips identically through `Strata.load_png`.
"""
function write_compact_png(
    path::AbstractString,
    pixels::AbstractVector{UInt32},
    width::Integer,
    height::Integer,
)::Bool
    iw = Int(width)
    ih = Int(height)
    (isempty(path) || iw <= 0 || ih <= 0 || length(pixels) < iw * ih) && return false

    stride = 1 + iw * 4
    raw = Vector{UInt8}(undef, ih * stride)
    @inbounds for y in 0:(ih - 1)
        row_off = y * stride
        raw[row_off + 1] = 0x00
        p_off = y * iw
        for x in 1:iw
            px = pixels[p_off + x]
            o = row_off + 1 + (x - 1) * 4
            raw[o + 1] = UInt8((px >> 16) & 0xff)
            raw[o + 2] = UInt8((px >> 8) & 0xff)
            raw[o + 3] = UInt8(px & 0xff)
            raw[o + 4] = UInt8((px >> 24) & 0xff)
        end
    end

    ihdr = UInt8[
        UInt8((iw >> 24) & 0xff), UInt8((iw >> 16) & 0xff), UInt8((iw >> 8) & 0xff), UInt8(iw & 0xff),
        UInt8((ih >> 24) & 0xff), UInt8((ih >> 16) & 0xff), UInt8((ih >> 8) & 0xff), UInt8(ih & 0xff),
        0x08, 0x06, 0x00, 0x00, 0x00,
    ]
    idat = _zlib_deflate_fixed(raw)

    mkpath(dirname(String(path)))
    open(String(path), "w") do io
        write(io, _GH_PNG_SIG)
        _gh_write_chunk(io, (UInt8('I'), UInt8('H'), UInt8('D'), UInt8('R')), ihdr)
        _gh_write_chunk(io, (UInt8('I'), UInt8('D'), UInt8('A'), UInt8('T')), idat)
        _gh_write_chunk(io, (UInt8('I'), UInt8('E'), UInt8('N'), UInt8('D')), UInt8[])
    end
    return true
end

# ---------------------------------------------------------------------------
# Golden Artifact & Update Workflow
# ---------------------------------------------------------------------------

default_golden_artifact_dir()::String = joinpath(dirname(@__DIR__), "build", "golden_diffs")

function should_update_goldens(; args::AbstractVector{<:AbstractString} = ARGS, env::AbstractDict = ENV)::Bool
    return ("--update-golden" in args) || (get(env, "STRATA_UPDATE_GOLDENS", "") == "1")
end

"""
    check_golden_png(name, actual_pixels, width, height, golden_path; artifact_dir, channel_tol, max_diff_frac, update) -> Tuple{Bool, GoldenDiffStats}

Compare `actual_pixels` (`width × height`) against the PNG at `golden_path`.
- When `update == true`, writes the compact PNG to `golden_path` and returns `(true, zero_stats)`.
- When `update == false` and the comparison fails (or `golden_path` is missing), writes
  `<artifact_dir>/<name>.actual.png` and (unless `size_mismatch` / missing) `<artifact_dir>/<name>.diff.png`.
  Never modifies `golden_path` during a normal check.
"""
function check_golden_png(
    name::AbstractString,
    actual_pixels::AbstractVector{UInt32},
    width::Integer,
    height::Integer,
    golden_path::AbstractString;
    artifact_dir::AbstractString = default_golden_artifact_dir(),
    channel_tol::Integer = 0,
    max_diff_frac::Real = 0.0,
    update::Bool = should_update_goldens(),
)::Tuple{Bool, GoldenDiffStats}
    iw = Int(width)
    ih = Int(height)
    if update
        write_compact_png(golden_path, actual_pixels, iw, ih)
        stats = GoldenDiffStats(
            Int32(iw), Int32(ih),
            Int64(max(0, iw)) * Int64(max(0, ih)),
            Int64(0), UInt8(0),
            Int32(0), Int32(0),
            UInt32(0), UInt32(0),
            false,
        )
        return (true, stats)
    end

    if !isfile(golden_path)
        mkpath(String(artifact_dir))
        write_compact_png(joinpath(String(artifact_dir), "$(name).actual.png"), actual_pixels, iw, ih)
        stats = GoldenDiffStats(
            Int32(iw), Int32(ih),
            Int64(max(0, iw)) * Int64(max(0, ih)),
            Int64(0), UInt8(0),
            Int32(0), Int32(0),
            UInt32(0), UInt32(0),
            true,
        )
        return (false, stats)
    end

    expected_tex = Strata.load_png(String(golden_path))
    ok, stats = compare_pixels(
        actual_pixels, expected_tex.pixels,
        iw, ih, expected_tex.width, expected_tex.height;
        channel_tol = channel_tol,
        max_diff_frac = max_diff_frac,
    )
    if !ok
        mkpath(String(artifact_dir))
        write_compact_png(joinpath(String(artifact_dir), "$(name).actual.png"), actual_pixels, iw, ih)
        if !stats.size_mismatch
            diff_img = build_diff_image(actual_pixels, expected_tex.pixels, iw, ih; channel_tol = channel_tol)
            write_compact_png(joinpath(String(artifact_dir), "$(name).diff.png"), diff_img, iw, ih)
        end
    end
    return (ok, stats)
end
