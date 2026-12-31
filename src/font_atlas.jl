# Pure Core SDF Font Atlas data structures and zero-allocation DrawList text helpers.
# Zero FreeType FFI, zero I/O, zero Framebuffer — safe to use across all Core modules.

"""
    GlyphMetric

Concrete `isbits` metric record for a single glyph in [`SDFFontAtlas`](@ref),
storing normalized atlas UV coordinates, pixel bounds, bearings, and advance width.
"""
struct GlyphMetric
    u0::Float32
    v0::Float32
    u1::Float32
    v1::Float32
    px::Int32
    py::Int32
    pw::Int32
    ph::Int32
    bearing_x::Float32
    bearing_y::Float32
    advance::Float32
    valid::Bool
    _p1::UInt8
    _p2::UInt8
    _p3::UInt8
end

function _empty_metric()::GlyphMetric
    GlyphMetric(0.0f0, 0.0f0, 0.0f0, 0.0f0, Int32(0), Int32(0), Int32(0), Int32(0),
                0.0f0, 0.0f0, 0.0f0, false, 0x00, 0x00, 0x00)
end

const GLYPH_SLOT_STRIDE   = 144
const GLYPH_TOTAL_METRICS = 432
const DYN_GLYPH_CAP       = 512
const DYN_HASH_CAP        = 1024
const DYN_HASH_MASK       = 1023

const R8_MAX_PX    = Int32(18)
const R8_ATLAS_W   = Int32(1024)
const R8_ATLAS_H   = Int32(512)
const R8_GLYPH_CAP = 2048
const R8_HASH_CAP  = 4096
const R8_HASH_MASK = 4095

mutable struct R8GlyphCache
    pixels::Vector{UInt8}
    width::Int32
    height::Int32
    keys::Vector{UInt64}
    vals::Vector{Int32}
    metrics::Vector{GlyphMetric}
    count::Int32
    pen_x::Int32
    pen_y::Int32
    row_h::Int32
    dirty_version::UInt32
    dirty_x::Int32
    dirty_y::Int32
    dirty_w::Int32
    dirty_h::Int32
end

function _empty_r8_cache()::R8GlyphCache
    ms = Vector{GlyphMetric}(undef, R8_GLYPH_CAP)
    @inbounds for i in 1:R8_GLYPH_CAP
        ms[i] = _empty_metric()
    end
    return R8GlyphCache(
        UInt8[], R8_ATLAS_W, R8_ATLAS_H,
        zeros(UInt64, R8_HASH_CAP), zeros(Int32, R8_HASH_CAP), ms,
        Int32(0), Int32(1), Int32(1), Int32(0),
        UInt32(0), Int32(0), Int32(0), Int32(0), Int32(0),
    )
end

"""
    GlyphKey

Concrete `isbits` key `(cp::UInt32, slot::UInt8)` for the dynamic UTF-8 SDF glyph cache.
"""
struct GlyphKey
    cp::UInt32
    slot::UInt8
    _p1::UInt8
    _p2::UInt8
    _p3::UInt8
end

"""
    DynamicGlyphCache

Fixed-capacity open-addressing glyph cache (`DYN_GLYPH_CAP = 512`) inside [`SDFFontAtlas`](@ref)
for on-demand non-ASCII UTF-8 SDF glyphs (`0 B/frame` on cache hit).

# Stable fields

None. Page glyphs with [`ensure_glyph!`](@ref).

# Do not read or construct positionally

The open-addressing table and the pen are atlas scratch. Do not build a `DynamicGlyphCache` by field position.
"""
mutable struct DynamicGlyphCache
    keys::Vector{UInt64}
    vals::Vector{Int32}
    metrics::Vector{GlyphMetric}
    count::Int32
    pen_x::Int32
    pen_y::Int32
    row_h::Int32
    dirty_version::UInt32
    dirty_x::Int32
    dirty_y::Int32
    dirty_w::Int32
    dirty_h::Int32
    face_paths::NTuple{3, String}
    fallback_path::String
    dyn_cps::Vector{UInt32}
    dyn_slots::Vector{UInt8}
    r8::R8GlyphCache
end

function _empty_dyn_cache()::DynamicGlyphCache
    ms = Vector{GlyphMetric}(undef, DYN_GLYPH_CAP)
    @inbounds for i in 1:DYN_GLYPH_CAP
        ms[i] = _empty_metric()
    end
    return DynamicGlyphCache(
        zeros(UInt64, DYN_HASH_CAP), zeros(Int32, DYN_HASH_CAP), ms,
        Int32(0), Int32(2), Int32(2), Int32(0),
        UInt32(0), Int32(0), Int32(0), Int32(0), Int32(0),
        ("", "", ""), "",
        zeros(UInt32, DYN_GLYPH_CAP), zeros(UInt8, DYN_GLYPH_CAP),
        _empty_r8_cache(),
    )
end

const ENG_UNICODE_CP = (
    UInt32(0x00b0), UInt32(0x00b1), UInt32(0x00b2), UInt32(0x00b3),
    UInt32(0x00b5), UInt32(0x00b7), UInt32(0x00d7), UInt32(0x00f7),
    UInt32(0x0394), UInt32(0x03a9), UInt32(0x03b1), UInt32(0x03b2),
    UInt32(0x03b3), UInt32(0x03b8), UInt32(0x03bb), UInt32(0x03bc),
    UInt32(0x03c0), UInt32(0x03c3), UInt32(0x03c6), UInt32(0x03c9),
    UInt32(0x2013), UInt32(0x2014), UInt32(0x2022), UInt32(0x2026),
    UInt32(0x2070), UInt32(0x00b9), UInt32(0x2074), UInt32(0x2075),
    UInt32(0x2076), UInt32(0x2077), UInt32(0x2078), UInt32(0x2079),
    UInt32(0x207b), UInt32(0x2190), UInt32(0x2191), UInt32(0x2192),
    UInt32(0x2193), UInt32(0x2194), UInt32(0x2212), UInt32(0x221e),
    UInt32(0x2248), UInt32(0x2260), UInt32(0x2264), UInt32(0x2265),
    UInt32(0x221a), UInt32(0x2713), UInt32(0x2715), UInt32(0x25cf),
)

"""
    SDFFontAtlas

Pure-Core signed-distance-field font atlas holding Regular, Mono, and Bold
[`GlyphMetric`](@ref) slots (ASCII + 48 curated engineering Unicode symbols) and the
8-bit SDF bitmap shared by CPU, Tiled CPU, and OpenGL 3.3 backends.
Construct via [`load_sdf_font`](@ref) or [`empty_sdf_atlas`](@ref).
"""
struct SDFFontAtlas
    pixels::Vector{UInt8}
    width::Int32
    height::Int32
    base_px::Float32
    spread_px::Float32
    ascent::Float32
    line_height::Float32
    metrics::Vector{GlyphMetric} # 3 slots (Regular, Mono, Bold) x 144 glyphs
    loaded::Bool
    mono_loaded::Bool
    bold_loaded::Bool
    cache::DynamicGlyphCache
end

