# Fonts & Rendering Backends

Signed-distance-field font atlases ([`SDFFontAtlas`](@ref), [`load_sdf_font`](@ref)), CPU [`Framebuffer`](@ref), cached CPU [`LayerCache`](@ref) / [`execute_cached!`](@ref) / [`RetainedLayer`](@ref), multi-threaded [`TileWork`](@ref), OpenGL 3.3 Core [`GLBackend`](@ref), and [`export_png`](@ref).

## Align a label with a changing measurement

Center the label's capitals on the row. Reuse its baseline for the number and
unit so their alignment stays fixed when the digits change. Use the same font
options for measuring and drawing.

```julia
baseline = text_baseline_at_center(atlas, 24f0, 16f0; bold = true)
label_y = text_top_at_baseline(atlas, baseline, 16f0)
value_y = text_top_at_baseline(atlas, baseline, 14f0)
draw_sdf_text!(list, atlas, 12f0, label_y, "Flow", 16f0, color; bold = true)
value = "12.8"
width = measure_text_width(atlas, value, 14f0; mono = true)
draw_sdf_text!(list, atlas, 120f0 - width, value_y, value, 14f0, color; mono = true)
draw_sdf_text!(list, atlas, 128f0, value_y, "L/s", 14f0, color)
```

## Reference

```@autodocs
Modules = [Strata]
Private = false
Pages = ["src/font.jl", "src/font_atlas.jl", "src/ttf_atlas.jl", "src/rasterizer.jl", "src/tiled_rasterizer.jl", "src/layer_cache.jl", "src/gpu_shaders.jl", "src/gl_backend.jl", "src/gpu_export.jl", "src/png_export.jl", "src/png_decode.jl"]
```
