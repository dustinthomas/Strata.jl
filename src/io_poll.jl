# Trim-Safe Non-Blocking Cross-Platform Hardware I/O Adapter (Platform Shell).
# Supports Linux/macOS POSIX poll() + Windows Winsock2 (ws2_32.dll) WSAPoll(),
# TCP (client/listener/accept/non-blocking connect), UDP, Unix domain stream sockets (AF_UNIX),
# Windows named pipes (\\.\pipe\...), and Linux/macOS/Windows Serial (termios / Win32).
# Zero external deps, zero Julia Tasks, 0 B steady-state polling inside step_fn.

@enum IOTransportKind::UInt8 begin
    IO_NONE   = 0x00
    IO_TCP    = 0x01
    IO_UDP    = 0x02
    IO_SERIAL = 0x03
    IO_UNIX   = 0x04
end
"""
    IOTransportKind
    IO_NONE
    IO_TCP
    IO_UDP
    IO_SERIAL
    IO_UNIX

Transport kind (`UInt8` enum) for [`IOPollEndpoint`](@ref).
"""
IOTransportKind, IO_NONE, IO_TCP, IO_UDP, IO_SERIAL, IO_UNIX

const _AF_UNIX              = Cint(1)
const _AF_INET              = Cint(2)
const _SOCKADDR_UN_BUF_LEN  = 112
const _UNIX_MAX_PATH_LINUX  = 107
const _UNIX_MAX_PATH_MACOS  = 103
const _WIN_PIPE_MAX_LEN     = 256
const _S_IFMT               = UInt32(0xf000)
const _S_IFSOCK             = UInt32(0xc000)
# Julia 1.12 uv_stat_t layout (include/julia/uv.h): uint64_t st_dev at 0, st_ino at 48.
# Do NOT use jl_stat_dev/jl_stat_ino (they return 32-bit unsigned int and truncate).
const _UV_STAT_DEV_OFF      = 0
const _UV_STAT_INO_OFF      = 48
const _UV_STAT_MIN_BYTES    = 56
const _SOCK_STREAM   = Cint(1)
const _SOCK_DGRAM    = Cint(2)
const _O_RDWR        = Cint(2)
const _O_NOCTTY      = Cint(256)
const _F_GETFL       = Cint(3)
const _F_SETFL       = Cint(4)
const _TCSANOW       = Cint(0)
const _CS8           = UInt32(48)
const _CREAD         = UInt32(128)
const _CLOCAL        = UInt32(2048)
const _CSIZE         = UInt32(48)
const _PARENB        = UInt32(256)
const _CSTOPB        = UInt32(64)
const _INVALID_WSOCK = typemax(UInt64)
const _WIN_PIPE_READMODE_BYTE      = UInt32(0x00000000)
const _WIN_PIPE_NOWAIT             = UInt32(0x00000001)
const _WIN_DCB_LENGTH              = UInt32(28)
const _WIN_DCB_FLAG_BINARY         = UInt32(1) << 0   # fBinary = 1 (required on Win32)
const _WIN_DCB_FLAG_DTR_ENABLE     = UInt32(1) << 4   # fDtrControl = DTR_CONTROL_ENABLE (1)
const _WIN_DCB_FLAG_RTS_ENABLE     = UInt32(1) << 12  # fRtsControl = RTS_CONTROL_ENABLE (1)
# Raw 8N1 DCB flags: binary mode, static DTR/RTS asserted without handshaking;
# fParity, fOutxCtsFlow, fOutxDsrFlow, fDsrSensitivity, fTXContinueOnXoff,
# fOutX, fInX, fErrorChar, fNull, and fAbortOnError are all explicitly 0.
const _WIN_DCB_RAW_FLAGS           = _WIN_DCB_FLAG_BINARY | _WIN_DCB_FLAG_DTR_ENABLE | _WIN_DCB_FLAG_RTS_ENABLE
const _WIN_SERIAL_WRITE_TIMEOUT_MS = UInt32(1)

const _WSA_INITED = Ref(false)
const _WSA_DATA   = zeros(UInt8, 512)

"""
    IOPollEndpoint(; rx_capacity::Int = 4096)

Trim-safe non-blocking TCP, UDP, Unix domain stream socket (`AF_UNIX`), Windows named-pipe
(`\\\\.\\pipe\\...`), and Serial (`termios` / Win32) endpoint polled via POSIX `poll()` or
Windows Winsock2 `WSAPoll()` / `PeekNamedPipe` (`0 B` steady-state polling).

# Stable fields

`connected`, `bytes_rx`, `bytes_tx`, and `packets_rx` are the supported reads. Send with `io_write`, `io_send_tcp`, and `io_send_udp`.

# Do not read or construct positionally

`fd`, buffers, and the Winsock handle are transport scratch. Do not build an `IOPollEndpoint` by field position.
"""
mutable struct IOPollEndpoint
    fd::Int32
    wsock_handle::UInt64
    kind::IOTransportKind
    rx_buf::Vector{UInt8}
    rx_len::Int32
    pollfd_buf::Vector{UInt8}
    addr_buf::Vector{UInt8}
    addr_len_buf::Vector{UInt32}
    termios_buf::Vector{UInt8}
    bytes_rx::Int64
    bytes_tx::Int64
    packets_rx::Int64
    connected::Bool
    connecting::Bool
    win_serial_is_pipe::Bool
    unix_listen_path::String
    unix_listen_dev::UInt64
    unix_listen_ino::UInt64
    unix_listen_owned::Bool
end

function IOPollEndpoint(; rx_capacity::Int = 4096)
    cap = max(rx_capacity, 256)
    return IOPollEndpoint(
        Int32(-1), _INVALID_WSOCK, IO_NONE,
        zeros(UInt8, cap), Int32(0),
        zeros(UInt8, 16), zeros(UInt8, _SOCKADDR_UN_BUF_LEN), UInt32[UInt32(16)], zeros(UInt8, 64),
        Int64(0), Int64(0), Int64(0), false, false, false,
        "", UInt64(0), UInt64(0), false
    )
end

"""
    io_is_open(ep::IOPollEndpoint) -> Bool

Return `true` if `ep` currently holds an open OS socket or serial descriptor (`0 B` allocation).
"""
@inline function io_is_open(ep::IOPollEndpoint)::Bool
    Sys.iswindows() && return ep.wsock_handle != _INVALID_WSOCK
    return ep.fd >= Int32(0)
end

function _wsa_ensure_init!()::Nothing
    Sys.iswindows() || return nothing
    if !_WSA_INITED[]
        GC.@preserve _WSA_DATA ccall((:WSAStartup, LIBWS2), Cint, (UInt16, Ptr{UInt8}), UInt16(0x0202), pointer(_WSA_DATA))
        _WSA_INITED[] = true
    end
    return nothing
end

@inline function _sock_last_err()::Cint
    Sys.iswindows() && return ccall((:WSAGetLastError, LIBWS2), Cint, ())
    return Libc.errno()
end

function _uv_stat_dev_ino(statbuf::Vector{UInt8})::Tuple{Bool, UInt64, UInt64}
    length(statbuf) < _UV_STAT_MIN_BYTES && return (false, UInt64(0), UInt64(0))
    return GC.@preserve statbuf begin
        p = pointer(statbuf)
        dev = unsafe_load(Ptr{UInt64}(p + _UV_STAT_DEV_OFF))
        ino = unsafe_load(Ptr{UInt64}(p + _UV_STAT_INO_OFF))
        (true, dev, ino)
    end
end

