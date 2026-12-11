# Pure Core 2D Scientific Plot Engine (Linear & Log10 Y, Dual-Y, StripBuffer,
# Min-Max Pixel-Bucket Decimation, PlotLinkGroup & C1/C2 Measurement Cursors).
# Zero I/O, zero C/FFI, zero Framebuffer — 0 B steady-state allocations & --trim=safe.

@enum PlotKind::UInt8 begin
    PLOT_LINE    = 0x01
    PLOT_BAR     = 0x02
    PLOT_SCATTER = 0x03
    PLOT_STEP    = 0x04
    PLOT_AREA    = 0x05
end
"""
    PlotKind
    PLOT_LINE
    PLOT_BAR
    PLOT_SCATTER
    PLOT_STEP
    PLOT_AREA

Series rendering mode (`UInt8` enum) for [`PlotSeriesView`](@ref).
"""
PlotKind, PLOT_LINE, PLOT_BAR, PLOT_SCATTER, PLOT_STEP, PLOT_AREA

"""
    PlotDomain(x_min::Float64, x_max::Float64, y_min::Float64, y_max::Float64)

Immutable `isbits` 2D axis range `[x_min, x_max] × [y_min, y_max]`.
"""
struct PlotDomain
    x_min::Float64
    x_max::Float64
    y_min::Float64
    y_max::Float64
end

"""
    PlotMarker(axis::UInt8, value::Float64; color = rgba(245, 158, 11), label = "")

Reference threshold line (`axis == 0` vertical X, `axis == 1` horizontal Y) drawn on [`ui_plot!`](@ref).
"""
struct PlotMarker
    axis::UInt8 # 0x00 = X vertical, 0x01 = Y1 horizontal, 0x02 = Y2 horizontal
    value::Float64
    color::ColorRGBA
    label::String
end

function PlotMarker(axis::UInt8, value::Float64;
                    color::ColorRGBA = rgba(248, 113, 113),
                    label::String = "")
    return PlotMarker(axis, value, color, label)
end

const _EMPTY_PLOT_COLORS = ColorRGBA[]
const _EMPTY_PLOT_F64    = Float64[]

"""
    PlotSeriesView(xs, ys, color; kind = PLOT_LINE, label = "", y_axis = 1, y_err = Float64[], ...)

Zero-copy view over `xs` and `ys` vectors (or a [`StripBuffer`](@ref) ring) for [`ui_plot!`](@ref).

# Stable fields

Every field is the plot input contract: `xs`, `ys`, `color`, `fillto`, `stroke_w`, `point_r`, `label`, `colors`, `y_axis`, `start_idx`, `point_count`, and `y_err`.

# Do not read or construct positionally

Use the keyword constructor. `start_idx` and `point_count` describe a ring view (`point_count < 0` means the full vectors).
"""
struct PlotSeriesView
    xs::Vector{Float64}
    ys::Vector{Float64}
    color::ColorRGBA
    fillto::Float64
    stroke_w::Float32
    point_r::Float32
    label::String
    colors::Vector{ColorRGBA}
    y_axis::UInt8      # 0x00 = Y1 (left), 0x01 = Y2 (right)
    start_idx::Int32   # 1-based circular start index (1 for normal vectors)
    point_count::Int32 # < 0 means min(length(xs), length(ys))
    y_err::Vector{Float64}
end

function PlotSeriesView(xs::Vector{Float64}, ys::Vector{Float64}, color::ColorRGBA,
                        fillto::Float64, stroke_w::Float32, point_r::Float32,
                        label::String, colors::Vector{ColorRGBA}, y_axis::UInt8,
                        start_idx::Int32, point_count::Int32)
    return PlotSeriesView(xs, ys, color, fillto, stroke_w, point_r, label, colors,
                          y_axis, start_idx, point_count, _EMPTY_PLOT_F64)
end

function PlotSeriesView(xs::Vector{Float64}, ys::Vector{Float64}, color::ColorRGBA;
                        fillto::Float64 = 0.0, stroke_w::Float32 = 2.0f0,
                        point_r::Float32 = 3.5f0, label::String = "",
                        colors::Vector{ColorRGBA} = _EMPTY_PLOT_COLORS,
                        y_axis::UInt8 = 0x00,
                        start_idx::Int32 = Int32(1),
                        point_count::Int32 = Int32(-1),
                        y_err::Vector{Float64} = _EMPTY_PLOT_F64)
    return PlotSeriesView(xs, ys, color, fillto, stroke_w, point_r, label, colors,
                          y_axis, start_idx, point_count, y_err)
end

@inline function _series_len(s::PlotSeriesView)::Int
    avail = min(length(s.xs), length(s.ys))
    s.point_count < Int32(0) && return avail
    return min(Int(s.point_count), avail)
end

@inline function _series_idx(s::PlotSeriesView, i::Int)::Int
    s.point_count < Int32(0) && return i
    cap = min(length(s.xs), length(s.ys))
    cap <= 0 && return 1
    return mod1(Int(s.start_idx) + i - 1, cap)
end

# ---------------------------------------------------------------------------
# Pre-Allocated Circular StripBuffer (Full History at 0 B/frame)
# ---------------------------------------------------------------------------

"""
    StripBuffer(capacity::Int = 8192)

Fixed-capacity ring buffer of `(x, y)` `Float64` samples for streaming strip-chart plots (`0 B/frame`).

# Stable fields

None. Append with [`strip_push!`](@ref), query with [`strip_length`](@ref), and view with [`strip_view`](@ref).

# Do not read or construct positionally

`xs`, `ys`, `head`, and `count` are the ring. Do not build a `StripBuffer` by field position.
"""
mutable struct StripBuffer
    xs::Vector{Float64}
    ys::Vector{Float64}
    head::Int32
    count::Int32
    capacity::Int32
end

function StripBuffer(capacity::Int = 8192)
    cap = max(capacity, 8)
    return StripBuffer(zeros(Float64, cap), zeros(Float64, cap), Int32(0), Int32(0), Int32(cap))
end

"""
    strip_length(sb::StripBuffer) -> Int

Return the number of samples currently stored in `sb` (`0 B` allocation).
"""
@inline strip_length(sb::StripBuffer)::Int = Int(sb.count)

"""
    strip_clear!(sb::StripBuffer)

Reset `sb` to empty (`0` samples) without reallocating (`0 B` allocation).
"""
function strip_clear!(sb::StripBuffer)::Nothing
    sb.head = Int32(0)
    sb.count = Int32(0)
    return nothing
end

"""
    strip_push!(sb::StripBuffer, x::Float64, y::Float64)

Append sample `(x, y)` to `sb`, overwriting the oldest sample when full (`0 B` allocation).
"""
function strip_push!(sb::StripBuffer, x::Float64, y::Float64)::Nothing
    cap = Int(sb.capacity)
    idx = (Int(sb.head) % cap) + 1
    @inbounds sb.xs[idx] = x
    @inbounds sb.ys[idx] = y
    sb.head = Int32(idx)
    if Int(sb.count) < cap
        sb.count = Int32(Int(sb.count) + 1)
    end
    return nothing
end

"""
    strip_copy_into!(dst::StripBuffer, src::StripBuffer)

Copy samples from `src` into `dst` without heap allocation (`0 B`).
"""
function strip_copy_into!(dst::StripBuffer, src::StripBuffer)::Nothing
    cap = Int(src.capacity)
    if Int(dst.capacity) != cap
        resize!(dst.xs, cap)
        resize!(dst.ys, cap)
        dst.capacity = Int32(cap)
    end
    cnt = Int(src.count)
    dst.head = src.head
    dst.count = src.count
    cnt <= 0 && return nothing
    if cnt < cap
        @inbounds for i in 1:cnt
            dst.xs[i] = src.xs[i]
            dst.ys[i] = src.ys[i]
        end
    else
        @inbounds for i in 1:cap
            dst.xs[i] = src.xs[i]
            dst.ys[i] = src.ys[i]
        end
    end
    return nothing
end

"""
    strip_view(sb::StripBuffer, color::ColorRGBA; kind = PLOT_LINE, label = "", y_axis = 1, stroke_w = 2.0f0) -> PlotSeriesView

Create a zero-copy [`PlotSeriesView`](@ref) over `sb` (`0 B` allocation).
"""
@inline function strip_view(sb::StripBuffer, color::ColorRGBA;
                            y_axis::UInt8 = 0x00, stroke_w::Float32 = 2.0f0,
                            label::String = "")::PlotSeriesView
    cnt = Int(sb.count)
    cap = Int(sb.capacity)
    start_i = cnt <= 0 ? Int32(1) : Int32(mod1(Int(sb.head) - cnt + 1, cap))
    return PlotSeriesView(sb.xs, sb.ys, color;
                          stroke_w = stroke_w, label = label,
                          y_axis = y_axis, start_idx = start_i, point_count = Int32(cnt))
end

# ---------------------------------------------------------------------------
# PlotConfig, PlotState, PlotLinkGroup & PlotRenderReq
# ---------------------------------------------------------------------------

"""
    PlotConfig(; title = "", x_label = "", y_label = "", y2_label = "", ...)

Immutable configuration for [`ui_plot!`](@ref) (axes, labels, log10 Y, Dual-Y, grid, legend, and markers).

# Stable fields

Every field is the supported surface. Build one with the keyword constructor.

# Do not read or construct positionally

Field order is not a constructor contract. Use `PlotConfig(; ...)`.
"""
struct PlotConfig
    title::String
    x_label::String
    y_label::String
    kind::PlotKind
    log_y::Bool
    show_grid::Bool
    show_hover::Bool
    show_legend::Bool
    auto_bounds::Bool
    default_domain::PlotDomain
    x_ticks_target::Int32
    y_ticks_target::Int32
    markers::Vector{PlotMarker}
    y2_label::String
    log_y2::Bool
    auto_bounds_y2::Bool
    default_y2_min::Float64
    default_y2_max::Float64
    decimate::Bool
