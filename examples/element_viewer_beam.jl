# Thin `--trim=safe` @main entrypoint for Strata Element Viewer + Electron Beam Variant.
# Auto-spawns the untrimmed NeXLCore worker (`examples/element_viewer_beam/worker/beam_worker.jl`)
# unless `--no-spawn` or `--headless` (without `--with-worker`) is passed.

using Strata
using Strata.Shm

include("element_viewer_beam/beam_app.jl")

function _beam_parse_flags(args::Vector{String})
    shm_name = ""
    attach_only = false
    no_spawn = false
    with_worker = false
    start_tab = BEAM_TAB_TABLE
    element_z = Int32(29)
    energy_kev = 20.0
    worker_timeout_s = 25.0
    for a in args
        if startswith(a, "--shm=")
            shm_name = String(SubString(a, 7))
        elseif a == "--attach"
            attach_only = true
        elseif a == "--no-spawn"
            no_spawn = true
        elseif a == "--with-worker"
            with_worker = true
        elseif a == "--tab=beam"
            start_tab = BEAM_TAB_BEAM
        elseif a == "--tab=table"
            start_tab = BEAM_TAB_TABLE
        elseif startswith(a, "--element=")
            v = tryparse(Int32, SubString(a, 11))
            v !== nothing && (element_z = clamp(v, Int32(1), Int32(118)))
        elseif startswith(a, "--kev=")
            v = tryparse(Float64, SubString(a, 7))
            v !== nothing && (energy_kev = clamp(v, BEAM_MIN_KEV, BEAM_MAX_KEV))
        elseif startswith(a, "--worker-timeout-s=")
            v = tryparse(Float64, SubString(a, 20))
            v !== nothing && (worker_timeout_s = max(v, 1.0))
        end
    end
    return (shm_name, attach_only, no_spawn, with_worker, start_tab, element_z, energy_kev, worker_timeout_s)
end

function _beam_open_host(shm_arg::String, attach_only::Bool)::Tuple{ShmBridge, Bool}
    spec = beam_shm_spec()
    if attach_only
        name = isempty(shm_arg) ? "/strata_evb_custom" : shm_arg
        try
            return (shm_attach(name), false)
        catch
            h, _ = shm_create_inmemory(spec)
            return (h, false)
        end
    end
    name = isempty(shm_arg) ? ("/strata_evb_" * string(getpid())) : shm_arg
    try
        return (shm_create(name, spec), true)
    catch
        h, _ = shm_create_inmemory(spec)
        return (h, false)
    end
end

function _beam_parse_stale_shm_pid(name::String)::Int32
    startswith(name, "strata_evb_") || return Int32(0)
    rest = SubString(name, 12)
    isempty(rest) && return Int32(0)
    for i in 1:ncodeunits(rest)
        b = codeunit(rest, i)
        (b >= UInt8('0') && b <= UInt8('9')) || return Int32(0)
    end
    pid = tryparse(Int32, rest)
    return (pid !== nothing && pid > Int32(0)) ? pid : Int32(0)
end

function _beam_cleanup_stale_shm!()::Nothing
    Sys.islinux() || return nothing
    isdir("/dev/shm") || return nothing
    self_pid = Int32(getpid())
    entries = try
        readdir("/dev/shm")
    catch
        return nothing
    end
    for entry in entries
        pid = _beam_parse_stale_shm_pid(entry)
        (pid > Int32(0) && pid != self_pid) || continue
        if !Strata._shm_pid_alive(pid)
            ccall(:shm_unlink, Cint, (Cstring,), "/" * entry)
        end
    end
    return nothing
end

function _beam_worker_cmd(julia_exe::String, worker_dir::String, worker_script::String, shm_name::String)::String
    qexe = Strata._platform_shell_quote(julia_exe)
    qdir = Strata._platform_shell_quote(worker_dir)
    qscr = Strata._platform_shell_quote(worker_script)
    qshm = Strata._platform_shell_quote("--shm=" * shm_name)
    qpid = "--parent-pid=" * string(getpid())
    return "exec " * qexe * " --startup-file=no --project=" * qdir * " " * qscr * " " * qshm * " " * qpid
end

function (@main)(args::Vector{String})::Cint
    base = AppConfig(
        title = "Strata — Element Viewer (Electron Beam)",
        width = 1440,
        height = 900,
        vsync = true,
        idle_wait = false,
        backend = BACKEND_GL,
        frames = 20,
    )
    cfg = isempty(args) ? base : parse_app_args(base, args)
    if cfg.show_help
        return run_app!(nothing, (l, s, u, w, h, m) -> nothing; config = cfg, args = args)
    end

    shm_arg, attach_only, no_spawn, with_worker, start_tab, element_z, energy_kev, worker_timeout_s = _beam_parse_flags(args)
    _beam_cleanup_stale_shm!()
    shm_name = isempty(shm_arg) ? (attach_only ? "/strata_evb_custom" : ("/strata_evb_" * string(getpid()))) : shm_arg
    host, owns_host = _beam_open_host(shm_arg, attach_only)
    if owns_host
        atexit(() -> host.is_open && shm_close!(host))
    end

    app = ElementViewerBeamState(host; owns_host = owns_host, active_tab = start_tab,
                                 selected = element_z, energy_kev = energy_kev)
    worker_dir = normpath(joinpath(@__DIR__, "element_viewer_beam", "worker"))
    worker_script = joinpath(worker_dir, "beam_worker.jl")
    manifest_ok = isfile(joinpath(worker_dir, "Manifest.toml"))
    julia_exe = get(ENV, "STRATA_JULIA_EXE", "julia")
    spawned = false
    if owns_host && !no_spawn && (!cfg.headless || with_worker)
        if !manifest_ok
            app.worker_missing_manifest = true
            push_log_line!(app.log_buf, "Worker env not instantiated: run Pkg.instantiate() in " * worker_dir)
        else
            cmd = _beam_worker_cmd(julia_exe, worker_dir, worker_script, shm_name)
            wp = ShmWorkerProcess(cmd)
            spawned = shm_check_and_restart!(wp, app.log_buf; max_restarts = 4, bridge = host,
                                             backoff_base_s = 0.25, backoff_max_s = 8.0, reset_window_s = 60.0)
            app.worker_proc = wp
        end
    end

    try
        beam_flush_cmds!(app)
        if cfg.headless && with_worker
            limit = UInt64(round(worker_timeout_s * 1.0e9))
            t0 = time_ns()
            while (time_ns() - t0) < limit
                beam_poll_worker!(app)
                app.has_matching_data && app.frames_received >= Int64(2) && break
                Strata._shm_sleep_us(UInt32(25_000))
            end
        end
        return run_app!(app, build_element_viewer_beam_frame!;
                        step_fn = step_element_viewer_beam!, config = cfg, args = args)
    finally
        if owns_host && spawned
            shm_send_cmd!(host, ShmCommand(SHM_CMD_SHUTDOWN))
            t1 = time_ns()
            while (time_ns() - t1) < UInt64(1_500_000_000)
                shm_worker_status(host) == SHM_STATUS_STOPPED && break
                Strata._shm_sleep_us(UInt32(15_000))
            end
        end
        shm_close!(host)
    end
end