function _unix_lstat_sock(path::String)::Tuple{Bool, UInt64, UInt64}
    Sys.iswindows() && return (false, UInt64(0), UInt64(0))
    sz = Int(ccall(:jl_sizeof_stat, Cint, ()))
    sz < _UV_STAT_MIN_BYTES && return (false, UInt64(0), UInt64(0))
    statbuf = zeros(UInt8, sz)
    rc = GC.@preserve statbuf ccall(:jl_lstat, Cint, (Cstring, Ptr{UInt8}), path, pointer(statbuf))
    rc == Cint(0) || return (false, UInt64(0), UInt64(0))
    mode = GC.@preserve statbuf ccall(:jl_stat_mode, UInt32, (Ptr{UInt8},), pointer(statbuf))
    (mode & _S_IFMT) == _S_IFSOCK || return (false, UInt64(0), UInt64(0))
    return _uv_stat_dev_ino(statbuf)
end

function _unix_unlink_if_owned!(path::String, expected_dev::UInt64, expected_ino::UInt64)::Nothing
    ok, dev, ino = _unix_lstat_sock(path)
    if ok && dev == expected_dev && ino == expected_ino
        ccall(:unlink, Cint, (Cstring,), path)
    end
    return nothing
end

"""
    io_close!(ep::IOPollEndpoint)

Close the OS socket, named pipe, or serial descriptor owned by `ep` and reset its state.
For an owned `AF_UNIX` listener socket, unlinks the socket path only if it still refers to
the same `(dev, ino)` socket inode created by [`io_listen_unix!`](@ref).
"""
function io_close!(ep::IOPollEndpoint)::Nothing
    if Sys.iswindows()
        if ep.wsock_handle != _INVALID_WSOCK
            if ep.kind == IO_SERIAL || ep.kind == IO_UNIX
                ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), Ptr{Cvoid}(ep.wsock_handle))
            else
                ccall((:closesocket, LIBWS2), Cint, (UInt64,), ep.wsock_handle)
            end
        end
        ep.wsock_handle = _INVALID_WSOCK
        ep.win_serial_is_pipe = false
    else
        if ep.fd >= Int32(0)
            ccall(:close, Cint, (Cint,), Cint(ep.fd))
        end
        ep.fd = Int32(-1)
        if ep.unix_listen_owned && !isempty(ep.unix_listen_path)
            _unix_unlink_if_owned!(ep.unix_listen_path, ep.unix_listen_dev, ep.unix_listen_ino)
        end
    end
    ep.unix_listen_path = ""
    ep.unix_listen_dev = UInt64(0)
    ep.unix_listen_ino = UInt64(0)
    ep.unix_listen_owned = false
    ep.kind = IO_NONE
    ep.rx_len = Int32(0)
    ep.connected = false
    ep.connecting = false
    return nothing
end

@inline function _htons16(p::UInt16)::UInt16
    return ((p & 0x00ff) << 8) | ((p >> 8) & 0x00ff)
end

function _set_nonblock!(fd::Cint)::Bool
    fl = ccall(:fcntl, Cint, (Cint, Cint, Cint...), fd, _F_GETFL, Cint(0))
    fl < Cint(0) && return false
    return ccall(:fcntl, Cint, (Cint, Cint, Cint...), fd, _F_SETFL, fl | PLATFORM_O_NONBLOCK) >= Cint(0)
end

function _ws2_set_nonblock!(ws::UInt64)::Bool
    Sys.iswindows() || return false
    mode = UInt32[UInt32(1)]
    return GC.@preserve mode ccall((:ioctlsocket, LIBWS2), Cint, (UInt64, Int32, Ptr{UInt32}),
                                   ws, Int32(-2147195266), pointer(mode)) == Cint(0) # FIONBIO
end

function _set_nosigpipe!(fd::Cint)::Nothing
    if Sys.isapple()
        one = Int32[Int32(1)]
        GC.@preserve one ccall(:setsockopt, Cint, (Cint, Cint, Cint, Ptr{Int32}, UInt32),
                               fd, PLATFORM_SOL_SOCKET, PLATFORM_SO_NOSIGPIPE, pointer(one), UInt32(4))
    end
    return nothing
end

function _fill_sockaddr_in!(addr_buf::Vector{UInt8}, host::String, port::UInt16)::Bool
    ok, ip_be = platform_parse_ipv4_be(host)
    ok || return false
    platform_pack_sockaddr_in!(addr_buf, platform_os_symbol(), ip_be, port)
    return true
end

function _fill_sockaddr_un!(addr_buf::Vector{UInt8}, path::String, os::Symbol = platform_os_symbol())::UInt32
    os === :windows && return UInt32(0)
    length(addr_buf) < _SOCKADDR_UN_BUF_LEN && return UInt32(0)
    n = ncodeunits(path)
    n == 0 && return UInt32(0)
    # Reject Linux abstract namespace sockets (leading NUL) and any embedded/trailing NUL.
    @inbounds codeunit(path, 1) == 0x00 && return UInt32(0)
    max_len = os === :macos ? _UNIX_MAX_PATH_MACOS : _UNIX_MAX_PATH_LINUX
    n > max_len && return UInt32(0)
    @inbounds for i in 1:n
        codeunit(path, i) == 0x00 && return UInt32(0)
    end
    @inbounds for i in 1:_SOCKADDR_UN_BUF_LEN
        addr_buf[i] = 0x00
    end
    total_len = UInt32(2 + n + 1)
    @inbounds begin
        if os === :macos
            addr_buf[1] = UInt8(total_len) # sun_len
            addr_buf[2] = UInt8(1)         # AF_UNIX
        else
            addr_buf[1] = UInt8(1)         # AF_UNIX little-endian low byte
            addr_buf[2] = UInt8(0)
        end
        for i in 1:n
            addr_buf[2 + i] = codeunit(path, i)
        end
        addr_buf[3 + n] = 0x00
    end
    return total_len
end

function _poll_single(ep::IOPollEndpoint, events::Int16, timeout_ms::Int32)::Tuple{Int32, Int16}
    if Sys.iswindows()
        ep.wsock_handle == _INVALID_WSOCK && return (Int32(-1), Int16(0))
        rev = Int16(0)
        prc = GC.@preserve ep begin
            p = pointer(ep.pollfd_buf)
            unsafe_store!(Ptr{UInt64}(p), ep.wsock_handle)
            unsafe_store!(Ptr{Int16}(p + 8), events)
            unsafe_store!(Ptr{Int16}(p + 10), Int16(0))
            r = ccall((:WSAPoll, LIBWS2), Cint, (Ptr{UInt8}, UInt32, Cint), p, UInt32(1), Cint(timeout_ms))
            rev = unsafe_load(Ptr{Int16}(p + 10))
            r
        end
        return (Int32(prc), rev)
    else
        ep.fd < Int32(0) && return (Int32(-1), Int16(0))
        rev = Int16(0)
        prc = GC.@preserve ep begin
            p = pointer(ep.pollfd_buf)
            unsafe_store!(Ptr{Int32}(p), ep.fd)
            unsafe_store!(Ptr{Int16}(p + 4), events)
            unsafe_store!(Ptr{Int16}(p + 6), Int16(0))
            r = ccall(:poll, Cint, (Ptr{UInt8}, Culong, Cint), p, Culong(1), Cint(timeout_ms))
            rev = unsafe_load(Ptr{Int16}(p + 6))
            r
        end
        return (Int32(prc), rev)
    end
end

