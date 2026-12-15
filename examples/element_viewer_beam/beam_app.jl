# Electron Beam Variant of Strata's Periodic Table Element Viewer.
# Reuses the untouched Periodic Table UI from `../element_viewer/element_viewer_app.jl`
# and adds a CASINO-style Electron Beam mode fed by a side-loaded untrimmed NeXLCore
# worker over Strata's ShmBridge (0 B/frame steady-state and during worker ingestion).

using Strata
using Strata.Shm

include(joinpath(@__DIR__, "..", "element_viewer", "element_viewer_app.jl"))
include(joinpath(@__DIR__, "beam_elements.jl"))
include(joinpath(@__DIR__, "beam_protocol.jl"))

const BEAM_TAB_TABLE = UInt8(0)
const BEAM_TAB_BEAM  = UInt8(1)

const BEAM_MIN_KEV = 1.0
const BEAM_MAX_KEV = 30.0

const BEAM_TAB_TABLE_BTN = Rect(964.0f0, 26.0f0, 144.0f0, 34.0f0)
const BEAM_TAB_BEAM_BTN  = Rect(1116.0f0, 26.0f0, 144.0f0, 34.0f0)

const BEAM_KEV_TRACK     = Rect(248.0f0, 114.0f0, 760.0f0, 6.0f0)
const BEAM_KEV_PRESETS   = (
    ("2 keV",  2.0),
    ("5 keV",  5.0),
    ("10 keV", 10.0),
    ("20 keV", 20.0),
    ("30 keV", 30.0),
)
const BEAM_KEV_PRESET_BTNS = ntuple(
    i -> Rect(248.0f0 + 96.0f0 * Float32(i - 1), 145.0f0, 88.0f0, 24.0f0),
    length(BEAM_KEV_PRESETS),
)

const BEAM_ELEM_PREV_BTN = Rect(1038.0f0, 100.0f0, 74.0f0, 28.0f0)
const BEAM_ELEM_NEXT_BTN = Rect(1328.0f0, 100.0f0, 74.0f0, 28.0f0)

const BEAM_QUICK_ELEMS = (
    (Int32(6),   "C"),
    (Int32(13),  "Al"),
    (Int32(26),  "Fe"),
    (Int32(29),  "Cu"),
    (Int32(79),  "Au"),
    (Int32(92),  "U"),
    (Int32(118), "Og"),
)
const BEAM_QUICK_BTNS = ntuple(
    i -> Rect(1038.0f0 + 52.0f0 * Float32(i - 1), 145.0f0, 48.0f0, 24.0f0),
    length(BEAM_QUICK_ELEMS),
)

const BEAM_PLOT_PANEL = Rect(20.0f0, 186.0f0, 1128.0f0, 682.0f0)
const BEAM_PLOT_AREA  = Rect(106.0f0, 272.0f0, 1012.0f0, 540.0f0)
const BEAM_RUN_BTN    = Rect(1176.0f0, 822.0f0, 228.0f0, 30.0f0)

# Preallocated single-glyph strings for 0 B/frame live-counter rendering
const BEAM_DIGITS = ("0", "1", "2", "3", "4", "5", "6", "7", "8", "9")
const BEAM_DOT    = "."
const BEAM_MINUS  = "-"
const BEAM_PCT    = "%"
const BEAM_SLASH  = "/"

mutable struct ElementViewerBeamState
    ev::ElementViewerState
    host::ShmBridge
    owns_host::Bool
    active_tab::UInt8
    energy_kev::Float64
    dragging_kev::Bool
    cmd_gen::Int32
    cmd_dirty::Bool
    pause_dirty::Bool
    frames_received::Int64
    worker_alive::Bool
    worker_seen::Bool
    worker_status::ShmStatus
    has_matching_data::Bool
    worker_proc::Union{Nothing, ShmWorkerProcess}
    worker_missing_manifest::Bool
    last_stats::BeamSnapshotStats
    log_buf::LogBuffer
    kev_str::String
    el_pill_str::String
    mass_str::String
    density_str::String
    r_ko_str::String
    r_ko_label_str::String
    bulk_label_str::String
end

function _beam_fmt_range(um::Float64)::String
    !isfinite(um) && return "N/A"
    if um >= 10_000.0
        return _ev_fmt_fixed(um / 10_000.0, 2) * " cm"
    elseif um >= 1000.0
        return _ev_fmt_fixed(um / 1000.0, 2) * " mm"
    elseif um >= 1.0
        return _ev_fmt_fixed(um, 2) * " um"
    else
        return _ev_fmt_fixed(um * 1000.0, 1) * " nm"
    end
end

function _beam_fmt_density(rho::Float64)::String
    (!isfinite(rho) || rho <= 0.0) && return "N/A"
    if rho < 0.05
        exp10 = 0
        m = rho
        while m < 1.0 && exp10 > -12
            m *= 10.0
            exp10 -= 1
        end
        scaled = round(Int64, m * 100.0)
        if scaled >= Int64(1000)
            scaled = div(scaled, Int64(10))
            exp10 += 1
        end
        ip = div(scaled, Int64(100))
        fp = mod(scaled, Int64(100))
        fstr = fp < Int64(10) ? ("0" * string(fp)) : string(fp)
        return string(ip) * "." * fstr * "e" * string(exp10)
    elseif rho < 10.0
        scaled = round(Int64, rho * 1000.0)
        ip = div(scaled, Int64(1000))
        fp = mod(scaled, Int64(1000))
        fstr = fp < Int64(10) ? ("00" * string(fp)) : (fp < Int64(100) ? ("0" * string(fp)) : string(fp))
        return string(ip) * "." * fstr
    else
        return _ev_fmt_fixed(rho, 2)
    end