function SDFFontAtlas(pixels::Vector{UInt8}, width::Int32, height::Int32,
                      base_px::Float32, spread_px::Float32, ascent::Float32,
                      line_height::Float32, metrics::Vector{GlyphMetric},
                      loaded::Bool, mono_loaded::Bool, bold_loaded::Bool)
    return SDFFontAtlas(pixels, width, height, base_px, spread_px, ascent, line_height,
                        metrics, loaded, mono_loaded, bold_loaded, _empty_dyn_cache())
end

"""
    empty_sdf_atlas() -> SDFFontAtlas

Create an unloaded placeholder [`SDFFontAtlas`](@ref) (`loaded == false`) that falls back
to the built-in 5×7 bitmap font. Useful for headless tests and doctests.
"""
function empty_sdf_atlas()::SDFFontAtlas
    ms = Vector{GlyphMetric}(undef, GLYPH_TOTAL_METRICS)
    @inbounds for i in 1:GLYPH_TOTAL_METRICS
        ms[i] = _empty_metric()
    end
    return SDFFontAtlas(UInt8[0x00], Int32(1), Int32(1), 40.0f0, 8.0f0, 32.0f0, 46.0f0, ms, false, false, false)
end

@inline function _eng_codepoint_to_code(cp::UInt32)::UInt8
    @inbounds for k in 1:48
        ENG_UNICODE_CP[k] == cp && return UInt8(0x80 + k - 1)
    end
    return UInt8('?')
end

@inline function _decode_utf8_cp(b0::UInt8, b1::UInt8, b2::UInt8, b3::UInt8, avail::Int)::Tuple{UInt32, Int}
    b0 < 0x80 && return (UInt32(b0), 1)
    if b0 >= 0xc2 && b0 <= 0xdf
        if avail >= 2 && (b1 & 0xc0) == 0x80
            cp = (UInt32(b0 & 0x1f) << 6) | UInt32(b1 & 0x3f)
            return (cp, 2)
        end
        return (UInt32('?'), 1)
    elseif b0 >= 0xe0 && b0 <= 0xef
        if avail >= 3 && (b1 & 0xc0) == 0x80 && (b2 & 0xc0) == 0x80
            cp = (UInt32(b0 & 0x0f) << 12) | (UInt32(b1 & 0x3f) << 6) | UInt32(b2 & 0x3f)
            if cp >= UInt32(0x800) && (cp < UInt32(0xd800) || cp > UInt32(0xdfff))
                return (cp, 3)
            end
        end
        return (UInt32('?'), 1)
    elseif b0 >= 0xf0 && b0 <= 0xf4
        if avail >= 4 && (b1 & 0xc0) == 0x80 && (b2 & 0xc0) == 0x80 && (b3 & 0xc0) == 0x80
            cp = (UInt32(b0 & 0x07) << 18) | (UInt32(b1 & 0x3f) << 12) | (UInt32(b2 & 0x3f) << 6) | UInt32(b3 & 0x3f)
            if cp >= UInt32(0x10000) && cp <= UInt32(0x10ffff)
                return (cp, 4)
            end
        end
        return (UInt32('?'), 1)
    end
    return (UInt32('?'), 1)
end

@inline function _decode_utf8_step(b0::UInt8, b1::UInt8, b2::UInt8, avail::Int)::Tuple{UInt8, Int}
    b0 < 0x80 && return (b0, 1)
    if (b0 & 0xf8) == 0xf0 && avail >= 4
        return (UInt8('?'), 4)
    end
    cp, step = _decode_utf8_cp(b0, b1, b2, 0x00, avail)
    cp < 0x80 && return (UInt8('?'), step)
    return (_eng_codepoint_to_code(cp), step)
end

@inline function _dyn_pack_key(cp::UInt32, slot::UInt8)::UInt64
    return (UInt64(1) << 40) | (UInt64(slot) << 32) | UInt64(cp)
end

@inline function _dyn_hash_idx(pk::UInt64)::Int
    h = (pk * UInt64(0x9e3779b97f4a7c15)) >> 54
    return Int(h & UInt64(DYN_HASH_MASK)) + 1
end

function _dyn_cache_lookup(c::DynamicGlyphCache, cp::UInt32, slot::UInt8)::Int32
    c.count == Int32(0) && return Int32(0)
    pk = _dyn_pack_key(cp, slot)
    idx = _dyn_hash_idx(pk)
    @inbounds for _ in 1:DYN_HASH_CAP
        k = c.keys[idx]
        k == UInt64(0) && return Int32(0)
        k == pk && return c.vals[idx]
        idx = (idx & DYN_HASH_MASK) + 1
    end
    return Int32(0)
end

function _dyn_cache_insert!(c::DynamicGlyphCache, cp::UInt32, slot::UInt8, m::GlyphMetric)::Int32
    didx = _dyn_cache_lookup(c, cp, slot)
    if didx > Int32(0)
        @inbounds c.metrics[didx] = m
        return didx
    end
    c.count >= Int32(DYN_GLYPH_CAP) && return Int32(0)
    c.count += Int32(1)
    didx = c.count
    @inbounds begin
        c.metrics[didx] = m
        c.dyn_cps[didx] = cp
        c.dyn_slots[didx] = slot
    end
    pk = _dyn_pack_key(cp, slot)
    idx = _dyn_hash_idx(pk)
    @inbounds for _ in 1:DYN_HASH_CAP
        if c.keys[idx] == UInt64(0)
            c.keys[idx] = pk
            c.vals[idx] = didx
            return didx
        end
        idx = (idx & DYN_HASH_MASK) + 1
    end
    return didx
end

@inline function _r8_target_px(phys_size_px::Float32)::Int32
    (!isfinite(phys_size_px) || phys_size_px < 1.0f0 || phys_size_px > Float32(R8_MAX_PX)) && return Int32(0)
    px = unsafe_trunc(Int32, floor(phys_size_px + 0.5f0))
    return clamp(px, Int32(1), R8_MAX_PX)
end

@inline function _r8_pack_key(code::UInt8, slot::UInt8, px::Int32)::UInt64
    return (UInt64(1) << 40) | (UInt64(px & Int32(0xff)) << 16) | (UInt64(slot) << 8) | UInt64(code)
end

@inline function _r8_hash_idx(pk::UInt64)::Int
    h = (pk * UInt64(0x9e3779b97f4a7c15)) >> 52
    return Int(h & UInt64(R8_HASH_MASK)) + 1
end

function _r8_cache_lookup(r8::R8GlyphCache, code::UInt8, slot::UInt8, px::Int32)::Int32
    r8.count == Int32(0) && return Int32(0)
    pk = _r8_pack_key(code, slot, px)
    idx = _r8_hash_idx(pk)
    @inbounds for _ in 1:R8_HASH_CAP
        k = r8.keys[idx]
        k == UInt64(0) && return Int32(0)
        k == pk && return r8.vals[idx]
        idx = (idx & R8_HASH_MASK) + 1
    end
    return Int32(0)
end

function _r8_cache_insert!(r8::R8GlyphCache, code::UInt8, slot::UInt8, px::Int32, m::GlyphMetric)::Int32
    ridx = _r8_cache_lookup(r8, code, slot, px)
    if ridx > Int32(0)
        @inbounds r8.metrics[ridx] = m
        return ridx
    end
    r8.count >= Int32(R8_GLYPH_CAP) && return Int32(0)
    r8.count += Int32(1)
    ridx = r8.count
    @inbounds r8.metrics[ridx] = m
    pk = _r8_pack_key(code, slot, px)
    idx = _r8_hash_idx(pk)
    @inbounds for _ in 1:R8_HASH_CAP
        if r8.keys[idx] == UInt64(0)
            r8.keys[idx] = pk
            r8.vals[idx] = ridx
            return ridx
        end
        idx = (idx & R8_HASH_MASK) + 1
    end
    return ridx
