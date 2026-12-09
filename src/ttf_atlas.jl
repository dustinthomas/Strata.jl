# FreeType 2 TrueType Signed-Distance-Field (SDF) Font Atlas.
# Direct ccall to FreeType2_jll.libfreetype (overridable via Preferences.jl).
# Shared by BOTH the CPU software rasterizer and the OpenGL 3.3 GPU backend.

const FT_LOAD_DEFAULT       = Int32(0)
const FT_LOAD_NO_BITMAP     = Int32(8)
const FT_PIXEL_MODE_GRAY    = UInt8(2)
const FT_RENDER_MODE_NORMAL = UInt32(0)
const FT_RENDER_MODE_SDF    = UInt32(5)

# FreeType 2 struct offsets: LP64 (Linux/macOS 64-bit, Clong=8) vs LLP64 (Windows 64-bit, Clong=4)
const _FT_LLP64                   = Sys.iswindows() && Sys.WORD_SIZE == 64 && sizeof(Clong) == 4
const FT_FACE_GLYPH_OFFSET        = _FT_LLP64 ? 120 : 152
const FT_GLYPH_ADVANCE_X_OFFSET   = _FT_LLP64 ? 88  : 128
const FT_GLYPH_BITMAP_OFFSET      = _FT_LLP64 ? 104 : 152
const FT_BITMAP_ROWS_OFFSET       = 0
const FT_BITMAP_WIDTH_OFFSET      = 4
const FT_BITMAP_PITCH_OFFSET      = 8
const FT_BITMAP_BUFFER_OFFSET     = 16
# pixel_mode sits at 26 on both LP64 and LLP64 (pointer-sized buffer field is 8 bytes on either 64-bit ABI)
const FT_BITMAP_PIXEL_MODE_OFFSET = 26
const FT_GLYPH_BITMAP_LEFT_OFFSET = _FT_LLP64 ? 144 : 192
const FT_GLYPH_BITMAP_TOP_OFFSET  = _FT_LLP64 ? 148 : 196

@inline function _ft_init(lib_ref::Ref{Ptr{Cvoid}})::Cint
    return ccall((:FT_Init_FreeType, FreeType2_jll.libfreetype), Cint, (Ref{Ptr{Cvoid}},), lib_ref)
end

@inline function _ft_done(ft_lib::Ptr{Cvoid})::Cint
    return ccall((:FT_Done_FreeType, FreeType2_jll.libfreetype), Cint, (Ptr{Cvoid},), ft_lib)
end

@inline function _ft_library_version(ft_lib::Ptr{Cvoid})::Tuple{Cint, Cint, Cint}
    maj = Ref{Cint}(Cint(0))
    mnr = Ref{Cint}(Cint(0))
    pat = Ref{Cint}(Cint(0))
    ccall((:FT_Library_Version, FreeType2_jll.libfreetype), Cvoid, (Ptr{Cvoid}, Ref{Cint}, Ref{Cint}, Ref{Cint}), ft_lib, maj, mnr, pat)
    return (maj[], mnr[], pat[])
end

function _ft_loaded_lib_path()::String
    return FreeType2_jll.libfreetype
end

function _ft_validate_version(major::Cint, minor::Cint, patch::Cint, lib_path::String)::Nothing
    if major != Cint(2)
        error("Unsupported FreeType version " * string(Int(major)) * "." * string(Int(minor)) * "." * string(Int(patch)) *
              " (loaded from " * lib_path * "): Strata requires FreeType 2.x. " *
              "Override FreeType2_jll via Preferences.jl (`set_preferences!(\"LocalPreferences.toml\", \"FreeType2_jll\", \"libfreetype_path\" => \"/path/to/libfreetype\")`) to point to a FreeType 2.x library.")
    end
    return nothing
end

function _ft_check_library_version(ft_lib::Ptr{Cvoid},
                                   version_fn::F = _ft_library_version,
                                   lib_path::String = _ft_loaded_lib_path())::Tuple{Cint, Cint, Cint} where {F}
    major, minor, patch = version_fn(ft_lib)
    _ft_validate_version(major, minor, patch, lib_path)
    return (major, minor, patch)
end

@inline function _ft_new_face(ft_lib::Ptr{Cvoid}, path::String, face_ref::Ref{Ptr{Cvoid}})::Cint
    return ccall((:FT_New_Face, FreeType2_jll.libfreetype), Cint, (Ptr{Cvoid}, Cstring, Clong, Ref{Ptr{Cvoid}}), ft_lib, path, Clong(0), face_ref)