end

function _beam_refresh_labels!(st::ElementViewerBeamState)::Nothing
    el = st.ev.elements[st.ev.selected]
    bd = BEAM_ELEMENT_DATA[Int(st.ev.selected)]
    st.kev_str = _ev_fmt_fixed(st.energy_kev, 1) * " keV"
    st.el_pill_str = el.symbol * " (" * string(el.number) * ")"
    mest = bd.mass_estimated ? " (est.)" : ""
    dest = bd.density_estimated ? " (est.)" : ""
    st.mass_str = "Mass:    " * _ev_fmt_fixed(bd.atomic_mass, 2) * " u" * mest
    st.density_str = "Density: " * _beam_fmt_density(bd.density_g_cm3) * " g/cm3" * dest
    r_ko = beam_kanaya_okayama_um(bd, st.energy_kev)
    st.r_ko_str = _beam_fmt_range(r_ko) * (bd.density_estimated ? " (est.)" : "")
    st.r_ko_label_str = "R_KO = " * st.r_ko_str
    st.bulk_label_str = el.symbol * " BULK (z >= 0)"
    return nothing
end

function ElementViewerBeamState(host::ShmBridge;
                                owns_host::Bool = true,
                                active_tab::UInt8 = BEAM_TAB_TABLE,
                                selected::Int32 = Int32(29),
                                energy_kev::Float64 = 20.0)::ElementViewerBeamState
    ev = ElementViewerState(; selected = selected)
    st = ElementViewerBeamState(
        ev, host, owns_host, active_tab,
        clamp(energy_kev, BEAM_MIN_KEV, BEAM_MAX_KEV),
        false, Int32(1), true, false, Int64(0),
        false, false, SHM_STATUS_BOOTING, false,
        nothing, false,
        BeamSnapshotStats(), LogBuffer(128),
        "", "", "", "", "", "", "",
    )
    _beam_refresh_labels!(st)
    return st
end

function beam_set_tab!(st::ElementViewerBeamState, tab::UInt8)::Nothing
    if st.active_tab != tab
        st.active_tab = tab
        st.pause_dirty = true
    end
    return nothing
end

function beam_set_paused!(st::ElementViewerBeamState, paused::Bool)::Nothing
    st.ev.paused = paused
    st.pause_dirty = true
    return nothing
end

function beam_set_energy!(st::ElementViewerBeamState, kev::Float64)::Nothing
    k = round(clamp(kev, BEAM_MIN_KEV, BEAM_MAX_KEV) * 10.0) * 0.1
    if k != st.energy_kev
        st.energy_kev = k
        st.cmd_gen += Int32(1)
        st.cmd_dirty = true
        st.has_matching_data = false
        _beam_refresh_labels!(st)
    end
    return nothing
end

function beam_set_selected!(st::ElementViewerBeamState, idx::Int32)::Nothing
    prev = st.ev.selected
    ev_set_selected!(st.ev, idx)
    if st.ev.selected != prev
        st.cmd_gen += Int32(1)
        st.cmd_dirty = true
        st.has_matching_data = false
        _beam_refresh_labels!(st)
    end
    return nothing
end

function beam_flush_cmds!(st::ElementViewerBeamState)::Nothing
    st.host.is_open || return nothing
    if st.cmd_dirty
        bd = BEAM_ELEMENT_DATA[Int(st.ev.selected)]
        cmd = beam_cmd_set_target(bd.number, st.cmd_gen, st.energy_kev, bd.density_g_cm3)
        if shm_send_cmd!(st.host, cmd)
            st.cmd_dirty = false
        end
    end
    if st.pause_dirty
        if shm_send_cmd!(st.host, beam_cmd_set_pause(st.ev.paused))
            st.pause_dirty = false
        end
    end
    return nothing
end

function beam_poll_worker!(st::ElementViewerBeamState)::Nothing
    st.host.is_open || return nothing
    shm_host_heartbeat!(st.host)
    if shm_acquire!(st.host)
        st.frames_received += Int64(1)
        st.last_stats = beam_read_stats(st.host)
    end
    shm_drain_logs!(st.host, st.log_buf)
    st.worker_status = shm_worker_status(st.host)

    wp = st.worker_proc
    if wp !== nothing
        restarted = shm_check_and_restart!(wp, st.log_buf; max_restarts = 4, bridge = st.host,
                                           backoff_base_s = 0.25, backoff_max_s = 8.0, reset_window_s = 60.0)
        if restarted
            st.frames_received = Int64(0)
            st.last_stats = BeamSnapshotStats()
            st.cmd_gen += Int32(1)
            st.cmd_dirty = true
            st.pause_dirty = true
        end
        pid_ok = !restarted && (wp.pid > Int32(0)) &&
                 (shm_worker_pid(st.host) == Int64(wp.pid)) &&
                 Strata._shm_worker_alive(wp)
        st.worker_alive = shm_worker_alive(st.host; timeout_ms = 2500.0) && pid_ok
    else
        st.worker_alive = shm_worker_alive(st.host; timeout_ms = 2500.0)
    end

    if st.worker_alive || st.frames_received > Int64(0)
        st.worker_seen = true
    end
    st.has_matching_data = st.worker_alive &&
                           (st.frames_received > Int64(0)) &&
                           (st.last_stats.z == st.ev.elements[st.ev.selected].number) &&
                           (st.last_stats.gen == st.cmd_gen) &&
                           (st.last_stats.n_sim > Int32(0))
    return nothing
end

