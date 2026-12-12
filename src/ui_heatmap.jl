# Pure Core Colormaps & Zero-Alloc Heatmap Widget (M4-S2).
# Zero I/O, zero C/FFI, zero Framebuffer — 100% concrete and --trim=safe.

@enum Colormap::UInt8 begin
    CMAP_VIRIDIS   = 0x01
    CMAP_INFERNO   = 0x02
    CMAP_PLASMA    = 0x03
    CMAP_GRAYSCALE = 0x04
end
"""
    Colormap
    CMAP_VIRIDIS
    CMAP_INFERNO
    CMAP_PLASMA
    CMAP_GRAYSCALE

Perceptual colormap preset (`UInt8` enum) used by [`colormap_sample`](@ref) and [`ui_heatmap!`](@ref).
"""
Colormap, CMAP_VIRIDIS, CMAP_INFERNO, CMAP_PLASMA, CMAP_GRAYSCALE

const _VIRIDIS_STOPS = (
    (0x44, 0x01, 0x54), (0x46, 0x32, 0x7e), (0x36, 0x5c, 0x8d), (0x27, 0x7f, 0x8e),
    (0x1f, 0xa1, 0x87), (0x4a, 0xc1, 0x6d), (0xa0, 0xda, 0x39), (0xfd, 0xe7, 0x25),
)
const _INFERNO_STOPS = (
    (0x00, 0x00, 0x04), (0x28, 0x0b, 0x54), (0x65, 0x15, 0x6e), (0x9f, 0x2a, 0x63),
    (0xd4, 0x48, 0x42), (0xf5, 0x7d, 0x15), (0xfa, 0xc2, 0x28), (0xfc, 0xff, 0xa4),
)
const _PLASMA_STOPS = (
    (0x0d, 0x08, 0x87), (0x46, 0x03, 0x9f), (0x72, 0x01, 0xa8), (0x9c, 0x17, 0x9e),
    (0xbd, 0x37, 0x86), (0xd8, 0x57, 0x6b), (0xed, 0x79, 0x53), (0xf0, 0xf9, 0x21),
)

@inline function _sample_8_stops(stops::NTuple{8, Tuple{UInt8, UInt8, UInt8}}, t::Float32)::ColorRGBA
    tc = clamp(t, 0.0f0, 1.0f0) * 7.0f0
    i0 = clamp(unsafe_trunc(Int, floor(tc)) + 1, 1, 7)
    f = tc - Float32(i0 - 1)
    @inbounds c0 = stops[i0]
    @inbounds c1 = stops[i0 + 1]
    r = unsafe_trunc(UInt8, round(Float32(c0[1]) + (Float32(c1[1]) - Float32(c0[1])) * f))
    g = unsafe_trunc(UInt8, round(Float32(c0[2]) + (Float32(c1[2]) - Float32(c0[2])) * f))
    b = unsafe_trunc(UInt8, round(Float32(c0[3]) + (Float32(c1[3]) - Float32(c0[3])) * f))
    return rgba(r, g, b)
end

"""
    colormap_sample(cmap::Colormap, t::Float32) -> ColorRGBA

Sample `cmap` at normalized `t ∈ [0.0f0, 1.0f0]`, returning a [`ColorRGBA`](@ref) (`0 B` allocation).
"""
@inline function colormap_sample(cmap::Colormap, t::Float32)::ColorRGBA
    if cmap == CMAP_VIRIDIS
        return _sample_8_stops(_VIRIDIS_STOPS, t)
    elseif cmap == CMAP_INFERNO
        return _sample_8_stops(_INFERNO_STOPS, t)
    elseif cmap == CMAP_PLASMA
        return _sample_8_stops(_PLASMA_STOPS, t)
    else
        v = unsafe_trunc(UInt8, round(clamp(t, 0.0f0, 1.0f0) * 255.0f0))
        return rgba(v, v, v)
    end
end

"""
    HeatmapState(rows = 8, cols = 8; cmap = CMAP_VIRIDIS)

Retained [`Texture2D`](@ref) buffer, value range, and hover readout state for [`ui_heatmap!`](@ref).

# Stable fields

`vmin`, `vmax`, `cmap`, `hover_valid`, `hover_row`, `hover_col`, and `hover_val` are the supported reads. Fill pixels with [`update_heatmap!`](@ref).

# Do not read or construct positionally

`tex` and the hover pixel fields are widget scratch. Do not build a `HeatmapState` by field position.
"""
mutable struct HeatmapState
    tex::Texture2D
    vmin::Float64
    vmax::Float64
    cmap::Colormap
    hover_valid::Bool
    hover_row::Int32
    hover_col::Int32
    hover_val::Float64
    hover_px::Float32
    hover_py::Float32
end

function HeatmapState(rows::Int = 8, cols::Int = 8; cmap::Colormap = CMAP_VIRIDIS)
    return HeatmapState(Texture2D(cols, rows), 0.0, 1.0, cmap, false, Int32(0), Int32(0), 0.0, 0.0f0, 0.0f0)
end

