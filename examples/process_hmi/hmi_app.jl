include("../demo_theme.jl")

# Strata Vacuum & Thermal P&ID Process Controller Workstation HMI (M5 + M6).
# Demonstrates Milestone 5 & 6 capabilities end-to-end at 0 B/frame & juliac --trim=safe:
#   - Plot v3: StripBuffer (full run history, 0 clipping), Min-Max Decimation, Dual-Y,
#     PlotLinkGroup (synced X-zoom/pan/hover + draggable C1/C2 cursors)
#   - Workstation Chrome: Menu Bar, Status Bar, Collapsible Sections, Toasts, Shortcuts
#   - Trim-safe INI SettingsStore & POSIX poll() Live UDP Telemetry Ingestion

using Strata
using Strata.Dev

const HMI_STRIP_CAP = 4096

mutable struct HMISnapshot
    chamber_torr::Float64
    foreline_torr::Float64
    temp_c::Float64
    turbo_krpm::Float64
    heater_pct::Float64
    v1_gate::Bool
    v2_foreline::Bool
    v3_vent::Bool
    vent_locked::Bool
    gate_locked::Bool
    mode::Int32 # 1=MANUAL, 2=AUTO, 3=VENT
    step_count::Int64
    t_sec::Float64
    temp_buf::StripBuffer
    press_buf::StripBuffer
    fore_buf::StripBuffer
    heater_buf::StripBuffer
end

function HMISnapshot()
    return HMISnapshot(
        760.0, 760.0, 22.0, 0.0, 0.0,
        false, true, false, false, false, Int32(2),
        Int64(0), 0.0,
        StripBuffer(HMI_STRIP_CAP), StripBuffer(HMI_STRIP_CAP),
        StripBuffer(HMI_STRIP_CAP), StripBuffer(HMI_STRIP_CAP)
    )
end

mutable struct HMIControl
    paused::Threads.Atomic{Bool}
    reset_req::Threads.Atomic{Bool}
    mode::Threads.Atomic{Int32}
    temp_setpoint_c::Threads.Atomic{Float64}
    vac_target_torr::Threads.Atomic{Float64}
    v1_req::Threads.Atomic{Int32} # -1=none, 0=close, 1=open
    v2_req::Threads.Atomic{Int32}
    v3_req::Threads.Atomic{Int32}
    state::HMISnapshot
end

function HMIControl()
    return HMIControl(
        Threads.Atomic{Bool}(false),
        Threads.Atomic{Bool}(false),
        Threads.Atomic{Int32}(Int32(2)), # AUTO
        Threads.Atomic{Float64}(250.0),
        Threads.Atomic{Float64}(1.0e-5),
        Threads.Atomic{Int32}(Int32(-1)),
        Threads.Atomic{Int32}(Int32(-1)),
        Threads.Atomic{Int32}(Int32(-1)),
        HMISnapshot()
    )
end

function _apply_hmi_reset!(s::HMISnapshot)::Nothing
    s.chamber_torr = 760.0
    s.foreline_torr = 760.0
    s.temp_c = 22.0
    s.turbo_krpm = 0.0
    s.heater_pct = 0.0
    s.v1_gate = false
    s.v2_foreline = true
    s.v3_vent = false
    s.vent_locked = false
    s.gate_locked = false
    s.t_sec = 0.0
    strip_clear!(s.temp_buf)
    strip_clear!(s.press_buf)
    strip_clear!(s.fore_buf)
    strip_clear!(s.heater_buf)
    return nothing
end

function _publish_hmi_snapshot!(bridge::SnapshotBridge{HMISnapshot}, s::HMISnapshot)::Int64
    dst = writer_buffer(bridge)
    dst.chamber_torr = s.chamber_torr
    dst.foreline_torr = s.foreline_torr
    dst.temp_c = s.temp_c
    dst.turbo_krpm = s.turbo_krpm
    dst.heater_pct = s.heater_pct
    dst.v1_gate = s.v1_gate
    dst.v2_foreline = s.v2_foreline
    dst.v3_vent = s.v3_vent
    dst.vent_locked = s.vent_locked
    dst.gate_locked = s.gate_locked
    dst.mode = s.mode
    dst.step_count = s.step_count
    dst.t_sec = s.t_sec
    strip_copy_into!(dst.temp_buf, s.temp_buf)
    strip_copy_into!(dst.press_buf, s.press_buf)
    strip_copy_into!(dst.fore_buf, s.fore_buf)
    strip_copy_into!(dst.heater_buf, s.heater_buf)
    return publish!(bridge)
end

