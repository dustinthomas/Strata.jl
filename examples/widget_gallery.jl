# Thin trim-safe @main entrypoint for the Strata Interactive Widget Gallery.

using Strata

include("gallery/gallery_app.jl")

function (@main)(args::Vector{String})::Cint
    app = GalleryAppState()
    cfg = AppConfig(
        title = "Strata — Interactive Widget Gallery",
        width = 1280,
        height = 800,
        vsync = true,
        idle_wait = true,
        backend = BACKEND_GL,
        frames = 20
    )
    return run_app!(app, build_gallery_frame!; config = cfg, args = args)
end
