# Self-contained Periodic Table Element Viewer (0 B/frame steady-state).
# Physical constants (melting/boiling/sublimation points in K, first ionization
# energy in kJ/mol) are standard public IUPAC/NIST reference data.

using Strata

@enum ElementPhase::UInt8 begin
    PHASE_SOLID  = 1
    PHASE_LIQUID = 2
    PHASE_GAS    = 3
    PHASE_PLASMA = 4
end

struct ElementSpec
    number::Int32
    symbol::String
    name::String
    category::String
    column::Int32
    row::Int32
    melt_k::Float64
    boil_k::Float64
    sublime_k::Float64
    no_solid::Bool
    ionization_kj::Float64
    metal::Bool
end

# Periods 1-4 (Z = 1..36); values are standard public physical constants.
const ELEMENT_TABLE = ElementSpec[
    ElementSpec(1,  "H",  "Hydrogen",   "nonmetal",          1,  1, 13.99,   20.27,   NaN,    false, 1312.0, false),
    ElementSpec(2,  "He", "Helium",     "noble gas",         18, 1, NaN,     4.22,    NaN,    true,  2372.3, false),
    ElementSpec(3,  "Li", "Lithium",    "alkali metal",      1,  2, 453.65,  1603.0,  NaN,    false, 520.2,  true),
    ElementSpec(4,  "Be", "Beryllium",  "alkaline earth",    2,  2, 1560.0,  2742.0,  NaN,    false, 899.5,  true),
    ElementSpec(5,  "B",  "Boron",      "metalloid",         13, 2, 2349.0,  4200.0,  NaN,    false, 800.6,  false),
    ElementSpec(6,  "C",  "Carbon",     "nonmetal",          14, 2, NaN,     NaN,     3915.0, false, 1086.5, false),
    ElementSpec(7,  "N",  "Nitrogen",   "nonmetal",          15, 2, 63.15,   77.36,   NaN,    false, 1402.3, false),
    ElementSpec(8,  "O",  "Oxygen",     "nonmetal",          16, 2, 54.36,   90.20,   NaN,    false, 1313.9, false),
    ElementSpec(9,  "F",  "Fluorine",   "halogen",           17, 2, 53.48,   85.03,   NaN,    false, 1681.0, false),
    ElementSpec(10, "Ne", "Neon",       "noble gas",         18, 2, 24.56,   27.07,   NaN,    false, 2080.7, false),
    ElementSpec(11, "Na", "Sodium",     "alkali metal",      1,  3, 370.94,  1156.1,  NaN,    false, 495.8,  true),
    ElementSpec(12, "Mg", "Magnesium",  "alkaline earth",    2,  3, 923.0,   1363.0,  NaN,    false, 737.7,  true),
    ElementSpec(13, "Al", "Aluminum",   "post-transition",   13, 3, 933.47,  2743.0,  NaN,    false, 577.5,  true),
    ElementSpec(14, "Si", "Silicon",    "metalloid",         14, 3, 1687.0,  3538.0,  NaN,    false, 786.5,  false),
    ElementSpec(15, "P",  "Phosphorus", "nonmetal",          15, 3, 317.3,   553.7,   NaN,    false, 1011.8, false),
    ElementSpec(16, "S",  "Sulfur",     "nonmetal",          16, 3, 388.36,  717.8,   NaN,    false, 999.6,  false),
    ElementSpec(17, "Cl", "Chlorine",   "halogen",           17, 3, 171.6,   239.11,  NaN,    false, 1251.2, false),
    ElementSpec(18, "Ar", "Argon",      "noble gas",         18, 3, 83.81,   87.30,   NaN,    false, 1520.6, false),
    ElementSpec(19, "K",  "Potassium",  "alkali metal",      1,  4, 336.7,   1032.0,  NaN,    false, 418.8,  true),
    ElementSpec(20, "Ca", "Calcium",    "alkaline earth",    2,  4, 1115.0,  1757.0,  NaN,    false, 589.8,  true),
    ElementSpec(21, "Sc", "Scandium",   "transition metal",  3,  4, 1814.0,  3109.0,  NaN,    false, 633.1,  true),
    ElementSpec(22, "Ti", "Titanium",   "transition metal",  4,  4, 1941.0,  3560.0,  NaN,    false, 658.8,  true),
    ElementSpec(23, "V",  "Vanadium",   "transition metal",  5,  4, 2183.0,  3680.0,  NaN,    false, 650.9,  true),
    ElementSpec(24, "Cr", "Chromium",   "transition metal",  6,  4, 2180.0,  2944.0,  NaN,    false, 652.9,  true),
    ElementSpec(25, "Mn", "Manganese",  "transition metal",  7,  4, 1519.0,  2334.0,  NaN,    false, 717.3,  true),
    ElementSpec(26, "Fe", "Iron",       "transition metal",  8,  4, 1811.0,  3134.0,  NaN,    false, 762.5,  true),
    ElementSpec(27, "Co", "Cobalt",     "transition metal",  9,  4, 1768.0,  3200.0,  NaN,    false, 760.4,  true),
    ElementSpec(28, "Ni", "Nickel",     "transition metal",  10, 4, 1728.0,  3003.0,  NaN,    false, 737.1,  true),
    ElementSpec(29, "Cu", "Copper",     "transition metal",  11, 4, 1357.77, 2835.0,  NaN,    false, 745.5,  true),
    ElementSpec(30, "Zn", "Zinc",       "transition metal",  12, 4, 692.68,  1180.0,  NaN,    false, 906.4,  true),
    ElementSpec(31, "Ga", "Gallium",    "post-transition",   13, 4, 302.91,  2673.0,  NaN,    false, 578.8,  true),
    ElementSpec(32, "Ge", "Germanium",  "metalloid",         14, 4, 1211.4,  3106.0,  NaN,    false, 762.0,  false),
    ElementSpec(33, "As", "Arsenic",    "metalloid",         15, 4, NaN,     NaN,     887.0,  false, 947.0,  false),
    ElementSpec(34, "Se", "Selenium",   "nonmetal",          16, 4, 494.0,   958.0,   NaN,    false, 941.0,  false),
    ElementSpec(35, "Br", "Bromine",    "halogen",           17, 4, 265.8,   332.0,   NaN,    false, 1139.9, false),
    ElementSpec(36, "Kr", "Krypton",    "noble gas",         18, 4, 115.78,  119.93,  NaN,    false, 1350.8, false),
]

