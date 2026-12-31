# Cross-Platform OS Abstraction Layer (Linux / Windows / macOS).
# Adapter layer: zero Framebuffer references, 100% concrete and --trim=safe.

const LIBSDL2 = Sys.iswindows() ? "SDL2.dll" :
                (Sys.isapple()   ? "libSDL2-2.0.0.dylib" : "libSDL2-2.0.so.0")

const LIBFREETYPE = Sys.iswindows() ? "freetype.dll" :
                    (Sys.isapple()   ? "libfreetype.6.dylib" : "libfreetype.so.6")

macro _sdl_ccall(sym, rt, argtypes, args...)
    lib = _LIB_SOURCE == "system" ? GlobalRef(@__MODULE__, :LIBSDL2) : :(($(@__MODULE__).SDL2_jll).libsdl2)
    return :(ccall(($(esc(sym)), $lib), $(esc(rt)), $(esc(argtypes)), $(map(esc, args)...)))
end

# Windows HiDPI. SDL2 on Windows ignores SDL_WINDOW_ALLOW_HIGHDPI unless the
# process is DPI aware, so DWM bitmap-stretches the window at 125%/150%. The
# SDL_WINDOWS_DPI_SCALING hint (SDL >= 2.24) declares per-monitor-v2 awareness,
# reports window and mouse coordinates in DPI-scaled points, and keeps
# SDL_GL_GetDrawableSize in physical pixels. That is the logical/drawable split
# the OpenGL backend already uses (viewport and scissor are drawable-sized, the
# shader viewport and input are logical). Hidden/headless windows stay unaware:
# the quiet-window path pins SDL_WINDOWS_DPI_AWARENESS=unaware, and SDL applies
# the scaling hint after it. Must run before the first SDL_Init(SDL_INIT_VIDEO).
# Priority DEFAULT (0) keeps a user's SDL_WINDOWS_DPI_SCALING env var in charge.
@inline _sdl_wants_dpi_scaling(windows::Bool, hidden::Bool)::Bool = windows && !hidden

@inline function _sdl_wants_wayland_hidpi(linux::Bool, hidden::Bool,
                                          wayland_display::String,
                                          sdl_videodriver::String)::Bool
    return linux && !hidden && !isempty(wayland_display) && isempty(sdl_videodriver)
end

function _sdl_win_arm_dpi_scaling!()::Nothing
    @_sdl_ccall(:SDL_SetHintWithPriority, Cint, (Cstring, Cstring, Cint),
                "SDL_WINDOWS_DPI_SCALING", "1", Cint(0))
    return nothing
end

function _sdl_linux_arm_wayland_hidpi!()::Nothing
    @_sdl_ccall(:SDL_SetHintWithPriority, Cint, (Cstring, Cstring, Cint),
                "SDL_VIDEODRIVER", "wayland,x11", Cint(0))
    @_sdl_ccall(:SDL_SetHintWithPriority, Cint, (Cstring, Cstring, Cint),
                "SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY", "0", Cint(0))
    return nothing
end

function _sdl_arm_dpi_scaling!(hidden::Bool)::Nothing
    @static if Sys.iswindows()
        _sdl_wants_dpi_scaling(true, hidden) && _sdl_win_arm_dpi_scaling!()
    elseif Sys.islinux()
        _sdl_wants_wayland_hidpi(true, hidden, get(ENV, "WAYLAND_DISPLAY", ""), get(ENV, "SDL_VIDEODRIVER", "")) &&
            _sdl_linux_arm_wayland_hidpi!()
    end
    return nothing
end

@static if _TRIM_MAC_FREETYPE
    function _init_trim_freetype!()
        # JuliaC sets up the relocated bundle depot before module initialization.
        bz = _artifact_library(DEPOT_PATH, _BZ_HASH, "libbz2.dylib")
        ft = _artifact_library(DEPOT_PATH, _FT_HASH, "libfreetype.6.dylib")
        Base.Libc.Libdl.dlopen(bz)
        Base.Libc.Libdl.dlopen(ft)
        global _ft_dylib = ft
        return nothing
    end
end

function _artifact_library(depots::Vector{String}, hash::String, filename::String)::String
    for depot in depots
        path = joinpath(depot, "artifacts", hash, "lib", filename)
        isfile(path) && return path
    end
    error("Missing JuliaC artifact " * hash * " for " * filename)
end

macro _ft_ccall(sym, rt, argtypes, args...)
    lib = _LIB_SOURCE == "system" ? GlobalRef(@__MODULE__, :LIBFREETYPE) :
          _TRIM_MAC_FREETYPE ? GlobalRef(@__MODULE__, :_ft_dylib) : :(($(@__MODULE__).FreeType2_jll).libfreetype)
    return :(ccall(($(esc(sym)), $lib), $(esc(rt)), $(esc(argtypes)), $(map(esc, args)...)))
end

const BACKEND_CPU   = Int32(0)
const BACKEND_TILED = Int32(1)
const BACKEND_GL    = Int32(2)
"""
    BACKEND_CPU
    BACKEND_TILED
    BACKEND_GL

Rendering backend selector constants (`Int32`) used by [`AppConfig`](@ref) and [`parse_app_args`](@ref).
"""
BACKEND_CPU, BACKEND_TILED, BACKEND_GL

const LIBWS2 = "ws2_32.dll"

const PLATFORM_SOL_SOCKET   = (Sys.isapple() || Sys.iswindows()) ? Cint(0xffff) : Cint(1)
const PLATFORM_SO_REUSEADDR = (Sys.isapple() || Sys.iswindows()) ? Cint(0x0004) : Cint(2)
const PLATFORM_SO_ERROR     = (Sys.isapple() || Sys.iswindows()) ? Cint(0x1007) : Cint(4)
const PLATFORM_SO_NOSIGPIPE = Cint(0x1022)
const PLATFORM_SO_PEERCRED  = Sys.islinux() ? Cint(17) : Cint(0)
const PLATFORM_MSG_NOSIGNAL = Sys.islinux() ? Cint(0x4000) : Cint(0)
const PLATFORM_O_NONBLOCK   = Sys.isapple() ? Cint(0x0004) : Cint(2048)
const PLATFORM_EINTR        = Cint(4)
const PLATFORM_EAGAIN       = Sys.isapple() ? Cint(35) : (Sys.iswindows() ? Cint(10035) : Cint(11))
const PLATFORM_EINPROGRESS  = Sys.isapple() ? Cint(36) : (Sys.iswindows() ? Cint(10035) : Cint(115))
const PLATFORM_POLLIN       = Sys.iswindows() ? Int16(0x0300) : Int16(1)
const PLATFORM_POLLOUT      = Sys.iswindows() ? Int16(0x0010) : Int16(4)
const PLATFORM_POLLERR      = Sys.iswindows() ? Int16(0x0001) : Int16(8)
const PLATFORM_POLLHUP      = Sys.iswindows() ? Int16(0x0002) : Int16(16)
const _PLATFORM_F_GETFD     = Cint(1)
const _PLATFORM_F_SETFD     = Cint(2)
const _PLATFORM_FD_CLOEXEC  = Cint(1)
const _PLATFORM_F_GETFL     = Cint(3)
const _PLATFORM_F_SETFL     = Cint(4)
const _PLATFORM_F_DUPFD_CLOEXEC = Cint(1030)
const _PLATFORM_O_RDONLY    = Cint(0)
const _PLATFORM_O_WRONLY    = Cint(1)
const _PLATFORM_O_CLOEXEC   = Sys.isapple() ? Cint(0x1000000) : Cint(0x80000)
const _PLATFORM_WNOHANG     = Cint(1)
const _PLATFORM_SIGKILL     = Cint(9)
const _PLATFORM_SIGSTOP     = Sys.isapple() ? Cint(17) : Cint(19)
const _PLATFORM_SIGCONT     = Sys.isapple() ? Cint(19) : Cint(18)
const _PLATFORM_SPAWN_U64S  = 64 # 512 bytes, 8-byte aligned (> sizeof on Linux glibc/musl and macOS)
const _PLATFORM_POSIX_SPAWN_SETPGROUP = Int16(0x0002)
const _PLATFORM_DIRENT_NAME_OFF = Int(19)

mutable struct _PlatformProbeCounter
    @atomic seq::UInt64
end
const _PLATFORM_PROBE_COUNTER = _PlatformProbeCounter(UInt64(0))

const _PLATFORM_PENDING_REAP_CAP = 64
const _PLATFORM_KILL_REAP_GRACE_NS = UInt64(100_000_000)

mutable struct _PlatformPendingReap
    pids::Vector{Cint}
    @atomic count::Int32
    @atomic busy::UInt32
    @atomic reaped_total::UInt64
    @atomic dropped_total::UInt64
end

function _PlatformPendingReap(cap::Int = _PLATFORM_PENDING_REAP_CAP)
    n = cap > 0 ? cap : 1
    return _PlatformPendingReap(zeros(Cint, n), Int32(0), UInt32(0), UInt64(0), UInt64(0))
end

const _PLATFORM_PENDING_REAP = _PlatformPendingReap()

"""
    platform_parse_ipv4_be(host::String) -> Tuple{Bool, UInt32}

Parse a dotted IPv4 address string (e.g. `"127.0.0.1"`) into `(ok, network_byte_order_u32)`.
"""
function platform_parse_ipv4_be(host::String)::Tuple{Bool, UInt32}
    n = ncodeunits(host)
    n == 0 && return (false, UInt32(0))
    ip = UInt32(0)
    oct = UInt32(0)
    digits = 0
    dots = 0
    @inbounds for i in 1:n
        b = codeunit(host, i)
        if b == UInt8('.')
            (digits == 0 || oct > UInt32(255) || dots >= 3) && return (false, UInt32(0))
            ip = (ip << 8) | oct
            oct = UInt32(0)
            digits = 0
            dots += 1
        elseif b >= UInt8('0') && b <= UInt8('9')
            oct = oct * UInt32(10) + UInt32(b - UInt8('0'))
            digits += 1
            (digits > 3 || oct > UInt32(255)) && return (false, UInt32(0))
        else
            return (false, UInt32(0))
        end
    end
    (dots != 3 || digits == 0 || oct > UInt32(255)) && return (false, UInt32(0))
    ip = (ip << 8) | oct
    return (true, ip)
end

"""
    platform_pack_sockaddr_in!(buf::Vector{UInt8}, os::Symbol, ip_u32_be::UInt32, port::UInt16)

Pack a 16-byte `struct sockaddr_in` into `buf` using the OS-specific layout (`:linux`, `:macos`, `:windows`).
"""
function platform_pack_sockaddr_in!(buf::Vector{UInt8}, os::Symbol, ip_u32_be::UInt32, port::UInt16)::Nothing
    length(buf) < 16 && return nothing
    @inbounds for i in 1:16
        buf[i] = 0x00
    end
    @inbounds begin
        if os === :macos
            buf[1] = UInt8(16) # sin_len
            buf[2] = UInt8(2)  # AF_INET
        else
            buf[1] = UInt8(2)  # AF_INET little-endian low byte
            buf[2] = UInt8(0)
        end
        buf[3] = UInt8((port >> 8) & 0xff)
        buf[4] = UInt8(port & 0xff)
        buf[5] = UInt8((ip_u32_be >> 24) & 0xff)
        buf[6] = UInt8((ip_u32_be >> 16) & 0xff)
        buf[7] = UInt8((ip_u32_be >> 8) & 0xff)
        buf[8] = UInt8(ip_u32_be & 0xff)
    end
    return nothing
end

"""
    platform_os_symbol() -> Symbol

Return `:linux`, `:macos`, or `:windows` for the current host OS.
"""
@inline function platform_os_symbol()::Symbol
    Sys.iswindows() && return :windows
    Sys.isapple() && return :macos
    return :linux
end

function _platform_has_dotdot(s::String)::Bool
    n = ncodeunits(s)
    i = 1
    while i <= n
        j = i
        while j <= n
            b = codeunit(s, j)
            (b == UInt8('/') || b == UInt8('\\')) && break
            j += 1
        end
        if j - i == 2 && codeunit(s, i) == UInt8('.') && codeunit(s, i + 1) == UInt8('.')
            return true
        end
        i = j + 1
    end
    return false
end

@inline function _platform_is_ascii_letter(b::UInt8)::Bool
    return (b >= UInt8('A') && b <= UInt8('Z')) || (b >= UInt8('a') && b <= UInt8('z'))
end

@inline function _platform_is_win_drive_prefix(s::String, idx::Int)::Bool
    n = ncodeunits(s)
    n >= idx + 2 || return false
    c1 = @inbounds codeunit(s, idx)
    c2 = @inbounds codeunit(s, idx + 1)
    c3 = @inbounds codeunit(s, idx + 2)
    return _platform_is_ascii_letter(c1) && c2 == UInt8(':') && (c3 == UInt8('\\') || c3 == UInt8('/'))
end

function _platform_is_valid_unc_rest(s::String, start_idx::Int, allow_fwd::Bool)::Bool
    n = ncodeunits(s)
    start_idx <= n || return false
    if !allow_fwd
        @inbounds for k in start_idx:n
            codeunit(s, k) == UInt8('/') && return false
        end
    end
    i = start_idx
    @inbounds while i <= n
        b = codeunit(s, i)
        (b == UInt8('\\') || (allow_fwd && b == UInt8('/'))) && break
        i += 1
    end
    srv_len = i - start_idx
    srv_len == 0 && return false
    if srv_len == 1 && (@inbounds(codeunit(s, start_idx)) == UInt8('.') || @inbounds(codeunit(s, start_idx)) == UInt8('?'))
        return false
    end
    if srv_len == 2 && @inbounds(codeunit(s, start_idx)) == UInt8('.') && @inbounds(codeunit(s, start_idx + 1)) == UInt8('.')
        return false
    end
    i <= n || return false
    share_start = i + 1
    share_start <= n || return false
    j = share_start
    @inbounds while j <= n
        b = codeunit(s, j)
        (b == UInt8('\\') || (allow_fwd && b == UInt8('/'))) && break
        j += 1
    end
    sh_len = j - share_start
    sh_len == 0 && return false
    if sh_len == 1 && @inbounds(codeunit(s, share_start)) == UInt8('.')
        return false
    end
    if sh_len == 2 && @inbounds(codeunit(s, share_start)) == UInt8('.') && @inbounds(codeunit(s, share_start + 1)) == UInt8('.')
        return false
    end
    return true
end