function step_hmi!(bridge::SnapshotBridge{HMISnapshot}, ctrl::HMIControl, dt::Float64)::Int64
    s = ctrl.state
    if Threads.atomic_xchg!(ctrl.reset_req, false)
        _apply_hmi_reset!(s)
    end
    s.mode = clamp(ctrl.mode[], Int32(1), Int32(3))

    r1 = Threads.atomic_xchg!(ctrl.v1_req, Int32(-1))
    r2 = Threads.atomic_xchg!(ctrl.v2_req, Int32(-1))
    r3 = Threads.atomic_xchg!(ctrl.v3_req, Int32(-1))

    if !ctrl.paused[]
        if s.mode == Int32(2) # AUTO
            s.v3_vent = false
            s.v2_foreline = true
            s.v1_gate = s.foreline_torr < 5.0
        elseif s.mode == Int32(3) # VENT
            s.v1_gate = false
            s.v2_foreline = false
            if s.turbo_krpm <= 5.0
                s.v3_vent = true
            end
        else # MANUAL
            r2 >= Int32(0) && (s.v2_foreline = r2 == Int32(1))
            if r1 >= Int32(0) && !s.v3_vent
                s.v1_gate = r1 == Int32(1)
            end
            if r3 >= Int32(0) && !s.v1_gate && s.turbo_krpm <= 5.0
                s.v3_vent = r3 == Int32(1)
            end
        end

        if s.v2_foreline
            s.foreline_torr = max(1.5e-3, s.foreline_torr * (1.0 - 2.5 * dt))
            s.turbo_krpm = min(60.0, s.turbo_krpm + 28.0 * dt)
        else
            s.foreline_torr = min(760.0, s.foreline_torr + (760.0 - s.foreline_torr) * 0.15 * dt)
            s.turbo_krpm = max(0.0, s.turbo_krpm - 18.0 * dt)
        end

        if s.v3_vent
            s.chamber_torr = min(760.0, s.chamber_torr + (760.0 - s.chamber_torr) * 0.90 * dt + 2.5 * dt)
        elseif s.v1_gate && s.turbo_krpm > 12.0
            target_p = max(ctrl.vac_target_torr[], 1.0e-8)
            s.chamber_torr = max(target_p, s.chamber_torr * (1.0 - 1.35 * dt))
        elseif s.v1_gate
            s.chamber_torr = max(s.foreline_torr, s.chamber_torr * (1.0 - 0.40 * dt))
        end

        sp_c = s.mode == Int32(3) ? 25.0 : ctrl.temp_setpoint_c[]
        err_c = sp_c - s.temp_c
        s.heater_pct = clamp(err_c * 1.6, 0.0, 100.0)
        s.temp_c = clamp(s.temp_c + (s.heater_pct * 0.65 - (s.temp_c - 22.0) * 0.14) * dt, 20.0, 500.0)

        s.vent_locked = s.v1_gate || s.turbo_krpm > 5.0
        s.gate_locked = s.v3_vent

        s.t_sec += dt
        strip_push!(s.temp_buf, s.t_sec, s.temp_c)
        strip_push!(s.press_buf, s.t_sec, s.chamber_torr)
        strip_push!(s.fore_buf, s.t_sec, s.foreline_torr)
        strip_push!(s.heater_buf, s.t_sec, s.heater_pct)
        s.step_count += Int64(1)
    end

    return _publish_hmi_snapshot!(bridge, s)
end

# Zero-alloc ASCII telemetry parser: "T=245.5,P=1.2e-5,F=0.02,R=58.0"
function _parse_ascii_f64(buf::Vector{UInt8}, i0::Int, i1::Int)::Tuple{Float64, Bool}
    i0 > i1 && return (0.0, false)
    i = i0
    neg = false
    @inbounds b0 = buf[i]
    if b0 == UInt8('-')
        neg = true; i += 1
    elseif b0 == UInt8('+')
        i += 1
    end
    i > i1 && return (0.0, false)
    mant = 0.0
    frac = 0.0
    fdiv = 1.0
    in_frac = false
    digits = 0
    @inbounds while i <= i1
        b = buf[i]
        if b >= UInt8('0') && b <= UInt8('9')
            d = Float64(b - UInt8('0'))
            if in_frac
                fdiv *= 10.0
                frac += d / fdiv
            else
                mant = mant * 10.0 + d
            end
            digits += 1
            i += 1
        elseif b == UInt8('.') && !in_frac
            in_frac = true
            i += 1
        else
            break
        end
    end
    digits == 0 && return (0.0, false)
    val = mant + frac
    if i <= i1 && (@inbounds (buf[i] == UInt8('e') || buf[i] == UInt8('E')))
        i += 1
        eneg = false
        if i <= i1 && (@inbounds (buf[i] == UInt8('-') || buf[i] == UInt8('+')))
            eneg = (@inbounds buf[i]) == UInt8('-')
            i += 1
        end
        exp_v = 0
        edig = 0
        @inbounds while i <= i1 && buf[i] >= UInt8('0') && buf[i] <= UInt8('9')
            exp_v = exp_v * 10 + Int(buf[i] - UInt8('0'))
            edig += 1
            i += 1
        end
        edig > 0 && (val *= 10.0 ^ (eneg ? -exp_v : exp_v))
    end
    return (neg ? -val : val, true)
end

function parse_hmi_telemetry_bytes!(buf::Vector{UInt8}, n::Int, s::HMISnapshot)::Bool
    n <= 0 && return false
    updated = false
    i = 1
    @inbounds while i <= n
        while i <= n && (buf[i] == UInt8(' ') || buf[i] == UInt8(',') || buf[i] == UInt8('\n') || buf[i] == UInt8('\r'))
            i += 1
        end
        i + 2 > n && break
        tag = buf[i]
        if buf[i + 1] == UInt8('=')
            v_start = i + 2
            v_end = v_start
            while v_end <= n && buf[v_end] != UInt8(',') && buf[v_end] != UInt8('\n') && buf[v_end] != UInt8('\r') && buf[v_end] != UInt8(' ')
                v_end += 1
            end
            val, ok = _parse_ascii_f64(buf, v_start, v_end - 1)
            if ok && isfinite(val)
                if tag == UInt8('T')
                    s.temp_c = clamp(val, 0.0, 1200.0); updated = true
                elseif tag == UInt8('P') && val > 0.0
                    s.chamber_torr = clamp(val, 1.0e-10, 1000.0); updated = true
                elseif tag == UInt8('F') && val > 0.0
                    s.foreline_torr = clamp(val, 1.0e-6, 1000.0); updated = true
                elseif tag == UInt8('R')
                    s.turbo_krpm = clamp(val, 0.0, 100.0); updated = true
                elseif tag == UInt8('H')
                    s.heater_pct = clamp(val, 0.0, 100.0); updated = true
                end
            end
            i = v_end + 1
        else
            i += 1
        end
    end
    return updated