const EV_ATOMIC_LABELS = ntuple(i -> string(i), 36)
const DIATOMIC_NUMBERS = (Int32(1), Int32(7), Int32(8), Int32(9), Int32(17), Int32(35))

const EV_ATM_PA       = 101_325.0
const EV_BOLTZMANN    = 1.380649e-23
const EV_PLANCK       = 6.62607015e-34
const EV_E_MASS       = 9.1093837139e-31
const EV_GAS_CONST    = 8.31446261815324

function ev_ionized_fraction(el::ElementSpec, kelvin::Float64)::Float64
    (!isfinite(el.ionization_kj) || kelvin <= 0.0) && return 0.0
    kT = EV_BOLTZMANN * kelvin
    saha = 2.0 * (2.0 * pi * EV_E_MASS * kT / (EV_PLANCK * EV_PLANCK))^1.5 *
           exp(-1000.0 * el.ionization_kj / (EV_GAS_CONST * kelvin))
    return sqrt(saha / (saha + EV_ATM_PA / kT))
end

function ev_phase_at(el::ElementSpec, kelvin::Float64)::ElementPhase
    if (isfinite(el.boil_k) && kelvin >= el.boil_k) || (isfinite(el.sublime_k) && kelvin >= el.sublime_k)
        return ev_ionized_fraction(el, kelvin) >= 0.10 ? PHASE_PLASMA : PHASE_GAS
    elseif (isfinite(el.sublime_k) && kelvin < el.sublime_k) || (isfinite(el.melt_k) && kelvin < el.melt_k)
        return PHASE_SOLID
    elseif el.no_solid
        return PHASE_LIQUID
    end
    return PHASE_LIQUID
end

# Visual palette
const EV_BG          = rgba(11, 17, 27)
const EV_PANEL       = rgba(16, 26, 40)
const EV_EDGE        = rgba(43, 60, 82)
const EV_INK         = rgba(238, 244, 250)
const EV_MUTED       = rgba(158, 178, 198)
const EV_QUIET       = rgba(112, 134, 158)
const EV_HEAT        = rgba(255, 173, 107)

const EV_PHASE_COLORS = (
    rgba(110, 226, 192), # Solid
    rgba(92, 200, 255),  # Liquid
    rgba(182, 160, 255), # Gas
    rgba(255, 132, 192), # Plasma
)
const EV_PHASE_FILLS = (
    rgba(20, 50, 46),
    rgba(14, 52, 78),
    rgba(36, 33, 70),
    rgba(58, 26, 58),
)
const EV_PHASE_NAMES = ("Solid", "Liquid", "Gas", "Plasma")

# Virtual 16:9 workspace (1280 x 720)
const EV_VIEW_W      = 1280.0f0
const EV_VIEW_H      = 720.0f0
const EV_MAX_TEMP    = 30_000.0
const EV_TRACK_SPLIT = 0.62
const EV_SPLIT_TEMP  = 6500.0
const EV_TRACK       = Rect(244.0f0, 148.0f0, 988.0f0, 6.0f0)
const EV_PAUSE_BTN   = Rect(1108.0f0, 36.0f0, 148.0f0, 34.0f0)

const EV_PRESETS = (
    ("77 K Liquid N2",   77.36),
    ("298 K Room Temp",  298.15),
    ("1811 K Iron Melts", 1811.0),
    ("5772 K Solar",     5772.0),
    ("25000 K Plasma",   25_000.0),
)
const EV_PRESET_BTNS = ntuple(
    i -> Rect(244.0f0 + 154.0f0 * Float32(i - 1), 184.0f0, 146.0f0, 26.0f0),
    length(EV_PRESETS),
)
const EV_PHASE_DESCS = (
    "Ordered vibrating lattice",
    "Flowing mobile surface",
    "Free / diatomic motion",
    "Saha ionization >= 10%",
)
const EV_GROUP_LABELS  = ntuple(i -> string(i), 18)
const EV_PERIOD_LABELS = ntuple(i -> string(i), 4)

