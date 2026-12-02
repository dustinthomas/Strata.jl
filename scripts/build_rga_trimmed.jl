# Build a standalone native RGA Spectrum Analyzer executable using Julia 1.12's `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_rga_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone RGA binary", ("examples", "rga_viewer.jl"), "strata_rga")