function step_element_viewer_beam!(st::ElementViewerBeamState, input::InputState,
                                   dt::Float32, w::Float32, h::Float32)::Nothing
    beam_poll_worker!(st)
    beam_flush_cmds!(st)

    scale, left, top = ev_viewport(w, h)
    if scale > 0.0f0
        mx = (input.mouse_x - left) / scale
        my = (input.mouse_y - top) / scale
        mouse = Vec2(mx, my)

        if input.mouse_clicked
            if hit_test(BEAM_TAB_TABLE_BTN, mouse)
                beam_set_tab!(st, BEAM_TAB_TABLE)
                return nothing
            elseif hit_test(BEAM_TAB_BEAM_BTN, mouse)
                beam_set_tab!(st, BEAM_TAB_BEAM)
                return nothing
            end
        end

        if input.last_key == KEY_TAB
            beam_set_tab!(st, st.active_tab == BEAM_TAB_TABLE ? BEAM_TAB_BEAM : BEAM_TAB_TABLE)
            return nothing
        end

        if st.active_tab == BEAM_TAB_BEAM
            if input.mouse_clicked
                track_hit = Rect(BEAM_KEV_TRACK.x - 10.0f0, BEAM_KEV_TRACK.y - 14.0f0,
                                 BEAM_KEV_TRACK.w + 20.0f0, 36.0f0)
                if hit_test(track_hit, mouse)
                    st.dragging_kev = true
                elseif hit_test(EV_PAUSE_BTN, mouse)
                    beam_set_paused!(st, !st.ev.paused)
                elseif hit_test(BEAM_ELEM_PREV_BTN, mouse)
                    beam_set_selected!(st, st.ev.selected > Int32(1) ? st.ev.selected - Int32(1) : Int32(118))
                elseif hit_test(BEAM_ELEM_NEXT_BTN, mouse)
                    beam_set_selected!(st, st.ev.selected < Int32(118) ? st.ev.selected + Int32(1) : Int32(1))
                elseif hit_test(BEAM_RUN_BTN, mouse)
                    beam_set_paused!(st, false)
                    st.cmd_gen += Int32(1)
                    st.cmd_dirty = true
                    st.has_matching_data = false
                else
                    for i in 1:length(BEAM_KEV_PRESETS)
                        if hit_test(BEAM_KEV_PRESET_BTNS[i], mouse)
                            beam_set_energy!(st, BEAM_KEV_PRESETS[i][2])
                            break
                        end
                    end
                    for i in 1:length(BEAM_QUICK_ELEMS)
                        if hit_test(BEAM_QUICK_BTNS[i], mouse)
                            beam_set_selected!(st, BEAM_QUICK_ELEMS[i][1])
                            break
                        end
                    end
                end
            end

            if st.dragging_kev
                if input.mouse_down || input.mouse_clicked
                    frac = clamp(Float64((mx - BEAM_KEV_TRACK.x) / BEAM_KEV_TRACK.w), 0.0, 1.0)
                    beam_set_energy!(st, BEAM_MIN_KEV + frac * (BEAM_MAX_KEV - BEAM_MIN_KEV))
                else
                    st.dragging_kev = false
                end
            end

            key = input.last_key
            step_e = (input.key_mod & MOD_SHIFT) == UInt16(0) ? 0.5 : 5.0
            if key == KEY_LEFT
                beam_set_energy!(st, st.energy_kev - step_e)
            elseif key == KEY_RIGHT
                beam_set_energy!(st, st.energy_kev + step_e)
            elseif key == KEY_HOME
                beam_set_energy!(st, BEAM_MIN_KEV)
            elseif key == KEY_END
                beam_set_energy!(st, BEAM_MAX_KEV)
            elseif key == KEY_SPACE
                beam_set_paused!(st, !st.ev.paused)
            end

            if !st.ev.paused
                st.ev.time += clamp(dt, 0.0f0, 0.05f0)
            end
            beam_flush_cmds!(st)
            return nothing
        end
    end

    prev_sel = st.ev.selected
    prev_paused = st.ev.paused
    step_element_viewer!(st.ev, input, dt, w, h)
    if st.ev.paused != prev_paused
        st.pause_dirty = true
    end
    if st.ev.selected != prev_sel
        st.cmd_gen += Int32(1)
        st.cmd_dirty = true
        st.has_matching_data = false
        _beam_refresh_labels!(st)
    end
    beam_flush_cmds!(st)
    return nothing
end

# ---------------------------------------------------------------------------
# 0 B/frame Numeric Drawing Helpers (no String allocation)
# ---------------------------------------------------------------------------

function _beam_draw_uint!(c::_EVCanvas, x::Float32, y::Float32, val::Int64,
                          sz::Float32, col::ColorRGBA)::Float32
    adv = sz * 0.60f0
    v = val < Int64(0) ? -val : val
    if val < Int64(0)
        _ev_text!(c, x, y, BEAM_MINUS, sz, col; mono = true)
        x += adv
    end
    if v == Int64(0)
        _ev_text!(c, x, y, BEAM_DIGITS[1], sz, col; mono = true)
        return x + adv
    end
    pow10 = Int64(1)
    while div(v, pow10) >= Int64(10)
        pow10 *= Int64(10)
    end
    while pow10 > Int64(0)
        d = Int(div(v, pow10))
        _ev_text!(c, x, y, BEAM_DIGITS[d + 1], sz, col; mono = true)
        x += adv
        v = mod(v, pow10)
        pow10 = div(pow10, Int64(10))
    end
    return x
end

