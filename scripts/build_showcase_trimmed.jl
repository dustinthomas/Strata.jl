# Build a standalone native Complete Platform Showcase executable using Julia 1.12's `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_showcase_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone Complete Platform Showcase binary", ("examples", "showcase.jl"), "strata_showcase")
