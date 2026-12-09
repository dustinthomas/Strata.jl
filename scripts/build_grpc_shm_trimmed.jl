# Build a standalone native Strata gRPC + ShmBridge viewer executable using `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_grpc_shm_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe(
    "trimmed standalone Strata gRPC + ShmBridge viewer",
    ("examples", "grpc_shm_viewer", "viewer.jl"),
    "strata_grpc_viewer",
)