end

@inline function _r8_decode_code_slot(atlas::SDFFontAtlas, code::UInt8, slot::UInt8)::Tuple{UInt32, UInt8, Bool}
    if (slot & 0x80) != 0x00
        didx = ((Int(slot & 0x01) << 8) | Int(code)) + 1
        if didx >= 1 && didx <= Int(atlas.cache.count)
            return (@inbounds(atlas.cache.dyn_cps[didx]), @inbounds(atlas.cache.dyn_slots[didx]), true)
        end
        return (UInt32(0), UInt8(0), false)
    elseif code >= 0x20 && code <= 0x7f
        return (UInt32(code), slot & 0x03, true)
    elseif code >= 0x80 && code <= 0xaf
        return (@inbounds(ENG_UNICODE_CP[Int(code) - 0x80 + 1]), slot & 0x03, true)
    end
    return (UInt32(0), UInt8(0), false)
end

@inline function _r8_glyph_metric!(atlas::SDFFontAtlas, code::UInt8, slot::UInt8, px::Int32,
                                   allow_page::Bool = true)::GlyphMetric
    px <= Int32(0) && return _empty_metric()
    r8 = atlas.cache.r8
    idx = _r8_cache_lookup(r8, code, slot, px)
    idx > Int32(0) && return @inbounds r8.metrics[idx]
    if allow_page && _glyph_paging_enabled() && atlas.loaded && r8.count < Int32(R8_GLYPH_CAP) &&
       ncodeunits(atlas.cache.face_paths[1]) > 0
        idx = _page_r8_glyph!(atlas, code, slot, px)
        idx > Int32(0) && return @inbounds r8.metrics[idx]
    end
    return _empty_metric()
end

function _valid_cached_metric(m::GlyphMetric, exp_w::Int32, exp_h::Int32)::Bool
    (isfinite(m.u0) && isfinite(m.v0) && isfinite(m.u1) && isfinite(m.v1)) || return false
    (isfinite(m.bearing_x) && isfinite(m.bearing_y) && isfinite(m.advance)) || return false
    if m.valid
        (m.px >= Int32(0) && m.py >= Int32(0) && m.pw >= Int32(0) && m.ph >= Int32(0)) || return false
        (m.px <= exp_w - m.pw && m.py <= exp_h - m.ph) || return false
    end
    return true
end

"""
    AtlasMetadata

Font dimensions, metrics and Unicode glyphs produced by [`bake_atlas`](@ref).
Keep this metadata paired with the returned pixel vector. It contains no
font paths, native handles or mutable paging state.
"""
struct AtlasMetadata
    width::Int32
    height::Int32
    base_px::Float32
    spread_px::Float32
    ascent::Float32
    line_height::Float32
    mono_loaded::Bool
    bold_loaded::Bool
    metrics::Vector{GlyphMetric}
    extra::Vector{Tuple{GlyphKey, GlyphMetric}}
end

function _check_atlas_metadata(meta::AtlasMetadata, pixels::Vector{UInt8})
    (meta.width > 0 && meta.height > 0 &&
     Int64(meta.width) * meta.height == length(pixels)) ||
        throw(ArgumentError("atlas pixel count does not match its dimensions"))
    (isfinite(meta.ascent) && isfinite(meta.base_px) && meta.base_px > 0 &&
     isfinite(meta.spread_px) && meta.spread_px > 0 &&
     isfinite(meta.line_height) && meta.line_height > 0) ||
        throw(ArgumentError("invalid atlas font dimensions"))
    length(meta.metrics) == GLYPH_TOTAL_METRICS ||
        throw(ArgumentError("invalid atlas metric count"))
    length(meta.extra) <= DYN_GLYPH_CAP || throw(ArgumentError("too many extra glyphs"))
    for m in meta.metrics
        _valid_cached_metric(m, meta.width, meta.height) ||
            throw(ArgumentError("invalid atlas metric"))
    end
    return nothing
end

"""
    load_atlas(meta::AtlasMetadata, pixels::Vector{UInt8}) -> SDFFontAtlas

Reconstruct a baked atlas without font discovery, file access or FreeType.
The atlas shares `pixels` with the caller. Treat that buffer as read-only.
Missing characters use the question-mark glyph without paging.
"""
function load_atlas(meta::AtlasMetadata, pixels::Vector{UInt8})::SDFFontAtlas
    _check_atlas_metadata(meta, pixels)
    cache = _empty_dyn_cache()
    for (i, (key, metric)) in enumerate(meta.extra)
        (key.slot <= UInt8(FONT_BOLD) && isvalid(Char, key.cp) &&
         _valid_cached_metric(metric, meta.width, meta.height)) ||
            throw(ArgumentError("invalid extra atlas glyph"))
        _dyn_cache_insert!(cache, key.cp, key.slot, metric) == i ||
            throw(ArgumentError("duplicate atlas glyph"))
    end
    return SDFFontAtlas(pixels, meta.width, meta.height, meta.base_px, meta.spread_px,
                        meta.ascent, meta.line_height, copy(meta.metrics), true,
                        meta.mono_loaded, meta.bold_loaded, cache)
end

@inline function _encode_dyn_code(didx::Int32)::Tuple{UInt8, UInt8}
    z = Int(didx) - 1
    return (UInt8(z & 0xff), UInt8(0x80 | ((z >> 8) & 0x01)))
end

@inline function _resolve_font_slot(atlas::SDFFontAtlas, mono::Bool, bold::Bool)::UInt8
    (mono && atlas.mono_loaded) && return UInt8(FONT_MONO)
    (bold && atlas.bold_loaded) && return UInt8(FONT_BOLD)
    return UInt8(FONT_REGULAR)
end

"""
    glyph_metric(atlas::SDFFontAtlas, code::UInt8, slot::UInt8 = UInt8(FONT_REGULAR)) -> GlyphMetric
    glyph_metric(atlas::SDFFontAtlas, cp::UInt32, slot::UInt8 = UInt8(FONT_REGULAR)) -> GlyphMetric

Look up the [`GlyphMetric`](@ref) for `code` (or Unicode codepoint `cp`) in `slot` (`FONT_REGULAR`, `FONT_MONO`, `FONT_BOLD`),
falling back to Regular or dynamic cache if needed (`0 B` allocation on hit).
"""
@inline function glyph_metric(atlas::SDFFontAtlas, code::UInt8, slot::UInt8 = UInt8(FONT_REGULAR))::GlyphMetric
    if (slot & 0x80) != 0x00
        didx = ((Int(slot & 0x01) << 8) | Int(code)) + 1
        @inbounds return (didx >= 1 && didx <= DYN_GLYPH_CAP) ? atlas.cache.metrics[didx] : _empty_metric()
    end
    idx = (code >= 0x20 && code <= 0x7f) ? (Int(code) - 0x20 + 1) :
          (code >= 0x80 && code <= 0xaf) ? (Int(code) - 0x80 + 97) : 1
    off = (slot == UInt8(FONT_MONO) && atlas.mono_loaded) ? GLYPH_SLOT_STRIDE :
          (slot == UInt8(FONT_BOLD) && atlas.bold_loaded) ? (2 * GLYPH_SLOT_STRIDE) : 0
    m = @inbounds atlas.metrics[off + idx]
    if off > 0 && !m.valid
        m_reg = @inbounds atlas.metrics[idx]
        m_reg.valid && return m_reg
    end
    return m