end

@inline function _ft_done_face(face::Ptr{Cvoid})::Cint
    return ccall((:FT_Done_Face, FreeType2_jll.libfreetype), Cint, (Ptr{Cvoid},), face)
end

@inline function _ft_set_pixel_sizes(face::Ptr{Cvoid}, px::Int)::Cint
    return ccall((:FT_Set_Pixel_Sizes, FreeType2_jll.libfreetype), Cint, (Ptr{Cvoid}, Cuint, Cuint), face, Cuint(0), Cuint(px))
end

@inline function _ft_load_char(face::Ptr{Cvoid}, ch::UInt32, flags::Int32 = FT_LOAD_DEFAULT)::Cint
    return ccall((:FT_Load_Char, FreeType2_jll.libfreetype), Cint, (Ptr{Cvoid}, Culong, Int32), face, Culong(ch), flags)
end

@inline function _ft_get_char_index(face::Ptr{Cvoid}, ch::UInt32)::Cuint
    return ccall((:FT_Get_Char_Index, FreeType2_jll.libfreetype), Cuint, (Ptr{Cvoid}, Culong), face, Culong(ch))
end

@inline function _ft_render_glyph(slot::Ptr{Cvoid}, mode::UInt32)::Cint
    return ccall((:FT_Render_Glyph, FreeType2_jll.libfreetype), Cint, (Ptr{Cvoid}, UInt32), slot, mode)
end

@inline function _ft_bitmap_copy_valid(pixel_mode::UInt8, bw::Int32, rows::Int32, pitch::Int32)::Bool
    pixel_mode == FT_PIXEL_MODE_GRAY || return false
    (bw > Int32(0) && rows > Int32(0)) || return false
    return abs(pitch) >= bw
end

function _file_exists(path::String)::Bool
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), path, "rb")
    if fp != C_NULL
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
        return true
    end
    return false
end

function _first_existing_font(paths)::String
    for p in paths
        _file_exists(p) && return p
    end
    return ""
end

"""
    default_system_font_path() -> String

Return the first existing system regular TrueType font path from [`platform_regular_font_paths`](@ref),
or `""` if none is found.
"""
default_system_font_path()::String = _first_existing_font(platform_regular_font_paths())

"""
    default_system_mono_font_path() -> String

Return the first existing system monospace TrueType font path from [`platform_mono_font_paths`](@ref),
or `""` if none is found.
"""
default_system_mono_font_path()::String = _first_existing_font(platform_mono_font_paths())

"""
    default_system_bold_font_path() -> String

Return the first existing system bold TrueType font path from [`platform_bold_font_paths`](@ref),
or `""` if none is found.
"""
default_system_bold_font_path()::String = _first_existing_font(platform_bold_font_paths())

