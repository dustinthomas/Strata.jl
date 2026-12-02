# Thin trim-safe @main entrypoint for the Strata Vacuum & Thermal Process HMI.

using Strata

include("process_hmi/hmi_app.jl")

function _hmi_step!(app::ProcessHMIAppState, input::InputState, dt::Float32, w::Float32, h::Float32)::Nothing
    if !poll_hmi_io!(app)
        eff_dt = Float64(clamp(dt, 0.004f0, 0.05f0)) * Float64(clamp(app.sim_speed, 0.1f0, 5.0f0))
        step_hmi!(app.bridge, app.ctrl, eff_dt)
    end
    return nothing
end

function _parse_udp_port_arg(args::Vector{String})::UInt16
    for a in args
        if startswith(a, "--udp-port=")
            v = tryparse(Int, SubString(a, 12))
            v !== nothing && v > 0 && v <= 65535 && return UInt16(v)
        end
    end
    return UInt16(0)
end

function (@main)(args::Vector{String})::Cint
    udp_port = _parse_udp_port_arg(args)
    app = ProcessHMIAppState(; udp_port = udp_port)
    cfg = AppConfig(
        title = "Strata — Vacuum & Thermal Process Workstation HMI",
        width = 1380,
        height = 880,
        vsync = true,
        idle_wait = false,
        backend = BACKEND_GL,
        frames = 20
    )
    s0, _, _ = acquire_latest!(app.bridge)
    start_steps = s0.step_count
    rc = run_app!(app, build_hmi_frame!; config = cfg, step_fn = _hmi_step!, args = args, dev_slot_scene = app.dev_slot_scene)
    io_close!(app.udp_ep)
    if "--headless" in args
        s1, _, _ = acquire_latest!(app.bridge)
        delta = s1.step_count - start_steps
        Strata._app_print_kv_i("sim_steps_delta=", delta)
        parsed = Strata.parse_app_args(cfg, args)
        (rc == Cint(0) && delta < Int64(parsed.frames)) && return Cint(1)
    end
    return rc
end
