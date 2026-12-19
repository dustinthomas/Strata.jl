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

## Reuse typography across widgets and plots

Define a style once in logical pixels. The same font, tracking and line height
apply when measuring a title, laying out a validation message and aligning
a label in a custom plot.

```julia
caption = TextStyle(15f0; font = FONT_BOLD, tracking = 0.6f0,
                    line_height = 22f0, align = TEXT_TOP_END)
ui_label!(ui, "Pressure", caption)
ui_text_wrapped!(ui, "Select a valid measurement range.", caption; width = 180f0)
width = measure_text_width(ui.atlas, "Pressure", caption)
draw_sdf_text!(list, ui.atlas, Rect(0f0, 0f0, 180f0, 22f0),
               "Pressure", caption, ui.theme.text)
```

Use `FONT_REGULAR`, `FONT_MONO` or `FONT_BOLD` to select the atlas face.
Tracking adds space between glyphs within each line. No extra gap follows
the last glyph. The rectangle overload aligns one line inside the box and
returns its ending x coordinate. Supply a box wide enough for the text.
The original keyword-based widget calls retain their existing defaults.

## Reference

```@autodocs
Modules = [Strata]
Private = false
Pages = ["src/font.jl", "src/font_atlas.jl", "src/ttf_atlas.jl", "src/rasterizer.jl", "src/tiled_rasterizer.jl", "src/layer_cache.jl", "src/gpu_shaders.jl", "src/gl_backend.jl", "src/gpu_export.jl", "src/png_export.jl", "src/png_decode.jl"]
```

## Prepare an atlas before deployment

Run [`bake_atlas`](@ref) on a native build machine with FreeType. Include the
non-ASCII characters your application uses in each language. The built-in
ASCII and engineering symbol sets are always present.

```julia
meta, pixels = bake_atlas(default_system_font_path(), 40, "Café • 24 °C ± 2 µm")
```

Bundle both outputs with your app. The metadata contains typed Julia values
and the pixel vector holds the full row-major 8-bit texture. Keep the pair
together when encoding them in your asset format. At startup, reconstruct
the atlas and share it with the app shell.

```julia
atlas = load_atlas(meta, pixels)
config = AppConfig(; atlas)
```

[`load_atlas`](@ref) requires no files or FreeType. Unbaked characters fall
back to `?` and leave the texture unchanged. The dynamic cache holds up to
512 extra character and font slot pairs. Repeated characters share entries.
Omit unused faces with `mono_path = ""` or `bold_path = ""` when baking.
Static targets that also need to exclude the native pager from compiled
drawing code can overlay `Strata._glyph_paging_enabled()` to return `false`.