end

mutable struct ProcessHMIAppState
    bridge::SnapshotBridge{HMISnapshot}
    ctrl::HMIControl
    light_mode::Bool
    mode_sel::Int32
    mode_labels::Vector{String}
    temp_sp::Float64
    vac_sp::Float64
    temp_sb::SpinBoxState
    vac_sb::SpinBoxState
    g_temp::GaugeConfig
    g_turbo::GaugeConfig
    g_heater::GaugeConfig
    plot_link::PlotLinkGroup
    plot_state_therm::PlotState
    series_therm::Vector{PlotSeriesView}
    markers_therm::Vector{PlotMarker}
    cfg_therm::PlotConfig
    plot_state_vac::PlotState
    series_vac::Vector{PlotSeriesView}
    markers_vac::Vector{PlotMarker}
    cfg_vac::PlotConfig
    toasts::ToastQueue
    settings::SettingsStore
    settings_path::String
    udp_ep::IOPollEndpoint
    udp_port::UInt16
    udp_active::Bool
    status_msg::String
    default_metrics::AppMetrics
    sim_speed::Float32
    heater_gain::Float32
    dev_slot_scene::DesignScene
end

function ProcessHMIAppState(; udp_port::UInt16 = UInt16(0), settings_path::String = "hmi_settings.ini")
    bridge = SnapshotBridge(HMISnapshot(), HMISnapshot(), HMISnapshot())
    ctrl = HMIControl()
    for _ in 1:25
        step_hmi!(bridge, ctrl, 0.05)
        acquire_latest!(bridge)
    end
    snap, _, _ = acquire_latest!(bridge)
    sv_therm = PlotSeriesView[
        strip_view(snap.temp_buf, rgba(251, 146, 60); y_axis = 0x00, label = "Chamber °C"),
        strip_view(snap.heater_buf, rgba(250, 204, 21); y_axis = 0x01, label = "Heater %")
    ]
    mk_therm = PlotMarker[PlotMarker(0x01, 250.0; color = rgba(52, 211, 153), label = "Setpoint")]
    cfg_therm = PlotConfig(
        title = "Thermal & Heater Response (Full Strip History, Dual-Y)",
        x_label = "Time [s]",
        y_label = "Temp [°C]",
        y2_label = "Heater [%]",
        kind = PLOT_LINE,
        log_y = false,
        show_legend = true,
        auto_bounds = true,
        auto_bounds_y2 = false,
        default_y2_min = 0.0,
        default_y2_max = 105.0,
        default_domain = PlotDomain(0.0, 20.0, 0.0, 450.0),
        markers = mk_therm,
        decimate = true
    )

    sv_vac = PlotSeriesView[
        strip_view(snap.press_buf, rgba(56, 189, 248); y_axis = 0x00, label = "Chamber Torr"),
        strip_view(snap.fore_buf, rgba(167, 139, 250); y_axis = 0x00, label = "Foreline Torr")
    ]
    mk_vac = PlotMarker[PlotMarker(0x01, 1.0e-5; color = rgba(52, 211, 153), label = "Target")]
    cfg_vac = PlotConfig(
        title = "Vacuum Pumpdown (Log10 Torr, Linked X & C1/C2)",
        x_label = "Time [s]",
        y_label = "Pressure [Torr]",
        kind = PLOT_LINE,
        log_y = true,
        show_legend = true,
        auto_bounds = true,
        default_domain = PlotDomain(0.0, 20.0, 1.0e-7, 1000.0),
        markers = mk_vac,
        decimate = true
    )

    ep = IOPollEndpoint(; rx_capacity = 2048)
    udp_ok = false
    if udp_port > UInt16(0)
        udp_ok = io_open_udp!(ep; host = "0.0.0.0", port = udp_port)
    end
    tq = ToastQueue(8)
    udp_ok && push_toast!(tq, "UDP telemetry listening"; severity = TOAST_INFO)

    return ProcessHMIAppState(
        bridge, ctrl, false, Int32(2), ["MANUAL", "AUTO", "VENT"],
        250.0, 1.0e-5,
        SpinBoxState(250.0; scientific = false),
        SpinBoxState(1.0e-5; scientific = true),
        GaugeConfig(; min_val = 0.0, max_val = 500.0, warn_val = 350.0, fault_val = 450.0, units = "°C", label = "Chamber Temp"),
        GaugeConfig(; min_val = 0.0, max_val = 65.0, warn_val = 55.0, fault_val = 62.0, units = "kRPM", label = "Turbo Speed"),
        GaugeConfig(; min_val = 0.0, max_val = 100.0, warn_val = 80.0, fault_val = 95.0, units = "%", label = "Heater Power"),
        PlotLinkGroup(; cursors_enabled = true, c1_x = 0.25, c2_x = 1.0),
        PlotState(cfg_therm.default_domain), sv_therm, mk_therm, cfg_therm,
        PlotState(cfg_vac.default_domain), sv_vac, mk_vac, cfg_vac,
        tq, SettingsStore(), settings_path, ep, udp_port, udp_ok,
        "Ready", AppMetrics(), 1.0f0, 1.0f0, DesignScene("hmi_slot")
    )
