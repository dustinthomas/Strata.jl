# Build a standalone native Process HMI executable using Julia 1.12's `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_hmi_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone Process HMI binary", ("examples", "process_hmi.jl"), "strata_hmi")