end

function PlotConfig(; title::String = "", x_label::String = "", y_label::String = "",
                    kind::PlotKind = PLOT_LINE, log_y::Bool = false,
                    show_grid::Bool = true, show_hover::Bool = true,
                    show_legend::Bool = true,
                    auto_bounds::Bool = true,
                    default_domain::PlotDomain = PlotDomain(0.0, 10.0, 0.0, 1.0),
                    x_ticks_target::Int32 = Int32(6),
                    y_ticks_target::Int32 = Int32(5),
                    markers::Vector{PlotMarker} = PlotMarker[],
                    y2_label::String = "",
                    log_y2::Bool = false,
                    auto_bounds_y2::Bool = true,
                    default_y2_min::Float64 = 0.0,
                    default_y2_max::Float64 = 1.0,
                    decimate::Bool = true)
    return PlotConfig(
        title, x_label, y_label, kind, log_y, show_grid, show_hover, show_legend,
        auto_bounds, default_domain, x_ticks_target, y_ticks_target, markers,
        y2_label, log_y2, auto_bounds_y2, default_y2_min, default_y2_max, decimate
    )
end

"""
    PlotState(default_domain = PlotDomain(0.0, 10.0, 0.0, 1.0))

Retained interactive zoom, pan, hover, and cursor state for [`ui_plot!`](@ref).

# Stable fields

`is_zoomed`, `zoom_domain`, `hover_valid`, `hover_x`, and `hover_y` are the supported read surface. [`ui_plot!`](@ref) updates zoom and hover.

# Do not read or construct positionally

Box-drag, pan, tick, and legend fields are frame encoding. Do not read them and do not build a `PlotState` by field position. New state belongs in an internal side table, not a new field.
"""
mutable struct PlotState
    is_zoomed::Bool
    zoom_domain::PlotDomain
    box_dragging::Bool
    box_x0::Float32
    box_y0::Float32
    box_x1::Float32
    box_y1::Float32
    panning::Bool
    pan_start_x::Float32
    pan_start_y::Float32
    pan_domain::PlotDomain
    hover_valid::Bool
    hover_series::Int32
    hover_idx::Int32
    hover_px::Float32
    hover_py::Float32
    hover_x::Float64
    hover_y::Float64
    x_ticks::Vector{Float64}
    y_ticks::Vector{Float64}
    y2_min::Float64
    y2_max::Float64
    y2_ticks::Vector{Float64}
    hover_y2::Float64
    hover_axis::UInt8
    hidden_mask::UInt64
    legend_rect::Rect
    legend_row_h::Float32
end

function PlotState(default_domain::PlotDomain = PlotDomain(0.0, 10.0, 0.0, 1.0))
    xt = Float64[]; yt = Float64[]; y2t = Float64[]
    sizehint!(xt, 32); sizehint!(yt, 32); sizehint!(y2t, 32)
    return PlotState(
        false, default_domain,
        false, 0.0f0, 0.0f0, 0.0f0, 0.0f0,
        false, 0.0f0, 0.0f0, default_domain,
        false, Int32(0), Int32(0), 0.0f0, 0.0f0, 0.0, 0.0,
        xt, yt, 0.0, 1.0, y2t, 0.0, 0x00,
        UInt64(0), Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0), 0.0f0
    )
end

@inline _series_hidden(mask::UInt64, i::Int)::Bool =
    (i >= 1 && i <= 64) && ((mask & (UInt64(1) << (i - 1))) != UInt64(0))

"""
    PlotLinkGroup(; cursors_enabled = false, c1_x = 0.0, c2_x = 1.0)

Shared X-axis zoom/pan and `C1`/`C2` measurement cursor group linking multiple [`ui_plot!`](@ref) widgets.

# Stable fields

`x_zoomed`, `x_min`, `x_max`, `cursors_enabled`, `c1_x`, and `c2_x` are the supported surface. Set cursors with [`plot_link_set_cursors!`](@ref).

# Do not read or construct positionally

Hover owner and active-cursor fields are link bookkeeping. Do not build a `PlotLinkGroup` by field position.
"""
mutable struct PlotLinkGroup
    x_zoomed::Bool
    x_min::Float64
    x_max::Float64
    hover_valid::Bool
    hover_x::Float64
    hover_owner::WidgetID
    cursors_enabled::Bool
    c1_x::Float64
    c2_x::Float64
    active_cursor::Int32 # 0 = none, 1 = C1, 2 = C2
    active_plot_id::WidgetID
end

function PlotLinkGroup(; cursors_enabled::Bool = false, c1_x::Float64 = 0.0, c2_x::Float64 = 1.0)
    return PlotLinkGroup(false, 0.0, 10.0, false, 0.0, WIDGET_ID_NONE,
                         cursors_enabled, c1_x, c2_x, Int32(0), WIDGET_ID_NONE)
end

"""
    reset_plot_link!(lg::PlotLinkGroup)

Clear shared X-zoom lock and reset cursor state on `lg` (`0 B` allocation).
"""
function reset_plot_link!(lg::PlotLinkGroup)::Nothing
    lg.x_zoomed = false
    lg.hover_valid = false
    lg.hover_owner = WIDGET_ID_NONE
    lg.active_cursor = Int32(0)
    lg.active_plot_id = WIDGET_ID_NONE
    return nothing
end

"""
    plot_link_set_cursors!(lg::PlotLinkGroup, c1_x::Float64, c2_x::Float64; enabled = true)

Programmatically position the `C1` and `C2` vertical cursors on `lg`.
"""
function plot_link_set_cursors!(lg::PlotLinkGroup, c1_x::Float64, c2_x::Float64; enabled::Bool = true)::Nothing
    lg.c1_x = c1_x
    lg.c2_x = c2_x
    lg.cursors_enabled = enabled
    return nothing
end

"""
    plot_cursor_delta(lg::PlotLinkGroup) -> Tuple{Float64, Float64}

Return `(dx, hz)` where `dx = lg.c2_x - lg.c1_x` and `hz = 1 / abs(dx)` (or `0.0` if `abs(dx) <= 1e-12`).
"""
@inline function plot_cursor_delta(lg::PlotLinkGroup)::Tuple{Float64, Float64}
    dx = lg.c2_x - lg.c1_x
    hz = abs(dx) > 1e-12 ? (1.0 / abs(dx)) : 0.0
    return (dx, hz)
end

const _UNLINKED_PLOT_GROUP = PlotLinkGroup()

"""
    PlotRenderReq

Per-frame render request bridging [`ui_plot!`](@ref) with [`LayoutBuffer`](@ref).
"""
struct PlotRenderReq
    state::PlotState
    series::Vector{PlotSeriesView}
    config::PlotConfig
    link::PlotLinkGroup
    has_link::Bool
end

@inline PlotRenderReq(state::PlotState, series::Vector{PlotSeriesView}, config::PlotConfig) =
    PlotRenderReq(state, series, config, _UNLINKED_PLOT_GROUP, false)

"""
    reset_plot_zoom!(ps::PlotState)

Reset `ps` to auto-range mode (`0 B` allocation).
"""
@inline function reset_plot_zoom!(ps::PlotState)::Nothing
    ps.is_zoomed = false
    ps.box_dragging = false
    ps.panning = false
    return nothing
end

# ---------------------------------------------------------------------------
# Coordinate Mapping & Nice Ticks (0-Alloc Scratch Buffers)
# ---------------------------------------------------------------------------

@inline function plot_data_to_px_x(x::Float64, dom::PlotDomain, w::Float32)::Float32
    span = dom.x_max - dom.x_min
    (span <= 0.0 || w <= 0.0f0) && return 0.0f0
    return Float32(((x - dom.x_min) / span) * Float64(w))
end

@inline function plot_px_to_data_x(px::Float32, dom::PlotDomain, w::Float32)::Float64
    span = dom.x_max - dom.x_min
    (span <= 0.0 || w <= 0.0f0) && return dom.x_min
    return dom.x_min + (Float64(px) / Float64(w)) * span
end

@inline function plot_data_to_px_y(y::Float64, dom::PlotDomain, h::Float32, log_y::Bool)::Float32
    h <= 0.0f0 && return 0.0f0
    if log_y
        smin = dom.y_min > 0.0 ? log10(dom.y_min) : -15.0
        smax = dom.y_max > 0.0 ? log10(dom.y_max) : -9.0
        span = smax - smin
        span <= 0.0 && return h
        ly = y > 0.0 ? log10(y) : smin
        return Float32(Float64(h) * (1.0 - (ly - smin) / span))
    end
    span = dom.y_max - dom.y_min
    span <= 0.0 && return h
    return Float32(Float64(h) * (1.0 - (y - dom.y_min) / span))
end

@inline function plot_px_to_data_y(py::Float32, dom::PlotDomain, h::Float32, log_y::Bool)::Float64
    h <= 0.0f0 && return dom.y_min
    frac = 1.0 - Float64(py) / Float64(h)
    if log_y
        smin = dom.y_min > 0.0 ? log10(dom.y_min) : -15.0
        smax = dom.y_max > 0.0 ? log10(dom.y_max) : -9.0
        return 10.0 ^ (smin + frac * (smax - smin))
    end
    return dom.y_min + frac * (dom.y_max - dom.y_min)
end

"""
    fill_nice_linear_ticks!(out::Vector{Float64}, lo::Float64, hi::Float64, target::Int)

Populate `out` with human-readable linear tick positions in `[lo, hi]` (`0 B` allocation).
"""
function fill_nice_linear_ticks!(out::Vector{Float64}, lo::Float64, hi::Float64, target::Int)::Nothing
    empty!(out)
    (!isfinite(lo) || !isfinite(hi) || hi <= lo) && return nothing
    range_v = hi - lo
    raw_step = range_v / max(1, target)
    mag = 10.0 ^ floor(log10(raw_step))
    norm = raw_step / mag
    sf = norm >= 7.5 ? 10.0 : (norm >= 3.5 ? 5.0 : (norm >= 1.5 ? 2.0 : 1.0))
    step = sf * mag
    v = ceil((lo - 1e-9 * range_v) / step) * step
    while v <= hi + 1e-9 * range_v && length(out) < 32
        push!(out, abs(v) < 1e-12 ? 0.0 : v)
        v += step
    end
    return nothing
