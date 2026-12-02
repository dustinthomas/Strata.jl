# Thin trim-safe @main entrypoint for the Strata Live Vacuum Telemetry Monitor.

using Strata

include("vacuum/vacuum_app.jl")

function _vacuum_headless_step!(app::VacuumAppState, input::InputState, dt::Float32, w::Float32, h::Float32)::Nothing
    step_vacuum_sample!(app.bridge, app.ctrl, 0.05)
    return nothing
end

function _vacuum_interactive_step!(app::VacuumAppState, input::InputState, dt::Float32, w::Float32, h::Float32)::Nothing
    step_vacuum_interactive!(app, dt)
    return nothing
end

function (@main)(args::Vector{String})::Cint
    app = VacuumAppState()
    cfg = AppConfig(
        title = "Strata — Vacuum Telemetry Monitor",
        width = 1400,
        height = 860,
        vsync = true,
        idle_wait = false,
        backend = BACKEND_GL,
        frames = 20
    )
    if "--headless" in args
        s0, _, _ = acquire_latest!(app.bridge)
        start_seq = s0.sample_seq
        rc = run_app!(app, build_vacuum_frame!; config = cfg, step_fn = _vacuum_headless_step!, args = args)
        s1, _, _ = acquire_latest!(app.bridge)
        delta = s1.sample_seq - start_seq
        Strata._app_print_kv_i("sim_steps_delta=", delta)
        parsed = Strata.parse_app_args(cfg, args)
        (rc == Cint(0) && delta < Int64(parsed.frames)) && return Cint(1)
        return rc
    end
    return run_app!(app, build_vacuum_frame!; config = cfg, step_fn = _vacuum_interactive_step!, args = args)
end
