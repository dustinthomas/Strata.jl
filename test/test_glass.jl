# Glassmorphism test umbrella (ADR-0015, tracking issue #54).
#
# Later PRs of the stack add files under test/glass/ and one include line here, so test/runtests.jl
# and the shard include-count guards only ever see this single file.
using Test
using Strata

@testset "Glassmorphism (ADR-0015)" begin
    include(joinpath(@__DIR__, "glass", "test_commands.jl"))
    include(joinpath(@__DIR__, "glass", "test_gradients.jl"))
    include(joinpath(@__DIR__, "glass", "test_shadow_cpu.jl"))
    include(joinpath(@__DIR__, "glass", "test_shadow_gl.jl"))
    include(joinpath(@__DIR__, "glass", "test_rounded_clip.jl"))
    include(joinpath(@__DIR__, "glass", "test_backdrop_blur.jl"))
    include(joinpath(@__DIR__, "glass", "test_glass_api.jl"))
    include(joinpath(@__DIR__, "glass", "test_panel_paint.jl"))
end
