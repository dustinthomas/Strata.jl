# Build a standalone native Vacuum Telemetry Monitor executable using Julia 1.12's `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_vacuum_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone Vacuum Monitor binary", ("examples", "vacuum_monitor.jl"), "strata_vacuum")