end

function save_hmi_settings(app::ProcessHMIAppState, path::String = app.settings_path)::Bool
    st = app.settings
    settings_set!(st, "ui", "light_mode", app.light_mode)
    settings_set!(st, "ui", "cursors_enabled", app.plot_link.cursors_enabled)
    settings_set!(st, "process", "mode", Int64(app.mode_sel))
    settings_set!(st, "process", "temp_setpoint_c", app.temp_sp)
    settings_set!(st, "process", "vac_target_torr", app.vac_sp)
    return settings_save(st, path)
end

function load_hmi_settings!(app::ProcessHMIAppState, path::String = app.settings_path)::Bool
    settings_load!(app.settings, path) || return false
    st = app.settings
    app.light_mode = settings_get_bool(st, "ui", "light_mode", app.light_mode)
    app.plot_link.cursors_enabled = settings_get_bool(st, "ui", "cursors_enabled", app.plot_link.cursors_enabled)
    m = clamp(Int32(settings_get_int(st, "process", "mode", Int64(app.mode_sel))), Int32(1), Int32(3))
    app.mode_sel = m
    app.ctrl.mode[] = m
    tsp = clamp(settings_get_float(st, "process", "temp_setpoint_c", app.temp_sp), 20.0, 480.0)
    vsp = clamp(settings_get_float(st, "process", "vac_target_torr", app.vac_sp), 1.0e-8, 760.0)
    app.temp_sp = tsp
    app.vac_sp = vsp
    app.ctrl.temp_setpoint_c[] = tsp
    app.ctrl.vac_target_torr[] = vsp
    app.temp_sb = SpinBoxState(tsp; scientific = false)
    app.vac_sb = SpinBoxState(vsp; scientific = true)
    @inbounds app.markers_therm[1] = PlotMarker(0x01, tsp; color = rgba(52, 211, 153), label = "Setpoint")
    @inbounds app.markers_vac[1] = PlotMarker(0x01, vsp; color = rgba(52, 211, 153), label = "Target")
    return true
end

function poll_hmi_io!(app::ProcessHMIAppState)::Bool
    !app.udp_active && return false
    n = io_poll_read!(app.udp_ep; timeout_ms = Int32(0))
    n <= 0 && return false
    if parse_hmi_telemetry_bytes!(app.udp_ep.rx_buf, n, app.ctrl.state)
        s = app.ctrl.state
        s.t_sec += 0.05
        strip_push!(s.temp_buf, s.t_sec, s.temp_c)
        strip_push!(s.press_buf, s.t_sec, s.chamber_torr)
        strip_push!(s.fore_buf, s.t_sec, s.foreline_torr)
        strip_push!(s.heater_buf, s.t_sec, s.heater_pct)
        s.step_count += Int64(1)
        _publish_hmi_snapshot!(app.bridge, s)
        return true
    end
    return false
end

@inline function _pid_valve_rects(r::Rect)
    cy = r.y + 26.0f0 + (r.h - 36.0f0) * 0.50f0
    v1 = Rect(r.x + r.w * 0.43f0, cy - 16.0f0, 32.0f0, 32.0f0)
    v2 = Rect(r.x + r.w * 0.70f0, cy - 16.0f0, 32.0f0, 32.0f0)
    v3 = Rect(r.x + r.w * 0.03f0, cy - 16.0f0, 32.0f0, 32.0f0)
    return (v1, v2, v3)
end

function _draw_pid_valve!(list::DrawList, atlas::SDFFontAtlas, th::Theme,
                          vr::Rect, open::Bool, locked::Bool, hov::Bool, tag::String)::Nothing
    bg = locked ? th.surface_alt : (open ? with_alpha(th.success, UInt8(55)) : with_alpha(th.danger, UInt8(45)))
    bcol = hov ? th.border_focus : (locked ? th.accent : (open ? th.success : th.danger))
    draw!(list, RoundedRect(vr.x, vr.y, vr.w, vr.h, 5.0f0), Fill(bg))
    draw!(list, RoundedRect(vr.x, vr.y, vr.w, vr.h, 5.0f0), Stroke(bcol, hov ? 2.0f0 : 1.5f0))
    draw_icon!(list, ICON_VALVE, vr.x + 5.0f0, vr.y + 5.0f0, 22.0f0, bcol)
    tw = measure_text_width(atlas, tag, 12.0f0; bold = true)
    draw_sdf_text!(list, atlas, vr.x + (vr.w - tw) * 0.5f0, vr.y + vr.h + 4.0f0, tag, 12.0f0, th.text_muted; bold = true)
    return nothing
end

