# Fonts & Rendering Backends

Signed-distance-field font atlases ([`SDFFontAtlas`](@ref), [`load_sdf_font`](@ref)), CPU [`Framebuffer`](@ref), cached CPU [`LayerCache`](@ref) / [`execute_cached!`](@ref) / [`RetainedLayer`](@ref), multi-threaded [`TileWork`](@ref), OpenGL 3.3 Core [`GLBackend`](@ref), and [`export_png`](@ref).

```@autodocs
Modules = [Strata]
Private = false
Pages = ["src/font.jl", "src/font_atlas.jl", "src/ttf_atlas.jl", "src/rasterizer.jl", "src/tiled_rasterizer.jl", "src/layer_cache.jl", "src/gpu_shaders.jl", "src/gl_backend.jl", "src/gpu_export.jl", "src/png_export.jl", "src/png_decode.jl"]
```