"""
    update_heatmap!(hs::HeatmapState, data::AbstractMatrix{Float64}; cmap = hs.cmap, zmin = 0.0, zmax = 1.0, auto_range = true)

Map 2D matrix `data` into `hs.tex` pixels using `cmap` (`0 B` steady-state allocation).
"""
function update_heatmap!(hs::HeatmapState, data::AbstractMatrix{Float64};
                         cmap::Colormap = hs.cmap, auto_range::Bool = true,
                         vmin::Float64 = 0.0, vmax::Float64 = 1.0)::Nothing
    nr, nc = size(data)
    (nr <= 0 || nc <= 0) && return nothing
    if Int(hs.tex.width) != nc || Int(hs.tex.height) != nr
        hs.tex.width = Int32(nc)
        hs.tex.height = Int32(nr)
        resize!(hs.tex.pixels, nr * nc)
    end
    lo = vmin
    hi = vmax
    if auto_range
        lo = Inf
        hi = -Inf
        @inbounds for j in 1:nc, i in 1:nr
            v = data[i, j]
            !isfinite(v) && continue
            v < lo && (lo = v)
            v > hi && (hi = v)
        end
        if !isfinite(lo) || !isfinite(hi)
            lo = 0.0; hi = 1.0
        end
    end
    hi <= lo && (hi = lo + 1.0)
    hs.vmin = lo
    hs.vmax = hi
    hs.cmap = cmap
    inv_span = 1.0 / (hi - lo)
    pix = hs.tex.pixels
    @inbounds for r in 1:nr
        row_off = (r - 1) * nc
        for c in 1:nc
            v = data[r, c]
            t = isfinite(v) ? Float32((v - lo) * inv_span) : 0.0f0
            pix[row_off + c] = colormap_sample(cmap, t).argb
        end
    end
    texture_mark_dirty!(hs.tex)
    return nothing
end

"""
    HeatmapRenderReq

Per-frame render request bridging [`ui_heatmap!`](@ref) with [`LayoutBuffer`](@ref).
"""
struct HeatmapRenderReq
    state::HeatmapState
    title::String
    show_colorbar::Bool
end

@inline function _heatmap_img_rect(r::Rect, title::String, show_cb::Bool)::Rect
    top_pad = isempty(title) ? 8.0f0 : 30.0f0
    right_pad = show_cb ? 96.0f0 : 8.0f0
    return Rect(r.x + 8.0f0, r.y + top_pad, max(r.w - 8.0f0 - right_pad, 8.0f0), max(r.h - top_pad - 8.0f0, 8.0f0))
end

function _emit_heatmap!(list::DrawList, atlas::SDFFontAtlas, theme::Theme,
                        r::Rect, req::HeatmapRenderReq)::Nothing
    hs = req.state
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_md), Fill(theme.surface))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_md), Stroke(theme.border, 1.0f0))
    if !isempty(req.title)
        draw_sdf_text!(list, atlas, r.x + 10.0f0, r.y + 7.0f0, req.title, 14.0f0, theme.text)
    end
    ir = _heatmap_img_rect(r, req.title, req.show_colorbar)
    draw!(list, ir, hs.tex)
    draw!(list, ir, Stroke(theme.border, 1.0f0))
    if req.show_colorbar
        cb_x = ir.x + ir.w + 8.0f0
        cb_w = 14.0f0
        cb_h = ir.h
        nseg = 24
        seg_h = cb_h / Float32(nseg)
        @inbounds for s in 0:(nseg - 1)
            t = 1.0f0 - Float32(s) / Float32(nseg - 1)
            sy = ir.y + Float32(s) * seg_h
            draw!(list, Rect(cb_x, sy, cb_w, seg_h + 0.5f0), Fill(colormap_sample(hs.cmap, t)))
        end
        draw!(list, Rect(cb_x, ir.y, cb_w, cb_h), Stroke(theme.border, 1.0f0))
        draw_sdf_sci!(list, atlas, cb_x + cb_w + 4.0f0, ir.y, hs.vmax, 12.0f0, theme.text_muted)
        draw_sdf_sci!(list, atlas, cb_x + cb_w + 4.0f0, ir.y + max(cb_h - 14.0f0, 0.0f0), hs.vmin, 12.0f0, theme.text_muted)
    end
    if hs.hover_valid && hit_test(ir, Vec2(hs.hover_px, hs.hover_py))
        hfs = 12.0f0
        vw = measure_sci_width(atlas, hs.hover_val, hfs)
        bw = vw + 14.0f0
        bh = hfs * 1.35f0 + 8.0f0
        tx = clamp(hs.hover_px + 8.0f0, ir.x, ir.x + max(ir.w - bw, 0.0f0))
        ty = clamp(hs.hover_py - bh - 4.0f0, ir.y, ir.y + max(ir.h - bh, 0.0f0))
        draw!(list, RoundedRect(tx, ty, bw, bh, 4.0f0), Fill(with_alpha(theme.surface_alt, 0xe8)))
        draw!(list, RoundedRect(tx, ty, bw, bh, 4.0f0), Stroke(theme.border, 1.0f0))
        draw_sdf_sci!(list, atlas, tx + 7.0f0, ty + (bh - hfs * 1.15f0) * 0.5f0, hs.hover_val, hfs, theme.accent)
    end
    return nothing
end
