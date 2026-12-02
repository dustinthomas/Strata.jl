# Build a standalone native Vacuum Units & Gauge Utility executable using Julia 1.12's `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_vtools_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone Vacuum Tools binary", ("examples", "vacuum_tools.jl"), "strata_vtools")
