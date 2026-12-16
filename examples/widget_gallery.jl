# Thin trim-safe @main entrypoint for the Strata Interactive Widget Gallery.

using Strata

include("gallery/gallery_app.jl")

function (@main)(args::Vector{String})::Cint
    app = GalleryAppState()
    for a in args
        if startswith(a, "--tab=")
            v = tryparse(Int32, SubString(a, 7))
            v !== nothing && (app.active_tab = clamp(v, Int32(1), Int32(5)))
        elseif a == "--headless"
            app.headless_menu_smoke = true
        end
    end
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
