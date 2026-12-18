module Inspection

using Strata
using ..ScalarFields
export Probe, interact!, observe!, draw_probe!, readout!, cell_under, cell_pixel, history_at

mutable struct Probe
    zoom::Float32
    left::Float32
    top::Float32
    i::Int
    j::Int
    dragging::Bool
    last_x::Float32
    last_y::Float32
    history::Vector{Float32}
    cursor::Int
    count::Int
    generation::UInt64
    source::GridSnapshot
    x::GridAxis
    y::GridAxis
    unit::String
end

function Probe(g::GridSnapshot, capacity::Int = 120)
    capacity > 0 || throw(ArgumentError("history capacity must be positive"))
    return Probe(1, 0, 0, cld(g.x.count, 2), cld(g.y.count, 2), false, 0, 0,
                 zeros(Float32, capacity), 0, 0, 0, g, g.x, g.y, g.unit)
end

function cell_under(p::Probe, r::Rect, x::Float32, y::Float32)
    r.x <= x < r.x + r.w && r.y <= y < r.y + r.h || return (0, 0)
    u = p.left + (x - r.x) / (r.w * p.zoom)
    v = p.top + (y - r.y) / (r.h * p.zoom)
    i = clamp(1 + floor(Int, u * p.x.count), 1, p.x.count)
    j = clamp(1 + floor(Int, (1f0 - v) * p.y.count), 1, p.y.count)
    return i, j
end

function cell_pixel(p::Probe, r::Rect)
    u = (p.i - 0.5f0) / p.x.count
    v = (p.y.count - p.j + 0.5f0) / p.y.count
    return r.x + (u - p.left) * r.w * p.zoom, r.y + (v - p.top) * r.h * p.zoom
end

function select!(p, i, j)
    if (p.i, p.j) != (i, j)
        p.i, p.j = i, j
        p.cursor = p.count = 0
    end
end

function interact!(p::Probe, r::Rect, input::InputState, keyboard::Bool)
    x, y = input.mouse_x, input.mouse_y
    i, j = cell_under(p, r, x, y)
    if i != 0
        if input.wheel_y != 0
            old = p.zoom
            p.zoom = clamp(old * 1.25f0 ^ input.wheel_y, 1f0, 32f0)
            p.left += (x - r.x) / r.w * (inv(old) - inv(p.zoom))
            p.top += (y - r.y) / r.h * (inv(old) - inv(p.zoom))
        end
        input.mouse_clicked && select!(p, i, j)
        input.mouse_right_clicked && (p.dragging = true)
    end
    p.dragging &= input.mouse_right_down
    if p.dragging && !input.mouse_right_clicked
        p.left -= (x - p.last_x) / (r.w * p.zoom)
        p.top -= (y - p.last_y) / (r.h * p.zoom)
    end
    p.last_x, p.last_y = x, y
    span = inv(p.zoom)
    if keyboard && input.last_key in (KEY_RIGHT, KEY_LEFT, KEY_UP, KEY_DOWN)
        key = input.last_key
        i = clamp(p.i + (key == KEY_RIGHT) - (key == KEY_LEFT), 1, p.x.count)
        j = clamp(p.j + (key == KEY_UP) - (key == KEY_DOWN), 1, p.y.count)
        select!(p, i, j)
        u, v = (i - 0.5f0) / p.x.count, (p.y.count - j + 0.5f0) / p.y.count
        p.left = clamp(p.left, u - 0.95f0*span, u - 0.05f0*span)
        p.top = clamp(p.top, v - 0.95f0*span, v - 0.05f0*span)
    elseif keyboard && input.last_key == KEY_HOME
        p.zoom = span = 1f0
    end
    p.left = clamp(p.left, 0f0, 1f0 - span)
    p.top = clamp(p.top, 0f0, 1f0 - span)
    return nothing
end

function observe!(p::Probe, g::GridSnapshot)
    if p.source !== g || p.x != g.x || p.y != g.y || p.unit != g.unit
        p.source, p.x, p.y, p.unit = g, g.x, g.y, g.unit
        p.cursor = p.count = 0
        select!(p, min(p.i, g.x.count), min(p.j, g.y.count))
    end
    p.count > 0 && p.generation == g.generation && return false
    p.cursor = mod1(p.cursor + 1, length(p.history))
    p.history[p.cursor] = g.samples[p.i, p.j]
    p.count = min(length(p.history), p.count + 1)
    p.generation = g.generation
    return true
end

function history_at(p::Probe, i::Int)
    1 <= i <= p.count || throw(BoundsError(p.history, i))
    return p.history[mod1(p.cursor - p.count + i, length(p.history))]
end

# The enclosing canvas clips both the enlarged texture and the cursor.
function draw_probe!(list, p, r, texture)
    w, h = r.w * p.zoom, r.h * p.zoom
    draw!(list, Rect(r.x - p.left*w, r.y - p.top*h, w, h), texture)
    x, y = cell_pixel(p, r)
    draw!(list, Circle(x, y, 6f0), Stroke(rgba(0,0,0), 3f0))
    draw!(list, Circle(x, y, 6f0), Stroke(rgba(255,255,255), 1.5f0))
    return nothing
end

function readout!(list, atlas, p, x, y, ink)
    for (label, value, unit) in (("X", center(p.x, p.i), p.x.unit),
                                 ("Y", center(p.y, p.j), p.y.unit),
                                 ("Z", history_at(p, p.count), p.unit))
        draw_sdf_text!(list, atlas, x, y, label, 14f0, ink)
        if isfinite(value)
            draw_sdf_sci!(list, atlas, x + 20f0, y, Float64(value), 14f0, ink)
            draw_sdf_text!(list, atlas, x + 112f0, y, unit, 14f0, ink)
        else
            draw_sdf_text!(list, atlas, x + 20f0, y, "Missing", 14f0, ink)
        end
        x += 160f0
    end
    return nothing
end

function trace!(list, p, r, scale, ink)
    last = NaN32
    dx = r.w / max(1, length(p.history) - 1)
    x = r.x + r.w - (p.count - 1)*dx
    draw!(list, r, Stroke(ink, 0.5f0))
    for i in 1:p.count
        v = history_at(p, i)
        if !isfinite(v)
            last = NaN32
        else
            t = scale.low == scale.high ? 0.5f0 :
                Float32(clamp((Float64(v) - scale.low) / (Float64(scale.high) - scale.low), 0, 1))
            y = r.y + (1f0 - t)*r.h
            isfinite(last) && draw!(list, Line(x - dx, last, x, y), Stroke(ink, 1.5f0))
            last = y
        end
        x += dx
    end
    return nothing
end

end
