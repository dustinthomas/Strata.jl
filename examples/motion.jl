using Strata
include("motion/dock.jl")

function build_motion!(list, app, ui, w, h, metrics)
    now = time_ns()
    dt = min(Float32(now - app.last_ns) * 1f-9, 1f0 / 30f0)
    app.last_ns = now
    dock_frame!(list, app, ui, w, h, dt)
    return nothing
end

function (@main)(args::Vector{String})::Cint
    config = AppConfig(title = "Strata motion", width = 840, height = 560,
                       backend = BACKEND_GL, idle_wait = true)
    return run_app!(MotionDock(), build_motion!; config, args)
end