function _pack_ft_face!(ft_lib::Ptr{Cvoid}, path::String, base_px::Int,
                        aw::Int32, ah::Int32, pixels::Vector{UInt8},
                        metrics::Vector{GlyphMetric}, slot_offset::Int,
                        pen_x::Int32, pen_y::Int32, row_h::Int32)::Tuple{Bool, Int32, Int32, Int32, Float32}
    (ncodeunits(path) == 0 || !_file_exists(path)) && return (false, pen_x, pen_y, row_h, Float32(base_px) * 0.8f0)

    face_ref = Ref{Ptr{Cvoid}}(C_NULL)
    err = _ft_new_face(ft_lib, path, face_ref)
    (err != 0 || face_ref[] == C_NULL) && return (false, pen_x, pen_y, row_h, Float32(base_px) * 0.8f0)
    face = face_ref[]

    _ft_set_pixel_sizes(face, base_px)

    pad = Int32(3)
    inv_w = 1.0f0 / Float32(aw)
    inv_h = 1.0f0 / Float32(ah)
    max_ascent = Float32(base_px) * 0.8f0

    for idx in 1:GLYPH_SLOT_STRIDE
        ch = idx <= 96 ? UInt32(idx - 1 + 32) : @inbounds(ENG_UNICODE_CP[idx - 96])
        e1 = _ft_load_char(face, ch, FT_LOAD_NO_BITMAP)
        e1 != 0 && continue

        slot = unsafe_load(Ptr{Ptr{Cvoid}}(face + FT_FACE_GLYPH_OFFSET))
        slot == C_NULL && continue

        # Rasterize to an anti-aliased bitmap first so FreeType's `bsdf` renderer
        # computes the SDF from the resolved non-zero winding bitmap; direct vector
        # `FT_RENDER_MODE_SDF` creates inverted interior holes at overlapping contour
        # junctions in modern variable fonts (e.g. Adwaita Sans `R`, `e`).
        _ft_render_glyph(slot, FT_RENDER_MODE_NORMAL)
        e2 = _ft_render_glyph(slot, FT_RENDER_MODE_SDF)
        e2 != 0 && continue

        adv_26_6 = unsafe_load(Ptr{Clong}(slot + FT_GLYPH_ADVANCE_X_OFFSET))
        adv_px = Float32(adv_26_6) * (1.0f0 / 64.0f0)
        bleft = Float32(unsafe_load(Ptr{Cint}(slot + FT_GLYPH_BITMAP_LEFT_OFFSET)))
        btop = Float32(unsafe_load(Ptr{Cint}(slot + FT_GLYPH_BITMAP_TOP_OFFSET)))

        bm_ptr = slot + FT_GLYPH_BITMAP_OFFSET
        rows = Int32(unsafe_load(Ptr{Cuint}(bm_ptr + FT_BITMAP_ROWS_OFFSET)))
        bw = Int32(unsafe_load(Ptr{Cuint}(bm_ptr + FT_BITMAP_WIDTH_OFFSET)))
        pitch = Int32(unsafe_load(Ptr{Cint}(bm_ptr + FT_BITMAP_PITCH_OFFSET)))
        pixel_mode = unsafe_load(Ptr{UInt8}(bm_ptr + FT_BITMAP_PIXEL_MODE_OFFSET))
        buf = unsafe_load(Ptr{Ptr{UInt8}}(bm_ptr + FT_BITMAP_BUFFER_OFFSET))

        if bw == Int32(0) || rows == Int32(0) || buf == C_NULL
            @inbounds metrics[slot_offset + idx] = GlyphMetric(
                0.0f0, 0.0f0, 0.0f0, 0.0f0,
                Int32(0), Int32(0), Int32(0), Int32(0),
                bleft, btop, adv_px, false, 0x00, 0x00, 0x00
            )
            continue
        end
        _ft_bitmap_copy_valid(pixel_mode, bw, rows, pitch) || continue

        if pen_x + bw + pad > aw
            pen_x = Int32(2)
            pen_y += row_h + pad
            row_h = Int32(0)
        end
        pen_y + rows + pad > ah && continue

        abs_pitch = abs(pitch)
        @inbounds for r in Int32(0):(rows - Int32(1))
            src_row = pitch >= Int32(0) ? r : (rows - Int32(1) - r)
            dst_off = Int(pen_y + r) * Int(aw) + Int(pen_x)
            src_off = Int(src_row) * Int(abs_pitch)
            for c in Int32(0):(bw - Int32(1))
                pixels[dst_off + Int(c) + 1] = unsafe_load(buf + src_off + Int(c))
            end
        end

        if ch >= UInt32('A') && ch <= UInt32('Z')
            est_asc = btop - 8.0f0
            est_asc > max_ascent && (max_ascent = est_asc)
        end

        u0 = Float32(pen_x) * inv_w
        v0 = Float32(pen_y) * inv_h
        u1 = Float32(pen_x + bw) * inv_w
        v1 = Float32(pen_y + rows) * inv_h

        @inbounds metrics[slot_offset + idx] = GlyphMetric(
            u0, v0, u1, v1,
            pen_x, pen_y, bw, rows,
            bleft, btop, adv_px, true, 0x00, 0x00, 0x00
        )

        pen_x += bw + pad
        rows > row_h && (row_h = rows)
    end

    _ft_done_face(face)
    return (true, pen_x, pen_y, row_h, max_ascent)
end

function _sdf_mkdir_single!(dir::String)::Nothing
    isempty(dir) && return nothing
    if Sys.iswindows()
        ccall(:_mkdir, Cint, (Cstring,), dir)
    else
        ccall(:mkdir, Cint, (Cstring, UInt32), dir, UInt32(0o700))
    end
    return nothing
end