"""
    io_local_port(ep::IOPollEndpoint) -> UInt16

Return the bound local TCP/UDP port of `ep` in host byte order (or `UInt16(0)` if unbound).
"""
function io_local_port(ep::IOPollEndpoint)::UInt16
    (io_is_open(ep) && (ep.kind == IO_TCP || ep.kind == IO_UDP)) || return UInt16(0)
    ep.addr_len_buf[1] = UInt32(16)
    rc = if Sys.iswindows()
        GC.@preserve ep ccall((:getsockname, LIBWS2), Cint, (UInt64, Ptr{UInt8}, Ptr{UInt32}),
                              ep.wsock_handle, pointer(ep.addr_buf), pointer(ep.addr_len_buf))
    else
        GC.@preserve ep ccall(:getsockname, Cint, (Cint, Ptr{UInt8}, Ptr{UInt32}),
                              Cint(ep.fd), pointer(ep.addr_buf), pointer(ep.addr_len_buf))
    end
    rc != Cint(0) && return UInt16(0)
    p_be = GC.@preserve ep unsafe_load(Ptr{UInt16}(pointer(ep.addr_buf) + 2))
    return _htons16(p_be)
end

"""
    io_open_udp!(ep::IOPollEndpoint; host = "127.0.0.1", port = UInt16(0)) -> Bool

Open a non-blocking UDP socket bound to `(host, port)`, returning `true` on success.
"""
function io_open_udp!(ep::IOPollEndpoint; host::String = "127.0.0.1", port::UInt16 = UInt16(0))::Bool
    io_close!(ep)
    _fill_sockaddr_in!(ep.addr_buf, host, port) || return false
    if Sys.iswindows()
        _wsa_ensure_init!()
        ws = ccall((:socket, LIBWS2), UInt64, (Cint, Cint, Cint), _AF_INET, _SOCK_DGRAM, Cint(0))
        ws == _INVALID_WSOCK && return false
        one = Int32[Int32(1)]
        GC.@preserve one ccall((:setsockopt, LIBWS2), Cint, (UInt64, Cint, Cint, Ptr{Int32}, Cint),
                               ws, PLATFORM_SOL_SOCKET, PLATFORM_SO_REUSEADDR, pointer(one), Cint(4))
        rc = GC.@preserve ep ccall((:bind, LIBWS2), Cint, (UInt64, Ptr{UInt8}, Cint), ws, pointer(ep.addr_buf), Cint(16))
        if !_ws2_set_nonblock!(ws) || rc != Cint(0)
            ccall((:closesocket, LIBWS2), Cint, (UInt64,), ws)
            return false
        end
        ep.wsock_handle = ws
    else
        fd = ccall(:socket, Cint, (Cint, Cint, Cint), _AF_INET, _SOCK_DGRAM, Cint(0))
        fd < Cint(0) && return false
        one = Int32[Int32(1)]
        GC.@preserve one ccall(:setsockopt, Cint, (Cint, Cint, Cint, Ptr{Int32}, UInt32),
                               fd, PLATFORM_SOL_SOCKET, PLATFORM_SO_REUSEADDR, pointer(one), UInt32(4))
        rc = GC.@preserve ep ccall(:bind, Cint, (Cint, Ptr{UInt8}, UInt32), fd, pointer(ep.addr_buf), UInt32(16))
        if !_set_nonblock!(fd) || rc != Cint(0)
            ccall(:close, Cint, (Cint,), fd)
            return false
        end
        ep.fd = Int32(fd)
    end
    ep.kind = IO_UDP
    ep.connected = true
    return true
end

"""
    io_listen_tcp!(ep::IOPollEndpoint; host = "127.0.0.1", port = UInt16(0), backlog = Int32(8)) -> Bool

Open a non-blocking listening TCP socket on `(host, port)`, returning `true` on success.
"""
function io_listen_tcp!(ep::IOPollEndpoint; host::String = "127.0.0.1", port::UInt16 = UInt16(0),
                        backlog::Int32 = Int32(4))::Bool
    io_close!(ep)
    _fill_sockaddr_in!(ep.addr_buf, host, port) || return false
    if Sys.iswindows()
        _wsa_ensure_init!()
        ws = ccall((:socket, LIBWS2), UInt64, (Cint, Cint, Cint), _AF_INET, _SOCK_STREAM, Cint(0))
        ws == _INVALID_WSOCK && return false
        one = Int32[Int32(1)]
        GC.@preserve one ccall((:setsockopt, LIBWS2), Cint, (UInt64, Cint, Cint, Ptr{Int32}, Cint),
                               ws, PLATFORM_SOL_SOCKET, PLATFORM_SO_REUSEADDR, pointer(one), Cint(4))
        rc = GC.@preserve ep ccall((:bind, LIBWS2), Cint, (UInt64, Ptr{UInt8}, Cint), ws, pointer(ep.addr_buf), Cint(16))
        if !_ws2_set_nonblock!(ws) || rc != Cint(0) || ccall((:listen, LIBWS2), Cint, (UInt64, Cint), ws, Cint(backlog)) != Cint(0)
            ccall((:closesocket, LIBWS2), Cint, (UInt64,), ws)
            return false
        end
        ep.wsock_handle = ws
    else
        fd = ccall(:socket, Cint, (Cint, Cint, Cint), _AF_INET, _SOCK_STREAM, Cint(0))
        fd < Cint(0) && return false
        one = Int32[Int32(1)]
        GC.@preserve one ccall(:setsockopt, Cint, (Cint, Cint, Cint, Ptr{Int32}, UInt32),
                               fd, PLATFORM_SOL_SOCKET, PLATFORM_SO_REUSEADDR, pointer(one), UInt32(4))
        _set_nosigpipe!(fd)
        rc = GC.@preserve ep ccall(:bind, Cint, (Cint, Ptr{UInt8}, UInt32), fd, pointer(ep.addr_buf), UInt32(16))
        if !_set_nonblock!(fd) || rc != Cint(0) || ccall(:listen, Cint, (Cint, Cint), fd, Cint(backlog)) != Cint(0)
            ccall(:close, Cint, (Cint,), fd)
            return false
        end
        ep.fd = Int32(fd)
    end
    ep.kind = IO_TCP
    ep.connected = true
    return true
end

"""
    io_has_pending_accept(listener::IOPollEndpoint) -> Bool

Return `true` if `listener` has an incoming TCP or `AF_UNIX` connection ready to
[`io_accept_tcp!`](@ref) or [`io_accept_unix!`](@ref) (`0 B` allocation).
"""
function io_has_pending_accept(listener::IOPollEndpoint)::Bool
    (io_is_open(listener) && (listener.kind == IO_TCP || (!Sys.iswindows() && listener.kind == IO_UNIX))) || return false
    prc, rev = _poll_single(listener, PLATFORM_POLLIN, Int32(0))
    return prc > Int32(0) && (rev & PLATFORM_POLLIN) != Int16(0)
end

"""
    io_accept_tcp!(listener::IOPollEndpoint, client::IOPollEndpoint) -> Bool

Accept a pending non-blocking TCP connection from `listener` into `client`, returning `true` on success.
"""
function io_accept_tcp!(listener::IOPollEndpoint, client::IOPollEndpoint)::Bool
    (io_is_open(listener) && listener.kind == IO_TCP) || return false
    client.addr_len_buf[1] = UInt32(16)
    if Sys.iswindows()
        cws = GC.@preserve client ccall((:accept, LIBWS2), UInt64, (UInt64, Ptr{UInt8}, Ptr{Cint}),
                                        listener.wsock_handle, pointer(client.addr_buf), Ptr{Cint}(pointer(client.addr_len_buf)))
        cws == _INVALID_WSOCK && return false
        if !_ws2_set_nonblock!(cws)
            ccall((:closesocket, LIBWS2), Cint, (UInt64,), cws)
            return false
        end
        io_close!(client)
        client.wsock_handle = cws
    else
        cfd = GC.@preserve client ccall(:accept, Cint, (Cint, Ptr{UInt8}, Ptr{UInt32}),
                                        Cint(listener.fd), pointer(client.addr_buf), pointer(client.addr_len_buf))
        cfd < Cint(0) && return false
        _set_nosigpipe!(cfd)
        if !_set_nonblock!(cfd)
            ccall(:close, Cint, (Cint,), cfd)
            return false
        end
        io_close!(client)
        client.fd = Int32(cfd)
    end
    client.kind = IO_TCP
    client.connected = true
    client.connecting = false
    return true