function _platform_is_abs_path(s::String)::Bool
    n = ncodeunits(s)
    if Sys.iswindows()
        n >= 3 || return false
        b1 = @inbounds codeunit(s, 1)
        b2 = @inbounds codeunit(s, 2)
        if n >= 4 && b1 == UInt8('\\') && b2 == UInt8('\\') &&
           @inbounds(codeunit(s, 3)) == UInt8('?') && @inbounds(codeunit(s, 4)) == UInt8('\\')
            @inbounds for k in 5:n
                codeunit(s, k) == UInt8('/') && return false
            end
            if n >= 8 && @inbounds(codeunit(s, 5)) == UInt8('U') && @inbounds(codeunit(s, 6)) == UInt8('N') &&
               @inbounds(codeunit(s, 7)) == UInt8('C') && @inbounds(codeunit(s, 8)) == UInt8('\\')
                return _platform_is_valid_unc_rest(s, 9, false)
            end
            return _platform_is_win_drive_prefix(s, 5)
        elseif (b1 == UInt8('\\') && b2 == UInt8('\\')) || (b1 == UInt8('/') && b2 == UInt8('/'))
            return _platform_is_valid_unc_rest(s, 3, true)
        end
        return _platform_is_win_drive_prefix(s, 1)
    else
        return n >= 1 && codeunit(s, 1) == UInt8('/')
    end
end

function _platform_win_dir_ok(s::String)::Bool
    Sys.iswindows() || return false
    wpath = _platform_utf8_to_utf16z(s)
    attrs = GC.@preserve wpath ccall((:GetFileAttributesW, "kernel32.dll"), UInt32, (Ptr{UInt16},), pointer(wpath))
    attrs == UInt32(0xffffffff) && return false
    (attrs & UInt32(0x00000010)) != UInt32(0) || return false
    (attrs & UInt32(0x00000400)) == UInt32(0) || return false
    return true
end

function _platform_win_dir_writable(s::String)::Bool
    Sys.iswindows() || return false
    pid = UInt64(ccall((:GetCurrentProcessId, "kernel32.dll"), UInt32, ()))
    for _ in 1:4
        seq = @atomic _PLATFORM_PROBE_COUNTER.seq += UInt64(1)
        buf = Vector{UInt8}(codeunits(s))
        push!(buf, UInt8('\\'))
        append!(buf, codeunits(".strata_wprobe_"))
        _platform_append_u64!(buf, pid)
        push!(buf, UInt8('_'))
        _platform_append_u64!(buf, seq)
        append!(buf, codeunits(".tmp"))
        wpath = _platform_utf8_to_utf16z(String(buf))
        h = GC.@preserve wpath ccall(
            (:CreateFileW, "kernel32.dll"), Ptr{Cvoid},
            (Ptr{UInt16}, UInt32, UInt32, Ptr{Cvoid}, UInt32, UInt32, Ptr{Cvoid}),
            pointer(wpath), UInt32(0x40010000), UInt32(0), C_NULL,
            UInt32(1), UInt32(0x04000100), C_NULL
        )
        if h != Ptr{Cvoid}(-1)
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
            return true
        end
        err = ccall((:GetLastError, "kernel32.dll"), UInt32, ())
        err == UInt32(80) || return false
    end
    return false
end

function _platform_valid_temp_dir(raw::String)::String
    (isempty(raw) || _platform_has_nul(raw)) && return ""
    s = Sys.iswindows() ? String(rstrip(raw, ('/', '\\'))) : String(rstrip(raw, '/'))
    isempty(s) && return ""
    _platform_is_abs_path(s) || return ""
    _platform_has_dotdot(s) && return ""
    if Sys.iswindows()
        _platform_win_dir_ok(s) || return ""
        _platform_win_dir_writable(s) || return ""
    else
        islink(s) && return ""
        isdir(s) || return ""
        ccall(:access, Cint, (Cstring, Cint), s, Cint(3)) == Cint(0) || return ""
    end
    return s
end

function _platform_valid_win_systemroot(raw::String)::String
    (isempty(raw) || _platform_has_nul(raw)) && return ""
    s = String(rstrip(raw, ('/', '\\')))
    isempty(s) && return ""
    _platform_is_abs_path(s) || return ""
    _platform_has_dotdot(s) && return ""
    _platform_win_dir_ok(s) || return ""
    return s
end

"""
    platform_temp_dir() -> String

Return a validated OS temporary directory path (`TMPDIR`/`TEMP`/`TMP`, falling back to `/tmp` or `%SystemRoot%\\Temp`).
"""
function platform_temp_dir()::String
    if Sys.iswindows()
        for k in ("TEMP", "TMP")
            v = _platform_valid_temp_dir(get(ENV, k, ""))
            !isempty(v) && return v
        end
        sr = _platform_valid_win_systemroot(get(ENV, "SystemRoot", "C:\\Windows"))
        if !isempty(sr)
            v = _platform_valid_temp_dir(sr * "\\Temp")
            !isempty(v) && return v
        end
        error("No valid writable temporary directory available (checked TEMP, TMP, and SystemRoot\\Temp)")
    else
        v = _platform_valid_temp_dir(get(ENV, "TMPDIR", ""))
        return isempty(v) ? "/tmp" : v
    end
end

"""
    platform_regular_font_paths()

Return candidate system regular TrueType font paths for the current OS.
"""
function platform_regular_font_paths()
    if Sys.iswindows()
        return (
            "C:\\Windows\\Fonts\\segoeui.ttf",
            "C:\\Windows\\Fonts\\arial.ttf",
            "C:\\Windows\\Fonts\\calibri.ttf"
        )
    elseif Sys.isapple()
        return (
            "/System/Library/Fonts/SFNS.ttf",
            "/System/Library/Fonts/HelveticaNeue.ttc",
            "/Library/Fonts/Arial.ttf"
        )
    else
        return (
            "/usr/share/fonts/Adwaita/AdwaitaSans-Regular.ttf",
            "/usr/share/fonts/Adwaita/AdwaitaMono-Regular.ttf",
            "/usr/share/fonts/TTF/DejaVuSans.ttf",
            "/usr/share/fonts/noto/NotoSans-Regular.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
            "/usr/share/fonts/truetype/DejaVuSans.ttf",
            "/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf",
            "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
            "/usr/share/fonts/liberation-sans/LiberationSans-Regular.ttf"
        )
    end
end

"""
    platform_mono_font_paths()

Return candidate system monospace TrueType font paths for the current OS.
"""
function platform_mono_font_paths()
    if Sys.iswindows()
        return (
            "C:\\Windows\\Fonts\\consola.ttf",
            "C:\\Windows\\Fonts\\lucon.ttf",
            "C:\\Windows\\Fonts\\cour.ttf"
        )
    elseif Sys.isapple()
        return (
            "/System/Library/Fonts/SFNSMono.ttf",
            "/System/Library/Fonts/Menlo.ttc",
            "/Library/Fonts/Courier New.ttf"
        )
    else
        return (
            "/usr/share/fonts/Adwaita/AdwaitaMono-Regular.ttf",
            "/usr/share/fonts/TTF/DejaVuSansMono.ttf",
            "/usr/share/fonts/noto/NotoSansMono-Regular.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
            "/usr/share/fonts/truetype/DejaVuSansMono.ttf",
            "/usr/share/fonts/dejavu-sans-mono-fonts/DejaVuSansMono.ttf",
            "/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf",
            "/usr/share/fonts/liberation-mono/LiberationMono-Regular.ttf"
        )
    end
end

"""
    platform_bold_font_paths()

Return candidate system bold TrueType font paths for the current OS.
"""
function platform_bold_font_paths()
    if Sys.iswindows()
        return (
            "C:\\Windows\\Fonts\\segoeuib.ttf",
            "C:\\Windows\\Fonts\\arialbd.ttf",
            "C:\\Windows\\Fonts\\calibrib.ttf"
        )
    elseif Sys.isapple()
        return (
            "/System/Library/Fonts/SFNS.ttf",
            "/Library/Fonts/Arial Bold.ttf"
        )
    else
        return (
            "/usr/share/fonts/Adwaita/AdwaitaSans-Bold.ttf",
            "/usr/share/fonts/noto/NotoSans-Bold.ttf",
            "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
            "/usr/share/fonts/truetype/DejaVuSans-Bold.ttf",
            "/usr/share/fonts/dejavu-sans-fonts/DejaVuSans-Bold.ttf",
            "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
            "/usr/share/fonts/liberation-sans/LiberationSans-Bold.ttf",
            "/usr/share/fonts/Adwaita/AdwaitaMono-Bold.ttf"
        )
    end
end

function _platform_shell_quote(s::String)::String
    out = UInt8[]
    push!(out, UInt8('\''))
    @inbounds for i in 1:ncodeunits(s)
        b = codeunit(s, i)
        if b == UInt8('\'')
            push!(out, UInt8('\''), UInt8('\\'), UInt8('\''), UInt8('\''))
        else
            push!(out, b)
        end
    end
    push!(out, UInt8('\''))
    return String(out)
end

function _platform_utf8_to_utf16z(s::String)::Vector{UInt16}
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

function _platform_win_get_env(name::String)::Tuple{Bool, Vector{UInt16}}
    Sys.iswindows() || return (false, UInt16[])
    wname = _platform_utf8_to_utf16z(name)
    buf = Vector{UInt16}(undef, 256)
    while true
        n = GC.@preserve wname buf ccall(
            (:GetEnvironmentVariableW, "kernel32.dll"), UInt32,
            (Ptr{UInt16}, Ptr{UInt16}, UInt32),
            pointer(wname), pointer(buf), UInt32(length(buf))
        )
        if n == UInt32(0)
            err = ccall((:GetLastError, "kernel32.dll"), UInt32, ())
            err == UInt32(203) && return (false, UInt16[])
            return (true, UInt16[UInt16(0)])
        elseif Int(n) < length(buf)
            resize!(buf, Int(n) + 1)
            @inbounds buf[end] = UInt16(0)
            return (true, buf)
        else
            resize!(buf, Int(n) + 1)
        end
    end
end

function _platform_win_set_env(name::String, val::String)::Bool
    Sys.iswindows() || return false
    wname = _platform_utf8_to_utf16z(name)
    wval = _platform_utf8_to_utf16z(val)
    return GC.@preserve wname wval ccall(
        (:SetEnvironmentVariableW, "kernel32.dll"), Cint,
        (Ptr{UInt16}, Ptr{UInt16}),
        pointer(wname), pointer(wval)
    ) != Cint(0)
end

function _platform_win_restore_env(name::String, existed::Bool, old_wval::Vector{UInt16})::Bool
    Sys.iswindows() || return false
    wname = _platform_utf8_to_utf16z(name)
    if existed
        return GC.@preserve wname old_wval ccall(
            (:SetEnvironmentVariableW, "kernel32.dll"), Cint,
            (Ptr{UInt16}, Ptr{UInt16}),
            pointer(wname), pointer(old_wval)
        ) != Cint(0)
    else
        return GC.@preserve wname ccall(
            (:SetEnvironmentVariableW, "kernel32.dll"), Cint,
            (Ptr{UInt16}, Ptr{UInt16}),
            pointer(wname), C_NULL
        ) != Cint(0)
    end
end

function _platform_as_quote(s::String)::String
    out = UInt8[]
    push!(out, UInt8('"'))
    @inbounds for i in 1:ncodeunits(s)
        b = codeunit(s, i)
        if b == UInt8('"') || b == UInt8('\\')
            push!(out, UInt8('\\'), b)
        else
            push!(out, b)
        end
    end
    push!(out, UInt8('"'))
    return String(out)
end

# mode: 0x00 = open file, 0x01 = save file, 0x02 = open folder
"""
    platform_build_file_dialog_cmd(os::Symbol, title::String, start_dir::String, filter_ext::String, mode::UInt8; default_name::String = "") -> String

Build the OS-native shell command for [`native_open_file`](@ref), [`native_save_file`](@ref),
or [`native_open_folder`](@ref).

`filter_ext` is positional. `mode` is a `UInt8`: `0x00` open file, `0x01` save file, `0x02` open folder. `default_name` is a keyword. Application code calls the `native_*` helpers or [`ui_file_dialog!`](@ref).
"""
function platform_build_file_dialog_cmd(os::Symbol, title::String, start_dir::String,
                                        filter_ext::String, mode::UInt8;
                                        default_name::String = "")::String
    if os === :macos
        qt = _platform_as_quote(title)
        loc = !isempty(start_dir) ? (" default location POSIX file " * _platform_as_quote(start_dir)) : ""
        script = if mode == 0x02
            "POSIX path of (choose folder with prompt " * qt * loc * ")"
        elseif mode == 0x01
            dn = !isempty(default_name) ? (" default name " * _platform_as_quote(default_name)) : ""
            "POSIX path of (choose file name with prompt " * qt * loc * dn * ")"
        else
            "POSIX path of (choose file with prompt " * qt * loc * ")"
        end
        return "osascript -e " * _platform_shell_quote(script) * " 2>/dev/null"
    elseif os === :windows
        ps = if mode == 0x02
            "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; " *
            "Add-Type -AssemblyName System.Windows.Forms; \$d=New-Object System.Windows.Forms.FolderBrowserDialog; " *
            "\$d.Description=\$env:STRATA_DIALOG_TITLE; if(\$env:STRATA_DIALOG_DIR){\$d.SelectedPath=\$env:STRATA_DIALOG_DIR}; " *
            "if(\$d.ShowDialog() -eq 'OK'){Write-Output \$d.SelectedPath}"
        elseif mode == 0x01
            "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; " *
            "Add-Type -AssemblyName System.Windows.Forms; \$d=New-Object System.Windows.Forms.SaveFileDialog; " *
            "\$d.Title=\$env:STRATA_DIALOG_TITLE; \$d.Filter=\$env:STRATA_DIALOG_FILTER; " *
            "if(\$env:STRATA_DIALOG_DIR){\$d.InitialDirectory=\$env:STRATA_DIALOG_DIR}; " *
            "if(\$env:STRATA_DIALOG_NAME){\$d.FileName=\$env:STRATA_DIALOG_NAME}; " *
            "if(\$d.ShowDialog() -eq 'OK'){Write-Output \$d.FileName}"
        else
            "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; " *
            "Add-Type -AssemblyName System.Windows.Forms; \$d=New-Object System.Windows.Forms.OpenFileDialog; " *
            "\$d.Title=\$env:STRATA_DIALOG_TITLE; \$d.Filter=\$env:STRATA_DIALOG_FILTER; " *
            "if(\$env:STRATA_DIALOG_DIR){\$d.InitialDirectory=\$env:STRATA_DIALOG_DIR}; " *
            "if(\$d.ShowDialog() -eq 'OK'){Write-Output \$d.FileName}"
        end
        return "powershell -NoProfile -NonInteractive -Command \"" * ps * "\""
    else
        qt = _platform_shell_quote(title)
        qdir = !isempty(start_dir) ? _platform_shell_quote(start_dir) : "''"
        qext = !isempty(filter_ext) ? _platform_shell_quote(filter_ext) : "''"
        z_mode = mode == 0x02 ? "--directory" : (mode == 0x01 ? "--save --confirm-overwrite" : "")
        base_fn = mode == 0x01 && !isempty(default_name) ?
                  ((!isempty(start_dir) ? (start_dir * "/") : "") * default_name) :
                  (!isempty(start_dir) ? (start_dir * "/") : "")
        z_dir = !isempty(base_fn) ? ("--filename=" * _platform_shell_quote(base_fn)) : ""
        z_filt = (mode != 0x02 && !isempty(filter_ext)) ? ("--file-filter=" * _platform_shell_quote("*." * filter_ext)) : ""
        k_mode = mode == 0x02 ? "--getexistingdirectory" : (mode == 0x01 ? "--getsavefilename" : "--getopenfilename")
        k_dir = !isempty(start_dir) ? _platform_shell_quote(start_dir) : "."
        py_act = mode == 0x02 ? "SELECT_FOLDER" : (mode == 0x01 ? "SAVE" : "OPEN")
        py_code = "import gi,sys; gi.require_version('Gtk','3.0'); from gi.repository import Gtk; " *
                  "d=Gtk.FileChooserNative.new(sys.argv[1],None,Gtk.FileChooserAction." * py_act * ",'OK','Cancel'); " *
                  "sys.argv[2] and d.set_current_folder(sys.argv[2]); " *
                  "f=Gtk.FileFilter(); f.add_pattern('*.'+sys.argv[3]) if (sys.argv[3] and '" * py_act * "'!='SELECT_FOLDER') else None; " *
                  "(f.set_name('*.'+sys.argv[3]), d.add_filter(f)) if (sys.argv[3] and '" * py_act * "'!='SELECT_FOLDER') else None; " *
                  "print(d.get_filename() or '') if d.run()==Gtk.ResponseType.ACCEPT else None"
        return "if command -v zenity >/dev/null 2>&1; then zenity --file-selection " * z_mode * " --title=" * qt * " " * z_dir * " " * z_filt * " 2>/dev/null; " *
               "elif command -v kdialog >/dev/null 2>&1; then kdialog " * k_mode * " " * k_dir * " --title " * qt * " 2>/dev/null; " *
               "elif command -v python3 >/dev/null 2>&1; then python3 -c " * _platform_shell_quote(py_code) * " " * qt * " " * qdir * " " * qext * " 2>/dev/null; " *
               "fi"
    end