end

# Static targets can override this hook at compile time to remove the native pager.
@inline _glyph_paging_enabled() = true

@inline function _resolve_glyph!(atlas::SDFFontAtlas, cp::UInt32, slot::UInt8)::Tuple{UInt8, UInt8, GlyphMetric}
    if cp < UInt32(0x20) || cp == UInt32(0x7f)
        return (UInt8(' '), slot, glyph_metric(atlas, UInt8(' '), slot))
    elseif cp <= UInt32(0x7e)
        c = UInt8(cp)
        return (c, slot, glyph_metric(atlas, c, slot))
    end
    ec = _eng_codepoint_to_code(cp)
    if ec != UInt8('?')
        return (ec, slot, glyph_metric(atlas, ec, slot))
    end
    didx = _dyn_cache_lookup(atlas.cache, cp, slot)
    if didx > Int32(0)
        dc, ds = _encode_dyn_code(didx)
        return (dc, ds, @inbounds(atlas.cache.metrics[didx]))
    end
    if _glyph_paging_enabled() && atlas.loaded && atlas.cache.count < Int32(DYN_GLYPH_CAP) && ncodeunits(atlas.cache.face_paths[1]) > 0
        didx = _page_dynamic_glyph!(atlas, cp, slot)
        if didx > Int32(0)
            dc, ds = _encode_dyn_code(didx)
            return (dc, ds, @inbounds(atlas.cache.metrics[didx]))
        end
    end
    return (UInt8('?'), slot, glyph_metric(atlas, UInt8('?'), slot))
end

"""
    ensure_glyph!(atlas::SDFFontAtlas, cp::UInt32, slot::UInt8 = UInt8(FONT_REGULAR)) -> GlyphMetric

Ensure Unicode codepoint `cp` is resident in `atlas` (paging via FreeType on first miss)
and return its [`GlyphMetric`](@ref) (`0 B` allocation on hit).
"""
@inline function ensure_glyph!(atlas::SDFFontAtlas, cp::UInt32, slot::UInt8 = UInt8(FONT_REGULAR))::GlyphMetric
    _, _, m = _resolve_glyph!(atlas, cp, slot)
    return m
end

@inline glyph_metric(atlas::SDFFontAtlas, cp::UInt32, slot::UInt8 = UInt8(FONT_REGULAR))::GlyphMetric =
    ensure_glyph!(atlas, cp, slot)

@inline function _step_utf8_glyph_str!(atlas::SDFFontAtlas, text::String, i::Int, hi::Int, slot::UInt8)
    @inbounds begin
        b0 = codeunit(text, i)
        avail = hi - i + 1
        b1 = avail >= 2 ? codeunit(text, i + 1) : 0x00
        b2 = avail >= 3 ? codeunit(text, i + 2) : 0x00
        b3 = avail >= 4 ? codeunit(text, i + 3) : 0x00
        cp, step = _decode_utf8_cp(b0, b1, b2, b3, avail)
        code, gslot, m = _resolve_glyph!(atlas, cp, slot)
        return (code, gslot, m, step)
    end
end

@inline function _step_utf8_glyph_bytes!(atlas::SDFFontAtlas, bytes::Vector{UInt8}, i::Int, hi::Int, slot::UInt8)
    @inbounds begin
        b0 = bytes[i]
        avail = hi - i + 1
        b1 = avail >= 2 ? bytes[i + 1] : 0x00
        b2 = avail >= 3 ? bytes[i + 2] : 0x00
        b3 = avail >= 4 ? bytes[i + 3] : 0x00
        cp, step = _decode_utf8_cp(b0, b1, b2, b3, avail)
        code, gslot, m = _resolve_glyph!(atlas, cp, slot)
        return (code, gslot, m, step)
    end
end

"""
    text_baseline_at_center(atlas, center_y, size_px; mono=false, bold=false)

Return a baseline that centers the capital height of the selected face on
`center_y`. The reference glyph is always H, so changing a value or adding
descenders does not move the label. Coordinates stay fractional. Round the
result once for a static row if desired, then use [`text_top_at_baseline`](@ref)
for every run on that row.

Use half the atlas ascent when H is unavailable. The bitmap fallback centers
its seven pixel rows at the same integer scale used for drawing.
"""
@inline function text_baseline_at_center(atlas::SDFFontAtlas, center_y::Float32, size_px::Float32;
                                         mono::Bool = false, bold::Bool = false)::Float32
    if !atlas.loaded
        return center_y + 3.5f0 * max(floor(size_px / 8f0 + 0.5f0), 1f0)
    end
    glyph = glyph_metric(atlas, UInt8('H'), _resolve_font_slot(atlas, mono, bold))
    # Symmetric SDF padding cancels when measuring the midpoint.
    offset = glyph.valid && glyph.ph > 0 ? glyph.bearing_y - 0.5f0 * glyph.ph : 0.5f0 * atlas.ascent
    return center_y + offset * (size_px / atlas.base_px)
end

"""
    text_top_at_baseline(atlas, baseline, size_px)

Return the top coordinate for [`draw_sdf_text!`](@ref) that aligns the run
to `baseline` in pixels. The bitmap fallback uses the bottom of its seven rows.
"""
@inline function text_top_at_baseline(atlas::SDFFontAtlas, baseline::Float32, size_px::Float32)::Float32
    ascent = atlas.loaded ? atlas.ascent * (size_px / atlas.base_px) :
                            7f0 * max(floor(size_px / 8f0 + 0.5f0), 1f0)
    return baseline - ascent
end

# Add tracking between decoded glyphs only. A negative gap cannot move the
# pen backwards past the start of the preceding glyph.
@inline function _tracked_advance(w::Float32, gap::Float32, more::Bool)::Float32
    return more ? max(0f0, w + gap) : w
end

@inline function _tracked_glyph(atlas::SDFFontAtlas, text::String, i::Int, n::Int,
                                slot::UInt8, scale::Float32)
    if atlas.loaded
        code, face, metric, step = _step_utf8_glyph_str!(atlas, text, i, n, slot)
        return code, face, metric.advance * scale, metric.valid, step
    end
    b = codeunit(text, i)
    code = b <= 0x7f ? b : UInt8('?')
    return code, slot, 6f0 * scale, code != 0x20, nextind(text, i) - i
end

@inline function _emit_tracked!(list::DrawList, loaded::Bool, x::Float32, y::Float32,
                                size_px::Float32, scale::Float32, code::UInt8,
                                face::UInt8, color::ColorRGBA)
    if loaded
        draw!(list, SDFGlyph(x, y, size_px, code, face), Fill(color))
    else
        draw!(list, Glyph(x, y, scale, code), Fill(color))
    end
end

