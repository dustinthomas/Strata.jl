# Build a standalone native ParticleLife 2D Simulation executable using Julia 1.12's `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_plife_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone ParticleLife binary", ("examples", "particle_life.jl"), "strata_plife")