function _draw_and_handle_pid_canvas!(list::DrawList, ui::UIContext, app::ProcessHMIAppState,
                                      r::Rect, snap::HMISnapshot, can_interact::Bool)::Nothing
    (r.w <= 80.0f0 || r.h <= 60.0f0) && return nothing
    th = ui.theme
    atlas = ui.atlas
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, th.radius_md), Fill(th.surface))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, th.radius_md), Stroke(th.border, 1.0f0))
    draw_sdf_text!(list, atlas, r.x + 12.0f0, r.y + 7.0f0, "P&ID Vacuum & Thermal Schematic (Click V1/V2/V3 in MANUAL)", 13.5f0, th.text_muted; bold = true)

    cy = r.y + 26.0f0 + (r.h - 36.0f0) * 0.50f0
    ch_r = Rect(r.x + r.w * 0.14f0, cy - 38.0f0, r.w * 0.23f0, 76.0f0)
    tb_c = Vec2(r.x + r.w * 0.58f0, cy)
    rp_c = Vec2(r.x + r.w * 0.87f0, cy)

    v1r, v2r, v3r = _pid_valve_rects(r)
    p1_col = snap.v1_gate ? th.success : th.border
    p2_col = snap.v2_foreline ? th.accent_hover : th.border
    p3_col = snap.v3_vent ? th.warning : th.border
    draw!(list, Line(ch_r.x + ch_r.w, cy, tb_c.x - 24.0f0, cy), Stroke(p1_col, 4.0f0))
    draw!(list, Line(tb_c.x + 24.0f0, cy, rp_c.x - 22.0f0, cy), Stroke(p2_col, 4.0f0))
    draw!(list, Line(v3r.x + v3r.w, cy, ch_r.x, cy), Stroke(p3_col, 3.0f0))

    draw!(list, RoundedRect(ch_r.x, ch_r.y, ch_r.w, ch_r.h, 8.0f0), Fill(th.surface_alt))
    draw!(list, RoundedRect(ch_r.x, ch_r.y, ch_r.w, ch_r.h, 8.0f0), Stroke(th.accent, 2.0f0))
    draw_sdf_text!(list, atlas, ch_r.x + 10.0f0, ch_r.y + 8.0f0, "CHAMBER", 13.0f0, th.text; bold = true)
    px = draw_sdf_sci!(list, atlas, ch_r.x + 10.0f0, ch_r.y + 28.0f0, snap.chamber_torr, 13.5f0, th.accent_hover)
    draw_sdf_text!(list, atlas, px + 4.0f0, ch_r.y + 28.0f0, "Torr", 12.5f0, th.text_muted)
    hcol = snap.heater_pct > 5.0 ? th.warning : th.text_muted
    draw!(list, Line(ch_r.x + 12.0f0, ch_r.y + ch_r.h - 11.0f0, ch_r.x + ch_r.w - 12.0f0, ch_r.y + ch_r.h - 11.0f0), Stroke(hcol, 4.0f0))

    draw!(list, Circle(tb_c.x, tb_c.y, 22.0f0), Fill(th.surface_alt))
    draw!(list, Circle(tb_c.x, tb_c.y, 22.0f0), Stroke(snap.turbo_krpm > 10.0 ? th.success : th.border, 2.0f0))
    draw_icon!(list, ICON_PUMP, tb_c.x - 13.0f0, tb_c.y - 13.0f0, 26.0f0, th.text)
    tb_lw = measure_text_width(atlas, "TURBO", 12.0f0; bold = true)
    draw_sdf_text!(list, atlas, tb_c.x - tb_lw * 0.5f0, tb_c.y + 25.0f0, "TURBO", 12.0f0, th.text_muted; bold = true)

    draw!(list, Circle(rp_c.x, rp_c.y, 20.0f0), Fill(th.surface_alt))
    draw!(list, Circle(rp_c.x, rp_c.y, 20.0f0), Stroke(snap.v2_foreline ? th.accent_hover : th.border, 2.0f0))
    draw_icon!(list, ICON_PUMP, rp_c.x - 12.0f0, rp_c.y - 12.0f0, 24.0f0, th.text)
    rp_lw = measure_text_width(atlas, "ROUGH", 12.0f0; bold = true)
    draw_sdf_text!(list, atlas, rp_c.x - rp_lw * 0.5f0, rp_c.y + 23.0f0, "ROUGH", 12.0f0, th.text_muted; bold = true)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    h1 = can_interact && hit_test(v1r, mp)
    h2 = can_interact && hit_test(v2r, mp)
    h3 = can_interact && hit_test(v3r, mp)
    if can_interact && ui.input.mouse_clicked
        if h1 && !snap.gate_locked
            app.ctrl.v1_req[] = snap.v1_gate ? Int32(0) : Int32(1)
            app.status_msg = snap.mode == Int32(1) ? "Toggled V1 Gate" : "Switch to MANUAL to toggle V1"
        elseif h2
            app.ctrl.v2_req[] = snap.v2_foreline ? Int32(0) : Int32(1)
            app.status_msg = snap.mode == Int32(1) ? "Toggled V2 Foreline" : "Switch to MANUAL to toggle V2"
        elseif h3 && !snap.vent_locked
            app.ctrl.v3_req[] = snap.v3_vent ? Int32(0) : Int32(1)
            app.status_msg = snap.mode == Int32(1) ? "Toggled V3 Vent" : "Switch to MANUAL to toggle V3"
        elseif (h1 && snap.gate_locked) || (h3 && snap.vent_locked)
            app.status_msg = "Interlock Active: valve locked!"
            push_toast!(app.toasts, "Interlock Active: valve locked!"; severity = TOAST_WARN)
        end
    end
    _draw_pid_valve!(list, atlas, th, v1r, snap.v1_gate, snap.gate_locked, h1, "V1 Gate")
    _draw_pid_valve!(list, atlas, th, v2r, snap.v2_foreline, false, h2, "V2 Fore")
    _draw_pid_valve!(list, atlas, th, v3r, snap.v3_vent, snap.vent_locked, h3, "V3 Vent")
    return nothing