function _ev_fmt_fixed(val::Float64, decimals::Int)::String
    !isfinite(val) && return "N/A"
    neg = val < 0.0
    av = abs(val)
    scale = 10.0^decimals
    rounded = round(Int64, av * scale)
    ip = div(rounded, Int64(scale))
    fp = mod(rounded, Int64(scale))
    s = (neg ? "-" : "") * string(ip)
    decimals == 0 && return s
    fstr = string(fp)
    while ncodeunits(fstr) < decimals
        fstr = "0" * fstr
    end
    return s * "." * fstr
end

function ev_viewport(w::Float32, h::Float32)::Tuple{Float32, Float32, Float32}
    scale = min(w / EV_VIEW_W, h / EV_VIEW_H)
    left = (w - EV_VIEW_W * scale) * 0.5f0
    top  = (h - EV_VIEW_H * scale) * 0.5f0
    return (scale, left, top)
end

function ev_slider_pos(kelvin::Float64)::Float64
    k = clamp(kelvin, 0.0, EV_MAX_TEMP)
    if k <= EV_SPLIT_TEMP
        return EV_TRACK_SPLIT * (k / EV_SPLIT_TEMP)
    end
    return EV_TRACK_SPLIT + (1.0 - EV_TRACK_SPLIT) * ((k - EV_SPLIT_TEMP) / (EV_MAX_TEMP - EV_SPLIT_TEMP))
end

function ev_slider_temp(pos::Float64)::Float64
    f = clamp(pos, 0.0, 1.0)
    if f <= EV_TRACK_SPLIT
        return EV_SPLIT_TEMP * (f / EV_TRACK_SPLIT)
    end
    return EV_SPLIT_TEMP + (EV_MAX_TEMP - EV_SPLIT_TEMP) * ((f - EV_TRACK_SPLIT) / (1.0 - EV_TRACK_SPLIT))
end

@inline ev_col_x(col::Int32)::Float32 = 48.0f0 + Float32(col - 1) * 51.4f0

function ev_tile_bounds(col::Int32, row::Int32)::Rect
    y = 306.0f0 + Float32(row - 1) * 58.0f0
    return Rect(ev_col_x(col), y, 47.4f0, 50.0f0)
end

mutable struct ElementViewerState
    elements::Vector{ElementSpec}
    temperature::Float64
    time::Float32
    selected::Int32
    hovered::Int32
    paused::Bool
    dragging::Bool
    phases::Vector{ElementPhase}
    counts::Vector{Int32}
    temp_str::String
    phase_count_strs::Vector{String}
    sel_meta_str::String
    sel_melt_str::String
    sel_boil_str::String
    sel_ion_str::String
    default_metrics::AppMetrics
end

function _ev_refresh_labels!(st::ElementViewerState)::Nothing
    st.temp_str = _ev_fmt_fixed(st.temperature, 1) * " K"
    for i in 1:4
        st.phase_count_strs[i] = EV_PHASE_NAMES[i] * " " * string(st.counts[i])
    end
    el = st.elements[st.selected]
    st.sel_meta_str = "Z=" * string(el.number) * "  |  " * el.category
    if isfinite(el.sublime_k)
        st.sel_melt_str = "Sublimation: " * _ev_fmt_fixed(el.sublime_k, 1) * " K"
        st.sel_boil_str = "Triple pt < 1 atm"
    else
        st.sel_melt_str = el.no_solid ? "Melting: None (1 atm)" : "Melting: " * _ev_fmt_fixed(el.melt_k, 1) * " K"
        st.sel_boil_str = "Boiling: " * _ev_fmt_fixed(el.boil_k, 1) * " K"
    end
    frac = ev_ionized_fraction(el, st.temperature)
    st.sel_ion_str = "Ionization: " * _ev_fmt_fixed(100.0 * frac, 1) * "%"
    return nothing
end

function ev_update_phases!(st::ElementViewerState)::Nothing
    fill!(st.counts, Int32(0))
    for i in 1:length(st.elements)
        ph = ev_phase_at(st.elements[i], st.temperature)
        st.phases[i] = ph
        st.counts[Int(ph)] += Int32(1)
    end
    _ev_refresh_labels!(st)
    return nothing
end

function ev_set_temperature!(st::ElementViewerState, kelvin::Float64)::Nothing
    t = round(clamp(kelvin, 0.0, EV_MAX_TEMP); digits = 2)
    if t != st.temperature
        st.temperature = t
        ev_update_phases!(st)
    end
    return nothing
end

function ev_set_selected!(st::ElementViewerState, idx::Int32)::Nothing
    c = clamp(idx, Int32(1), Int32(length(st.elements)))
    if c != st.selected
        st.selected = c
        _ev_refresh_labels!(st)
    end
    return nothing
end

function ElementViewerState(; temperature::Float64 = 298.15, selected::Int32 = Int32(26))
    els = copy(ELEMENT_TABLE)
    n = length(els)
    st = ElementViewerState(
        els,
        temperature,
        0.0f0,
        clamp(selected, Int32(1), Int32(n)),
        Int32(0),
        false,
        false,
        fill(PHASE_SOLID, n),
        zeros(Int32, 4),
        "",
        String["", "", "", ""],
        "",
        "",
        "",
        "",
        AppMetrics(),
    )
    ev_update_phases!(st)
    return st
