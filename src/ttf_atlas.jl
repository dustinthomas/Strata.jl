# FreeType 2 TrueType Signed-Distance-Field (SDF) Font Atlas.
# Uses FreeType2_jll.libfreetype by default (Preferences-overridable), or direct
# system LIBFREETYPE / Win32 LoadLibraryExW when compiled with lib_source = "system".
# Shared by BOTH the CPU software rasterizer and the OpenGL 3.3 GPU backend.

const FT_LOAD_DEFAULT       = Int32(0)
const FT_LOAD_NO_BITMAP     = Int32(8)
const FT_LOAD_TARGET_LIGHT  = Int32(1) << 16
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

const _FT_USE_WIN_LOADER = (_LIB_SOURCE == "system") && Sys.iswindows()

const _WIN_LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR = UInt32(0x00000100)
const _WIN_LOAD_LIBRARY_SEARCH_DEFAULT_DIRS = UInt32(0x00001000)
const _WIN_FT_LOAD_FLAGS = _WIN_LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | _WIN_LOAD_LIBRARY_SEARCH_DEFAULT_DIRS

struct _FTProcs
    handle::Ptr{Cvoid}
    init::Ptr{Cvoid}
    done::Ptr{Cvoid}
    library_version::Ptr{Cvoid}
    new_face::Ptr{Cvoid}
    done_face::Ptr{Cvoid}
    set_pixel_sizes::Ptr{Cvoid}
    load_char::Ptr{Cvoid}
    render_glyph::Ptr{Cvoid}
    get_char_index::Ptr{Cvoid}
    new_memory_face::Ptr{Cvoid}
end

const _FT_NULL_PROCS = _FTProcs(C_NULL, C_NULL, C_NULL, C_NULL, C_NULL, C_NULL, C_NULL, C_NULL, C_NULL, C_NULL, C_NULL)

@inline function _ft_close_win_procs(pr::_FTProcs)::Nothing
    @static if Sys.iswindows()
        if pr.handle != C_NULL
            ccall((:FreeLibrary, "kernel32.dll"), Cint, (Ptr{Cvoid},), pr.handle)
        end
    end
    return nothing
end

function _win_is_abs_path(p::String)::Bool
    n = ncodeunits(p)
    n < 3 && return false
    @inbounds for i in 1:n
        codeunit(p, i) == 0x00 && return false
    end
    b1 = codeunit(p, 1)
    b2 = codeunit(p, 2)
    b3 = codeunit(p, 3)
    is_alpha = (b1 >= UInt8('A') && b1 <= UInt8('Z')) || (b1 >= UInt8('a') && b1 <= UInt8('z'))
    if is_alpha && b2 == UInt8(':') && (b3 == UInt8('\\') || b3 == UInt8('/'))
        return true
    end
    if (b1 == UInt8('\\') && b2 == UInt8('\\')) || (b1 == UInt8('/') && b2 == UInt8('/'))
        return b3 != UInt8('\\') && b3 != UInt8('/')
    end
    return false
end

function _win_utf8_to_utf16z(s::String)::Vector{UInt16}
    out = Vector{UInt16}()
    sizehint!(out, ncodeunits(s) + 1)
    for ch in s
        u = UInt32(ch)
        if u <= UInt32(0xffff)
            push!(out, UInt16(u))
        else
            u2 = u - UInt32(0x10000)
            push!(out, UInt16(0xd800 + (u2 >> 10)))
            push!(out, UInt16(0xdc00 + (u2 & UInt32(0x3ff))))
        end
    end
    push!(out, UInt16(0))
    return out
end

function _win_utf16_to_utf8(buf::Vector{UInt16}, len::Int)::String
    len <= 0 && return ""
    out = Vector{UInt8}()
    sizehint!(out, len * 2)
    i = 1
    while i <= len
        u = UInt32(@inbounds buf[i])
        if u >= UInt32(0xd800) && u <= UInt32(0xdbff) && i < len
            u2 = UInt32(@inbounds buf[i + 1])
            if u2 >= UInt32(0xdc00) && u2 <= UInt32(0xdfff)
                cp = UInt32(0x10000) + (((u - UInt32(0xd800)) << 10) | (u2 - UInt32(0xdc00)))
                push!(out, UInt8(0xf0 | (cp >> 18)))
                push!(out, UInt8(0x80 | ((cp >> 12) & 0x3f)))
                push!(out, UInt8(0x80 | ((cp >> 6) & 0x3f)))
                push!(out, UInt8(0x80 | (cp & 0x3f)))
                i += 2
                continue
            end
        end
        if u < UInt32(0x80)
            push!(out, UInt8(u))
        elseif u < UInt32(0x800)
            push!(out, UInt8(0xc0 | (u >> 6)))
            push!(out, UInt8(0x80 | (u & 0x3f)))
        else
            push!(out, UInt8(0xe0 | (u >> 12)))
            push!(out, UInt8(0x80 | ((u >> 6) & 0x3f)))
            push!(out, UInt8(0x80 | (u & 0x3f)))
        end
        i += 1
    end
    return String(out)