function _beam_draw_fixed!(c::_EVCanvas, x::Float32, y::Float32, val::Float64, decimals::Int,
                           sz::Float32, col::ColorRGBA)::Float32
    adv = sz * 0.60f0
    if !isfinite(val)
        _ev_text!(c, x, y, BEAM_MINUS, sz, col; mono = true)
        return x + adv
    end
    if val < 0.0
        _ev_text!(c, x, y, BEAM_MINUS, sz, col; mono = true)
        x += adv
        val = -val
    end
    scale = decimals == 2 ? 100.0 : (decimals == 1 ? 10.0 : 1.0)
    rounded = round(Int64, val * scale)
    ip = div(rounded, Int64(scale))
    fp = mod(rounded, Int64(scale))
    x = _beam_draw_uint!(c, x, y, ip, sz, col)
    decimals == 0 && return x
    _ev_text!(c, x, y, BEAM_DOT, sz, col; mono = true)
    x += adv * 0.75f0
    if decimals == 2 && fp < Int64(10)
        _ev_text!(c, x, y, BEAM_DIGITS[1], sz, col; mono = true)
        x += adv
    end
    return _beam_draw_uint!(c, x, y, fp, sz, col)
end

@inline function _beam_energy_color(en::Float32)::ColorRGBA
    t = clamp(en, 0.0f0, 1.0f0)
    if t >= 0.5f0
        u = (t - 0.5f0) * 2.0f0
        r = UInt8(round(Int, 250.0f0 - 160.0f0 * u))
        g = UInt8(round(Int, 195.0f0 + 45.0f0 * u))
        b = UInt8(round(Int, 70.0f0 + 185.0f0 * u))
        return rgba(r, g, b, UInt8(210))
    else
        u = t * 2.0f0
        r = UInt8(round(Int, 220.0f0 + 30.0f0 * u))
        g = UInt8(round(Int, 58.0f0 + 137.0f0 * u))
        b = UInt8(round(Int, 48.0f0 + 22.0f0 * u))
        return rgba(r, g, b, UInt8(195))
    end
end

function _beam_render_tabs!(c::_EVCanvas, st::ElementViewerBeamState)::Nothing
    _ev_button!(c, BEAM_TAB_TABLE_BTN, "Periodic Table"; active = st.active_tab == BEAM_TAB_TABLE)
    _ev_button!(c, BEAM_TAB_BEAM_BTN, "Electron Beam"; active = st.active_tab == BEAM_TAB_BEAM)
    return nothing
end

function _beam_render_controls!(c::_EVCanvas, st::ElementViewerBeamState)::Nothing
    _ev_box!(c, Rect(20.0f0, 80.0f0, 1400.0f0, 96.0f0), EV_PANEL; radius = 10.0f0)
    _ev_box!(c, Rect(20.0f0, 80.0f0, 1400.0f0, 96.0f0), EV_EDGE; radius = 10.0f0, border = true)

    _ev_text!(c, 40.0f0, 91.0f0, "INCIDENT BEAM", 10.0f0, rgba(92, 200, 255); mono = true)
    _ev_text!(c, 40.0f0, 108.0f0, st.kev_str, 26.0f0, EV_INK; bold = true)
    _ev_text!(c, 40.0f0, 148.0f0, "TARGET  298.15 K", 10.0f0, EV_MUTED; mono = true)

    _ev_box!(c, BEAM_KEV_TRACK, rgba(55, 62, 78); radius = 3.0f0)
    frac = Float32((st.energy_kev - BEAM_MIN_KEV) / (BEAM_MAX_KEV - BEAM_MIN_KEV))
    filled = clamp(frac, 0.0f0, 1.0f0) * BEAM_KEV_TRACK.w
    _ev_box!(c, Rect(BEAM_KEV_TRACK.x, BEAM_KEV_TRACK.y, filled, BEAM_KEV_TRACK.h), rgba(92, 200, 255); radius = 3.0f0)
    kx = BEAM_KEV_TRACK.x + filled
    ky = BEAM_KEV_TRACK.y + BEAM_KEV_TRACK.h * 0.5f0
    _ev_dot!(c, kx, ky, 9.0f0, rgba(35, 78, 110))
    _ev_dot!(c, kx, ky, 6.5f0, rgba(92, 200, 255))
    _ev_dot!(c, kx, ky, 2.5f0, rgba(235, 248, 255))

    _ev_text!(c, BEAM_KEV_TRACK.x, 126.0f0, "1 keV", 10.0f0, EV_MUTED; mono = true)
    _ev_text!(c, BEAM_KEV_TRACK.x + BEAM_KEV_TRACK.w * 0.48f0, 126.0f0, "15 keV", 10.0f0, EV_MUTED; mono = true)
    _ev_text!(c, BEAM_KEV_TRACK.x + BEAM_KEV_TRACK.w - 44.0f0, 126.0f0, "30 keV", 10.0f0, EV_MUTED; mono = true)

    for i in 1:length(BEAM_KEV_PRESETS)
        _ev_button!(c, BEAM_KEV_PRESET_BTNS[i], BEAM_KEV_PRESETS[i][1]; active = st.energy_kev == BEAM_KEV_PRESETS[i][2])
    end

    _ev_text!(c, 1038.0f0, 86.0f0, "ELEMENT TARGET", 10.0f0, EV_MUTED; mono = true)
    _ev_button!(c, BEAM_ELEM_PREV_BTN, "< Prev")
    _ev_box!(c, Rect(1120.0f0, 100.0f0, 200.0f0, 28.0f0), rgba(22, 34, 50); radius = 5.0f0)
    _ev_box!(c, Rect(1120.0f0, 100.0f0, 200.0f0, 28.0f0), EV_EDGE; radius = 5.0f0, border = true)
    _ev_text!(c, 1134.0f0, 106.0f0, st.el_pill_str, 13.0f0, EV_INK; bold = true, max_w = 172.0f0)
    _ev_button!(c, BEAM_ELEM_NEXT_BTN, "Next >")

    for i in 1:length(BEAM_QUICK_ELEMS)
        _ev_button!(c, BEAM_QUICK_BTNS[i], BEAM_QUICK_ELEMS[i][2];
                    active = st.ev.selected == BEAM_QUICK_ELEMS[i][1])
    end
    return nothing