# Specialize on Nothing for measurement. A finite budget reserves room for
# an ellipsis, including the gap after the last retained glyph.
function _tracked_run!(list::Union{Nothing,DrawList}, atlas::SDFFontAtlas, text::String,
                       size_px::Float32, slot::UInt8, gap::Float32, x::Float32, y::Float32,
                       color::ColorRGBA, budget::Float32,
                       i::Int = 1, n::Int = ncodeunits(text))::Float32
    scale = atlas.loaded ? size_px / atlas.base_px : max(floor(size_px / 8f0 + 0.5f0), 1f0)
    baseline = atlas.loaded ? y + atlas.ascent * scale : y
    pen = 0f0
    while i <= n
        code, face, width, valid, step = _tracked_glyph(atlas, text, i, n, slot, scale)
        more = i + step <= n || isfinite(budget)
        stop = pen + _tracked_advance(width, gap, more)
        stop > budget && break
        if list !== nothing && valid
            _emit_tracked!(list, atlas.loaded, x + pen, baseline, size_px, scale, code, face, color)
        end
        pen = stop
        i += step
    end
    return pen
end

function _tracked_ellipsis!(list::DrawList, atlas::SDFFontAtlas, text::String,
                            size_px::Float32, slot::UInt8, gap::Float32, x::Float32, y::Float32,
                            color::ColorRGBA, max_w::Float32)::Float32
    suffix = atlas.loaded && glyph_metric(atlas, UInt8(0x97), slot).valid ? "…" : "..."
    ew = _tracked_run!(nothing, atlas, suffix, size_px, slot, gap, 0f0, 0f0, color, Inf32)
    ew > max_w && return x
    w = _tracked_run!(list, atlas, text, size_px, slot, gap, x, y, color, max_w - ew)
    _tracked_run!(list, atlas, suffix, size_px, slot, gap, x + w, y, color, Inf32)
    return x + (w + ew)
end

"""Measure the run width in pixels. Optional `tracking` adds pixels between decoded glyphs. Negative spacing is limited to the preceding advance. Nonfinite spacing is ignored."""
function measure_text_width(atlas::SDFFontAtlas, text::String, size_px::Float32;
                            mono::Bool = false, bold::Bool = false, tracking::Float32 = 0f0)::Float32
    if isfinite(tracking) && tracking != 0f0
        slot = _resolve_font_slot(atlas, mono, bold)
        return _tracked_run!(nothing, atlas, text, size_px, slot, tracking, 0f0, 0f0, ColorRGBA(0x00000000), Inf32)
    end
    n = ncodeunits(text)
    if !atlas.loaded
        sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
        glyphs = 0
        @inbounds for i in 1:n
            b = codeunit(text, i)
            (b & 0xc0) != 0x80 && (glyphs += 1)
        end
        return Float32(glyphs) * 6.0f0 * sc
    end
    scale = size_px / atlas.base_px
    w = 0.0f0
    slot = _resolve_font_slot(atlas, mono, bold)
    off = (slot == UInt8(FONT_MONO)) ? GLYPH_SLOT_STRIDE :
          (slot == UInt8(FONT_BOLD)) ? (2 * GLYPH_SLOT_STRIDE) : 0
    metrics = atlas.metrics
    i = 1
    @inbounds while i <= n
        b0 = codeunit(text, i)
        if b0 >= 0x20 && b0 <= 0x7e
            idx = Int(b0) - 31
            m = metrics[off + idx]
            if off > 0 && !m.valid
                m_reg = metrics[idx]
                m_reg.valid && (m = m_reg)
            end
            w += m.advance * scale
            i += 1
        else
            _, _, m, step = _step_utf8_glyph_str!(atlas, text, i, n, slot)
            w += m.advance * scale
            i += step
        end
    end
    return w
end

"""Measure UTF-8 byte slice width in pixels at `size_px` with 0 heap allocations."""
function measure_bytes_width(atlas::SDFFontAtlas, bytes::Vector{UInt8}, n::Int32, size_px::Float32;
                             mono::Bool = false, bold::Bool = false)::Float32
    cnt = min(Int(n), length(bytes))
    cnt <= 0 && return 0.0f0
    if !atlas.loaded
        sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
        glyphs = 0
        @inbounds for i in 1:cnt
            b = bytes[i]
            if (b & 0xc0) != 0x80
                glyphs += 1
            end
        end
        return Float32(glyphs) * 6.0f0 * sc
    end
    scale = size_px / atlas.base_px
    w = 0.0f0
    slot = _resolve_font_slot(atlas, mono, bold)
    off = (slot == UInt8(FONT_MONO)) ? GLYPH_SLOT_STRIDE :
          (slot == UInt8(FONT_BOLD)) ? (2 * GLYPH_SLOT_STRIDE) : 0
    metrics = atlas.metrics
    i = 1
    @inbounds while i <= cnt
        b0 = bytes[i]
        if b0 >= 0x20 && b0 <= 0x7e
            idx = Int(b0) - 31
            m = metrics[off + idx]
            if off > 0 && !m.valid
                m_reg = metrics[idx]
                m_reg.valid && (m = m_reg)
            end
            w += m.advance * scale
            i += 1
        else
            _, _, m, step = _step_utf8_glyph_bytes!(atlas, bytes, i, cnt, slot)
            w += m.advance * scale
            i += step
        end
    end
    return w
end

"""Draw UTF-8 byte slice into DrawList with 0 heap allocations (5x7 bitmap fallback if atlas unloaded)."""
function draw_sdf_bytes!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                         bytes::Vector{UInt8}, n::Int32, size_px::Float32, color::ColorRGBA;
                         mono::Bool = false, bold::Bool = false)::Float32
    cnt = min(Int(n), length(bytes))
    cnt <= 0 && return x
    if !atlas.loaded
        sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
        adv = 6.0f0 * sc
        cx = x
        st = Fill(color)
        @inbounds for i in 1:cnt
            b = bytes[i]
            (b & 0xc0) == 0x80 && continue
            code = b <= 0x7f ? b : UInt8('?')
            if code != 0x20
                draw!(list, Glyph(cx, y, sc, code), st)
            end
            cx += adv
        end
        return cx
    end
    scale = size_px / atlas.base_px
    baseline_y = y + atlas.ascent * scale
    cx = x
    style = Fill(color)
    slot = _resolve_font_slot(atlas, mono, bold)
    i = 1
    @inbounds while i <= cnt
        code, gslot, m, step = _step_utf8_glyph_bytes!(atlas, bytes, i, cnt, slot)
        if m.valid
            draw!(list, SDFGlyph(cx, baseline_y, size_px, code, gslot), style)
        end
        cx += m.advance * scale
        i += step
    end
    return cx
end

"""Measure UTF-8 byte subrange `i0..i1` width in pixels with 0 heap allocations."""
function measure_bytes_range_width(atlas::SDFFontAtlas, bytes::Vector{UInt8}, i0::Int, i1::Int, size_px::Float32;
                                   mono::Bool = false, bold::Bool = false)::Float32
    lo = max(i0, 1)
    hi = min(i1, length(bytes))
    lo > hi && return 0.0f0
    if !atlas.loaded
        sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
        glyphs = 0
        @inbounds for i in lo:hi
            (bytes[i] & 0xc0) != 0x80 && (glyphs += 1)
        end
        return Float32(glyphs) * 6.0f0 * sc
    end
    scale = size_px / atlas.base_px
    w = 0.0f0
    slot = _resolve_font_slot(atlas, mono, bold)
    i = lo
    @inbounds while i <= hi
        _, _, m, step = _step_utf8_glyph_bytes!(atlas, bytes, i, hi, slot)
        w += m.advance * scale
        i += step
    end
    return w
