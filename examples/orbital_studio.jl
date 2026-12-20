# Run with julia --project=. examples/orbital_studio.jl
include("orbital_studio/studio.jl")

function (@main)(args::Vector{String})::Cint
    config = AppConfig(title = "Strata - Orbital Studio", width = 1680, height = 1020,
                       backend = BACKEND_GL, idle_wait = false, drawlist_cap = 65536)
    backend = "--backend=cpu" in args || "--backend=tiled" in args ? "CPU" : "OPENGL"
    return run_app!(StudioApp(1, backend), desktop_studio_frame!;
                    step_fn = step_studio!, config = config, args = args)
end
