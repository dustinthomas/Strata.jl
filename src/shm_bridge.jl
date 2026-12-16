# Cross-Process Zero-Copy Shared-Memory Worker Bridge (`M9-S2` & `M9-S3`, Platform Shell).
# POSIX shm_open/mmap/shm_unlink & Windows CreateFileMappingA/MapViewOfFile
# with wait-free triple-buffered slabs, SPSC ShmCmdRing & UTF-8 LogRing (0 B/frame).

@enum ShmRole::UInt8 begin
    SHM_HOST   = 0x00
    SHM_WORKER = 0x01
end
"""
    ShmRole
    SHM_HOST
    SHM_WORKER

Process role (`UInt8` enum) for [`ShmBridge`](@ref) (`SHM_HOST` creates/reads; `SHM_WORKER` attaches/writes).
"""
ShmRole, SHM_HOST, SHM_WORKER

# `open(2)` flag values differ per OS: Linux O_CREAT=0x0040/O_EXCL=0x0080, macOS 0x0200/0x0800.
const _SHM_O_RDWR   = Cint(0x0002)
const _SHM_O_CREAT  = Sys.isapple() ? Cint(0x0200) : Cint(0x0040)
const _SHM_O_EXCL   = Sys.isapple() ? Cint(0x0800) : Cint(0x0080)
# macOS xnu posix_shm defines PSHMNAMLEN = 31 and copies PSHMNAMLEN + 1 bytes
# (31 bytes including the leading '/', plus NUL; longer names fail with ENAMETOOLONG).
# Linux allows NAME_MAX (255).
const _SHM_POSIX_NAME_MAX = Sys.isapple() ? 31 : 255
const _SHM_CREATE_MODE = UInt32(0o600)
const _SHM_EPERM    = Cint(1)
const _SHM_EACCES   = Cint(13)
const _SHM_EEXIST   = Cint(17)
const _SHM_PROT_RW  = Cint(3)  # PROT_READ | PROT_WRITE
const _SHM_MAP_SHARED = Cint(1)
const _SHM_MAP_FAILED = Ptr{Cvoid}(-1)

const _SHM_DIRTY_BIT = UInt64(1) << 63
const _SHM_IDX_MASK  = UInt64(3)

const _WIN_INVALID_HANDLE                  = Ptr{Cvoid}(-1)
const _WIN_ERROR_ALREADY_EXISTS            = UInt32(183)
const _WIN_STARTF_USESTDHANDLES            = UInt32(0x00000100)
const _WIN_CREATE_SUSPENDED                = UInt32(0x00000004)
const _WIN_EXTENDED_STARTUPINFO_PRESENT    = UInt32(0x00080000)
const _WIN_CREATE_NO_WINDOW                = UInt32(0x08000000)
const _WIN_PROC_THREAD_ATTRIBUTE_HANDLE_LIST = Csize_t(0x00020002)
const _WIN_JOB_OBJECT_EXTENDED_LIMIT_INFO  = Cint(9)
const _WIN_JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = UInt32(0x00002000)
const _WIN_WAIT_OBJECT_0                   = UInt32(0x00000000)
const _WIN_WAIT_TIMEOUT                    = UInt32(0x00000102)
const _WIN_SYNCHRONIZE                     = UInt32(0x00100000)
const _WIN_PROCESS_QUERY_LIMITED_INFORMATION = UInt32(0x1000)

@inline function _shm_atomic_load(base::Ptr{UInt8}, off::Int64)::UInt64
    return Core.Intrinsics.atomic_pointerref(Ptr{UInt64}(base + off), :acquire)
end

@inline function _shm_atomic_store!(base::Ptr{UInt8}, off::Int64, val::UInt64)::Nothing
    Core.Intrinsics.atomic_pointerset(Ptr{UInt64}(base + off), val, :release)
    return nothing
end

@inline function _shm_atomic_swap!(base::Ptr{UInt8}, off::Int64, val::UInt64)::UInt64
    return Core.Intrinsics.atomic_pointerswap(Ptr{UInt64}(base + off), val, :sequentially_consistent)
end

@inline function _shm_atomic_load32(base::Ptr{UInt8}, off::Int64)::UInt32
    return Core.Intrinsics.atomic_pointerref(Ptr{UInt32}(base + off), :acquire)
end

@inline function _shm_atomic_store32!(base::Ptr{UInt8}, off::Int64, val::UInt32)::Nothing
    Core.Intrinsics.atomic_pointerset(Ptr{UInt32}(base + off), val, :release)
    return nothing
end

@inline function _shm_atomic_load32_sc(base::Ptr{UInt8}, off::Int64)::UInt32
    return Core.Intrinsics.atomic_pointerref(Ptr{UInt32}(base + off), :sequentially_consistent)
end

@inline function _shm_atomic_store32_sc!(base::Ptr{UInt8}, off::Int64, val::UInt32)::Nothing
    Core.Intrinsics.atomic_pointerset(Ptr{UInt32}(base + off), val, :sequentially_consistent)
    return nothing
end

"""
    ShmBridge

Zero-copy OS shared-memory triple-buffered IPC bridge (`shm_open` + `mmap` on POSIX, or in-memory
for tests) connecting a `--trim=safe` UI host with a stock-Julia worker process (`0 B/frame`).

# Stable fields

None. Open with `shm_create`, `shm_attach`, or `shm_create_inmemory`. Publish and acquire with `shm_publish!` and `shm_acquire!`, and use the `shm_writer_*` / `shm_reader_*` accessors. `spec` is an input to those constructors, not a field to poke after open.

# Do not read or construct positionally

`fd`, `base_ptr`, Win32 handles, `rpc_lock`, and the slot vectors are not a stable API. Do not read them and do not build a `ShmBridge` by field position. New state belongs in an internal side table, not a new field.
"""
mutable struct ShmBridge
    name::String
    role::ShmRole
    spec::ShmSpec
    layout::ShmLayout
    fd::Cint
    win_handle::Ptr{Cvoid}
    win_job_handle::Ptr{Cvoid}
    win_worker_handle::Ptr{Cvoid}
    win_worker_pid::UInt32
    base_ptr::Ptr{UInt8}
    mapped_bytes::Int64
    backing::Vector{UInt8}
    is_open::Bool
    owns_backing::Bool
    write_idx::Int32
    read_idx::Int32
    prod_seq::UInt64
    cons_seq::UInt64
    cmd_seq::UInt64
    @atomic rpc_seq::UInt64
    rpc_lock::ReentrantLock
    rpc_slot_consumed::Vector{UInt32}
    slot_scalars::NTuple{3, Vector{Float64}}
    slot_xs::NTuple{3, Vector{Float64}}
    slot_ys::NTuple{3, Vector{Vector{Float64}}}
    slot_tex::NTuple{3, Texture2D}
    slot_plot_views::NTuple{3, Vector{PlotSeriesView}}
    log_line_buf::Vector{UInt8}
end

function _shm_check_posix_name_length(norm_name::String)::Nothing
    n = ncodeunits(norm_name)
    n <= _SHM_POSIX_NAME_MAX || error(
        "POSIX shared-memory name '$(norm_name)' is $(n) bytes; the limit on this OS is " *
        "$(_SHM_POSIX_NAME_MAX) bytes including the leading '/'")
    return nothing
end

const _SHM_NAME_SEQ = Threads.Atomic{Int}(0)

@inline function _shm_utf8_trunc_len(s::String, max_b::Int)::Int
    n = ncodeunits(s)
    (max_b <= 0 || n <= 0) && return 0
    n <= max_b && return n
    cut = max_b
    if (codeunit(s, cut + 1) & 0xc0) == 0x80
        while cut > 0 && (codeunit(s, cut) & 0xc0) == 0x80
            cut -= 1
        end
        cut > 0 && (cut -= 1)
    end
    return cut
end

"""
    _shm_unique_name(tag::String) -> String

Process-unique POSIX shared-memory name `"/strata_<tag>_<pid>_<seq>"` that fits
`_SHM_POSIX_NAME_MAX` (`tag` is truncated to fit without splitting a UTF-8 codepoint).
Used by tests.
"""
function _shm_unique_name(tag::String)::String
    seq = string(Threads.atomic_add!(_SHM_NAME_SEQ, 1) + 1)
    pid = string(getpid())
    fixed = ncodeunits("/strata_") + 1 + ncodeunits(pid) + 1 + ncodeunits(seq)
    room = max(0, _SHM_POSIX_NAME_MAX - fixed)
    cut = _shm_utf8_trunc_len(tag, room)
    t = cut == ncodeunits(tag) ? tag : (cut > 0 ? String(codeunits(tag)[1:cut]) : "")
    return "/strata_" * t * "_" * pid * "_" * seq
end

function _shm_normalize_name(name::String)::String
    if Sys.iswindows()
        isempty(name) && return "Local\\strata_shm"
        (startswith(name, "Local\\") || startswith(name, "Global\\")) && return name
        startswith(name, "/") && return "Local\\" * String(codeunits(name)[2:end])
        return "Local\\" * name
    else
        isempty(name) && return "/strata_shm"
        startswith(name, "/") && return name
        return "/" * name
    end
end

function _shm_default_series_color(idx::Int)::ColorRGBA
    idx == 1 && return rgba(56, 189, 248)
    idx == 2 && return rgba(251, 146, 60)
    idx == 3 && return rgba(52, 211, 153)
    idx == 4 && return rgba(244, 114, 182)
    return rgba(167, 139, 250)
end

function _shm_bind_slot(base::Ptr{UInt8}, lay::ShmLayout, spec::ShmSpec, slot_i::Int,
                        labels::Vector{String}, colors::Vector{ColorRGBA})
    s_off = lay.slot_offsets[slot_i]
    sc_vec = unsafe_wrap(Array, Ptr{Float64}(base + s_off + lay.scalars_rel), Int(spec.n_scalars); own = false)
    xs_vec = unsafe_wrap(Array, Ptr{Float64}(base + s_off + lay.xs_rel), Int(spec.series_len); own = false)
    nr = Int(spec.n_series)
    ys_vecs = Vector{Vector{Float64}}(undef, nr)
    pviews = Vector{PlotSeriesView}(undef, nr)
    @inbounds for s in 1:nr
        y_ptr = Ptr{Float64}(base + s_off + lay.ys_rel + Int64(s - 1) * lay.ys_stride)
        yv = unsafe_wrap(Array, y_ptr, Int(spec.series_len); own = false)
        ys_vecs[s] = yv
        lbl = s <= length(labels) ? labels[s] : ("Series " * string(s))
        col = s <= length(colors) ? colors[s] : _shm_default_series_color(s)
        pviews[s] = PlotSeriesView(xs_vec, yv, col, 0.0, 2.0f0, 3.0f0, lbl, _EMPTY_PLOT_COLORS, 0x00, Int32(1), Int32(-1))
    end
    tex_ptr = Ptr{UInt32}(base + s_off + lay.tex_rel)
    tpix = unsafe_wrap(Array, tex_ptr, Int(spec.tex_w) * Int(spec.tex_h); own = false)
    tex = Texture2D(tpix, spec.tex_w, spec.tex_h, UInt64(1))
    return (sc_vec, xs_vec, ys_vecs, tex, pviews)
end

function _shm_build_bridge(name::String, role::ShmRole, spec::ShmSpec, lay::ShmLayout,
                           fd::Cint, win_handle::Ptr{Cvoid}, base::Ptr{UInt8},
                           backing::Vector{UInt8}, owns_backing::Bool,
                           labels::Vector{String}, colors::Vector{ColorRGBA})::ShmBridge
    b1 = _shm_bind_slot(base, lay, spec, 1, labels, colors)
    b2 = _shm_bind_slot(base, lay, spec, 2, labels, colors)
    b3 = _shm_bind_slot(base, lay, spec, 3, labels, colors)
    return ShmBridge(
        name, role, spec, lay, fd, win_handle, C_NULL, C_NULL, UInt32(0), base, lay.total_bytes,
        backing, true, owns_backing,
        Int32(1), Int32(3), UInt64(0), UInt64(0), UInt64(0), UInt64(0), ReentrantLock(), zeros(UInt32, Int(spec.rpc_slots)),
        (b1[1], b2[1], b3[1]),
        (b1[2], b2[2], b3[2]),
        (b1[3], b2[3], b3[3]),
        (b1[4], b2[4], b3[4]),
        (b1[5], b2[5], b3[5]),
        zeros(UInt8, 512)
    )
end

function _shm_init_header!(base::Ptr{UInt8}, spec::ShmSpec, lay::ShmLayout)::Nothing
    ccall(:memset, Ptr{Cvoid}, (Ptr{Cvoid}, Cint, Csize_t), Ptr{Cvoid}(base), Cint(0), Csize_t(lay.total_bytes))
    unsafe_store!(Ptr{ShmSpec}(base + SHM_OFF_SPEC), spec)
    unsafe_store!(Ptr{UInt64}(base + SHM_OFF_VERSION), UInt64(SHM_VERSION))
    unsafe_store!(Ptr{UInt64}(base + SHM_OFF_TOTAL_BYTES), UInt64(lay.total_bytes))
    _shm_atomic_store!(base, SHM_OFF_TRIPLE_STATE, UInt64(1)) # slot 2 middle, slot 1 write, slot 3 read
    _shm_atomic_store!(base, SHM_OFF_HOST_READ_SLOT, UInt64(3))
    _shm_atomic_store!(base, SHM_OFF_WORKER_STATUS, UInt64(SHM_STATUS_BOOTING))
    _shm_atomic_store!(base, SHM_OFF_MAGIC, SHM_MAGIC)
    return nothing