function _sdf_verify_private_dir(d::String, expected_uid::UInt32)::Bool
    isempty(d) && return false
    sz = Int(ccall(:jl_sizeof_stat, Cint, ()))
    sz <= 0 && return false
    statbuf = Vector{UInt8}(undef, sz)
    rc = GC.@preserve statbuf ccall(:jl_lstat, Cint, (Cstring, Ptr{UInt8}), d, pointer(statbuf))
    rc == Cint(0) || return false
    mode = GC.@preserve statbuf ccall(:jl_stat_mode, UInt32, (Ptr{UInt8},), pointer(statbuf))
    (mode & UInt32(0o170000)) == UInt32(0o040000) || return false
    (mode & UInt32(0o077)) == UInt32(0) || return false
    owner = GC.@preserve statbuf ccall(:jl_stat_uid, UInt32, (Ptr{UInt8},), pointer(statbuf))
    return owner == expected_uid
end

function _sdf_cache_dir()::String
    sep = Sys.iswindows() ? "\\" : "/"
    if Sys.iswindows()
        base = get(ENV, "LOCALAPPDATA", "")
        isempty(base) && (base = get(ENV, "USERPROFILE", ""))
        isempty(base) && (base = platform_temp_dir())
        base = String(rstrip(base, ('/', '\\')))
        d1 = base * sep * "Strata"
        d2 = d1 * sep * "sdf_cache"
        _sdf_mkdir_single!(d1)
        _sdf_mkdir_single!(d2)
        return d2
    elseif Sys.isapple()
        home = get(ENV, "HOME", "")
        if !isempty(home)
            home = String(rstrip(home, '/'))
            d1 = home * "/Library/Caches"
            d2 = d1 * "/Strata"
            d3 = d2 * "/sdf_cache"
            _sdf_mkdir_single!(d1)
            _sdf_mkdir_single!(d2)
            _sdf_mkdir_single!(d3)
            return d3
        end
    else
        xdg = get(ENV, "XDG_CACHE_HOME", "")
        if !isempty(xdg)
            xdg = String(rstrip(xdg, '/'))
            d1 = xdg * "/strata"
            d2 = d1 * "/sdf_cache"
            _sdf_mkdir_single!(xdg)
            _sdf_mkdir_single!(d1)
            _sdf_mkdir_single!(d2)
            return d2
        end
        home = get(ENV, "HOME", "")
        if !isempty(home)
            home = String(rstrip(home, '/'))
            d1 = home * "/.cache"
            d2 = d1 * "/strata"
            d3 = d2 * "/sdf_cache"
            _sdf_mkdir_single!(d1)
            _sdf_mkdir_single!(d2)
            _sdf_mkdir_single!(d3)
            return d3
        end
    end
    if Sys.iswindows()
        d = platform_temp_dir() * sep * "strata_sdf_cache_0"
        _sdf_mkdir_single!(d)
        return d
    end
    uid = ccall(:getuid, UInt32, ())
    d = platform_temp_dir() * sep * "strata_sdf_cache_" * string(uid)
    _sdf_mkdir_single!(d)
    return _sdf_verify_private_dir(d, uid) ? d : ""
end

function _sdf_cache_path(path::String, base_px::Int, atlas_size::Int, mono_path::String,
                         bold_path::String = default_system_bold_font_path())::String
    h = UInt64(0xcbf29ce484222325)
    for s in (path, mono_path, bold_path)
        @inbounds for i in 1:ncodeunits(s)
            h ⊻= UInt64(codeunit(s, i))
            h *= UInt64(0x100000001b3)
        end
        h ⊻= UInt64(0xff)
        h *= UInt64(0x100000001b3)
    end
    h ⊻= UInt64(base_px)
    h *= UInt64(0x100000001b3)
    h ⊻= UInt64(atlas_size)
    h *= UInt64(0x100000001b3)
    if !Sys.iswindows()
        h ⊻= UInt64(ccall(:getuid, UInt32, ()))
        h *= UInt64(0x100000001b3)
    end
    dir = _sdf_cache_dir()
    isempty(dir) && return ""
    sep = Sys.iswindows() ? "\\" : "/"
    return dir * sep * "strata_sdf_" * string(h; base = 16) * ".bin"
end