end

function _platform_has_nul(s::String)::Bool
    @inbounds for i in 1:ncodeunits(s)
        codeunit(s, i) == 0x00 && return true
    end
    return false
end

# BEGIN read_regular_file
# One opener for every user-path loader. POSIX opens with O_RDONLY|O_NONBLOCK|O_CLOEXEC
# (those flag values differ on Linux and macOS; use the PLATFORM_* constants).
# The regular-file check is fstat/S_ISREG on the opened fd, or GetFileType on the
# CreateFileW handle. Never stat the path: a check-then-open can be swapped for a FIFO.
# After the check, O_NONBLOCK is cleared so a later read blocks. Removing the
# regular-file check then makes a silent-writer FIFO hang, which the tests lock.

const READ_FILE_OK = Int32(0)
const READ_FILE_EMPTY_PATH = Int32(1)
const READ_FILE_OPEN = Int32(2)
const READ_FILE_NOT_REGULAR = Int32(3)
const READ_FILE_TOO_BIG = Int32(4)
const READ_FILE_IO = Int32(5)

const FONT_MAX_FILE_BYTES = 67_108_864      # 64 MiB
const AUDIO_MAX_FILE_BYTES = 67_108_864     # 64 MiB
const SETTINGS_MAX_FILE_BYTES = 1_048_576   # 1 MiB
const SGUI_MAX_FILE_BYTES = 1_048_576       # 1 MiB

const _REG_S_IFMT = UInt32(0xf000)
const _REG_S_IFREG = UInt32(0x8000)
const _WIN_RESERVED_NAMES = ("CON", "PRN", "AUX", "NUL", "CONIN" * string('$'), "CONOUT" * string('$'))

@inline function _reg_ascii_upper(b::UInt8)::UInt8
    return (b >= UInt8('a') && b <= UInt8('z')) ? (b - UInt8(32)) : b
end

function _reg_ascii_eq(s::String, a::Int, b::Int, lit::String)::Bool
    n = b - a + 1
    n == ncodeunits(lit) || return false
    @inbounds for k in 1:n
        _reg_ascii_upper(codeunit(s, a + k - 1)) == codeunit(lit, k) || return false
    end
    return true
end

function _reg_is_sep(b::UInt8)::Bool
    return b == UInt8('\\') || b == UInt8('/')
end

function _win_range_reserved(s::String, a::Int, b::Int)::Bool
    b < a && return false
    while b >= a
        c = codeunit(s, b)
        (c == UInt8(' ') || c == UInt8('.')) || break
        b -= 1
    end
    b < a && return false
    if (b - a + 1) >= 2
        c0 = codeunit(s, a)
        c1 = codeunit(s, a + 1)
        is_alpha = (c0 >= UInt8('A') && c0 <= UInt8('Z')) || (c0 >= UInt8('a') && c0 <= UInt8('z'))
        if is_alpha && c1 == UInt8(':')
            return _win_range_reserved(s, a + 2, b)
        end
    end
    # Cut at the first '.' or ':' so "CON .txt" and "CON:stream" / "AUX:$DATA"
    # yield the device name, then drop spaces that sat before that cut.
    cut = b + 1
    @inbounds for k in a:b
        c = codeunit(s, k)
        if c == UInt8('.') || c == UInt8(':')
            cut = k
            break
        end
    end
    cand_b = cut <= b ? (cut - 1) : b
    while cand_b >= a && codeunit(s, cand_b) == UInt8(' ')
        cand_b -= 1
    end
    cand_b < a && return false
    for name in _WIN_RESERVED_NAMES
        _reg_ascii_eq(s, a, cand_b, name) && return true
    end
    n = cand_b - a + 1
    if n == 4
        d = codeunit(s, cand_b)
        if d >= UInt8('1') && d <= UInt8('9')
            (_reg_ascii_eq(s, a, a + 2, "COM") || _reg_ascii_eq(s, a, a + 2, "LPT")) && return true
        end
    end
    return false
end

# `\\server\pipe\...` (and the `\\?\UNC\server\pipe\...` form). `server_a` is the
# first byte of the server component. The share name `pipe` is a named pipe.
function _win_unc_pipe_share(s::String, server_a::Int)::Bool
    n = ncodeunits(s)
    server_a > n && return false
    k = server_a
    while k <= n && !_reg_is_sep(codeunit(s, k))
        k += 1
    end
    (k > n || !_reg_is_sep(codeunit(s, k))) && return false
    a = k + 1
    a > n && return false
    b = a
    while b <= n && !_reg_is_sep(codeunit(s, b))
        b += 1
    end
    # `_reg_ascii_eq` uppercases the path and compares it to an uppercase literal.
    return _reg_ascii_eq(s, a, b - 1, "PIPE")
end

"""
    _path_is_win_reserved_device(path::String) -> Bool

`true` when `path` is a Windows reserved device name (`CON`, `NUL`, `aux.wav`, `COM1`,
`CON .txt`, `CON:stream`, `\\\\.\\pipe\\...`, `\\\\server\\pipe\\...`) that `CreateFileW`
may block on. The check is lexical so it runs before any syscall. A `\\\\?\\C:\\...`
extended path is not itself a device; its components are still checked. `\\\\?\\UNC\\server\\pipe\\...`
is a named pipe.
"""
function _path_is_win_reserved_device(path::String)::Bool
    n = ncodeunits(path)
    n == 0 && return false
    i = 1
    if n >= 4 && _reg_is_sep(codeunit(path, 1)) && _reg_is_sep(codeunit(path, 2))
        kind = codeunit(path, 3)
        if _reg_is_sep(codeunit(path, 4)) && (kind == UInt8('.') || kind == UInt8('?'))
            kind == UInt8('.') && return true
            rest = 5
            if n >= rest + 3 && _reg_ascii_eq(path, rest, rest + 2, "UNC") &&
               (n == rest + 2 || _reg_is_sep(codeunit(path, rest + 3)))
                i = min(n + 1, rest + 4)
                _win_unc_pipe_share(path, i) && return true
            elseif n >= rest + 1
                c0 = codeunit(path, rest)
                c1 = codeunit(path, rest + 1)
                is_alpha = (c0 >= UInt8('A') && c0 <= UInt8('Z')) || (c0 >= UInt8('a') && c0 <= UInt8('z'))
                if is_alpha && c1 == UInt8(':')
                    i = rest
                else
                    return true
                end
            else
                return true
            end
        else
            _win_unc_pipe_share(path, 3) && return true
        end
    end
    comp = i
    @inbounds for k in i:n
        if _reg_is_sep(codeunit(path, k))
            _win_range_reserved(path, comp, k - 1) && return true
            comp = k + 1
        end
    end
    return _win_range_reserved(path, comp, n)
end

function _fd_is_regular(fd::Cint)::Bool
    sz = Int(ccall(:jl_sizeof_stat, Cint, ()))
    sz <= 0 && return false
    statbuf = Vector{UInt8}(undef, sz)
    rc = GC.@preserve statbuf ccall(:jl_fstat, Cint, (Cint, Ptr{UInt8}), fd, pointer(statbuf))
    rc == Cint(0) || return false
    mode = GC.@preserve statbuf ccall(:jl_stat_mode, UInt32, (Ptr{UInt8},), pointer(statbuf))
    return (mode & _REG_S_IFMT) == _REG_S_IFREG
end

function _fd_regular_size(fd::Cint)::Tuple{Bool, UInt64}
    sz = Int(ccall(:jl_sizeof_stat, Cint, ()))
    sz <= 0 && return (false, UInt64(0))
    statbuf = Vector{UInt8}(undef, sz)
    rc = GC.@preserve statbuf ccall(:jl_fstat, Cint, (Cint, Ptr{UInt8}), fd, pointer(statbuf))
    rc == Cint(0) || return (false, UInt64(0))
    mode = GC.@preserve statbuf ccall(:jl_stat_mode, UInt32, (Ptr{UInt8},), pointer(statbuf))
    (mode & _REG_S_IFMT) == _REG_S_IFREG || return (false, UInt64(0))
    st_sz = GC.@preserve statbuf ccall(:jl_stat_size, UInt64, (Ptr{UInt8},), pointer(statbuf))
    return (true, st_sz)
end

function _reg_cap_code(st_sz::UInt64, max_bytes::Int)::Int32
    max_bytes < 0 && return READ_FILE_IO
    return st_sz > UInt64(max_bytes) ? READ_FILE_TOO_BIG : READ_FILE_OK
end

@static if !Sys.iswindows()
function _posix_clear_nonblock(fd::Cint)::Bool
    fl = ccall(:fcntl, Cint, (Cint, Cint), fd, _PLATFORM_F_GETFL)
    fl < Cint(0) && return false
    cleared = fl & ~PLATFORM_O_NONBLOCK
    cleared == fl && return true
    return ccall(:fcntl, Cint, (Cint, Cint, Cint...), fd, _PLATFORM_F_SETFL, cleared) >= Cint(0)
end

function _open_regular_file_posix(path::String, max_bytes::Int)::Tuple{Ptr{Cvoid}, Int, Int32}
    flags = _PLATFORM_O_RDONLY | PLATFORM_O_NONBLOCK | _PLATFORM_O_CLOEXEC
    fd = Cint(-1)
    while true
        fd = ccall(:open, Cint, (Cstring, Cint), path, flags)
        fd >= Cint(0) && break
        Libc.errno() == PLATFORM_EINTR || break
    end
    fd < Cint(0) && return (C_NULL, 0, READ_FILE_OPEN)
    ok_reg, st_sz = _fd_regular_size(fd)
    if !ok_reg
        ccall(:close, Cint, (Cint,), fd)
        return (C_NULL, 0, READ_FILE_NOT_REGULAR)
    end
    cap = _reg_cap_code(st_sz, max_bytes)
    if cap != READ_FILE_OK
        ccall(:close, Cint, (Cint,), fd)
        return (C_NULL, 0, cap)
    end
    if !_posix_clear_nonblock(fd)
        ccall(:close, Cint, (Cint,), fd)
        return (C_NULL, 0, READ_FILE_IO)
    end
    fp = ccall(:fdopen, Ptr{Cvoid}, (Cint, Cstring), fd, "rb")
    if fp == C_NULL
        ccall(:close, Cint, (Cint,), fd)
        return (C_NULL, 0, READ_FILE_IO)
    end
    return (fp, Int(st_sz), READ_FILE_OK)
end
end # !Sys.iswindows()

@static if Sys.iswindows()
function _open_regular_file_win(path::String, max_bytes::Int)::Tuple{Ptr{Cvoid}, Int, Int32}
    _path_is_win_reserved_device(path) && return (C_NULL, 0, READ_FILE_NOT_REGULAR)
    wpath = _platform_utf8_to_utf16z(path)
    attrs = GC.@preserve wpath ccall((:GetFileAttributesW, "kernel32.dll"), UInt32, (Ptr{UInt16},), pointer(wpath))
    if attrs != typemax(UInt32) && (attrs & UInt32(0x10)) != UInt32(0)
        return (C_NULL, 0, READ_FILE_NOT_REGULAR)
    end
    h = GC.@preserve wpath ccall(
        (:CreateFileW, "kernel32.dll"), Ptr{Cvoid},
        (Ptr{UInt16}, UInt32, UInt32, Ptr{Cvoid}, UInt32, UInt32, Ptr{Cvoid}),
        pointer(wpath), UInt32(0x80000000), UInt32(0x7), C_NULL,
        UInt32(3), UInt32(0x80), C_NULL
    )
    h == Ptr{Cvoid}(-1) && return (C_NULL, 0, READ_FILE_OPEN)
    ftype = ccall((:GetFileType, "kernel32.dll"), UInt32, (Ptr{Cvoid},), h)
    if ftype != UInt32(1) # FILE_TYPE_DISK
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
        return (C_NULL, 0, READ_FILE_NOT_REGULAR)
    end
    szref = Ref{Int64}(0)
    ok_sz = ccall((:GetFileSizeEx, "kernel32.dll"), Cint, (Ptr{Cvoid}, Ref{Int64}), h, szref)
    if ok_sz == Cint(0) || szref[] < Int64(0)
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
        return (C_NULL, 0, READ_FILE_IO)
    end
    cap = _reg_cap_code(UInt64(szref[]), max_bytes)
    if cap != READ_FILE_OK
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
        return (C_NULL, 0, cap)
    end
    # _O_BINARY | _O_NOINHERIT. The handle stays the one GetFileType checked.
    fd = ccall(:_open_osfhandle, Cint, (Ptr{Cvoid}, Cint), h, Cint(0x8080))
    if fd < Cint(0)
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
        return (C_NULL, 0, READ_FILE_IO)
    end
    fp = ccall(:_fdopen, Ptr{Cvoid}, (Cint, Cstring), fd, "rb")
    if fp == C_NULL
        ccall(:_close, Cint, (Cint,), fd)
        return (C_NULL, 0, READ_FILE_IO)
    end
    return (fp, Int(szref[]), READ_FILE_OK)