end

function _shm_posix_fstat(fd::Cint)::Tuple{Bool, UInt32, UInt32, Int64}
    sz = Int(ccall(:jl_sizeof_stat, Cint, ()))
    sz <= 0 && return (false, UInt32(0), UInt32(0), Int64(-1))
    statbuf = Vector{UInt8}(undef, sz)
    rc = GC.@preserve statbuf ccall(:jl_fstat, Cint, (Cint, Ptr{UInt8}), fd, pointer(statbuf))
    rc == Cint(0) || return (false, UInt32(0), UInt32(0), Int64(-1))
    uid = GC.@preserve statbuf ccall(:jl_stat_uid, UInt32, (Ptr{UInt8},), pointer(statbuf))
    mode = GC.@preserve statbuf ccall(:jl_stat_mode, UInt32, (Ptr{UInt8},), pointer(statbuf))
    st_sz = GC.@preserve statbuf ccall(:jl_stat_size, UInt64, (Ptr{UInt8},), pointer(statbuf))
    st_sz > UInt64(typemax(Int64)) && return (false, UInt32(0), UInt32(0), Int64(-1))
    return (true, uid, mode, Int64(st_sz))
end

function _shm_posix_fd_size(fd::Cint)::Int64
    ok, _, _, st_sz = _shm_posix_fstat(fd)
    return ok ? st_sz : Int64(-1)
end

@inline function _shm_owner_ok(st_uid::UInt32, st_mode::UInt32, euid::UInt32)::Bool
    return st_uid == euid && (st_mode & UInt32(0o077)) == UInt32(0)
end

@inline _shm_current_euid()::UInt32 = Sys.iswindows() ? UInt32(0) : ccall(:geteuid, UInt32, ())

function _shm_posix_verify_fd!(fd::Cint, min_bytes::Int64, hdr_ptr::Ptr{UInt8} = Ptr{UInt8}(0),
                               expected_uid::UInt32 = _shm_current_euid())::Nothing
    ok, uid, mode, st_sz = _shm_posix_fstat(fd)
    if !ok
        hdr_ptr != C_NULL && ccall(:munmap, Cint, (Ptr{Cvoid}, Csize_t), Ptr{Cvoid}(hdr_ptr), Csize_t(SHM_HEADER_BYTES))
        ccall(:close, Cint, (Cint,), fd)
        error("fstat failed on shared-memory descriptor")
    end
    if !_shm_owner_ok(uid, mode, expected_uid)
        hdr_ptr != C_NULL && ccall(:munmap, Cint, (Ptr{Cvoid}, Csize_t), Ptr{Cvoid}(hdr_ptr), Csize_t(SHM_HEADER_BYTES))
        ccall(:close, Cint, (Cint,), fd)
        error(uid != expected_uid ?
              "Shared-memory object is owned by another user" :
              "Shared-memory object has insecure permissions (expected 0600)")
    end
    if st_sz < min_bytes
        hdr_ptr != C_NULL && ccall(:munmap, Cint, (Ptr{Cvoid}, Csize_t), Ptr{Cvoid}(hdr_ptr), Csize_t(SHM_HEADER_BYTES))
        ccall(:close, Cint, (Cint,), fd)
        error("Shared-memory backing size is smaller than header layout")
    end
    return nothing
end

function _shm_posix_open_create_raw(norm_name::String)::Cint
    flags = _SHM_O_CREAT | _SHM_O_EXCL | _SHM_O_RDWR
    fd = ccall(:shm_open, Cint, (Cstring, Cint, Cuint...), norm_name, flags, _SHM_CREATE_MODE)
    if fd < Cint(0)
        err = Libc.errno()
        if err == _SHM_EEXIST
            if ccall(:shm_unlink, Cint, (Cstring,), norm_name) != Cint(0)
                uerr = Libc.errno()
                if uerr == _SHM_EACCES || uerr == _SHM_EPERM
                    error("shm_create refused: shared-memory object '$(norm_name)' is owned by another user")
                end
                error("shm_unlink failed for shared-memory object '$(norm_name)'")
            end
            fd = ccall(:shm_open, Cint, (Cstring, Cint, Cuint...), norm_name, flags, _SHM_CREATE_MODE)
            fd < Cint(0) && error("shm_open exclusive retry failed for '$(norm_name)'")
        else
            error("shm_open failed")
        end
    end
    return fd
end

function _shm_posix_open_create(norm_name::String)::Cint
    fd = _shm_posix_open_create_raw(norm_name)
    if Sys.isapple()
        # On xnu, fchmod on a shm_open fd fails (EINVAL / unsupported). xnu
        # (bsd/kern/posix_shm.c) does not apply the process umask to shm_open, so
        # the stored mode is exactly the 0600 passed (never wider); verify owner
        # and no group/other bits via fstat and fail closed otherwise.
        ok, uid, mode, _ = _shm_posix_fstat(fd)
        euid = _shm_current_euid()
        if !ok || !_shm_owner_ok(uid, mode, euid)
            ccall(:close, Cint, (Cint,), fd)
            ccall(:shm_unlink, Cint, (Cstring,), norm_name)
            error(!ok ? "fstat failed on shared-memory descriptor" :
                  (uid != euid ?
                   "Shared-memory object is owned by another user" :
                   "Shared-memory object has insecure permissions (expected 0600)"))
        end
    else
        rc_chmod = ccall(:fchmod, Cint, (Cint, UInt32), fd, _SHM_CREATE_MODE)
        if rc_chmod != Cint(0)
            ccall(:close, Cint, (Cint,), fd)
            ccall(:shm_unlink, Cint, (Cstring,), norm_name)
            error("fchmod failed")
        end
    end
    return fd
end

function _shm_win_owner_sid()::String
    h_proc = ccall((:GetCurrentProcess, "kernel32.dll"), Ptr{Cvoid}, ())
    h_tok = Ref{Ptr{Cvoid}}(C_NULL)
    ccall((:OpenProcessToken, "advapi32.dll"), Cint,
          (Ptr{Cvoid}, UInt32, Ptr{Ptr{Cvoid}}), h_proc, UInt32(0x0008), h_tok) == Cint(0) && return ""
    try
        needed = Ref{UInt32}(UInt32(0))
        ccall((:GetTokenInformation, "advapi32.dll"), Cint,
              (Ptr{Cvoid}, Cint, Ptr{Cvoid}, UInt32, Ptr{UInt32}),
              h_tok[], Cint(1), C_NULL, UInt32(0), needed)
        needed[] == UInt32(0) && return ""
        buf = zeros(UInt8, Int(needed[]))
        ok = GC.@preserve buf ccall(
            (:GetTokenInformation, "advapi32.dll"), Cint,
            (Ptr{Cvoid}, Cint, Ptr{UInt8}, UInt32, Ptr{UInt32}),
            h_tok[], Cint(1), pointer(buf), needed[], needed
        )
        ok == Cint(0) && return ""
        p_sid = GC.@preserve buf unsafe_load(Ptr{Ptr{Cvoid}}(pointer(buf)))
        sid_cstr = Ref{Ptr{UInt8}}(C_NULL)
        ccall((:ConvertSidToStringSidA, "advapi32.dll"), Cint,
              (Ptr{Cvoid}, Ptr{Ptr{UInt8}}), p_sid, sid_cstr) == Cint(0) && return ""
        sid_str = unsafe_string(sid_cstr[])
        ccall((:LocalFree, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid},), Ptr{Cvoid}(sid_cstr[]))
        return sid_str
    finally
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_tok[])
    end
end

function _shm_win_owner_sd()::Ptr{Cvoid}
    sid = _shm_win_owner_sid()
    isempty(sid) && return C_NULL
    sddl = "D:P(A;;GA;;;" * sid * ")"
    p_sd = Ref{Ptr{Cvoid}}(C_NULL)
    ok = ccall((:ConvertStringSecurityDescriptorToSecurityDescriptorA, "advapi32.dll"), Cint,
               (Cstring, UInt32, Ptr{Ptr{Cvoid}}, Ptr{Cvoid}), sddl, UInt32(1), p_sd, C_NULL)
    return ok == Cint(0) ? C_NULL : p_sd[]
end

function _shm_win_section_size(wh::Ptr{Cvoid})::Int64
    info = zeros(UInt64, 3) # sizeof(SECTION_BASIC_INFORMATION) == 24
    retlen = Ref{Csize_t}(Csize_t(0))
    st = GC.@preserve info retlen ccall(
        (:NtQuerySection, "ntdll.dll"), Int32,
        (Ptr{Cvoid}, UInt32, Ptr{Cvoid}, Csize_t, Ptr{Csize_t}),
        wh, UInt32(0), pointer(info), Csize_t(24), retlen
    )
    st == Int32(0) || return Int64(-1)
    return Int64(@inbounds info[3])
end

function _shm_win_view_size(p::Ptr{Cvoid})::UInt64
    mbi = zeros(UInt64, 6) # sizeof(MEMORY_BASIC_INFORMATION) == 48 on x64
    ret = GC.@preserve mbi ccall(
        (:VirtualQuery, "kernel32.dll"), Csize_t,
        (Ptr{Cvoid}, Ptr{Cvoid}, Csize_t),
        p, pointer(mbi), Csize_t(48)
    )
    ret >= Csize_t(32) || return UInt64(0)
    return @inbounds mbi[4] # RegionSize at byte offset 24
end

function _shm_os_open(norm_name::String, create::Bool, nbytes::Int64,
                      expected_uid::UInt32 = _shm_current_euid())::Tuple{Cint, Ptr{Cvoid}, Ptr{UInt8}}
    if Sys.iswindows()
        if create
            hi = UInt32((UInt64(nbytes) >> 32) & UInt64(0xffffffff))
            lo = UInt32(UInt64(nbytes) & UInt64(0xffffffff))
            p_sd = _shm_win_owner_sd()
            p_sd == C_NULL && error("Failed to build owner-only security descriptor")
            sa = zeros(UInt64, 3) # sizeof(SECURITY_ATTRIBUTES) == 24
            GC.@preserve sa begin
                psa = Ptr{UInt8}(pointer(sa))
                unsafe_store!(Ptr{UInt32}(psa), UInt32(24))
                unsafe_store!(Ptr{Ptr{Cvoid}}(psa + 8), p_sd)
                unsafe_store!(Ptr{Cint}(psa + 16), Cint(0))
            end
            h, err = try
                GC.@preserve sa begin
                    ccall((:SetLastError, "kernel32.dll"), Cvoid, (UInt32,), UInt32(0))
                    h_map = ccall((:CreateFileMappingA, "kernel32.dll"), Ptr{Cvoid},
                                  (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, UInt32, UInt32, Cstring),
                                  Ptr{Cvoid}(-1), pointer(sa), UInt32(0x04), hi, lo, norm_name)
                    (h_map, ccall((:GetLastError, "kernel32.dll"), UInt32, ()))
                end
            finally
                ccall((:LocalFree, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid},), p_sd)
            end
            h == C_NULL && error("CreateFileMappingA failed")
            if err == _WIN_ERROR_ALREADY_EXISTS
                ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
                error("CreateFileMappingA failed: shared memory region already exists")
            end
            p = ccall((:MapViewOfFile, "kernel32.dll"), Ptr{Cvoid},
                      (Ptr{Cvoid}, UInt32, UInt32, UInt32, Csize_t),
                      h, UInt32(0x000f001f), UInt32(0), UInt32(0), Csize_t(nbytes))
            p == C_NULL && (ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h); error("MapViewOfFile failed"))
            return (Cint(-1), h, Ptr{UInt8}(p))
        else
            h = ccall((:OpenFileMappingA, "kernel32.dll"), Ptr{Cvoid},
                      (UInt32, Cint, Cstring), UInt32(0x000f001f), Cint(0), norm_name)
            h == C_NULL && error("OpenFileMappingA failed")
            p = ccall((:MapViewOfFile, "kernel32.dll"), Ptr{Cvoid},
                      (Ptr{Cvoid}, UInt32, UInt32, UInt32, Csize_t),
                      h, UInt32(0x000f001f), UInt32(0), UInt32(0), Csize_t(nbytes))
            p == C_NULL && (ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h); error("MapViewOfFile failed"))
            return (Cint(-1), h, Ptr{UInt8}(p))
        end
    else
        _shm_check_posix_name_length(norm_name)
        fd = Cint(-1)
        if create
            fd = _shm_posix_open_create(norm_name)
            rc = ccall(:ftruncate, Cint, (Cint, Int64), fd, nbytes)
            if rc != Cint(0)
                ccall(:close, Cint, (Cint,), fd)
                ccall(:shm_unlink, Cint, (Cstring,), norm_name)
                error("ftruncate failed")
            end
        else
            fd = ccall(:shm_open, Cint, (Cstring, Cint, Cuint...), norm_name, _SHM_O_RDWR, UInt32(0o600))
            fd < Cint(0) && error("shm_open failed")
            _shm_posix_verify_fd!(fd, nbytes, Ptr{UInt8}(0), expected_uid)
        end
        p = ccall(:mmap, Ptr{Cvoid}, (Ptr{Cvoid}, Csize_t, Cint, Cint, Cint, Int64),
                  C_NULL, Csize_t(nbytes), _SHM_PROT_RW, _SHM_MAP_SHARED, fd, Int64(0))
        if p == _SHM_MAP_FAILED || p == C_NULL
            ccall(:close, Cint, (Cint,), fd)
            create && ccall(:shm_unlink, Cint, (Cstring,), norm_name)
            error("mmap failed")
        end
        return (fd, C_NULL, Ptr{UInt8}(p))
    end
