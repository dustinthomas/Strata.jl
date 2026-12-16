# Thin trim-safe @main entrypoint for the Strata Complete Platform Showcase.

using Strata

include("showcase/showcase_app.jl")

function (@main)(args::Vector{String})::Cint
    app = ShowcaseAppState()
    for a in args
        if startswith(a, "--tab=")
            v = tryparse(Int32, SubString(a, 7))
            v !== nothing && (app.active_tab = clamp(v, Int32(1), Int32(7)))
        elseif a == "--headless"
            app.headless_menu_smoke = true
        end
    end
    cfg = AppConfig(
        title = "Strata — Complete Platform Showcase (M1–M13)",
        width = 1280,
        height = 800,
        vsync = true,
        idle_wait = true,
        backend = BACKEND_GL,
        frames = 20
    )
    return run_app!(app, build_showcase_frame!; step_fn = step_showcase!, config = cfg, args = args)
end
