[... earlier output omitted: 693 lines, 30606 characters dropped from the start ...]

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

function _shm_win_open_log_handles(log_path::String; nul_path::String = "NUL")::Tuple{Bool, Ptr{Cvoid}, Ptr{Cvoid}}
    sa = zeros(UInt64, 3) # sizeof(SECURITY_ATTRIBUTES) == 24
    GC.@preserve sa begin
        psa = Ptr{UInt8}(pointer(sa))
        unsafe_store!(Ptr{UInt32}(psa), UInt32(24))
        unsafe_store!(Ptr{Cint}(psa + 16), Cint(1))
    end
    h_log = GC.@preserve sa ccall(
        (:CreateFileA, "kernel32.dll"), Ptr{Cvoid},
        (Cstring, UInt32, UInt32, Ptr{Cvoid}, UInt32, UInt32, Ptr{Cvoid}),
        log_path, UInt32(0x40000000), UInt32(0x00000007), pointer(sa),
        UInt32(2), UInt32(0x00000080), C_NULL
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

function _shm_win_assign_and_resume(h_job::Ptr{Cvoid}, hp::Ptr{Cvoid}, ht::Ptr{Cvoid}, pid::UInt32)::Bool
    if pid == UInt32(0) || ccall((:AssignProcessToJobObject, "kernel32.dll"), Cint, (Ptr{Cvoid}, Ptr{Cvoid}), h_job, hp) == Cint(0)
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
                        nul_path::String = "NUL")::_ShmWinSpawnResult
    fail = _ShmWinSpawnResult(false, UInt32(0), C_NULL, C_NULL)
    isempty(cmd) && return fail
    @inbounds for i in 1:ncodeunits(cmd)
        codeunit(cmd, i) == 0x00 && return fail
    end

    owns_job = (job_handle == C_NULL)
    h_job = owns_job ? _shm_win_create_kill_job() : job_handle
    h_job == C_NULL && return fail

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
        ok_h, h_log, h_nul = _shm_win_open_log_handles(log_path; nul_path = nul_path)
        if !ok_h
            owns_job && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_job)
            return fail
        end
        handles = Ptr{Cvoid}[h_nul, h_log]
        attr_inited, attr_buf = _shm_win_init_attr_list(handles)
        if !attr_inited
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_log)
            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_nul)
            owns_job && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_job)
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
        owns_job && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_job)
        return fail
    end

    hp = GC.@preserve pi unsafe_load(Ptr{Ptr{Cvoid}}(Ptr{UInt8}(pointer(pi))))
    ht = GC.@preserve pi unsafe_load(Ptr{Ptr{Cvoid}}(Ptr{UInt8}(pointer(pi)) + 8))
    pid = GC.@preserve pi unsafe_load(Ptr{UInt32}(Ptr{UInt8}(pointer(pi)) + 16))
    if hp == C_NULL || !_shm_win_assign_and_resume(h_job, hp, ht, pid)
        owns_job && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_job)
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
"""
function shm_publish_table!(b::ShmBridge, cells::Matrix{String})::Bool
    (b.is_open && b.layout.table_off > Int64(0)) || return false
    nr = min(size(cells, 1), Int(b.spec.table_rows))
    nc = min(size(cells, 2), Int(b.spec.table_cols))
    max_b = Int(b.spec.table_cell_bytes)
    @inbounds for r in 1:nr, c in 1:nc
        s = cells[r, c]
        nb = min(ncodeunits(s), max_b)
        p = _shm_table_cell_ptr(b, r, c)
        unsafe_store!(Ptr{Int32}(p), Int32(nb))
        for k in 1:nb
            unsafe_store!(p + Int64(4 + k - 1), codeunit(s, k))
        end
    end
    return true
end

"""
    shm_reader_table_cell!(dst::Vector{UInt8}, b::ShmBridge, row::Int, col::Int) -> Int32