end

const _SHM_WIN_HOSTS = ShmBridge[]
const _SHM_WIN_ORPHAN_JOBS = Ptr{Cvoid}[]

function _shm_register_win_host!(b::ShmBridge)::Nothing
    push!(_SHM_WIN_HOSTS, b)
    return nothing
end

function _shm_unregister_win_host!(b::ShmBridge)::Nothing
    for i in length(_SHM_WIN_HOSTS):-1:1
        if @inbounds(_SHM_WIN_HOSTS[i]) === b
            deleteat!(_SHM_WIN_HOSTS, i)
        end
    end
    return nothing
end

function _shm_find_win_host(norm_name::String)::Union{Nothing, ShmBridge}
    for i in length(_SHM_WIN_HOSTS):-1:1
        b = @inbounds _SHM_WIN_HOSTS[i]
        if b.is_open && b.role == SHM_HOST && b.name == norm_name
            return b
        end
    end
    return nothing
end

"""
    shm_create(name::String, spec::ShmSpec; series_colors = ColorRGBA[]) -> ShmBridge

Create and map a new POSIX shared-memory [`ShmBridge`](@ref) region as [`SHM_HOST`](@ref).
Throws an error if `spec` is invalid.
"""
function shm_create(name::String, spec::ShmSpec;
                    series_labels::Vector{String} = String[],
                    series_colors::Vector{ColorRGBA} = ColorRGBA[])::ShmBridge
    _shm_validate_spec!(spec)
    norm = _shm_normalize_name(name)
    lay = compute_shm_layout(spec)
    fd, wh, base = _shm_os_open(norm, true, lay.total_bytes)
    _shm_init_header!(base, spec, lay)
    b = _shm_build_bridge(norm, SHM_HOST, spec, lay, fd, wh, base, UInt8[], true, series_labels, series_colors)
    Sys.iswindows() && _shm_register_win_host!(b)
    return b
end

function _shm_recover_attach_slot!(b::ShmBridge)::Bool
    for i in 1:1024
        r1 = _shm_atomic_load(b.base_ptr, SHM_OFF_HOST_READ_SLOT)
        ts = _shm_atomic_load(b.base_ptr, SHM_OFF_TRIPLE_STATE)
        (r1 > UInt64(3) || (ts & UInt64(3)) > UInt64(2)) && return false
        ok, rec_w, rec_seq = _shm_recover_worker_slot(r1, ts)
        if ok
            # A reconnecting UI must return its previous read slot on the
            # next acquire. Slot 3 may now belong to the producer.
            b.read_idx = r1 == 0 ? Int32(3) : Int32(r1)
            b.write_idx = rec_w
            b.prod_seq = rec_seq
            return true
        end
        i > 64 && _shm_sleep_us(UInt32(50))
    end
    return false
end

"""
    shm_attach(name::String; series_labels = String[], series_colors = ColorRGBA[]) -> ShmBridge

Attach to an existing shared-memory [`ShmBridge`](@ref) region created by [`shm_create`](@ref).
A replacement reader resumes from the last acquired slot on updated hosts.
Use only one active reader and one active publisher per region. Stop the
previous reader or publisher before replacing it.
"""
function shm_attach(name::String;
                    series_labels::Vector{String} = String[],
                    series_colors::Vector{ColorRGBA} = ColorRGBA[])::ShmBridge
    norm = _shm_normalize_name(name)
    fd, wh, hdr_ptr = _shm_os_open(norm, false, SHM_HEADER_BYTES)
    if Sys.iswindows() && _shm_win_view_size(Ptr{Cvoid}(hdr_ptr)) < UInt64(SHM_HEADER_BYTES)
        ccall((:UnmapViewOfFile, "kernel32.dll"), Cint, (Ptr{Cvoid},), Ptr{Cvoid}(hdr_ptr))
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), wh)
        error("Shared-memory backing size is smaller than header")
    end
    magic = _shm_atomic_load(hdr_ptr, SHM_OFF_MAGIC)
    ver = unsafe_load(Ptr{UInt64}(hdr_ptr + SHM_OFF_VERSION))
    tot = unsafe_load(Ptr{UInt64}(hdr_ptr + SHM_OFF_TOTAL_BYTES))
    spec = unsafe_load(Ptr{ShmSpec}(hdr_ptr + SHM_OFF_SPEC))
    if !shm_validate_header(magic, ver, tot, spec)
        if Sys.iswindows()
            ccall((:UnmapViewOfFile, "kernel32.dll"), Cint, (Ptr{Cvoid},), Ptr{Cvoid}(hdr_ptr))
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), wh)
        else
            ccall(:munmap, Cint, (Ptr{Cvoid}, Csize_t), Ptr{Cvoid}(hdr_ptr), Csize_t(SHM_HEADER_BYTES))
            ccall(:close, Cint, (Cint,), fd)
        end
        error("Invalid Strata shared-memory header")
    end
    lay = compute_shm_layout(spec)
    if Sys.iswindows()
        sec_sz = _shm_win_section_size(wh)
        if sec_sz >= Int64(0) && sec_sz < lay.total_bytes
            ccall((:UnmapViewOfFile, "kernel32.dll"), Cint, (Ptr{Cvoid},), Ptr{Cvoid}(hdr_ptr))
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), wh)
            error("Shared-memory backing size is smaller than header layout")
        end
        ccall((:UnmapViewOfFile, "kernel32.dll"), Cint, (Ptr{Cvoid},), Ptr{Cvoid}(hdr_ptr))
        p = ccall((:MapViewOfFile, "kernel32.dll"), Ptr{Cvoid},
                  (Ptr{Cvoid}, UInt32, UInt32, UInt32, Csize_t),
                  wh, UInt32(0x000f001f), UInt32(0), UInt32(0), Csize_t(lay.total_bytes))
        p == C_NULL && (ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), wh); error("MapViewOfFile full failed"))
        if _shm_win_view_size(p) < UInt64(lay.total_bytes)
            ccall((:UnmapViewOfFile, "kernel32.dll"), Cint, (Ptr{Cvoid},), p)
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), wh)
            error("Shared-memory backing size is smaller than header layout")
        end
        base = Ptr{UInt8}(p)
    else
        _shm_posix_verify_fd!(fd, lay.total_bytes, Ptr{UInt8}(hdr_ptr))
        ccall(:munmap, Cint, (Ptr{Cvoid}, Csize_t), Ptr{Cvoid}(hdr_ptr), Csize_t(SHM_HEADER_BYTES))
        p = ccall(:mmap, Ptr{Cvoid}, (Ptr{Cvoid}, Csize_t, Cint, Cint, Cint, Int64),
                  C_NULL, Csize_t(lay.total_bytes), _SHM_PROT_RW, _SHM_MAP_SHARED, fd, Int64(0))
        (p == _SHM_MAP_FAILED || p == C_NULL) && (ccall(:close, Cint, (Cint,), fd); error("mmap full failed"))
        base = Ptr{UInt8}(p)
    end
    b = _shm_build_bridge(norm, SHM_WORKER, spec, lay, fd, wh, base, UInt8[], false, series_labels, series_colors)
    if !_shm_recover_attach_slot!(b)
        r1_last = _shm_atomic_load(b.base_ptr, SHM_OFF_HOST_READ_SLOT)
        shm_close!(b)
        if r1_last == UInt64(0)
            error("Failed to recover ShmBridge triple-buffer write slot: host predates worker-restart slot recovery (legacy header with SHM_OFF_HOST_READ_SLOT == 0 after publish); restart or upgrade the host")
        end
        error("Failed to recover ShmBridge triple-buffer write slot")
    end
    _shm_heal_rpc_resp_seq!(b)
    return b
end

"""
    shm_create_inmemory(spec::ShmSpec; role = SHM_HOST, series_colors = ColorRGBA[]) -> ShmBridge

Create an in-process heap-backed [`ShmBridge`](@ref) for unit tests without OS `/dev/shm`.
Throws an error if `spec` is invalid.
"""
function shm_create_inmemory(spec::ShmSpec;
                             series_labels::Vector{String} = String[],
                             series_colors::Vector{ColorRGBA} = ColorRGBA[])::Tuple{ShmBridge, ShmBridge}
    _shm_validate_spec!(spec)
    lay = compute_shm_layout(spec)
    backing = zeros(UInt8, Int(lay.total_bytes))
    base = pointer(backing)
    _shm_init_header!(base, spec, lay)
    host = _shm_build_bridge(":inmemory:", SHM_HOST, spec, lay, Cint(-1), C_NULL, base, backing, false, series_labels, series_colors)
    worker = _shm_build_bridge(":inmemory:", SHM_WORKER, spec, lay, Cint(-1), C_NULL, base, backing, false, series_labels, series_colors)
    return (host, worker)
end

"""
    shm_close!(b::ShmBridge)

Unmap and close the shared-memory region owned by `b` (host unlinks the POSIX shm name).
"""
function shm_close!(b::ShmBridge)::Nothing
    b.is_open || return nothing
    b.is_open = false
    if Sys.iswindows()
        _shm_unregister_win_host!(b)
        if b.win_job_handle != C_NULL
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), b.win_job_handle)
            b.win_job_handle = C_NULL
        end
        if b.win_worker_handle != C_NULL
            ccall((:WaitForSingleObject, "kernel32.dll"), UInt32, (Ptr{Cvoid}, UInt32), b.win_worker_handle, UInt32(5000))
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), b.win_worker_handle)
            b.win_worker_handle = C_NULL
        end
        b.win_worker_pid = UInt32(0)
    end
    if b.base_ptr != C_NULL && isempty(b.backing)
        if Sys.iswindows()
            ccall((:UnmapViewOfFile, "kernel32.dll"), Cint, (Ptr{Cvoid},), Ptr{Cvoid}(b.base_ptr))
            b.win_handle != C_NULL && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), b.win_handle)
        else
            ccall(:munmap, Cint, (Ptr{Cvoid}, Csize_t), Ptr{Cvoid}(b.base_ptr), Csize_t(b.mapped_bytes))
            b.fd >= Cint(0) && ccall(:close, Cint, (Cint,), b.fd)
            if b.role == SHM_HOST && b.owns_backing
                ccall(:shm_unlink, Cint, (Cstring,), b.name)
            end
        end
    end
    b.base_ptr = C_NULL
    b.win_handle = C_NULL
    b.fd = Cint(-1)
    return nothing
end

# ---------------------------------------------------------------------------
# Zero-Copy Wait-Free Triple-Buffer Slot Accessors (0 B/frame)
# ---------------------------------------------------------------------------

"""
    shm_writer_scalars(b::ShmBridge) -> Vector{Float64}

Return the zero-copy `Float64` scalar vector for the worker's current write slot (`0 B` allocation).
"""
@inline shm_writer_scalars(b::ShmBridge)::Vector{Float64} = @inbounds b.slot_scalars[b.write_idx]

"""
    shm_writer_xs(b::ShmBridge) -> Vector{Float64}

Return the zero-copy shared X-axis vector for the worker's current write slot (`0 B` allocation).
"""
@inline shm_writer_xs(b::ShmBridge)::Vector{Float64} = @inbounds b.slot_xs[b.write_idx]

"""
    shm_writer_ys(b::ShmBridge, series_idx::Int) -> Vector{Float64}

Return the zero-copy Y-axis vector for `series_idx` in the worker's current write slot (`0 B` allocation).
"""
@inline shm_writer_ys(b::ShmBridge, series_idx::Int)::Vector{Float64} = @inbounds b.slot_ys[b.write_idx][series_idx]

"""
    shm_writer_texture(b::ShmBridge) -> Texture2D

Return the zero-copy [`Texture2D`](@ref) backed by the worker's current write slot (`0 B` allocation).
"""
@inline shm_writer_texture(b::ShmBridge)::Texture2D = @inbounds b.slot_tex[b.write_idx]

"""
    shm_writer_set_meta!(b::ShmBridge, sim_time::Float64, step_count::Int64, series_valid_len::Int32, tex_valid::Int32 = Int32(1); flags = UInt64(0))

Write [`ShmSlotMeta`](@ref) for the worker's current write slot before calling [`shm_publish!`](@ref).
"""
@inline function shm_writer_set_meta!(b::ShmBridge, sim_time::Float64, step_count::Int64,
                                      series_valid_len::Int32, tex_valid::Int32 = Int32(1);
                                      flags::UInt64 = UInt64(0))::Nothing
    s_off = @inbounds b.layout.slot_offsets[b.write_idx]
    mptr = Ptr{ShmSlotMeta}(b.base_ptr + s_off + b.layout.meta_rel)
    unsafe_store!(mptr, ShmSlotMeta(sim_time, step_count, series_valid_len, tex_valid, flags))
    return nothing