end

"""
    fill_nice_log_ticks!(out::Vector{Float64}, lo::Float64, hi::Float64, max_ticks::Int)

Populate `out` with power-of-10 tick exponents in `[lo, hi]` (`0 B` allocation).
"""
function fill_nice_log_ticks!(out::Vector{Float64}, lo::Float64, hi::Float64, max_ticks::Int)::Nothing
    empty!(out)
    (lo <= 0.0 || hi <= lo) && return nothing
    emin = log10(lo)
    emax = log10(hi)
    span = emax - emin
    step = span > 7.5 ? Float64(max(2, ceil(Int, span / max_ticks))) : (span > 3.5 ? 2.0 : 1.0)
    e = ceil((emin - 1e-9) / step) * step
    while e <= emax + 1e-9 && length(out) < max_ticks + 4
        push!(out, round(e))
        e += step
    end
    return nothing
end

function _has_y2(series::Vector{PlotSeriesView}, cfg::PlotConfig)::Bool
    !isempty(cfg.y2_label) && return true
    @inbounds for i in 1:length(series)
        series[i].y_axis == 0x01 && return true
    end
    return false
end

function _pad_y_bounds(ymin::Float64, ymax::Float64, has_pt::Bool, def_lo::Float64, def_hi::Float64,
                         log_y::Bool, is_bar::Bool)::Tuple{Float64, Float64}
    !has_pt && return (def_lo, def_hi)
    if log_y
        y0 = 10.0 ^ (floor(log10(ymin)) - 0.5)
        y1 = 10.0 ^ (ceil(log10(ymax)) + 0.3)
        y1 <= y0 && (y1 = y0 * 100.0)
        return (y0, y1)
    end
    if is_bar && ymin >= 0.0
        return (0.0, ymax > 0.0 ? ymax * 1.12 : 1.0)
    elseif ymax <= ymin
        return (ymin - 0.5, ymax + 0.5)
    end
    ypad = (ymax - ymin) * 0.08
    return (ymin - ypad, ymax + ypad)
end

"""
    compute_plot_bounds(series::Vector{PlotSeriesView}, cfg::PlotConfig) -> PlotDomain

Compute auto-scaled X and primary-Y [`PlotDomain`](@ref) across all primary-axis `series` (`0 B` allocation).
"""
function compute_plot_bounds(series::Vector{PlotSeriesView}, cfg::PlotConfig)::PlotDomain
    !cfg.auto_bounds && return cfg.default_domain
    isempty(series) && return cfg.default_domain
    xmin = Inf; xmax = -Inf
    ymin = Inf; ymax = -Inf
    has_x = false; has_y = false
    @inbounds for s in series
        n = _series_len(s)
        for i in 1:n
            idx = _series_idx(s, i)
            x = s.xs[idx]
            y = s.ys[idx]
            (!isfinite(x) || !isfinite(y)) && continue
            has_x = true
            x < xmin && (xmin = x)
            x > xmax && (xmax = x)
            if s.y_axis == 0x00 && !(cfg.log_y && y <= 0.0)
                has_y = true
                y < ymin && (ymin = y)
                y > ymax && (ymax = y)
            end
        end
    end
    !has_x && return cfg.default_domain
    if xmax <= xmin
        xmin -= 1.0; xmax += 1.0
    else
        xpad = (xmax - xmin) * 0.04
        xmin -= xpad; xmax += xpad
    end
    y0, y1 = _pad_y_bounds(ymin, ymax, has_y, cfg.default_domain.y_min, cfg.default_domain.y_max,
                           cfg.log_y, cfg.kind == PLOT_BAR)
    return PlotDomain(xmin, xmax, y0, y1)
end

"""
    compute_plot_bounds_y2(series::Vector{PlotSeriesView}, cfg::PlotConfig) -> Tuple{Float64, Float64}

Compute auto-scaled `(y2_min, y2_max)` bounds for secondary-Y series (`y_axis == 2`, `0 B` allocation).
"""
function compute_plot_bounds_y2(series::Vector{PlotSeriesView}, cfg::PlotConfig)::Tuple{Float64, Float64}
    !cfg.auto_bounds_y2 && return (cfg.default_y2_min, cfg.default_y2_max)
    ymin = Inf; ymax = -Inf; has_y = false
    @inbounds for s in series
        s.y_axis == 0x01 || continue
        n = _series_len(s)
        for i in 1:n
            idx = _series_idx(s, i)
            x = s.xs[idx]; y = s.ys[idx]
            (!isfinite(x) || !isfinite(y)) && continue
            cfg.log_y2 && y <= 0.0 && continue
            has_y = true
            y < ymin && (ymin = y)
            y > ymax && (ymax = y)
        end
    end
    return _pad_y_bounds(ymin, ymax, has_y, cfg.default_y2_min, cfg.default_y2_max, cfg.log_y2, false)
end

# ---------------------------------------------------------------------------
# Plot Interaction (Box Zoom, Wheel Zoom, Right-Drag Pan, Cursors, Linked Hover)
# ---------------------------------------------------------------------------

function _update_plot_hover!(ps::PlotState, plot_rect::Rect, dom::PlotDomain,
                             y2_min::Float64, y2_max::Float64,
                             series::Vector{PlotSeriesView}, cfg::PlotConfig,
                             mp::Vec2)::Nothing
    ps.hover_valid = false
    (!cfg.show_hover || isempty(series) || !hit_test(plot_rect, mp)) && return nothing
    lx = mp.x - plot_rect.x
    ly = mp.y - plot_rect.y
    best_dist = 1.0f9
    best_s = Int32(0); best_i = Int32(0)
    best_px = 0.0f0; best_py = 0.0f0
    best_x = 0.0; best_y = 0.0; best_ax = 0x00
    y2_dom = PlotDomain(dom.x_min, dom.x_max, y2_min, y2_max)
    @inbounds for si in 1:length(series)
        s = series[si]
        n = _series_len(s)
        is_y2 = s.y_axis == 0x01
        ydom = is_y2 ? y2_dom : dom
        is_log = is_y2 ? cfg.log_y2 : cfg.log_y
        step_i = n > 4096 ? max(1, div(n, 2048)) : 1
        for i in 1:step_i:n
            idx = _series_idx(s, i)
            xv = s.xs[idx]; yv = s.ys[idx]
            (!isfinite(xv) || !isfinite(yv)) && continue
            is_log && yv <= 0.0 && continue
            px = plot_data_to_px_x(xv, dom, plot_rect.w)
            py = plot_data_to_px_y(yv, ydom, plot_rect.h, is_log)
            d = abs(px - lx) + 0.35f0 * abs(py - ly)
            if d < best_dist
                best_dist = d
                best_s = Int32(si); best_i = Int32(i)
                best_px = px; best_py = py
                best_x = xv; best_y = yv; best_ax = s.y_axis
            end
        end
    end
    if best_s > Int32(0) && best_dist <= 36.0f0
        ps.hover_valid = true
        ps.hover_series = best_s
        ps.hover_idx = best_i
        ps.hover_px = best_px
        ps.hover_py = best_py
        ps.hover_x = best_x
        ps.hover_y = best_y
        ps.hover_axis = best_ax
    end
    return nothing
end

function _apply_box_zoom!(ps::PlotState, dom::PlotDomain, plot_rect::Rect, log_y::Bool)::Nothing
    x0 = clamp(min(ps.box_x0, ps.box_x1), 0.0f0, plot_rect.w)
    x1 = clamp(max(ps.box_x0, ps.box_x1), 0.0f0, plot_rect.w)
    y0 = clamp(min(ps.box_y0, ps.box_y1), 0.0f0, plot_rect.h)
    y1 = clamp(max(ps.box_y0, ps.box_y1), 0.0f0, plot_rect.h)
    if (x1 - x0) >= 8.0f0 && (y1 - y0) >= 8.0f0
        dx0 = plot_px_to_data_x(x0, dom, plot_rect.w)
        dx1 = plot_px_to_data_x(x1, dom, plot_rect.w)
        dy1 = plot_px_to_data_y(y0, dom, plot_rect.h, log_y)
        dy0 = plot_px_to_data_y(y1, dom, plot_rect.h, log_y)
        ps.zoom_domain = PlotDomain(dx0, dx1, dy0, dy1)
        ps.is_zoomed = true
    end
    return nothing
end

function _apply_wheel_zoom!(ps::PlotState, dom::PlotDomain, plot_rect::Rect,
                            mp::Vec2, wheel_y::Float32, log_y::Bool)::PlotDomain
    lx = clamp(mp.x - plot_rect.x, 0.0f0, plot_rect.w)
    ly = clamp(mp.y - plot_rect.y, 0.0f0, plot_rect.h)
    factor = wheel_y > 0.0f0 ? 0.85 : 1.18
    cx = plot_px_to_data_x(lx, dom, plot_rect.w)
    nx0 = cx + (dom.x_min - cx) * factor
    nx1 = cx + (dom.x_max - cx) * factor
    if log_y
        smin = dom.y_min > 0.0 ? log10(dom.y_min) : -15.0
        smax = dom.y_max > 0.0 ? log10(dom.y_max) : -9.0
        cy = smin + (1.0 - Float64(ly) / Float64(plot_rect.h)) * (smax - smin)
        ny0 = 10.0 ^ (cy + (smin - cy) * factor)
        ny1 = 10.0 ^ (cy + (smax - cy) * factor)
    else
        cy = plot_px_to_data_y(ly, dom, plot_rect.h, false)
        ny0 = cy + (dom.y_min - cy) * factor
        ny1 = cy + (dom.y_max - cy) * factor
    end
    ps.zoom_domain = PlotDomain(nx0, nx1, ny0, ny1)
    ps.is_zoomed = true
    return ps.zoom_domain