Copy cell `(row, col)` from `b`'s shared-memory table slab into `dst`, returning byte length (`0 B` allocation).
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
    b.rpc_seq += UInt64(1)
    rid = UInt32(b.rpc_seq & UInt64(0xffffffff))
    if rid == UInt32(0)
        b.rpc_seq += UInt64(1)
        rid = UInt32(1)
    end
    return rid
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

"""
    ShmWorkerProcess(pid, cmd, log_path, log_offset, restarts)

Trim-safe supervised worker process descriptor tracking OS `pid`, shell `cmd`,
stderr/stdout `log_path` byte offset, and restart count for [`shm_check_and_restart!`](@ref).
"""
mutable struct ShmWorkerProcess
    pid::Int32
    cmd::String
    log_path::String
    log_offset::Int64
    restarts::Int32
end

ShmWorkerProcess(cmd::String; pid::Int32 = Int32(0), log_path::String = "") =
    ShmWorkerProcess(pid, cmd, log_path, Int64(0), Int32(0))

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
        launch_cmd = isempty(log_path) ?
            ("start /B \"\" " * cmd) :
            ("start /B \"\" " * cmd * " >>" * _platform_shell_quote(log_path) * " 2>&1")
        ccall(:system, Cint, (Cstring,), launch_cmd)
        return Int32(0)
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

function _drain_worker_log_file!(wp::ShmWorkerProcess, lb::LogBuffer)::Nothing
    isempty(wp.log_path) && return nothing
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), wp.log_path, "rb")
    fp == C_NULL && return nothing
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(0), Cint(2))
    sz = Int64(ccall(:ftell, Clong, (Ptr{Cvoid},), fp))
    if sz <= wp.log_offset
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
        return nothing
    end
    to_read = Int(min(sz - wp.log_offset, Int64(1_048_576)))
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(wp.log_offset), Cint(0))
    buf = Vector{UInt8}(undef, to_read)
    nread = Int(GC.@preserve buf ccall(:fread, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                                        pointer(buf), Csize_t(1), Csize_t(to_read), fp))
    ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    nread <= 0 && return nothing
    wp.log_offset += Int64(nread)

    start_i = 1
    @inbounds for i in 1:nread
        if buf[i] == UInt8('\n')
            end_i = (i > start_i && buf[i - 1] == UInt8('\r')) ? (i - 2) : (i - 1)
            if end_i >= start_i
                capped = min(end_i, start_i + 511)
                push_log_line!(lb, String(buf[start_i:capped]))
            end
            start_i = i + 1
        end
    end
    if start_i <= nread
        end_i = (buf[nread] == UInt8('\r')) ? (nread - 1) : nread
        if end_i >= start_i
            capped = min(end_i, start_i + 511)
            push_log_line!(lb, String(buf[start_i:capped]))
        end
    end
    return nothing
end

"""
    shm_check_and_restart!(wp::ShmWorkerProcess, lb::LogBuffer; max_restarts = 3, bridge = nothing) -> Bool

Drain any new lines from `wp.log_path` into `lb` via `libc` I/O and, if `wp.pid` is no longer
alive and `wp.restarts < max_restarts`, reset any odd RPC response seqlock parity on `bridge`
(when provided) and relaunch `wp.cmd` (`--trim=safe`).
"""
function shm_check_and_restart!(wp::ShmWorkerProcess, lb::LogBuffer;
                                max_restarts::Int = 3,
                                bridge::Union{Nothing, ShmBridge} = nothing)::Bool
    _drain_worker_log_file!(wp, lb)
    if !_shm_pid_alive(wp.pid) && Int(wp.restarts) < max_restarts && !isempty(wp.cmd)
        bridge !== nothing && _shm_heal_rpc_resp_seq!(bridge)
        wp.pid = _shm_launch_supervised(wp.cmd, wp.log_path)
        wp.restarts += Int32(1)
        return true
    end
    return false
end
