# Build a standalone native dark-mode probe executable using Julia 1.12's `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_dark_mode_probe.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone dark-mode probe", ("test", "trim_probe_dark_mode.jl"), "strata_dark_mode_probe")