end

"""
    io_begin_connect_tcp!(ep::IOPollEndpoint, host::String, port::UInt16) -> Bool

Initiate a non-blocking TCP connection to `(host, port)`. Poll completion with [`io_poll_connect_tcp!`](@ref).
"""
function io_begin_connect_tcp!(ep::IOPollEndpoint, host::String, port::UInt16)::Bool
    io_close!(ep)
    _fill_sockaddr_in!(ep.addr_buf, host, port) || return false
    if Sys.iswindows()
        _wsa_ensure_init!()
        ws = ccall((:socket, LIBWS2), UInt64, (Cint, Cint, Cint), _AF_INET, _SOCK_STREAM, Cint(0))
        ws == _INVALID_WSOCK && return false
        if !_ws2_set_nonblock!(ws)
            ccall((:closesocket, LIBWS2), Cint, (UInt64,), ws)
            return false
        end
        rc = GC.@preserve ep ccall((:connect, LIBWS2), Cint, (UInt64, Ptr{UInt8}, Cint), ws, pointer(ep.addr_buf), Cint(16))
        if rc != Cint(0) && _sock_last_err() != PLATFORM_EINPROGRESS
            ccall((:closesocket, LIBWS2), Cint, (UInt64,), ws)
            return false
        end
        ep.wsock_handle = ws
        ep.connected = (rc == Cint(0))
        ep.connecting = (rc != Cint(0))
    else
        fd = ccall(:socket, Cint, (Cint, Cint, Cint), _AF_INET, _SOCK_STREAM, Cint(0))
        fd < Cint(0) && return false
        _set_nosigpipe!(fd)
        if !_set_nonblock!(fd)
            ccall(:close, Cint, (Cint,), fd)
            return false
        end
        rc = GC.@preserve ep ccall(:connect, Cint, (Cint, Ptr{UInt8}, UInt32), fd, pointer(ep.addr_buf), UInt32(16))
        if rc != Cint(0) && _sock_last_err() != PLATFORM_EINPROGRESS
            ccall(:close, Cint, (Cint,), fd)
            return false
        end
        ep.fd = Int32(fd)
        ep.connected = (rc == Cint(0))
        ep.connecting = (rc != Cint(0))
    end
    ep.kind = IO_TCP
    return true
end

"""
    io_poll_connect_tcp!(ep::IOPollEndpoint) -> Int32

Check status of an in-flight [`io_begin_connect_tcp!`](@ref): returns `Int32(1)` if connected,
`Int32(0)` if still pending, or `Int32(-1)` on error.
"""
function io_poll_connect_tcp!(ep::IOPollEndpoint)::Int32
    io_is_open(ep) || return Int32(-1)
    ep.connected && return Int32(1)
    ep.connecting || return Int32(-1)
    prc, rev = _poll_single(ep, PLATFORM_POLLOUT, Int32(0))
    prc < Int32(0) && (_sock_last_err() == PLATFORM_EINTR ? (return Int32(0)) : (io_close!(ep); return Int32(-1)))
    prc == Int32(0) && return Int32(0)
    if (rev & (PLATFORM_POLLERR | PLATFORM_POLLHUP)) != Int16(0) && (rev & PLATFORM_POLLOUT) == Int16(0)
        io_close!(ep)
        return Int32(-1)
    end
    so_err = Int32[Int32(0)]
    len_v = UInt32[UInt32(4)]
    if Sys.iswindows()
        GC.@preserve so_err len_v ccall((:getsockopt, LIBWS2), Cint, (UInt64, Cint, Cint, Ptr{Int32}, Ptr{Cint}),
                                        ep.wsock_handle, PLATFORM_SOL_SOCKET, PLATFORM_SO_ERROR, pointer(so_err), Ptr{Cint}(pointer(len_v)))
    else
        GC.@preserve so_err len_v ccall(:getsockopt, Cint, (Cint, Cint, Cint, Ptr{Int32}, Ptr{UInt32}),
                                        Cint(ep.fd), PLATFORM_SOL_SOCKET, PLATFORM_SO_ERROR, pointer(so_err), pointer(len_v))
    end
    so_err[1] != Int32(0) && (io_close!(ep); return Int32(-1))
    ep.connected = true
    ep.connecting = false
    return Int32(1)
end

"""
    io_open_tcp!(ep::IOPollEndpoint, host::String, port::UInt16; timeout_ms = Int32(500)) -> Bool

Open a non-blocking TCP client connection to `(host, port)` waiting up to `timeout_ms` for connect completion.
"""
function io_open_tcp!(ep::IOPollEndpoint, host::String, port::UInt16; timeout_ms::Int32 = Int32(500))::Bool
    io_begin_connect_tcp!(ep, host, port) || return false
    ep.connected && return true
    prc, _ = _poll_single(ep, PLATFORM_POLLOUT, timeout_ms)
    prc <= Int32(0) && (io_close!(ep); return false)
    return io_poll_connect_tcp!(ep) == Int32(1)
end

"""
    io_listen_unix!(ep::IOPollEndpoint, path::String; backlog = Int32(4)) -> Bool

Open a non-blocking listening Unix domain stream socket (`AF_UNIX`) bound to `path`,
returning `true` on success (always `false` on Windows).

# Security & filesystem behavior

- Prefer placing listener sockets inside a `0700` directory rather than calling `chmod 0600`
  after `bind()`, which leaves a `umask` race window.
- Does **not** blindly unlink an existing file at `path`; if a socket file already exists,
  `bind()` fails and this returns `false`. Callers should remove known-stale socket files
  themselves before calling `io_listen_unix!`.
- On [`io_close!`](@ref), the owned listener unlinks `path` only if `lstat` confirms it is
  still the same socket inode (`dev`, `ino`) created by this endpoint.
- Rejects empty paths, Linux abstract namespace sockets (leading `\\0`), embedded NUL bytes,
  and paths exceeding OS `sun_path` limits (`107` bytes on Linux, `103` bytes on macOS).
"""
function io_listen_unix!(ep::IOPollEndpoint, path::String; backlog::Int32 = Int32(4))::Bool
    io_close!(ep)
    Sys.iswindows() && return false
    addr_len = _fill_sockaddr_un!(ep.addr_buf, path)
    addr_len == UInt32(0) && return false
    fd = ccall(:socket, Cint, (Cint, Cint, Cint), _AF_UNIX, _SOCK_STREAM, Cint(0))
    fd < Cint(0) && return false
    _set_nosigpipe!(fd)
    rc = GC.@preserve ep ccall(:bind, Cint, (Cint, Ptr{UInt8}, UInt32), fd, pointer(ep.addr_buf), addr_len)
    if rc != Cint(0)
        ccall(:close, Cint, (Cint,), fd)
        return false
    end
    ok, dev, ino = _unix_lstat_sock(path)
    if !_set_nonblock!(fd) || ccall(:listen, Cint, (Cint, Cint), fd, Cint(backlog)) != Cint(0)
        ok && _unix_unlink_if_owned!(path, dev, ino)
        ccall(:close, Cint, (Cint,), fd)
        return false
    end
    ep.fd = Int32(fd)
    ep.kind = IO_UNIX
    ep.connected = true
    ep.connecting = false
    ep.unix_listen_path = path
    ep.unix_listen_dev = dev
    ep.unix_listen_ino = ino
    ep.unix_listen_owned = ok
    return true
