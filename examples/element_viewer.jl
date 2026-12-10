# Thin trim-safe @main entrypoint for the Strata Periodic Table Element Viewer.

using Strata

include("element_viewer/element_viewer_app.jl")

function (@main)(args::Vector{String})::Cint
    app = ElementViewerState()
    cfg = AppConfig(
        title = "Strata — Periodic Table Element Viewer",
        width = 1280,
        height = 720,
        vsync = true,
        idle_wait = false,
        backend = BACKEND_GL,
        frames = 20,
    )
    return run_app!(app, build_element_viewer_frame!; step_fn = step_element_viewer!, config = cfg, args = args)
end