end

function _apply_pan!(ps::PlotState, plot_rect::Rect, mp::Vec2, log_y::Bool)::Nothing
    dx_px = Float64(mp.x - ps.pan_start_x)
    dy_px = Float64(mp.y - ps.pan_start_y)
    pd = ps.pan_domain
    xspan = pd.x_max - pd.x_min
    dx = -(dx_px / Float64(max(plot_rect.w, 1.0f0))) * xspan
    if log_y
        smin = pd.y_min > 0.0 ? log10(pd.y_min) : -15.0
        smax = pd.y_max > 0.0 ? log10(pd.y_max) : -9.0
        ds = (dy_px / Float64(max(plot_rect.h, 1.0f0))) * (smax - smin)
        ps.zoom_domain = PlotDomain(pd.x_min + dx, pd.x_max + dx, 10.0 ^ (smin + ds), 10.0 ^ (smax + ds))
    else
        yspan = pd.y_max - pd.y_min
        dy = (dy_px / Float64(max(plot_rect.h, 1.0f0))) * yspan
        ps.zoom_domain = PlotDomain(pd.x_min + dx, pd.x_max + dx, pd.y_min + dy, pd.y_max + dy)
    end
    ps.is_zoomed = true
    return nothing
end

function _step_box_zoom!(ps::PlotState, dom::PlotDomain, plot_rect::Rect,
                         mp::Vec2, inside::Bool, input::InputState, log_y::Bool)::PlotDomain
    if inside && input.mouse_clicked && (input.key_mod & MOD_SHIFT) == UInt16(0)
        ps.box_dragging = true
        ps.box_x0 = clamp(mp.x - plot_rect.x, 0.0f0, plot_rect.w)
        ps.box_y0 = clamp(mp.y - plot_rect.y, 0.0f0, plot_rect.h)
        ps.box_x1 = ps.box_x0
        ps.box_y1 = ps.box_y0
    end
    if ps.box_dragging
        if input.mouse_down
            ps.box_x1 = clamp(mp.x - plot_rect.x, 0.0f0, plot_rect.w)
            ps.box_y1 = clamp(mp.y - plot_rect.y, 0.0f0, plot_rect.h)
        else
            _apply_box_zoom!(ps, dom, plot_rect, log_y)
            ps.box_dragging = false
            ps.is_zoomed && return ps.zoom_domain
        end
    end
    return dom
end

function _step_pan!(ps::PlotState, dom::PlotDomain, plot_rect::Rect,
                    mp::Vec2, inside::Bool, input::InputState, log_y::Bool)::PlotDomain
    shift_click = (input.key_mod & MOD_SHIFT) != UInt16(0) && input.mouse_clicked
    if inside && (input.mouse_right_clicked || shift_click)
        ps.panning = true
        ps.pan_start_x = mp.x
        ps.pan_start_y = mp.y
        ps.pan_domain = dom
    end
    if ps.panning
        if input.mouse_right_down || input.mouse_down
            _apply_pan!(ps, plot_rect, mp, log_y)
            return ps.zoom_domain
        end
        ps.panning = false
    end
    return dom
end

function _step_plot_cursors!(lg::PlotLinkGroup, plot_id::WidgetID, plot_rect::Rect,
                             dom::PlotDomain, mp::Vec2, inside::Bool, input::InputState)::Bool
    !lg.cursors_enabled && return false
    if inside && input.mouse_clicked && (input.key_mod & MOD_SHIFT) == UInt16(0)
        lx = mp.x - plot_rect.x
        c1_px = plot_data_to_px_x(lg.c1_x, dom, plot_rect.w)
        c2_px = plot_data_to_px_x(lg.c2_x, dom, plot_rect.w)
        d1 = abs(lx - c1_px)
        d2 = abs(lx - c2_px)
        if min(d1, d2) <= 9.0f0
            lg.active_cursor = d1 <= d2 ? Int32(1) : Int32(2)
            lg.active_plot_id = plot_id
            return true
        end
    end
    if lg.active_cursor > Int32(0) && lg.active_plot_id == plot_id
        if input.mouse_down
            lx = clamp(mp.x - plot_rect.x, 0.0f0, plot_rect.w)
            nx = clamp(plot_px_to_data_x(lx, dom, plot_rect.w), dom.x_min, dom.x_max)
            if lg.active_cursor == Int32(1)
                lg.c1_x = nx
            else
                lg.c2_x = nx
            end
            return true
        else
            lg.active_cursor = Int32(0)
            lg.active_plot_id = WIDGET_ID_NONE
        end
    end
    return false
end

function _sync_link_after_interaction!(lg::PlotLinkGroup, plot_id::WidgetID,
                                       ps::PlotState, dom::PlotDomain, auto_dom::PlotDomain,
                                       inside::Bool, plot_rect::Rect, mp::Vec2)::Nothing
    if dom.x_min != auto_dom.x_min || dom.x_max != auto_dom.x_max || ps.is_zoomed
        lg.x_zoomed = ps.is_zoomed
        lg.x_min = dom.x_min
        lg.x_max = dom.x_max
    end
    if inside
        lg.hover_valid = true
        lg.hover_x = ps.hover_valid ? ps.hover_x : plot_px_to_data_x(clamp(mp.x - plot_rect.x, 0.0f0, plot_rect.w), dom, plot_rect.w)
        lg.hover_owner = plot_id
    elseif lg.hover_owner == plot_id
        lg.hover_valid = false
        lg.hover_owner = WIDGET_ID_NONE
    end
    return nothing
end

function _plot_handle_legend_click!(ps::PlotState, series::Vector{PlotSeriesView},
                                    cfg::PlotConfig, mp::Vec2, clicked::Bool)::Bool
    (cfg.show_legend && clicked && ps.legend_rect.w > 0.0f0 && ps.legend_row_h > 0.0f0) || return false
    hit_test(ps.legend_rect, mp) || return false
    row_idx = unsafe_trunc(Int, floor((mp.y - ps.legend_rect.y - 4.0f0) / ps.legend_row_h))
    row_idx < 0 && return true
    cur = 0
    @inbounds for si in 1:min(length(series), 64)
        isempty(series[si].label) && continue
        if cur == row_idx
            ps.hidden_mask = ps.hidden_mask ⊻ (UInt64(1) << (si - 1))
            return true
        end
        cur += 1
    end
    return true
end

"""
    update_plot_interaction!(ps::PlotState, plot_rect::Rect, auto_dom::PlotDomain, series::Vector{PlotSeriesView}, cfg::PlotConfig, input::InputState, pointer_allowed::Bool, lg::PlotLinkGroup, has_link::Bool = false, plot_id::WidgetID = WIDGET_ID_NONE) -> PlotDomain

Step box-zoom, wheel-zoom, pan, hover readout, and `C1`/`C2` cursor dragging on `ps` (`0 B` allocation).

The argument order is `(ps, plot_rect, auto_dom, series, cfg, input, pointer_allowed, lg, has_link, plot_id)`. `series` comes before `cfg`. `pointer_allowed`, `lg`, `has_link`, and `plot_id` are positional. `lg` defaults to an unlinked group, `has_link` defaults to `false`, and `plot_id` defaults to [`WIDGET_ID_NONE`](@ref). The return is the [`PlotDomain`](@ref) used for this step.

[`ui_plot!`](@ref) is the call application code makes. This function is the plot-host seam.
"""
function update_plot_interaction!(ps::PlotState, plot_rect::Rect, auto_dom::PlotDomain,
                                  series::Vector{PlotSeriesView}, cfg::PlotConfig,
                                  input::InputState, pointer_allowed::Bool,
                                  lg::PlotLinkGroup = _UNLINKED_PLOT_GROUP,
                                  has_link::Bool = false,
                                  plot_id::WidgetID = WIDGET_ID_NONE)::PlotDomain
    mp = Vec2(input.mouse_x, input.mouse_y)
    base_dom = ps.is_zoomed ? ps.zoom_domain : auto_dom
    dom = (has_link && lg.x_zoomed) ? PlotDomain(lg.x_min, lg.x_max, base_dom.y_min, base_dom.y_max) : base_dom
    if _plot_handle_legend_click!(ps, series, cfg, mp, pointer_allowed && input.mouse_clicked)
        return dom
    end
    if has_link && lg.x_zoomed
        ps.zoom_domain = dom
        ps.is_zoomed = true
    elseif has_link && !lg.x_zoomed && ps.is_zoomed
        reset_plot_zoom!(ps)
        dom = auto_dom
    end
    if !pointer_allowed
        ps.box_dragging = false
        ps.panning = false
        ps.hover_valid = false
        return dom
    end
    inside = hit_test(plot_rect, mp)
    if inside && input.mouse_double_clicked
        reset_plot_zoom!(ps)
        has_link && reset_plot_link!(lg)
        dom = auto_dom
    end
    cursor_drag = has_link && _step_plot_cursors!(lg, plot_id, plot_rect, dom, mp, inside, input)
    if !cursor_drag
        dom = _step_box_zoom!(ps, dom, plot_rect, mp, inside, input, cfg.log_y)
    end
    dom = _step_pan!(ps, dom, plot_rect, mp, inside, input, cfg.log_y)
    if inside && input.wheel_y != 0.0f0
        dom = _apply_wheel_zoom!(ps, dom, plot_rect, mp, input.wheel_y, cfg.log_y)
    end
    y2_min, y2_max = compute_plot_bounds_y2(series, cfg)
    ps.y2_min = y2_min; ps.y2_max = y2_max
    _update_plot_hover!(ps, plot_rect, dom, y2_min, y2_max, series, cfg, mp)
    has_link && _sync_link_after_interaction!(lg, plot_id, ps, dom, auto_dom, inside, plot_rect, mp)
    return dom