end

"""
    io_accept_unix!(listener::IOPollEndpoint, client::IOPollEndpoint) -> Bool

Accept a pending non-blocking `AF_UNIX` connection from `listener` into `client`,
returning `true` on success (leaves an active `client` open when nothing is pending).
"""
function io_accept_unix!(listener::IOPollEndpoint, client::IOPollEndpoint)::Bool
    (Sys.iswindows() || !io_is_open(listener) || listener.kind != IO_UNIX) && return false
    client.addr_len_buf[1] = UInt32(_SOCKADDR_UN_BUF_LEN)
    cfd = GC.@preserve client ccall(:accept, Cint, (Cint, Ptr{UInt8}, Ptr{UInt32}),
                                    Cint(listener.fd), pointer(client.addr_buf), pointer(client.addr_len_buf))
    cfd < Cint(0) && return false
    _set_nosigpipe!(cfd)
    if !_set_nonblock!(cfd)
        ccall(:close, Cint, (Cint,), cfd)
        return false
    end
    io_close!(client)
    client.fd = Int32(cfd)
    client.kind = IO_UNIX
    client.connected = true
    client.connecting = false
    return true
end

"""
    io_begin_connect_unix!(ep::IOPollEndpoint, path::String) -> Bool

Initiate a non-blocking `AF_UNIX` stream connection to `path`. Poll completion with
[`io_poll_connect_unix!`](@ref). Always returns `false` on Windows.
"""
function io_begin_connect_unix!(ep::IOPollEndpoint, path::String)::Bool
    io_close!(ep)
    Sys.iswindows() && return false
    addr_len = _fill_sockaddr_un!(ep.addr_buf, path)
    addr_len == UInt32(0) && return false
    fd = ccall(:socket, Cint, (Cint, Cint, Cint), _AF_UNIX, _SOCK_STREAM, Cint(0))
    fd < Cint(0) && return false
    _set_nosigpipe!(fd)
    if !_set_nonblock!(fd)
        ccall(:close, Cint, (Cint,), fd)
        return false
    end
    rc = GC.@preserve ep ccall(:connect, Cint, (Cint, Ptr{UInt8}, UInt32), fd, pointer(ep.addr_buf), addr_len)
    if rc != Cint(0) && _sock_last_err() != PLATFORM_EINPROGRESS
        ccall(:close, Cint, (Cint,), fd)
        return false
    end
    ep.fd = Int32(fd)
    ep.kind = IO_UNIX
    ep.connected = (rc == Cint(0))
    ep.connecting = (rc != Cint(0))
    return true
end

"""
    io_poll_connect_unix!(ep::IOPollEndpoint) -> Int32

Check status of an in-flight [`io_begin_connect_unix!`](@ref): returns `Int32(1)` if connected,
`Int32(0)` if still pending, or `Int32(-1)` on error.
"""
function io_poll_connect_unix!(ep::IOPollEndpoint)::Int32
    (!Sys.iswindows() && io_is_open(ep) && ep.kind == IO_UNIX) || return Int32(-1)
    return io_poll_connect_tcp!(ep)
end

function _win_valid_pipe_path(path::String)::Bool
    n = ncodeunits(path)
    (9 < n <= _WIN_PIPE_MAX_LEN) || return false
    _platform_has_nul(path) && return false
    @inbounds begin
        codeunit(path, 1) == UInt8('\\') || return false
        codeunit(path, 2) == UInt8('\\') || return false
        codeunit(path, 3) == UInt8('.')  || return false
        codeunit(path, 4) == UInt8('\\') || return false
        _reg_ascii_eq(path, 5, 8, "PIPE") || return false
        codeunit(path, 9) == UInt8('\\') || return false
        for i in 10:n
            codeunit(path, i) == UInt8('\\') && return false
        end
    end
    return true
end

function _win_open_pipe!(ep::IOPollEndpoint, pipe_path::String)::Bool
    io_close!(ep)
    Sys.iswindows() || return false
    _win_valid_pipe_path(pipe_path) || return false
    wpath = _platform_utf8_to_utf16z(pipe_path)
    (length(wpath) - 1) <= _WIN_PIPE_MAX_LEN || return false
    h = GC.@preserve wpath ccall(
        (:CreateFileW, "kernel32.dll"), Ptr{Cvoid},
        (Ptr{UInt16}, UInt32, UInt32, Ptr{Cvoid}, UInt32, UInt32, Ptr{Cvoid}),
        pointer(wpath), UInt32(0xc0000000), UInt32(0), C_NULL, UInt32(3), UInt32(0), C_NULL
    )
    h == Ptr{Cvoid}(-1) && return false
    ftype = ccall((:GetFileType, "kernel32.dll"), UInt32, (Ptr{Cvoid},), h)
    if ftype != UInt32(3) # FILE_TYPE_PIPE
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
        return false
    end
    ep.addr_len_buf[1] = _WIN_PIPE_READMODE_BYTE | _WIN_PIPE_NOWAIT
    ok_pipe = GC.@preserve ep ccall(
        (:SetNamedPipeHandleState, "kernel32.dll"), Cint,
        (Ptr{Cvoid}, Ptr{UInt32}, Ptr{UInt32}, Ptr{UInt32}),
        h, pointer(ep.addr_len_buf), C_NULL, C_NULL
    ) != Cint(0)
    if !ok_pipe
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
        return false
    end
    ep.wsock_handle = UInt64(h)
    ep.kind = IO_UNIX
    ep.connected = true
    ep.connecting = false
    ep.win_serial_is_pipe = true
    return true
end

"""
    io_open_pipe!(ep::IOPollEndpoint, pipe_path::String) -> Bool

Open a non-blocking Windows named-pipe client endpoint (`\\\\.\\pipe\\<name>`) via
`CreateFileW` + `SetNamedPipeHandleState(PIPE_NOWAIT)`. Always returns `false` on non-Windows
OSes or when `pipe_path` fails validation (prefix, length <= 256, no embedded NULs, no extra
backslashes in the pipe name).
"""
function io_open_pipe!(ep::IOPollEndpoint, pipe_path::String)::Bool
    return _win_open_pipe!(ep, pipe_path)
end

"""
    io_open_unix!(ep::IOPollEndpoint, path::String; timeout_ms = Int32(500)) -> Bool

Open a non-blocking `AF_UNIX` client connection to `path` (waiting up to `timeout_ms` for
connect completion on Linux/macOS), or a Windows named-pipe client (`\\\\.\\pipe\\...`) on
Windows. Returning `true` on success.
"""
function io_open_unix!(ep::IOPollEndpoint, path::String; timeout_ms::Int32 = Int32(500))::Bool
    Sys.iswindows() && return _win_open_pipe!(ep, path)
    io_begin_connect_unix!(ep, path) || return false
    ep.connected && return true
    prc, _ = _poll_single(ep, PLATFORM_POLLOUT, timeout_ms)
    prc <= Int32(0) && (io_close!(ep); return false)
    return io_poll_connect_unix!(ep) == Int32(1)
end