function _valid_cached_metric(m::GlyphMetric, exp_w::Int32, exp_h::Int32)::Bool
    (isfinite(m.u0) && isfinite(m.v0) && isfinite(m.u1) && isfinite(m.v1)) || return false
    (isfinite(m.bearing_x) && isfinite(m.bearing_y) && isfinite(m.advance)) || return false
    if m.valid
        (m.px >= Int32(0) && m.py >= Int32(0) && m.pw >= Int32(0) && m.ph >= Int32(0)) || return false
        (m.px + m.pw <= exp_w && m.py + m.ph <= exp_h) || return false
    end
    return true
end

function _load_sdf_cache(cpath::String, exp_w::Int32, exp_h::Int32, exp_px::Float32)::Union{Nothing, SDFFontAtlas}
    (isempty(cpath) || exp_w <= Int32(0) || exp_h <= Int32(0)) && return nothing
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), cpath, "rb")
    fp == C_NULL && return nothing
    try
        hdr_i = Vector{Int32}(undef, 7) # magic ("SGF2"), ver (5), aw, ah, pen_x, pen_y, row_h
        n1 = GC.@preserve hdr_i ccall(:fread, Csize_t, (Ptr{Int32}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(hdr_i), Csize_t(4), Csize_t(7), fp)
        (n1 != Csize_t(7) || hdr_i[1] != Int32(0x32464753) || hdr_i[2] != Int32(5)) && return nothing
        (hdr_i[3] != exp_w || hdr_i[4] != exp_h) && return nothing
        px = hdr_i[5]
        py = hdr_i[6]
        rh = hdr_i[7]
        (Int32(0) <= px <= exp_w && Int32(0) <= py <= exp_h && Int32(0) <= rh <= exp_h) || return nothing

        hdr_f = Vector{Float32}(undef, 4) # base_px, spread, ascent, line_height
        n2 = GC.@preserve hdr_f ccall(:fread, Csize_t, (Ptr{Float32}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(hdr_f), Csize_t(4), Csize_t(4), fp)
        (n2 != Csize_t(4) || hdr_f[1] != exp_px) && return nothing
        (hdr_f[2] > 0.0f0 && isfinite(hdr_f[2]) && isfinite(hdr_f[3]) && hdr_f[4] > 0.0f0 && isfinite(hdr_f[4])) || return nothing

        hm = Ref{UInt8}(0)
        n3 = ccall(:fread, Csize_t, (Ref{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}), hm, Csize_t(1), Csize_t(1), fp)
        n3 != Csize_t(1) && return nothing

        metrics = Vector{GlyphMetric}(undef, GLYPH_TOTAL_METRICS)
        n4 = GC.@preserve metrics ccall(:fread, Csize_t, (Ptr{GlyphMetric}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(metrics), Csize_t(sizeof(GlyphMetric)), Csize_t(GLYPH_TOTAL_METRICS), fp)
        n4 != Csize_t(GLYPH_TOTAL_METRICS) && return nothing
        for i in 1:GLYPH_TOTAL_METRICS
            _valid_cached_metric(metrics[i], exp_w, exp_h) || return nothing
        end

        npix = Int(exp_w) * Int(exp_h)
        pixels = Vector{UInt8}(undef, npix)
        n5 = GC.@preserve pixels ccall(:fread, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(pixels), Csize_t(1), Csize_t(npix), fp)
        n5 != Csize_t(npix) && return nothing

        flags = hm[]
        a = SDFFontAtlas(pixels, exp_w, exp_h, hdr_f[1], hdr_f[2], hdr_f[3], hdr_f[4],
                         metrics, true, (flags & 0x01) != 0x00, (flags & 0x02) != 0x00)
        a.cache.pen_x = px
        a.cache.pen_y = py
        a.cache.row_h = rh
        return a
    finally
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    end
end

function _save_sdf_cache(cpath::String, a::SDFFontAtlas)::Nothing
    isempty(cpath) && return nothing
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), cpath, "wb")
    fp == C_NULL && return nothing
    try
        hdr_i = Int32[Int32(0x32464753), Int32(5), a.width, a.height, a.cache.pen_x, a.cache.pen_y, a.cache.row_h]
        hdr_f = Float32[a.base_px, a.spread_px, a.ascent, a.line_height]
        flags = (a.mono_loaded ? 0x01 : 0x00) | (a.bold_loaded ? 0x02 : 0x00)
        hm = Ref{UInt8}(flags)
        GC.@preserve hdr_i ccall(:fwrite, Csize_t, (Ptr{Int32}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(hdr_i), Csize_t(4), Csize_t(7), fp)
        GC.@preserve hdr_f ccall(:fwrite, Csize_t, (Ptr{Float32}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(hdr_f), Csize_t(4), Csize_t(4), fp)
        ccall(:fwrite, Csize_t, (Ref{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}), hm, Csize_t(1), Csize_t(1), fp)
        m = a.metrics
        GC.@preserve m ccall(:fwrite, Csize_t, (Ptr{GlyphMetric}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(m), Csize_t(sizeof(GlyphMetric)), Csize_t(length(m)), fp)
        p = a.pixels
        GC.@preserve p ccall(:fwrite, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(p), Csize_t(1), Csize_t(length(p)), fp)
    finally
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    end
    return nothing
end

mutable struct _FtPagerPool
    ft_lib::Ptr{Cvoid}
    paths::Vector{String}
    faces::Vector{Ptr{Cvoid}}
    base_px::Int32
end

const _FT_PAGER = _FtPagerPool(C_NULL, ["", "", ""], [C_NULL, C_NULL, C_NULL], Int32(0))

function _ft_pager_face(path::String, slot_idx::Int, base_px::Int32)::Ptr{Cvoid}
    (slot_idx < 1 || slot_idx > 3 || ncodeunits(path) == 0 || !_file_exists(path)) && return C_NULL
    if _FT_PAGER.ft_lib == C_NULL
        lib_ref = Ref{Ptr{Cvoid}}(C_NULL)
        if _ft_init(lib_ref) != 0
            return C_NULL
        end
        ft_lib = lib_ref[]
        try
            _ft_check_library_version(ft_lib)
        catch e
            _ft_done(ft_lib)
            e isa ErrorException || rethrow()
            return C_NULL
        end
        _FT_PAGER.ft_lib = ft_lib
    end
    if _FT_PAGER.paths[slot_idx] != path || _FT_PAGER.base_px != base_px || _FT_PAGER.faces[slot_idx] == C_NULL
        if _FT_PAGER.faces[slot_idx] != C_NULL
            _ft_done_face(_FT_PAGER.faces[slot_idx])
            _FT_PAGER.faces[slot_idx] = C_NULL
        end
        fref = Ref{Ptr{Cvoid}}(C_NULL)
        err = _ft_new_face(_FT_PAGER.ft_lib, path, fref)
        (err != 0 || fref[] == C_NULL) && return C_NULL
        _ft_set_pixel_sizes(fref[], Int(base_px))
        _FT_PAGER.faces[slot_idx] = fref[]
        _FT_PAGER.paths[slot_idx] = path
        _FT_PAGER.base_px = base_px
    end
    return _FT_PAGER.faces[slot_idx]
end

function _page_fallback_qmark!(atlas::SDFFontAtlas, cp::UInt32, slot::UInt8)::Int32
    atlas.cache.count >= Int32(DYN_GLYPH_CAP) && return Int32(0)
    q = glyph_metric(atlas, UInt8('?'), slot)
    return _dyn_cache_insert!(atlas.cache, cp, slot, q)
end

function _page_dynamic_glyph!(atlas::SDFFontAtlas, cp::UInt32, slot::UInt8)::Int32
    c = atlas.cache
    c.count >= Int32(DYN_GLYPH_CAP) && return Int32(0)

    bpx = unsafe_trunc(Int32, round(atlas.base_px))
    sidx = Int(slot & 0x03) + 1
    face = _ft_pager_face(c.face_paths[sidx], sidx, bpx)
    if face != C_NULL && _ft_get_char_index(face, cp) == Cuint(0)
        face = sidx != 1 ? _ft_pager_face(c.face_paths[1], 1, bpx) : C_NULL
        if face != C_NULL && _ft_get_char_index(face, cp) == Cuint(0)
            face = C_NULL
        end
    end
    face == C_NULL && return _page_fallback_qmark!(atlas, cp, slot)
    _ft_load_char(face, cp, FT_LOAD_NO_BITMAP) != 0 &&
        return _page_fallback_qmark!(atlas, cp, slot)
    gslot = unsafe_load(Ptr{Ptr{Cvoid}}(face + FT_FACE_GLYPH_OFFSET))
    gslot == C_NULL && return _page_fallback_qmark!(atlas, cp, slot)
    _ft_render_glyph(gslot, FT_RENDER_MODE_NORMAL)
    _ft_render_glyph(gslot, FT_RENDER_MODE_SDF) != 0 &&
        return _page_fallback_qmark!(atlas, cp, slot)

    adv_px = Float32(unsafe_load(Ptr{Clong}(gslot + FT_GLYPH_ADVANCE_X_OFFSET))) * (1.0f0 / 64.0f0)
    bleft = Float32(unsafe_load(Ptr{Cint}(gslot + FT_GLYPH_BITMAP_LEFT_OFFSET)))
    btop = Float32(unsafe_load(Ptr{Cint}(gslot + FT_GLYPH_BITMAP_TOP_OFFSET)))
    bm_ptr = gslot + FT_GLYPH_BITMAP_OFFSET
    rows = Int32(unsafe_load(Ptr{Cuint}(bm_ptr + FT_BITMAP_ROWS_OFFSET)))
    bw = Int32(unsafe_load(Ptr{Cuint}(bm_ptr + FT_BITMAP_WIDTH_OFFSET)))
    pitch = Int32(unsafe_load(Ptr{Cint}(bm_ptr + FT_BITMAP_PITCH_OFFSET)))
    pixel_mode = unsafe_load(Ptr{UInt8}(bm_ptr + FT_BITMAP_PIXEL_MODE_OFFSET))
    buf = unsafe_load(Ptr{Ptr{UInt8}}(bm_ptr + FT_BITMAP_BUFFER_OFFSET))

    if bw == Int32(0) || rows == Int32(0) || buf == C_NULL
        m = GlyphMetric(0.0f0, 0.0f0, 0.0f0, 0.0f0, Int32(0), Int32(0), Int32(0), Int32(0),
                        bleft, btop, adv_px, false, 0x00, 0x00, 0x00)
        return _dyn_cache_insert!(c, cp, slot, m)
    end
    _ft_bitmap_copy_valid(pixel_mode, bw, rows, pitch) || return _page_fallback_qmark!(atlas, cp, slot)

    pad = Int32(3)
    if bw > atlas.width - Int32(2) - pad || rows > atlas.height - Int32(2) - pad
        return _page_fallback_qmark!(atlas, cp, slot)
    end
    new_x = c.pen_x
    new_y = c.pen_y
    new_rh = c.row_h
    if new_x < Int32(0) || new_y < Int32(0) || new_rh < Int32(0) || new_x > atlas.width || new_y > atlas.height
        return _page_fallback_qmark!(atlas, cp, slot)
    end
    if new_x + bw + pad > atlas.width
        new_x = Int32(2)
        new_y += new_rh + pad
        new_rh = Int32(0)
    end
    if new_x < Int32(0) || new_y < Int32(0) || new_x + bw + pad > atlas.width || new_y + rows + pad > atlas.height
        return _page_fallback_qmark!(atlas, cp, slot)
    end
    max_dst = Int(new_y + rows - Int32(1)) * Int(atlas.width) + Int(new_x + bw)
    max_dst > length(atlas.pixels) && return _page_fallback_qmark!(atlas, cp, slot)

    abs_pitch = abs(pitch)
    for r in Int32(0):(rows - Int32(1))
        src_row = pitch >= Int32(0) ? r : (rows - Int32(1) - r)
        dst_off = Int(new_y + r) * Int(atlas.width) + Int(new_x)
        src_off = Int(src_row) * Int(abs_pitch)
        for col_i in Int32(0):(bw - Int32(1))
            atlas.pixels[dst_off + Int(col_i) + 1] = unsafe_load(buf + src_off + Int(col_i))
        end
    end

    inv_w = 1.0f0 / Float32(atlas.width)
    inv_h = 1.0f0 / Float32(atlas.height)
    m = GlyphMetric(
        Float32(new_x) * inv_w, Float32(new_y) * inv_h,
        Float32(new_x + bw) * inv_w, Float32(new_y + rows) * inv_h,
        new_x, new_y, bw, rows, bleft, btop, adv_px, true, 0x00, 0x00, 0x00
    )
    if c.dirty_h == Int32(0)
        c.dirty_x = Int32(0)
        c.dirty_y = new_y
        c.dirty_w = atlas.width
        c.dirty_h = rows
    else
        y0 = min(c.dirty_y, new_y)
        y1 = max(c.dirty_y + c.dirty_h, new_y + rows)
        c.dirty_y = y0
        c.dirty_h = y1 - y0
    end
    c.dirty_version += UInt32(1)
    c.pen_x = new_x + bw + pad
    c.pen_y = new_y
    c.row_h = max(new_rh, rows)
    return _dyn_cache_insert!(c, cp, slot, m)
end

"""
    load_sdf_font(path::String; base_px = 40, atlas_size = 1536, mono_path = default_system_mono_font_path(), bold_path = default_system_bold_font_path(), use_cache = true) -> SDFFontAtlas

Load TrueType Regular/Mono/Bold faces via FreeType 2, rasterize signed-distance-field glyphs
into an [`SDFFontAtlas`](@ref), and optionally cache the result on disk (`SGF2` format).
Returns [`empty_sdf_atlas`](@ref) if `path` cannot be opened.

Throws an `ErrorException` naming the found version and library path if the loaded FreeType is not
Throws an `ErrorException` naming the found version and library path if the loaded FreeType is not
version 2.x (struct offsets are only validated for FreeType 2); override `FreeType2_jll` via
`Preferences.jl` (`libfreetype_path`) to point to a FreeType 2.x library.
"""
function load_sdf_font(path::String; base_px::Int = 40, atlas_size::Int = 1536,
                       mono_path::String = default_system_mono_font_path(),
                       bold_path::String = default_system_bold_font_path(),
                       use_cache::Bool = true)::SDFFontAtlas
    return _load_sdf_font_impl(path, base_px, atlas_size, mono_path, bold_path, use_cache,
                               _ft_library_version, "")
end

function _load_sdf_font_impl(path::String, base_px::Int, atlas_size::Int,
                             mono_path::String, bold_path::String, use_cache::Bool,
                             version_fn::F, lib_path_override::String)::SDFFontAtlas where {F}
    (ncodeunits(path) == 0 || !_file_exists(path)) && return empty_sdf_atlas()

    aw = Int32(atlas_size)
    ah = Int32(atlas_size)
    cpath = use_cache ? _sdf_cache_path(path, base_px, atlas_size, mono_path, bold_path) : ""
    if use_cache && !isempty(cpath)
        cached = _load_sdf_cache(cpath, aw, ah, Float32(base_px))
        if cached !== nothing
            cached.cache.face_paths = (path, mono_path, bold_path)
            return cached
        end
    end

    lib_ref = Ref{Ptr{Cvoid}}(C_NULL)
    err = _ft_init(lib_ref)
    err != 0 && return empty_sdf_atlas()
    ft_lib = lib_ref[]

    try
        resolved_path = isempty(lib_path_override) ? _ft_loaded_lib_path() : lib_path_override
        _ft_check_library_version(ft_lib, version_fn, resolved_path)
    catch
        _ft_done(ft_lib)
        rethrow()
    end

    pixels = zeros(UInt8, Int(aw) * Int(ah))
    metrics = Vector{GlyphMetric}(undef, GLYPH_TOTAL_METRICS)
    @inbounds for i in 1:GLYPH_TOTAL_METRICS
        metrics[i] = _empty_metric()
    end

    ok_prop, pen_x, pen_y, row_h, max_ascent = _pack_ft_face!(
        ft_lib, path, base_px, aw, ah, pixels, metrics, 0, Int32(2), Int32(2), Int32(0)
    )
    if !ok_prop
        _ft_done(ft_lib)
        return empty_sdf_atlas()
    end

    ok_mono, pen_x, pen_y, row_h, _ = _pack_ft_face!(
        ft_lib, mono_path, base_px, aw, ah, pixels, metrics, GLYPH_SLOT_STRIDE, pen_x, pen_y, row_h
    )

    ok_bold, pen_x, pen_y, row_h, _ = _pack_ft_face!(
        ft_lib, bold_path, base_px, aw, ah, pixels, metrics, 2 * GLYPH_SLOT_STRIDE, pen_x, pen_y, row_h
    )

    _ft_done(ft_lib)

    atlas = SDFFontAtlas(
        pixels, aw, ah, Float32(base_px), 8.0f0,
        max_ascent, Float32(base_px) * 1.25f0, metrics, true, ok_mono, ok_bold
    )
    atlas.cache.pen_x = pen_x
    atlas.cache.pen_y = pen_y
    atlas.cache.row_h = row_h
    atlas.cache.face_paths = (path, mono_path, bold_path)
    use_cache && !isempty(cpath) && _save_sdf_cache(cpath, atlas)
    return atlas
end
