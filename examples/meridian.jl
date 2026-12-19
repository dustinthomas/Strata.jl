using Strata
include("meridian/dashboard.jl")

function (@main)(args::Vector{String})::Cint
    config = AppConfig(title = "Meridian | Solar production", width = 1440, height = 900,
                       backend = BACKEND_GL, idle_wait = true, drawlist_cap = 16384)
    return run_app!(Meridian(), build_meridian!; config, args)
end