end

@inline function beam_estimate_banner(bd::BeamElementData)::Tuple{UInt8, String}
    if bd.number >= Int32(104)
        return (UInt8(2), "SUPERHEAVY (Z>=104) - estimated density & mass, unmeasured")
    elseif bd.density_estimated
        return (UInt8(2), "ESTIMATED DENSITY / MASS - theoretical prediction, unmeasured")
    elseif bd.mass_estimated
        return (UInt8(1), "RADIOACTIVE - longest-lived isotope mass number (measured density)")
    end
    return (UInt8(0), "")
end

@inline function beam_overlay_message(st::ElementViewerBeamState)::String
    st.has_matching_data && return ""
    if !st.worker_alive
        if st.worker_missing_manifest && !st.worker_seen
            return "Worker env not instantiated - run Pkg.instantiate() in worker/ (showing R_KO)"
        end
        return st.worker_seen ?
            "Worker stalled or offline (showing Kanaya-Okayama fallback)" :
            "Starting NeXLCore worker... (showing Kanaya-Okayama fallback)"
    end
    if st.ev.paused
        return "Beam paused - press Space or Resume Beam to simulate"
    end
    return "Simulating NeXLCore trajectories..."
end

@inline function _beam_plot_span_um(st::ElementViewerBeamState)::Float32
    bd = BEAM_ELEMENT_DATA[Int(st.ev.selected)]
    r_ko = beam_kanaya_okayama_um(bd, st.energy_kev)
    span_um = Float32(max(0.05, r_ko * 1.25))
    if st.has_matching_data && isfinite(st.last_stats.max_depth_um) && st.last_stats.max_depth_um > 0.0
        span_um = max(span_um, Float32(st.last_stats.max_depth_um * 1.15))
    end
    return span_um
end

@inline function beam_worker_badge(st::ElementViewerBeamState)::Tuple{String, ColorRGBA}
    if !st.worker_alive
        return st.worker_seen ?
            ("WORKER STALLED / GONE", rgba(248, 113, 113)) :
            ("WORKER STARTING", rgba(248, 113, 113))
    elseif st.ev.paused
        return ("WORKER PAUSED", rgba(255, 173, 107))
    elseif st.has_matching_data
        return ("WORKER LIVE", rgba(110, 226, 192))
    end
    return ("WORKER SYNC", rgba(255, 173, 107))
end

