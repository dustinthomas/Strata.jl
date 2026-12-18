module FieldColors

using Strata
using ..ScalarFields

export Scale, FieldImage, finite_range, refresh!, palette_controls!, legend!

struct Scale
    palette::Colormap
    low::Float32
    high::Float32
    missing_color::ColorRGBA

    function Scale(palette::Colormap, low::Real, high::Real,
                   missing_color::ColorRGBA = rgba(255, 0, 180))
        lo, hi = Float32(low), Float32(high)
        isfinite(lo) && isfinite(hi) && lo <= hi || throw(ArgumentError("invalid display range"))
        new(palette, lo, hi, missing_color)
    end
end

function finite_range(grid::GridSnapshot)
    lo, hi = Inf32, -Inf32
    for v in grid.samples
        isfinite(v) || continue
        lo, hi = min(lo, v), max(hi, v)
    end
    return isfinite(lo) ? (lo, hi) : (0f0, 1f0)
end

mutable struct FieldImage
    texture::Texture2D
    colors::Vector{UInt32}
    source::GridSnapshot
    generation::UInt64
    scale::Scale
    lower::SpinBoxState
    upper::SpinBoxState
end

function FieldImage(grid::GridSnapshot, scale::Scale = Scale(CMAP_VIRIDIS, finite_range(grid)...))
    image = FieldImage(Texture2D(size(grid.samples)...), Vector{UInt32}(undef, 1025), grid, 0, scale,
                       SpinBoxState(Float64(scale.low); scientific = true), SpinBoxState(Float64(scale.high); scientific = true))
    refresh!(image, grid, scale)
    return image
end

@inline function sample_color(colors, v::Float32, scale::Scale, inverse::Float64)
    isfinite(v) || return scale.missing_color.argb
    # Do the subtraction in Float64 even for opposite Float32 extremes.
    t = v < scale.low ? 0f0 : v > scale.high ? 1f0 :
        scale.high == scale.low ? 0.5f0 : Float32((Float64(v) - scale.low) * inverse)
    return @inbounds colors[1 + round(Int, t * 1024f0)]
end

"""Recolor only on a new publication, source replacement or changed display scale."""
function refresh!(image::FieldImage, grid::GridSnapshot, scale::Scale = image.scale)
    image.source === grid && image.generation == grid.generation && image.scale === scale && return false
    w, h = size(grid.samples)
    tex = image.texture
    if (tex.width, tex.height) != (w, h)
        image.texture = tex = Texture2D(w, h)
    end
    # Include exact endpoints and midpoint. The same table can feed a GPU texture.
    if image.generation == 0 || image.scale.palette != scale.palette
        for i in 0:1024
            image.colors[i + 1] = colormap_sample(scale.palette, Float32(i) / 1024f0).argb
        end
    end
    inverse = scale.low == scale.high ? 0.0 : inv(Float64(scale.high) - scale.low)
    @inbounds for y in 1:h, x in 1:w
        tex.pixels[(h - y) * w + x] = sample_color(image.colors, grid.samples[x, y], scale, inverse)
    end
    texture_mark_dirty!(tex)
    image.source, image.generation, image.scale = grid, grid.generation, scale
    return true
end

const PALETTES = (CMAP_VIRIDIS, CMAP_INFERNO, CMAP_PLASMA, CMAP_GRAYSCALE)
const NAMES = ("Viridis", "Inferno", "Plasma", "Grayscale")

"""One field toolbar per UI. Keep the chosen range fixed until Fit is pressed."""
function palette_controls!(ui::UIContext, image::FieldImage, grid::GridSnapshot)
    scale = image.scale
    i = Int(scale.palette)
    limit = Float64(floatmax(Float32))
    begin_hstack!(ui; gap = 8f0, height = 32f0, align = ALIGN_CENTER)
    if ui_button!(ui, widget_id("field.palette"), NAMES[i]; fixed_w = 110f0)
        i = mod1(i + 1, length(PALETTES))
    end
    ui_label!(ui, "Min")
    lo, _ = ui_spinbox!(ui, widget_id("field.low"), image.lower,
                        Float64(scale.low), -limit, Float64(scale.high); width = 142f0, height = 32f0, scientific = true)
    ui_label!(ui, "Max")
    hi, _ = ui_spinbox!(ui, widget_id("field.high"), image.upper,
                        Float64(scale.high), lo, limit; width = 142f0, height = 32f0, scientific = true)
    if ui_button!(ui, widget_id("field.fit"), "Fit"; min_w = 54f0)
        lo, hi = finite_range(grid)
    end
    end_container!(ui)
    return refresh!(image, grid, Scale(PALETTES[i], lo, hi, scale.missing_color))
end

"""Horizontal scale. Reserve at least 360 × 64 pixels for short units."""
function legend!(list::DrawList, atlas, image::FieldImage, r::Rect, ink::ColorRGBA)
    s = image.scale
    w = (r.w - 108f0) / 64f0
    for i in 0:63
        t = s.low == s.high ? 0.5f0 : Float32(i) / 63f0
        draw!(list, Rect(r.x + i*w, r.y, w + 0.5f0, 14f0), Fill(ColorRGBA(image.colors[1 + round(Int, t * 1024f0)])))
    end
    draw_sdf_sci!(list, atlas, r.x, r.y + 22f0, Float64(s.low), 14f0, ink)
    draw_sdf_sci!(list, atlas, r.x + 64w - 92f0, r.y + 22f0, Float64(s.high), 14f0, ink)
    draw_sdf_text!(list, atlas, r.x, r.y + 43f0, image.source.unit, 14f0, ink)
    draw!(list, Rect(r.x + r.w - 94f0, r.y, 14f0, 14f0), Fill(s.missing_color))
    draw_sdf_text!(list, atlas, r.x + r.w - 74f0, r.y, "Missing", 14f0, ink)
    return nothing
end

end