end

# Coordinate helpers for scripted recording and tests
function ev_tile_center(w::Float32, h::Float32, idx::Int)::Tuple{Float32, Float32}
    scale, left, top = ev_viewport(w, h)
    el = ELEMENT_TABLE[idx]
    r = ev_tile_bounds(el.column, el.row)
    return (left + (r.x + r.w * 0.5f0) * scale, top + (r.y + r.h * 0.5f0) * scale)
end

function ev_preset_center(w::Float32, h::Float32, idx::Int)::Tuple{Float32, Float32}
    scale, left, top = ev_viewport(w, h)
    r = EV_PRESET_BTNS[idx]
    return (left + (r.x + r.w * 0.5f0) * scale, top + (r.y + r.h * 0.5f0) * scale)
end

function ev_slider_point(w::Float32, h::Float32, kelvin::Float64)::Tuple{Float32, Float32}
    scale, left, top = ev_viewport(w, h)
    pos = Float32(ev_slider_pos(kelvin))
    vx = EV_TRACK.x + pos * EV_TRACK.w
    vy = EV_TRACK.y + EV_TRACK.h * 0.5f0
    return (left + vx * scale, top + vy * scale)
end

function ev_pause_center(w::Float32, h::Float32)::Tuple{Float32, Float32}
    scale, left, top = ev_viewport(w, h)
    return (left + (EV_PAUSE_BTN.x + EV_PAUSE_BTN.w * 0.5f0) * scale,
            top  + (EV_PAUSE_BTN.y + EV_PAUSE_BTN.h * 0.5f0) * scale)
end

function step_element_viewer!(st::ElementViewerState, input::InputState, dt::Float32, w::Float32, h::Float32)::Nothing
    scale, left, top = ev_viewport(w, h)
    scale > 0.0f0 || return nothing

    mx = (input.mouse_x - left) / scale
    my = (input.mouse_y - top) / scale
    mouse = Vec2(mx, my)

    st.hovered = Int32(0)
    @inbounds for i in 1:length(st.elements)
        el = st.elements[i]
        if hit_test(ev_tile_bounds(el.column, el.row), mouse)
            st.hovered = Int32(i)
            break
        end
    end

    if input.mouse_clicked
        track_hit = Rect(EV_TRACK.x - 10.0f0, EV_TRACK.y - 14.0f0, EV_TRACK.w + 20.0f0, 36.0f0)
        if hit_test(track_hit, mouse)
            st.dragging = true
        elseif hit_test(EV_PAUSE_BTN, mouse)
            st.paused = !st.paused
        elseif st.hovered > Int32(0)
            ev_set_selected!(st, st.hovered)
        else
            for i in 1:length(EV_PRESETS)
                if hit_test(EV_PRESET_BTNS[i], mouse)
                    ev_set_temperature!(st, EV_PRESETS[i][2])
                    break
                end
            end
        end
    end

    if st.dragging
        if input.mouse_down || input.mouse_clicked
            ev_set_temperature!(st, ev_slider_temp(Float64((mx - EV_TRACK.x) / EV_TRACK.w)))
        else
            st.dragging = false
        end
    end

    key = input.last_key
    step_k = (input.key_mod & MOD_SHIFT) == UInt16(0) ? 25.0 : 250.0
    if key == KEY_LEFT
        ev_set_temperature!(st, st.temperature - step_k)
    elseif key == KEY_RIGHT
        ev_set_temperature!(st, st.temperature + step_k)
    elseif key == KEY_HOME
        ev_set_temperature!(st, 0.0)
    elseif key == KEY_END
        ev_set_temperature!(st, EV_MAX_TEMP)
    elseif key == KEY_SPACE
        st.paused = !st.paused
    end

    if !st.paused
        st.time += clamp(dt, 0.0f0, 0.05f0)
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Rendering Helpers (0 B/frame)
# ---------------------------------------------------------------------------

struct _EVCanvas
    list::DrawList
    atlas::SDFFontAtlas
    scale::Float32
    x::Float32
    y::Float32
end

@inline _ev_bounce(x::Float32)::Float32 = 1.0f0 - abs(mod(x, 2.0f0) - 1.0f0)

@inline function _ev_is_diatomic(num::Int32)::Bool
    return num == Int32(1) || num == Int32(7) || num == Int32(8) ||
           num == Int32(9) || num == Int32(17) || num == Int32(35)
end

@inline function _ev_metal_color(num::Int32)::ColorRGBA
    num == Int32(29) && return rgba(244, 162, 114)
    return rgba(206, 226, 246)
end

@inline function _ev_box!(c::_EVCanvas, r::Rect, col::ColorRGBA; radius::Float32 = 0.0f0, border::Bool = false)::Nothing
    rr = RoundedRect(c.x + r.x * c.scale, c.y + r.y * c.scale, r.w * c.scale, r.h * c.scale, radius * c.scale)
    draw!(c.list, rr, border ? Stroke(col, max(1.0f0, c.scale)) : Fill(col))
    return nothing