end

"""
    shm_publish!(b::ShmBridge) -> UInt64

Atomically publish the worker's write slot and acquire a free write slot (`0 B` allocation).
"""
function shm_publish!(b::ShmBridge)::UInt64
    b.is_open || return b.prod_seq
    next_seq = (b.prod_seq + UInt64(1)) & _SHM_SEQ_MASK
    b.prod_seq = next_seq
    new_val = _SHM_DIRTY_BIT | (next_seq << 2) | UInt64(b.write_idx - Int32(1))
    old_val = _shm_atomic_swap!(b.base_ptr, SHM_OFF_TRIPLE_STATE, new_val)
    b.write_idx = Int32((old_val & _SHM_IDX_MASK) + UInt64(1))
    return next_seq
end

"""
    shm_acquire!(b::ShmBridge) -> Bool

Atomically acquire the latest published slot on the host if dirty, returning `true` if updated (`0 B` allocation).
"""
function shm_acquire!(b::ShmBridge)::Bool
    b.is_open || return false
    cur = _shm_atomic_load(b.base_ptr, SHM_OFF_TRIPLE_STATE)
    (cur & _SHM_DIRTY_BIT) == UInt64(0) && return false
    cur_seq = (cur >> 2) & _SHM_SEQ_MASK
    new_val = (cur_seq << 2) | UInt64(b.read_idx - Int32(1))
    old_val = _shm_atomic_swap!(b.base_ptr, SHM_OFF_TRIPLE_STATE, new_val)
    b.read_idx = Int32((old_val & _SHM_IDX_MASK) + UInt64(1))
    b.cons_seq = (old_val >> 2) & _SHM_SEQ_MASK
    if b.cons_seq != cur_seq
        Core.Intrinsics.atomic_pointerreplace(
            Ptr{UInt64}(b.base_ptr + SHM_OFF_TRIPLE_STATE),
            new_val,
            (b.cons_seq << 2) | (new_val & _SHM_IDX_MASK),
            :sequentially_consistent,
            :monotonic,
        )
    end
    _shm_atomic_store!(b.base_ptr, SHM_OFF_HOST_READ_SLOT, UInt64(b.read_idx))
    texture_mark_dirty!(@inbounds b.slot_tex[b.read_idx])
    return true
end

"""
    shm_reader_meta(b::ShmBridge) -> ShmSlotMeta

Read [`ShmSlotMeta`](@ref) from the host's current read slot (`0 B` allocation).
"""
@inline function shm_reader_meta(b::ShmBridge)::ShmSlotMeta
    s_off = @inbounds b.layout.slot_offsets[b.read_idx]
    return unsafe_load(Ptr{ShmSlotMeta}(b.base_ptr + s_off + b.layout.meta_rel))
end

"""
    shm_reader_scalars(b::ShmBridge) -> Vector{Float64}

Return the zero-copy `Float64` scalar vector for the host's current read slot (`0 B` allocation).
"""
@inline shm_reader_scalars(b::ShmBridge)::Vector{Float64} = @inbounds b.slot_scalars[b.read_idx]

"""
    shm_reader_xs(b::ShmBridge) -> Vector{Float64}

Return the zero-copy shared X-axis vector for the host's current read slot (`0 B` allocation).
"""
@inline shm_reader_xs(b::ShmBridge)::Vector{Float64} = @inbounds b.slot_xs[b.read_idx]

"""
    shm_reader_ys(b::ShmBridge, series_idx::Int) -> Vector{Float64}

Return the zero-copy Y-axis vector for `series_idx` in the host's current read slot (`0 B` allocation).
"""
@inline shm_reader_ys(b::ShmBridge, series_idx::Int)::Vector{Float64} = @inbounds b.slot_ys[b.read_idx][series_idx]

"""
    shm_reader_plot_views(b::ShmBridge) -> Vector{PlotSeriesView}

Return prebound [`PlotSeriesView`](@ref)s for the host's current read slot (`0 B` allocation).
"""
@inline shm_reader_plot_views(b::ShmBridge)::Vector{PlotSeriesView} = @inbounds b.slot_plot_views[b.read_idx]

"""
    shm_reader_texture(b::ShmBridge) -> Texture2D

Return the zero-copy [`Texture2D`](@ref) for the host's current read slot (`0 B` allocation).
"""
@inline shm_reader_texture(b::ShmBridge)::Texture2D = @inbounds b.slot_tex[b.read_idx]

# ---------------------------------------------------------------------------
# Heartbeat & Worker Status
# ---------------------------------------------------------------------------

"""
    shm_host_heartbeat!(b::ShmBridge)

Stamp the host monotonic nanosecond heartbeat in `b`'s shared header (`0 B` allocation).
"""
@inline function shm_host_heartbeat!(b::ShmBridge)::Nothing
    b.is_open || return nothing
    _shm_atomic_store!(b.base_ptr, SHM_OFF_HOST_HB_NS, time_ns())
    return nothing
end

"""
    shm_worker_heartbeat!(b::ShmBridge, status::ShmStatus)

Stamp the worker PID, [`ShmStatus`](@ref), and monotonic nanosecond heartbeat (`0 B` allocation).
"""
@inline function shm_worker_heartbeat!(b::ShmBridge, status::ShmStatus)::Nothing
    b.is_open || return nothing
    _shm_atomic_store!(b.base_ptr, SHM_OFF_WORKER_PID, UInt64(getpid()))
    _shm_atomic_store!(b.base_ptr, SHM_OFF_WORKER_STATUS, UInt64(status))
    _shm_atomic_store!(b.base_ptr, SHM_OFF_WORKER_HB_NS, time_ns())
    return nothing
end

"""
    shm_worker_status(b::ShmBridge) -> ShmStatus

Read the worker's latest [`ShmStatus`](@ref) from `b` (`0 B` allocation).
"""
@inline function shm_worker_status(b::ShmBridge)::ShmStatus
    b.is_open || return SHM_STATUS_STOPPED
    return ShmStatus(_shm_atomic_load(b.base_ptr, SHM_OFF_WORKER_STATUS))
end

"""
    shm_worker_pid(b::ShmBridge) -> Int64

Read the worker process ID from `b` (`0 B` allocation).
"""
@inline function shm_worker_pid(b::ShmBridge)::Int64
    b.is_open || return Int64(0)
    return Int64(_shm_atomic_load(b.base_ptr, SHM_OFF_WORKER_PID))
end

"""
    shm_worker_alive(b::ShmBridge; timeout_ms = 2000.0) -> Bool

Return `true` if the worker heartbeat in `b` is fresh within `timeout_ms` (`0 B` allocation).
"""
@inline function shm_worker_alive(b::ShmBridge; timeout_ms::Float64 = 2000.0)::Bool
    b.is_open || return false
    hb = _shm_atomic_load(b.base_ptr, SHM_OFF_WORKER_HB_NS)
    tmo_ns = unsafe_trunc(UInt64, max(timeout_ms, 1.0) * 1_000_000.0)
    return shm_is_alive(hb, time_ns(), tmo_ns)
end

# ---------------------------------------------------------------------------
# UI -> Worker SPSC ShmCmdRing (0 B)
# ---------------------------------------------------------------------------

"""
    shm_send_cmd!(b::ShmBridge, cmd::ShmCommand) -> Bool

Push `cmd` into `b`'s lock-free host-to-worker command ring, returning `false` if full (`0 B` allocation).
"""
function shm_send_cmd!(b::ShmBridge, cmd::ShmCommand)::Bool
    b.is_open || return false
    cap = UInt64(b.spec.cmd_ring_cap)
    head = _shm_atomic_load(b.base_ptr, SHM_OFF_CMD_HEAD)
    tail = _shm_atomic_load(b.base_ptr, SHM_OFF_CMD_TAIL)
    (head - tail) >= cap && return false
    slot = Int64(head & (cap - UInt64(1)))
    b.cmd_seq += UInt64(1)
    c_out = ShmCommand(cmd.kind, cmd.flags, cmd.param_id, cmd.arg_i64, cmd.arg_f64, cmd.arg_f64_2, b.cmd_seq, UInt64(0), UInt64(0), UInt64(0))
    cptr = Ptr{ShmCommand}(b.base_ptr + b.layout.cmd_ring_offset + slot * Int64(sizeof(ShmCommand)))
    unsafe_store!(cptr, c_out)
    _shm_atomic_store!(b.base_ptr, SHM_OFF_CMD_HEAD, head + UInt64(1))
    return true
end

"""
    shm_poll_cmd!(b::ShmBridge) -> Tuple{Bool, ShmCommand}

Pop the next [`ShmCommand`](@ref) from `b`'s command ring on the worker (`(false, ...)` if empty, `0 B` allocation).
"""
function shm_poll_cmd!(b::ShmBridge)::Tuple{Bool, ShmCommand}
    empty_cmd = ShmCommand(SHM_CMD_NONE)
    b.is_open || return (false, empty_cmd)
    cap = UInt64(b.spec.cmd_ring_cap)
    tail = _shm_atomic_load(b.base_ptr, SHM_OFF_CMD_TAIL)
    head = _shm_atomic_load(b.base_ptr, SHM_OFF_CMD_HEAD)
    tail >= head && return (false, empty_cmd)
    slot = Int64(tail & (cap - UInt64(1)))
    cptr = Ptr{ShmCommand}(b.base_ptr + b.layout.cmd_ring_offset + slot * Int64(sizeof(ShmCommand)))
    cmd = unsafe_load(cptr)
    _shm_atomic_store!(b.base_ptr, SHM_OFF_CMD_TAIL, tail + UInt64(1))
    return (true, cmd)
end

# ---------------------------------------------------------------------------
# Worker -> UI SPSC UTF-8 Log Ring (0 B steady state on empty drain)
# ---------------------------------------------------------------------------

"""
    shm_push_log!(b::ShmBridge, msg::String) -> Bool

Write UTF-8 log line `msg` into `b`'s worker-to-host log ring.
"""
function shm_push_log!(b::ShmBridge, msg::String)::Bool
    b.is_open || return false
    n = ncodeunits(msg)
    (n <= 0 || n >= Int(b.spec.log_cap_bytes) - 1) && return false
    cap = UInt64(b.spec.log_cap_bytes)
    mask = cap - UInt64(1)
    head = _shm_atomic_load(b.base_ptr, SHM_OFF_LOG_HEAD)
    tail = _shm_atomic_load(b.base_ptr, SHM_OFF_LOG_TAIL)
    need = UInt64(n + 1)
    (cap - (head - tail)) < need && return false

    ring_base = b.base_ptr + b.layout.log_ring_offset
    @inbounds for i in 1:n
        pos = Int64((head + UInt64(i - 1)) & mask)
        unsafe_store!(ring_base + pos, codeunit(msg, i))
    end
    unsafe_store!(ring_base + Int64((head + UInt64(n)) & mask), UInt8('\n'))
    _shm_atomic_store!(b.base_ptr, SHM_OFF_LOG_HEAD, head + need)
    return true
end

"""
    shm_drain_logs!(b::ShmBridge, lb::LogBuffer) -> Int32

Drain pending log lines from `b`'s log ring into `lb`, returning the count drained.
"""
function shm_drain_logs!(b::ShmBridge, lb::LogBuffer)::Int32
    b.is_open || return Int32(0)
    tail = _shm_atomic_load(b.base_ptr, SHM_OFF_LOG_TAIL)
    head = _shm_atomic_load(b.base_ptr, SHM_OFF_LOG_HEAD)
    tail >= head && return Int32(0)

    cap = UInt64(b.spec.log_cap_bytes)
    mask = cap - UInt64(1)
    ring_base = b.base_ptr + b.layout.log_ring_offset
    buf = b.log_line_buf
    lcap = length(buf)
    llen = 0
    lines = Int32(0)
    cur = tail
    while cur < head
        byte = unsafe_load(ring_base + Int64(cur & mask))
        cur += UInt64(1)
        if byte == UInt8('\n')
            if llen > 0
                push_log_line!(lb, String(@view buf[1:llen]))
                lines += Int32(1)
                llen = 0
            end
        elseif llen < lcap
            llen += 1
            @inbounds buf[llen] = byte
        end
    end
    _shm_atomic_store!(b.base_ptr, SHM_OFF_LOG_TAIL, head)
    return lines
end

# ---------------------------------------------------------------------------
# Trim-Safe Worker Subprocess Spawner (M9-S3)
# ---------------------------------------------------------------------------

function _shm_sleep_us(us::UInt32)::Nothing
    us == UInt32(0) && return nothing
    if Sys.iswindows()
        ms = max(UInt32(1), div(us + UInt32(999), UInt32(1000)))
        ccall((:Sleep, "kernel32.dll"), Cvoid, (UInt32,), ms)
    else
        ccall(:usleep, Cint, (UInt32,), us)
    end
    return nothing
end