end

"""Draw UTF-8 byte subrange `i0..i1` into DrawList with 0 heap allocations."""
function draw_sdf_bytes_range!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                               bytes::Vector{UInt8}, i0::Int, i1::Int, size_px::Float32, color::ColorRGBA;
                               mono::Bool = false, bold::Bool = false)::Float32
    lo = max(i0, 1)
    hi = min(i1, length(bytes))
    lo > hi && return x
    if !atlas.loaded
        sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
        adv = 6.0f0 * sc
        cx = x
        st = Fill(color)
        @inbounds for i in lo:hi
            b = bytes[i]
            (b & 0xc0) == 0x80 && continue
            code = b <= 0x7f ? b : UInt8('?')
            code != 0x20 && draw!(list, Glyph(cx, y, sc, code), st)
            cx += adv
        end
        return cx
    end
    scale = size_px / atlas.base_px
    baseline_y = y + atlas.ascent * scale
    cx = x
    style = Fill(color)
    slot = _resolve_font_slot(atlas, mono, bold)
    i = lo
    @inbounds while i <= hi
        code, gslot, m, step = _step_utf8_glyph_bytes!(atlas, bytes, i, hi, slot)
        m.valid && draw!(list, SDFGlyph(cx, baseline_y, size_px, code, gslot), style)
        cx += m.advance * scale
        i += step
    end
    return cx
end

"""Measure UTF-8 `text[i0:i1]` pixel width without allocating (`0 B`)."""
function measure_text_range_width(atlas::SDFFontAtlas, text::String, i0::Int, i1::Int,
                                  size_px::Float32; mono::Bool = false, bold::Bool = false)::Float32
    lo = max(i0, 1)
    hi = min(i1, ncodeunits(text))
    lo > hi && return 0.0f0
    if !atlas.loaded
        sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
        glyphs = 0
        @inbounds for i in lo:hi
            (codeunit(text, i) & 0xc0) != 0x80 && (glyphs += 1)
        end
        return Float32(glyphs) * 6.0f0 * sc
    end
    scale = size_px / atlas.base_px
    w = 0.0f0
    slot = _resolve_font_slot(atlas, mono, bold)
    i = lo
    @inbounds while i <= hi
        _, _, m, step = _step_utf8_glyph_str!(atlas, text, i, hi, slot)
        w += m.advance * scale
        i += step
    end
    return w
end

"""Draw UTF-8 `text[i0:i1]` into `list` without allocating (`0 B`)."""
function draw_sdf_text_range!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                              text::String, i0::Int, i1::Int, size_px::Float32, color::ColorRGBA;
                              mono::Bool = false, bold::Bool = false)::Float32
    lo = max(i0, 1)
    hi = min(i1, ncodeunits(text))
    lo > hi && return x
    if !atlas.loaded
        sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
        adv = 6.0f0 * sc
        cx = x
        st = Fill(color)
        @inbounds for i in lo:hi
            b = codeunit(text, i)
            (b & 0xc0) == 0x80 && continue
            code = b <= 0x7f ? b : UInt8('?')
            code != 0x20 && draw!(list, Glyph(cx, y, sc, code), st)
            cx += adv
        end
        return cx
    end
    scale = size_px / atlas.base_px
    baseline_y = y + atlas.ascent * scale
    cx = x
    style = Fill(color)
    slot = _resolve_font_slot(atlas, mono, bold)
    i = lo
    @inbounds while i <= hi
        code, gslot, m, step = _step_utf8_glyph_str!(atlas, text, i, hi, slot)
        m.valid && draw!(list, SDFGlyph(cx, baseline_y, size_px, code, gslot), style)
        cx += m.advance * scale
        i += step
    end
    return cx
end

@inline function draw!(list::DrawList, g::SDFGlyph, s::Fill)::Nothing
    push_cmd!(list, DrawCommand(
        g.x, g.y, 0.0f0, 0.0f0, 0.0f0, 0.0f0, g.size_px,
        s.color, CMD_SDF_GLYPH, g.code, g.slot, 0x00
    ))
    return nothing
end

"""Draw UTF-8 `text` with zero-alloc `…` ellipsis truncation if wider than `max_w`. Use the same `tracking` as in [`measure_text_width`](@ref) (`0 B` allocation)."""
function draw_sdf_text_ellipsis!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                                 text::String, size_px::Float32, color::ColorRGBA, max_w::Float32;
                                 mono::Bool = false, bold::Bool = false, tracking::Float32 = 0f0)::Float32
    max_w <= 0.0f0 && return x
    tw = measure_text_width(atlas, text, size_px; mono = mono, bold = bold, tracking = tracking)
    tw <= max_w && return draw_sdf_text!(list, atlas, x, y, text, size_px, color; mono = mono, bold = bold, tracking = tracking)
    if isfinite(tracking) && tracking != 0f0
        slot = _resolve_font_slot(atlas, mono, bold)
        return _tracked_ellipsis!(list, atlas, text, size_px, slot, tracking, x, y, color, max_w)
    end
    if !atlas.loaded
        sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
        adv = 6.0f0 * sc
        ew = 3.0f0 * adv
        cx = x
        n = ncodeunits(text)
        i = 1
        @inbounds while i <= n
            b0 = codeunit(text, i)
            _, step = _decode_utf8_step(b0, 0x00, 0x00, n - i + 1)
            (cx - x) + adv > max_w - ew && break
            code = b0 <= 0x7f ? b0 : UInt8('?')
            code != 0x20 && draw!(list, Glyph(cx, y, sc, code), Fill(color))
            cx += adv
            i += step
        end
        return draw_text!(list, cx, y, "...", sc, color)
    end
    scale = size_px / atlas.base_px
    baseline_y = y + atlas.ascent * scale
    slot = _resolve_font_slot(atlas, mono, bold)
    ell_code = UInt8(0x97) # U+2026 HORIZONTAL ELLIPSIS in ENG_UNICODE_CP[24]
    em = glyph_metric(atlas, ell_code, slot)
    ew = em.valid ? (em.advance * scale) : (3.0f0 * glyph_metric(atlas, UInt8('.'), slot).advance * scale)
    cx = x
    style = Fill(color)
    n = ncodeunits(text)
    i = 1
    @inbounds while i <= n
        code, gslot, m, step = _step_utf8_glyph_str!(atlas, text, i, n, slot)
        adv = m.advance * scale
        (cx - x) + adv > max_w - ew && break
        m.valid && draw!(list, SDFGlyph(cx, baseline_y, size_px, code, gslot), style)
        cx += adv
        i += step
    end
    if em.valid
        draw!(list, SDFGlyph(cx, baseline_y, size_px, ell_code, slot), style)
        return cx + ew
    end
    return draw_sdf_text!(list, atlas, cx, y, "...", size_px, color; mono = mono, bold = bold)
end