end

@inline function _ev_dot!(c::_EVCanvas, x::Float32, y::Float32, rad::Float32, col::ColorRGBA)::Nothing
    draw!(c.list, Circle(c.x + x * c.scale, c.y + y * c.scale, rad * c.scale), Fill(col))
    return nothing
end

@inline function _ev_line!(c::_EVCanvas, x1::Float32, y1::Float32, x2::Float32, y2::Float32, col::ColorRGBA, w::Float32 = 1.0f0)::Nothing
    draw!(c.list, Line(c.x + x1 * c.scale, c.y + y1 * c.scale, c.x + x2 * c.scale, c.y + y2 * c.scale), Stroke(col, w * c.scale))
    return nothing
end

@inline function _ev_text!(c::_EVCanvas, x::Float32, y::Float32, txt::String, sz::Float32, col::ColorRGBA = EV_INK;
                           bold::Bool = false, mono::Bool = false, max_w::Float32 = Inf32)::Nothing
    draw_sdf_text_ellipsis!(c.list, c.atlas, c.x + x * c.scale, c.y + y * c.scale, txt,
                            sz * c.scale, col, max_w * c.scale; bold = bold, mono = mono)
    return nothing
end

function _ev_metallic!(c::_EVCanvas, r::Rect, num::Int32, t::Float32)::Nothing
    tint = _ev_metal_color(num)
    alphas = (UInt8(22), UInt8(32), UInt8(44), UInt8(28), UInt8(16), UInt8(8))
    @inbounds for s in 0:5
        _ev_box!(c, Rect(r.x + 2.0f0, r.y + 3.0f0 + Float32(s) * 0.105f0 * r.h, r.w - 4.0f0, 0.11f0 * r.h),
                 with_alpha(tint, alphas[s + 1]); radius = 2.0f0)
    end
    sx = r.x + 8.0f0 + (r.w - 16.0f0) * _ev_bounce(t * 0.24f0 + Float32(num) * 0.19f0)
    _ev_line!(c, sx - 4.0f0, r.y + 4.0f0, sx + 3.0f0, r.y + 16.0f0, with_alpha(tint, UInt8(72)), 1.5f0)
    return nothing
end

function _ev_lattice!(c::_EVCanvas, r::Rect, t::Float32, seed::Float32, col::ColorRGBA, large::Bool)::Nothing
    cols = large ? 6 : 3
    rows = large ? 4 : 3
    start_x = large ? 0.18f0 : 0.56f0
    span_x  = large ? 0.64f0 : 0.30f0
    start_y = large ? 0.24f0 : 0.22f0
    span_y  = large ? 0.50f0 : 0.44f0
    rad = large ? 3.6f0 : 1.55f0
    for row in 0:(rows - 1), col_i in 0:(cols - 1)
        beat = t * 5.0f0 + seed + Float32(row) * 0.8f0 + Float32(col_i) * 0.55f0
        px = r.x + r.w * (start_x + Float32(col_i) * span_x / Float32(cols - 1)) + 0.7f0 * cos(beat)
        py = r.y + r.h * (start_y + Float32(row) * span_y / Float32(rows - 1)) + 0.7f0 * sin(beat)
        if col_i < cols - 1
            _ev_line!(c, px, py, px + r.w * span_x / Float32(cols - 1), py, with_alpha(col, UInt8(82)))
        end
        if row < rows - 1
            _ev_line!(c, px, py, px, py + r.h * span_y / Float32(rows - 1), with_alpha(col, UInt8(70)))
        end
        _ev_dot!(c, px, py, rad + 0.2f0 * sin(beat), with_alpha(col, UInt8(180)))
        _ev_dot!(c, px - 0.3f0 * rad, py - 0.3f0 * rad, 0.33f0 * rad, EV_INK)
    end
    return nothing
end

function _ev_liquid!(c::_EVCanvas, r::Rect, t::Float32, seed::Float32, col::ColorRGBA, large::Bool)::Nothing
    segs = large ? 28 : 12
    dx = (r.w - 6.0f0) / Float32(segs)
    top_frac = large ? 0.50f0 : 0.54f0
    amp = large ? 0.08f0 : 0.06f0
    bottom = r.y + r.h - 3.0f0
    for s in 0:(segs - 1)
        x = r.x + 3.0f0 + Float32(s) * dx
        wave = sin(t * 3.0f0 + seed + Float32(s) * 0.45f0) + 0.4f0 * cos(t * 4.4f0 - Float32(s) * 0.6f0)
        y = r.y + r.h * (top_frac + amp * wave)
        _ev_box!(c, Rect(x, y, dx + 0.4f0, max(1.0f0, bottom - y)), with_alpha(col, UInt8(64)))
        _ev_box!(c, Rect(x, y, dx + 0.4f0, 1.5f0), with_alpha(col, UInt8(195)))
    end
    np = large ? 10 : 4
    for i in 1:np
        px = r.x + r.w * (0.14f0 + 0.72f0 * _ev_bounce(t * 0.45f0 + seed + Float32(i) * 0.31f0))
        py = r.y + r.h * ((large ? 0.60f0 : 0.64f0) + 0.22f0 * _ev_bounce(t * 0.77f0 + Float32(i) * 0.73f0))
        _ev_dot!(c, px, py, large ? 2.8f0 : 1.35f0, with_alpha(col, UInt8(185)))
    end
    return nothing