function _shm_win_quote(s::String)::String
    out = UInt8[UInt8('"')]
    bs = 0
    @inbounds for i in 1:ncodeunits(s)
        b = codeunit(s, i)
        if b == UInt8('\\')
            bs += 1
        elseif b == UInt8('"')
            for _ in 1:(2 * bs + 1)
                push!(out, UInt8('\\'))
            end
            push!(out, UInt8('"'))
            bs = 0
        else
            for _ in 1:bs
                push!(out, UInt8('\\'))
            end
            push!(out, b)
            bs = 0
        end
    end
    for _ in 1:(2 * bs)
        push!(out, UInt8('\\'))
    end
    push!(out, UInt8('"'))
    return String(out)
end

struct _ShmWinSpawnResult
    ok::Bool
    pid::UInt32
    process_handle::Ptr{Cvoid}
    job_handle::Ptr{Cvoid}
end

function _shm_win_create_kill_job()::Ptr{Cvoid}
    h_job = ccall((:CreateJobObjectA, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}), C_NULL, C_NULL)
    h_job == C_NULL && return C_NULL
    info = zeros(UInt64, 18) # sizeof(JOBOBJECT_EXTENDED_LIMIT_INFORMATION) == 144
    ok = GC.@preserve info begin
        unsafe_store!(Ptr{UInt32}(Ptr{UInt8}(pointer(info)) + 16), _WIN_JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE)
        ccall((:SetInformationJobObject, "kernel32.dll"), Cint,
              (Ptr{Cvoid}, Cint, Ptr{Cvoid}, UInt32),
              h_job, _WIN_JOB_OBJECT_EXTENDED_LIMIT_INFO, pointer(info), UInt32(144))
    end
    if ok == Cint(0)
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_job)
        return C_NULL
    end
    return h_job
end

function _shm_win_open_log_handles(log_path::String; nul_path::String = "NUL", append::Bool = false)::Tuple{Bool, Ptr{Cvoid}, Ptr{Cvoid}}
    sa = zeros(UInt64, 3) # sizeof(SECURITY_ATTRIBUTES) == 24
    GC.@preserve sa begin
        psa = Ptr{UInt8}(pointer(sa))
        unsafe_store!(Ptr{UInt32}(psa), UInt32(24))
        unsafe_store!(Ptr{Cint}(psa + 16), Cint(1))
    end
    access = append ? UInt32(0x00100004) : UInt32(0x40000000) # FILE_APPEND_DATA|SYNCHRONIZE vs GENERIC_WRITE
    disp = append ? UInt32(4) : UInt32(2) # OPEN_ALWAYS vs CREATE_ALWAYS
    h_log = GC.@preserve sa ccall(
        (:CreateFileA, "kernel32.dll"), Ptr{Cvoid},
        (Cstring, UInt32, UInt32, Ptr{Cvoid}, UInt32, UInt32, Ptr{Cvoid}),
        log_path, access, UInt32(0x00000007), pointer(sa),
        disp, UInt32(0x00000080), C_NULL
    )
    h_log == _WIN_INVALID_HANDLE && return (false, _WIN_INVALID_HANDLE, _WIN_INVALID_HANDLE)

    h_nul = GC.@preserve sa ccall(
        (:CreateFileA, "kernel32.dll"), Ptr{Cvoid},
        (Cstring, UInt32, UInt32, Ptr{Cvoid}, UInt32, UInt32, Ptr{Cvoid}),
        nul_path, UInt32(0x80000000), UInt32(0x00000003), pointer(sa),
        UInt32(3), UInt32(0x00000080), C_NULL
    )
    if h_nul == _WIN_INVALID_HANDLE
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_log)
        return (false, _WIN_INVALID_HANDLE, _WIN_INVALID_HANDLE)
    end
    return (true, h_log, h_nul)
end

function _shm_win_init_attr_list(handles::Vector{Ptr{Cvoid}})::Tuple{Bool, Vector{UInt64}}
    attr_size = Ref{Csize_t}(Csize_t(0))
    ccall((:InitializeProcThreadAttributeList, "kernel32.dll"), Cint,
          (Ptr{Cvoid}, UInt32, UInt32, Ptr{Csize_t}),
          C_NULL, UInt32(1), UInt32(0), attr_size)
    attr_size[] == Csize_t(0) && return (false, UInt64[])

    attr_buf = zeros(UInt64, cld(Int(attr_size[]), 8))
    inited = GC.@preserve attr_buf attr_size ccall(
        (:InitializeProcThreadAttributeList, "kernel32.dll"), Cint,
        (Ptr{Cvoid}, UInt32, UInt32, Ptr{Csize_t}),
        pointer(attr_buf), UInt32(1), UInt32(0), attr_size
    )
    inited == Cint(0) && return (false, UInt64[])

    updated = GC.@preserve attr_buf handles ccall(
        (:UpdateProcThreadAttribute, "kernel32.dll"), Cint,
        (Ptr{Cvoid}, UInt32, Csize_t, Ptr{Cvoid}, Csize_t, Ptr{Cvoid}, Ptr{Cvoid}),
        pointer(attr_buf), UInt32(0), _WIN_PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
        pointer(handles), Csize_t(sizeof(handles)), C_NULL, C_NULL
    )
    if updated == Cint(0)
        GC.@preserve attr_buf ccall((:DeleteProcThreadAttributeList, "kernel32.dll"), Cvoid, (Ptr{Cvoid},), pointer(attr_buf))
        return (false, UInt64[])
    end
    return (true, attr_buf)
end

function _shm_win_assign_and_resume(h_job::Ptr{Cvoid}, hp::Ptr{Cvoid}, ht::Ptr{Cvoid}, pid::UInt32; use_job::Bool = true)::Bool
    if pid == UInt32(0) || (use_job && ccall((:AssignProcessToJobObject, "kernel32.dll"), Cint, (Ptr{Cvoid}, Ptr{Cvoid}), h_job, hp) == Cint(0))
        ccall((:TerminateProcess, "kernel32.dll"), Cint, (Ptr{Cvoid}, UInt32), hp, UInt32(1))
        ht != C_NULL && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), ht)
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), hp)
        return false
    end
    rc = ht != C_NULL ? ccall((:ResumeThread, "kernel32.dll"), UInt32, (Ptr{Cvoid},), ht) : UInt32(0xffffffff)
    ht != C_NULL && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), ht)
    if rc == UInt32(0xffffffff)
        ccall((:TerminateProcess, "kernel32.dll"), Cint, (Ptr{Cvoid}, UInt32), hp, UInt32(1))
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), hp)
        return false
    end
    return true
end

function _shm_win_process_alive(h_proc::Ptr{Cvoid}, pid::UInt32)::Bool
    if h_proc != C_NULL
        return ccall((:WaitForSingleObject, "kernel32.dll"), UInt32, (Ptr{Cvoid}, UInt32), h_proc, UInt32(0)) == _WIN_WAIT_TIMEOUT
    end
    pid == UInt32(0) && return false
    h = ccall((:OpenProcess, "kernel32.dll"), Ptr{Cvoid}, (UInt32, Cint, UInt32),
              _WIN_SYNCHRONIZE | _WIN_PROCESS_QUERY_LIMITED_INFORMATION, Cint(0), pid)
    h == C_NULL && return false
    alive = ccall((:WaitForSingleObject, "kernel32.dll"), UInt32, (Ptr{Cvoid}, UInt32), h, UInt32(0)) == _WIN_WAIT_TIMEOUT
    ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
    return alive
end

function _shm_win_spawn(cmd::String, log_path::String;
                        job_handle::Ptr{Cvoid} = C_NULL,
                        nul_path::String = "NUL",
                        use_job::Bool = true,
                        append_log::Bool = false)::_ShmWinSpawnResult
    fail = _ShmWinSpawnResult(false, UInt32(0), C_NULL, C_NULL)
    isempty(cmd) && return fail
    @inbounds for i in 1:ncodeunits(cmd)
        codeunit(cmd, i) == 0x00 && return fail
    end

    owns_job = use_job && (job_handle == C_NULL)
    h_job = use_job ? (owns_job ? _shm_win_create_kill_job() : job_handle) : C_NULL
    use_job && h_job == C_NULL && return fail

    h_log = _WIN_INVALID_HANDLE
    h_nul = _WIN_INVALID_HANDLE
    handles = Ptr{Cvoid}[]
    attr_buf = UInt64[]
    attr_inited = false
    inherit = Cint(0)
    create_flags = _WIN_CREATE_NO_WINDOW | _WIN_CREATE_SUSPENDED

    si = zeros(UInt64, 14) # sizeof(STARTUPINFOEXA) == 112
    pi = zeros(UInt64, 3)  # sizeof(PROCESS_INFORMATION) == 24
    GC.@preserve si unsafe_store!(Ptr{UInt32}(pointer(si)), UInt32(104))

    if !isempty(log_path)
        ok_h, h_log, h_nul = _shm_win_open_log_handles(log_path; nul_path = nul_path, append = append_log)
        if !ok_h
            owns_job && h_job != C_NULL && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_job)
            return fail
        end
        handles = Ptr{Cvoid}[h_nul, h_log]
        attr_inited, attr_buf = _shm_win_init_attr_list(handles)
        if !attr_inited
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_log)
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_nul)
            owns_job && h_job != C_NULL && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_job)
            return fail
        end
        GC.@preserve si begin
            psi = Ptr{UInt8}(pointer(si))
            unsafe_store!(Ptr{UInt32}(psi), UInt32(112))
            unsafe_store!(Ptr{UInt32}(psi + 60), _WIN_STARTF_USESTDHANDLES)
            unsafe_store!(Ptr{Ptr{Cvoid}}(psi + 80), h_nul)
            unsafe_store!(Ptr{Ptr{Cvoid}}(psi + 88), h_log)
            unsafe_store!(Ptr{Ptr{Cvoid}}(psi + 96), h_log)
        end
        inherit = Cint(1)
        create_flags |= _WIN_EXTENDED_STARTUPINFO_PRESENT
    end

    cmd_buf = Vector{UInt8}(undef, ncodeunits(cmd) + 1)
    @inbounds for i in 1:ncodeunits(cmd)
        cmd_buf[i] = codeunit(cmd, i)
    end
    @inbounds cmd_buf[end] = 0x00

    ok = GC.@preserve cmd_buf si pi attr_buf handles begin
        if attr_inited
            unsafe_store!(Ptr{Ptr{Cvoid}}(Ptr{UInt8}(pointer(si)) + 104), Ptr{Cvoid}(pointer(attr_buf)))
        end
        ccall(
            (:CreateProcessA, "kernel32.dll"), Cint,
            (Ptr{Cvoid}, Ptr{UInt8}, Ptr{Cvoid}, Ptr{Cvoid}, Cint, UInt32, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
            C_NULL, pointer(cmd_buf), C_NULL, C_NULL, inherit, create_flags, C_NULL, C_NULL, pointer(si), pointer(pi)
        )
    end

    if attr_inited
        GC.@preserve attr_buf ccall((:DeleteProcThreadAttributeList, "kernel32.dll"), Cvoid, (Ptr{Cvoid},), pointer(attr_buf))
    end
    h_log != _WIN_INVALID_HANDLE && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_log)
    h_nul != _WIN_INVALID_HANDLE && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_nul)

    if ok == Cint(0)
        owns_job && h_job != C_NULL && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_job)
        return fail
    end

    hp = GC.@preserve pi unsafe_load(Ptr{Ptr{Cvoid}}(Ptr{UInt8}(pointer(pi))))
    ht = GC.@preserve pi unsafe_load(Ptr{Ptr{Cvoid}}(Ptr{UInt8}(pointer(pi)) + 8))
    pid = GC.@preserve pi unsafe_load(Ptr{UInt32}(Ptr{UInt8}(pointer(pi)) + 16))
    if pid == UInt32(0) && hp != C_NULL
        pid = ccall((:GetProcessId, "kernel32.dll"), UInt32, (Ptr{Cvoid},), hp)
    end
    if hp == C_NULL || !_shm_win_assign_and_resume(h_job, hp, ht, pid; use_job = use_job)
        owns_job && h_job != C_NULL && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_job)
        return fail
    end
    return _ShmWinSpawnResult(true, pid, hp, h_job)
end

