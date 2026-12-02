# Cross-Platform OS Abstraction Layer (Linux / Windows / macOS).
# Adapter layer: zero Framebuffer references, 100% concrete and --trim=safe.

const LIBSDL2 = Sys.iswindows() ? "SDL2.dll" :
                (Sys.isapple()   ? "libSDL2-2.0.0.dylib" : "libSDL2-2.0.so.0")

const LIBFREETYPE = Sys.iswindows() ? "freetype.dll" :
                    (Sys.isapple()   ? "libfreetype.6.dylib" : "libfreetype.so.6")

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
    platform_build_file_dialog_cmd(os::Symbol, title::String, start_dir::String, mode::FileDialogMode, default_name::String) -> String

Build the OS-native shell command for [`native_open_file`](@ref), [`native_save_file`](@ref),
or [`native_open_folder`](@ref).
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

@inline _kill_tree_pid_ok(pid::Cint)::Bool = pid > Cint(1)

const _PLATFORM_PROC_SCAN_BUDGET_NS = UInt64(20_000_000) # 20 ms cap on Linux /proc timeout scan

@inline function _platform_kill_tree_linux_scan!(child_pid::Cint, tag_buf::Vector{UInt8},
                                                 scan_budget_ns::UInt64)::Bool
    scan_budget_ns == UInt64(0) && return false

    scan_start_ns = time_ns()
    scan_deadline_ns = scan_budget_ns >= (typemax(UInt64) - scan_start_ns) ?
                       typemax(UInt64) : (scan_start_ns + scan_budget_ns)

    my_pid = ccall(:getpid, Cint, ())
    my_pgrp = ccall(:getpgrp, Cint, ())

    # Freeze the probe's own process group immediately to narrow any fork race.
    ccall(:kill, Cint, (Cint, Cint), -child_pid, _PLATFORM_SIGSTOP)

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
    killed_child = false
    budget_expired = false

    for pass in 1:2
        if time_ns() >= scan_deadline_ns
            budget_expired = true
            break
        end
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

        if pass == 1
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

    return killed_child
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

function _platform_popen_read_timeout(exec_cmd::String, timeout_ms::Int; max_bytes::Int = 512)::String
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

    spawn_rc = Cint(-1)
    GC.@preserve fa attr pid_buf sh_path sh_flag shell_cmd argv tag_buf envp begin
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
                             pointer(pid_buf), sh_path, pfa, pattr, pointer(argv), env_ptr)
        end
        ccall(:posix_spawnattr_destroy, Cint, (Ptr{UInt64},), pattr)
        ccall(:posix_spawn_file_actions_destroy, Cint, (Ptr{UInt64},), pfa)
    end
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
  If the scan budget expires on a busy host, remaining `/proc` and `environ` reads
  (including pass 2) are skipped and cleanup falls back to `SIGKILL` on the probe's process
  group only, so undiscovered `setsid()` escapees may survive.
- On Linux, the probe command and its descendants inherit `_STRATA_PROBE_TAG`; on timeout, any
  process that inherited it (including a daemon auto-launched directly by the probe command) is
  `SIGKILL`ed.
- On Linux, a grandchild that both clears its environment (`env -i`) and double-forks after
  `setsid()` loses both its `/proc` parent link and `_STRATA_PROBE_TAG` and cannot be reached.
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
