# Font shim for the glass page.
#
# bake_glass_atlas runs FreeType once at build time and packs charset v1
# (Latin-1, the app's punctuation, every src/ string literal, and U+25A1)
# into Strata's app atlas. encode_glass_atlas writes the static metrics, the
# used SDF rows, and the dynamic-cache trailer. atlas_from_linear reads that
# blob from linear memory and does not call FreeType.
#
# Strata does not yet export bake_atlas/load_atlas. Those two functions are
# the swap point when it does. Nothing here resizes or empties a Strata or
# FUIDesktop pixel const. The wasm overlay on Strata._page_dynamic_glyph! is
# inert on native. In wasm it copies the prebaked U+25A1 metric, so a
# codepoint outside the set draws as "□" and FreeType is not reachable.
#
# Pixel bytes are read with WasmTarget.linear_mem_load_u8. That primitive is
# the wasm atlas accessor: native code stages the same bytes in linear memory,
# and the compile lowers the load to i32.load8_u.

const ATLAS_MAGIC = b"FUIATLS1"
const CACHE_MAGIC = b"FUIATLC1"
const METRIC_BYTES = Int32(48)
const CACHE_STRIDE = Int32(56)
const ATLAS_MAX_EDGE = Int32(4096)
const ATLAS_MAX_PIXELS = 16 * 1024 * 1024
const ATLAS_MAX_METRICS = Int32(4096)
const _CACHE_CAP = Int32(512)
const _BOX_CP = UInt32(0x25A1)
const _PREBAKED_FACE = "fui-prebaked"
# En dash, em dash, bullet, ellipsis, multiplication, degree, micro,
# plus-minus, superscripts 2 and 3, and the four arrows plus left-right.
const _PUNCT_CPS = (
    UInt32(0x2013), UInt32(0x2014), UInt32(0x2022), UInt32(0x2026),
    UInt32(0x00d7), UInt32(0x00b0), UInt32(0x00b5), UInt32(0x00b1),
    UInt32(0x00b2), UInt32(0x00b3), UInt32(0x2190), UInt32(0x2191),
    UInt32(0x2192), UInt32(0x2193), UInt32(0x2194),
)

function _put_u32!(io::IO, u::UInt32)::Nothing
    write(io, UInt8(u & 0xff), UInt8((u >> 8) & 0xff), UInt8((u >> 16) & 0xff), UInt8((u >> 24) & 0xff))
    return nothing
end

_put_i32!(io::IO, v::Int32)::Nothing = _put_u32!(io, reinterpret(UInt32, v))
_put_f32!(io::IO, v::Float32)::Nothing = _put_u32!(io, reinterpret(UInt32, v))

"""
    encode_glass_atlas(atlas) -> Vector{UInt8}

Little-endian blob: magic, dimensions, font metrics, glyph records, then the
used atlas rows. Rows after the last non-zero byte are omitted. The reader
allocates the full bitmap and leaves that tail at zero. A `FUIATLC1` trailer
then stores the dynamic-cache glyphs paged at bake time.
"""
function encode_glass_atlas(atlas::SDFFontAtlas)::Vector{UInt8}
    w = atlas.width
    h = atlas.height
    px = atlas.pixels
    (w > Int32(0) && h > Int32(0) && w <= ATLAS_MAX_EDGE && h <= ATLAS_MAX_EDGE) ||
        error("glass atlas edge")
    full = Int(w) * Int(h)
    length(px) == full || error("glass atlas pixel length")
    full <= ATLAS_MAX_PIXELS || error("glass atlas pixel cap")
    lastnz = findlast(!iszero, px)
    rows = lastnz === nothing ? 0 : cld(lastnz, Int(w))
    nbytes = rows * Int(w)
    all(iszero, @view px[(nbytes + 1):end]) || error("glass atlas trim")
    nmetrics = length(atlas.metrics)
    (nmetrics > 0 && nmetrics <= Int(ATLAS_MAX_METRICS)) || error("glass atlas glyph count")
    io = IOBuffer()
    write(io, ATLAS_MAGIC)
    _put_i32!(io, w)
    _put_i32!(io, h)
    _put_f32!(io, atlas.base_px)
    _put_f32!(io, atlas.spread_px)
    _put_f32!(io, atlas.ascent)
    _put_f32!(io, atlas.line_height)
    flags = UInt8(0)
    atlas.loaded && (flags |= 0x01)
    atlas.mono_loaded && (flags |= 0x02)
    atlas.bold_loaded && (flags |= 0x04)
    write(io, flags, 0x00, 0x00, 0x00)
    _put_i32!(io, Int32(nmetrics))
    for m in atlas.metrics
        _put_f32!(io, m.u0)
        _put_f32!(io, m.v0)
        _put_f32!(io, m.u1)
        _put_f32!(io, m.v1)
        _put_i32!(io, m.px)
        _put_i32!(io, m.py)
        _put_i32!(io, m.pw)
        _put_i32!(io, m.ph)
        _put_f32!(io, m.bearing_x)
        _put_f32!(io, m.bearing_y)
        _put_f32!(io, m.advance)
        write(io, m.valid ? 0x01 : 0x00, 0x00, 0x00, 0x00)
    end
    _put_i32!(io, Int32(nbytes))
    nbytes > 0 && write(io, @view px[1:nbytes])
    _write_cache!(io, atlas)
    return take!(io)