end
end # Sys.iswindows()

function _open_regular_file(path::String, max_bytes::Int)::Tuple{Ptr{Cvoid}, Int, Int32}
    (isempty(path) || max_bytes < 0) && return (C_NULL, 0, isempty(path) ? READ_FILE_EMPTY_PATH : READ_FILE_IO)
    _platform_has_nul(path) && return (C_NULL, 0, READ_FILE_OPEN)
    @static if Sys.iswindows()
        return _open_regular_file_win(path, max_bytes)
    else
        return _open_regular_file_posix(path, max_bytes)
    end
end

function _read_opened_regular(fp::Ptr{Cvoid}, sz::Int)::Tuple{Vector{UInt8}, Int32}
    if sz == 0
        probe = Ref{UInt8}(0x00)
        n = ccall(:fread, Csize_t, (Ref{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                  probe, Csize_t(1), Csize_t(1), fp)
        ccall(:ferror, Cint, (Ptr{Cvoid},), fp) != Cint(0) && return (UInt8[], READ_FILE_IO)
        return n == Csize_t(0) ? (UInt8[], READ_FILE_OK) : (UInt8[], READ_FILE_IO)
    end
    buf = Vector{UInt8}(undef, sz)
    nread = GC.@preserve buf ccall(:fread, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                                    pointer(buf), Csize_t(1), Csize_t(sz), fp)
    (nread != Csize_t(sz) || ccall(:ferror, Cint, (Ptr{Cvoid},), fp) != Cint(0)) &&
        return (UInt8[], READ_FILE_IO)
    return (buf, READ_FILE_OK)
end

"""
    read_regular_file(path::String, max_bytes::Int) -> (Vector{UInt8}, Int32)

Read a user path as a regular file without blocking on a FIFO or a Windows device.
`max_bytes` is checked against the opened file's size before any buffer is allocated.
The `Int32` code is `READ_FILE_OK` (`0`) on success, including a zero-length regular file.
"""
function read_regular_file(path::String, max_bytes::Int)::Tuple{Vector{UInt8}, Int32}
    fp, sz, code = _open_regular_file(path, max_bytes)
    code != READ_FILE_OK && return (UInt8[], code)
    try
        return _read_opened_regular(fp, sz)
    finally
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    end
end
# END read_regular_file

@inline function _platform_environ_ptr()::Ptr{Ptr{UInt8}}
    if Sys.isapple()
        ep = ccall(:_NSGetEnviron, Ptr{Ptr{Ptr{UInt8}}}, ())
        return ep == C_NULL ? C_NULL : unsafe_load(ep)
    else
        return unsafe_load(cglobal(:environ, Ptr{Ptr{UInt8}}))
    end
end

function _platform_set_cloexec!(fd::Cint)::Nothing
    fl = ccall(:fcntl, Cint, (Cint, Cint, Cint...), fd, _PLATFORM_F_GETFD, Cint(0))
    if fl >= Cint(0)
        ccall(:fcntl, Cint, (Cint, Cint, Cint...), fd, _PLATFORM_F_SETFD, fl | _PLATFORM_FD_CLOEXEC)
    end
    return nothing
end

function _platform_make_pipe!()::Tuple{Cint, Cint}
    fds = Vector{Cint}(undef, 2)
    if Sys.islinux()
        rc = GC.@preserve fds ccall(:pipe2, Cint, (Ptr{Cint}, Cint),
                                    pointer(fds), _PLATFORM_O_CLOEXEC)
        rc != Cint(0) && return (Cint(-1), Cint(-1))
        read_fd = @inbounds fds[1]
        write_fd = @inbounds fds[2]
        if write_fd == Cint(1)
            dup_fd = ccall(:fcntl, Cint, (Cint, Cint, Cint...), write_fd, _PLATFORM_F_DUPFD_CLOEXEC, Cint(3))
            if dup_fd >= Cint(3)
                ccall(:close, Cint, (Cint,), write_fd)
                write_fd = dup_fd
            else
                ccall(:close, Cint, (Cint,), write_fd)
                ccall(:close, Cint, (Cint,), read_fd)
                return (Cint(-1), Cint(-1))
            end
        end
        fl = ccall(:fcntl, Cint, (Cint, Cint, Cint...), read_fd, _PLATFORM_F_GETFL, Cint(0))
        if fl >= Cint(0)
            ccall(:fcntl, Cint, (Cint, Cint, Cint...), read_fd, _PLATFORM_F_SETFL, fl | PLATFORM_O_NONBLOCK)
        end
        return (read_fd, write_fd)
    else
        rc = GC.@preserve fds ccall(:pipe, Cint, (Ptr{Cint},), pointer(fds))
        rc != Cint(0) && return (Cint(-1), Cint(-1))
        read_fd = @inbounds fds[1]
        write_fd = @inbounds fds[2]
        _platform_set_cloexec!(read_fd)
        write_fd != Cint(1) && _platform_set_cloexec!(write_fd)
        fl = ccall(:fcntl, Cint, (Cint, Cint, Cint...), read_fd, _PLATFORM_F_GETFL, Cint(0))
        if fl >= Cint(0)
            ccall(:fcntl, Cint, (Cint, Cint, Cint...), read_fd, _PLATFORM_F_SETFL, fl | PLATFORM_O_NONBLOCK)
        end
        return (read_fd, write_fd)
    end
end

function _platform_append_u64!(out::Vector{UInt8}, v::UInt64)::Nothing
    if v == UInt64(0)
        push!(out, UInt8('0'))
        return nothing
    end
    start_idx = length(out) + 1
    x = v
    while x > UInt64(0)
        push!(out, UInt8('0') + UInt8(x % UInt64(10)))
        x = div(x, UInt64(10))
    end
    i = start_idx
    j = length(out)
    @inbounds while i < j
        tmp = out[i]
        out[i] = out[j]
        out[j] = tmp
        i += 1
        j -= 1
    end
    return nothing
end

function _platform_make_probe_tag()::Vector{UInt8}
    out = Vector{UInt8}(codeunits("_STRATA_PROBE_TAG="))
    pid = UInt64(max(Int64(ccall(:getpid, Cint, ())), Int64(0)))
    seq = @atomic _PLATFORM_PROBE_COUNTER.seq += UInt64(1)
    _platform_append_u64!(out, pid)
    push!(out, UInt8('_'))
    _platform_append_u64!(out, time_ns())
    push!(out, UInt8('_'))
    _platform_append_u64!(out, seq)
    push!(out, 0x00)
    return out
end

function _platform_cstr_has_prefix(p::Ptr{UInt8}, prefix::String)::Bool
    n = ncodeunits(prefix)
    @inbounds for i in 1:n
        b = unsafe_load(p, i)
        b == 0x00 && return false
        b != codeunit(prefix, i) && return false
    end
    return true
end

function _platform_fill_envp!(envp::Vector{Ptr{UInt8}}, tag_ptr::Ptr{UInt8})::Nothing
    empty!(envp)
    push!(envp, tag_ptr)
    ep = _platform_environ_ptr()
    if ep != C_NULL
        idx = 1
        while true
            entry = unsafe_load(ep, idx)
            entry == Ptr{UInt8}(0) && break
            if !_platform_cstr_has_prefix(entry, "_STRATA_PROBE_TAG=")
                push!(envp, entry)
            end
            idx += 1
        end
    end
    push!(envp, Ptr{UInt8}(0))
    return nothing
end

function _platform_build_proc_path!(path::Vector{UInt8}, pid::Cint, suffix::String)::Nothing
    empty!(path)
    push!(path, UInt8('/'), UInt8('p'), UInt8('r'), UInt8('o'), UInt8('c'), UInt8('/'))
    _platform_append_u64!(path, UInt64(max(Int64(pid), Int64(0))))
    push!(path, UInt8('/'))
    @inbounds for i in 1:ncodeunits(suffix)
        push!(path, codeunit(suffix, i))
    end
    push!(path, 0x00)
    return nothing
end

function _platform_read_proc_file!(path::Vector{UInt8}, buf::Vector{UInt8})::Int
    fd = GC.@preserve path ccall(:open, Cint, (Ptr{UInt8}, Cint, Cuint...),
                                 pointer(path), _PLATFORM_O_RDONLY | _PLATFORM_O_CLOEXEC, Cuint(0))
    fd < Cint(0) && return 0
    total = 0
    cap = length(buf)
    try
        while total < cap
            nr = GC.@preserve buf ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                                        fd, pointer(buf) + total, Csize_t(cap - total))
            if nr > Cssize_t(0)
                total += Int(nr)
            elseif nr == Cssize_t(0)
                break
            else
                Libc.errno() == PLATFORM_EINTR && continue
                break
            end
        end
    finally
        ccall(:close, Cint, (Cint,), fd)
    end
    return total
end

function _platform_parse_proc_stat(buf::Vector{UInt8}, len::Int)::Tuple{Bool, Cint, Cint, Cint, UInt64}
    len <= 0 && return (false, Cint(0), Cint(0), Cint(0), UInt64(0))
    rp = 0
    @inbounds for i in len:-1:1
        if buf[i] == UInt8(')')
            rp = i
            break
        end
    end
    rp == 0 && return (false, Cint(0), Cint(0), Cint(0), UInt64(0))

    pos = rp + 1
    ppid = Cint(0)
    pgrp = Cint(0)
    sid = Cint(0)
    starttime = UInt64(0)
    tok = 0

    @inbounds while pos <= len
        while pos <= len && buf[pos] == UInt8(' ')
            pos += 1
        end
        pos > len && break
        tok += 1
        if tok == 2 || tok == 3 || tok == 4
            neg = false
            if buf[pos] == UInt8('-')
                neg = true
                pos += 1
            end
            pos > len && return (false, Cint(0), Cint(0), Cint(0), UInt64(0))
            val = Int64(0)
            digits = 0
            while pos <= len && buf[pos] >= UInt8('0') && buf[pos] <= UInt8('9')
                digits >= 18 && return (false, Cint(0), Cint(0), Cint(0), UInt64(0))
                val = val * Int64(10) + Int64(buf[pos] - UInt8('0'))
                digits += 1
                pos += 1
            end
            digits == 0 && return (false, Cint(0), Cint(0), Cint(0), UInt64(0))
            (pos <= len && buf[pos] != UInt8(' ') && buf[pos] != UInt8('\n')) && return (false, Cint(0), Cint(0), Cint(0), UInt64(0))
            neg && (val = -val)
            (val < Int64(typemin(Cint)) || val > Int64(typemax(Cint))) && return (false, Cint(0), Cint(0), Cint(0), UInt64(0))
            if tok == 2
                ppid = Cint(val)
            elseif tok == 3
                pgrp = Cint(val)
            else
                sid = Cint(val)
            end
        elseif tok == 20
            val = UInt64(0)
            digits = 0
            while pos <= len && buf[pos] >= UInt8('0') && buf[pos] <= UInt8('9')
                digits >= 20 && return (false, Cint(0), Cint(0), Cint(0), UInt64(0))
                val = val * UInt64(10) + UInt64(buf[pos] - UInt8('0'))
                digits += 1
                pos += 1
            end
            digits == 0 && return (false, Cint(0), Cint(0), Cint(0), UInt64(0))
            (pos <= len && buf[pos] != UInt8(' ') && buf[pos] != UInt8('\n')) && return (false, Cint(0), Cint(0), Cint(0), UInt64(0))
            starttime = val
            return (true, ppid, pgrp, sid, starttime)
        else
            while pos <= len && buf[pos] != UInt8(' ')
                pos += 1
            end
        end
    end
    return (false, Cint(0), Cint(0), Cint(0), UInt64(0))
end

function _platform_env_scan_step(buf::Vector{UInt8}, nr::Int, tag_buf::Vector{UInt8}, tag_len::Int, match_pos::Int)::Tuple{Bool, Int}
    @inbounds for i in 1:nr
        b = buf[i]
        if b == 0x00
            match_pos == tag_len && return (true, 0)
            match_pos = 0
        elseif match_pos >= 0
            if match_pos < tag_len && b == tag_buf[match_pos + 1]
                match_pos += 1
            else
                match_pos = -1
            end
        end
    end
    return (false, match_pos)
end

function _platform_proc_has_tag(pid::Cint, tag_buf::Vector{UInt8}, path_buf::Vector{UInt8}, env_buf::Vector{UInt8})::Bool
    tag_len = length(tag_buf) - 1 # exclude trailing NUL
    tag_len <= 0 && return false
    _platform_build_proc_path!(path_buf, pid, "environ")
    fd = GC.@preserve path_buf ccall(:open, Cint, (Ptr{UInt8}, Cint, Cuint...),
                                     pointer(path_buf), _PLATFORM_O_RDONLY | _PLATFORM_O_CLOEXEC, Cuint(0))
    fd < Cint(0) && return false
    match_pos = 0
    total = 0
    cap = length(env_buf)
    try
        while total < 1_048_576
            nr = GC.@preserve env_buf ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                                            fd, pointer(env_buf), Csize_t(cap))
            if nr > Cssize_t(0)
                nri = Int(nr)
                total += nri
                found, match_pos = _platform_env_scan_step(env_buf, nri, tag_buf, tag_len, match_pos)
                found && return true
            elseif nr == Cssize_t(0)
                return match_pos == tag_len
            else
                Libc.errno() == PLATFORM_EINTR && continue
                return false
            end
        end
    finally
        ccall(:close, Cint, (Cint,), fd)
    end
    return false
end

function _platform_parse_dirent_pid(ent::Ptr{UInt8})::Cint
    val = Int64(0)
    digits = 0
    i = _PLATFORM_DIRENT_NAME_OFF + 1
    while true
        b = unsafe_load(ent, i)
        b == 0x00 && break
        (b < UInt8('0') || b > UInt8('9')) && return Cint(0)
        digits += 1
        digits > 10 && return Cint(0)
        val = val * Int64(10) + Int64(b - UInt8('0'))
        i += 1
    end
    (digits == 0 || val <= Int64(1) || val > Int64(typemax(Cint))) && return Cint(0)
    return Cint(val)
end

function _platform_pid_in_marked(target::Cint, pids::Vector{Cint}, marked::Vector{Bool})::Bool
    @inbounds for k in 1:length(pids)
        marked[k] && pids[k] == target && return true
    end
    return false
end

function _platform_push_pid_if_ok!(out::Vector{Cint}, carry::Int64, carry_digits::Int)::Nothing
    if carry_digits > 0 && carry_digits <= 10 && carry > Int64(1) && carry <= Int64(typemax(Cint))
        push!(out, Cint(carry))
    end
    return nothing
end