"""
    io_peer_uid(ep::IOPollEndpoint) -> Int64

Return the peer's effective UID for a connected `AF_UNIX` endpoint (`SO_PEERCRED` on Linux,
`getpeereid` on macOS), or `Int64(-1)` on failure or unsupported platforms (`0 B` allocation).
"""
function io_peer_uid(ep::IOPollEndpoint)::Int64
    (Sys.iswindows() || !io_is_open(ep) || ep.kind != IO_UNIX) && return Int64(-1)
    if Sys.islinux()
        ep.addr_len_buf[1] = UInt32(12) # sizeof(struct ucred) = 3 * 4 bytes
        rc = GC.@preserve ep ccall(:getsockopt, Cint, (Cint, Cint, Cint, Ptr{UInt8}, Ptr{UInt32}),
                                   Cint(ep.fd), PLATFORM_SOL_SOCKET, PLATFORM_SO_PEERCRED,
                                   pointer(ep.termios_buf), pointer(ep.addr_len_buf))
        (rc != Cint(0) || ep.addr_len_buf[1] < UInt32(8)) && return Int64(-1)
        uid = GC.@preserve ep unsafe_load(Ptr{UInt32}(pointer(ep.termios_buf) + 4))
        return Int64(uid)
    elseif Sys.isapple()
        rc = GC.@preserve ep ccall(:getpeereid, Cint, (Cint, Ptr{UInt32}, Ptr{UInt32}),
                                   Cint(ep.fd), Ptr{UInt32}(pointer(ep.termios_buf)),
                                   Ptr{UInt32}(pointer(ep.termios_buf) + 4))
        rc != Cint(0) && return Int64(-1)
        uid = GC.@preserve ep unsafe_load(Ptr{UInt32}(pointer(ep.termios_buf)))
        return Int64(uid)
    else
        return Int64(-1)
    end
end

function _legacy_baud_code(baud::Int32)::UInt32
    baud == Int32(9600)   && return UInt32(0o000015)
    baud == Int32(19200)  && return UInt32(0o000016)
    baud == Int32(38400)  && return UInt32(0o000017)
    baud == Int32(57600)  && return UInt32(0o010001)
    baud == Int32(230400) && return UInt32(0o010003)
    return UInt32(0o010002) # 115200
end

@inline function _win_comm_timeouts()::NTuple{5, UInt32}
    # Reads: ReadIntervalTimeout = MAXDWORD, multiplier = 0, constant = 0 (immediate non-blocking return).
    # Writes: WriteTotalTimeoutMultiplier = 0, WriteTotalTimeoutConstant = 1 ms (finite bound so WriteFile
    # never blocks indefinitely if the output queue is full or CTS is held).
    return (UInt32(0xffffffff), UInt32(0), UInt32(0), UInt32(0), _WIN_SERIAL_WRITE_TIMEOUT_MS)
end

function _win_fill_dcb!(dcb_buf::Vector{UInt8}, baud::Int32)::Nothing
    GC.@preserve dcb_buf begin
        dcb = pointer(dcb_buf)
        unsafe_store!(Ptr{UInt32}(dcb), _WIN_DCB_LENGTH)        # DCBlength (28)
        unsafe_store!(Ptr{UInt32}(dcb + 4), UInt32(baud))       # BaudRate
        unsafe_store!(Ptr{UInt32}(dcb + 8), _WIN_DCB_RAW_FLAGS) # Raw 8N1, no flow control, no abort-on-error
        unsafe_store!(Ptr{UInt16}(dcb + 12), UInt16(0))         # wReserved (must be 0)
        unsafe_store!(Ptr{UInt8}(dcb + 18), UInt8(8))           # ByteSize = 8
        unsafe_store!(Ptr{UInt8}(dcb + 19), UInt8(0))           # Parity = NOPARITY
        unsafe_store!(Ptr{UInt8}(dcb + 20), UInt8(0))           # StopBits = ONESTOPBIT
    end
    return nothing
end

function _win_serial_open_path(dev_path::String)::String
    n = ncodeunits(dev_path)
    if !startswith(dev_path, "\\\\") && n >= 4
        b1 = codeunit(dev_path, 1); b2 = codeunit(dev_path, 2); b3 = codeunit(dev_path, 3)
        if (b1 == UInt8('C') || b1 == UInt8('c')) &&
           (b2 == UInt8('O') || b2 == UInt8('o')) &&
           (b3 == UInt8('M') || b3 == UInt8('m'))
            all_digits = true
            @inbounds for i in 4:n
                b = codeunit(dev_path, i)
                if b < UInt8('0') || b > UInt8('9')
                    all_digits = false
                    break
                end
            end
            all_digits && return "\\\\.\\" * dev_path
        end
    end
    return dev_path
end

function _win_open_serial!(ep::IOPollEndpoint, dev_path::String, baud::Int32)::Bool
    io_close!(ep)
    (baud <= Int32(0) || isempty(dev_path)) && return false
    open_path = _win_serial_open_path(dev_path)
    h = ccall((:CreateFileA, "kernel32.dll"), Ptr{Cvoid},
              (Cstring, UInt32, UInt32, Ptr{Cvoid}, UInt32, UInt32, Ptr{Cvoid}),
              open_path, UInt32(0xc0000000), UInt32(0), C_NULL, UInt32(3), UInt32(0), C_NULL)
    h == Ptr{Cvoid}(-1) && return false
    ftype = ccall((:GetFileType, "kernel32.dll"), UInt32, (Ptr{Cvoid},), h)
    if ftype == UInt32(3) # FILE_TYPE_PIPE
        ep.addr_len_buf[1] = _WIN_PIPE_READMODE_BYTE | _WIN_PIPE_NOWAIT
        ok_pipe = GC.@preserve ep ccall(
            (:SetNamedPipeHandleState, "kernel32.dll"), Cint,
            (Ptr{Cvoid}, Ptr{UInt32}, Ptr{UInt32}, Ptr{UInt32}),
            h, pointer(ep.addr_len_buf), C_NULL, C_NULL
        ) != Cint(0)
        if !ok_pipe
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
            return false
        end
        ep.wsock_handle = UInt64(h)
        ep.kind = IO_SERIAL
        ep.connected = true
        ep.win_serial_is_pipe = true
        return true
    end
    @inbounds for i in 1:Int(_WIN_DCB_LENGTH)
        ep.termios_buf[i] = UInt8(0)
    end
    ok = GC.@preserve ep begin
        dcb = pointer(ep.termios_buf)
        unsafe_store!(Ptr{UInt32}(dcb), _WIN_DCB_LENGTH) # DCBlength
        if ccall((:GetCommState, "kernel32.dll"), Cint, (Ptr{Cvoid}, Ptr{UInt8}), h, dcb) == Cint(0)
            false
        else
            _win_fill_dcb!(ep.termios_buf, baud)
            ccall((:SetCommState, "kernel32.dll"), Cint, (Ptr{Cvoid}, Ptr{UInt8}), h, dcb) != Cint(0)
        end
    end
    if ok
        t1, t2, t3, t4, t5 = _win_comm_timeouts()
        ok = GC.@preserve ep begin
            p = Ptr{UInt32}(pointer(ep.termios_buf))
            unsafe_store!(p, t1, 1)
            unsafe_store!(p, t2, 2)
            unsafe_store!(p, t3, 3)
            unsafe_store!(p, t4, 4)
            unsafe_store!(p, t5, 5)
            ccall((:SetCommTimeouts, "kernel32.dll"), Cint, (Ptr{Cvoid}, Ptr{UInt32}), h, p) != Cint(0)
        end
    end
    if !ok
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
        return false
    end
    ep.wsock_handle = UInt64(h)
    ep.kind = IO_SERIAL
    ep.connected = true
    ep.win_serial_is_pipe = false
    return true
end