end

"""
    write_glass_atlas_bin(path) -> Int

Bake charset v1 once and write it. The source atlas vector is not resized.
`bake_glass_atlas` is the seam to replace with `Strata.bake_atlas`.
"""
function write_glass_atlas_bin(path::String)::Int
    atlas = bake_glass_atlas(_default_src_dir())
    bytes = encode_glass_atlas(atlas)
    write(path, bytes)
    println("glass_atlas_cache=", Int(atlas.cache.count))
    return length(bytes)
end

function _atlas_bad(why::String)::SDFFontAtlas
    throw(ArgumentError(why))
end

"""
    atlas_from_linear(nbytes) -> SDFFontAtlas

Read a blob previously staged at linear-memory offset 0. Sizes are checked
before the pixel vector is allocated.
"""
function atlas_from_linear(nbytes::Int32)::SDFFontAtlas
    nbytes >= Int32(44) || return _atlas_bad("glass atlas blob is too small")
    @inbounds for i in 0:7
        WasmTarget.linear_mem_load_u8(Int32(i)) == ATLAS_MAGIC[i + 1] ||
            return _atlas_bad("glass atlas magic")
    end
    w = WasmTarget.linear_mem_load_i32(Int32(8))
    h = WasmTarget.linear_mem_load_i32(Int32(12))
    (w > Int32(0) && h > Int32(0) && w <= ATLAS_MAX_EDGE && h <= ATLAS_MAX_EDGE) ||
        return _atlas_bad("glass atlas size")
    full = Int(w) * Int(h)
    full <= ATLAS_MAX_PIXELS || return _atlas_bad("glass atlas pixel cap")
    base_px = WasmTarget.linear_mem_load_f32(Int32(16))
    spread = WasmTarget.linear_mem_load_f32(Int32(20))
    ascent = WasmTarget.linear_mem_load_f32(Int32(24))
    line_h = WasmTarget.linear_mem_load_f32(Int32(28))
    (isfinite(base_px) && isfinite(spread) && isfinite(ascent) && isfinite(line_h) &&
        base_px > 0.0f0 && spread > 0.0f0) || return _atlas_bad("glass atlas font metrics")
    flags = WasmTarget.linear_mem_load_u8(Int32(32))
    nmetrics = WasmTarget.linear_mem_load_i32(Int32(36))
    (nmetrics > Int32(0) && nmetrics <= ATLAS_MAX_METRICS) ||
        return _atlas_bad("glass atlas glyph count")
    pix_off = Int32(40) + nmetrics * METRIC_BYTES
    pix_off + Int32(4) <= nbytes || return _atlas_bad("glass atlas truncated")
    npixels = WasmTarget.linear_mem_load_i32(pix_off)
    (npixels >= Int32(0) && Int(npixels) <= full) || return _atlas_bad("glass atlas pixel count")
    data_off = pix_off + Int32(4)
    data_off + npixels <= nbytes || return _atlas_bad("glass atlas pixel bytes")
    ms = Vector{GlyphMetric}(undef, Int(nmetrics))
    off = Int32(40)
    @inbounds for i in 1:Int(nmetrics)
        u0 = WasmTarget.linear_mem_load_f32(off); off += Int32(4)
        v0 = WasmTarget.linear_mem_load_f32(off); off += Int32(4)
        u1 = WasmTarget.linear_mem_load_f32(off); off += Int32(4)
        v1 = WasmTarget.linear_mem_load_f32(off); off += Int32(4)
        gx = WasmTarget.linear_mem_load_i32(off); off += Int32(4)
        gy = WasmTarget.linear_mem_load_i32(off); off += Int32(4)
        pw = WasmTarget.linear_mem_load_i32(off); off += Int32(4)
        ph = WasmTarget.linear_mem_load_i32(off); off += Int32(4)
        bx = WasmTarget.linear_mem_load_f32(off); off += Int32(4)
        by = WasmTarget.linear_mem_load_f32(off); off += Int32(4)
        adv = WasmTarget.linear_mem_load_f32(off); off += Int32(4)
        valid = WasmTarget.linear_mem_load_u8(off)
        off += Int32(4)
        ms[i] = GlyphMetric(u0, v0, u1, v1, gx, gy, pw, ph, bx, by, adv, valid != 0x00, 0x00, 0x00, 0x00)
    end
    off == pix_off || return _atlas_bad("glass atlas metric stride")
    pixels = zeros(UInt8, full)
    @inbounds for i in 1:Int(npixels)
        pixels[i] = WasmTarget.linear_mem_load_u8(data_off + Int32(i - 1))
    end
    atlas = SDFFontAtlas(pixels, w, h, base_px, spread, ascent, line_h, ms,
                         (flags & 0x01) != 0, (flags & 0x02) != 0, (flags & 0x04) != 0)
    _load_cache!(atlas, nbytes, data_off, npixels)
    # Non-empty so a cache miss reaches the wasm overlay. The string is not a font file.
    atlas.cache.face_paths = (_PREBAKED_FACE, "", "")
    return atlas