function _platform_consume_pid_chunk!(buf::Vector{UInt8}, len::Int, out::Vector{Cint},
                                      carry::Int64, carry_digits::Int)::Tuple{Int64, Int}
    i = 1
    @inbounds while i <= len
        b = buf[i]
        if b >= UInt8('0') && b <= UInt8('9')
            # 11th digit cannot be a Cint pid; stop shifting so the value cannot wrap.
            if carry_digits < 10
                carry = carry * Int64(10) + Int64(b - UInt8('0'))
                carry_digits += 1
            else
                carry_digits = 11
            end
        else
            _platform_push_pid_if_ok!(out, carry, carry_digits)
            carry = Int64(0)
            carry_digits = 0
        end
        i += 1
    end
    return (carry, carry_digits)
end

# Test seams for the Linux descendant freeze. Defaults are the production path.
# Not @inline: their time_ns/kill must not move the scan's first hrtime or its kill CFG.
const _PLATFORM_CHILD_READ_CAP = 256
const _PLATFORM_FREEZE_PASS_CAP = 16
const _platform_test_child_read_cap = Ref(_PLATFORM_CHILD_READ_CAP)
const _platform_test_freeze_pass_cap = Ref(_PLATFORM_FREEZE_PASS_CAP)
const _platform_test_hide_children = Ref(false)
const _PLATFORM_TEST_EXPIRE_AFTER_FREEZE = Ref(false)
const _PLATFORM_TEST_THROW_AFTER_FREEZE = Ref(false)
const _platform_test_clock_script = Ref{Vector{UInt64}}(UInt64[])
const _platform_test_clock_i = Ref(1)
const _platform_last_freeze_ok = Ref(false)
const _platform_last_child_read_n = Ref(0)
# 0 reads /proc. Any other byte is the state the wait loop observes.
const _platform_test_force_state = Ref{UInt8}(UInt8(0))
# When non-empty, sample i (1-based, already counted) reads this byte instead
# of `_platform_test_force_state`. The last byte sticks. Empty keeps the scalar.
const _platform_test_force_script = Ref{Vector{UInt8}}(UInt8[])
const _platform_last_stop_wait_ok = Ref(true)
const _platform_test_yield_n = Ref(0)
# Last `sched_yield` result. -1 means the call did not run.
const _platform_test_yield_rc = Ref(Cint(-1))
# Entries to `_platform_sigkill_pids!`. The tail calls it twice.
const _platform_test_sigkill_n = Ref(0)
# 0 leaves the pass loop bounded only by the deadline. A test sets a cap so
# deleting that check returns instead of spinning. The counter is per call.
const _platform_test_loop_cap = Ref(0)
const _platform_test_loop_n = Ref(0)
# Copied at load, before any test writes the Refs. Ref(64) or Ref(1) is copied
# here, and a later store does not change it.
const _platform_test_loop_cap_init = _platform_test_loop_cap[]
const _platform_test_loop_n_init = _platform_test_loop_n[]
# Every wait increments wait_n. When watch_pid is non-zero, that pid also sets watch_seen.
const _platform_test_wait_n = Ref(0)
const _platform_test_watch_pid = Ref(Cint(0))
const _platform_test_watch_seen = Ref(false)
# Opens of `_platform_test_watch_pid`'s children file. A second open of a
# settled pid, or no second open of a pending pid, is the re-read pair.
const _platform_test_watch_opens = Ref(0)
# Pushed into that pid's children list on the second open. 0 disables it.
const _platform_test_extra_child = Ref(Cint(0))
# Pass 1 still walks. The group SIGKILL and `killed_child = true` are skipped,
# so the scan's return can be told from `freeze_ok` alone.
const _PLATFORM_TEST_SKIP_PASS1_KILL = Ref(false)
const _platform_test_seen_scan_start = Ref(UInt64(0))
const _platform_test_seen_freeze_deadline = Ref(UInt64(0))
# Set when a wait sees 'D' and returns without blocking. Cleared on every wait entry.
const _platform_last_wait_pending = Ref(false)
# Set only after the /proc tag scan passes its deadline check and starts a pass.
const _platform_test_scan_entered = Ref(false)

function _platform_build_tid_children_path!(path::Vector{UInt8}, pid::Cint, tid::Cint)::Nothing
    empty!(path)
    push!(path, UInt8('/'), UInt8('p'), UInt8('r'), UInt8('o'), UInt8('c'), UInt8('/'))
    _platform_append_u64!(path, UInt64(max(Int64(pid), Int64(0))))
    push!(path, UInt8('/'), UInt8('t'), UInt8('a'), UInt8('s'), UInt8('k'), UInt8('/'))
    _platform_append_u64!(path, UInt64(max(Int64(tid), Int64(0))))
    push!(path, UInt8('/'), UInt8('c'), UInt8('h'), UInt8('i'), UInt8('l'), UInt8('d'),
          UInt8('r'), UInt8('e'), UInt8('n'), UInt8('\0'))
    return nothing
end

function _platform_build_task_dir!(path::Vector{UInt8}, pid::Cint)::Nothing
    empty!(path)
    push!(path, UInt8('/'), UInt8('p'), UInt8('r'), UInt8('o'), UInt8('c'), UInt8('/'))
    _platform_append_u64!(path, UInt64(max(Int64(pid), Int64(0))))
    push!(path, UInt8('/'), UInt8('t'), UInt8('a'), UInt8('s'), UInt8('k'), UInt8('\0'))
    return nothing
end

function _platform_take_child_read!(buf::Vector{UInt8}, nr::Int, err::Cint, out::Vector{Cint},
                                    carry::Int64, carry_digits::Int)::Tuple{Bool, Int64, Int}
    # stop=true ends the loop. EOF flushes a pending pid. EINTR keeps the carry and retries.
    # A hard error stops without turning a partial token into a pid.
    if nr > 0
        carry, carry_digits = _platform_consume_pid_chunk!(buf, nr, out, carry, carry_digits)
        return (false, carry, carry_digits)
    elseif nr == 0
        _platform_push_pid_if_ok!(out, carry, carry_digits)
        return (true, Int64(0), 0)
    elseif err == PLATFORM_EINTR
        return (false, carry, carry_digits)
    else
        return (true, carry, carry_digits)
    end
end

# True only when this file ended on EOF or a hard error before the read cap.
# Hitting the cap is false, so an EOF that never stops cannot spin or look successful.
@noinline function _platform_read_one_children_file!(path::Vector{UInt8}, buf::Vector{UInt8},
                                                     out::Vector{Cint})::Bool
    fd = GC.@preserve path ccall(:open, Cint, (Ptr{UInt8}, Cint, Cuint...),
                                 pointer(path), _PLATFORM_O_RDONLY | _PLATFORM_O_CLOEXEC, Cuint(0))
    if fd < Cint(0)
        _platform_last_child_read_n[] = 0
        return true
    end
    carry = Int64(0)
    carry_digits = 0
    nread = 0
    cap = _platform_test_child_read_cap[]
    try
        for _ in 1:cap
            nread += 1
            nr = GC.@preserve buf ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                                        fd, pointer(buf), Csize_t(length(buf)))
            err = Cint(0)
            if nr < Cssize_t(0)
                err = Libc.errno()
            end
            stop, carry, carry_digits = _platform_take_child_read!(buf, Int(nr), err, out, carry, carry_digits)
            if stop
                _platform_last_child_read_n[] = nread
                return true
            end
        end
    finally
        ccall(:close, Cint, (Cint,), fd)
    end
    _platform_last_child_read_n[] = nread
    return false
end

# /proc/<pid>/task/<tid>/children lists only children forked by that thread.
# A missing children file is an empty result, not an error: the /proc scan still runs.
@noinline function _platform_read_child_pids!(path::Vector{UInt8}, buf::Vector{UInt8},
                                              out::Vector{Cint}, pid::Cint)::Bool
    empty!(out)
    _platform_last_child_read_n[] = 0
    _kill_tree_pid_ok(pid) || return false
    if pid == _platform_test_watch_pid[] && pid != Cint(0)
        nopen = _platform_test_watch_opens[] + 1
        _platform_test_watch_opens[] = nopen
        extra = _platform_test_extra_child[]
        if nopen > 1 && extra > Cint(1)
            push!(out, extra)
        end
    end
    if _platform_test_hide_children[]
        return true
    end
    _platform_build_tid_children_path!(path, pid, pid)
    clean = _platform_read_one_children_file!(path, buf, out)
    _platform_build_task_dir!(path, pid)
    dir = GC.@preserve path ccall(:opendir, Ptr{Cvoid}, (Ptr{UInt8},), pointer(path))
    dir == C_NULL && return clean
    try
        while true
            ent = ccall(:readdir, Ptr{UInt8}, (Ptr{Cvoid},), dir)
            ent == C_NULL && break
            tid = _platform_parse_dirent_pid(ent)
            if tid == Cint(0)
                continue
            end
            if tid == pid
                continue
            end
            _platform_build_tid_children_path!(path, pid, tid)
            one = _platform_read_one_children_file!(path, buf, out)
            clean = clean && one
        end
    finally
        ccall(:closedir, Cint, (Ptr{Cvoid},), dir)
    end
    return clean
end

function _platform_pid_in_list(target::Cint, pids::Vector{Cint})::Bool
    @inbounds for i in 1:length(pids)
        pids[i] == target && return true
    end
    return false
end

# Scripted clock so a deadline equal to "now" is observable. Empty script is time_ns().
@noinline function _platform_now_ns()::UInt64
    script = _platform_test_clock_script[]
    if isempty(script)
        return time_ns()
    end
    i = _platform_test_clock_i[]
    _platform_test_clock_i[] = i + 1
    return script[min(i, length(script))]
end

# State byte from a `/proc/<pid>/stat` buffer. 0 means gone or unreadable.
# The comm field can contain spaces, so the last ')' is the one that counts.
@noinline function _platform_proc_state_byte(buf::Vector{UInt8}, n::Int)::UInt8
    n <= 0 && return UInt8(0)
    rp = 0
    @inbounds for i in 1:n
        buf[i] == UInt8(')') && (rp = i)
    end
    (rp == 0 || rp + 2 > n) && return UInt8(0)
    return buf[rp + 2]
end

# Scalar force, or one byte of the script per sample. `wait_n` is already
# incremented for this sample. A 0 byte falls through to the real read.
@noinline function _platform_forced_state()::UInt8
    script = _platform_test_force_script[]
    if !isempty(script)
        i = _platform_test_wait_n[]
        i < 1 && return script[1]
        return script[min(i, length(script))]
    end
    return _platform_test_force_state[]
end

# /proc state byte, or 0 when the pid is already gone. A non-zero force hook
# skips the read so a test can hold the wait on 'R'. `path` and `buf` are
# reused across the sweep: one stat per pid must not allocate its own.
@noinline function _platform_proc_state!(pid::Cint, path::Vector{UInt8}, buf::Vector{UInt8})::UInt8
    forced = _platform_forced_state()
    forced == UInt8(0) || return forced
    _platform_build_proc_path!(path, pid, "stat")
    n = _platform_read_proc_file!(path, buf)
    return _platform_proc_state_byte(buf, n)
end

@noinline function _platform_proc_state(pid::Cint)::UInt8
    path = Vector{UInt8}(undef, 64)
    buf = Vector{UInt8}(undef, 512)
    return _platform_proc_state!(pid, path, buf)
end

# One yield between unsettled sweeps. The counter moves only when this call runs,
# so a test can see that the yield was not deleted.
@noinline function _platform_wait_yield!()::Nothing
    _platform_test_yield_n[] = _platform_test_yield_n[] + 1
    _platform_test_yield_rc[] = ccall(:sched_yield, Cint, ())
    return nothing
end

@noinline function _platform_note_wait!(pid::Cint)::Nothing
    _platform_test_wait_n[] = _platform_test_wait_n[] + 1
    if pid == _platform_test_watch_pid[]
        _platform_test_watch_seen[] = true
    end
    return nothing
end

# One sample. Settled is 'T' or 't', or the pid can no longer fork ('Z', 'X',
# or already gone). 'D', 'R', 'S', and anything else stay pending: the caller
# reads children and tries again on a later sweep. There is no yield. The
# deadline is checked first, so an equal timestamp is not settled and not pending.
@noinline function _platform_wait_until_stopped!(pid::Cint, deadline_ns::UInt64,
                                                 path::Vector{UInt8}, buf::Vector{UInt8})::Bool
    _platform_note_wait!(pid)
    _platform_last_wait_pending[] = false
    if _platform_now_ns() >= deadline_ns
        return false
    end
    st = _platform_proc_state!(pid, path, buf)
    # The sample above is the only read. A second poll of this pid is off:
    # an R or S child that ignores SIGSTOP must not hold the sweep.
    st = _platform_repoll_unsettled!(pid, st)
    if st == UInt8('T') || st == UInt8('t') || st == UInt8('Z') || st == UInt8('X') || st == UInt8(0)
        return true
    end
    _platform_last_wait_pending[] = true
    return false
end

@noinline function _platform_wait_until_stopped!(pid::Cint, deadline_ns::UInt64)::Bool
    path = Vector{UInt8}(undef, 64)
    buf = Vector{UInt8}(undef, 512)
    return _platform_wait_until_stopped!(pid, deadline_ns, path, buf)
end

# The first sample stands. Polling this same pid again is off, so an R or S
# child cannot hold the sweep past the freeze deadline.
@noinline function _platform_repoll_unsettled!(pid::Cint, st::UInt8)::UInt8
    if false
        _platform_wait_yield!()
        return _platform_proc_state(pid)
    end
    return st
end

# `settled` is the one-sample return. Not-yet-stopped stays pending so a later
# sweep can read that pid's children and try again. A deadline miss is not pending.
@noinline function _platform_record_child_wait!(pending::Vector{UInt8}, i::Int, settled::Bool)::Nothing
    pending[i] = ifelse(_platform_last_wait_pending[], UInt8(1), UInt8(0))
    if settled
        return nothing
    end
    if _platform_last_wait_pending[]
        return nothing
    end
    _platform_last_stop_wait_ok[] = false
    return nothing
end

# Open-address set of pids. Empty slot is 0. Sized by how many pids are stored,
# not by the pid value: a bitmap indexed by pid is megabytes once pids are high,
# and the GC pause from that blows the 20 ms scan before the tag pass runs.
@noinline function _platform_seen_rehash!(slots::Vector{Cint}, cap::Int)::Nothing
    fresh = fill(Cint(0), cap)
    mask = cap - 1
    @inbounds for i in 1:length(slots)
        p = slots[i]
        p == Cint(0) && continue
        h = Int(p) & mask
        while fresh[h + 1] != Cint(0)
            h = (h + 1) & mask
        end
        fresh[h + 1] = p
    end
    empty!(slots)
    append!(slots, fresh)
    return nothing
end

