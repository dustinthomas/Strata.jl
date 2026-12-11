# Thin trim-safe @main entrypoint for the Strata Glassmorphism Starship Console.

using Strata

include("starship_console/console_app.jl")

function (@main)(args::Vector{String})::Cint
    app = StarshipConsoleState()
    cfg = AppConfig(
        title = "Strata — Starship Console",
        width = 1280,
        height = 800,
        vsync = true,
        idle_wait = false,
        backend = BACKEND_GL,
        frames = 20,
        drawlist_cap = 32768,
    )
    start_steps = app.step_count
    rc = run_app!(app, build_starship_frame!; config = cfg, step_fn = step_starship_console!, args = args)
    if "--headless" in args
        delta = app.step_count - start_steps
        Strata._app_print_kv_i("sim_steps_delta=", delta)
        parsed = Strata.parse_app_args(cfg, args)
        (rc == Cint(0) && delta < Int64(parsed.frames)) && return Cint(1)
    end
    return rc
end