end

WasmTarget.@wasm_overlay function Strata._page_dynamic_glyph!(atlas::Strata.SDFFontAtlas, cp::UInt32, slot::UInt8)::Int32
    return page_box!(atlas, cp, slot)
end

function _default_src_dir()::String
    return joinpath(normpath(joinpath(@__DIR__, "..", "..", "..", "..", "..")), "examples", "element_viewer")
end

function _put_metric!(io::IO, m::GlyphMetric)::Nothing
    _put_f32!(io, m.u0)
    _put_f32!(io, m.v0)
    _put_f32!(io, m.u1)
    _put_f32!(io, m.v1)
    _put_i32!(io, m.px)
    _put_i32!(io, m.py)
    _put_i32!(io, m.pw)
    _put_i32!(io, m.ph)
    _put_f32!(io, m.bearing_x)
    _put_f32!(io, m.bearing_y)
    _put_f32!(io, m.advance)
    write(io, m.valid ? 0x01 : 0x00, 0x00, 0x00, 0x00)
    return nothing
end

function _cached_glyphs(atlas::SDFFontAtlas)::Vector{Tuple{UInt32,UInt8,GlyphMetric}}
    keys = atlas.cache.keys
    vals = atlas.cache.vals
    recs = Tuple{UInt32,UInt8,GlyphMetric}[]
    for i in 1:length(keys)
        k = keys[i]
        k == UInt64(0) && continue
        cp = UInt32(k & 0xffffffff)
        slot = UInt8((k >> 32) & 0xff)
        didx = vals[i]
        (didx < Int32(1) || didx > Int32(length(atlas.cache.metrics))) && continue
        push!(recs, (cp, slot, atlas.cache.metrics[didx]))
    end
    sort!(recs, by = r -> (r[2], r[1]))
    return recs
end

function _write_cache!(io::IO, atlas::SDFFontAtlas)::Nothing
    pos = position(io)
    pad = (4 - Int(pos % 4)) % 4
    for _ in 1:pad
        write(io, 0x00)
    end
    write(io, CACHE_MAGIC)
    recs = _cached_glyphs(atlas)
    n = length(recs)
    (n <= Int(_CACHE_CAP)) || error("glass atlas cache count")
    _put_i32!(io, Int32(n))
    _put_i32!(io, atlas.cache.pen_x)
    _put_i32!(io, atlas.cache.pen_y)
    _put_i32!(io, atlas.cache.row_h)
    for (cp, slot, m) in recs
        _put_u32!(io, cp)
        write(io, slot, 0x00, 0x00, 0x00)
        _put_metric!(io, m)
    end
    return nothing
end