end

# ---------------------------------------------------------------------------
# Plot DrawList Emission
# ---------------------------------------------------------------------------

function _plot_header_layout(r::Rect, cfg::PlotConfig, theme::Theme, has_y2::Bool)
    title_fs = r.h < 180.0f0 ? 14.0f0 : clamp(theme.font_sm, 14.0f0, 16.0f0)
    axis_fs = max(theme.font_sm - 3.5f0, 12.0f0)
    tick_fs = max(theme.font_sm - 4.0f0, 12.0f0)
    badge_fs = max(theme.font_sm - 4.0f0, 12.0f0)
    has_title = !isempty(cfg.title)
    has_ylbl = !isempty(cfg.y_label) || (has_y2 && !isempty(cfg.y2_label))
    title_y = r.y + 6.0f0
    axis_y = has_title ? (title_y + title_fs * 1.25f0 + 3.0f0) : (r.y + 7.0f0)
    pad_t = has_ylbl ? ((axis_y - r.y) + axis_fs * 1.25f0 + 5.0f0) :
            (has_title ? ((title_y - r.y) + title_fs * 1.25f0 + 6.0f0) : 14.0f0)
    pad_l = 70.0f0
    pad_r = has_y2 ? 72.0f0 : 16.0f0
    pad_b = isempty(cfg.x_label) ? (tick_fs * 1.25f0 + 12.0f0) : (tick_fs * 1.25f0 + axis_fs * 1.25f0 + 16.0f0)
    return (title_fs = title_fs, axis_fs = axis_fs, tick_fs = tick_fs, badge_fs = badge_fs,
            title_y = title_y, axis_y = axis_y, pad_t = pad_t, pad_l = pad_l, pad_r = pad_r, pad_b = pad_b)
end

function _plot_area_rect(r::Rect, cfg::PlotConfig, has_y2::Bool = !isempty(cfg.y2_label),
                         theme::Theme = default_theme())::Rect
    hl = _plot_header_layout(r, cfg, theme, has_y2)
    pw = max(r.w - hl.pad_l - hl.pad_r, 12.0f0)
    ph = max(r.h - hl.pad_t - hl.pad_b, 12.0f0)
    return Rect(r.x + hl.pad_l, r.y + hl.pad_t, pw, ph)
end

@inline _plot_tick_sci(tv::Float64)::Bool = abs(tv) >= 1e4 || (tv != 0.0 && abs(tv) < 1e-2)

@inline function _measure_plot_tick(atlas::SDFFontAtlas, tv::Float64, tick_fs::Float32, is_log::Bool)::Float32
    is_log && return measure_log10_tick_width(atlas, Int32(round(Int, tv)), tick_fs)
    return _plot_tick_sci(tv) ? measure_sci_width(atlas, tv, tick_fs) : measure_fixed2_width(atlas, Float32(tv), tick_fs)
end

@inline function _draw_plot_tick!(list::DrawList, atlas::SDFFontAtlas, tx::Float32, ty::Float32,
                                  tv::Float64, tick_fs::Float32, col::ColorRGBA, is_log::Bool)::Float32
    is_log && return draw_sdf_log10_tick!(list, atlas, tx, ty, Int32(round(Int, tv)), tick_fs, col)
    return _plot_tick_sci(tv) ? draw_sdf_sci!(list, atlas, tx, ty, tv, tick_fs, col) :
                                draw_sdf_fixed2!(list, atlas, tx, ty, Float32(tv), tick_fs, col)
end

function _emit_plot_grid!(list::DrawList, atlas::SDFFontAtlas, theme::Theme,
                          r::Rect, pr::Rect, dom::PlotDomain, ps::PlotState,
                          cfg::PlotConfig, tick_fs::Float32)::Nothing
    grid_col = with_alpha(theme.border, 0x55)
    tick_col = theme.text_muted
    fill_nice_linear_ticks!(ps.x_ticks, dom.x_min, dom.x_max, Int(cfg.x_ticks_target))
    if cfg.log_y
        fill_nice_log_ticks!(ps.y_ticks, dom.y_min, dom.y_max, Int(cfg.y_ticks_target))
    else
        fill_nice_linear_ticks!(ps.y_ticks, dom.y_min, dom.y_max, Int(cfg.y_ticks_target))
    end
    last_x_right = -1.0f9
    @inbounds for i in 1:length(ps.x_ticks)
        tv = ps.x_ticks[i]
        gx = pr.x + plot_data_to_px_x(tv, dom, pr.w)
        cfg.show_grid && draw!(list, Line(gx, pr.y, gx, pr.y + pr.h), Stroke(grid_col, 1.0f0))
        tw = _measure_plot_tick(atlas, tv, tick_fs, false)
        tx = clamp(gx - tw * 0.5f0, r.x + 4.0f0, r.x + r.w - tw - 4.0f0)
        if tx >= last_x_right + 8.0f0
            _draw_plot_tick!(list, atlas, tx, pr.y + pr.h + 5.0f0, tv, tick_fs, tick_col, false)
            last_x_right = tx + tw
        end
    end
    last_y_py = -1.0f9
    @inbounds for i in 1:length(ps.y_ticks)
        tv = ps.y_ticks[i]
        gy = cfg.log_y ? (pr.y + plot_data_to_px_y(10.0 ^ tv, dom, pr.h, true)) :
                         (pr.y + plot_data_to_px_y(tv, dom, pr.h, false))
        cfg.show_grid && draw!(list, Line(pr.x, gy, pr.x + pr.w, gy), Stroke(grid_col, 1.0f0))
        if abs(gy - last_y_py) >= tick_fs * 1.2f0
            tw = _measure_plot_tick(atlas, tv, tick_fs, cfg.log_y)
            tx = max(r.x + 4.0f0, pr.x - tw - 6.0f0)
            _draw_plot_tick!(list, atlas, tx, gy - tick_fs * 0.55f0, tv, tick_fs, tick_col, cfg.log_y)
            last_y_py = gy
        end
    end
    return nothing
end

function _emit_plot_y2_axis!(list::DrawList, atlas::SDFFontAtlas, theme::Theme,
                             r::Rect, pr::Rect, dom::PlotDomain, y2_min::Float64, y2_max::Float64,
                             ps::PlotState, cfg::PlotConfig, tick_fs::Float32, axis_fs::Float32, axis_y::Float32)::Nothing
    tick_col = theme.text_muted
    if cfg.log_y2
        fill_nice_log_ticks!(ps.y2_ticks, y2_min, y2_max, Int(cfg.y_ticks_target))
    else
        fill_nice_linear_ticks!(ps.y2_ticks, y2_min, y2_max, Int(cfg.y_ticks_target))
    end
    y2_dom = PlotDomain(dom.x_min, dom.x_max, y2_min, y2_max)
    rx = pr.x + pr.w + 6.0f0
    last_y_py = -1.0f9
    @inbounds for i in 1:length(ps.y2_ticks)
        tv = ps.y2_ticks[i]
        gy = cfg.log_y2 ? (pr.y + plot_data_to_px_y(10.0 ^ tv, y2_dom, pr.h, true)) :
                          (pr.y + plot_data_to_px_y(tv, y2_dom, pr.h, false))
        if abs(gy - last_y_py) >= tick_fs * 1.2f0
            _draw_plot_tick!(list, atlas, rx, gy - tick_fs * 0.55f0, tv, tick_fs, tick_col, cfg.log_y2)
            last_y_py = gy
        end
    end
    if !isempty(cfg.y2_label)
        lw = measure_text_width(atlas, cfg.y2_label, axis_fs)
        draw_sdf_text!(list, atlas, max(pr.x + pr.w, r.x + r.w - lw - 10.0f0), axis_y, cfg.y2_label, axis_fs, theme.text_muted)
    end
    return nothing
end

function _bar_min_dx(s::PlotSeriesView, n::Int)::Float64
    min_dx = Inf
    prev_x = NaN
    @inbounds for i in 1:n
        xv = s.xs[_series_idx(s, i)]
        !isfinite(xv) && continue
        if isfinite(prev_x)
            d = abs(xv - prev_x)
            if d > 1e-12 && d < min_dx
                min_dx = d
            end
        end
        prev_x = xv
    end
    return isfinite(min_dx) ? min_dx : 1.0
end

function _emit_plot_bars!(list::DrawList, pr::Rect, dom::PlotDomain,
                          s::PlotSeriesView, n::Int, log_y::Bool,
                          theme::Theme, series_idx::Int, n_series::Int)::Nothing
    xspan = max(dom.x_max - dom.x_min, 1e-12)
    step_dx = _bar_min_dx(s, n)
    group_w = (step_dx / xspan) * Float64(pr.w) * 0.84
    bar_w = clamp(Float32(group_w / Float64(max(n_series, 1))), 2.0f0, 48.0f0)
    dx_off = (Float32(series_idx) - Float32(n_series + 1) * 0.5f0) * bar_w
    base_y = log_y ? (pr.y + pr.h) :
             clamp(pr.y + plot_data_to_px_y(s.fillto, dom, pr.h, false), pr.y, pr.y + pr.h)
    has_colors = length(s.colors) >= n
    border_st = Stroke(with_alpha(theme.bg, 0x90), 0.75f0)
    @inbounds for i in 1:n
        idx = _series_idx(s, i)
        xv = s.xs[idx]; yv = s.ys[idx]
        (!isfinite(xv) || !isfinite(yv)) && continue
        log_y && yv <= 0.0 && continue
        px = pr.x + plot_data_to_px_x(xv, dom, pr.w) + dx_off
        py = pr.y + plot_data_to_px_y(yv, dom, pr.h, log_y)
        col = has_colors ? s.colors[idx] : s.color
        rh = max(abs(base_y - py), 1.5f0)
        ry = py <= base_y ? (base_y - rh) : base_y
        rect = Rect(px - bar_w * 0.5f0, ry, bar_w, rh)
        draw!(list, rect, Fill(col))
        bar_w >= 4.0f0 && draw!(list, rect, border_st)
    end
    return nothing