"""Draw TrueType SDF text into DrawList (falls back to 5x7 bitmap if atlas not loaded). Pass `tracking` in pixels to match [`measure_text_width`](@ref). 0 allocs."""
function draw_sdf_text!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                        text::String, size_px::Float32, color::ColorRGBA;
                        mono::Bool = false, bold::Bool = false, tracking::Float32 = 0f0)::Float32
    if isfinite(tracking) && tracking != 0f0
        slot = _resolve_font_slot(atlas, mono, bold)
        return x + _tracked_run!(list, atlas, text, size_px, slot, tracking, x, y, color, Inf32)
    end
    if !atlas.loaded
        sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
        return draw_text!(list, x, y, text, sc, color)
    end
    scale = size_px / atlas.base_px
    baseline_y = y + atlas.ascent * scale
    cx = x
    style = Fill(color)
    n = ncodeunits(text)
    slot = _resolve_font_slot(atlas, mono, bold)
    off = (slot == UInt8(FONT_MONO)) ? GLYPH_SLOT_STRIDE :
          (slot == UInt8(FONT_BOLD)) ? (2 * GLYPH_SLOT_STRIDE) : 0
    metrics = atlas.metrics
    i = 1
    @inbounds while i <= n
        b0 = codeunit(text, i)
        if b0 >= 0x20 && b0 <= 0x7e
            idx = Int(b0) - 31
            m = metrics[off + idx]
            if off > 0 && !m.valid
                m_reg = metrics[idx]
                m_reg.valid && (m = m_reg)
            end
            if m.valid
                draw!(list, SDFGlyph(cx, baseline_y, size_px, b0, slot), style)
            end
            cx += m.advance * scale
            i += 1
        else
            code, gslot, m, step = _step_utf8_glyph_str!(atlas, text, i, n, slot)
            if m.valid
                draw!(list, SDFGlyph(cx, baseline_y, size_px, code, gslot), style)
            end
            cx += m.advance * scale
            i += step
        end
    end
    return cx
end

"""Draw a signed Int32 using TrueType SDF glyphs with 0 heap allocations."""
function draw_sdf_int!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                       val::Int32, size_px::Float32, color::ColorRGBA)::Float32
    if !atlas.loaded
        sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
        return draw_int!(list, x, y, val, sc, color)
    end
    scale = size_px / atlas.base_px
    baseline_y = y + atlas.ascent * scale
    cx = x
    style = Fill(color)
    v = Int64(val)
    if v < 0
        m = glyph_metric(atlas, UInt8('-'))
        m.valid && draw!(list, SDFGlyph(cx, baseline_y, size_px, UInt8('-')), style)
        cx += m.advance * scale
        v = -v
    end
    if v == 0
        m = glyph_metric(atlas, UInt8('0'))
        m.valid && draw!(list, SDFGlyph(cx, baseline_y, size_px, UInt8('0')), style)
        return cx + m.advance * scale
    end
    div10 = Int64(1)
    while div10 * 10 <= v
        div10 *= 10
    end
    while div10 > 0
        ch = UInt8('0') + UInt8(div(v, div10))
        m = glyph_metric(atlas, ch)
        m.valid && draw!(list, SDFGlyph(cx, baseline_y, size_px, ch), style)
        cx += m.advance * scale
        v = rem(v, div10)
        div10 = div(div10, 10)
    end
    return cx
end

"""Draw a Float32 rounded to 2 decimals using TrueType SDF glyphs with 0 heap allocations."""
function draw_sdf_fixed2!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                          val::Float32, size_px::Float32, color::ColorRGBA)::Float32
    if !isfinite(val)
        return draw_sdf_text!(list, atlas, x, y, _nonfinite_label(val), size_px, color)
    end
    if abs(val) >= _FIXED2_MAX_ABS
        return draw_sdf_sci!(list, atlas, x, y, Float64(val), size_px, color)
    end
    if !atlas.loaded
        sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
        return draw_fixed2!(list, x, y, val, sc, color)
    end
    scale = size_px / atlas.base_px
    baseline_y = y + atlas.ascent * scale
    cx = x
    style = Fill(color)
    v = val
    if v < 0.0f0
        m = glyph_metric(atlas, UInt8('-'))
        m.valid && draw!(list, SDFGlyph(cx, baseline_y, size_px, UInt8('-')), style)
        cx += m.advance * scale
        v = -v
    end
    hundredths = unsafe_trunc(Int32, floor(v * 100.0f0 + 0.5f0))
    whole = div(hundredths, Int32(100))
    frac = rem(hundredths, Int32(100))
    cx = draw_sdf_int!(list, atlas, cx, y, whole, size_px, color)
    mdot = glyph_metric(atlas, UInt8('.'))
    mdot.valid && draw!(list, SDFGlyph(cx, baseline_y, size_px, UInt8('.')), style)
    cx += mdot.advance * scale
    c1 = UInt8('0') + UInt8(div(frac, Int32(10)))
    m1 = glyph_metric(atlas, c1)
    m1.valid && draw!(list, SDFGlyph(cx, baseline_y, size_px, c1), style)
    cx += m1.advance * scale
    c2 = UInt8('0') + UInt8(rem(frac, Int32(10)))
    m2 = glyph_metric(atlas, c2)
    m2.valid && draw!(list, SDFGlyph(cx, baseline_y, size_px, c2), style)
    return cx + m2.advance * scale
end

@inline function _emit_sdf_byte!(list::DrawList, atlas::SDFFontAtlas, cx::Float32, y::Float32,
                                 baseline_y::Float32, size_px::Float32, sc::Float32,
                                 b::UInt8, color::ColorRGBA)::Float32
    if !atlas.loaded
        draw!(list, Glyph(cx, y, sc, b), Fill(color))
        return cx + 6.0f0 * sc
    end
    m = glyph_metric(atlas, b)
    m.valid && draw!(list, SDFGlyph(cx, baseline_y, size_px, b), Fill(color))
    scale = size_px / atlas.base_px
    return cx + m.advance * scale
end

"""Draw a Float64 in scientific notation (`d.dde+dd`) using SDF or bitmap glyphs with 0 heap allocations."""
function draw_sdf_sci!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                       val::Float64, size_px::Float32, color::ColorRGBA)::Float32
    !isfinite(val) && return draw_sdf_text!(list, atlas, x, y, "-", size_px, color)
    val == 0.0 && return draw_sdf_text!(list, atlas, x, y, "0", size_px, color)
    sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
    by = atlas.loaded ? (y + atlas.ascent * (size_px / atlas.base_px)) : y
    cx = x
    v = val
    if v < 0.0
        cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('-'), color)
        v = -v
    end
    e = floor(Int, log10(v))
    mant = v / (10.0 ^ e)
    m_scaled = round(Int, mant * 100.0)
    if m_scaled >= 1000
        m_scaled = div(m_scaled, 10)
        e += 1
    end
    d0 = div(m_scaled, 100)
    d1 = div(rem(m_scaled, 100), 10)
    d2 = rem(m_scaled, 10)
    cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('0') + UInt8(d0), color)
    cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('.'), color)
    cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('0') + UInt8(d1), color)
    cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('0') + UInt8(d2), color)
    cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('e'), color)
    cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, e >= 0 ? UInt8('+') : UInt8('-'), color)
    ea = abs(e)
    if ea >= 100
        cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('0') + UInt8(div(ea, 100)), color)
        cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('0') + UInt8(div(rem(ea, 100), 10)), color)
        cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('0') + UInt8(rem(ea, 10)), color)
    elseif ea >= 10
        cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('0') + UInt8(div(ea, 10)), color)
        cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('0') + UInt8(rem(ea, 10)), color)
    else
        cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('0'), color)
        cx = _emit_sdf_byte!(list, atlas, cx, y, by, size_px, sc, UInt8('0') + UInt8(ea), color)
    end
    return cx