function _metric_ok(m::GlyphMetric, w::Int32, h::Int32)::Bool
    isfinite(m.u0) && isfinite(m.v0) && isfinite(m.u1) && isfinite(m.v1) &&
        isfinite(m.bearing_x) && isfinite(m.bearing_y) && isfinite(m.advance) || return false
    m.valid || return true
    m.px >= Int32(0) && m.py >= Int32(0) && m.pw >= Int32(0) && m.ph >= Int32(0) || return false
    m.px <= w && m.py <= h || return false
    return m.pw <= w - m.px && m.ph <= h - m.py
end

function _pen_ok(v::Int32, limit::Int32)::Bool
    return v >= Int32(0) && v <= limit
end

function _metric_at(off::Int32)::GlyphMetric
    u0 = WasmTarget.linear_mem_load_f32(off)
    v0 = WasmTarget.linear_mem_load_f32(off + Int32(4))
    u1 = WasmTarget.linear_mem_load_f32(off + Int32(8))
    v1 = WasmTarget.linear_mem_load_f32(off + Int32(12))
    gx = WasmTarget.linear_mem_load_i32(off + Int32(16))
    gy = WasmTarget.linear_mem_load_i32(off + Int32(20))
    pw = WasmTarget.linear_mem_load_i32(off + Int32(24))
    ph = WasmTarget.linear_mem_load_i32(off + Int32(28))
    bx = WasmTarget.linear_mem_load_f32(off + Int32(32))
    by = WasmTarget.linear_mem_load_f32(off + Int32(36))
    adv = WasmTarget.linear_mem_load_f32(off + Int32(40))
    valid = WasmTarget.linear_mem_load_u8(off + Int32(44))
    return GlyphMetric(u0, v0, u1, v1, gx, gy, pw, ph, bx, by, adv, valid != 0x00, 0x00, 0x00, 0x00)
end

function _cache_bad(why::String)::Nothing
    throw(ArgumentError(why))
end

function _load_cache!(atlas::SDFFontAtlas, nbytes::Int32, data_off::Int32, npixels::Int32)::Nothing
    off = data_off + npixels
    rem = off & Int32(3)
    if rem != Int32(0)
        off += Int32(4) - rem
    end
    off + Int32(24) > nbytes && return nothing
    @inbounds for i in 0:7
        WasmTarget.linear_mem_load_u8(off + Int32(i)) == CACHE_MAGIC[i + 1] || return nothing
    end
    off += Int32(8)
    count = WasmTarget.linear_mem_load_i32(off)
    off += Int32(4)
    (count >= Int32(0) && count <= _CACHE_CAP) || _cache_bad("glass atlas cache count")
    pen_x = WasmTarget.linear_mem_load_i32(off)
    off += Int32(4)
    pen_y = WasmTarget.linear_mem_load_i32(off)
    off += Int32(4)
    row_h = WasmTarget.linear_mem_load_i32(off)
    off += Int32(4)
    _pen_ok(pen_x, atlas.width) && _pen_ok(pen_y, atlas.height) && _pen_ok(row_h, atlas.height) ||
        _cache_bad("glass atlas cache pen")
    tail = off + count * CACHE_STRIDE
    tail <= nbytes || _cache_bad("glass atlas cache truncated")
    for _ in 1:Int(count)
        cp = reinterpret(UInt32, WasmTarget.linear_mem_load_i32(off))
        off += Int32(4)
        slot = WasmTarget.linear_mem_load_u8(off)
        off += Int32(4)
        m = _metric_at(off)
        off += METRIC_BYTES
        slot <= UInt8(0x02) || _cache_bad("glass atlas cache slot")
        _metric_ok(m, atlas.width, atlas.height) || _cache_bad("glass atlas cache glyph")
        Strata._dyn_cache_insert!(atlas.cache, cp, slot, m) > Int32(0) ||
            _cache_bad("glass atlas cache insert")
    end
    atlas.cache.pen_x = pen_x
    atlas.cache.pen_y = pen_y
    atlas.cache.row_h = row_h
    return nothing
end

"""
    scan_string_literals(text) -> Vector{UInt32}

Codepoints that appear in Julia string literals in `text`. Comments, character
literals, and interpolation expressions are not glyphs of the string. `raw"..."`
keeps backslashes. The result is sorted and unique.
"""
function scan_string_literals(text::String)::Vector{UInt32}
    out = Set{UInt32}()
    _scan_code!(text, firstindex(text), lastindex(text), out)
    cps = collect(out)
    sort!(cps)
    return cps