end

function _win_module_path(h::Ptr{Cvoid})::String
    Sys.iswindows() || return ""
    buf = Vector{UInt16}(undef, 32768)
    len = GC.@preserve buf ccall(
        (:GetModuleFileNameW, "kernel32.dll"), UInt32,
        (Ptr{Cvoid}, Ptr{UInt16}, UInt32),
        h, pointer(buf), UInt32(length(buf))
    )
    (len == UInt32(0) || Int(len) >= length(buf)) && return ""
    return _win_utf16_to_utf8(buf, Int(len))
end

function _win_exe_dir()::String
    full = _win_module_path(C_NULL)
    n = ncodeunits(full)
    n == 0 && return ""
    last_sep = 0
    @inbounds for i in n:-1:1
        b = codeunit(full, i)
        if b == UInt8('\\') || b == UInt8('/')
            last_sep = i
            break
        end
    end
    last_sep <= 1 && return ""
    return String(codeunits(full)[1:(last_sep - 1)])
end

@inline function _ft_win_procs_complete(pr::_FTProcs)::Bool
    pr.handle == C_NULL && return false
    pr.init == C_NULL && return false
    pr.done == C_NULL && return false
    pr.library_version == C_NULL && return false
    pr.new_face == C_NULL && return false
    pr.done_face == C_NULL && return false
    pr.set_pixel_sizes == C_NULL && return false
    pr.load_char == C_NULL && return false
    pr.render_glyph == C_NULL && return false
    pr.get_char_index == C_NULL && return false
    pr.new_memory_face == C_NULL && return false
    return true
end