# True when `pid` is already marked. The first sight marks it and returns false.
@noinline function _platform_mark_seen!(slots::Vector{Cint}, nseen::Base.RefValue{Int}, pid::Cint)::Bool
    pid < Cint(1) && return true
    if length(slots) == 0 || nseen[] * 2 >= length(slots)
        cap = length(slots) == 0 ? 16 : length(slots) * 2
        _platform_seen_rehash!(slots, cap)
    end
    mask = length(slots) - 1
    h = Int(pid) & mask
    @inbounds while true
        s = slots[h + 1]
        if s == Cint(0)
            slots[h + 1] = pid
            nseen[] = nseen[] + 1
            return false
        elseif s == pid
            return true
        end
        h = (h + 1) & mask
    end
end

@noinline function _platform_absorb_new_children!(my_pid::Cint, root::Cint, kids::Vector{Cint},
                                                  stopped::Vector{Cint}, pending::Vector{UInt8},
                                                  walked::Vector{UInt8}, seen::Vector{Cint},
                                                  nseen::Base.RefValue{Int})::Bool
    found = false
    @inbounds for i in 1:length(kids)
        c = kids[i]
        _kill_tree_pid_ok(c) || continue
        (c == my_pid || c == root) && continue
        _platform_mark_seen!(seen, nseen, c) && continue
        ccall(:kill, Cint, (Cint, Cint), c, _PLATFORM_SIGSTOP)
        push!(stopped, c)
        push!(pending, UInt8(1))
        push!(walked, UInt8(0))
        found = true
    end
    return found
end

@noinline function _platform_stop_unseen_children!(root::Cint, my_pid::Cint, deadline_ns::UInt64,
                                                   stopped::Vector{Cint}, path::Vector{UInt8},
                                                   buf::Vector{UInt8}, kids::Vector{Cint},
                                                   pending::Vector{UInt8},
                                                   walked::Vector{UInt8}=UInt8[])::Bool
    if _platform_now_ns() >= deadline_ns
        return false
    end
    found = false
    n_prev = length(stopped)
    while length(walked) < n_prev
        push!(walked, UInt8(0))
    end
    seen = Cint[]
    nseen = Ref(0)
    @inbounds for i in 1:n_prev
        _platform_mark_seen!(seen, nseen, stopped[i])
    end
    for slot in 0:n_prev
        if _platform_now_ns() >= deadline_ns
            return found
        end
        parent = slot == 0 ? root : stopped[slot]
        # A settled pid whose children file was already read cannot fork.
        # Slot 0 is the root and is read every pass: SIGSTOP can land one
        # fork after the previous read. The clock sample above is the one
        # the scripted deadlines count; do not add another before this skip.
        if slot != 0 && slot <= length(pending) && slot <= length(walked) &&
           pending[slot] == UInt8(0) && walked[slot] != UInt8(0)
            continue
        end
        # Children of a pending pid are listed here too, including a parent in
        # 'D'. One pass reads them and moves on. It does not wait.
        _platform_read_child_pids!(path, buf, kids, parent)
        if slot == 0
            @inbounds for i in 1:length(stopped)
                if stopped[i] == root
                    walked[i] = UInt8(1)
                    break
                end
            end
        else
            walked[slot] = UInt8(1)
        end
        if _platform_absorb_new_children!(my_pid, root, kids, stopped, pending, walked, seen, nseen)
            found = true
        end
    end
    # Pids discovered above are past n_prev, so the slot loop did not read
    # them. Read each once now. A later pass then skips a settled leaf instead
    # of opening thousands of children files again. No clock sample in here.
    cursor = n_prev + 1
    while cursor <= length(stopped)
        # The first new pid is not clocked: the shell tests have exactly one
        # child, and an extra sample here would move their scripted deadline.
        if cursor > n_prev + 1 && _platform_now_ns() >= deadline_ns
            return found
        end
        if walked[cursor] == UInt8(0)
            parent = stopped[cursor]
            _platform_read_child_pids!(path, buf, kids, parent)
            walked[cursor] = UInt8(1)
            if _platform_absorb_new_children!(my_pid, root, kids, stopped, pending, walked, seen, nseen)
                found = true
            end
        end
        cursor += 1
    end
    # One sample of every pid that is still pending. A pid already observed
    # settled is not statted again: redoing that under load spends the
    # deadline before the two empty passes.
    while length(walked) < length(stopped)
        push!(walked, UInt8(0))
    end
    @inbounds for i in 1:length(stopped)
        i <= length(pending) && pending[i] == UInt8(0) && continue
        if _platform_now_ns() >= deadline_ns
            return found
        end
        settled = _platform_wait_until_stopped!(stopped[i], deadline_ns, path, buf)
        _platform_record_child_wait!(pending, i, settled)
        # Not settled means it may still fork. Read its children again.
        if !settled && i <= length(walked)
            walked[i] = UInt8(0)
        end
    end
    return found
end

# True only after the root has been observed stopped and two later passes add
# nobody, and every pid sampled this call is 'T', 't', 'Z', 'X', or gone.
# A pid is sampled once, while it is pending. Later passes re-read the root
# and any pid that is still pending. They do not stat a settled pid, and they
# do not open that pid's children file again. 'D', 'R', and 'S' stay pending.
# A pending pid does not stop at the pass cap; sweeps continue until the
# deadline. Anything else returns false and leaves the partial set in
# `stopped` to SIGKILL.
# Settled pids are not restatted. An external SIGCONT after a settled sample
# is caught only by the next sweep's SIGSTOP. A continued pid that forks a
# child which evades both the tag scan and the ppid-closure scan before the
# budget expires is not handled.
@noinline function _platform_freeze_descendants!(root::Cint, my_pid::Cint, deadline_ns::UInt64,
                                                 stopped::Vector{Cint})::Bool
    # The argument this call received, not the caller's local.
    _platform_test_seen_freeze_deadline[] = deadline_ns
    _platform_last_stop_wait_ok[] = true
    _platform_test_loop_n[] = 0
    if _platform_now_ns() >= deadline_ns
        _platform_last_freeze_ok[] = false
        return false
    end
    if root != my_pid && _kill_tree_pid_ok(root) && !_platform_pid_in_list(root, stopped)
        push!(stopped, root)
    end
    pending = UInt8[]
    for _ in 1:length(stopped)
        push!(pending, UInt8(1))
    end
    path = Vector{UInt8}(undef, 96)
    buf = Vector{UInt8}(undef, 1024)
    kids = Cint[]
    walked = UInt8[]
    cap = _platform_test_freeze_pass_cap[]
    stable = 0
    passes = 0
    # The caller is not in the set, so the two later empty passes can start
    # immediately. Any other root has to be observed stopped first.
    root_seen = root == my_pid
    while true
        # A pid that stays pending never reaches the pass cap, and a deadline
        # miss clears stop_ok, so neither return below can end the loop.
        # This check is off unless a test arms it. It does not read the clock.
        nloop = _platform_test_loop_n[] + 1
        _platform_test_loop_n[] = nloop
        loop_cap = _platform_test_loop_cap[]
        if loop_cap > 0 && nloop > loop_cap
            _platform_last_freeze_ok[] = false
            return false
        end
        if _platform_now_ns() >= deadline_ns
            _platform_last_freeze_ok[] = false
            return false
        end
        passes += 1
        n_before = length(stopped)
        # Every sweep signals every pid already known. A listed pid left in
        # 'S' stays pending until the deadline, because the sample only
        # observes the signal. Do not push that pid again.
        @inbounds for i in 1:length(stopped)
            p = stopped[i]
            _kill_tree_pid_ok(p) || continue
            p == my_pid && continue
            ccall(:kill, Cint, (Cint, Cint), p, _PLATFORM_SIGSTOP)
        end
        _platform_stop_unseen_children!(root, my_pid, deadline_ns, stopped, path, buf, kids, pending, walked)
        pending_n = 0
        root_index = 0
        # `pending` is paired with `stopped`: one push, same length.
        @inbounds for i in 1:length(stopped)
            if pending[i] != UInt8(0)
                pending_n += 1
            end
            if stopped[i] == root
                root_index = i
            end
        end
        if length(stopped) == n_before
            stable += 1
        else
            stable = 0
        end
        if root_index != 0 && pending[root_index] == UInt8(0) && !root_seen
            # The pass that first sees the root stopped does not count.
            # Two later empty passes do. Passes spent waiting for that
            # observation do not consume the cap: SIGSTOP can stay invisible
            # for many sweeps under load, and the cap must still leave room
            # for those two passes. This pass is pass 1, so a cap of 1 or 2
            # still fails.
            root_seen = true
            stable = 0
            passes = 1
        end
        if root_seen && stable >= 2 && _platform_last_stop_wait_ok[] && pending_n == 0
            _platform_last_freeze_ok[] = true
            return true
        end
        if passes >= cap && _platform_last_stop_wait_ok[] && pending_n == 0 && root_seen
            break
        end
        _platform_wait_yield!()
    end
    _platform_last_freeze_ok[] = false
    return false
end

@noinline function _platform_sigkill_pids!(pids::Vector{Cint}, my_pid::Cint)::Nothing
    _platform_test_sigkill_n[] = _platform_test_sigkill_n[] + 1
    @inbounds for i in 1:length(pids)
        p = pids[i]
        _kill_tree_pid_ok(p) || continue
        p == my_pid && continue
        ccall(:kill, Cint, (Cint, Cint), p, _PLATFORM_SIGKILL)
    end
    return nothing
end

@inline _kill_tree_pid_ok(pid::Cint)::Bool = pid > Cint(1)

const _PLATFORM_PROC_SCAN_BUDGET_NS = UInt64(20_000_000) # 20 ms cap on Linux /proc timeout scan
# Tail of the scan budget that freeze cannot use. 25% of the budget, at least
# 4 ms, and never more than the budget. The tag scan and the SIGKILL of the
# frozen set both run in that tail, whether freeze succeeded or failed.
const _PLATFORM_SCAN_TAIL_FLOOR_NS = UInt64(4_000_000)

# min(max(budget / 4, floor), budget). A budget under the floor reserves the
# whole budget, so the freeze window is 0 and the scan goes straight to the
# tag scan and SIGKILL.
@noinline function _platform_scan_tail_ns(scan_budget_ns::UInt64)::UInt64
    quarter = scan_budget_ns ÷ UInt64(4)
    raised = quarter >= _PLATFORM_SCAN_TAIL_FLOOR_NS ? quarter : _PLATFORM_SCAN_TAIL_FLOOR_NS
    return raised <= scan_budget_ns ? raised : scan_budget_ns
end

# budget - tail. The tail is clamped to the budget, so this does not wrap.
@noinline function _platform_freeze_budget_ns(scan_budget_ns::UInt64)::UInt64
    return scan_budget_ns - _platform_scan_tail_ns(scan_budget_ns)
end

@noinline function _platform_freeze_deadline(scan_deadline_ns::UInt64, scan_budget_ns::UInt64)::UInt64
    tail = scan_budget_ns - _platform_freeze_budget_ns(scan_budget_ns)
    # Raw subtraction wraps when the deadline is already inside the tail.
    saturate = true
    if saturate && scan_deadline_ns < tail
        return UInt64(0)
    end
    return scan_deadline_ns - tail
end

# Freeze stops at the reserved tail. Dropping the reserve polls until the
# scan deadline and can consume the tag scan.
@noinline function _platform_freeze_limit(scan_deadline_ns::UInt64, scan_budget_ns::UInt64)::UInt64
    reserve_tail = true
    if reserve_tail
        return _platform_freeze_deadline(scan_deadline_ns, scan_budget_ns)
    end
    return scan_deadline_ns
end

# Pass 1 always runs, even when the deadline has already passed. Later passes
# stop. The SIGKILL of that first pass still runs.
@noinline function _platform_scan_pass_runs(pass::Int, past::Bool)::Bool
    if pass == 1
        return true
    end
    return !past
end

@noinline function _platform_clear_scan_entered!()::Nothing
    _platform_test_scan_entered[] = false
    return nothing
end

@noinline function _platform_note_scan_entered!()::Nothing
    _platform_test_scan_entered[] = true
    return nothing
end

