using Test
using TOML
using Pkg.Types: semver_spec
using Strata

# Mutation runs point these at a scratch copy. Unset, they are the real sources.
include(get(ENV, "STRATA_SHM_WORKBENCH_SRC", joinpath(@__DIR__, "..", "examples", "shm_workbench", "workbench_app.jl")))
include(get(ENV, "STRATA_SHM_WORKER_SRC", joinpath(@__DIR__, "..", "examples", "shm_worker.jl")))

# Pkg.test sets JULIA_LOAD_PATH to the test env and drops stdlib. The stock
# worker imports LinearAlgebra, which stays out of the root project.
_wb_stdlib_env(body::Function) = withenv("JULIA_LOAD_PATH" => nothing) do
    return body()
end

# Split into three standalone-runnable shards (unit -> solvers -> supervision) so
# pure-logic checks and mutants run without subprocess/solver overhead while the
# umbrella preserves the full 17-testset suite under test/runtests.jl.
include("test_shm_example_unit.jl")
include("test_shm_example_solvers.jl")
include("test_shm_example_supervision.jl")