function _ft_try_win_lib(abs_path::String)::_FTProcs
    _win_is_abs_path(abs_path) || return _FT_NULL_PROCS
    wpath = _win_utf8_to_utf16z(abs_path)
    h = GC.@preserve wpath ccall(
        (:LoadLibraryExW, "kernel32.dll"), Ptr{Cvoid},
        (Ptr{UInt16}, Ptr{Cvoid}, UInt32),
        pointer(wpath), C_NULL, _WIN_FT_LOAD_FLAGS
    )
    h == C_NULL && return _FT_NULL_PROCS
    p_init = ccall((:GetProcAddress, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid}, Cstring), h, "FT_Init_FreeType")
    p_done = ccall((:GetProcAddress, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid}, Cstring), h, "FT_Done_FreeType")
    p_ver  = ccall((:GetProcAddress, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid}, Cstring), h, "FT_Library_Version")
    p_new  = ccall((:GetProcAddress, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid}, Cstring), h, "FT_New_Face")
    p_df   = ccall((:GetProcAddress, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid}, Cstring), h, "FT_Done_Face")
    p_sz   = ccall((:GetProcAddress, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid}, Cstring), h, "FT_Set_Pixel_Sizes")
    p_ld   = ccall((:GetProcAddress, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid}, Cstring), h, "FT_Load_Char")
    p_ren  = ccall((:GetProcAddress, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid}, Cstring), h, "FT_Render_Glyph")
    p_gci  = ccall((:GetProcAddress, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid}, Cstring), h, "FT_Get_Char_Index")
    p_mem  = ccall((:GetProcAddress, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid}, Cstring), h, "FT_New_Memory_Face")
    pr = _FTProcs(h, p_init, p_done, p_ver, p_new, p_df, p_sz, p_ld, p_ren, p_gci, p_mem)
    if !_ft_win_procs_complete(pr)
        ccall((:FreeLibrary, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
        return _FT_NULL_PROCS
    end
    return pr
end

function _ft_load_win_procs()::_FTProcs
    env_p = get(ENV, "STRATA_LIBFREETYPE", "")
    if !isempty(env_p)
        _win_is_abs_path(env_p) || error("STRATA_LIBFREETYPE must be an absolute path, got: " * env_p)
        pr = _ft_try_win_lib(env_p)
        pr.init != C_NULL && return pr
        error("Could not load FreeType library from STRATA_LIBFREETYPE: " * env_p)
    end
    exe_dir = _win_exe_dir()
    if !isempty(exe_dir) && _win_is_abs_path(exe_dir)
        for dll in (LIBFREETYPE, "libfreetype-6.dll")
            pr = _ft_try_win_lib(exe_dir * "\\" * dll)
            pr.init != C_NULL && return pr
        end
    end
    error("Could not load FreeType library: set STRATA_LIBFREETYPE to an absolute DLL path or place freetype.dll / libfreetype-6.dll next to the executable")
end

@inline function _ft_init(pr::_FTProcs, lib_ref::Ref{Ptr{Cvoid}})::Cint
    _FT_USE_WIN_LOADER && return ccall(pr.init, Cint, (Ref{Ptr{Cvoid}},), lib_ref)
    return @_ft_ccall(:FT_Init_FreeType, Cint, (Ref{Ptr{Cvoid}},), lib_ref)
end

@inline function _ft_done(pr::_FTProcs, ft_lib::Ptr{Cvoid})::Cint
    _FT_USE_WIN_LOADER && return ccall(pr.done, Cint, (Ptr{Cvoid},), ft_lib)
    return @_ft_ccall(:FT_Done_FreeType, Cint, (Ptr{Cvoid},), ft_lib)
end

@inline function _ft_library_version(pr::_FTProcs, ft_lib::Ptr{Cvoid})::Tuple{Cint, Cint, Cint}
    maj = Ref{Cint}(Cint(0))
    mnr = Ref{Cint}(Cint(0))
    pat = Ref{Cint}(Cint(0))
    if _FT_USE_WIN_LOADER
        ccall(pr.library_version, Cvoid, (Ptr{Cvoid}, Ref{Cint}, Ref{Cint}, Ref{Cint}), ft_lib, maj, mnr, pat)
    else
        @_ft_ccall(:FT_Library_Version, Cvoid, (Ptr{Cvoid}, Ref{Cint}, Ref{Cint}, Ref{Cint}), ft_lib, maj, mnr, pat)
    end
    return (maj[], mnr[], pat[])
end

@inline function _ft_choose_loaded_lib_path(module_path::String, env_path::String, fallback::String)::String
    !isempty(module_path) && return module_path
    !isempty(env_path) && return env_path
    return fallback
end

function _ft_loaded_lib_path(pr::_FTProcs = _FT_NULL_PROCS)::String
    if _FT_USE_WIN_LOADER
        return _ft_choose_loaded_lib_path(
            _win_module_path(pr.handle),
            get(ENV, "STRATA_LIBFREETYPE", ""),
            LIBFREETYPE,
        )
    elseif _LIB_SOURCE == "system"
        return LIBFREETYPE
    elseif _TRIM_MAC_FREETYPE
        return _ft_dylib
    else
        return FreeType2_jll.libfreetype
    end
end

function _ft_validate_version(major::Cint, minor::Cint, patch::Cint, lib_path::String)::Nothing
    if major != Cint(2)
        hint = _LIB_SOURCE == "system" ?
            "Set STRATA_LIBFREETYPE to the absolute path of a FreeType 2.x library (e.g. freetype.dll / libfreetype-6.dll on Windows)." :
            "Override FreeType2_jll via Preferences.jl (`using Preferences, Strata; set_preferences!(Strata.FreeType2_jll, \"libfreetype_path\" => \"/path/to/libfreetype\"; force = true)`) to point to a FreeType 2.x library."
        error("Unsupported FreeType version " * string(Int(major)) * "." * string(Int(minor)) * "." * string(Int(patch)) *
              " (loaded from " * lib_path * "): Strata requires FreeType 2.x. " * hint)
    end
    return nothing
end

function _ft_check_library_version(pr::_FTProcs, ft_lib::Ptr{Cvoid},
                                   version_fn::F = _ft_library_version,
                                   lib_path::String = _ft_loaded_lib_path(pr))::Tuple{Cint, Cint, Cint} where {F}
    major, minor, patch = version_fn(pr, ft_lib)
    _ft_validate_version(major, minor, patch, lib_path)
    return (major, minor, patch)
end

@inline function _ft_new_face(pr::_FTProcs, ft_lib::Ptr{Cvoid}, path::String, face_ref::Ref{Ptr{Cvoid}})::Cint
    _FT_USE_WIN_LOADER && return ccall(pr.new_face, Cint, (Ptr{Cvoid}, Cstring, Clong, Ref{Ptr{Cvoid}}), ft_lib, path, Clong(0), face_ref)
    return @_ft_ccall(:FT_New_Face, Cint, (Ptr{Cvoid}, Cstring, Clong, Ref{Ptr{Cvoid}}), ft_lib, path, Clong(0), face_ref)
end

@inline function _ft_done_face(pr::_FTProcs, face::Ptr{Cvoid})::Cint
    _FT_USE_WIN_LOADER && return ccall(pr.done_face, Cint, (Ptr{Cvoid},), face)
    return @_ft_ccall(:FT_Done_Face, Cint, (Ptr{Cvoid},), face)
end

# FreeType does not copy the buffer passed to FT_New_Memory_Face. The caller
# must keep `bytes` alive until `_ft_done_face` returns. `GC.@preserve` around
# only this ccall is not enough: the face aliases the buffer afterwards.
@inline function _ft_new_memory_face(pr::_FTProcs, ft_lib::Ptr{Cvoid}, bytes::Vector{UInt8},
                                     face_ref::Ref{Ptr{Cvoid}})::Cint
    n = length(bytes)
    (n <= 0 || n > typemax(Clong)) && return Cint(1)
    sz = Clong(n)
    if _FT_USE_WIN_LOADER
        pr.new_memory_face == C_NULL && return Cint(1)
        return GC.@preserve bytes ccall(pr.new_memory_face, Cint,
            (Ptr{Cvoid}, Ptr{UInt8}, Clong, Clong, Ref{Ptr{Cvoid}}),
            ft_lib, pointer(bytes), sz, Clong(0), face_ref)
    end
    return GC.@preserve bytes @_ft_ccall(:FT_New_Memory_Face, Cint,
        (Ptr{Cvoid}, Ptr{UInt8}, Clong, Clong, Ref{Ptr{Cvoid}}),
        ft_lib, pointer(bytes), sz, Clong(0), face_ref)
end

@inline function _ft_set_pixel_sizes(pr::_FTProcs, face::Ptr{Cvoid}, px::Int)::Cint
    _FT_USE_WIN_LOADER && return ccall(pr.set_pixel_sizes, Cint, (Ptr{Cvoid}, Cuint, Cuint), face, Cuint(0), Cuint(px))
    return @_ft_ccall(:FT_Set_Pixel_Sizes, Cint, (Ptr{Cvoid}, Cuint, Cuint), face, Cuint(0), Cuint(px))
end

@inline function _ft_load_char(pr::_FTProcs, face::Ptr{Cvoid}, ch::UInt32, flags::Int32 = FT_LOAD_DEFAULT)::Cint
    _FT_USE_WIN_LOADER && return ccall(pr.load_char, Cint, (Ptr{Cvoid}, Culong, Int32), face, Culong(ch), flags)
    return @_ft_ccall(:FT_Load_Char, Cint, (Ptr{Cvoid}, Culong, Int32), face, Culong(ch), flags)
end

@inline function _ft_get_char_index(pr::_FTProcs, face::Ptr{Cvoid}, ch::UInt32)::Cuint
    _FT_USE_WIN_LOADER && return ccall(pr.get_char_index, Cuint, (Ptr{Cvoid}, Culong), face, Culong(ch))
    return @_ft_ccall(:FT_Get_Char_Index, Cuint, (Ptr{Cvoid}, Culong), face, Culong(ch))
end

@inline function _ft_render_glyph(pr::_FTProcs, slot::Ptr{Cvoid}, mode::UInt32)::Cint
    _FT_USE_WIN_LOADER && return ccall(pr.render_glyph, Cint, (Ptr{Cvoid}, UInt32), slot, mode)
    return @_ft_ccall(:FT_Render_Glyph, Cint, (Ptr{Cvoid}, UInt32), slot, mode)
end

@inline function _ft_bitmap_copy_valid(pixel_mode::UInt8, bw::Int32, rows::Int32, pitch::Int32)::Bool
    pixel_mode == FT_PIXEL_MODE_GRAY || return false
    (bw > Int32(0) && rows > Int32(0)) || return false
    return abs(pitch) >= bw
end

function _file_exists(path::String)::Bool
    fp, sz, code = _open_regular_file(path, FONT_MAX_FILE_BYTES)
    code != READ_FILE_OK && return false
    ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    return sz > 0
end

function _first_existing_font(paths)::String
    for p in paths
        _file_exists(p) && return p
    end
    return ""
end

const _PKG_ASSETS_FONTS_DIR = normpath(joinpath(@__DIR__, "..", "assets", "fonts"))

function _posix_exe_dir()::String
    @static if Sys.islinux()
        buf = Vector{UInt8}(undef, 4096)
        n = GC.@preserve buf ccall(:readlink, Cssize_t, (Cstring, Ptr{UInt8}, Csize_t),
                                  "/proc/self/exe", pointer(buf), Csize_t(length(buf)))
        if n > Cssize_t(0) && Int(n) < length(buf)
            return dirname(String(buf[1:Int(n)]))
        end
    elseif Sys.isapple()
        buf = Vector{UInt8}(undef, 4096)
        sz = Ref{UInt32}(UInt32(length(buf)))
        rc = GC.@preserve buf sz ccall(:_NSGetExecutablePath, Cint, (Ptr{UInt8}, Ref{UInt32}), pointer(buf), sz)
        if rc == Cint(0)
            z = findfirst(==(0x00), buf)
            len = z === nothing ? length(buf) : (z - 1)
            len > 0 && return dirname(abspath(String(buf[1:len])))
        end
    end
    return ""
end

function _bundled_font_path(filename::String)::String
    if _LIB_SOURCE != "system"
        p_pkg = joinpath(_PKG_ASSETS_FONTS_DIR, filename)
        _file_exists(p_pkg) && return p_pkg
    end
    exe_dir = Sys.iswindows() ? _win_exe_dir() : _posix_exe_dir()
    if !isempty(exe_dir)
        p1 = joinpath(exe_dir, "assets", "fonts", filename)
        _file_exists(p1) && return p1
        p2 = joinpath(dirname(exe_dir), "assets", "fonts", filename)
        _file_exists(p2) && return p2
    end
    p3 = joinpath(_PKG_ASSETS_FONTS_DIR, filename)
    _file_exists(p3) && return p3
    return ""
end

"""
    default_system_font_path() -> String

Return the first existing system regular TrueType font path from [`platform_regular_font_paths`](@ref),
falling back to the bundled `DejaVuSans.ttf` if none is found.
"""
function default_system_font_path()::String
    p = _first_existing_font(platform_regular_font_paths())
    return isempty(p) ? _bundled_font_path("DejaVuSans.ttf") : p
end

"""
    default_system_mono_font_path() -> String

Return the first existing system monospace TrueType font path from [`platform_mono_font_paths`](@ref),
falling back to the bundled `DejaVuSansMono.ttf` if none is found.
"""
function default_system_mono_font_path()::String
    p = _first_existing_font(platform_mono_font_paths())
    return isempty(p) ? _bundled_font_path("DejaVuSansMono.ttf") : p
end

"""
    default_system_bold_font_path() -> String

Return the first existing system bold TrueType font path from [`platform_bold_font_paths`](@ref),
falling back to [`default_system_font_path`](@ref) if none is found.
"""
function default_system_bold_font_path()::String
    p = _first_existing_font(platform_bold_font_paths())
    return isempty(p) ? default_system_font_path() : p
end

function _pack_ft_face!(pr::_FTProcs, ft_lib::Ptr{Cvoid}, path::String, base_px::Int,
                        aw::Int32, ah::Int32, pixels::Vector{UInt8},
                        metrics::Vector{GlyphMetric}, slot_offset::Int,
                        pen_x::Int32, pen_y::Int32, row_h::Int32)::Tuple{Bool, Int32, Int32, Int32, Float32}
    bytes, code = read_regular_file(path, FONT_MAX_FILE_BYTES)
    (code != READ_FILE_OK || isempty(bytes)) && return (false, pen_x, pen_y, row_h, Float32(base_px) * 0.8f0)
    # `GC.@preserve` emits llvm.julia.gc_preserve_begin/end for the whole face
    # lifetime. A local mutable wrapper is removed by SROA before FT_Done_Face,
    # which lets the GC free `bytes` while FreeType still aliases it.
    face_ref = Ref{Ptr{Cvoid}}(C_NULL)
    # `return` inside `GC.@preserve` leaves `:gc_preserve_end` unreachable, so
    # the value of the `if`/`else` is returned by the outer `return` only.
    return GC.@preserve bytes begin
        err = _ft_new_memory_face(pr, ft_lib, bytes, face_ref)
        if err != 0 || face_ref[] == C_NULL
            (false, pen_x, pen_y, row_h, Float32(base_px) * 0.8f0)
        else
            face = face_ref[]
            try
                _pack_ft_face_glyphs!(pr, face, base_px, aw, ah, pixels, metrics,
                                     slot_offset, pen_x, pen_y, row_h)
            finally
                _ft_done_face(pr, face)
            end
        end
    end
end

function _pack_ft_face_glyphs!(pr::_FTProcs, face::Ptr{Cvoid}, base_px::Int,
                               aw::Int32, ah::Int32, pixels::Vector{UInt8},
                               metrics::Vector{GlyphMetric}, slot_offset::Int,
                               pen_x::Int32, pen_y::Int32, row_h::Int32)::Tuple{Bool, Int32, Int32, Int32, Float32}
    _ft_set_pixel_sizes(pr, face, base_px)

    pad = Int32(3)
    inv_w = 1.0f0 / Float32(aw)
    inv_h = 1.0f0 / Float32(ah)
    max_ascent = Float32(base_px) * 0.8f0

    for idx in 1:GLYPH_SLOT_STRIDE
        ch = idx <= 96 ? UInt32(idx - 1 + 32) : @inbounds(ENG_UNICODE_CP[idx - 96])
        e1 = _ft_load_char(pr, face, ch, FT_LOAD_NO_BITMAP)
        e1 != 0 && continue

        slot = unsafe_load(Ptr{Ptr{Cvoid}}(face + FT_FACE_GLYPH_OFFSET))
        slot == C_NULL && continue

        # Rasterize to an anti-aliased bitmap first so FreeType's `bsdf` renderer
        # computes the SDF from the resolved non-zero winding bitmap; direct vector
        # `FT_RENDER_MODE_SDF` creates inverted interior holes at overlapping contour
        # junctions in modern variable fonts (e.g. Adwaita Sans `R`, `e`).
        _ft_render_glyph(pr, slot, FT_RENDER_MODE_NORMAL)
        e2 = _ft_render_glyph(pr, slot, FT_RENDER_MODE_SDF)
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
    procs::_FTProcs
    paths::Vector{String}
    faces::Vector{Ptr{Cvoid}}
    face_bytes::Vector{Vector{UInt8}}
    base_px::Vector{Int32}
end

const _FT_PAGER = _FtPagerPool(
    C_NULL, _FT_NULL_PROCS, fill("", 4), fill(C_NULL, 4),
    [UInt8[] for _ in 1:4], zeros(Int32, 4)
)

function _ft_drop_pager_face!(pr::_FTProcs, slot_idx::Int)::Nothing
    face = _FT_PAGER.faces[slot_idx]
    if face != C_NULL
        _ft_done_face(pr, face)
        _FT_PAGER.faces[slot_idx] = C_NULL
    end
    # Drop the font bytes only after FT_Done_Face. FreeType aliases this buffer.
    _FT_PAGER.face_bytes[slot_idx] = UInt8[]
    return nothing
end

function _ft_pager_face(path::String, slot_idx::Int, base_px::Int32)::Ptr{Cvoid}
    (slot_idx < 1 || slot_idx > length(_FT_PAGER.faces) || ncodeunits(path) == 0) && return C_NULL
    if _FT_PAGER.ft_lib == C_NULL
        pr0 = _FT_USE_WIN_LOADER ? _ft_load_win_procs() : _FT_NULL_PROCS
        lib_ref = Ref{Ptr{Cvoid}}(C_NULL)
        if _ft_init(pr0, lib_ref) != 0
            _ft_close_win_procs(pr0)
            return C_NULL
        end
        ft_lib = lib_ref[]
        try
            _ft_check_library_version(pr0, ft_lib)
        catch e
            _ft_done(pr0, ft_lib)
            _ft_close_win_procs(pr0)
            e isa ErrorException || rethrow()
            return C_NULL
        end
        _FT_PAGER.procs = pr0
        _FT_PAGER.ft_lib = ft_lib
    end
    pr = _FT_PAGER.procs
    if _FT_PAGER.paths[slot_idx] == path && _FT_PAGER.faces[slot_idx] != C_NULL
        if _FT_PAGER.base_px[slot_idx] != base_px
            _ft_set_pixel_sizes(pr, _FT_PAGER.faces[slot_idx], Int(base_px))
            _FT_PAGER.base_px[slot_idx] = base_px
        end
        return _FT_PAGER.faces[slot_idx]
    end
    _ft_drop_pager_face!(pr, slot_idx)
    bytes, code = read_regular_file(path, FONT_MAX_FILE_BYTES)
    (code != READ_FILE_OK || isempty(bytes)) && return C_NULL
    _FT_PAGER.face_bytes[slot_idx] = bytes
    fref = Ref{Ptr{Cvoid}}(C_NULL)
    err = _ft_new_memory_face(pr, _FT_PAGER.ft_lib, _FT_PAGER.face_bytes[slot_idx], fref)
    if err != 0 || fref[] == C_NULL
        _FT_PAGER.face_bytes[slot_idx] = UInt8[]
        return C_NULL
    end
    _ft_set_pixel_sizes(pr, fref[], Int(base_px))
    _FT_PAGER.faces[slot_idx] = fref[]
    _FT_PAGER.paths[slot_idx] = path
    _FT_PAGER.base_px[slot_idx] = base_px
    return _FT_PAGER.faces[slot_idx]
end

function _page_fallback_qmark!(atlas::SDFFontAtlas, cp::UInt32, slot::UInt8)::Int32
    atlas.cache.count >= Int32(DYN_GLYPH_CAP) && return Int32(0)
    q = glyph_metric(atlas, UInt8('?'), slot)
    return _dyn_cache_insert!(atlas.cache, cp, slot, q)
end

# Check coverage before loading a glyph. FreeType can otherwise render
# the face's missing-glyph box as if the requested character were present.
@inline function _face_with_glyph(path::String, index::Int, px::Int32, cp::UInt32)
    face = _ft_pager_face(path, index, px)
    face == C_NULL && return C_NULL
    return _ft_get_char_index(_FT_PAGER.procs, face, cp) == 0 ? C_NULL : face
end

function _dynamic_face(c::DynamicGlyphCache, sidx::Int, px::Int32, cp::UInt32)
    face = _face_with_glyph(c.face_paths[sidx], sidx, px, cp)
    if face == C_NULL && sidx != 1
        face = _face_with_glyph(c.face_paths[1], 1, px, cp)
    end
    return face == C_NULL ? _face_with_glyph(c.fallback_path, 4, px, cp) : face
end

function _page_dynamic_glyph!(atlas::SDFFontAtlas, cp::UInt32, slot::UInt8)::Int32
    c = atlas.cache
    c.count >= Int32(DYN_GLYPH_CAP) && return Int32(0)

    bpx = unsafe_trunc(Int32, round(atlas.base_px))
    sidx = Int(slot & 0x03) + 1
    face = _dynamic_face(c, sidx, bpx, cp)
    pr = _FT_PAGER.procs
    face == C_NULL && return _page_fallback_qmark!(atlas, cp, slot)
    _ft_load_char(pr, face, cp, FT_LOAD_NO_BITMAP) != 0 &&
        return _page_fallback_qmark!(atlas, cp, slot)
    gslot = unsafe_load(Ptr{Ptr{Cvoid}}(face + FT_FACE_GLYPH_OFFSET))
    gslot == C_NULL && return _page_fallback_qmark!(atlas, cp, slot)
    _ft_render_glyph(pr, gslot, FT_RENDER_MODE_NORMAL)
    _ft_render_glyph(pr, gslot, FT_RENDER_MODE_SDF) != 0 &&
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

function _page_r8_glyph!(atlas::SDFFontAtlas, code::UInt8, slot::UInt8, px::Int32)::Int32
    r8 = atlas.cache.r8
    r8.count >= Int32(R8_GLYPH_CAP) && return Int32(0)
    cp, fslot, ok = _r8_decode_code_slot(atlas, code, slot)
    ok || return Int32(0)

    sidx = Int(fslot & 0x03) + 1
    face = _dynamic_face(atlas.cache, sidx, px, cp)
    face == C_NULL && return Int32(0)
    pr = _FT_PAGER.procs
    _ft_load_char(pr, face, cp, FT_LOAD_NO_BITMAP | FT_LOAD_TARGET_LIGHT) != 0 && return Int32(0)
    gslot = unsafe_load(Ptr{Ptr{Cvoid}}(face + FT_FACE_GLYPH_OFFSET))
    gslot == C_NULL && return Int32(0)
    _ft_render_glyph(pr, gslot, FT_RENDER_MODE_NORMAL) != 0 && return Int32(0)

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
        return _r8_cache_insert!(r8, code, slot, px, m)
    end
    _ft_bitmap_copy_valid(pixel_mode, bw, rows, pitch) || return Int32(0)

    if isempty(r8.pixels)
        r8.pixels = zeros(UInt8, Int(r8.width) * Int(r8.height))
    end

    pad = Int32(1)
    if bw > r8.width - Int32(1) - pad || rows > r8.height - Int32(1) - pad
        return Int32(0)
    end
    new_x = r8.pen_x
    new_y = r8.pen_y
    new_rh = r8.row_h
    if new_x < Int32(0) || new_y < Int32(0) || new_rh < Int32(0) || new_x > r8.width || new_y > r8.height
        return Int32(0)
    end
    if new_x + bw + pad > r8.width
        new_x = Int32(1)
        new_y += new_rh + pad
        new_rh = Int32(0)
    end
    if new_x < Int32(0) || new_y < Int32(0) || new_x + bw + pad > r8.width || new_y + rows + pad > r8.height
        return Int32(0)
    end
    max_dst = Int(new_y + rows - Int32(1)) * Int(r8.width) + Int(new_x + bw)
    max_dst > length(r8.pixels) && return Int32(0)

    abs_pitch = abs(pitch)
    @inbounds for r in Int32(0):(rows - Int32(1))
        src_row = pitch >= Int32(0) ? r : (rows - Int32(1) - r)
        dst_off = Int(new_y + r) * Int(r8.width) + Int(new_x)
        src_off = Int(src_row) * Int(abs_pitch)
        for col_i in Int32(0):(bw - Int32(1))
            r8.pixels[dst_off + Int(col_i) + 1] = unsafe_load(buf + src_off + Int(col_i))
        end
    end

    inv_w = 1.0f0 / Float32(r8.width)
    inv_h = 1.0f0 / Float32(r8.height)
    m = GlyphMetric(
        Float32(new_x) * inv_w, Float32(new_y) * inv_h,
        Float32(new_x + bw) * inv_w, Float32(new_y + rows) * inv_h,
        new_x, new_y, bw, rows, bleft, btop, adv_px, true, 0x00, 0x00, 0x00
    )
    if r8.dirty_h == Int32(0)
        r8.dirty_x = Int32(0)
        r8.dirty_y = new_y
        r8.dirty_w = r8.width
        r8.dirty_h = rows
    else
        y0 = min(r8.dirty_y, new_y)
        y1 = max(r8.dirty_y + r8.dirty_h, new_y + rows)
        r8.dirty_y = y0
        r8.dirty_h = y1 - y0
    end
    r8.dirty_version += UInt32(1)
    r8.pen_x = new_x + bw + pad
    r8.pen_y = new_y
    r8.row_h = max(new_rh, rows)
    return _r8_cache_insert!(r8, code, slot, px, m)
end

"""
    load_sdf_font(path::String; base_px = 40, atlas_size = 1536, mono_path = default_system_mono_font_path(), bold_path = default_system_bold_font_path(), fallback_path = "", use_cache = true) -> SDFFontAtlas

Load TrueType Regular/Mono/Bold faces via FreeType 2 (`FT_New_Memory_Face` on bytes read
from a regular file), rasterize signed-distance-field glyphs into an [`SDFFontAtlas`](@ref),
and optionally cache the result on disk (`SGF2` format).
For dynamically paged Unicode characters missing from the requested face and
the regular face, try `fallback_path` before substituting a question mark.
This leaves the prepacked ASCII and engineering symbols unchanged.

Returns [`empty_sdf_atlas`](@ref) if `path` is missing, not a regular file, or larger than 64 MiB.
FIFOs and other non-regular paths fail immediately instead of blocking.

Throws an `ErrorException` naming the found version and library path if the loaded FreeType is not
version 2.x (struct offsets are only validated for FreeType 2); override `FreeType2_jll` via
`Preferences.jl` (`libfreetype_path`) or, in `lib_source = "system"` Windows `--trim=safe` builds,
set `STRATA_LIBFREETYPE` to the absolute path of a FreeType 2.x library.
"""
function load_sdf_font(path::String; base_px::Int = 40, atlas_size::Int = 1536,
                       mono_path::String = default_system_mono_font_path(),
                       bold_path::String = default_system_bold_font_path(),
                       fallback_path::String = "", use_cache::Bool = true)::SDFFontAtlas
    atlas = _load_sdf_font_impl(path, base_px, atlas_size, mono_path, bold_path, use_cache,
                                _ft_library_version, "")
    # The disk cache holds only static glyphs. Dynamic coverage is per atlas.
    atlas.loaded && (atlas.cache.fallback_path = fallback_path)
    return atlas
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

    pr = _FT_USE_WIN_LOADER ? _ft_load_win_procs() : _FT_NULL_PROCS
    try
        lib_ref = Ref{Ptr{Cvoid}}(C_NULL)
        err = _ft_init(pr, lib_ref)
        err != 0 && return empty_sdf_atlas()
        ft_lib = lib_ref[]

        try
            resolved_path = isempty(lib_path_override) ? _ft_loaded_lib_path(pr) : lib_path_override
            _ft_check_library_version(pr, ft_lib, version_fn, resolved_path)
        catch
            _ft_done(pr, ft_lib)
            rethrow()
        end

        pixels = zeros(UInt8, Int(aw) * Int(ah))
        metrics = Vector{GlyphMetric}(undef, GLYPH_TOTAL_METRICS)
        @inbounds for i in 1:GLYPH_TOTAL_METRICS
            metrics[i] = _empty_metric()
        end

        ok_prop, pen_x, pen_y, row_h, max_ascent = _pack_ft_face!(
            pr, ft_lib, path, base_px, aw, ah, pixels, metrics, 0, Int32(2), Int32(2), Int32(0)
        )
        if !ok_prop
            _ft_done(pr, ft_lib)
            return empty_sdf_atlas()
        end

        ok_mono, pen_x, pen_y, row_h, _ = _pack_ft_face!(
            pr, ft_lib, mono_path, base_px, aw, ah, pixels, metrics, GLYPH_SLOT_STRIDE, pen_x, pen_y, row_h
        )

        ok_bold, pen_x, pen_y, row_h, _ = _pack_ft_face!(
            pr, ft_lib, bold_path, base_px, aw, ah, pixels, metrics, 2 * GLYPH_SLOT_STRIDE, pen_x, pen_y, row_h
        )

        _ft_done(pr, ft_lib)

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
    finally
        _ft_close_win_procs(pr)
    end
end

"""
    bake_atlas(path::String, base_px::Int, charset::AbstractString; atlas_size = 1536,
               mono_path = default_system_mono_font_path(), bold_path = default_system_bold_font_path(), fallback_path = "")

Bake the standard glyphs plus the characters in `charset` for each available
font slot. Return `(meta, pixels)` for [`load_atlas`](@ref). Run this step
on a machine with FreeType. Up to 512 additional character and slot pairs
fit in the dynamic cache. Glyphs from `fallback_path` are baked into the pixels.
"""
function bake_atlas(path::String, base_px::Int, charset::AbstractString;
                    atlas_size::Int = 1536, mono_path::String = default_system_mono_font_path(),
                    bold_path::String = default_system_bold_font_path(),
                    fallback_path::String = "")
    base_px > 0 && atlas_size > 0 || throw(ArgumentError("atlas dimensions must be positive"))
    atlas = load_sdf_font(path; base_px, atlas_size, mono_path, bold_path, fallback_path, use_cache = false)
    atlas.loaded || throw(ArgumentError("could not bake the requested font"))
    extra = Tuple{GlyphKey, GlyphMetric}[]
    for ch in charset
        cp = UInt32(ch)
        (cp <= 0x7f || _eng_codepoint_to_code(cp) != UInt8('?')) && continue
        for slot in UInt8(FONT_REGULAR):UInt8(FONT_BOLD)
            slot == UInt8(FONT_MONO) && !atlas.mono_loaded && continue
            slot == UInt8(FONT_BOLD) && !atlas.bold_loaded && continue
            _dyn_cache_lookup(atlas.cache, cp, slot) > 0 && continue
            metric = ensure_glyph!(atlas, cp, slot)
            _dyn_cache_lookup(atlas.cache, cp, slot) > 0 ||
                throw(ArgumentError("atlas glyph capacity exceeded"))
            push!(extra, (GlyphKey(cp, slot, 0x00, 0x00, 0x00), metric))
        end
    end
    meta = AtlasMetadata(atlas.width, atlas.height, atlas.base_px, atlas.spread_px,
                         atlas.ascent, atlas.line_height, atlas.mono_loaded, atlas.bold_loaded,
                         atlas.metrics, extra)
    return meta, atlas.pixels
end
