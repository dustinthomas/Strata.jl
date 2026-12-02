# Build a standalone native Strata ShmWorkbench executable using `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_shm_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone Strata ShmWorkbench binary", ("examples", "shm_workbench.jl"), "strata_shm_workbench")
