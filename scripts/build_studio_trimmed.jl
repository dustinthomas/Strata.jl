# Build a standalone native Strata Studio / Inspector executable using `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_studio_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone Strata Studio binary", ("examples", "studio_inspector.jl"), "strata_studio")