"""
    shm_spawn_worker(script_path::String, shm_name::String; project_dir = ".", julia_exe = "julia", julia_flags = "", extra_args = "", log_path = "", host = nothing) -> Bool

Spawn a detached stock-Julia worker process running `script_path` attached to `shm_name` (`--trim=safe`).
The command includes `--parent-pid=<host pid>` so the worker can exit when this process is gone.
"""
function shm_spawn_worker(script_path::String, shm_name::String;
                          project_dir::String = ".",
                          julia_exe::String = "julia",
                          julia_flags::String = "",
                          extra_args::String = "",
                          log_path::String = "",
                          host::Union{Nothing, ShmBridge} = nothing)::Bool
    isempty(script_path) && return false
    norm = _shm_normalize_name(shm_name)
    flags_part = isempty(julia_flags) ? "" : (" " * julia_flags)
    args_part = isempty(extra_args) ? "" : (" " * extra_args)
    # A backgrounded worker is reparented to init, so `getppid` is not the host.
    parent_part = " --parent-pid=" * string(getpid())
    if Sys.iswindows()
        cmd = _shm_win_quote(julia_exe) * flags_part *
              " --startup-file=no --project=" * _shm_win_quote(project_dir) *
              " " * _shm_win_quote(script_path) *
              " " * _shm_win_quote("--shm=" * norm) * args_part * parent_part
        target_host = host !== nothing ? host : _shm_find_win_host(norm)
        existing_job = target_host !== nothing ? target_host.win_job_handle : C_NULL
        res = _shm_win_spawn(cmd, log_path; job_handle = existing_job)
        res.ok || return false
        if target_host !== nothing
            target_host.win_job_handle = res.job_handle
            if target_host.win_worker_handle != C_NULL
                ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), target_host.win_worker_handle)
            end
            target_host.win_worker_handle = res.process_handle
            target_host.win_worker_pid = res.pid
        else
            push!(_SHM_WIN_ORPHAN_JOBS, res.job_handle)
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), res.process_handle)
        end
        return true
    end
    qexe = _platform_shell_quote(julia_exe)
    qproj = _platform_shell_quote(project_dir)
    qscr = _platform_shell_quote(script_path)
    qshm = _platform_shell_quote("--shm=" * norm)
    out_target = isempty(log_path) ? "/dev/null" : _platform_shell_quote(log_path)
    cmd = qexe * flags_part * " --startup-file=no --project=" * qproj * " " * qscr * " " * qshm * args_part * parent_part * " >" * out_target * " 2>&1 &"
    rc = ccall(:system, Cint, (Cstring,), cmd)
    return rc == Cint(0)
end

# ---------------------------------------------------------------------------
# ShmBridge v2: Table Channel, Async RPC & Auto-Restart Supervision (M12-S6)
# ---------------------------------------------------------------------------

@inline function _shm_table_cell_ptr(b::ShmBridge, row::Int, col::Int)::Ptr{UInt8}
    cell_stride = _shm_table_cell_stride(b.spec.table_cell_bytes)
    idx = Int64((row - 1) * Int(b.spec.table_cols) + (col - 1))
    return b.base_ptr + b.layout.table_off + idx * cell_stride
end

"""
    shm_publish_table!(b::ShmBridge, cells::Matrix{String}) -> Bool

Write a `rows × cols` string matrix into `b`'s shared-memory table slab (`ShmBridge v2`).
Strings longer than `b.spec.table_cell_bytes` are truncated on a UTF-8 code-point boundary,
and any table cells not covered by `cells` are cleared to length `0` (`""`).

The table slab has no seqlock or triple-buffer: unsynchronized concurrent reads during
`shm_publish_table!` may observe torn cells (mismatched length and bytes) or cross-cell
tearing. Callers requiring consistent snapshots must synchronize externally (for example,
via `ShmSlotMeta.flags` on a triple-buffered `shm_publish!`/`shm_acquire!` frame or via RPC
completion).
"""
function shm_publish_table!(b::ShmBridge, cells::Matrix{String})::Bool
    (b.is_open && b.layout.table_off > Int64(0)) || return false
    max_r = Int(b.spec.table_rows)
    max_c = Int(b.spec.table_cols)
    nr = min(size(cells, 1), max_r)
    nc = min(size(cells, 2), max_c)
    max_b = Int(b.spec.table_cell_bytes)
    @inbounds for r in 1:max_r, c in 1:max_c
        p = _shm_table_cell_ptr(b, r, c)
        if r <= nr && c <= nc
            s = cells[r, c]
            nb = _shm_utf8_trunc_len(s, max_b)
            unsafe_store!(Ptr{Int32}(p), Int32(nb))
            for k in 1:nb
                unsafe_store!(p + Int64(4 + k - 1), codeunit(s, k))
            end
        else
            unsafe_store!(Ptr{Int32}(p), Int32(0))
        end
    end
    return true
end

"""
    shm_reader_table_cell!(dst::Vector{UInt8}, b::ShmBridge, row::Int, col::Int) -> Int32

Copy cell `(row, col)` from `b`'s shared-memory table slab into `dst`, returning byte length (`0 B` allocation).

The table slab has no seqlock or triple-buffer; synchronize externally (for example via
`ShmSlotMeta.flags` or RPC completion) if concurrent writes from [`shm_publish_table!`](@ref)
must not tear.
"""
function shm_reader_table_cell!(dst::Vector{UInt8}, b::ShmBridge, row::Int, col::Int)::Int32
    (b.is_open && b.layout.table_off > Int64(0)) || return Int32(0)
    (row < 1 || row > Int(b.spec.table_rows) || col < 1 || col > Int(b.spec.table_cols)) && return Int32(0)
    p = _shm_table_cell_ptr(b, row, col)
    nb = min(Int(unsafe_load(Ptr{Int32}(p))), min(Int(b.spec.table_cell_bytes), length(dst)))
    nb <= 0 && return Int32(0)
    @inbounds for k in 1:nb
        dst[k] = unsafe_load(p + Int64(4 + k - 1))
    end
    return Int32(nb)
end

"""
    shm_reader_table_cell(b::ShmBridge, row::Int, col::Int) -> String

Read cell `(row, col)` from `b`'s shared-memory table slab as a `String`.

The table slab has no seqlock or triple-buffer; synchronize externally (for example via
`ShmSlotMeta.flags` or RPC completion) if concurrent writes from [`shm_publish_table!`](@ref)
must not tear.
"""
function shm_reader_table_cell(b::ShmBridge, row::Int, col::Int)::String
    (b.is_open && b.layout.table_off > Int64(0)) || return ""
    (row < 1 || row > Int(b.spec.table_rows) || col < 1 || col > Int(b.spec.table_cols)) && return ""
    p = _shm_table_cell_ptr(b, row, col)
    nb = clamp(Int(unsafe_load(Ptr{Int32}(p))), 0, Int(b.spec.table_cell_bytes))
    nb <= 0 && return ""
    buf = Vector{UInt8}(undef, nb)
    @inbounds for k in 1:nb
        buf[k] = unsafe_load(p + Int64(4 + k - 1))
    end
    return String(buf)
end

@inline function _shm_rpc_slot_ptr(b::ShmBridge, slot::Int)::Ptr{UInt8}
    return b.base_ptr + b.layout.rpc_off + Int64(slot - 1) * SHM_RPC_SLOT_BYTES
end

function _shm_heal_rpc_resp_seq!(b::ShmBridge)::Nothing
    (b.is_open && b.layout.rpc_off > Int64(0)) || return nothing
    nslots = Int(b.spec.rpc_slots)
    for slot in 1:nslots
        p = _shm_rpc_slot_ptr(b, slot)
        rseq = _shm_atomic_load32_sc(p, SHM_RPC_OFF_RESP_SEQ)
        if (rseq & UInt32(1)) != UInt32(0)
            # Discard half-written response fields before closing seqlock to even
            _shm_atomic_store32!(p, SHM_RPC_OFF_RESP_REQ_ID, UInt32(0))
            _shm_atomic_store32_sc!(p, SHM_RPC_OFF_RESP_SEQ, rseq + UInt32(1))
        end
    end
    return nothing
end

@inline function _shm_rpc_is_terminal(status::UInt8)::Bool
    return status == UInt8(RPC_DONE) || status == UInt8(RPC_FAILED) || status == UInt8(RPC_CANCELLED)
end

@inline function _shm_rpc_consumed_load(b::ShmBridge, slot::Int)::UInt32
    v = b.rpc_slot_consumed
    slot <= length(v) || return UInt32(0)
    return GC.@preserve v Core.Intrinsics.atomic_pointerref(pointer(v, slot), :acquire)
end

@inline function _shm_rpc_consumed_store!(b::ShmBridge, slot::Int, rid::UInt32)::Nothing
    v = b.rpc_slot_consumed
    slot <= length(v) || return nothing
    GC.@preserve v Core.Intrinsics.atomic_pointerset(pointer(v, slot), rid, :release)
    return nothing
end

@inline function _shm_next_rpc_id!(b::ShmBridge)::UInt32
    while true
        seq = @atomic b.rpc_seq += UInt64(1)
        rid = unsafe_trunc(UInt32, seq)
        rid != UInt32(0) && return rid
    end
end

@inline function _shm_rpc_cancel_if_current!(b::ShmBridge, slot::Int, rid::UInt32)::Nothing
    (b.is_open && rid != UInt32(0)) || return nothing
    p = _shm_rpc_slot_ptr(b, slot)
    cur_rid = _shm_atomic_load32(p, SHM_RPC_OFF_REQ_ID)
    if cur_rid == rid
        _shm_atomic_store32!(p, SHM_RPC_OFF_CANCEL_ID, rid)
        _shm_rpc_consumed_store!(b, slot, rid)
    end
    return nothing
end

"""
    shm_send_rpc!(b::ShmBridge, slot::Int, cmd_kind::UInt16; arg0 = 0.0f0, arg1 = 0.0f0, supersede = false) -> UInt32

Start an async RPC request in `slot`, returning the assigned non-zero `req_id` (`0 B` allocation).
Serialized across concurrent callers on `b` via `b.rpc_lock`: when `supersede == false` (default),
returns `UInt32(0)` if `slot`'s current `req_id` has not yet been consumed (via a terminal read from
[`shm_rpc_progress`](@ref) or cancellation via [`shm_rpc_cancel!`](@ref)). Pass `supersede = true`
to overwrite an active request in `slot`.
"""
function shm_send_rpc!(b::ShmBridge, slot::Int, cmd_kind::UInt16;
                       arg0::Float32 = 0.0f0, arg1::Float32 = 0.0f0,
                       supersede::Bool = false)::UInt32
    (b.is_open && b.layout.rpc_off > Int64(0) && slot >= 1 && slot <= Int(b.spec.rpc_slots)) || return UInt32(0)
    lock(b.rpc_lock)
    try
        b.is_open || return UInt32(0)
        p = _shm_rpc_slot_ptr(b, slot)
        if !supersede
            cur_rid = _shm_atomic_load32(p, SHM_RPC_OFF_REQ_ID)
            if cur_rid != UInt32(0) && _shm_rpc_consumed_load(b, slot) != cur_rid
                return UInt32(0)
            end
        end
        rid = _shm_next_rpc_id!(b)
        _shm_rpc_consumed_store!(b, slot, UInt32(0))
        seq = _shm_atomic_load32(p, SHM_RPC_OFF_HOST_SEQ)
        if (seq & UInt32(1)) != UInt32(0)
            seq += UInt32(1)
        end
        _shm_atomic_store32_sc!(p, SHM_RPC_OFF_HOST_SEQ, seq + UInt32(1))
        _shm_atomic_store32!(p, SHM_RPC_OFF_CMD_KIND, UInt32(cmd_kind))
        _shm_atomic_store32!(p, SHM_RPC_OFF_ARG0, reinterpret(UInt32, arg0))
        _shm_atomic_store32!(p, SHM_RPC_OFF_ARG1, reinterpret(UInt32, arg1))
        _shm_atomic_store32!(p, SHM_RPC_OFF_REQ_ID, rid)
        _shm_atomic_store32_sc!(p, SHM_RPC_OFF_HOST_SEQ, seq + UInt32(2))
        return rid
    finally
        unlock(b.rpc_lock)
    end
end

@inline function _shm_rpc_worker_dead(b::ShmBridge, worker_pid::Int32)::Bool
    b.is_open || return true
    shm_worker_status(b) == SHM_STATUS_STOPPED && return true
    raw_pid = shm_worker_pid(b)
    wpid = worker_pid > Int32(0) ? worker_pid :
           (raw_pid > Int64(0) && raw_pid <= Int64(typemax(Int32)) ? Int32(raw_pid) : Int32(0))
    if wpid > Int32(0) && wpid != Int32(getpid())
        return !_shm_pid_alive(wpid)
    end
    return false
end

@inline function _shm_rpc_claim_with_retry!(b::ShmBridge, slot::Int, cmd_kind::UInt16,
                                            arg0::Float32, arg1::Float32,
                                            max_retries::Int, worker_pid::Int32)::UInt32
    retries = 0
    while true
        rid = shm_send_rpc!(b, slot, cmd_kind; arg0 = arg0, arg1 = arg1)
        rid != UInt32(0) && return rid
        if retries >= max_retries || _shm_rpc_worker_dead(b, worker_pid)
            return UInt32(0)
        end
        retries += 1
        yield()
    end
end