end

function _ev_gas_plasma!(c::_EVCanvas, r::Rect, el::ElementSpec, ph::ElementPhase, t::Float32, seed::Float32, col::ColorRGBA, large::Bool)::Nothing
    plasma = ph == PHASE_PLASMA
    paired = !plasma && _ev_is_diatomic(el.number)
    speed = plasma ? 1.65f0 : 0.68f0
    rad = large ? 3.2f0 : 1.6f0
    np = large ? 14 : 6
    y_min = large ? 6.0f0 : 5.0f0
    y_span = max(8.0f0, r.h - y_min - (large ? 6.0f0 : 5.0f0))
    for i in 1:np
        fi = Float32(i)
        xpos = _ev_bounce(t * speed * (0.53f0 + 0.13f0 * fi) + seed * 0.17f0 + fi * 0.57f0)
        ypos = _ev_bounce(t * speed * (0.41f0 + 0.10f0 * fi) + seed * 0.26f0 + fi * 0.71f0)
        px = r.x + 5.0f0 + (r.w - 10.0f0) * xpos
        py = r.y + y_min + y_span * ypos
        if plasma
            chg = iseven(i) ? rgba(136, 213, 255) : col
            _ev_dot!(c, px, py, rad * 2.3f0, with_alpha(chg, UInt8(48)))
            _ev_line!(c, px, py, px + (xpos < 0.5f0 ? 5.0f0 : -5.0f0), py - 3.0f0, with_alpha(chg, UInt8(140)), 1.2f0)
            _ev_dot!(c, px, py, iseven(i) ? rad * 0.7f0 : rad, chg)
        elseif paired
            ang = t * 2.2f0 + fi
            dx = 0.85f0 * rad * cos(ang)
            dy = 0.85f0 * rad * sin(ang)
            _ev_dot!(c, px - dx, py - dy, rad, with_alpha(col, UInt8(165)))
            _ev_dot!(c, px + dx, py + dy, rad, col)
        else
            _ev_dot!(c, px, py, rad, with_alpha(col, UInt8(190)))
        end
    end
    return nothing
end

function _ev_sample!(c::_EVCanvas, r::Rect, el::ElementSpec, ph::ElementPhase, t::Float32; large::Bool = false)::Nothing
    pidx = Int(ph)
    col = EV_PHASE_COLORS[pidx]
    _ev_box!(c, r, EV_PHASE_FILLS[pidx]; radius = 5.0f0)
    if (ph == PHASE_SOLID || ph == PHASE_LIQUID) && el.metal
        _ev_metallic!(c, r, el.number, t)
    end
    seed = Float32(el.number) * 0.43f0
    if ph == PHASE_SOLID
        _ev_lattice!(c, r, t, seed, el.metal ? _ev_metal_color(el.number) : col, large)
    elseif ph == PHASE_LIQUID
        _ev_liquid!(c, r, t, seed, el.metal ? _ev_metal_color(el.number) : col, large)
    else
        set_clip!(c.list, c.x + r.x * c.scale, c.y + r.y * c.scale, r.w * c.scale, r.h * c.scale)
        _ev_gas_plasma!(c, r, el, ph, t, seed, col, large)
        reset_clip!(c.list)
    end
    _ev_box!(c, r, with_alpha(col, UInt8(135)); radius = 5.0f0, border = true)
    return nothing
end

function _ev_button!(c::_EVCanvas, r::Rect, txt::String; active::Bool = false)::Nothing
    _ev_box!(c, r, active ? rgba(58, 40, 34) : rgba(24, 36, 52); radius = 5.0f0)
    _ev_box!(c, r, active ? rgba(145, 96, 68) : EV_EDGE; radius = 5.0f0, border = true)
    _ev_text!(c, r.x + 8.0f0, r.y + (r.h - 13.0f0) * 0.5f0, txt, 12.0f0, active ? EV_HEAT : EV_MUTED; max_w = r.w - 14.0f0)
    return nothing
end

