"""
    StrataDemos

Standalone PackageCompiler application wrapper for the 8 Strata example apps:
`gallery`, `studio`, `hmi`, `demo`, `rga`, `vacuum`, `vtools`, and `plife`.
Each example is included inside an isolated submodule so its `(@main)` entrypoint
lives cleanly alongside the others without modifying `examples/*.jl`.
"""
module StrataDemos

const _EXAMPLES_DIR = normpath(joinpath(@__DIR__, "..", "..", "..", "..", "examples"))

module GalleryApp
    include(joinpath(@__DIR__, "..", "..", "..", "..", "examples", "widget_gallery.jl"))
end

module StudioApp
    include(joinpath(@__DIR__, "..", "..", "..", "..", "examples", "studio_inspector.jl"))
end

module HMIApp
    include(joinpath(@__DIR__, "..", "..", "..", "..", "examples", "process_hmi.jl"))
end

module DemoApp
    include(joinpath(@__DIR__, "..", "..", "..", "..", "examples", "demo.jl"))
end

module RGAApp
    include(joinpath(@__DIR__, "..", "..", "..", "..", "examples", "rga_viewer.jl"))
end

module VacuumApp
    include(joinpath(@__DIR__, "..", "..", "..", "..", "examples", "vacuum_monitor.jl"))
end

module VToolsApp
    include(joinpath(@__DIR__, "..", "..", "..", "..", "examples", "vacuum_tools.jl"))
end

module PLifeApp
    include(joinpath(@__DIR__, "..", "..", "..", "..", "examples", "particle_life.jl"))
end

function _run_demo_main(fn::F)::Cint where {F}
    args = String[String(a) for a in Base.ARGS]
    try
        return Cint(fn(args))
    catch
        Base.invokelatest(Base.display_error, Base.current_exceptions())
        return Cint(1)
    end
end

julia_main_gallery()::Cint = _run_demo_main(GalleryApp.main)
julia_main_studio()::Cint  = _run_demo_main(StudioApp.main)
julia_main_hmi()::Cint     = _run_demo_main(HMIApp.main)
julia_main_demo()::Cint    = _run_demo_main(DemoApp.main)
julia_main_rga()::Cint     = _run_demo_main(RGAApp.main)
julia_main_vacuum()::Cint  = _run_demo_main(VacuumApp.main)
julia_main_vtools()::Cint  = _run_demo_main(VToolsApp.main)
julia_main_plife()::Cint   = _run_demo_main(PLifeApp.main)

end # module StrataDemos