end

"""
    scan_src_literals(dir) -> Vector{UInt32}

Codepoints in string literals under `dir` (`*.jl`, recursive).
"""
function scan_src_literals(dir::String)::Vector{UInt32}
    isdir(dir) || error("src literals: directory missing")
    out = Set{UInt32}()
    for (root, _, files) in walkdir(dir)
        for name in files
            endswith(name, ".jl") || continue
            text = read(joinpath(root, name), String)
            _scan_code!(text, firstindex(text), lastindex(text), out)
        end
    end
    cps = collect(out)
    sort!(cps)
    return cps
end

function _scan_code!(text::String, i::Int, n::Int, out::Set{UInt32})::Nothing
    while i <= n
        c = text[i]
        if c == '#'
            i = _skip_comment(text, i, n)
        elseif c == '"'
            i = _scan_string!(text, i, n, out)
        elseif c == '\''
            i = _skip_tick(text, i, n)
        else
            i = nextind(text, i)
        end
    end
    return nothing
end

function _skip_comment(text::String, i::Int, n::Int)::Int
    j = nextind(text, i)
    if j <= n && text[j] == '='
        return _skip_block(text, j, n, 1)
    end
    while i <= n && text[i] != '\n'
        i = nextind(text, i)
    end
    return i <= n ? nextind(text, i) : i
end

function _skip_block(text::String, i::Int, n::Int, depth::Int)::Int
    i = nextind(text, i)
    while i <= n && depth > 0
        c = text[i]
        j = nextind(text, i)
        if c == '#' && j <= n && text[j] == '='
            depth += 1
            i = nextind(text, j)
        elseif c == '=' && j <= n && text[j] == '#'
            depth -= 1
            i = nextind(text, j)
        else
            i = j
        end
    end
    return i
end

function _raw_prefix(text::String, i::Int)::Bool
    k = prevind(text, i)
    chars = Char[]
    while k >= firstindex(text)
        c = text[k]
        if c == '_' || isletter(c) || isdigit(c)
            push!(chars, c)
            k = prevind(text, k)
        else
            break
        end
    end
    return !isempty(chars) && String(reverse(chars)) == "raw"
end

function _scan_string!(text::String, i::Int, n::Int, out::Set{UInt32})::Int
    raw = _raw_prefix(text, i)
    j = nextind(text, i)
    if j <= n && text[j] == '"'
        k = nextind(text, j)
        if k <= n && text[k] == '"'
            i = nextind(text, k)
            return _scan_string_body!(text, i, n, out, raw, true)
        end
        return k
    end
    return _scan_string_body!(text, j, n, out, raw, false)
end

function _scan_string_body!(text::String, i::Int, n::Int, out::Set{UInt32}, raw::Bool, triple::Bool)::Int
    while i <= n
        c = text[i]
        if c == '"'
            if !triple
                return nextind(text, i)
            end
            j = nextind(text, i)
            k = j <= n ? nextind(text, j) : j
            if j <= n && text[j] == '"' && k <= n && text[k] == '"'
                return nextind(text, k)
            end
            push!(out, UInt32('"'))
            i = j
        elseif c == '\\'
            i = _scan_escape!(text, i, n, out, raw)
        elseif c == '$' && !raw
            i = _scan_interp!(text, i, n, out)
        else
            push!(out, UInt32(c))
            i = nextind(text, i)
        end
    end
    return i
end

function _hexdigit(c::Char)::Int
    '0' <= c <= '9' && return Int(c - '0')
    'a' <= c <= 'f' && return Int(c - 'a') + 10
    'A' <= c <= 'F' && return Int(c - 'A') + 10
    return -1
end