function _ev_render_controls!(c::_EVCanvas, st::ElementViewerState)::Nothing
    _ev_box!(c, Rect(24.0f0, 108.0f0, 1232.0f0, 114.0f0), EV_PANEL; radius = 10.0f0)
    _ev_box!(c, Rect(24.0f0, 108.0f0, 1232.0f0, 114.0f0), EV_EDGE; radius = 10.0f0, border = true)
    _ev_text!(c, 44.0f0, 122.0f0, "TEMPERATURE", 10.5f0, EV_HEAT; mono = true)
    _ev_text!(c, 44.0f0, 140.0f0, st.temp_str, 28.0f0, EV_INK; bold = true)
    _ev_text!(c, 44.0f0, 186.0f0, "PRESSURE   1 ATM", 10.0f0, EV_MUTED; mono = true)

    _ev_box!(c, EV_TRACK, rgba(55, 62, 78); radius = 3.0f0)
    filled = Float32(ev_slider_pos(st.temperature)) * EV_TRACK.w
    for seg in 0:19
        off = Float32(seg) * EV_TRACK.w / 20.0f0
        segw = min(filled - off, EV_TRACK.w / 20.0f0)
        segw > 0.0f0 || break
        hot = rgba(235 + div(seg, 2), 185 - 4 * seg, 112 + 4 * seg)
        _ev_box!(c, Rect(EV_TRACK.x + off, EV_TRACK.y, segw + 0.2f0, EV_TRACK.h), hot)
    end
    kx = EV_TRACK.x + filled
    ky = EV_TRACK.y + EV_TRACK.h * 0.5f0
    _ev_dot!(c, kx, ky, 9.0f0, rgba(112, 72, 58))
    _ev_dot!(c, kx, ky, 6.5f0, EV_HEAT)
    _ev_dot!(c, kx, ky, 2.5f0, rgba(255, 238, 215))

    _ev_text!(c, EV_TRACK.x, 162.0f0, "0 K", 10.5f0, EV_MUTED; mono = true)
    sx = EV_TRACK.x + Float32(EV_TRACK_SPLIT) * EV_TRACK.w
    _ev_line!(c, sx, 156.0f0, sx, 161.0f0, EV_QUIET)
    _ev_text!(c, sx - 24.0f0, 162.0f0, "6,500 K", 10.5f0, EV_MUTED; mono = true)
    _ev_text!(c, EV_TRACK.x + EV_TRACK.w - 58.0f0, 162.0f0, "30,000 K", 10.5f0, EV_MUTED; mono = true)

    for i in 1:length(EV_PRESETS)
        _ev_button!(c, EV_PRESET_BTNS[i], EV_PRESETS[i][1]; active = st.temperature == EV_PRESETS[i][2])
    end
    _ev_text!(c, 1028.0f0, 190.0f0, "← / → temp  •  Space pause", 11.0f0, EV_MUTED; max_w = 210.0f0)
    return nothing
end

function _ev_render_table!(c::_EVCanvas, st::ElementViewerState)::Nothing
    _ev_box!(c, Rect(24.0f0, 236.0f0, 966.0f0, 446.0f0), EV_PANEL; radius = 10.0f0)
    _ev_box!(c, Rect(24.0f0, 236.0f0, 966.0f0, 446.0f0), EV_EDGE; radius = 10.0f0, border = true)
    _ev_text!(c, 42.0f0, 250.0f0, "Elements (Periods 1–4)", 18.0f0, EV_INK; bold = true)

    for i in 1:4
        lx = 560.0f0 + Float32(i - 1) * 102.0f0
        _ev_dot!(c, lx, 260.0f0, 3.6f0, EV_PHASE_COLORS[i])
        _ev_text!(c, lx + 10.0f0, 253.0f0, st.phase_count_strs[i], 11.0f0, EV_MUTED; mono = true)
    end
    for i in 1:18
        _ev_text!(c, ev_col_x(Int32(i)) + 17.0f0, 286.0f0, EV_GROUP_LABELS[i], 10.0f0, EV_QUIET; mono = true)
    end
    for i in 1:4
        r1 = ev_tile_bounds(Int32(1), Int32(i))
        _ev_text!(c, 34.0f0, r1.y + 18.0f0, EV_PERIOD_LABELS[i], 10.0f0, EV_QUIET; mono = true)
    end

    @inbounds for i in 1:length(st.elements)
        el = st.elements[i]
        b = ev_tile_bounds(el.column, el.row)
        ph = st.phases[i]
        _ev_sample!(c, b, el, ph, st.time)
        _ev_text!(c, b.x + 4.0f0, b.y + 3.0f0, EV_ATOMIC_LABELS[el.number], 8.5f0, EV_MUTED; mono = true)
        _ev_text!(c, b.x + 4.0f0, b.y + 13.0f0, el.symbol, 16.5f0, EV_INK; bold = true)
        _ev_text!(c, b.x + 4.0f0, b.y + 35.0f0, el.name, 8.5f0, EV_INK; max_w = b.w - 8.0f0)
        if Int32(i) == st.selected || Int32(i) == st.hovered
            _ev_box!(c, b, Int32(i) == st.selected ? EV_HEAT : EV_INK; radius = 5.0f0, border = true)
        end
    end

    # Compact Phase Guide filling the lower region of the Periods 1-4 table card
    _ev_line!(c, 44.0f0, 552.0f0, 970.0f0, 552.0f0, EV_EDGE)
    _ev_text!(c, 44.0f0, 562.0f0, "PHASE STATES AT 1 ATM", 10.0f0, EV_MUTED; mono = true)
    for i in 1:4
        cx = 44.0f0 + Float32(i - 1) * 234.0f0
        cr = Rect(cx, 582.0f0, 224.0f0, 74.0f0)
        col = EV_PHASE_COLORS[i]
        _ev_box!(c, cr, EV_PHASE_FILLS[i]; radius = 6.0f0)
        _ev_box!(c, cr, with_alpha(col, UInt8(110)); radius = 6.0f0, border = true)
        _ev_dot!(c, cx + 14.0f0, 599.0f0, 3.6f0, col)
        _ev_text!(c, cx + 24.0f0, 591.0f0, EV_PHASE_NAMES[i], 13.0f0, col; bold = true)
        _ev_text!(c, cx + 136.0f0, 593.0f0, st.phase_count_strs[i], 10.5f0, EV_INK; mono = true, max_w = 80.0f0)
        _ev_text!(c, cx + 12.0f0, 622.0f0, EV_PHASE_DESCS[i], 10.5f0, EV_MUTED; max_w = 200.0f0)
    end
    return nothing