"""
    shm_rpc_call!(b::ShmBridge, slot::Int, cmd_kind::UInt16; arg0 = 0.0f0, arg1 = 0.0f0, timeout_ms = 5000.0, max_retries = 1_000_000, worker_pid = Int32(0)) -> ShmRpcState

Execute a serialized request-reply RPC on `slot`, holding `b.rpc_lock` across the entire
claim-to-reply exchange (`0 B` allocation). If `slot` is busy, retries [`shm_send_rpc!`](@ref)
with `yield()` up to `max_retries` times (returning `RPC_FAILED` if exhausted or on worker death),
while the reply wait remains bounded by `timeout_ms`. On timeout or `InterruptException`, cancels
and frees its own `req_id` (if still current in `slot`) before returning `RPC_FAILED` or rethrowing,
and always releases `b.rpc_lock`.
"""
function shm_rpc_call!(b::ShmBridge, slot::Int, cmd_kind::UInt16;
                       arg0::Float32 = 0.0f0, arg1::Float32 = 0.0f0,
                       timeout_ms::Float64 = 5000.0,
                       max_retries::Int = 1_000_000,
                       worker_pid::Int32 = Int32(0))::ShmRpcState
    idle = ShmRpcState(UInt32(0), UInt16(0), UInt8(RPC_IDLE), UInt8(0), 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0)
    (b.is_open && b.layout.rpc_off > Int64(0) && slot >= 1 && slot <= Int(b.spec.rpc_slots)) || return idle
    tmo_ns = (isnan(timeout_ms) || timeout_ms <= 0.0) ? UInt64(0) :
        unsafe_trunc(UInt64, min(timeout_ms, 86_400_000.0) * 1_000_000.0)
    lock(b.rpc_lock)
    rid = UInt32(0)
    completed = false
    try
        if _shm_rpc_worker_dead(b, worker_pid)
            return ShmRpcState(UInt32(0), cmd_kind, UInt8(RPC_FAILED), UInt8(0), 0.0f0, arg0, arg1, 0.0f0, 0.0f0)
        end
        t0 = time_ns()
        rid = _shm_rpc_claim_with_retry!(b, slot, cmd_kind, arg0, arg1, max(max_retries, 0), worker_pid)
        if rid == UInt32(0)
            return ShmRpcState(UInt32(0), cmd_kind, UInt8(RPC_FAILED), UInt8(0), 0.0f0, arg0, arg1, 0.0f0, 0.0f0)
        end
        while true
            st = shm_rpc_progress(b, slot)
            if st.req_id == rid && _shm_rpc_is_terminal(st.status)
                completed = true
                return st
            end
            if _shm_rpc_worker_dead(b, worker_pid) || (time_ns() - t0) >= tmo_ns
                _shm_rpc_cancel_if_current!(b, slot, rid)
                completed = true
                return ShmRpcState(rid, cmd_kind, UInt8(RPC_FAILED), st.cancel_flag, st.progress, arg0, arg1, 0.0f0, 0.0f0)
            end
            yield()
        end
    finally
        if !completed && rid != UInt32(0)
            _shm_rpc_cancel_if_current!(b, slot, rid)
        end
        unlock(b.rpc_lock)
    end
end

"""
    shm_rpc_progress(b::ShmBridge, slot::Int) -> ShmRpcState

Read the current [`ShmRpcState`](@ref) for `slot` (`0 B` allocation, lock-free). When a terminal
reply (`RPC_DONE`, `RPC_FAILED`, `RPC_CANCELLED`) matching `slot`'s current `req_id` is observed,
marks that `req_id` consumed so [`shm_send_rpc!`](@ref) can accept a subsequent request.
"""
function shm_rpc_progress(b::ShmBridge, slot::Int)::ShmRpcState
    (b.is_open && b.layout.rpc_off > Int64(0) && slot >= 1 && slot <= Int(b.spec.rpc_slots)) ||
        return ShmRpcState(UInt32(0), UInt16(0), UInt8(RPC_IDLE), UInt8(0), 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0)
    p = _shm_rpc_slot_ptr(b, slot)

    rid = UInt32(0)
    cmd_kind = UInt16(0)
    arg0 = 0.0f0
    arg1 = 0.0f0
    host_ok = false
    for _ in 1:64
        s1 = _shm_atomic_load32_sc(p, SHM_RPC_OFF_HOST_SEQ)
        (s1 & UInt32(1)) != UInt32(0) && continue
        rid = _shm_atomic_load32(p, SHM_RPC_OFF_REQ_ID)
        cmd_kind = UInt16(_shm_atomic_load32(p, SHM_RPC_OFF_CMD_KIND) & UInt32(0xffff))
        arg0 = reinterpret(Float32, _shm_atomic_load32(p, SHM_RPC_OFF_ARG0))
        arg1 = reinterpret(Float32, _shm_atomic_load32(p, SHM_RPC_OFF_ARG1))
        s2 = _shm_atomic_load32_sc(p, SHM_RPC_OFF_HOST_SEQ)
        if s1 == s2
            host_ok = true
            break
        end
    end
    (!host_ok || rid == UInt32(0)) &&
        return ShmRpcState(UInt32(0), UInt16(0), UInt8(RPC_IDLE), UInt8(0), 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0)

    cancel_id = _shm_atomic_load32(p, SHM_RPC_OFF_CANCEL_ID)
    cflag = (cancel_id == rid) ? UInt8(1) : UInt8(0)

    resp_rid = UInt32(0)
    wstatus = UInt8(RPC_RUNNING)
    wprog = 0.0f0
    wres0 = 0.0f0
    wres1 = 0.0f0
    resp_ok = false
    for _ in 1:64
        r1 = _shm_atomic_load32_sc(p, SHM_RPC_OFF_RESP_SEQ)
        (r1 & UInt32(1)) != UInt32(0) && continue
        resp_rid = _shm_atomic_load32(p, SHM_RPC_OFF_RESP_REQ_ID)
        wstatus = UInt8(_shm_atomic_load32(p, SHM_RPC_OFF_STATUS) & UInt32(0xff))
        wprog = reinterpret(Float32, _shm_atomic_load32(p, SHM_RPC_OFF_PROGRESS))
        wres0 = reinterpret(Float32, _shm_atomic_load32(p, SHM_RPC_OFF_RESULT0))
        wres1 = reinterpret(Float32, _shm_atomic_load32(p, SHM_RPC_OFF_RESULT1))
        r2 = _shm_atomic_load32_sc(p, SHM_RPC_OFF_RESP_SEQ)
        if r1 == r2
            resp_ok = true
            break
        end
    end

    if resp_ok && resp_rid == rid
        if _shm_rpc_is_terminal(wstatus)
            _shm_rpc_consumed_store!(b, slot, rid)
        end
        return ShmRpcState(rid, cmd_kind, wstatus, cflag, wprog, arg0, arg1, wres0, wres1)
    end
    return ShmRpcState(rid, cmd_kind, UInt8(RPC_RUNNING), cflag, 0.0f0, arg0, arg1, 0.0f0, 0.0f0)
end

"""
    shm_rpc_cancel!(b::ShmBridge, slot::Int) -> Bool

Set `cancel_flag = 1` on async RPC `slot` and mark its current `req_id` consumed so a new request
can be sent without `supersede = true` (`0 B` allocation, lock-free).
"""
function shm_rpc_cancel!(b::ShmBridge, slot::Int)::Bool
    (b.is_open && b.layout.rpc_off > Int64(0) && slot >= 1 && slot <= Int(b.spec.rpc_slots)) || return false
    p = _shm_rpc_slot_ptr(b, slot)
    rid = _shm_atomic_load32(p, SHM_RPC_OFF_REQ_ID)
    rid == UInt32(0) && return false
    _shm_atomic_store32!(p, SHM_RPC_OFF_CANCEL_ID, rid)
    _shm_rpc_consumed_store!(b, slot, rid)
    return true
end

"""
    shm_worker_update_rpc!(b::ShmBridge, slot::Int, status::UInt8, progress::Float32; req_id::UInt32, result0 = 0.0f0, result1 = 0.0f0) -> Bool

Update async RPC `slot` status, progress (`0.0..1.0`), and results from the worker for the active
request matching `req_id` (`req_id` must be non-zero; `0 B` allocation).
"""
function shm_worker_update_rpc!(b::ShmBridge, slot::Int, status::UInt8, progress::Float32;
                                req_id::UInt32,
                                result0::Float32 = 0.0f0, result1::Float32 = 0.0f0)::Bool
    (b.is_open && b.layout.rpc_off > Int64(0) && slot >= 1 && slot <= Int(b.spec.rpc_slots)) || return false
    req_id == UInt32(0) && return false
    p = _shm_rpc_slot_ptr(b, slot)
    cur_rid = _shm_atomic_load32(p, SHM_RPC_OFF_REQ_ID)
    (cur_rid == UInt32(0) || cur_rid != req_id) && return false

    rseq = _shm_atomic_load32(p, SHM_RPC_OFF_RESP_SEQ)
    if (rseq & UInt32(1)) != UInt32(0)
        rseq += UInt32(1)
    end
    _shm_atomic_store32_sc!(p, SHM_RPC_OFF_RESP_SEQ, rseq + UInt32(1))
    _shm_atomic_store32!(p, SHM_RPC_OFF_RESP_REQ_ID, req_id)
    _shm_atomic_store32!(p, SHM_RPC_OFF_STATUS, UInt32(status))
    _shm_atomic_store32!(p, SHM_RPC_OFF_PROGRESS, reinterpret(UInt32, progress))
    _shm_atomic_store32!(p, SHM_RPC_OFF_RESULT0, reinterpret(UInt32, result0))
    _shm_atomic_store32!(p, SHM_RPC_OFF_RESULT1, reinterpret(UInt32, result1))
    _shm_atomic_store32_sc!(p, SHM_RPC_OFF_RESP_SEQ, rseq + UInt32(2))
    return true
end

const _SHM_WORKER_LOG_LINE_MAX = 512

"""
    ShmWorkerProcess(pid, cmd, log_path, log_offset, restarts)

Trim-safe supervised worker process descriptor tracking OS `pid`, shell `cmd`,
stderr/stdout `log_path` byte offset, restart count, Windows process/job handles,
restart backoff/reset-window timestamps, and a bounded (`512` B) partial-line buffer
for [`shm_check_and_restart!`](@ref).

On POSIX, `cmd` is executed via `posix_spawn` invoking `/bin/sh -c <cmd>` (with no PID file):
callers must shell-quote paths/arguments, and should prefix single-process workers with `exec`
so `pid` tracks the worker directly rather than an intermediate `/bin/sh` subshell.
On Windows, `cmd` is passed to `CreateProcessA` inside a kill-on-close job object (use Windows
command-line quoting).

# Stable fields

`pid`, `cmd`, `log_path`, and `restarts` are the supported reads. Supervise with [`shm_check_and_restart!`](@ref).

# Do not read or construct positionally

Process handles, backoff timestamps, and the partial-line buffer are supervisor scratch. Do not build a `ShmWorkerProcess` by field position.
"""
mutable struct ShmWorkerProcess
    pid::Int32
    cmd::String
    log_path::String
    log_offset::Int64
    restarts::Int32
    launched::Bool
    win_process_handle::Ptr{Cvoid}
    win_job_handle::Ptr{Cvoid}
    log_partial::Vector{UInt8}
    log_partial_overflow::Bool
    last_launch_ns::UInt64
    next_restart_ns::UInt64
    backoff_step::Int32
end

function ShmWorkerProcess(pid::Int32, cmd::String, log_path::String, log_offset::Int64, restarts::Int32)
    launched = pid > Int32(0) || restarts > Int32(0)
    launch_ns = launched ? time_ns() : UInt64(0)
    return ShmWorkerProcess(pid, cmd, log_path, log_offset, restarts, launched, C_NULL, C_NULL, UInt8[], false, launch_ns, UInt64(0), Int32(0))
end

ShmWorkerProcess(cmd::String; pid::Int32 = Int32(0), log_path::String = "") =
    ShmWorkerProcess(pid, cmd, log_path, Int64(0), Int32(0))

function _shm_worker_close_handles!(wp::ShmWorkerProcess)::Nothing
    if Sys.iswindows()
        if wp.win_job_handle != C_NULL
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), wp.win_job_handle)
            wp.win_job_handle = C_NULL
        end
        if wp.win_process_handle != C_NULL
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), wp.win_process_handle)
            wp.win_process_handle = C_NULL
        end
    end
    return nothing
end

@inline function _shm_worker_can_supervise(wp::ShmWorkerProcess)::Bool
    return (Sys.iswindows() && wp.win_process_handle != C_NULL) || wp.pid > Int32(0)
end

function _shm_worker_alive(wp::ShmWorkerProcess)::Bool
    if Sys.iswindows() && wp.win_process_handle != C_NULL
        pid_u32 = wp.pid > Int32(0) ? UInt32(wp.pid) : UInt32(0)
        alive = _shm_win_process_alive(wp.win_process_handle, pid_u32)
        if !alive
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), wp.win_process_handle)
            wp.win_process_handle = C_NULL
        end
        return alive
    end
    return _shm_pid_alive(wp.pid)
end

function _shm_pid_alive(pid::Int32)::Bool
    pid <= Int32(0) && return false
    if Sys.iswindows()
        h = ccall((:OpenProcess, "kernel32.dll"), Ptr{Cvoid}, (UInt32, Cint, UInt32), UInt32(0x1000), Cint(0), UInt32(pid))
        h == C_NULL && return false
        code = Ref{UInt32}(UInt32(0))
        ok = ccall((:GetExitCodeProcess, "kernel32.dll"), Cint, (Ptr{Cvoid}, Ptr{UInt32}), h, code)
        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h)
        return ok != Cint(0) && code[] == UInt32(259)
    else
        reaped = ccall(:waitpid, Int32, (Int32, Ptr{Cint}, Cint), pid, C_NULL, Cint(1))
        reaped == pid && return false
        return ccall(:kill, Cint, (Int32, Cint), pid, Cint(0)) == Cint(0)
    end
end

const _SHM_O_WRONLY_CREAT_APPEND = Sys.isapple() ? Cint(0x0209) : Cint(0x0441)