function _scan_escape!(text::String, i::Int, n::Int, out::Set{UInt32}, raw::Bool)::Int
    j = nextind(text, i)
    if j > n
        push!(out, UInt32('\\'))
        return j
    end
    c = text[j]
    j2 = nextind(text, j)
    if raw
        if c == '"' || c == '\\'
            push!(out, UInt32(c))
        else
            push!(out, UInt32('\\'))
            push!(out, UInt32(c))
        end
        return j2
    end
    if c == 'n'
        push!(out, UInt32('\n'))
    elseif c == 't'
        push!(out, UInt32('\t'))
    elseif c == 'r'
        push!(out, UInt32('\r'))
    elseif c == 'a'
        push!(out, UInt32(0x07))
    elseif c == 'b'
        push!(out, UInt32(0x08))
    elseif c == 'f'
        push!(out, UInt32(0x0c))
    elseif c == 'v'
        push!(out, UInt32(0x0b))
    elseif c == 'e'
        push!(out, UInt32(0x1b))
    elseif c == '\\' || c == '"' || c == '\'' || c == '$'
        push!(out, UInt32(c))
    elseif c == 'x' || c == 'u' || c == 'U'
        maxd = c == 'x' ? 2 : (c == 'u' ? 4 : 8)
        v, p, k = _read_hex(text, j2, n, maxd)
        if k == 0
            push!(out, UInt32('\\'))
            push!(out, UInt32(c))
            return j2
        end
        push!(out, v)
        return p
    elseif '0' <= c <= '7'
        v = UInt32(c - '0')
        p = j2
        k = 1
        while k < 3 && p <= n && '0' <= text[p] <= '7'
            v = (v << 3) | UInt32(text[p] - '0')
            p = nextind(text, p)
            k += 1
        end
        push!(out, v)
        return p
    else
        push!(out, UInt32(c))
    end
    return j2
end

function _read_hex(text::String, i::Int, n::Int, maxd::Int)::Tuple{UInt32,Int,Int}
    v = UInt32(0)
    k = 0
    while k < maxd && i <= n
        d = _hexdigit(text[i])
        d < 0 && break
        v = (v << 4) | UInt32(d)
        i = nextind(text, i)
        k += 1
    end
    return (v, i, k)
end

function _scan_interp!(text::String, i::Int, n::Int, out::Set{UInt32})::Int
    j = nextind(text, i)
    j > n && return j
    c = text[j]
    if c == '('
        return _scan_paren!(text, j, n, out)
    end
    if c == '_' || isletter(c)
        j = nextind(text, j)
        while j <= n
            d = text[j]
            (d == '_' || isletter(d) || isdigit(d)) || break
            j = nextind(text, j)
        end
        return j
    end
    push!(out, UInt32('$'))
    return j
end

function _scan_paren!(text::String, i::Int, n::Int, out::Set{UInt32})::Int
    depth = 1
    i = nextind(text, i)
    while i <= n && depth > 0
        c = text[i]
        if c == '('
            depth += 1
            i = nextind(text, i)
        elseif c == ')'
            depth -= 1
            i = nextind(text, i)
        elseif c == '"'
            i = _scan_string!(text, i, n, out)
        elseif c == '#'
            i = _skip_comment(text, i, n)
        elseif c == '\''
            i = _skip_tick(text, i, n)
        else
            i = nextind(text, i)
        end
    end
    return i
end

function _skip_hex_digits(text::String, i::Int, n::Int, maxd::Int)::Int
    k = 0
    while k < maxd && i <= n && _hexdigit(text[i]) >= 0
        i = nextind(text, i)
        k += 1
    end
    return i
end

function _skip_tick(text::String, i::Int, n::Int)::Int
    j = nextind(text, i)
    j > n && return j
    if text[j] == '\\'
        j = nextind(text, j)
        j > n && return nextind(text, i)
        c = text[j]
        j = nextind(text, j)
        if c == 'x'
            j = _skip_hex_digits(text, j, n, 2)
        elseif c == 'u'
            j = _skip_hex_digits(text, j, n, 4)
        elseif c == 'U'
            j = _skip_hex_digits(text, j, n, 8)
        elseif '0' <= c <= '7'
            k = 0
            while k < 2 && j <= n && '0' <= text[j] <= '7'
                j = nextind(text, j)
                k += 1
            end
        end
    else
        j = nextind(text, j)
    end
    if j <= n && text[j] == '\''
        return nextind(text, j)
    end
    return nextind(text, i)
end