function _beam_render_plot!(c::_EVCanvas, st::ElementViewerBeamState)::Nothing
    _ev_box!(c, BEAM_PLOT_PANEL, EV_PANEL; radius = 10.0f0)
    _ev_box!(c, BEAM_PLOT_PANEL, EV_EDGE; radius = 10.0f0, border = true)

    el = st.ev.elements[st.ev.selected]
    bd = BEAM_ELEMENT_DATA[Int(st.ev.selected)]

    _ev_text!(c, 40.0f0, 200.0f0, "Monte Carlo Electron Trajectories (2D Side View: X vs Depth Z)", 16.5f0, EV_INK; bold = true)
    _ev_text!(c, 40.0f0, 224.0f0, "NeXLCore.jl: Liljequist1989 elastic scattering + JoyLuo energy loss (ShmBridge worker)", 11.0f0, EV_MUTED)

    b_kind, b_txt = beam_estimate_banner(bd)
    if b_kind != UInt8(0)
        b_fill = b_kind == UInt8(2) ? rgba(74, 48, 22) : rgba(32, 46, 68)
        b_edge = b_kind == UInt8(2) ? rgba(245, 158, 11) : rgba(92, 200, 255)
        b_ink  = b_kind == UInt8(2) ? rgba(253, 224, 71) : rgba(186, 230, 253)
        _ev_box!(c, Rect(652.0f0, 198.0f0, 476.0f0, 28.0f0), b_fill; radius = 5.0f0)
        _ev_box!(c, Rect(652.0f0, 198.0f0, 476.0f0, 28.0f0), b_edge; radius = 5.0f0, border = true)
        _ev_text!(c, 664.0f0, 205.0f0, b_txt, 11.0f0, b_ink; bold = true, max_w = 452.0f0)
    end

    # Plot canvas
    pa = BEAM_PLOT_AREA
    _ev_box!(c, pa, rgba(9, 14, 22); radius = 6.0f0)
    _ev_box!(c, pa, EV_EDGE; radius = 6.0f0, border = true)

    r_ko = beam_kanaya_okayama_um(bd, st.energy_kev)
    span_um = _beam_plot_span_um(st)
    half_x_um = span_um * 0.72f0

    # Surface (z = 0) at 12% down from top of plot area (vacuum above, bulk below)
    surf_y = pa.y + pa.h * 0.12f0
    depth_px = pa.h * 0.84f0
    center_x = pa.x + pa.w * 0.5f0
    px_per_um_z = depth_px / span_um
    px_per_um_x = (pa.w * 0.46f0) / half_x_um

    # Subtle bulk fill below z = 0
    _ev_box!(c, Rect(pa.x + 1.0f0, surf_y, pa.w - 2.0f0, pa.y + pa.h - surf_y - 1.0f0),
             rgba(14, 22, 34))

    # Grid lines at 25%, 50%, 75%, 100% of span_um
    for q in 1:4
        gy = surf_y + depth_px * (Float32(q) * 0.25f0)
        _ev_line!(c, pa.x + 4.0f0, gy, pa.x + pa.w - 4.0f0, gy, rgba(30, 44, 62), 1.0f0)
        # Depth tick label (0 B/frame)
        val_um = Float64(span_um) * (0.25 * Float64(q))
        if span_um >= 1000.0f0
            _beam_draw_fixed!(c, pa.x - 66.0f0, gy - 6.0f0, val_um / 1000.0, 2, 10.0f0, EV_MUTED)
        else
            _beam_draw_fixed!(c, pa.x - 66.0f0, gy - 6.0f0, val_um, 2, 10.0f0, EV_MUTED)
        end
    end
    _ev_text!(c, pa.x - 80.0f0, surf_y - 6.0f0, span_um >= 1000.0f0 ? "0 mm" : "0 um", 10.0f0, EV_MUTED; mono = true)

    # Surface line & incident beam arrow
    _ev_line!(c, pa.x + 2.0f0, surf_y, pa.x + pa.w - 2.0f0, surf_y, rgba(110, 226, 192), 1.6f0)
    _ev_text!(c, pa.x + 10.0f0, pa.y + 8.0f0, "VACUUM", 9.5f0, EV_QUIET; mono = true)
    _ev_text!(c, pa.x + 10.0f0, surf_y + 8.0f0, st.bulk_label_str, 9.5f0, EV_MUTED; mono = true)
    _ev_line!(c, center_x, pa.y + 8.0f0, center_x, surf_y, rgba(92, 200, 255), 2.5f0)
    _ev_dot!(c, center_x, surf_y, 3.5f0, rgba(220, 245, 255))

    # Draw Kanaya-Okayama range marker line
    ko_y = surf_y + Float32(r_ko) * px_per_um_z
    if ko_y <= pa.y + pa.h - 4.0f0
        _ev_line!(c, pa.x + 6.0f0, ko_y, pa.x + pa.w - 6.0f0, ko_y, with_alpha(EV_HEAT, UInt8(140)), 1.2f0)
        _ev_text!(c, pa.x + pa.w - 140.0f0, ko_y - 14.0f0, st.r_ko_label_str, 10.0f0, EV_HEAT; mono = true)
    end

    set_clip!(c.list, c.x + pa.x * c.scale, c.y + pa.y * c.scale, pa.w * c.scale, pa.h * c.scale)
    if st.has_matching_data
        npts = Int(st.last_stats.n_points)
        xs = shm_reader_xs(st.host)
        zs = shm_reader_ys(st.host, 1)
        es = shm_reader_ys(st.host, 2)
        tids = shm_reader_ys(st.host, 3)
        lim = min(npts, length(xs), length(zs), length(es), length(tids))
        @inbounds for i in 2:lim
            if tids[i] == tids[i - 1]
                x0 = center_x + Float32(xs[i - 1]) * px_per_um_x
                y0 = surf_y   + Float32(zs[i - 1]) * px_per_um_z
                x1 = center_x + Float32(xs[i]) * px_per_um_x
                y1 = surf_y   + Float32(zs[i]) * px_per_um_z
                col = _beam_energy_color(Float32(es[i - 1]))
                _ev_line!(c, x0, y0, x1, y1, col, 1.2f0)
            end
        end
    else
        # Graceful fallback schematic when worker is starting/absent
        rad_x = Float32(r_ko) * px_per_um_x * 0.65f0
        rad_z = Float32(r_ko) * px_per_um_z
        for k in -4:4
            ang = Float32(k) * 0.24f0
            ex = center_x + sin(ang) * rad_x
            ez = surf_y + cos(ang) * rad_z * 0.85f0
            _ev_line!(c, center_x, surf_y, ex, ez, with_alpha(rgba(92, 200, 255), UInt8(80)), 1.4f0)
        end
    end
    reset_clip!(c.list)

    if !st.has_matching_data
        msg = beam_overlay_message(st)
        _ev_box!(c, Rect(center_x - 240.0f0, surf_y + 120.0f0, 480.0f0, 40.0f0), with_alpha(EV_PANEL, UInt8(230)); radius = 6.0f0)
        _ev_box!(c, Rect(center_x - 240.0f0, surf_y + 120.0f0, 480.0f0, 40.0f0), EV_EDGE; radius = 6.0f0, border = true)
        _ev_text!(c, center_x - 220.0f0, surf_y + 133.0f0, msg, 12.0f0, EV_HEAT; bold = true, max_w = 440.0f0)
    end

    # Energy color legend bar at bottom of plot panel
    _ev_text!(c, 106.0f0, 830.0f0, "Energy:", 10.5f0, EV_MUTED; mono = true)
    for seg in 0:15
        en = 1.0f0 - Float32(seg) / 15.0f0
        _ev_box!(c, Rect(168.0f0 + Float32(seg) * 14.0f0, 832.0f0, 13.0f0, 10.0f0), _beam_energy_color(en))
    end
    _ev_text!(c, 168.0f0, 846.0f0, "E0", 9.5f0, EV_MUTED; mono = true)
    _ev_text!(c, 366.0f0, 846.0f0, "50 eV", 9.5f0, EV_MUTED; mono = true)
    _ev_text!(c, 450.0f0, 832.0f0, "Arrows: <- / -> keV  •  Tab: switch view  •  Space: pause", 10.5f0, EV_MUTED)
    return nothing
end

