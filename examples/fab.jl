using Strata
include("fab/tables.jl")

function (@main)(args::Vector{String})::Cint
    config = AppConfig(title = "Fab operations", width = 1240, height = 900,
                       backend = BACKEND_GL, idle_wait = true, drawlist_cap = 16384)
    return run_app!(FabApp("--dark" in args), build_fab!; config, args)
end