"""
    charset_v1(literals) -> Vector{UInt32}

Latin-1 supplement (U+00A0–U+00FF), the app punctuation, U+25A1, and `literals`.
ASCII printable is already in Strata's static slots. C0/C1 controls are not glyphs.
"""
function charset_v1(literals::Vector{UInt32})::Vector{UInt32}
    seen = Set{UInt32}()
    out = UInt32[]
    function add(cp::UInt32)
        cp < UInt32(0x20) && return nothing
        cp == UInt32(0x7f) && return nothing
        cp in seen && return nothing
        push!(seen, cp)
        push!(out, cp)
        return nothing
    end
    for cp in UInt32(0x00a0):UInt32(0x00ff)
        add(cp)
    end
    for cp in _PUNCT_CPS
        add(cp)
    end
    add(_BOX_CP)
    for cp in literals
        add(cp)
    end
    return out
end

function _needs_page(cp::UInt32)::Bool
    cp <= UInt32(0x7e) && return false
    return Strata._eng_codepoint_to_code(cp) == UInt8('?')
end

function _same_glyph(a::GlyphMetric, b::GlyphMetric)::Bool
    return a.u0 == b.u0 && a.v0 == b.v0 && a.u1 == b.u1 && a.v1 == b.v1 &&
        a.px == b.px && a.py == b.py && a.pw == b.pw && a.ph == b.ph &&
        a.advance == b.advance
end

"""
    glyph_resident(atlas, cp) -> Bool

True when `cp` is in the static atlas or the dynamic cache, and is not a copy of `?`.
Does not page FreeType.
"""
function glyph_resident(atlas::SDFFontAtlas, cp::UInt32)::Bool
    if cp < UInt32(0x20) || cp == UInt32(0x7f)
        return true
    end
    slot = UInt8(FONT_REGULAR)
    if cp <= UInt32(0x7e)
        return atlas.loaded
    end
    ec = Strata._eng_codepoint_to_code(cp)
    if ec != UInt8('?')
        m = glyph_metric(atlas, ec, slot)
        return m.valid || m.advance != 0.0f0
    end
    didx = Strata._dyn_cache_lookup(atlas.cache, cp, slot)
    didx <= Int32(0) && return false
    return !_same_glyph(atlas.cache.metrics[didx], glyph_metric(atlas, UInt8('?'), slot))
end

function _glyph_set_missing!(atlas::SDFFontAtlas, cps::Vector{UInt32}, label::String)::Nothing
    missing = UInt32[]
    for cp in cps
        glyph_resident(atlas, cp) || push!(missing, cp)
    end
    isempty(missing) && return nothing
    io = IOBuffer()
    print(io, label)
    nshow = min(length(missing), 8)
    for i in 1:nshow
        print(io, " U+", string(missing[i]; base = 16, pad = 4))
    end
    length(missing) > nshow && print(io, " +", length(missing) - nshow)
    error(String(take!(io)))
end

"""
    check_literal_glyphs!(atlas, cps)

Throw when a codepoint in `cps` is not already in `atlas`.
"""
function check_literal_glyphs!(atlas::SDFFontAtlas, cps::Vector{UInt32})::Nothing
    return _glyph_set_missing!(atlas, cps, "literal glyph missing")
end

function _bake_charset!(atlas::SDFFontAtlas, cps::Vector{UInt32})::Nothing
    slots = (UInt8(FONT_REGULAR), UInt8(FONT_MONO), UInt8(FONT_BOLD))
    for cp in cps
        _needs_page(cp) || continue
        for slot in slots
            ensure_glyph!(atlas, cp, slot)
        end
    end
    return nothing
end

function _stamp_box!(atlas::SDFFontAtlas, slot::UInt8)::Nothing
    c = atlas.cache
    bw = Int32(28)
    bh = Int32(28)
    pad = Int32(3)
    ax = c.pen_x
    ay = c.pen_y
    rh = c.row_h
    if ax + bw + pad > atlas.width
        ax = Int32(2)
        ay = ay + rh + pad
        rh = Int32(0)
    end
    if ax < Int32(0) || ay < Int32(0) || ax + bw > atlas.width || ay + bh > atlas.height
        error("glass atlas box does not fit")
    end
    stride = Int(atlas.width)
    for y in Int32(0):(bh - Int32(1))
        row = Int(ay + y) * stride + Int(ax)
        for x in Int32(0):(bw - Int32(1))
            inside = x >= Int32(6) && x < bw - Int32(6) && y >= Int32(6) && y < bh - Int32(6)
            atlas.pixels[row + Int(x) + 1] = inside ? 0xff : 0x00
        end
    end
    inv_w = 1.0f0 / Float32(atlas.width)
    inv_h = 1.0f0 / Float32(atlas.height)
    m = GlyphMetric(
        Float32(ax) * inv_w, Float32(ay) * inv_h,
        Float32(ax + bw) * inv_w, Float32(ay + bh) * inv_h,
        ax, ay, bw, bh, 2.0f0, 22.0f0, 32.0f0, true, 0x00, 0x00, 0x00,
    )
    Strata._dyn_cache_insert!(c, _BOX_CP, slot, m) > Int32(0) || error("glass atlas box insert")
    c.pen_x = ax + bw + pad
    c.pen_y = ay
    c.row_h = max(rh, bh)
    return nothing
