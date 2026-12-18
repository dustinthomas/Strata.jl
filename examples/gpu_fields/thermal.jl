using Strata
include("workbench.jl")

function (@main)(args::Vector{String})::Cint
    config = AppConfig(title = "Strata thermal workbench", width = 880, height = 702,
                       vsync = true, frames = 20)
    app = FieldWorkbench.ThermalPlate()
    app.playing = "--playing" in args
    return run_app!(app, FieldWorkbench.explorer_frame!; config, args)
end
