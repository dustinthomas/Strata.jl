# Thin trim-safe @main entrypoint for the Strata RGA Spectrum Analyzer.

using Strata

include("rga/rga_app.jl")

function (@main)(args::Vector{String})::Cint
    dir = _rga_default_dir()
    for a in args
        if startswith(a, "--dir=")
            dir = String(SubString(a, 7))
        end
    end
    app = RGAAppState(dir)
    cfg = AppConfig(
        title = "Strata — RGA Spectrum Analyzer",
        width = 1400,
        height = 860,
        vsync = true,
        idle_wait = false,
        backend = BACKEND_GL,
        frames = 20
    )
    return run_app!(app, build_rga_frame!; config = cfg, args = args)
end