end

function _flush_decim_bucket!(list::DrawList, st::Stroke, col::Int32,
                              first_y::Float32, min_y::Float32, max_y::Float32, last_y::Float32,
                              has_prev::Bool, prev_x::Float32, prev_y::Float32)::Tuple{Float32, Float32}
    cx = Float32(col)
    if has_prev
        draw!(list, Line(prev_x, prev_y, cx, first_y), st)
    end
    if (max_y - min_y) > 0.25f0
        draw!(list, Line(cx, min_y, cx, max_y), st)
    end
    return (cx, last_y)
end

function _emit_plot_line_decimated!(list::DrawList, pr::Rect, dom::PlotDomain,
                                    s::PlotSeriesView, n::Int, log_y::Bool)::Nothing
    st = Stroke(s.color, s.stroke_w)
    col_min = unsafe_trunc(Int32, floor(pr.x)) - Int32(2)
    col_max = unsafe_trunc(Int32, ceil(pr.x + pr.w)) + Int32(2)
    cur_active = false
    cur_col = Int32(0)
    first_y = 0.0f0; min_y = 0.0f0; max_y = 0.0f0; last_y = 0.0f0
    has_prev = false
    prev_x = 0.0f0; prev_y = 0.0f0

    @inbounds for i in 1:n
        idx = _series_idx(s, i)
        xv = s.xs[idx]; yv = s.ys[idx]
        if !isfinite(xv) || !isfinite(yv) || (log_y && yv <= 0.0)
            if cur_active
                prev_x, prev_y = _flush_decim_bucket!(list, st, cur_col, first_y, min_y, max_y, last_y, has_prev, prev_x, prev_y)
                cur_active = false
            end
            has_prev = false
            continue
        end
        px = pr.x + plot_data_to_px_x(xv, dom, pr.w)
        py = pr.y + plot_data_to_px_y(yv, dom, pr.h, log_y)
        col = unsafe_trunc(Int32, floor(px))
        if col < col_min || col > col_max
            if cur_active
                prev_x, prev_y = _flush_decim_bucket!(list, st, cur_col, first_y, min_y, max_y, last_y, has_prev, prev_x, prev_y)
                has_prev = true; cur_active = false
            end
            has_prev && draw!(list, Line(prev_x, prev_y, px, py), st)
            prev_x = px; prev_y = py; has_prev = true
        elseif !cur_active
            cur_active = true; cur_col = col
            first_y = py; min_y = py; max_y = py; last_y = py
        elseif col == cur_col
            py < min_y && (min_y = py)
            py > max_y && (max_y = py)
            last_y = py
        else
            prev_x, prev_y = _flush_decim_bucket!(list, st, cur_col, first_y, min_y, max_y, last_y, has_prev, prev_x, prev_y)
            has_prev = true; cur_col = col
            first_y = py; min_y = py; max_y = py; last_y = py
        end
    end
    cur_active && _flush_decim_bucket!(list, st, cur_col, first_y, min_y, max_y, last_y, has_prev, prev_x, prev_y)
    return nothing
end

function _emit_plot_line!(list::DrawList, pr::Rect, dom::PlotDomain,
                          s::PlotSeriesView, n::Int, log_y::Bool, decimate::Bool)::Nothing
    if decimate && n > max(Int(ceil(pr.w)) * 2, 16)
        return _emit_plot_line_decimated!(list, pr, dom, s, n, log_y)
    end
    prev_valid = false
    prev_x = 0.0f0; prev_y = 0.0f0
    st = Stroke(s.color, s.stroke_w)
    @inbounds for i in 1:n
        idx = _series_idx(s, i)
        xv = s.xs[idx]; yv = s.ys[idx]
        if !isfinite(xv) || !isfinite(yv) || (log_y && yv <= 0.0)
            prev_valid = false
            continue
        end
        px = pr.x + plot_data_to_px_x(xv, dom, pr.w)
        py = pr.y + plot_data_to_px_y(yv, dom, pr.h, log_y)
        prev_valid && draw!(list, Line(prev_x, prev_y, px, py), st)
        prev_x = px; prev_y = py; prev_valid = true
    end
    return nothing
end

function _emit_plot_scatter!(list::DrawList, pr::Rect, dom::PlotDomain,
                             s::PlotSeriesView, n::Int, log_y::Bool)::Nothing
    st = Fill(s.color)
    @inbounds for i in 1:n
        idx = _series_idx(s, i)
        xv = s.xs[idx]; yv = s.ys[idx]
        (!isfinite(xv) || !isfinite(yv)) && continue
        log_y && yv <= 0.0 && continue
        px = pr.x + plot_data_to_px_x(xv, dom, pr.w)
        py = pr.y + plot_data_to_px_y(yv, dom, pr.h, log_y)
        draw!(list, Circle(px, py, s.point_r), st)
    end
    return nothing
end

function _emit_plot_err_band!(list::DrawList, pr::Rect, dom::PlotDomain,
                              s::PlotSeriesView, n::Int, log_y::Bool)::Nothing
    length(s.y_err) >= n || return nothing
    band_fill = Fill(with_alpha(s.color, 0x38))
    prev_ok = false
    px0 = 0.0f0; py_lo0 = 0.0f0; py_hi0 = 0.0f0
    @inbounds for i in 1:n
        idx = _series_idx(s, i)
        xv = s.xs[idx]; yv = s.ys[idx]; ev = abs(s.y_err[idx])
        if !isfinite(xv) || !isfinite(yv) || !isfinite(ev) || (log_y && yv - ev <= 0.0)
            prev_ok = false
            continue
        end
        px = pr.x + plot_data_to_px_x(xv, dom, pr.w)
        py_lo = pr.y + plot_data_to_px_y(yv - ev, dom, pr.h, log_y)
        py_hi = pr.y + plot_data_to_px_y(yv + ev, dom, pr.h, log_y)
        if prev_ok
            draw!(list, Triangle(Vec2(px0, py_lo0), Vec2(px, py_lo), Vec2(px, py_hi)), band_fill)
            draw!(list, Triangle(Vec2(px0, py_lo0), Vec2(px, py_hi), Vec2(px0, py_hi0)), band_fill)
        end
        px0 = px; py_lo0 = py_lo; py_hi0 = py_hi; prev_ok = true
    end
    return nothing
end

function _emit_plot_step!(list::DrawList, pr::Rect, dom::PlotDomain,
                          s::PlotSeriesView, n::Int, log_y::Bool)::Nothing
    prev_ok = false
    px0 = 0.0f0; py0 = 0.0f0
    st = Stroke(s.color, s.stroke_w)
    @inbounds for i in 1:n
        idx = _series_idx(s, i)
        xv = s.xs[idx]; yv = s.ys[idx]
        if !isfinite(xv) || !isfinite(yv) || (log_y && yv <= 0.0)
            prev_ok = false; continue
        end
        px = pr.x + plot_data_to_px_x(xv, dom, pr.w)
        py = pr.y + plot_data_to_px_y(yv, dom, pr.h, log_y)
        if prev_ok
            draw!(list, Line(px0, py0, px, py0), st)
            draw!(list, Line(px, py0, px, py), st)
        end
        px0 = px; py0 = py; prev_ok = true
    end
    return nothing
end

function _emit_plot_area!(list::DrawList, pr::Rect, dom::PlotDomain,
                          s::PlotSeriesView, n::Int, log_y::Bool)::Nothing
    base_y = log_y ? (pr.y + pr.h) :
             clamp(pr.y + plot_data_to_px_y(s.fillto, dom, pr.h, false), pr.y, pr.y + pr.h)
    afill = Fill(with_alpha(s.color, 0x48))
    st = Stroke(s.color, s.stroke_w)
    prev_ok = false
    px0 = 0.0f0; py0 = 0.0f0
    @inbounds for i in 1:n
        idx = _series_idx(s, i)
        xv = s.xs[idx]; yv = s.ys[idx]
        if !isfinite(xv) || !isfinite(yv) || (log_y && yv <= 0.0)
            prev_ok = false; continue
        end
        px = pr.x + plot_data_to_px_x(xv, dom, pr.w)
        py = pr.y + plot_data_to_px_y(yv, dom, pr.h, log_y)
        if prev_ok
            draw!(list, Triangle(Vec2(px0, base_y), Vec2(px, base_y), Vec2(px, py)), afill)
            draw!(list, Triangle(Vec2(px0, base_y), Vec2(px, py), Vec2(px0, py0)), afill)
            draw!(list, Line(px0, py0, px, py), st)
        end
        px0 = px; py0 = py; prev_ok = true
    end
    return nothing
end

function _emit_plot_series!(list::DrawList, pr::Rect, dom::PlotDomain,
                            y2_min::Float64, y2_max::Float64,
                            s::PlotSeriesView, cfg::PlotConfig,
                            theme::Theme, series_idx::Int, n_series::Int)::Nothing
    n = _series_len(s)
    n <= 0 && return nothing
    is_y2 = s.y_axis == 0x01
    sdom = is_y2 ? PlotDomain(dom.x_min, dom.x_max, y2_min, y2_max) : dom
    is_log = is_y2 ? cfg.log_y2 : cfg.log_y
    !isempty(s.y_err) && _emit_plot_err_band!(list, pr, sdom, s, n, is_log)
    if cfg.kind == PLOT_BAR
        _emit_plot_bars!(list, pr, sdom, s, n, is_log, theme, series_idx, n_series)
    elseif cfg.kind == PLOT_LINE
        _emit_plot_line!(list, pr, sdom, s, n, is_log, cfg.decimate)
    elseif cfg.kind == PLOT_STEP
        _emit_plot_step!(list, pr, sdom, s, n, is_log)
    elseif cfg.kind == PLOT_AREA
        _emit_plot_area!(list, pr, sdom, s, n, is_log)
    else
        _emit_plot_scatter!(list, pr, sdom, s, n, is_log)
    end
    return nothing