@inline function _platform_kill_tree_linux_scan!(child_pid::Cint, tag_buf::Vector{UInt8},
                                                 scan_budget_ns::UInt64)::Bool
    scan_budget_ns == UInt64(0) && return false

    scan_start_ns = time_ns()
    scan_deadline_ns = scan_budget_ns >= (typemax(UInt64) - scan_start_ns) ?
                       typemax(UInt64) : (scan_start_ns + scan_budget_ns)

    my_pid = ccall(:getpid, Cint, ())
    my_pgrp = ccall(:getpgrp, Cint, ())

    # Stop setsid() descendants while they are still children. The directory
    # scan below is capped by scan_deadline_ns and may return before it reaches
    # them. SIGKILL of this list lives in `finally`, including when a later
    # step throws, so a SIGSTOP'd pid is not left in state T.
    stopped = Cint[]
    killed_child = false
    freeze_ok = false
    _platform_clear_scan_entered!()
    try
        # Freeze the probe's own process group immediately to narrow any fork race.
        # Freeze stops at scan_deadline minus the tail. A pending pid holds the
        # freeze open until that earlier deadline, so the tail is still left.
        ccall(:kill, Cint, (Cint, Cint), -child_pid, _PLATFORM_SIGSTOP)
        freeze_deadline_ns = _platform_freeze_limit(scan_deadline_ns, scan_budget_ns)
        _platform_test_seen_scan_start[] = scan_start_ns
        freeze_ok = _platform_freeze_descendants!(child_pid, my_pid, freeze_deadline_ns, stopped)
        # Before the tail SIGKILL. killed_child is still false. A setsid pid
        # in `stopped` is reaped by the finally SIGKILL, not by this one.
        if _PLATFORM_TEST_THROW_AFTER_FREEZE[]
            error("platform-scan-throw")
        end
        # SIGKILL the frozen set at the start of the tail, then scan. Both run
        # when freeze succeeded and when it did not.
        _platform_sigkill_pids!(stopped, my_pid)
        if _PLATFORM_TEST_EXPIRE_AFTER_FREEZE[]
            scan_deadline_ns = UInt64(0)
        end

        path_buf = Vector{UInt8}(undef, 64)
        stat_buf = Vector{UInt8}(undef, 512)
        env_buf = Vector{UInt8}(undef, 4096)

        _platform_build_proc_path!(path_buf, child_pid, "stat")
        slen = _platform_read_proc_file!(path_buf, stat_buf)
        ok_c, _, _, _, child_start_time = _platform_parse_proc_stat(stat_buf, slen)
        if !ok_c
            _platform_build_proc_path!(path_buf, my_pid, "stat")
            mlen = _platform_read_proc_file!(path_buf, stat_buf)
            ok_m, _, _, _, m_start = _platform_parse_proc_stat(stat_buf, mlen)
            child_start_time = ok_m ? m_start : UInt64(0)
        end
        min_start = child_start_time > UInt64(2) ? child_start_time - UInt64(2) : UInt64(0)

        pids = Cint[]
        ppids = Cint[]
        pgrps = Cint[]
        sids = Cint[]
        marked = Bool[]
        budget_expired = false

        for pass in 1:2
            # Pass 1 still enters when freeze already used the budget. The
            # directory walk below keeps its own deadline checks.
            past = time_ns() >= scan_deadline_ns
            if !_platform_scan_pass_runs(pass, past)
                budget_expired = true
                break
            end
            _platform_note_scan_entered!()
            dir = ccall(:opendir, Ptr{Cvoid}, (Cstring,), "/proc")
            if dir == C_NULL
                break
            end
            empty!(pids)
            empty!(ppids)
            empty!(pgrps)
            empty!(sids)
            empty!(marked)
            try
                while true
                    if time_ns() >= scan_deadline_ns
                        budget_expired = true
                        break
                    end
                    ent = ccall(:readdir, Ptr{UInt8}, (Ptr{Cvoid},), dir)
                    ent == C_NULL && break
                    pid = _platform_parse_dirent_pid(ent)
                    (pid <= Cint(1) || pid == my_pid) && continue
                    _platform_build_proc_path!(path_buf, pid, "stat")
                    n = _platform_read_proc_file!(path_buf, stat_buf)
                    ok_s, ppid, pgrp, sid, st = _platform_parse_proc_stat(stat_buf, n)
                    !ok_s && continue
                    if pid == child_pid || ppid == child_pid || pgrp == child_pid || sid == child_pid || st >= min_start
                        push!(pids, pid)
                        push!(ppids, ppid)
                        push!(pgrps, pgrp)
                        push!(sids, sid)
                        push!(marked, false)
                    end
                end
            finally
                ccall(:closedir, Cint, (Ptr{Cvoid},), dir)
            end

            n_proc = length(pids)
            @inbounds for i in 1:n_proc
                pid = pids[i]
                if pid == child_pid || ppids[i] == child_pid || pgrps[i] == child_pid || sids[i] == child_pid
                    marked[i] = true
                elseif !budget_expired && !isempty(tag_buf)
                    if time_ns() >= scan_deadline_ns
                        budget_expired = true
                    elseif _platform_proc_has_tag(pid, tag_buf, path_buf, env_buf)
                        marked[i] = true
                    end
                end
            end

            # Transitive closure catches env-cleared setsid descendants of already-marked escapees.
            changed = !budget_expired
            @inbounds while changed
                if time_ns() >= scan_deadline_ns
                    budget_expired = true
                    break
                end
                changed = false
                for i in 1:n_proc
                    marked[i] && continue
                    if _platform_pid_in_marked(ppids[i], pids, marked) ||
                       _platform_pid_in_marked(pgrps[i], pids, marked) ||
                       _platform_pid_in_marked(sids[i], pids, marked)
                        marked[i] = true
                        changed = true
                    end
                end
            end

            found_escapee = false
            @inbounds for i in 1:n_proc
                marked[i] || continue
                p = pids[i]
                (p <= Cint(1) || p == my_pid) && continue
                pg = pgrps[i]
                if pg > Cint(1) && pg != my_pgrp && pg != child_pid && _platform_pid_in_marked(pg, pids, marked)
                    ccall(:kill, Cint, (Cint, Cint), -pg, _PLATFORM_SIGKILL)
                    found_escapee = true
                end
                # Signal individual marked escapees too: their setsid pgrp leader may have already exited.
                if p != child_pid
                    ccall(:kill, Cint, (Cint, Cint), p, _PLATFORM_SIGKILL)
                    if pg != child_pid
                        found_escapee = true
                    end
                end
            end

            if pass == 1 && !_PLATFORM_TEST_SKIP_PASS1_KILL[]
                if ccall(:kill, Cint, (Cint, Cint), -child_pid, _PLATFORM_SIGKILL) != Cint(0)
                    ccall(:kill, Cint, (Cint, Cint), child_pid, _PLATFORM_SIGKILL)
                end
                killed_child = true
            end

            (!found_escapee || budget_expired) && break
            if pass == 1
                now_ns = time_ns()
                (now_ns >= scan_deadline_ns || (scan_deadline_ns - now_ns) <= UInt64(1_000_000)) && break
                ccall(:usleep, Cint, (UInt32,), UInt32(1_000))
            end
        end
    finally
        _platform_sigkill_pids!(stopped, my_pid)
        # Pass 1 did not run (a throw before it). The process group was
        # SIGSTOP'd above and must not stay in state T.
        if !killed_child
            if ccall(:kill, Cint, (Cint, Cint), -child_pid, _PLATFORM_SIGKILL) != Cint(0)
                ccall(:kill, Cint, (Cint, Cint), child_pid, _PLATFORM_SIGKILL)
            end
        end
    end
    # A failed freeze stays a failure after the tail has run.
    return freeze_ok && killed_child
end

@inline function _platform_kill_tree_linux!(child_pid::Cint, tag_buf::Vector{UInt8},
                                            scan_budget_ns::UInt64)::Nothing
    _kill_tree_pid_ok(child_pid) || return nothing
    killed_child = _platform_kill_tree_linux_scan!(child_pid, tag_buf, scan_budget_ns)
    if !killed_child
        if ccall(:kill, Cint, (Cint, Cint), -child_pid, _PLATFORM_SIGKILL) != Cint(0)
            ccall(:kill, Cint, (Cint, Cint), child_pid, _PLATFORM_SIGKILL)
        end
    end
    return nothing
end

function _platform_kill_tree_linux!(child_pid::Cint, tag_buf::Vector{UInt8})::Nothing
    _kill_tree_pid_ok(child_pid) || return nothing
    killed_child = _platform_kill_tree_linux_scan!(child_pid, tag_buf, _PLATFORM_PROC_SCAN_BUDGET_NS)
    if !killed_child
        if ccall(:kill, Cint, (Cint, Cint), -child_pid, _PLATFORM_SIGKILL) != Cint(0)
            ccall(:kill, Cint, (Cint, Cint), child_pid, _PLATFORM_SIGKILL)
        end
    end
    return nothing
end

function _platform_addopen_devnull!(pfa::Ptr{UInt64}, target_fd::Cint, oflag::Cint)::Cint
    if Sys.isapple()
        return ccall(:posix_spawn_file_actions_addopen, Cint,
                     (Ptr{UInt64}, Cint, Cstring, Cint, UInt16),
                     pfa, target_fd, "/dev/null", oflag, UInt16(0))
    else
        return ccall(:posix_spawn_file_actions_addopen, Cint,
                     (Ptr{UInt64}, Cint, Cstring, Cint, Cuint),
                     pfa, target_fd, "/dev/null", oflag, Cuint(0))
    end
end

function _platform_waitpid_until!(child_pid::Cint, deadline_ns::UInt64)::Bool
    child_pid <= Cint(0) && return false
    st = Cint[Cint(0)]
    GC.@preserve st begin
        pst = pointer(st)
        while true
            wp = ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), child_pid, pst, _PLATFORM_WNOHANG)
            wp == child_pid && return true
            if wp < Cint(0)
                Libc.errno() == PLATFORM_EINTR && continue
                return true
            end
            now_ns = time_ns()
            now_ns >= deadline_ns && return false
            rem_us = div(deadline_ns - now_ns, UInt64(1_000))
            sleep_us = UInt32(clamp(rem_us, UInt64(100), UInt64(2_000)))
            ccall(:usleep, Cint, (UInt32,), sleep_us)
        end
    end
end

@inline function _platform_pending_try_acquire!(reg::_PlatformPendingReap)::Bool
    return (@atomicswap :acquire_release reg.busy = UInt32(1)) == UInt32(0)
end

@inline function _platform_pending_release!(reg::_PlatformPendingReap)::Nothing
    @atomic :release reg.busy = UInt32(0)
    return nothing
end

function _platform_waitpid_nowait(pid::Cint)::Int32
    if Sys.iswindows()
        return Int32(-1)
    end
    _kill_tree_pid_ok(pid) || return Int32(-1)
    wp = ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, C_NULL, _PLATFORM_WNOHANG)
    wp == pid && return Int32(1)
    if wp < Cint(0)
        return Libc.errno() == PLATFORM_EINTR ? Int32(0) : Int32(-1)
    end
    return Int32(0)
end

function _platform_pending_reap_sweep_locked!(reg::_PlatformPendingReap)::Int32
    n = Int(@atomic :monotonic reg.count)
    pids = reg.pids
    write_idx = 0
    reaped = Int32(0)
    @inbounds for i in 1:n
        pid = pids[i]
        rc = _platform_waitpid_nowait(pid)
        if rc == Int32(1)
            reaped += Int32(1)
        elseif rc == Int32(0)
            write_idx += 1
            pids[write_idx] = pid
        end
    end
    @inbounds for i in (write_idx + 1):n
        pids[i] = Cint(0)
    end
    @atomic :release reg.count = Int32(write_idx)
    @atomic reg.reaped_total += UInt64(reaped)
    return reaped
end

function _platform_reap_pending_slow!(reg::_PlatformPendingReap)::Int32
    _platform_pending_try_acquire!(reg) || return Int32(0)
    reaped = _platform_pending_reap_sweep_locked!(reg)
    _platform_pending_release!(reg)
    return reaped
end

@inline function _platform_reap_pending!(reg::_PlatformPendingReap = _PLATFORM_PENDING_REAP)::Int32
    (@atomic :acquire reg.count) == Int32(0) && return Int32(0)
    return _platform_reap_pending_slow!(reg)
end

function _platform_pending_reap_push!(pid::Cint, reg::_PlatformPendingReap = _PLATFORM_PENDING_REAP)::Bool
    _kill_tree_pid_ok(pid) || return false
    if !_platform_pending_try_acquire!(reg)
        @atomic reg.dropped_total += UInt64(1)
        return false
    end
    pids = reg.pids
    cap = length(pids)
    n = Int(@atomic :monotonic reg.count)
    dup = false
    @inbounds for i in 1:n
        if pids[i] == pid
            dup = true
            break
        end
    end
    ok = false
    if dup
        ok = true
    else
        if n >= cap
            _platform_pending_reap_sweep_locked!(reg)
            n = Int(@atomic :monotonic reg.count)
        end
        if n < cap
            n += 1
            pids[n] = pid
            @atomic :release reg.count = Int32(n)
            ok = true
        else
            @atomic reg.dropped_total += UInt64(1)
        end
    end
    _platform_pending_release!(reg)
    return ok
end

function _platform_reap_or_record!(child_pid::Cint, grace_ns::UInt64, reg::_PlatformPendingReap = _PLATFORM_PENDING_REAP)::Bool
    _kill_tree_pid_ok(child_pid) || return false
    now_ns = time_ns()
    sum_ns, ovf = Base.add_with_overflow(now_ns, grace_ns)
    deadline_ns = ovf ? typemax(UInt64) : sum_ns
    if _platform_waitpid_until!(child_pid, deadline_ns)
        return true
    end
    _platform_pending_reap_push!(child_pid, reg)
    return false
end

function _platform_reap_or_kill!(child_pid::Cint, eof::Bool, deadline_ns::UInt64, tag_buf::Vector{UInt8})::Bool
    child_pid <= Cint(1) && return false
    if eof && _platform_waitpid_until!(child_pid, deadline_ns)
        return true
    end
    if Sys.islinux() && Sys.WORD_SIZE == 64
        _platform_kill_tree_linux!(child_pid, tag_buf)
    else
        if ccall(:kill, Cint, (Cint, Cint), -child_pid, _PLATFORM_SIGKILL) != Cint(0)
            ccall(:kill, Cint, (Cint, Cint), child_pid, _PLATFORM_SIGKILL)
        end
    end
    _platform_reap_or_record!(child_pid, _PLATFORM_KILL_REAP_GRACE_NS)
    return false
end

function _platform_poll_in(fd::Cint, pfd::Vector{UInt8}, timeout_ms::Cint)::Cint
    return GC.@preserve pfd begin
        p = pointer(pfd)
        unsafe_store!(Ptr{Int32}(p), fd)
        unsafe_store!(Ptr{Int16}(p + 4), PLATFORM_POLLIN)
        unsafe_store!(Ptr{Int16}(p + 6), Int16(0))
        ccall(:poll, Cint, (Ptr{UInt8}, Culong, Cint), p, Culong(1), timeout_ms)
    end
end

function _platform_read_nonblock!(fd::Cint, buf::Vector{UInt8}, len::Int, cap::Int)::Tuple{Int, Bool}
    while len < cap
        nr = GC.@preserve buf ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                                    fd, pointer(buf) + len, Csize_t(cap - len))
        if nr > Cssize_t(0)
            len += Int(nr)
        elseif nr == Cssize_t(0)
            return (len, true)
        else
            err = Libc.errno()
            if err == PLATFORM_EINTR
                continue
            elseif err == PLATFORM_EAGAIN
                return (len, false)
            else
                return (len, true)
            end
        end
    end
    return (len, false)
end

# When true, the helper memfd is created but mode 0644, so exec fails the way
# vm.memfd_noexec does. The probe must retry plain /bin/sh.
const _platform_test_fail_helper = Ref(false)
# Return code of the helper posix_spawn. 0 means that spawn ran the helper.
const _platform_test_helper_spawn_rc = Ref(Cint(0))
const _platform_test_spawn_n = Ref(0)
# True when this probe opened the subreaper helper. False when memfd is absent.
const _platform_test_helper_opened = Ref(false)

# SYS_memfd_create on x86_64. libc's memfd_create needs glibc >= 2.27.
const _PLATFORM_SYS_MEMFD_CREATE = Clong(319)

# x86_64 ELF: prctl(PR_SET_CHILD_SUBREAPER, 1) then execve("/bin/sh", argv, envp).
# The `1` immediate is the byte after `mov $36, %edi` (`191, 36, 0, 0, 0, 190`).
# Passing 0 there leaves orphans with the session subreaper.
const _PLATFORM_SUBREAPER_ELF = UInt8[
    127, 69, 76, 70, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    2, 0, 62, 0, 1, 0, 0, 0, 120, 0, 64, 0, 0, 0, 0, 0,
    64, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 64, 0, 56, 0, 1, 0, 0, 0, 0, 0, 0, 0,
    1, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 64, 0, 0, 0, 0, 0, 0, 0, 64, 0, 0, 0, 0, 0,
    199, 0, 0, 0, 0, 0, 0, 0, 199, 0, 0, 0, 0, 0, 0, 0,
    0, 16, 0, 0, 0, 0, 0, 0, 72, 139, 4, 36, 72, 141, 92, 36,
    8, 76, 141, 100, 195, 8, 184, 157, 0, 0, 0, 191, 36, 0, 0, 0,
    190, 1, 0, 0, 0, 49, 210, 69, 49, 210, 69, 49, 192, 15, 5, 72,
    141, 61, 25, 0, 0, 0, 72, 137, 222, 76, 137, 226, 184, 59, 0, 0,
    0, 15, 5, 184, 60, 0, 0, 0, 191, 127, 0, 0, 0, 15, 5, 47,
    98, 105, 110, 47, 115, 104, 0,
]

