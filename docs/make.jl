using Documenter
using Strata
using Strata.Dev
using Strata.Shm

include(joinpath(@__DIR__, "gallery", "generate_pages.jl"))

const PRETTY_URLS = get(ENV, "CI", "false") == "true"
const GALLERY_PAGES = generate_gallery_pages!(; prettyurls = PRETTY_URLS)

DocMeta.setdocmeta!(Strata, :DocTestSetup, :(using Strata, Strata.Dev, Strata.Shm); recursive = true)

makedocs(
    sitename = "Strata.jl",
    modules = [Strata],
    authors = "Dustin Hess and Strata Contributors",
    repo = Documenter.Remotes.GitHub("dustinthomas", "Strata.jl"),
    checkdocs = :exports,
    doctest = true,
    warnonly = false,
    format = Documenter.HTML(
        prettyurls = PRETTY_URLS,
        canonical = "https://dustinthomas.github.io/Strata.jl/stable",
        edit_link = "master",
        assets = ["assets/custom.css", "assets/custom.js"],
        size_threshold = nothing,
        size_threshold_warn = nothing,
    ),
    pages = [
        "Home" => "index.md",
        "Gallery" => [
            "Showcase Gallery" => "gallery/index.md",
            "Live Meridian (WebAssembly)" => "demos/meridian/index.md",
            "Meridian site inspection (desktop)" => "demos/meridian/inspection.md",
            "Comparison: Strata vs. Other UI Frameworks" => "comparison.md",
            "Live Pelagic (WebAssembly)" => "demos/pelagic/index.md",
            "Live Flux (WebAssembly)" => "demos/flux/index.md",
            "Live Orbital Studio (WebAssembly)" => "demos/orbital_studio/index.md",
            "Live Element Viewer (WebAssembly)" => "demos/element_viewer/index.md",
            GALLERY_PAGES...,
        ],
        "User Manual" => [
            "Getting Started" => "getting_started.md",
            "Live Editing from the REPL" => "guides/live_editing.md",
            "Windows Setup" => "windows_setup.md",
            "Windows Standalone Demos" => "windows_demos.md",
            "Layout & Widgets" => "guides/layout_and_widgets.md",
            "Theming & Design Tokens" => "guides/theming_and_styles.md",
            "Glassmorphism" => "guides/glassmorphism.md",
            "GPU Command Export" => "guides/gpu_command_export.md",
            "CPU Raster Layer Cache" => "guides/layer_cache.md",
            "Plots, Heatmaps & Data UI" => "guides/plots_and_data.md",
            "Docking & Multi-Window" => "guides/docking_and_multiwindow.md",
            "Native AOT & ShmBridge" => "guides/aot_and_shm_bridge.md",
            "Compiling to WebAssembly" => "guides/wasm.md",
            "Engineer Dev Mode & Studio" => "guides/dev_mode_and_studio.md",
            "Bundled Examples" => "examples.md",
            "Feature Catalog" => "reference.md",
        ],
        "Developer Guide" => [
            "Architecture & Internals" => "dev/architecture.md",
            "Invariants & Testing" => "dev/invariants_and_testing.md",
            "UI & Layout Guardrails" => "dev/ui_guardrails.md",
            "Contributing with AI Agents" => "dev/contributing_with_agents.md",
            "Extending Strata" => "dev/extending.md",
        ],
        "API Reference" => [
            "Primitives & DrawList" => "api/primitives_and_drawlist.md",
            "Fonts & Rendering Backends" => "api/fonts_and_rendering.md",
            "Layout & State" => "api/layout_and_state.md",
            "Widgets, Controls & Chrome" => "api/widgets_and_controls.md",
            "Plots, Heatmaps & Desktop UI" => "api/plots_and_data.md",
            "Docking, Platform & Windows" => "api/desktop_docking_and_windows.md",
            "App Shell, I/O & Settings" => "api/app_shell_io_and_settings.md",
            "Shared-Memory Bridge" => "api/shm_bridge.md",
            "Dev Mode & Visual Designer" => "api/dev_mode_and_designer.md",
        ],
    ],
)

deploydocs(
    repo = "github.com/dustinthomas/Strata.jl.git",
    devbranch = "master",
    # stable -> newest release, v#.# -> latest patch per minor (0.x), dev -> master
    versions = ["stable" => "v^", "v#.#", "dev" => "dev"],
    push_preview = false,
    forcepush = true,
)