end

@inline _emit_plot_markers!(list::DrawList, atlas::SDFFontAtlas, pr::Rect,
                            dom::PlotDomain, cfg::PlotConfig, badge_fs::Float32 = 12.0f0)::Nothing =
    _emit_plot_markers!(list, atlas, pr, dom, 0.0, 1.0, cfg, badge_fs)

function _marker_horiz_x(atlas::SDFFontAtlas, pr::Rect, dom::PlotDomain, y2_dom::PlotDomain,
                         cfg::PlotConfig, idx::Int, py::Float32, is_y2::Bool, badge_fs::Float32)::Float32
    lw = measure_text_width(atlas, (@inbounds cfg.markers[idx].label), badge_fs)
    lx = is_y2 ? max(pr.x + 6.0f0, pr.x + pr.w - lw - 8.0f0) : (pr.x + 6.0f0)
    @inbounds for j in 1:(idx - 1)
        pm = cfg.markers[j]
        (pm.axis == 0x00 || isempty(pm.label) || !isfinite(pm.value)) && continue
        p_y2 = pm.axis == 0x02
        p_y2 == is_y2 || continue
        p_log = p_y2 ? cfg.log_y2 : cfg.log_y
        (p_log && pm.value <= 0.0) && continue
        ppy = pr.y + plot_data_to_px_y(pm.value, p_y2 ? y2_dom : dom, pr.h, p_log)
        if abs(ppy - py) < badge_fs * 1.35f0
            plw = measure_text_width(atlas, pm.label, badge_fs)
            if is_y2
                lx = max(pr.x + 6.0f0, lx - plw - 12.0f0)
            else
                lx = min(lx + plw + 12.0f0, max(pr.x + pr.w - lw - 6.0f0, pr.x + 6.0f0))
            end
        end
    end
    return lx
end

function _emit_plot_markers!(list::DrawList, atlas::SDFFontAtlas, pr::Rect,
                             dom::PlotDomain, y2_min::Float64, y2_max::Float64,
                             cfg::PlotConfig, badge_fs::Float32 = 12.0f0)::Nothing
    isempty(cfg.markers) && return nothing
    y2_dom = PlotDomain(dom.x_min, dom.x_max, y2_min, y2_max)
    @inbounds for i in 1:length(cfg.markers)
        mk = cfg.markers[i]
        !isfinite(mk.value) && continue
        if mk.axis == 0x00
            px = pr.x + plot_data_to_px_x(mk.value, dom, pr.w)
            (px < pr.x || px > pr.x + pr.w) && continue
            draw!(list, Line(px, pr.y, px, pr.y + pr.h), Stroke(mk.color, 1.5f0))
            if !isempty(mk.label)
                lw = measure_text_width(atlas, mk.label, badge_fs)
                lx = clamp(px + 4.0f0, pr.x + 2.0f0, max(pr.x + pr.w - lw - 2.0f0, pr.x + 2.0f0))
                draw_sdf_text!(list, atlas, lx, pr.y + 4.0f0, mk.label, badge_fs, mk.color)
            end
        else
            is_y2 = mk.axis == 0x02
            ydom = is_y2 ? y2_dom : dom
            is_log = is_y2 ? cfg.log_y2 : cfg.log_y
            (is_log && mk.value <= 0.0) && continue
            py = pr.y + plot_data_to_px_y(mk.value, ydom, pr.h, is_log)
            (py < pr.y || py > pr.y + pr.h) && continue
            draw!(list, Line(pr.x, py, pr.x + pr.w, py), Stroke(mk.color, 1.5f0))
            if !isempty(mk.label)
                lx = _marker_horiz_x(atlas, pr, dom, y2_dom, cfg, i, py, is_y2, badge_fs)
                ly = py - badge_fs * 1.25f0 - 2.0f0
                ly < pr.y + 2.0f0 && (ly = py + 3.0f0)
                draw_sdf_text!(list, atlas, lx, ly, mk.label, badge_fs, mk.color)
            end
        end
    end
    return nothing
end

const _DUMMY_PLOT_STATE = PlotState()

@inline _emit_plot_legend!(list::DrawList, atlas::SDFFontAtlas, theme::Theme,
                           pr::Rect, series::Vector{PlotSeriesView},
                           badge_fs::Float32 = 12.0f0, banner_r::Rect = Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0))::Nothing =
    _emit_plot_legend!(list, atlas, theme, pr, series, _DUMMY_PLOT_STATE, badge_fs, banner_r)

function _emit_plot_legend!(list::DrawList, atlas::SDFFontAtlas, theme::Theme,
                            pr::Rect, series::Vector{PlotSeriesView}, ps::PlotState,
                            badge_fs::Float32 = 12.0f0, banner_r::Rect = Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0))::Nothing
    labeled = 0
    max_tw = 0.0f0
    @inbounds for i in 1:length(series)
        lbl = series[i].label
        if !isempty(lbl)
            labeled += 1
            tw = measure_text_width(atlas, lbl, badge_fs)
            tw > max_tw && (max_tw = tw)
        end
    end
    if labeled == 0
        ps.legend_rect = Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
        return nothing
    end
    row_h = badge_fs * 1.45f0
    lw = clamp(max_tw + 32.0f0, 76.0f0, max(pr.w - 16.0f0, 76.0f0))
    lh = Float32(labeled) * row_h + 8.0f0
    lx = pr.x + max(pr.w - lw - 8.0f0, 4.0f0)
    ly = pr.y + 8.0f0
    if banner_r.w > 0.0f0 && lx < banner_r.x + banner_r.w + 6.0f0 && ly < banner_r.y + banner_r.h + 4.0f0
        ly = banner_r.y + banner_r.h + 6.0f0
    end
    ps.legend_rect = Rect(lx, ly, lw, lh)
    ps.legend_row_h = row_h
    draw!(list, RoundedRect(lx, ly, lw, lh, 4.0f0), Fill(with_alpha(theme.surface, 0xe4)))
    draw!(list, RoundedRect(lx, ly, lw, lh, 4.0f0), Stroke(theme.border, 1.0f0))
    row = 0
    @inbounds for i in 1:length(series)
        s = series[i]
        isempty(s.label) && continue
        hid = _series_hidden(ps.hidden_mask, i)
        ry = ly + 4.0f0 + Float32(row) * row_h
        sw_y = ry + (row_h - 9.0f0) * 0.5f0
        sw_r = Rect(lx + 6.0f0, sw_y, 9.0f0, 9.0f0)
        hid ? draw!(list, sw_r, Stroke(s.color, 1.5f0)) : draw!(list, sw_r, Fill(s.color))
        tcol = hid ? theme.text_muted : theme.text
        draw_sdf_text!(list, atlas, lx + 20.0f0, ry + (row_h - badge_fs * 1.15f0) * 0.5f0, s.label, badge_fs, tcol)
        row += 1
    end
    return nothing
end

function _sample_series_y_at_x(series::Vector{PlotSeriesView}, target_x::Float64)::Tuple{Float64, Bool}
    isempty(series) && return (0.0, false)
    s = @inbounds series[1]
    n = _series_len(s)
    n <= 0 && return (0.0, false)
    best_dx = Inf
    best_y = 0.0
    found = false
    step_i = n > 4096 ? max(1, div(n, 2048)) : 1
    @inbounds for i in 1:step_i:n
        idx = _series_idx(s, i)
        xv = s.xs[idx]; yv = s.ys[idx]
        (!isfinite(xv) || !isfinite(yv)) && continue
        d = abs(xv - target_x)
        if d < best_dx
            best_dx = d
            best_y = yv
            found = true
        end
    end
    return (best_y, found)
end

function _cursor_banner_rect(atlas::SDFFontAtlas, pr::Rect, dx::Float64, dy::Float64,
                             hz::Float64, badge_fs::Float32)::Rect
    req_w = measure_text_width(atlas, "Δx:", badge_fs) + measure_fixed2_width(atlas, Float32(dx), badge_fs) +
            measure_text_width(atlas, "Δy:", badge_fs) + measure_fixed2_width(atlas, Float32(dy), badge_fs) +
            measure_text_width(atlas, "f:", badge_fs) + measure_fixed2_width(atlas, Float32(hz), badge_fs) +
            measure_text_width(atlas, "Hz", badge_fs) + 42.0f0
    bw = min(pr.w - 12.0f0, req_w)
    bh = badge_fs * 1.4f0 + 6.0f0
    return Rect(pr.x + 6.0f0, pr.y + 6.0f0, bw, bh)
end