function _beam_render_stats!(c::_EVCanvas, st::ElementViewerBeamState)::Nothing
    _ev_box!(c, Rect(1160.0f0, 186.0f0, 260.0f0, 682.0f0), EV_PANEL; radius = 10.0f0)
    _ev_box!(c, Rect(1160.0f0, 186.0f0, 260.0f0, 682.0f0), EV_EDGE; radius = 10.0f0, border = true)

    el = st.ev.elements[st.ev.selected]
    _ev_text!(c, 1176.0f0, 198.0f0, "TARGET ELEMENT", 10.0f0, EV_MUTED; mono = true)
    _ev_text!(c, 1176.0f0, 218.0f0, el.name, 22.0f0, EV_INK; bold = true, max_w = 228.0f0)
    _ev_text!(c, 1176.0f0, 246.0f0, st.ev.sel_meta_str, 11.5f0, EV_MUTED; max_w = 228.0f0)
    _ev_text!(c, 1176.0f0, 274.0f0, st.mass_str, 11.5f0, EV_INK; mono = true, max_w = 228.0f0)
    _ev_text!(c, 1176.0f0, 296.0f0, st.density_str, 11.5f0, EV_INK; mono = true, max_w = 228.0f0)

    _ev_line!(c, 1176.0f0, 326.0f0, 1404.0f0, 326.0f0, EV_EDGE)
    _ev_text!(c, 1176.0f0, 340.0f0, "KANAYA-OKAYAMA RANGE", 10.0f0, EV_HEAT; mono = true)
    _ev_text!(c, 1176.0f0, 360.0f0, st.r_ko_str, 20.0f0, EV_INK; bold = true, max_w = 228.0f0)

    _ev_line!(c, 1176.0f0, 398.0f0, 1404.0f0, 398.0f0, EV_EDGE)
    _ev_text!(c, 1176.0f0, 412.0f0, "MONTE CARLO WORKER", 10.0f0, rgba(92, 200, 255); mono = true)

    badge_txt, badge_col = beam_worker_badge(st)
    _ev_box!(c, Rect(1176.0f0, 434.0f0, 228.0f0, 26.0f0), rgba(20, 34, 50); radius = 5.0f0)
    _ev_dot!(c, 1190.0f0, 447.0f0, 3.5f0, badge_col)
    _ev_text!(c, 1200.0f0, 440.0f0, badge_txt, 11.0f0, badge_col; bold = true)

    s = st.last_stats
    # Simulated / Backscattered counts (0 B/frame)
    _ev_text!(c, 1176.0f0, 478.0f0, "Electrons:", 11.0f0, EV_MUTED; mono = true)
    _beam_draw_uint!(c, 1276.0f0, 478.0f0, st.has_matching_data ? Int64(s.n_sim) : Int64(0), 11.5f0, EV_INK)

    _ev_text!(c, 1176.0f0, 500.0f0, "Backscatter:", 11.0f0, EV_MUTED; mono = true)
    _beam_draw_uint!(c, 1276.0f0, 500.0f0, st.has_matching_data ? Int64(s.n_bse) : Int64(0), 11.5f0, EV_INK)

    _ev_text!(c, 1176.0f0, 522.0f0, "Eta (BSE):", 11.0f0, EV_MUTED; mono = true)
    px = _beam_draw_fixed!(c, 1276.0f0, 522.0f0, st.has_matching_data ? (s.eta * 100.0) : 0.0, 1, 11.5f0, rgba(110, 226, 192))
    _ev_text!(c, px, 522.0f0, BEAM_PCT, 11.5f0, rgba(110, 226, 192); mono = true)

    use_mm = _beam_plot_span_um(st) >= 1000.0f0
    d_scale = use_mm ? 0.001 : 1.0
    _ev_text!(c, 1176.0f0, 544.0f0, use_mm ? "Max Z (mm):" : "Max Z (um):", 11.0f0, EV_MUTED; mono = true)
    _beam_draw_fixed!(c, 1288.0f0, 544.0f0, st.has_matching_data ? (s.max_depth_um * d_scale) : 0.0, 2, 11.5f0, EV_INK)

    _ev_text!(c, 1176.0f0, 566.0f0, use_mm ? "MeanMaxZ(mm):" : "MeanMaxZ(um):", 11.0f0, EV_MUTED; mono = true)
    _beam_draw_fixed!(c, 1288.0f0, 566.0f0, st.has_matching_data ? (s.mean_depth_um * d_scale) : 0.0, 2, 11.5f0, EV_INK)

    _ev_line!(c, 1176.0f0, 600.0f0, 1404.0f0, 600.0f0, EV_EDGE)
    _ev_text!(c, 1176.0f0, 614.0f0, "WORKER GC TELEMETRY", 10.0f0, EV_MUTED; mono = true)

    _ev_text!(c, 1176.0f0, 638.0f0, "GC Time %:", 11.0f0, EV_MUTED; mono = true)
    px2 = _beam_draw_fixed!(c, 1276.0f0, 638.0f0, st.worker_alive ? s.gc_pct : 0.0, 1, 11.5f0, EV_HEAT)
    _ev_text!(c, px2, 638.0f0, BEAM_PCT, 11.5f0, EV_HEAT; mono = true)

    _ev_text!(c, 1176.0f0, 660.0f0, "Alloc MB/s:", 11.0f0, EV_MUTED; mono = true)
    _beam_draw_fixed!(c, 1276.0f0, 660.0f0, st.worker_alive ? s.alloc_mbs : 0.0, 1, 11.5f0, EV_INK)

    _ev_text!(c, 1176.0f0, 682.0f0, "Steps/s:", 11.0f0, EV_MUTED; mono = true)
    _beam_draw_uint!(c, 1276.0f0, 682.0f0, st.worker_alive ? round(Int64, s.steps_per_s) : Int64(0), 11.5f0, EV_INK)

    _ev_text!(c, 1176.0f0, 704.0f0, "UI Alloc:", 11.0f0, EV_MUTED; mono = true)
    _ev_text!(c, 1276.0f0, 704.0f0, "0 B/frame", 11.5f0, rgba(110, 226, 192); bold = true)

    _ev_button!(c, BEAM_RUN_BTN, "Re-run 1000 Electrons")
    return nothing
