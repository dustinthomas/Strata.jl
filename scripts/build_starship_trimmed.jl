# Build a standalone native Starship Console executable using Julia 1.12's `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_starship_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone Starship Console binary", ("examples", "starship_console.jl"), "strata_starship")