function _emit_plot_cursors!(list::DrawList, atlas::SDFFontAtlas, theme::Theme,
                             pr::Rect, dom::PlotDomain, lg::PlotLinkGroup,
                             series::Vector{PlotSeriesView}, badge_fs::Float32 = 12.0f0)::Rect
    !lg.cursors_enabled && return Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    c1_col = theme.accent_hover
    c2_col = theme.warning
    dx, hz = plot_cursor_delta(lg)
    y1, ok1 = _sample_series_y_at_x(series, lg.c1_x)
    y2, ok2 = _sample_series_y_at_x(series, lg.c2_x)
    dy = (ok1 && ok2) ? (y2 - y1) : 0.0
    br = _cursor_banner_rect(atlas, pr, dx, dy, hz, badge_fs)
    show_banner = br.w >= 120.0f0
    for (cx_val, col, tag) in ((lg.c1_x, c1_col, "C1"), (lg.c2_x, c2_col, "C2"))
        px = pr.x + plot_data_to_px_x(cx_val, dom, pr.w)
        if px >= pr.x && px <= pr.x + pr.w
            draw!(list, Line(px, pr.y, px, pr.y + pr.h), Stroke(col, 1.5f0))
            draw!(list, Triangle(Vec2(px - 5.0f0, pr.y), Vec2(px + 5.0f0, pr.y), Vec2(px, pr.y + 7.0f0)), Fill(col))
            tw = measure_text_width(atlas, tag, badge_fs)
            tx = clamp(px + 4.0f0, pr.x + 2.0f0, max(pr.x + pr.w - tw - 4.0f0, pr.x + 2.0f0))
            ty = pr.y + 4.0f0
            if show_banner && tx < br.x + br.w + 4.0f0 && tx + tw > br.x - 2.0f0
                ty = br.y + br.h + 4.0f0
            end
            draw_sdf_text!(list, atlas, tx, ty, tag, badge_fs, col)
        end
    end
    !show_banner && return Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    draw!(list, RoundedRect(br.x, br.y, br.w, br.h, 4.0f0), Fill(with_alpha(theme.surface_alt, 0xe4)))
    draw!(list, RoundedRect(br.x, br.y, br.w, br.h, 4.0f0), Stroke(theme.border, 1.0f0))
    ty = br.y + (br.h - badge_fs * 1.15f0) * 0.5f0
    cx = draw_sdf_text!(list, atlas, br.x + 6.0f0, ty, "Δx:", badge_fs, theme.text_muted)
    cx = draw_sdf_fixed2!(list, atlas, cx + 2.0f0, ty, Float32(dx), badge_fs, c1_col)
    cx = draw_sdf_text!(list, atlas, cx + 6.0f0, ty, "Δy:", badge_fs, theme.text_muted)
    cx = draw_sdf_fixed2!(list, atlas, cx + 2.0f0, ty, Float32(dy), badge_fs, c2_col)
    cx = draw_sdf_text!(list, atlas, cx + 6.0f0, ty, "f:", badge_fs, theme.text_muted)
    cx = draw_sdf_fixed2!(list, atlas, cx + 2.0f0, ty, Float32(hz), badge_fs, theme.success)
    draw_sdf_text!(list, atlas, cx + 2.0f0, ty, "Hz", badge_fs, theme.text_muted)
    return br
end

function _emit_plot_hover_overlay!(list::DrawList, atlas::SDFFontAtlas, theme::Theme,
                                   pr::Rect, dom::PlotDomain, ps::PlotState,
                                   lg::PlotLinkGroup, has_link::Bool)::Nothing
    if ps.hover_valid
        hx = pr.x + ps.hover_px
        hy = pr.y + ps.hover_py
        draw!(list, Line(hx, pr.y, hx, pr.y + pr.h), Stroke(with_alpha(theme.text_muted, 0x70), 1.0f0))
        draw!(list, Line(pr.x, hy, pr.x + pr.w, hy), Stroke(with_alpha(theme.text_muted, 0x70), 1.0f0))
        draw!(list, Circle(hx, hy, 4.5f0), Fill(theme.accent))
    elseif has_link && lg.hover_valid
        hx = pr.x + plot_data_to_px_x(lg.hover_x, dom, pr.w)
        if hx >= pr.x && hx <= pr.x + pr.w
            draw!(list, Line(hx, pr.y, hx, pr.y + pr.h), Stroke(with_alpha(theme.accent_hover, 0x70), 1.0f0))
        end
    end
    return nothing
end

function _emit_plot_hover_tip!(list::DrawList, atlas::SDFFontAtlas, theme::Theme,
                               r::Rect, pr::Rect, ps::PlotState, badge_fs::Float32)::Nothing
    x_sci = _plot_tick_sci(ps.hover_x)
    xw = x_sci ? measure_sci_width(atlas, ps.hover_x, badge_fs) :
                 measure_fixed2_width(atlas, Float32(ps.hover_x), badge_fs)
    cw = measure_text_width(atlas, ", ", badge_fs)
    yw = measure_sci_width(atlas, ps.hover_y, badge_fs)
    bw = xw + cw + yw + 16.0f0
    bh = badge_fs * 1.35f0 + 8.0f0
    px_abs = pr.x + ps.hover_px
    py_abs = pr.y + ps.hover_py
    raw_x = (px_abs + 10.0f0 + bw > r.x + r.w - 4.0f0) ? (px_abs - bw - 10.0f0) : (px_abs + 10.0f0)
    raw_y = (py_abs - bh - 6.0f0 < r.y + 4.0f0) ? (py_abs + 10.0f0) : (py_abs - bh - 6.0f0)
    tx = clamp(raw_x, r.x + 4.0f0, max(r.x + r.w - bw - 4.0f0, r.x + 4.0f0))
    ty = clamp(raw_y, r.y + 4.0f0, max(r.y + r.h - bh - 4.0f0, r.y + 4.0f0))
    draw!(list, RoundedRect(tx, ty, bw, bh, 4.0f0), Fill(with_alpha(theme.surface_alt, 0xee)))
    draw!(list, RoundedRect(tx, ty, bw, bh, 4.0f0), Stroke(theme.border, 1.0f0))
    tty = ty + (bh - badge_fs * 1.15f0) * 0.5f0
    cx = x_sci ? draw_sdf_sci!(list, atlas, tx + 8.0f0, tty, ps.hover_x, badge_fs, theme.text) :
                 draw_sdf_fixed2!(list, atlas, tx + 8.0f0, tty, Float32(ps.hover_x), badge_fs, theme.text)
    cx = draw_sdf_text!(list, atlas, cx, tty, ", ", badge_fs, theme.text_muted)
    draw_sdf_sci!(list, atlas, cx, tty, ps.hover_y, badge_fs, theme.accent)
    return nothing
end

function _emit_plot!(list::DrawList, buf, atlas::SDFFontAtlas, theme::Theme,
                     r::Rect, req::PlotRenderReq)::Nothing
    ps = req.state
    cfg = req.config
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_md), Fill(theme.surface))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_md), Stroke(theme.border, 1.0f0))
    has_y2 = _has_y2(req.series, cfg)
    hl = _plot_header_layout(r, cfg, theme, has_y2)
    if !isempty(cfg.title)
        draw_sdf_text!(list, atlas, r.x + 12.0f0, hl.title_y, cfg.title, hl.title_fs, theme.text)
    end
    pr = Rect(r.x + hl.pad_l, r.y + hl.pad_t,
              max(r.w - hl.pad_l - hl.pad_r, 12.0f0),
              max(r.h - hl.pad_t - hl.pad_b, 12.0f0))
    draw!(list, pr, Fill(with_alpha(theme.bg, 0xf0)))
    auto_dom = compute_plot_bounds(req.series, cfg)
    base_dom = ps.is_zoomed ? ps.zoom_domain : auto_dom
    dom = (req.has_link && req.link.x_zoomed) ?
        PlotDomain(req.link.x_min, req.link.x_max, base_dom.y_min, base_dom.y_max) : base_dom
    y2_min, y2_max = compute_plot_bounds_y2(req.series, cfg)
    ps.y2_min = y2_min; ps.y2_max = y2_max

    _emit_plot_grid!(list, atlas, theme, r, pr, dom, ps, cfg, hl.tick_fs)
    has_y2 && _emit_plot_y2_axis!(list, atlas, theme, r, pr, dom, y2_min, y2_max, ps, cfg, hl.tick_fs, hl.axis_fs, hl.axis_y)
    if !isempty(cfg.x_label)
        xlw = measure_text_width(atlas, cfg.x_label, hl.axis_fs)
        xlx = clamp(pr.x + (pr.w - xlw) * 0.5f0, r.x + 6.0f0, max(r.x + r.w - xlw - 6.0f0, r.x + 6.0f0))
        draw_sdf_text!(list, atlas, xlx, r.y + r.h - hl.axis_fs * 1.25f0 - 4.0f0,
                       cfg.x_label, hl.axis_fs, theme.text_muted)
    end
    if !isempty(cfg.y_label)
        draw_sdf_text!(list, atlas, r.x + 10.0f0, hl.axis_y, cfg.y_label, hl.axis_fs, theme.text_muted)
    end
    _push_clip!(list, buf, pr)
    n_ser = length(req.series)
    @inbounds for i in 1:n_ser
        _series_hidden(ps.hidden_mask, i) && continue
        _emit_plot_series!(list, pr, dom, y2_min, y2_max, req.series[i], cfg, theme, i, n_ser)
    end
    _emit_plot_markers!(list, atlas, pr, dom, y2_min, y2_max, cfg, hl.badge_fs)
    banner_r = req.has_link ? _emit_plot_cursors!(list, atlas, theme, pr, dom, req.link, req.series, hl.badge_fs) :
                              Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    cfg.show_legend && _emit_plot_legend!(list, atlas, theme, pr, req.series, ps, hl.badge_fs, banner_r)
    if ps.box_dragging
        bx = min(ps.box_x0, ps.box_x1) + pr.x
        by = min(ps.box_y0, ps.box_y1) + pr.y
        bw = abs(ps.box_x1 - ps.box_x0)
        bh = abs(ps.box_y1 - ps.box_y0)
        draw!(list, Rect(bx, by, bw, bh), Fill(with_alpha(theme.accent, 0x30)))
        draw!(list, Rect(bx, by, bw, bh), Stroke(theme.accent, 1.5f0))
    end
    _emit_plot_hover_overlay!(list, atlas, theme, pr, dom, ps, req.link, req.has_link)
    _pop_clip!(list, buf)
    draw!(list, pr, Stroke(theme.border, 1.0f0))
    ps.hover_valid && _emit_plot_hover_tip!(list, atlas, theme, r, pr, ps, hl.badge_fs)
    return nothing
end