end

function build_element_viewer_beam_frame!(list::DrawList, st::ElementViewerBeamState, ui::UIContext,
                                          w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    if st.active_tab == BEAM_TAB_TABLE
        build_element_viewer_frame!(list, st.ev, ui, w, h, metrics)
        scale, ox, oy = ev_viewport(w, h)
        c = _EVCanvas(list, ui.atlas, scale, ox, oy)
        _beam_render_tabs!(c, st)
        return nothing
    end

    reset!(list)
    draw!(list, Rect(0.0f0, 0.0f0, w, h), Fill(EV_BG))
    scale, ox, oy = ev_viewport(w, h)
    c = _EVCanvas(list, ui.atlas, scale, ox, oy)

    _ev_line!(c, 22.0f0, 18.0f0, 38.0f0, 13.0f0, EV_HEAT, 2.0f0)
    _ev_line!(c, 22.0f0, 23.0f0, 35.0f0, 19.0f0, EV_HEAT, 2.0f0)
    _ev_line!(c, 22.0f0, 28.0f0, 32.0f0, 25.0f0, EV_HEAT, 2.0f0)
    _ev_text!(c, 46.0f0, 13.0f0, "STRATA  /  ELEMENT VIEWER + ELECTRON BEAM", 10.5f0, EV_HEAT; mono = true)
    _ev_text!(c, 20.0f0, 27.0f0, "Electron Beam", 30.0f0, EV_INK; bold = true)
    _ev_text!(c, 260.0f0, 42.0f0, "CASINO-style NeXLCore Monte Carlo trajectories over ShmBridge.", 12.0f0, EV_MUTED)
    _beam_render_tabs!(c, st)
    _ev_button!(c, EV_PAUSE_BTN, st.ev.paused ? "Resume Beam" : "Pause Beam"; active = st.ev.paused)

    _beam_render_controls!(c, st)
    _beam_render_plot!(c, st)
    _beam_render_stats!(c, st)
    _ev_text!(c, 22.0f0, 876.0f0, "Physics: NIST NeXLCore (Liljequist1989 + JoyLuo) in untrimmed worker; UI holds 0 B/frame.", 10.5f0, EV_MUTED)
    return nothing
end

build_element_viewer_beam_frame!(list::DrawList, st::ElementViewerBeamState, ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_element_viewer_beam_frame!(list, st, ui, w, h, st.ev.default_metrics)

# ---------------------------------------------------------------------------
# Stale SHM Cleanup Helpers (safe foreign-PID / EPERM liveness)
# ---------------------------------------------------------------------------

function _beam_parse_stale_shm_pid(name::String)::Int32
    startswith(name, "strata_evb_") || return Int32(0)
    rest = SubString(name, 12)
    isempty(rest) && return Int32(0)
    for i in 1:ncodeunits(rest)
        b = codeunit(rest, i)
        (b >= UInt8('0') && b <= UInt8('9')) || return Int32(0)
    end
    pid = tryparse(Int32, rest)
    return (pid !== nothing && pid > Int32(0)) ? pid : Int32(0)
end

function _beam_pid_is_alive(pid::Int32)::Bool
    pid <= Int32(0) && return false
    if Sys.islinux()
        isdir("/proc/" * string(pid)) && return true
        isdir("/proc") && return false
    end
    Sys.iswindows() && return _beam_pid_is_alive_windows(pid)
    rc = ccall(:kill, Cint, (Cint, Cint), pid, Cint(0))
    return rc == Cint(0) || Libc.errno() == Cint(1) # EPERM means live process owned by another user
end

# Windows has no libc kill(2); query the process handle instead.
function _beam_pid_is_alive_windows(pid::Int32)::Bool
    PROCESS_QUERY_LIMITED_INFORMATION = UInt32(0x1000)
    ERROR_ACCESS_DENIED = UInt32(5)
    STILL_ACTIVE = UInt32(259)
    h = ccall((:OpenProcess, "kernel32"), stdcall, Ptr{Cvoid}, (UInt32, Int32, UInt32),
              PROCESS_QUERY_LIMITED_INFORMATION, Int32(0), UInt32(pid))
    if h == C_NULL
        # Access denied means the process exists but belongs to another user.
        return ccall((:GetLastError, "kernel32"), stdcall, UInt32, ()) == ERROR_ACCESS_DENIED
    end
    code = Ref{UInt32}(0)
    ok = ccall((:GetExitCodeProcess, "kernel32"), stdcall, Int32, (Ptr{Cvoid}, Ptr{UInt32}), h, code)
    ccall((:CloseHandle, "kernel32"), stdcall, Int32, (Ptr{Cvoid},), h)
    return ok != Int32(0) && code[] == STILL_ACTIVE
end

function _beam_shm_unlink(shm_name::String)::Cint
    return ccall(:shm_unlink, Cint, (Cstring,), shm_name)
end

function _beam_cleanup_stale_shm_in!(shm_dir::String, alive_fn::F, unlink_fn::U, self_pid::Int32)::Int where {F, U}
    isdir(shm_dir) || return 0
    entries = try
        readdir(shm_dir)
    catch
        return 0
    end
    unlinked = 0
    for entry in entries
        pid = _beam_parse_stale_shm_pid(entry)
        (pid > Int32(0) && pid != self_pid) || continue
        if !alive_fn(pid)
            unlink_fn("/" * entry)
            unlinked += 1
        end
    end
    return unlinked
end

function _beam_cleanup_stale_shm!()::Int
    Sys.islinux() || return 0
    return _beam_cleanup_stale_shm_in!("/dev/shm", _beam_pid_is_alive, _beam_shm_unlink, Int32(getpid()))
end
