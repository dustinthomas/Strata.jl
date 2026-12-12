# Thin trim-safe @main entrypoint for Strata ShmWorkbench (M9-S4).
# Auto-spawns stock-Julia worker (examples/shm_worker.jl) or attaches via --shm=<name>.

using Strata
using Strata.Shm

include("shm_workbench/workbench_app.jl")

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

    shm_arg, no_spawn, with_worker, sim_tok, dump_path, sim_timeout_s, min_steps = _wb_parse_flags(args)
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 256, tex_w = 128, tex_h = 128, log_cap_bytes = 8192, cmd_ring_cap = 64)
    labels = ["Trace A", "Trace B"]
    colors = [rgba(56, 189, 248), rgba(251, 146, 60)]

    owns_host = isempty(shm_arg)
    shm_name = owns_host ? ("/strata_wb_" * string(getpid())) : shm_arg
    host = owns_host ? shm_create(shm_name, spec; series_labels = labels, series_colors = colors) :
                       shm_attach(shm_name; series_labels = labels, series_colors = colors)

    app = ShmWorkbenchAppState(host; owns_host = owns_host)
    sim_id = isempty(sim_tok) ? Int32(-1) : wb_parse_sim_token(sim_tok)
    if sim_id >= Int32(0)
        wb_apply_ui_sim!(app, sim_id)
    end
    spawned = false
    safe_dump = wb_safe_dump_path(dump_path)
    extra = isempty(safe_dump) ? "" : ("--dump=" * safe_dump)
    # The Strata project stays the default so a missing worker Manifest cannot
    # slow the wave smoke test. After `Pkg.instantiate()`, spawn in that env so
    # the first Lorenz/Gray-Scott/spectrum switch reuses its precompile cache.
    worker_project = wb_worker_project(isfile(joinpath("examples", "shm_worker_env", "Manifest.toml")))
    if owns_host && !no_spawn && (!cfg.headless || with_worker)
        spawned = shm_spawn_worker("examples/shm_worker.jl", shm_name; project_dir = worker_project, extra_args = extra)
        app.status_msg = spawned ? "Spawned stock-Julia worker" : "Worker spawn failed"
    elseif cfg.headless && !with_worker
        app.status_msg = "Headless zero-alloc smoke mode"
    end

    try
        if sim_id >= Int32(0)
            wb_flush_sim_cmds!(app)
        end
        if cfg.headless && with_worker
            # Default wave attach stays on the original 12s budget. A named --sim
            # waits until the worker echoes that id (and --min-steps) so the first
            # heavy-package compile can finish before the frame gate.
            budget_s = isempty(sim_tok) ? 12.0 : (sim_timeout_s > 0.0 ? sim_timeout_s : 12.0)
            limit = UInt64(round(budget_s * 1.0e9))
            t0 = time_ns()
            while (time_ns() - t0) < limit
                shm_acquire!(host) && (app.frames_received += Int64(1))
                shm_drain_logs!(host, app.log_buf)
                sim_ok = true
                if app.sim > Int32(0)
                    sc = shm_reader_scalars(host)
                    sim_ok = length(sc) >= 8 && abs(sc[8] - Float64(app.sim)) < 0.5
                end
                steps_ok = min_steps <= Int64(0) || shm_reader_meta(host).step_count >= min_steps
                app.frames_received >= Int64(2) && sim_ok && steps_ok && break
                Strata._shm_sleep_us(UInt32(20_000))
            end
        end
        rc = run_app!(app, build_shm_workbench_frame!; config = cfg, step_fn = step_shm_workbench!, args = args)
        if cfg.headless && with_worker
            @ccall printf("worker_frames_received=%lld\n"::Cstring; Clonglong(app.frames_received)::Clonglong)::Cint
            if sim_id >= Int32(0)
                sc = shm_reader_scalars(host)
                sid = length(sc) >= 8 ? sc[8] : -1.0
                @ccall printf("worker_sim=%g\n"::Cstring; sid::Cdouble)::Cint
                @ccall printf("worker_steps=%lld\n"::Cstring; Clonglong(shm_reader_meta(host).step_count)::Clonglong)::Cint
            end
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
