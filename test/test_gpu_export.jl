# GPU Command Export & Portable Shaders test umbrella (ADR-0016, tracking issue #84).
using Test
using Strata

@testset "GPU Command Export (ADR-0016)" begin
    include(joinpath(@__DIR__, "gpu_export", "test_shaders.jl"))
    include(joinpath(@__DIR__, "gpu_export", "test_format.jl"))
    include(joinpath(@__DIR__, "gpu_export", "test_roundtrip.jl"))
    include(joinpath(@__DIR__, "gpu_export", "test_public_api.jl"))
end
