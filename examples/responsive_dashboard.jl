# julia --project=. examples/responsive_dashboard.jl
using Strata
include("responsive/dashboard.jl")

function (@main)(args::Vector{String})::Cint
    config = AppConfig(title = "Relay | Cooling loop", width = 1440, height = 900,
                       backend = BACKEND_GL, drawlist_cap = 32768)
    return run_app!(RelayDashboard(), build_relay!; config, args, step_fn = step_relay!)
end
