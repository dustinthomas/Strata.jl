# Thin trim-safe @main entrypoint for the Strata ParticleLife 2D Simulation.

using Strata

include("particle_life/plife_app.jl")

function _plife_step!(app::PLifeAppState, input::InputState, dt::Float32, w::Float32, h::Float32)::Nothing
    step_plife!(app.bridge, app.ctrl, Float64(clamp(dt, 0.004f0, 0.033f0)))
    return nothing
end

function (@main)(args::Vector{String})::Cint
    app = PLifeAppState()
    cfg = AppConfig(
        title = "Strata — Particle Life 2D",
        width = 1280,
        height = 800,
        vsync = true,
        idle_wait = false,
        backend = BACKEND_GL,
        frames = 20,
        drawlist_cap = 32768,
    )
    s0, _, _ = acquire_latest!(app.bridge)
    start_steps = s0.step_count
    x0 = s0.xs[1]
    y0 = s0.ys[1]
    rc = run_app!(app, build_plife_frame!; config = cfg, step_fn = _plife_step!, args = args)
    if "--headless" in args
        s1, _, _ = acquire_latest!(app.bridge)
        delta = s1.step_count - start_steps
        moved = (s1.xs[1] != x0 || s1.ys[1] != y0) ? Int64(1) : Int64(0)
        Strata._app_print_kv_i("sim_steps_delta=", delta)
        Strata._app_print_kv_i("particles_moved=", moved)
        parsed = Strata.parse_app_args(cfg, args)
        (rc == Cint(0) && (delta < Int64(parsed.frames) || moved == Int64(0))) && return Cint(1)
    end
    return rc
end
