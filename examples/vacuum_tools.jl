# Thin trim-safe @main entrypoint for the Strata Vacuum Units & Gauge Range Utility.

using Strata

include("vacuum_tools/vtools_app.jl")

function (@main)(args::Vector{String})::Cint
    app = VToolsAppState()
    cfg = AppConfig(
        title = "Strata — Vacuum Units & Gauge Utility",
        width = 1280,
        height = 800,
        vsync = true,
        idle_wait = false,
        backend = BACKEND_GL,
        frames = 20
    )
    return run_app!(app, build_vtools_frame!; config = cfg, args = args)
end
