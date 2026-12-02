# Build a standalone native PNG decoder probe using Julia 1.12's experimental `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_png_probe_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed PNG probe binary", ("test", "trim_png_probe.jl"), "strata_png_probe")