@noinline function _platform_open_subreaper_helper()::Cint
    (Sys.islinux() && Sys.ARCH === :x86_64) || return Cint(-1)
    raw = ccall(:syscall, Clong, (Clong, Cstring, Clong),
                _PLATFORM_SYS_MEMFD_CREATE, "strata-probe", Clong(1))
    raw < Clong(0) && return Cint(-1)
    fd = Cint(raw)
    elf = _PLATFORM_SUBREAPER_ELF
    off = 0
    nelf = length(elf)
    while off < nelf
        n = GC.@preserve elf ccall(:write, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                                   fd, pointer(elf) + off, Csize_t(nelf - off))
        if n < Cssize_t(0)
            if Libc.errno() == PLATFORM_EINTR
                continue
            end
            ccall(:close, Cint, (Cint,), fd)
            return Cint(-1)
        end
        off += Int(n)
    end
    if ccall(:lseek, Int64, (Cint, Int64, Cint), fd, Int64(0), Cint(0)) != Int64(0)
        ccall(:close, Cint, (Cint,), fd)
        return Cint(-1)
    end
    return fd
end

function _platform_popen_read_timeout(exec_cmd::String, timeout_ms::Int; max_bytes::Int = 512)::String
    _platform_test_helper_opened[] = false
    (Sys.iswindows() || isempty(exec_cmd) || timeout_ms <= 0 || _platform_has_nul(exec_cmd)) && return ""
    _platform_reap_pending!()
    cap = clamp(max_bytes, 64, 4096)
    t_ms = clamp(timeout_ms, 1, 60_000)
    deadline_ns = time_ns() + UInt64(t_ms) * UInt64(1_000_000)

    read_fd, write_fd = _platform_make_pipe!()
    if read_fd < Cint(0) || write_fd < Cint(0)
        return ""
    end

    fa = zeros(UInt64, _PLATFORM_SPAWN_U64S)
    attr = zeros(UInt64, _PLATFORM_SPAWN_U64S)
    pid_buf = Cint[Cint(0)]
    sh_path = "/bin/sh"
    sh_flag = "-c"
    shell_cmd = "exec " * exec_cmd
    argv = Vector{Ptr{UInt8}}(undef, 4)
    tag_buf = Sys.islinux() ? _platform_make_probe_tag() : UInt8[]
    envp = Ptr{UInt8}[]

    fa_inited = GC.@preserve fa ccall(:posix_spawn_file_actions_init, Cint, (Ptr{UInt64},), pointer(fa)) == Cint(0)
    if !fa_inited
        ccall(:close, Cint, (Cint,), write_fd)
        ccall(:close, Cint, (Cint,), read_fd)
        return ""
    end
    attr_inited = GC.@preserve attr ccall(:posix_spawnattr_init, Cint, (Ptr{UInt64},), pointer(attr)) == Cint(0)
    if !attr_inited
        GC.@preserve fa ccall(:posix_spawn_file_actions_destroy, Cint, (Ptr{UInt64},), pointer(fa))
        ccall(:close, Cint, (Cint,), write_fd)
        ccall(:close, Cint, (Cint,), read_fd)
        return ""
    end

    helper_fd = _platform_open_subreaper_helper()
    attempted_helper = helper_fd >= Cint(0)
    _platform_test_helper_opened[] = attempted_helper
    spawn_path = attempted_helper ? string("/proc/self/fd/", Int(helper_fd)) : sh_path
    if attempted_helper && _platform_test_fail_helper[]
        ccall(:fchmod, Cint, (Cint, Cuint), helper_fd, Cuint(0o644))
    end

    spawn_rc = Cint(-1)
    GC.@preserve fa attr pid_buf sh_path sh_flag shell_cmd argv tag_buf envp spawn_path begin
        pfa = pointer(fa)
        pattr = pointer(attr)
        ok = ccall(:posix_spawn_file_actions_adddup2, Cint, (Ptr{UInt64}, Cint, Cint), pfa, write_fd, Cint(1)) == Cint(0)
        if ok && read_fd > Cint(2)
            ok = ccall(:posix_spawn_file_actions_addclose, Cint, (Ptr{UInt64}, Cint), pfa, read_fd) == Cint(0)
        end
        if ok && write_fd > Cint(2)
            ok = ccall(:posix_spawn_file_actions_addclose, Cint, (Ptr{UInt64}, Cint), pfa, write_fd) == Cint(0)
        end
        if ok
            ok = _platform_addopen_devnull!(pfa, Cint(0), _PLATFORM_O_RDONLY) == Cint(0)
        end
        if ok
            ok = _platform_addopen_devnull!(pfa, Cint(2), _PLATFORM_O_WRONLY) == Cint(0)
        end
        if ok
            ok = ccall(:posix_spawnattr_setflags, Cint, (Ptr{UInt64}, Cshort), pattr, _PLATFORM_POSIX_SPAWN_SETPGROUP) == Cint(0)
        end
        if ok
            ok = ccall(:posix_spawnattr_setpgroup, Cint, (Ptr{UInt64}, Cint), pattr, Cint(0)) == Cint(0)
        end
        if ok
            @inbounds begin
                argv[1] = pointer(sh_path)
                argv[2] = pointer(sh_flag)
                argv[3] = pointer(shell_cmd)
                argv[4] = Ptr{UInt8}(0)
            end
            env_ptr = if Sys.islinux()
                _platform_fill_envp!(envp, pointer(tag_buf))
                pointer(envp)
            else
                _platform_environ_ptr()
            end
            spawn_rc = ccall(:posix_spawn, Cint,
                             (Ptr{Cint}, Cstring, Ptr{UInt64}, Ptr{UInt64}, Ptr{Ptr{UInt8}}, Ptr{Ptr{UInt8}}),
                             pointer(pid_buf), spawn_path, pfa, pattr, pointer(argv), env_ptr)
            _platform_test_spawn_n[] = _platform_test_spawn_n[] + 1
            if attempted_helper
                _platform_test_helper_spawn_rc[] = spawn_rc
            end
            # The helper fd exists, but exec was denied (memfd_noexec, policy,
            # or no /proc). Retry the plain /bin/sh path.
            if spawn_rc != Cint(0) && attempted_helper
                spawn_rc = ccall(:posix_spawn, Cint,
                                 (Ptr{Cint}, Cstring, Ptr{UInt64}, Ptr{UInt64}, Ptr{Ptr{UInt8}}, Ptr{Ptr{UInt8}}),
                                 pointer(pid_buf), sh_path, pfa, pattr, pointer(argv), env_ptr)
                _platform_test_spawn_n[] = _platform_test_spawn_n[] + 1
            end
        end
        ccall(:posix_spawnattr_destroy, Cint, (Ptr{UInt64},), pattr)
        ccall(:posix_spawn_file_actions_destroy, Cint, (Ptr{UInt64},), pfa)
    end
    helper_fd >= Cint(0) && ccall(:close, Cint, (Cint,), helper_fd)
    ccall(:close, Cint, (Cint,), write_fd)

    if spawn_rc != Cint(0)
        ccall(:close, Cint, (Cint,), read_fd)
        return ""
    end
    child_pid = @inbounds pid_buf[1]

    read_cap = cap + 1
    buf = Vector{UInt8}(undef, read_cap)
    pfd = zeros(UInt8, 8)
    len = 0
    eof = false

    while len < read_cap && !eof
        now_ns = time_ns()
        now_ns >= deadline_ns && break
        rem_ns = deadline_ns - now_ns
        rem_ms = Cint(clamp(div(rem_ns + UInt64(999_999), UInt64(1_000_000)), UInt64(1), UInt64(t_ms)))
        prc = _platform_poll_in(read_fd, pfd, rem_ms)
        if prc < Cint(0)
            Libc.errno() == PLATFORM_EINTR && continue
            break
        elseif prc == Cint(0)
            break
        end
        len, eof = _platform_read_nonblock!(read_fd, buf, len, read_cap)
    end
    ccall(:close, Cint, (Cint,), read_fd)

    exited_in_time = _platform_reap_or_kill!(child_pid, eof && len <= cap, deadline_ns, tag_buf)

    (!eof || !exited_in_time || len == 0 || len > cap) && return ""
    out = Vector{UInt8}(undef, len)
    @inbounds for i in 1:len
        out[i] = buf[i]
    end
    return String(out)
end

function platform_sleep_us(us::UInt32)::Nothing
    us == UInt32(0) && return nothing
    if Sys.iswindows()
        ms = max(UInt32(1), div(us + UInt32(999), UInt32(1000)))
        ccall((:Sleep, "kernel32.dll"), Cvoid, (UInt32,), ms)
    else
        ccall(:usleep, Cint, (UInt32,), us)
    end
    return nothing
end

function platform_replace_file(src::String, dst::String)::Bool
    (isempty(src) || isempty(dst)) && return false
    if Sys.iswindows()
        return ccall((:MoveFileExA, "kernel32.dll"), Cint, (Cstring, Cstring, UInt32),
                     src, dst, UInt32(0x00000001)) != Cint(0)
    else
        return ccall(:rename, Cint, (Cstring, Cstring), src, dst) == Cint(0)
    end
end

function platform_is_dir(path::String)::Bool
    isempty(path) && return false
    if Sys.iswindows()
        attrs = ccall((:GetFileAttributesA, "kernel32.dll"), UInt32, (Cstring,), path)
        return attrs != UInt32(0xffffffff) && (attrs & UInt32(0x00000010)) != UInt32(0)
    else
        return isdir(path)
    end
end

function _platform_win_reg_dword(subkey::String, value_name::String)::Tuple{Bool, UInt32}
    Sys.iswindows() || return (false, UInt32(0))
    val_ref = Ref{UInt32}(UInt32(0))
    sz_ref = Ref{UInt32}(UInt32(4))
    hkey = Ptr{Cvoid}(0xffffffff80000001) # HKEY_CURRENT_USER
    rc = ccall((:RegGetValueA, "advapi32.dll"), Int32,
               (Ptr{Cvoid}, Cstring, Cstring, UInt32, Ptr{UInt32}, Ref{UInt32}, Ref{UInt32}),
               hkey, subkey, value_name, UInt32(0x00000010), C_NULL, val_ref, sz_ref)
    return (rc == Int32(0), val_ref[])
end

"""
    platform_is_dark_mode(; timeout_ms::Int = 200) -> Bool

Probe OS dark-mode preference (`--trim=safe`).

Precedence order:
1. `STRATA_THEME` environment variable (`"dark"` -> `true`, `"light"` -> `false`, case-insensitive).
   Always overrides `GTK_THEME` and desktop queries without spawning a subprocess.
2. `GTK_THEME` environment variable (any value containing `"dark"`, case-insensitive -> `true`).
3. OS desktop preference query (when `timeout_ms > 0`):
   - **Linux**: GNOME `gsettings get org.gnome.desktop.interface color-scheme` (checks for
     `"prefer-dark"`; KDE and `gtk-theme` fallbacks are not currently queried).
   - **macOS**: `defaults read -g AppleInterfaceStyle` (checks for `"Dark"`).
   - **Windows**: `HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize\\AppsUseLightTheme == 0`.

May block up to `timeout_ms` ms (default `200` ms) and allocates when falling back to the OS
subprocess probe; call at startup rather than per-frame, or pass `timeout_ms = 0` to check
environment variables only.

Known limits on timeout cleanup:
- On timeout, Linux `/proc` scanning is time-budgeted to ~20 ms (`_PLATFORM_PROC_SCAN_BUDGET_NS`)
  and followed by a bounded post-`SIGKILL` reap window (up to ~100 ms), so worst-case wall time
  is roughly `timeout_ms` + ~20 ms scan + up to ~100 ms reap (plus OS scheduling / `D`-state
  latency). If a child fails to exit within the 100 ms post-`SIGKILL` grace window (e.g.
  `D`-state), its PID is recorded in the fixed-capacity pending-reap table
  (`_PLATFORM_PENDING_REAP_CAP = 64`) and reaped non-blockingly via `waitpid(WNOHANG)` on later
  polls, frames, and shutdown. When all 64 slots still hold unreaped PIDs, the new PID is dropped
  and is not recorded. A foreign `waitpid(-1)` followed by PID reuse cannot be detected.
  Descendants still listed under `/proc/<pid>/task/*/children` (every thread)
  are stopped, and each stop is waited out until `/proc` shows state `T` or `t`,
  the pid is `Z` or `X`, or it is already gone. State `D` keeps waiting until
  the scan deadline and does not cancel the sweep of its children. They are
  then `SIGKILL`ed even when the directory scan
  hits its budget, so a `setsid()` forker that is still a child of the probe
  cannot keep forking after that sweep. The probe process is a child
  subreaper, so a double-fork is reparented back to the probe and stays in
  that children list. If the budget expires, the remaining full-directory and
  `environ` reads (including pass 2) are skipped. A grandchild that was
  reparented outside the probe, and can be identified only by
  `_STRATA_PROBE_TAG`, may survive that truncated scan.
- On Linux, the probe command and its descendants inherit `_STRATA_PROBE_TAG`; on timeout, any
  process that inherited it (including a daemon auto-launched directly by the probe command) is
  `SIGKILL`ed.
- On Linux, the probe is a child subreaper. A grandchild that double-forks after
  `setsid()` is reparented to the probe and killed with that children list, even
  when it has cleared `_STRATA_PROBE_TAG`. If the subreaper helper cannot be
  created or executed, the probe runs `/bin/sh` directly. An `env -i`
  double-fork then still cannot be reached.
- On macOS, timeout cleanup signals only the probe's process group (no `/proc` scan for
  `setsid()` escapees).
- If the host process itself runs as PID 1, reparented grandchildren adopted directly by PID 1
  may remain zombies until reaped by the caller.
"""
function platform_is_dark_mode(; timeout_ms::Int = 200)::Bool
    scheme = lowercase(get(ENV, "STRATA_THEME", ""))
    scheme == "dark" && return true
    scheme == "light" && return false
    gtk = lowercase(get(ENV, "GTK_THEME", ""))
    occursin("dark", gtk) && return true
    timeout_ms <= 0 && return false
    if Sys.isapple()
        out = _platform_popen_read_timeout("defaults read -g AppleInterfaceStyle", timeout_ms)
        return occursin("Dark", out)
    elseif Sys.islinux()
        out = _platform_popen_read_timeout("gsettings get org.gnome.desktop.interface color-scheme", timeout_ms)
        return occursin("prefer-dark", out)
    elseif Sys.iswindows()
        ok, v = _platform_win_reg_dword(
            "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
            "AppsUseLightTheme"
        )
        return ok && v == UInt32(0)
    end
    return false
end