end

function _blank_metric()::GlyphMetric
    return GlyphMetric(
        0.0f0, 0.0f0, 0.0f0, 0.0f0, Int32(0), Int32(0), Int32(0), Int32(0),
        0.0f0, 0.0f0, 0.0f0, false, 0x00, 0x00, 0x00,
    )
end

# The font has no outline (soft hyphen is the usual case). A literal still fails
# the scan. Other charset codepoints get a zero-width gap that is not "?".
function _blank_absent!(atlas::SDFFontAtlas, cps::Vector{UInt32}, literals::Vector{UInt32})::Nothing
    lits = Set{UInt32}(literals)
    slots = (UInt8(FONT_REGULAR), UInt8(FONT_MONO), UInt8(FONT_BOLD))
    blank = _blank_metric()
    for cp in cps
        _needs_page(cp) || continue
        cp == _BOX_CP && continue
        cp in lits && continue
        for slot in slots
            didx = Strata._dyn_cache_lookup(atlas.cache, cp, slot)
            q = glyph_metric(atlas, UInt8('?'), slot)
            absent = didx <= Int32(0) || _same_glyph(atlas.cache.metrics[didx], q)
            absent || continue
            Strata._dyn_cache_insert!(atlas.cache, cp, slot, blank) > Int32(0) ||
                error("glass atlas gap insert")
        end
    end
    return nothing
end

function _ensure_real_box!(atlas::SDFFontAtlas)::Nothing
    slots = (UInt8(FONT_REGULAR), UInt8(FONT_MONO), UInt8(FONT_BOLD))
    for slot in slots
        didx = Strata._dyn_cache_lookup(atlas.cache, _BOX_CP, slot)
        q = glyph_metric(atlas, UInt8('?'), slot)
        if didx <= Int32(0) || _same_glyph(atlas.cache.metrics[didx], q)
            _stamp_box!(atlas, slot)
        end
    end
    return nothing
end

"""
    bake_glass_atlas(src_dir) -> SDFFontAtlas

Build-time charset v1 bake. FreeType runs here only. When Strata exports
`bake_atlas`, this function should call it and keep the literal-scan check.
"""
function bake_glass_atlas(src_dir::String)::SDFFontAtlas
    atlas = Strata._load_app_atlas(Strata.AppConfig(width = 1440, height = 900))
    atlas.loaded || error("glass atlas bake failed")
    lits = scan_src_literals(src_dir)
    need = charset_v1(lits)
    _bake_charset!(atlas, need)
    _ensure_real_box!(atlas)
    _blank_absent!(atlas, need, lits)
    _glyph_set_missing!(atlas, need, "atlas glyph missing")
    check_literal_glyphs!(atlas, lits)
    return atlas
end

"""
    page_box!(atlas, cp, slot) -> Int32

Copy the prebaked U+25A1 metric into the dynamic cache for `cp`. Returns 0 when
the box is absent, which the caller draws as `?`. Does not call FreeType and
does not allocate.
"""
function page_box!(atlas::SDFFontAtlas, cp::UInt32, slot::UInt8)::Int32
    hit = Strata._dyn_cache_lookup(atlas.cache, cp, slot)
    hit > Int32(0) && return hit
    box = Strata._dyn_cache_lookup(atlas.cache, _BOX_CP, slot)
    if box <= Int32(0)
        box = Strata._dyn_cache_lookup(atlas.cache, _BOX_CP, UInt8(FONT_REGULAR))
    end
    box <= Int32(0) && return Int32(0)
    m = @inbounds atlas.cache.metrics[box]
    _same_glyph(m, glyph_metric(atlas, UInt8('?'), slot)) && return Int32(0)
    return Strata._dyn_cache_insert!(atlas.cache, cp, slot, m)
end