end

"""Draw `10^exp_val` using SDF glyphs with 0 heap allocations."""
function draw_sdf_log10_tick!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                              exp_val::Int32, size_px::Float32, color::ColorRGBA)::Float32
    cx = draw_sdf_int!(list, atlas, x, y, Int32(10), size_px, color)
    cx = draw_sdf_int!(list, atlas, cx + 1.0f0, y - size_px * 0.28f0, exp_val, size_px * 0.72f0, color)
    return cx
end

@inline function _glyph_advance(atlas::SDFFontAtlas, code::UInt8, size_px::Float32)::Float32
    if !atlas.loaded
        sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
        return 6.0f0 * sc
    end
    return glyph_metric(atlas, code).advance * (size_px / atlas.base_px)
end

"""Measure width in pixels of `draw_sdf_int!` output at `size_px` (`0 B` allocation)."""
function measure_int_width(atlas::SDFFontAtlas, val::Int32, size_px::Float32)::Float32
    w = 0.0f0
    v = Int64(val)
    if v < 0
        w += _glyph_advance(atlas, UInt8('-'), size_px)
        v = -v
    end
    if v == 0
        return w + _glyph_advance(atlas, UInt8('0'), size_px)
    end
    div10 = Int64(1)
    while div10 * 10 <= v
        div10 *= 10
    end
    while div10 > 0
        ch = UInt8('0') + UInt8(div(v, div10))
        w += _glyph_advance(atlas, ch, size_px)
        v = rem(v, div10)
        div10 = div(div10, 10)
    end
    return w
end

"""Measure width in pixels of `draw_sdf_fixed2!` output at `size_px` (`0 B` allocation)."""
function measure_fixed2_width(atlas::SDFFontAtlas, val::Float32, size_px::Float32)::Float32
    if !isfinite(val)
        return measure_text_width(atlas, _nonfinite_label(val), size_px)
    end
    if abs(val) >= _FIXED2_MAX_ABS
        return measure_sci_width(atlas, Float64(val), size_px)
    end
    w = 0.0f0
    v = val
    if v < 0.0f0
        w += _glyph_advance(atlas, UInt8('-'), size_px)
        v = -v
    end
    hundredths = unsafe_trunc(Int32, floor(v * 100.0f0 + 0.5f0))
    whole = div(hundredths, Int32(100))
    frac = rem(hundredths, Int32(100))
    w += measure_int_width(atlas, whole, size_px)
    w += _glyph_advance(atlas, UInt8('.'), size_px)
    w += _glyph_advance(atlas, UInt8('0') + UInt8(div(frac, Int32(10))), size_px)
    w += _glyph_advance(atlas, UInt8('0') + UInt8(rem(frac, Int32(10))), size_px)
    return w
end

"""Measure width in pixels of `draw_sdf_sci!` output at `size_px` (`0 B` allocation)."""
function measure_sci_width(atlas::SDFFontAtlas, val::Float64, size_px::Float32)::Float32
    !isfinite(val) && return _glyph_advance(atlas, UInt8('-'), size_px)
    val == 0.0 && return _glyph_advance(atlas, UInt8('0'), size_px)
    w = 0.0f0
    v = val
    if v < 0.0
        w += _glyph_advance(atlas, UInt8('-'), size_px)
        v = -v
    end
    e = floor(Int, log10(v))
    mant = v / (10.0 ^ e)
    m_scaled = round(Int, mant * 100.0)
    if m_scaled >= 1000
        m_scaled = div(m_scaled, 10)
        e += 1
    end
    d0 = div(m_scaled, 100)
    d1 = div(rem(m_scaled, 100), 10)
    d2 = rem(m_scaled, 10)
    w += _glyph_advance(atlas, UInt8('0') + UInt8(d0), size_px)
    w += _glyph_advance(atlas, UInt8('.'), size_px)
    w += _glyph_advance(atlas, UInt8('0') + UInt8(d1), size_px)
    w += _glyph_advance(atlas, UInt8('0') + UInt8(d2), size_px)
    w += _glyph_advance(atlas, UInt8('e'), size_px)
    w += _glyph_advance(atlas, e >= 0 ? UInt8('+') : UInt8('-'), size_px)
    ea = abs(e)
    if ea >= 100
        w += _glyph_advance(atlas, UInt8('0') + UInt8(div(ea, 100)), size_px)
        w += _glyph_advance(atlas, UInt8('0') + UInt8(div(rem(ea, 100), 10)), size_px)
        w += _glyph_advance(atlas, UInt8('0') + UInt8(rem(ea, 10)), size_px)
    elseif ea >= 10
        w += _glyph_advance(atlas, UInt8('0') + UInt8(div(ea, 10)), size_px)
        w += _glyph_advance(atlas, UInt8('0') + UInt8(rem(ea, 10)), size_px)
    else
        w += _glyph_advance(atlas, UInt8('0'), size_px)
        w += _glyph_advance(atlas, UInt8('0') + UInt8(ea), size_px)
    end
    return w
end

"""Measure width in pixels of `draw_sdf_log10_tick!` output at `size_px` (`0 B` allocation)."""
@inline function measure_log10_tick_width(atlas::SDFFontAtlas, exp_val::Int32, size_px::Float32)::Float32
    return measure_int_width(atlas, Int32(10), size_px) + 1.0f0 + measure_int_width(atlas, exp_val, size_px * 0.72f0)
end

"""Draw `0x` + 16 lowercase hex digits for `val::UInt64` with 0 heap allocations."""
function draw_sdf_hex64!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                         val::UInt64, size_px::Float32, color::ColorRGBA; mono::Bool = true)::Float32
    sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
    by = atlas.loaded ? (y + atlas.ascent * (size_px / atlas.base_px)) : y
    slot = _resolve_font_slot(atlas, mono, false)
    scale = atlas.loaded ? (size_px / atlas.base_px) : 1.0f0
    cx = x
    for hdr_b in (UInt8('0'), UInt8('x'))
        if !atlas.loaded
            draw!(list, Glyph(cx, y, sc, hdr_b), Fill(color))
            cx += 6.0f0 * sc
        else
            m = glyph_metric(atlas, hdr_b, slot)
            m.valid && draw!(list, SDFGlyph(cx, by, size_px, hdr_b, slot), Fill(color))
            cx += m.advance * scale
        end
    end
    for shift in 60:-4:0
        nib = UInt8((val >> shift) & UInt64(0x0f))
        b = nib < UInt8(10) ? (UInt8('0') + nib) : (UInt8('a') + nib - UInt8(10))
        if !atlas.loaded
            draw!(list, Glyph(cx, y, sc, b), Fill(color))
            cx += 6.0f0 * sc
        else
            m = glyph_metric(atlas, b, slot)
            m.valid && draw!(list, SDFGlyph(cx, by, size_px, b, slot), Fill(color))
            cx += m.advance * scale
        end
    end
    return cx
end
