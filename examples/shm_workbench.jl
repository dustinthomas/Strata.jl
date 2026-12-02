# Thin trim-safe @main entrypoint for Strata ShmWorkbench (M9-S4).
# Auto-spawns stock-Julia worker (examples/shm_worker.jl) or attaches via --shm=<name>.

using Strata

include("shm_workbench/workbench_app.jl")

function _wb_parse_flags(args::Vector{String})
    shm_name = ""
    no_spawn = false
    with_worker = false
    for a in args
        if startswith(a, "--shm=")
            shm_name = String(SubString(a, 7))
        elseif a == "--no-spawn"
            no_spawn = true
        elseif a == "--with-worker"
            with_worker = true
        end
    end
    return (shm_name, no_spawn, with_worker)
end

function (@main)(args::Vector{String})::Cint
    base = AppConfig(
        title = "Strata ShmWorkbench (Trimmed UI + Stock Julia Worker)",
        width = 1360,
        height = 840,
        vsync = true,
        idle_wait = false,
        backend = BACKEND_GL,
        frames = 20
    )
    cfg = isempty(args) ? base : parse_app_args(base, args)
    if cfg.show_help
        return run_app!(nothing, (l, s, u, w, h, m) -> nothing; config = cfg, args = args)
    end

    shm_arg, no_spawn, with_worker = _wb_parse_flags(args)
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 256, tex_w = 128, tex_h = 128, log_cap_bytes = 8192, cmd_ring_cap = 64)
    labels = ["Source 1 (x)", "Source 2 (x)"]
    colors = [rgba(56, 189, 248), rgba(251, 146, 60)]

    owns_host = isempty(shm_arg)
    shm_name = owns_host ? ("/strata_wb_" * string(getpid())) : shm_arg
    host = owns_host ? shm_create(shm_name, spec; series_labels = labels, series_colors = colors) :
                       shm_attach(shm_name; series_labels = labels, series_colors = colors)

    app = ShmWorkbenchAppState(host; owns_host = owns_host)
    spawned = false
    if owns_host && !no_spawn && (!cfg.headless || with_worker)
        spawned = shm_spawn_worker("examples/shm_worker.jl", shm_name; project_dir = ".")
        app.status_msg = spawned ? "Spawned stock-Julia worker" : "Worker spawn failed"
    elseif cfg.headless && !with_worker
        app.status_msg = "Headless zero-alloc smoke mode"
    end

    try
        if cfg.headless && with_worker
            # Wait up to 12s for real stock-Julia worker to publish first frames before 0-alloc check
            t0 = time_ns()
            while (time_ns() - t0) < UInt64(12_000_000_000)
                shm_acquire!(host) && (app.frames_received += Int64(1))
                shm_drain_logs!(host, app.log_buf)
                app.frames_received >= Int64(2) && break
                Strata._shm_sleep_us(UInt32(20_000))
            end
        end
        rc = run_app!(app, build_shm_workbench_frame!; config = cfg, step_fn = step_shm_workbench!, args = args)
        if cfg.headless && with_worker
            @ccall printf("worker_frames_received=%lld\n"::Cstring; Clonglong(app.frames_received)::Clonglong)::Cint
        end
        return rc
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