end

function _hmi_do_save!(app::ProcessHMIAppState)::Nothing
    ok = save_hmi_settings(app)
    app.status_msg = ok ? "Saved hmi_settings.ini" : "Settings save failed"
    push_toast!(app.toasts, app.status_msg; severity = ok ? TOAST_SUCCESS : TOAST_ERROR)
    return nothing
end

function _hmi_do_load!(app::ProcessHMIAppState)::Nothing
    ok = load_hmi_settings!(app)
    app.status_msg = ok ? "Loaded hmi_settings.ini" : "No settings file found"
    push_toast!(app.toasts, app.status_msg; severity = ok ? TOAST_INFO : TOAST_WARN)
    return nothing
end

function _hmi_do_export_csv!(app::ProcessHMIAppState)::Nothing
    ok = export_plot_csv("hmi_export.csv", app.series_therm)
    app.status_msg = ok ? "Exported hmi_export.csv" : "CSV export failed"
    push_toast!(app.toasts, app.status_msg; severity = ok ? TOAST_SUCCESS : TOAST_ERROR)
    return nothing
end

function _hmi_handle_menu_and_shortcuts!(app::ProcessHMIAppState, ui::UIContext, metrics::AppMetrics)::Nothing
    begin_menu_bar!(ui)
    if begin_menu!(ui, widget_id("hmi_m_file"), "File"; width = 200.0f0)
        ui_menu_item!(ui, widget_id("hmi_mi_save"), "Save Settings"; shortcut = "Ctrl+S") && _hmi_do_save!(app)
        ui_menu_item!(ui, widget_id("hmi_mi_load"), "Load Settings"; shortcut = "Ctrl+O") && _hmi_do_load!(app)
        ui_menu_item!(ui, widget_id("hmi_mi_csv"), "Export CSV"; shortcut = "Ctrl+E") && _hmi_do_export_csv!(app)
        ui_menu_item!(ui, widget_id("hmi_mi_quit"), "Quit") && (ui.input.quit = true)
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("hmi_m_view"), "View"; width = 210.0f0)
        if ui_menu_item!(ui, widget_id("hmi_mi_theme"), "Toggle Theme"; shortcut = "Ctrl+T")
            app.light_mode = !app.light_mode
        end
        if ui_menu_item!(ui, widget_id("hmi_mi_cur"), "Toggle C1/C2 Cursors"; shortcut = "Ctrl+M")
            app.plot_link.cursors_enabled = !app.plot_link.cursors_enabled
        end
        if ui_menu_item!(ui, widget_id("hmi_mi_rstz"), "Reset Plot Zoom"; shortcut = "Ctrl+R")
            reset_plot_zoom!(app.plot_state_therm)
            reset_plot_zoom!(app.plot_state_vac)
            reset_plot_link!(app.plot_link)
        end
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("hmi_m_proc"), "Process"; width = 200.0f0)
        if ui_menu_item!(ui, widget_id("hmi_mi_hold"), "Run / Hold"; shortcut = "Space")
            app.ctrl.paused[] = !app.ctrl.paused[]
        end
        if ui_menu_item!(ui, widget_id("hmi_mi_rst"), "Reset Chamber")
            app.ctrl.reset_req[] = true
            app.status_msg = "Chamber reset to 760 Torr"
            push_toast!(app.toasts, app.status_msg; severity = TOAST_INFO)
        end
        end_menu!(ui)
    end
    ui_spacer!(ui; weight = 1.0f0)
    ui_app_metrics!(ui, metrics; size_px = 13.5f0)
    end_menu_bar!(ui)

    shortcut_pressed(ui, KEY_S, MOD_CTRL) && _hmi_do_save!(app)
    shortcut_pressed(ui, KEY_O, MOD_CTRL) && _hmi_do_load!(app)
    shortcut_pressed(ui, KEY_E, MOD_CTRL) && _hmi_do_export_csv!(app)
    shortcut_pressed(ui, KEY_T, MOD_CTRL) && (app.light_mode = !app.light_mode)
    shortcut_pressed(ui, KEY_M, MOD_CTRL) && (app.plot_link.cursors_enabled = !app.plot_link.cursors_enabled)
    if shortcut_pressed(ui, KEY_R, MOD_CTRL)
        reset_plot_zoom!(app.plot_state_therm)
        reset_plot_zoom!(app.plot_state_vac)
        reset_plot_link!(app.plot_link)
    end
    return nothing
end