"""
    io_open_serial!(ep::IOPollEndpoint, dev_path::String; baud = Int32(115200)) -> Bool

Open a non-blocking serial port (`termios` on Linux/macOS, Win32 COM/named-pipe on Windows)
at `dev_path`, returning `true` on success.
"""
function io_open_serial!(ep::IOPollEndpoint, dev_path::String; baud::Int32 = Int32(115200))::Bool
    baud <= Int32(0) && return false
    Sys.iswindows() && return _win_open_serial!(ep, dev_path, baud)
    io_close!(ep)
    isempty(dev_path) && return false
    fd = ccall(:open, Cint, (Cstring, Cint), dev_path, _O_RDWR | _O_NOCTTY | PLATFORM_O_NONBLOCK)
    fd < Cint(0) && return false
    ok = GC.@preserve ep begin
        tptr = pointer(ep.termios_buf)
        if ccall(:tcgetattr, Cint, (Cint, Ptr{UInt8}), fd, tptr) != Cint(0)
            false
        else
            ccall(:cfmakeraw, Cvoid, (Ptr{UInt8},), tptr)
            cflag = unsafe_load(Ptr{UInt32}(tptr + 8))
            cflag = (cflag & ~(_CSIZE | _PARENB | _CSTOPB)) | _CS8 | _CREAD | _CLOCAL
            unsafe_store!(Ptr{UInt32}(tptr + 8), cflag)
            unsafe_store!(Ptr{UInt8}(tptr + 17 + 5), UInt8(0)) # VTIME
            unsafe_store!(Ptr{UInt8}(tptr + 17 + 6), UInt8(0)) # VMIN
            sp = UInt32(baud)
            if ccall(:cfsetispeed, Cint, (Ptr{UInt8}, UInt32), tptr, sp) < Cint(0)
                sp = _legacy_baud_code(baud)
                ccall(:cfsetispeed, Cint, (Ptr{UInt8}, UInt32), tptr, sp)
            end
            ccall(:cfsetospeed, Cint, (Ptr{UInt8}, UInt32), tptr, sp)
            ccall(:tcsetattr, Cint, (Cint, Cint, Ptr{UInt8}), fd, _TCSANOW, tptr) == Cint(0)
        end
    end
    if !ok
        ccall(:close, Cint, (Cint,), fd)
        return false
    end
    ep.fd = Int32(fd)
    ep.kind = IO_SERIAL
    ep.connected = true
    return true
end

"""
    io_poll_writable(ep::IOPollEndpoint) -> Bool

Return `true` if `ep` is ready for non-blocking writes (`0 B` allocation).

On Windows named pipes (`IO_UNIX`), Win32 does not provide a non-blocking outbound-space
poll; this checks only that the pipe handle is still connected (via `PeekNamedPipe`).
Callers should handle `0`-byte non-blocking returns from [`io_write`](@ref) when the
outbound pipe buffer is full.
"""
function io_poll_writable(ep::IOPollEndpoint)::Bool
    io_is_open(ep) || return false
    if Sys.iswindows() && ep.kind == IO_UNIX
        return _win_serial_avail(ep) >= Int64(0)
    end
    prc, rev = _poll_single(ep, PLATFORM_POLLOUT, Int32(0))
    return prc > Int32(0) && (rev & PLATFORM_POLLOUT) != Int16(0)
end

function _io_raw_recv(ep::IOPollEndpoint)::Int
    GC.@preserve ep begin
        if Sys.iswindows()
            if ep.kind == IO_UDP
                ep.addr_len_buf[1] = UInt32(16)
                return Int(ccall((:recvfrom, LIBWS2), Cint, (UInt64, Ptr{UInt8}, Cint, Cint, Ptr{UInt8}, Ptr{Cint}),
                                 ep.wsock_handle, pointer(ep.rx_buf), Cint(length(ep.rx_buf)), Cint(0),
                                 pointer(ep.addr_buf), Ptr{Cint}(pointer(ep.addr_len_buf))))
            else
                return Int(ccall((:recv, LIBWS2), Cint, (UInt64, Ptr{UInt8}, Cint, Cint),
                                 ep.wsock_handle, pointer(ep.rx_buf), Cint(length(ep.rx_buf)), Cint(0)))
            end
        elseif ep.kind == IO_UDP
            ep.addr_len_buf[1] = UInt32(16)
            return Int(ccall(:recvfrom, Cssize_t, (Cint, Ptr{UInt8}, Csize_t, Cint, Ptr{UInt8}, Ptr{UInt32}),
                             Cint(ep.fd), pointer(ep.rx_buf), Csize_t(length(ep.rx_buf)), Cint(0),
                             pointer(ep.addr_buf), pointer(ep.addr_len_buf)))
        else
            return Int(ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                             Cint(ep.fd), pointer(ep.rx_buf), Csize_t(length(ep.rx_buf))))
        end
    end
end

function _win_serial_avail(ep::IOPollEndpoint)::Int64
    h = Ptr{Cvoid}(ep.wsock_handle)
    return GC.@preserve ep begin
        if ep.win_serial_is_pipe
            ep.addr_len_buf[1] = UInt32(0)
            ok = ccall((:PeekNamedPipe, "kernel32.dll"), Cint,
                       (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, Ptr{Cvoid}, Ptr{UInt32}, Ptr{Cvoid}),
                       h, C_NULL, UInt32(0), C_NULL, pointer(ep.addr_len_buf), C_NULL)
            ok == Cint(0) ? Int64(-1) : Int64(ep.addr_len_buf[1])
        else
            ok = ccall((:ClearCommError, "kernel32.dll"), Cint,
                       (Ptr{Cvoid}, Ptr{UInt32}, Ptr{UInt8}),
                       h, pointer(ep.addr_len_buf), pointer(ep.pollfd_buf))
            ok == Cint(0) ? Int64(-1) : Int64(unsafe_load(Ptr{UInt32}(pointer(ep.pollfd_buf) + 4)))
        end
    end
end

function _win_serial_poll_read!(ep::IOPollEndpoint, timeout_ms::Int32)::Int
    io_is_open(ep) || return -1
    ep.rx_len = Int32(0)
    avail = _win_serial_avail(ep)
    avail < Int64(0) && return -1
    if avail == Int64(0) && timeout_ms > Int32(0)
        deadline = time_ns() + UInt64(timeout_ms) * UInt64(1_000_000)
        while avail == Int64(0) && time_ns() < deadline
            ccall((:Sleep, "kernel32.dll"), Cvoid, (UInt32,), UInt32(1))
            avail = _win_serial_avail(ep)
            avail < Int64(0) && return -1
        end
    end
    avail <= Int64(0) && return 0
    to_read = UInt32(min(Int(avail), length(ep.rx_buf)))
    ep.addr_len_buf[1] = UInt32(0)
    ok = GC.@preserve ep ccall((:ReadFile, "kernel32.dll"), Cint,
                               (Ptr{Cvoid}, Ptr{UInt8}, UInt32, Ptr{UInt32}, Ptr{Cvoid}),
                               Ptr{Cvoid}(ep.wsock_handle), pointer(ep.rx_buf), to_read,
                               pointer(ep.addr_len_buf), C_NULL)
    ok == Cint(0) && return -1
    n = Int(ep.addr_len_buf[1])
    n == 0 && return 0
    ep.rx_len = Int32(n)
    ep.bytes_rx += Int64(n)
    ep.packets_rx += Int64(1)
    return n
end

