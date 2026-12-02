# Build a standalone native executable using Julia 1.12's experimental `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone binary", ("examples", "demo.jl"), "strata_demo")