function build_hmi_frame!(list::DrawList, app::ProcessHMIAppState, ui::UIContext, w::Float32, h::Float32,
                          metrics::AppMetrics)::Nothing
    reset!(list)
    step_toasts!(app.toasts, ui.dt > 0.0f0 ? ui.dt : 0.016f0)
    demo_theme!(ui, app.light_mode ? light_theme() : dark_theme(), w, h)
    th = ui.theme

    snap, _, changed = acquire_latest!(app.bridge)
    if changed
        @inbounds app.series_therm[1] = strip_view(snap.temp_buf, rgba(251, 146, 60); y_axis = 0x00, label = "Chamber °C")
        @inbounds app.series_therm[2] = strip_view(snap.heater_buf, rgba(250, 204, 21); y_axis = 0x01, label = "Heater %")
        @inbounds app.series_vac[1] = strip_view(snap.press_buf, rgba(56, 189, 248); y_axis = 0x00, label = "Chamber Torr")
        @inbounds app.series_vac[2] = strip_view(snap.fore_buf, rgba(167, 139, 250); y_axis = 0x00, label = "Foreline Torr")
    end

    pid_id = widget_id("hmi_pid")
    plot_therm_id = widget_id("hmi_plot_therm")
    plot_vac_id = widget_id("hmi_plot_vac")

    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    app.sim_speed = dev_knob!(ui, "Sim Speed", app.sim_speed; min_v = 0.1f0, max_v = 5.0f0)
    app.heater_gain = dev_knob!(ui, "Heater Gain", app.heater_gain; min_v = 0.2f0, max_v = 3.0f0)
    begin_vstack!(ui; gap = 0.0f0, padding = Edges(0.0f0), weight = 1.0f0)

    _hmi_handle_menu_and_shortcuts!(app, ui, metrics)

    begin_vstack!(ui; gap = 8.0f0, padding = Edges(8.0f0), weight = 1.0f0)
    # Compact Toolbar
    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER, height = 32.0f0)
    ui_icon!(ui, ICON_GAUGE; size = 18.0f0, color = th.accent_hover)
    ui_label!(ui, "Vacuum & Thermal Process HMI"; size_px = 17.0f0, color = th.text, bold = true)
    ui_badge!(ui, app.ctrl.paused[] ? "HOLD" : "LIVE"; color = app.ctrl.paused[] ? th.warning : th.success)
    ui_label!(ui, app.status_msg; size_px = 13.0f0, color = th.text_muted, weight = 1.0f0)
    is_paused = app.ctrl.paused[]
    if ui_icon_button!(ui, widget_id("hmi_play"), is_paused ? ICON_PLAY : ICON_PAUSE, is_paused ? "Run" : "Hold"; height = 28.0f0)
        app.ctrl.paused[] = !is_paused
    end
    if ui_icon_button!(ui, widget_id("hmi_rst"), ICON_RESET, "Reset"; height = 28.0f0)
        app.ctrl.reset_req[] = true
        app.status_msg = "Chamber reset to 760 Torr"
        push_toast!(app.toasts, app.status_msg; severity = TOAST_INFO)
    end
    if ui_icon_button!(ui, widget_id("hmi_th"), app.light_mode ? ICON_MOON : ICON_SUN; height = 28.0f0)
        app.light_mode = !app.light_mode
    end
    end_container!(ui)

    begin_split!(ui, widget_id("hmi_split"); vertical = false, default_ratio = 0.25f0, min_px = 270.0f0, weight = 1.0f0)

    # Left Accordion Sidebar
    begin_panel!(ui, "Workstation Controls"; weight = 1.0f0, padding = Edges(8.0f0), gap = 6.0f0)
    if begin_section!(ui, widget_id("sec_sp"), "Controller & Setpoints"; default_open = true)
        ui_label!(ui, "Mode"; size_px = 12.0f0, color = th.text_muted, bold = true)
        new_m = ui_segmented!(ui, widget_id("hmi_mode"), app.mode_labels, app.mode_sel; height = 28.0f0)
        if new_m != app.mode_sel
            app.mode_sel = new_m
            app.ctrl.mode[] = new_m
        end
        ui_label!(ui, "Thermal Setpoint (Enter)"; size_px = 12.0f0, color = th.text_muted)
        nt, ct = ui_spinbox!(ui, widget_id("hmi_tsp"), app.temp_sb, app.temp_sp, 20.0, 480.0;
                             step = 10.0, units = "°C", scientific = false, live = false, width = 220.0f0)
        if ct
            app.temp_sp = nt
            app.ctrl.temp_setpoint_c[] = nt
            @inbounds app.markers_therm[1] = PlotMarker(0x01, nt; color = rgba(52, 211, 153), label = "Setpoint")
            app.status_msg = "Temp setpoint updated"
            push_toast!(app.toasts, app.status_msg; severity = TOAST_SUCCESS)
        end
        ui_label!(ui, "Target Pressure (Enter)"; size_px = 12.0f0, color = th.text_muted)
        nv, cv = ui_spinbox!(ui, widget_id("hmi_vsp"), app.vac_sb, app.vac_sp, 1.0e-8, 760.0;
                             step = 1.0e-6, units = "Torr", scientific = true, live = false, width = 220.0f0)
        if cv
            app.vac_sp = nv
            app.ctrl.vac_target_torr[] = nv
            @inbounds app.markers_vac[1] = PlotMarker(0x01, nv; color = rgba(52, 211, 153), label = "Target")
            app.status_msg = "Vacuum target updated"
            push_toast!(app.toasts, app.status_msg; severity = TOAST_SUCCESS)
        end
        end_section!(ui)
    end

    if begin_section!(ui, widget_id("sec_il"), "Interlock Annunciators"; default_open = true)
        ui_led!(ui, "Chamber Vacuum", snap.chamber_torr <= 1.0e-2 ? STATUS_OK : (snap.chamber_torr < 50.0 ? STATUS_WARN : STATUS_OFF))
        ui_led!(ui, "Turbo Spool", snap.turbo_krpm >= 20.0 ? STATUS_OK : (snap.turbo_krpm > 1.0 ? STATUS_WARN : STATUS_OFF))
        ui_led!(ui, "Heater Active", snap.heater_pct > 5.0 ? STATUS_WARN : STATUS_OFF)
        ui_led!(ui, "Vent Interlock", snap.vent_locked ? STATUS_LOCKED : STATUS_OK)
        end_section!(ui)
    end

    if begin_section!(ui, widget_id("sec_io"), "Live Telemetry & Cursors"; default_open = false)
        ui_led!(ui, app.udp_active ? "UDP Stream Active" : "Internal Physics Sim", app.udp_active ? STATUS_OK : STATUS_WARN)
        ui_metric!(ui, "History Pts:", Float32(strip_length(snap.temp_buf)); is_int = true, size_px = 13.0f0, label_color = th.text_muted, value_color = th.accent_hover)
        ui_metric!(ui, "UDP Pkts:", Float32(app.udp_ep.packets_rx); is_int = true, size_px = 13.0f0, label_color = th.text_muted, value_color = th.success)
        if ui_button!(ui, widget_id("hmi_cur_btn"), app.plot_link.cursors_enabled ? "Hide C1/C2" : "Show C1/C2"; height = 26.0f0)
            app.plot_link.cursors_enabled = !app.plot_link.cursors_enabled
        end
        end_section!(ui)
    end
    ui_spacer!(ui; weight = 1.0f0)
    end_container!(ui)

    # Right P&ID Canvas + Gauges + Linked Dual-Y Stacked Strip Charts
    split_second!(ui)
    begin_vstack!(ui; gap = 6.0f0, weight = 1.0f0)
    ui_canvas!(ui, pid_id; width = 420.0f0, height = 160.0f0, weight = 0.28f0)
    begin_hstack!(ui; gap = 8.0f0, height = 114.0f0)
    ui_gauge!(ui, widget_id("hmi_gt"), snap.temp_c, app.g_temp; width = 140.0f0, height = 112.0f0, weight = 1.0f0)
    ui_gauge!(ui, widget_id("hmi_gp"), snap.turbo_krpm, app.g_turbo; width = 140.0f0, height = 112.0f0, weight = 1.0f0)
    ui_gauge!(ui, widget_id("hmi_gh"), snap.heater_pct, app.g_heater; width = 140.0f0, height = 112.0f0, weight = 1.0f0)
    end_container!(ui)
    if length(app.dev_slot_scene.nodes) > 1
        begin_panel!(ui, "Live Dev Slot (Injected)"; weight = 0.36f0, padding = Edges(6.0f0), gap = 4.0f0)
        dev_slot!(ui, "hmi_custom", app.dev_slot_scene)
        end_container!(ui)
    end
    ui_plot!(ui, plot_therm_id, app.plot_state_therm, app.series_therm, app.cfg_therm;
             width = 420.0f0, height = 160.0f0, weight = 0.36f0, link = app.plot_link)
    ui_plot!(ui, plot_vac_id, app.plot_state_vac, app.series_vac, app.cfg_vac;
             width = 420.0f0, height = 160.0f0, weight = 0.36f0, link = app.plot_link)
    end_container!(ui)

    end_split!(ui)
    end_container!(ui)

    # Status Bar
    begin_status_bar!(ui)
    mode_txt = snap.mode == Int32(1) ? "MODE: MANUAL" : (snap.mode == Int32(2) ? "MODE: AUTO" : "MODE: VENT")
    ui_status_item!(ui, mode_txt; color = th.accent_hover)
    ui_status_item!(ui, app.udp_active ? "IO: UDP" : "IO: SIM"; color = app.udp_active ? th.success : th.text_muted)
    ui_spacer!(ui; weight = 1.0f0)
    ui_metric!(ui, "Steps:", Float32(snap.step_count); is_int = true, size_px = 13.5f0, label_color = th.text_muted, value_color = th.accent_hover)
    end_status_bar!(ui)

    end_container!(ui)

    if begin_context_menu!(ui, widget_id("hmi_ctx"), plot_therm_id; width = 180.0f0)
        if ui_menu_item!(ui, widget_id("hmi_ctx_rst"), "Reset Linked Zoom")
            reset_plot_zoom!(app.plot_state_therm)
            reset_plot_zoom!(app.plot_state_vac)
            reset_plot_link!(app.plot_link)
        end
        if ui_menu_item!(ui, widget_id("hmi_ctx_cur"), "Toggle C1/C2 Cursors")
            app.plot_link.cursors_enabled = !app.plot_link.cursors_enabled
        end
        if ui_menu_item!(ui, widget_id("hmi_ctx_csv"), "Export CSV")
            _hmi_do_export_csv!(app)
        end
        end_context_menu!(ui)
    end

    ui_toasts!(ui, app.toasts)
    end_base!(ui, list)
    pr, p_int = begin_canvas!(ui, list, pid_id)
    _draw_and_handle_pid_canvas!(list, ui, app, pr, snap, p_int)
    end_canvas!(ui, list)
    end_overlays!(ui, list)
    return nothing
end

build_hmi_frame!(list::DrawList, app::ProcessHMIAppState, ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_hmi_frame!(list, app, ui, w, h, app.default_metrics)