function _shm_spawn_addopen!(pfa::Ptr{UInt64}, target_fd::Cint, path::String, oflag::Cint, mode::UInt16)::Cint
    if Sys.isapple()
        return ccall(:posix_spawn_file_actions_addopen, Cint,
                     (Ptr{UInt64}, Cint, Cstring, Cint, UInt16),
                     pfa, target_fd, path, oflag, mode)
    else
        return ccall(:posix_spawn_file_actions_addopen, Cint,
                     (Ptr{UInt64}, Cint, Cstring, Cint, Cuint),
                     pfa, target_fd, path, oflag, Cuint(mode))
    end
end

function _shm_launch_supervised(cmd::String, log_path::String)::Int32
    isempty(cmd) && return Int32(0)
    if Sys.iswindows()
        res = _shm_win_spawn(cmd, log_path; use_job = false, append_log = true)
        res.ok || return Int32(0)
        res.process_handle != C_NULL && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), res.process_handle)
        return (res.pid > UInt32(0) && res.pid <= UInt32(typemax(Int32))) ? Int32(res.pid) : Int32(0)
    else
        (_platform_has_nul(cmd) || _platform_has_nul(log_path)) && return Int32(0)
        fa = zeros(UInt64, _PLATFORM_SPAWN_U64S)
        pid_buf = Cint[Cint(0)]
        sh_path = "/bin/sh"
        sh_flag = "-c"
        argv = Vector{Ptr{UInt8}}(undef, 4)
        out_path = isempty(log_path) ? "/dev/null" : log_path
        out_flag = isempty(log_path) ? _PLATFORM_O_WRONLY : _SHM_O_WRONLY_CREAT_APPEND
        out_mode = isempty(log_path) ? UInt16(0) : UInt16(0o644)

        fa_inited = GC.@preserve fa ccall(:posix_spawn_file_actions_init, Cint, (Ptr{UInt64},), pointer(fa)) == Cint(0)
        fa_inited || return Int32(0)

        spawn_rc = Cint(-1)
        GC.@preserve fa pid_buf sh_path sh_flag cmd argv out_path begin
            pfa = pointer(fa)
            ok = _shm_spawn_addopen!(pfa, Cint(0), "/dev/null", _PLATFORM_O_RDONLY, UInt16(0)) == Cint(0)
            if ok
                ok = _shm_spawn_addopen!(pfa, Cint(1), out_path, out_flag, out_mode) == Cint(0)
            end
            if ok
                ok = ccall(:posix_spawn_file_actions_adddup2, Cint, (Ptr{UInt64}, Cint, Cint), pfa, Cint(1), Cint(2)) == Cint(0)
            end
            if ok
                @inbounds begin
                    argv[1] = pointer(sh_path)
                    argv[2] = pointer(sh_flag)
                    argv[3] = pointer(cmd)
                    argv[4] = Ptr{UInt8}(0)
                end
                spawn_rc = ccall(:posix_spawn, Cint,
                                 (Ptr{Cint}, Cstring, Ptr{UInt64}, Ptr{Cvoid}, Ptr{Ptr{UInt8}}, Ptr{Ptr{UInt8}}),
                                 pointer(pid_buf), sh_path, pfa, C_NULL, pointer(argv), _platform_environ_ptr())
            end
            ccall(:posix_spawn_file_actions_destroy, Cint, (Ptr{UInt64},), pfa)
        end
        return spawn_rc == Cint(0) ? Int32(@inbounds pid_buf[1]) : Int32(0)
    end
end

function _shm_launch_supervised_wp!(wp::ShmWorkerProcess)::Bool
    isempty(wp.cmd) && return false
    if Sys.iswindows()
        res = _shm_win_spawn(wp.cmd, wp.log_path; job_handle = wp.win_job_handle, use_job = true, append_log = true)
        if !res.ok
            wp.pid = Int32(0)
            return false
        end
        wp.win_job_handle = res.job_handle
        if wp.win_process_handle != C_NULL
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), wp.win_process_handle)
        end
        wp.win_process_handle = res.process_handle
        wp.pid = (res.pid > UInt32(0) && res.pid <= UInt32(typemax(Int32))) ? Int32(res.pid) : Int32(0)
        return true
    else
        wp.pid = _shm_launch_supervised(wp.cmd, wp.log_path)
        return wp.pid > Int32(0)
    end
end

function _flush_worker_log_partial!(wp::ShmWorkerProcess, lb::LogBuffer)::Nothing
    buf = wp.log_partial
    n = length(buf)
    if !wp.log_partial_overflow && n > 0 && @inbounds(buf[n]) == UInt8('\r')
        n -= 1
    end
    if n > 0
        push_log_line!(lb, String(@view buf[1:n]))
    end
    empty!(buf)
    wp.log_partial_overflow = false
    return nothing
end

function _drain_worker_log_file!(wp::ShmWorkerProcess, lb::LogBuffer; flush_eof::Bool = false)::Nothing
    if isempty(wp.log_path)
        flush_eof && _flush_worker_log_partial!(wp, lb)
        return nothing
    end
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), wp.log_path, "rb")
    if fp == C_NULL
        flush_eof && _flush_worker_log_partial!(wp, lb)
        return nothing
    end
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(0), Cint(2))
    sz = Int64(ccall(:ftell, Clong, (Ptr{Cvoid},), fp))
    if sz < Int64(0)
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
        flush_eof && _flush_worker_log_partial!(wp, lb)
        return nothing
    end
    if sz < wp.log_offset
        _flush_worker_log_partial!(wp, lb)
        wp.log_offset = Int64(0)
    end
    if sz <= wp.log_offset
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
        flush_eof && _flush_worker_log_partial!(wp, lb)
        return nothing
    end
    to_read = Int(min(sz - wp.log_offset, Int64(1_048_576)))
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(wp.log_offset), Cint(0))
    buf = Vector{UInt8}(undef, to_read)
    nread = Int(GC.@preserve buf ccall(:fread, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                                        pointer(buf), Csize_t(1), Csize_t(to_read), fp))
    ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    if nread <= 0
        flush_eof && _flush_worker_log_partial!(wp, lb)
        return nothing
    end
    wp.log_offset += Int64(nread)

    pbuf = wp.log_partial
    @inbounds for i in 1:nread
        byte = buf[i]
        if byte == UInt8('\n')
            _flush_worker_log_partial!(wp, lb)
        elseif !wp.log_partial_overflow
            if length(pbuf) < _SHM_WORKER_LOG_LINE_MAX
                push!(pbuf, byte)
            else
                wp.log_partial_overflow = true
            end
        end
    end
    if flush_eof && wp.log_offset >= sz
        _flush_worker_log_partial!(wp, lb)
    end
    return nothing
end

@inline function _shm_secs_to_ns(s::Float64, max_s::Float64 = 86_400.0)::UInt64
    (isnan(s) || s <= 0.0) && return UInt64(0)
    capped = isinf(s) ? max_s : min(s, max_s)
    return unsafe_trunc(UInt64, capped * 1_000_000_000.0)
end

@inline function _shm_backoff_delay_ns(step::Int32, base_ns::UInt64, max_ns::UInt64)::UInt64
    base_ns == UInt64(0) && return UInt64(0)
    cap_ns = max_ns > UInt64(0) ? max_ns : base_ns
    shift = clamp(Int(step) - 1, 0, 30)
    if base_ns >= cap_ns
        return cap_ns
    end
    # Avoid UInt64 shift overflow when base_ns is large
    max_shift = 63 - leading_zeros(cap_ns) - (63 - leading_zeros(base_ns))
    shift > max_shift && return cap_ns
    return min(base_ns << shift, cap_ns)
end

@inline function _shm_add_sat_u64(a::UInt64, b::UInt64)::UInt64
    s, ov = Base.Checked.add_with_overflow(a, b)
    return ov ? typemax(UInt64) : s
end

function _shm_check_and_restart!(wp::ShmWorkerProcess, lb::LogBuffer,
                                 max_restarts::Int,
                                 bridge::Union{Nothing, ShmBridge},
                                 backoff_base_s::Float64,
                                 backoff_max_s::Float64,
                                 reset_window_s::Float64,
                                 now_ns::UInt64)::Bool
    if wp.pid < Int32(0)
        _drain_worker_log_file!(wp, lb; flush_eof = false)
        return false
    end
    if !wp.launched && wp.pid == Int32(0) && wp.win_process_handle == C_NULL
        _drain_worker_log_file!(wp, lb; flush_eof = false)
        if Int(wp.restarts) < max_restarts && !isempty(wp.cmd)
            bridge !== nothing && _shm_heal_rpc_resp_seq!(bridge)
            wp.launched = true
            if _shm_launch_supervised_wp!(wp)
                wp.restarts += Int32(1)
                wp.last_launch_ns = now_ns
                wp.backoff_step = Int32(0)
                wp.next_restart_ns = UInt64(0)
                return true
            end
        end
        return false
    end
    if !_shm_worker_can_supervise(wp)
        _drain_worker_log_file!(wp, lb; flush_eof = false)
        return false
    end
    if _shm_worker_alive(wp)
        _drain_worker_log_file!(wp, lb; flush_eof = false)
        if !isnan(reset_window_s) && !isinf(reset_window_s) && reset_window_s > 0.0
            win_ns = _shm_secs_to_ns(reset_window_s)
            if wp.last_launch_ns > UInt64(0) && now_ns >= wp.last_launch_ns && (now_ns - wp.last_launch_ns) >= win_ns
                wp.restarts = Int32(0)
                wp.backoff_step = Int32(0)
                wp.next_restart_ns = UInt64(0)
            end
        end
        return false
    end
    _drain_worker_log_file!(wp, lb; flush_eof = true)
    if Int(wp.restarts) < max_restarts && !isempty(wp.cmd)
        base_ns = _shm_secs_to_ns(backoff_base_s)
        max_ns = _shm_secs_to_ns(backoff_max_s)
        if base_ns > UInt64(0) && wp.next_restart_ns > UInt64(0) && now_ns < wp.next_restart_ns
            return false
        end
        bridge !== nothing && _shm_heal_rpc_resp_seq!(bridge)
        if _shm_launch_supervised_wp!(wp)
            wp.restarts += Int32(1)
            wp.last_launch_ns = now_ns
            if base_ns > UInt64(0)
                wp.backoff_step = wp.backoff_step < typemax(Int32) ? (wp.backoff_step + Int32(1)) : typemax(Int32)
                delay_ns = _shm_backoff_delay_ns(wp.backoff_step, base_ns, max_ns)
                wp.next_restart_ns = _shm_add_sat_u64(now_ns, delay_ns)
            else
                wp.backoff_step = Int32(0)
                wp.next_restart_ns = UInt64(0)
            end
            return true
        end
    end
    return false
end

"""
    shm_check_and_restart!(wp::ShmWorkerProcess, lb::LogBuffer; max_restarts = 3, bridge = nothing, backoff_base_s = 0.25, backoff_max_s = 30.0, reset_window_s = 60.0) -> Bool

Drain complete log lines from `wp.log_path` into `lb` via `libc` I/O:
- Incomplete trailing lines are buffered up to `512` bytes and flushed on worker exit/EOF;
  lines longer than `512` bytes are intentionally truncated at `512` bytes (excess bytes until
  `'\\n'` are discarded) to keep supervisor memory bounded.
- If `wp.log_path` is truncated or rotated (`filesize < wp.log_offset`), any buffered partial
  line is flushed and `wp.log_offset` resets to `0` so new lines drain immediately.

If `wp` has not been launched yet (`!wp.launched && wp.pid == 0`) or its supervised process has
exited and `wp.restarts < max_restarts`, reset any odd RPC response seqlock parity on `bridge`
(when provided) and launch `wp.cmd` (`--trim=safe`).

Restart throttling & budget reset:
- Initial launch and first crash recovery proceed immediately; rapid consecutive crashes back off
  exponentially from `backoff_base_s` (`base * 2^(step - 1)`) up to `backoff_max_s`. Pass
  `backoff_base_s = 0.0` to disable backoff.
- Staying alive for `reset_window_s` seconds resets `wp.restarts` and the backoff state to `0`.
  Pass `reset_window_s = 0.0` (or `Inf`/`NaN`) to disable budget reset.

Platform command & PID notes:
- On POSIX, `wp.cmd` is passed to `/bin/sh -c` via `posix_spawn` (no PID file is created).
  Callers must shell-quote arguments/paths, and should use `exec <program> ...` so `wp.pid`
  tracks the worker rather than a `/bin/sh` subshell (compound commands like `a && b` track
  the subshell PID).
- On Windows, `wp.cmd` is passed directly to `CreateProcessA` inside a kill-on-close job object,
  tracking both `wp.win_process_handle` and `wp.pid`.
- An already-launched worker with unknown/0 PID (and no Windows handle) is treated as
  unsupervisable (`false`) rather than dead.
"""
function shm_check_and_restart!(wp::ShmWorkerProcess, lb::LogBuffer;
                                max_restarts::Int = 3,
                                bridge::Union{Nothing, ShmBridge} = nothing,
                                backoff_base_s::Float64 = 0.25,
                                backoff_max_s::Float64 = 30.0,
                                reset_window_s::Float64 = 60.0)::Bool
    return _shm_check_and_restart!(wp, lb, max_restarts, bridge, backoff_base_s, backoff_max_s, reset_window_s, time_ns())
end
