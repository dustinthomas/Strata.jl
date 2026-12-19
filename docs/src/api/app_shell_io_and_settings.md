# App Shell, I/O & Settings

Application lifecycle ([`AppConfig`](@ref), [`run_app!`](@ref), [`run_live!`](@ref), [`stop_live!`](@ref), [`LiveHandle`](@ref), [`AppMetrics`](@ref)), trim-safe INI [`SettingsStore`](@ref), non-blocking [`IOPollEndpoint`](@ref) (TCP/UDP/Serial), and built-in [`Strata.DemoState`](@ref) scenes.

```@docs
Strata.DemoState
run_live!
```

```@autodocs
Modules = [Strata]
Private = false
Pages = ["src/settings.jl", "src/io_poll.jl", "src/app_shell.jl", "src/demo_scenes.jl"]
```

## Share an application font atlas

If your app measures text before opening a window, give [`AppConfig`](@ref)
the same [`SDFFontAtlas`](@ref). This keeps glyph advances and bearings
consistent between layout and rendering, even at a custom bake size.

```julia
atlas = load_sdf_font(default_system_font_path(); base_px = 48, atlas_size = 2048)
width = measure_text_width(atlas, "Equipment", 19f0)
config = AppConfig(; atlas, backend = BACKEND_GL)
run_app!(state, render!; config)
```

CPU, tiled CPU, OpenGL and managed windows reuse the supplied atlas.
The shell skips font discovery and baking, even if you pass `--font`,
`--mono-font` or `--bold-font`. Omit `atlas` to use the normal font paths.