"""
    io_poll_read!(ep::IOPollEndpoint; timeout_ms = Int32(0)) -> Int

Poll `ep` for readable bytes and read into `ep.rx_buf`, returning the byte count read (`0 B` allocation).
"""
function io_poll_read!(ep::IOPollEndpoint; timeout_ms::Int32 = Int32(0))::Int
    (Sys.iswindows() && (ep.kind == IO_SERIAL || ep.kind == IO_UNIX)) && return _win_serial_poll_read!(ep, timeout_ms)
    io_is_open(ep) || return -1
    ep.rx_len = Int32(0)
    prc, rev = _poll_single(ep, PLATFORM_POLLIN, timeout_ms)
    if prc < Int32(0)
        err = _sock_last_err()
        return (err == PLATFORM_EAGAIN || err == PLATFORM_EINTR) ? 0 : -1
    end
    prc == Int32(0) && return 0
    if (rev & PLATFORM_POLLIN) == Int16(0)
        return (rev & (PLATFORM_POLLERR | PLATFORM_POLLHUP)) != Int16(0) ? -1 : 0
    end
    n = _io_raw_recv(ep)
    if n < 0
        err = _sock_last_err()
        return (err == PLATFORM_EAGAIN || err == PLATFORM_EINTR) ? 0 : -1
    elseif n == 0 && ep.kind != IO_UDP
        return -1
    end
    ep.rx_len = Int32(n)
    ep.bytes_rx += Int64(n)
    ep.packets_rx += Int64(1)
    return n
end

"""
    io_send_tcp(ep::IOPollEndpoint, data::Vector{UInt8}, offset::Int, len::Int) -> Int

Send up to `len` bytes from `data` starting at 1-based `offset` over a connected TCP `ep` (`0 B` allocation).
"""
function io_send_tcp(ep::IOPollEndpoint, data::Vector{UInt8}, offset::Int, len::Int)::Int
    (io_is_open(ep) && ep.kind == IO_TCP && len > 0 && offset >= 0 && offset + len <= length(data)) || return 0
    w = GC.@preserve data begin
        ptr = pointer(data) + offset
        if Sys.iswindows()
            Int(ccall((:send, LIBWS2), Cint, (UInt64, Ptr{UInt8}, Cint, Cint), ep.wsock_handle, ptr, Cint(len), Cint(0)))
        else
            Int(ccall(:send, Cssize_t, (Cint, Ptr{UInt8}, Csize_t, Cint), Cint(ep.fd), ptr, Csize_t(len), PLATFORM_MSG_NOSIGNAL))
        end
    end
    if w < 0
        err = _sock_last_err()
        return (err == PLATFORM_EAGAIN || err == PLATFORM_EINTR) ? 0 : -1
    end
    ep.bytes_tx += Int64(w)
    return w
end

# On Win32 PIPE_NOWAIT pipes, a full outbound buffer causes WriteFile to return TRUE with
# bytes_written == 0 (mapped here to 0, matching POSIX EAGAIN). A closed peer pipe causes
# WriteFile to return FALSE (ERROR_NO_DATA / ERROR_BROKEN_PIPE), mapped to -1.
function _win_serial_write(ep::IOPollEndpoint, ptr::Ptr{UInt8}, n::Int)::Int
    ep.addr_len_buf[1] = UInt32(0)
    ok = GC.@preserve ep ccall(
        (:WriteFile, "kernel32.dll"), Cint,
        (Ptr{Cvoid}, Ptr{UInt8}, UInt32, Ptr{UInt32}, Ptr{Cvoid}),
        Ptr{Cvoid}(ep.wsock_handle), ptr, UInt32(n),
        pointer(ep.addr_len_buf), C_NULL
    )
    ok == Cint(0) && return -1
    w = Int(ep.addr_len_buf[1])
    w > 0 && (ep.bytes_tx += Int64(w))
    return w
end

"""
    io_write(ep::IOPollEndpoint, data::Vector{UInt8}, len = length(data)) -> Int
    io_write(ep::IOPollEndpoint, s::String) -> Int

Write `len` bytes from `data` (or string `s`) to `ep`, returning bytes written or `-1` on error.
"""
function io_write(ep::IOPollEndpoint, data::Vector{UInt8}, len::Int = length(data))::Int
    (!io_is_open(ep) || len <= 0) && return 0
    n = min(len, length(data))
    ep.kind == IO_TCP && return io_send_tcp(ep, data, 0, n)
    if Sys.iswindows()
        (ep.kind == IO_SERIAL || ep.kind == IO_UNIX) || return 0
        return GC.@preserve data _win_serial_write(ep, pointer(data), n)
    end
    if ep.kind == IO_UNIX
        w = GC.@preserve data Int(ccall(:send, Cssize_t, (Cint, Ptr{UInt8}, Csize_t, Cint),
                                        Cint(ep.fd), pointer(data), Csize_t(n), PLATFORM_MSG_NOSIGNAL))
        if w < 0
            err = _sock_last_err()
            return (err == PLATFORM_EAGAIN || err == PLATFORM_EINTR) ? 0 : -1
        end
        ep.bytes_tx += Int64(w)
        return w
    end
    w = GC.@preserve data Int(ccall(:write, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                                    Cint(ep.fd), pointer(data), Csize_t(n)))
    w > 0 && (ep.bytes_tx += Int64(w))
    return w
end

function io_write(ep::IOPollEndpoint, s::String)::Int
    (!io_is_open(ep) || isempty(s)) && return 0
    n = ncodeunits(s)
    if Sys.iswindows() && (ep.kind == IO_SERIAL || ep.kind == IO_UNIX)
        return GC.@preserve s _win_serial_write(ep, pointer(s), n)
    end
    w = GC.@preserve ep s begin
        if ep.kind == IO_TCP || (!Sys.iswindows() && ep.kind == IO_UNIX)
            if Sys.iswindows()
                Int(ccall((:send, LIBWS2), Cint, (UInt64, Ptr{UInt8}, Cint, Cint), ep.wsock_handle, pointer(s), Cint(n), Cint(0)))
            else
                Int(ccall(:send, Cssize_t, (Cint, Ptr{UInt8}, Csize_t, Cint), Cint(ep.fd), pointer(s), Csize_t(n), PLATFORM_MSG_NOSIGNAL))
            end
        elseif Sys.iswindows()
            0
        else
            Int(ccall(:write, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), Cint(ep.fd), pointer(s), Csize_t(n)))
        end
    end
    if w < 0
        err = _sock_last_err()
        return (err == PLATFORM_EAGAIN || err == PLATFORM_EINTR) ? 0 : -1
    end
    ep.bytes_tx += Int64(w)
    return w
end

"""
    io_send_udp(ep::IOPollEndpoint, host::String, port::UInt16, data::Vector{UInt8}, len = length(data)) -> Int

Send a UDP datagram of `len` bytes from `data` to `(host, port)` over `ep` (`0 B` allocation).
"""
function io_send_udp(ep::IOPollEndpoint, host::String, port::UInt16,
                     data::Vector{UInt8}, len::Int = length(data))::Int
    (!io_is_open(ep) || ep.kind != IO_UDP || len <= 0) && return -1
    _fill_sockaddr_in!(ep.addr_buf, host, port) || return -1
    n = min(len, length(data))
    w = GC.@preserve ep data begin
        if Sys.iswindows()
            Int(ccall((:sendto, LIBWS2), Cint, (UInt64, Ptr{UInt8}, Cint, Cint, Ptr{UInt8}, Cint),
                      ep.wsock_handle, pointer(data), Cint(n), Cint(0), pointer(ep.addr_buf), Cint(16)))
        else
            Int(ccall(:sendto, Cssize_t, (Cint, Ptr{UInt8}, Csize_t, Cint, Ptr{UInt8}, UInt32),
                      Cint(ep.fd), pointer(data), Csize_t(n), Cint(0), pointer(ep.addr_buf), UInt32(16)))
        end
    end
    w > 0 && (ep.bytes_tx += Int64(w))
    return w
end