end

function _ev_render_detail!(c::_EVCanvas, st::ElementViewerState)::Nothing
    _ev_box!(c, Rect(1004.0f0, 236.0f0, 252.0f0, 446.0f0), EV_PANEL; radius = 10.0f0)
    _ev_box!(c, Rect(1004.0f0, 236.0f0, 252.0f0, 446.0f0), EV_EDGE; radius = 10.0f0, border = true)
    el = st.elements[st.selected]
    ph = st.phases[st.selected]
    pidx = Int(ph)
    col = EV_PHASE_COLORS[pidx]

    _ev_text!(c, 1020.0f0, 250.0f0, "SELECTED ELEMENT", 10.5f0, EV_MUTED; mono = true)
    _ev_sample!(c, Rect(1020.0f0, 272.0f0, 220.0f0, 152.0f0), el, ph, st.time; large = true)
    _ev_box!(c, Rect(1028.0f0, 280.0f0, 42.0f0, 26.0f0), with_alpha(EV_BG, UInt8(220)); radius = 4.0f0)
    _ev_text!(c, 1036.0f0, 285.0f0, el.symbol, 14.0f0, EV_INK; bold = true)

    _ev_text!(c, 1020.0f0, 438.0f0, el.name, 24.0f0, EV_INK; bold = true, max_w = 220.0f0)
    _ev_text!(c, 1020.0f0, 468.0f0, st.sel_meta_str, 12.0f0, EV_MUTED; max_w = 220.0f0)

    _ev_box!(c, Rect(1020.0f0, 496.0f0, 220.0f0, 30.0f0), EV_PHASE_FILLS[pidx]; radius = 5.0f0)
    _ev_dot!(c, 1034.0f0, 511.0f0, 3.5f0, col)
    _ev_text!(c, 1044.0f0, 503.0f0, EV_PHASE_NAMES[pidx], 13.0f0, col; bold = true)
    _ev_text!(c, 1146.0f0, 504.0f0, st.temp_str, 11.5f0, EV_MUTED; mono = true)

    _ev_text!(c, 1020.0f0, 540.0f0, st.sel_melt_str, 12.0f0, EV_INK; mono = true)
    _ev_text!(c, 1020.0f0, 564.0f0, st.sel_boil_str, 12.0f0, EV_INK; mono = true)
    _ev_line!(c, 1020.0f0, 590.0f0, 1240.0f0, 590.0f0, EV_EDGE)
    if ph == PHASE_GAS || ph == PHASE_PLASMA
        _ev_text!(c, 1020.0f0, 604.0f0, st.sel_ion_str, 12.0f0, col; mono = true)
    end
    _ev_text!(c, 1020.0f0, 650.0f0, "Select a tile to inspect an element.", 11.0f0, EV_QUIET; max_w = 220.0f0)
    return nothing
end

function build_element_viewer_frame!(list::DrawList, st::ElementViewerState, ui::UIContext,
                                     w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    reset!(list)
    draw!(list, Rect(0.0f0, 0.0f0, w, h), Fill(EV_BG))
    scale, ox, oy = ev_viewport(w, h)
    c = _EVCanvas(list, ui.atlas, scale, ox, oy)

    _ev_line!(c, 26.0f0, 24.0f0, 42.0f0, 19.0f0, EV_HEAT, 2.0f0)
    _ev_line!(c, 26.0f0, 29.0f0, 39.0f0, 25.0f0, EV_HEAT, 2.0f0)
    _ev_line!(c, 26.0f0, 34.0f0, 36.0f0, 31.0f0, EV_HEAT, 2.0f0)
    _ev_text!(c, 50.0f0, 19.0f0, "STRATA  /  ELEMENT VIEWER", 11.0f0, EV_HEAT; mono = true)
    _ev_text!(c, 24.0f0, 35.0f0, "Periodic Table", 36.0f0, EV_INK; bold = true)
    _ev_text!(c, 26.0f0, 78.0f0, "Heat the elements and watch their particles change motion.", 12.5f0, EV_MUTED)
    _ev_button!(c, EV_PAUSE_BTN, st.paused ? "Resume Motion" : "Pause Motion"; active = st.paused)

    _ev_render_controls!(c, st)
    _ev_render_table!(c, st)
    _ev_render_detail!(c, st)
    _ev_text!(c, 26.0f0, 694.0f0, "Phase estimates at 1 atm (Saha ionization >= 10% shown as Plasma). Particle motion is illustrative.", 11.0f0, EV_MUTED)
    return nothing
end

build_element_viewer_frame!(list::DrawList, st::ElementViewerState, ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_element_viewer_frame!(list, st, ui, w, h, st.default_metrics)
