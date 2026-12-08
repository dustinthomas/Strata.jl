# Strata Live Multi-Channel Vacuum Telemetry Monitor (M2-S5)
# Demonstrates all Milestone 2 capabilities end-to-end:
#   - Wait-free triple-buffered SnapshotBridge{VacuumSnapshot} (background producer -> 0 B/frame UI)
#   - Core ui_plot! (Line / Scatter / Bar modes, Log10/Linear Y, wheel/box zoom, right-drag/Shift+drag pan, hover)
#   - Core Z_MODAL alarm threshold configuration dialog (begin_modal! / end_modal!)
#   - Virtualized LogBuffer telemetry event log (ui_text_area!)
#   - Zero-dependency & juliac --trim=safe standalone binary

using Strata

const VACUUM_BUF_CAP = 240

mutable struct VacuumSnapshot
    times::Vector{Float64}
    p_chamber::Vector{Float64}
    p_foreline::Vector{Float64}
    p_ig::Vector{Float64}
    count::Int32
    sample_seq::Int64
    t_sec::Float64
    chamber_torr::Float64
    foreline_torr::Float64
    ig_torr::Float64
    valve_open::Bool
    alarm_active::Bool
end

function VacuumSnapshot()
    return VacuumSnapshot(
        fill(NaN, VACUUM_BUF_CAP),
        fill(NaN, VACUUM_BUF_CAP),
        fill(NaN, VACUUM_BUF_CAP),
        fill(NaN, VACUUM_BUF_CAP),
        Int32(0), Int64(0), 0.0,
        1.0e-3, 5.0e-2, 1.0e-3,
        true, false
    )
end

mutable struct VacuumControl
    running::Threads.Atomic{Bool}
    pump_active::Threads.Atomic{Bool}
    trigger_burst::Threads.Atomic{Bool}
    alarm_log10_thresh::Threads.Atomic{Float64}
    prev::VacuumSnapshot
end

function VacuumControl()
    return VacuumControl(
        Threads.Atomic{Bool}(true),
        Threads.Atomic{Bool}(true),
        Threads.Atomic{Bool}(false),
        Threads.Atomic{Float64}(-5.0),
        VacuumSnapshot()
    )
end

function step_vacuum_sample!(bridge::SnapshotBridge{VacuumSnapshot}, ctrl::VacuumControl, dt::Float64)::Int64
    src = ctrl.prev
    dst = writer_buffer(bridge)

    n = Int(src.count)
    if n >= VACUUM_BUF_CAP
        @inbounds for i in 1:(VACUUM_BUF_CAP - 1)
            v_t = src.times[i + 1]
            v_c = src.p_chamber[i + 1]
            v_f = src.p_foreline[i + 1]
            v_i = src.p_ig[i + 1]
            src.times[i] = v_t; dst.times[i] = v_t
            src.p_chamber[i] = v_c; dst.p_chamber[i] = v_c
            src.p_foreline[i] = v_f; dst.p_foreline[i] = v_f
            src.p_ig[i] = v_i; dst.p_ig[i] = v_i
        end
        write_idx = VACUUM_BUF_CAP
        new_count = Int32(VACUUM_BUF_CAP)
    else
        @inbounds for i in 1:n
            dst.times[i] = src.times[i]
            dst.p_chamber[i] = src.p_chamber[i]
            dst.p_foreline[i] = src.p_foreline[i]
            dst.p_ig[i] = src.p_ig[i]
        end
        write_idx = n + 1
        new_count = Int32(write_idx)
    end

    seq = src.sample_seq + Int64(1)
    t_now = src.t_sec + dt
    pump_on = ctrl.pump_active[]
    burst = Threads.atomic_xchg!(ctrl.trigger_burst, false)

    ripple = 1.0 + 0.05 * sin(t_now * 2.3) + 0.03 * cos(t_now * 5.7)
    p_ch = src.chamber_torr
    p_fl = src.foreline_torr
    if pump_on
        p_ch = max(2.2e-8, p_ch * 0.90 + 2.2e-8 * 0.10)
        p_fl = max(1.8e-3, p_fl * 0.92 + 1.8e-3 * 0.08)
    else
        p_ch = min(1.0e-2, p_ch * 1.16 + 1.0e-6)
        p_fl = min(2.0e-1, p_fl * 1.08 + 5.0e-4)
    end
    if burst
        p_ch = min(5.0e-3, p_ch * 18.0 + 4.0e-5)
    end
    p_ch *= ripple
    p_fl *= (1.0 + 0.02 * sin(t_now * 1.4))
    p_ig = max(1.0e-9, p_ch * 0.88)

    thresh_torr = 10.0 ^ ctrl.alarm_log10_thresh[]
    alarm = p_ch >= thresh_torr

    @inbounds begin
        src.times[write_idx] = t_now; dst.times[write_idx] = t_now
        src.p_chamber[write_idx] = p_ch; dst.p_chamber[write_idx] = p_ch
        src.p_foreline[write_idx] = p_fl; dst.p_foreline[write_idx] = p_fl
        src.p_ig[write_idx] = p_ig; dst.p_ig[write_idx] = p_ig
    end
    src.count = new_count; dst.count = new_count
    src.sample_seq = seq; dst.sample_seq = seq
    src.t_sec = t_now; dst.t_sec = t_now
    src.chamber_torr = p_ch; dst.chamber_torr = p_ch
    src.foreline_torr = p_fl; dst.foreline_torr = p_fl
    src.ig_torr = p_ig; dst.ig_torr = p_ig
    src.valve_open = pump_on; dst.valve_open = pump_on
    src.alarm_active = alarm; dst.alarm_active = alarm

    return publish!(bridge)
end

function _vacuum_producer_loop(bridge::SnapshotBridge{VacuumSnapshot}, ctrl::VacuumControl)::Nothing
    while ctrl.running[]
        step_vacuum_sample!(bridge, ctrl, 0.05)
        Strata.platform_sleep_us(UInt32(50_000))
    end
    return nothing
end

mutable struct VacuumAppState
    bridge::SnapshotBridge{VacuumSnapshot}
    ctrl::VacuumControl
    plot_state::PlotState
    series_views::Vector{PlotSeriesView}
    plot_markers::Vector{PlotMarker}
    plot_config::PlotConfig
    log_buf::LogBuffer
    tab_labels::Vector{String}
    show_alarm_modal::Bool
    log_y::Bool
    light_mode::Bool
    plot_kind_tab::Int32
    show_chamber::Bool
    show_foreline::Bool
    show_ig::Bool
    alarm_thresh_slider::Float32
    prev_alarm::Bool
    prev_valve::Bool
    step_acc::Float32
    default_metrics::AppMetrics
end

function _make_vacuum_plot_config(log_y::Bool, kind_tab::Int32, markers::Vector{PlotMarker})::PlotConfig
    k = kind_tab == Int32(2) ? PLOT_SCATTER : (kind_tab == Int32(3) ? PLOT_BAR : PLOT_LINE)
    return PlotConfig(
        title = "Live Chamber & Foreline Vacuum Telemetry",
        x_label = "Time [s]",
        y_label = log_y ? "Torr (log10)" : "Torr",
        kind = k,
        log_y = log_y,
        show_grid = true,
        show_hover = true,
        show_legend = true,
        auto_bounds = true,
        default_domain = PlotDomain(0.0, 12.0, log_y ? 1e-9 : 0.0, 1e-1),
        x_ticks_target = Int32(6),
        y_ticks_target = Int32(5),
        markers = markers
    )
end

function VacuumAppState()
    bridge = SnapshotBridge(
        VacuumSnapshot(), VacuumSnapshot(), VacuumSnapshot()
    )
    ctrl = VacuumControl()
    for _ in 1:30
        step_vacuum_sample!(bridge, ctrl, 0.05)
        acquire_latest!(bridge)
    end
    views = PlotSeriesView[]
    sizehint!(views, 4)
    markers = PlotMarker[PlotMarker(0x01, 10.0 ^ -5.0; color = rgba(248, 113, 113), label = "Alarm")]
    lb = LogBuffer(256)
    push_log_line!(lb, "[SYS] Vacuum Telemetry Monitor initialized")
    push_log_line!(lb, "[VALVE] Foreline pump enabled")
    return VacuumAppState(
        bridge, ctrl,
        PlotState(PlotDomain(0.0, 12.0, 1e-9, 1e-1)),
        views, markers, _make_vacuum_plot_config(true, Int32(1), markers),
        lb, ["Line", "Scatter", "Bar"],
        false, true, false, Int32(1), true, true, true, -5.0f0,
        false, true, 0.0f0,
        AppMetrics()
    )
end

function step_vacuum_interactive!(app::VacuumAppState, dt::Float32)::Nothing
    app.step_acc += clamp(dt, 0.0f0, 0.25f0)
    while app.step_acc >= 0.05f0
        app.step_acc -= 0.05f0
        step_vacuum_sample!(app.bridge, app.ctrl, 0.05)
    end
    return nothing
end

function _sync_vacuum_views!(app::VacuumAppState, snap::VacuumSnapshot)::Nothing
    empty!(app.series_views)
    if app.show_chamber
        push!(app.series_views, PlotSeriesView(snap.times, snap.p_chamber, rgba(56, 145, 245); fillto = 1e-10, label = "Chamber"))
    end
    if app.show_foreline
        push!(app.series_views, PlotSeriesView(snap.times, snap.p_foreline, rgba(230, 160, 40); fillto = 1e-10, label = "Foreline"))
    end
    if app.show_ig
        push!(app.series_views, PlotSeriesView(snap.times, snap.p_ig, rgba(52, 195, 115); fillto = 1e-10, label = "Ion Gauge"))
    end
    return nothing
end

function build_vacuum_frame!(list::DrawList, app::VacuumAppState, ui::UIContext, w::Float32, h::Float32,
                             metrics::AppMetrics)::Nothing
    reset!(list)
    set_theme!(ui, app.light_mode ? light_theme() : dark_theme())
    th = ui.theme
    snap, _, _ = acquire_latest!(app.bridge)
    _sync_vacuum_views!(app, snap)

    if snap.alarm_active != app.prev_alarm
        app.prev_alarm = snap.alarm_active
        push_log_line!(app.log_buf, snap.alarm_active ?
            "[ALARM] Chamber pressure above threshold" :
            "[OK] Chamber pressure returned normal")
    end
    if snap.valve_open != app.prev_valve
        app.prev_valve = snap.valve_open
        push_log_line!(app.log_buf, snap.valve_open ?
            "[VALVE] Foreline pump enabled" :
            "[VALVE] Chamber venting")
    end

    if !app.show_alarm_modal && ui.input.last_key == KEY_R
        reset_plot_zoom!(app.plot_state)
    end

    plot_id = widget_id("vac_plot")
    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    app.ctrl.running[] && ui_request_frame!(ui)
    begin_vstack!(ui; gap = 10.0f0, padding = Edges(10.0f0), weight = 1.0f0)

    # Top Toolbar
    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER, height = 34.0f0)
    ui_label!(ui, "Vacuum Telemetry Monitor"; size_px = 18.0f0, color = th.text)
    ui_label!(ui, snap.alarm_active ? "ALARM" : "NOMINAL"; size_px = 14.0f0,
              color = snap.alarm_active ? th.danger : th.success, bold = true)
    ui_spacer!(ui; weight = 1.0f0)
    if app.plot_state.is_zoomed
        rz_id = widget_id("vac_reset_zoom")
        if ui_button!(ui, rz_id, "Reset Zoom"; min_w = 96.0f0, height = 30.0f0)
            reset_plot_zoom!(app.plot_state)
        end
        ui_tooltip!(ui, rz_id, "Reset plot zoom (R)")
    end
    th_id = widget_id("vac_theme_btn")
    if ui_button!(ui, th_id, app.light_mode ? "Dark" : "Light"; min_w = 64.0f0, height = 30.0f0,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        app.light_mode = !app.light_mode
    end
    ui_tooltip!(ui, th_id, "Toggle Light / Dark theme")
    alm_id = widget_id("vac_alarm_cfg")
    if ui_button!(ui, alm_id, "Alarm"; min_w = 72.0f0, height = 30.0f0,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        app.show_alarm_modal = true
    end
    ui_tooltip!(ui, alm_id, "Configure chamber alarm threshold")
    ui_metric!(ui, "Samples:", Float32(snap.sample_seq); is_int = true, size_px = 12.5f0, label_color = th.text_muted, value_color = th.accent_hover)
    ui_app_metrics!(ui, metrics; size_px = 12.5f0)
    end_container!(ui)

    # Main SplitPane: Controls | Plot + Event Log
    begin_split!(ui, widget_id("vac_split"); vertical = false, default_ratio = 0.24f0, min_px = 260.0f0, weight = 1.0f0)
    begin_panel!(ui, "Vacuum Controls"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)

    pump_lbl = app.ctrl.pump_active[] ? "Stop Pump (Vent)" : "Start Pump"
    if ui_button!(ui, widget_id("vac_pump_btn"), pump_lbl; min_w = 160.0f0, height = 32.0f0,
                  bg = app.ctrl.pump_active[] ? th.accent : th.danger)
        app.ctrl.pump_active[] = !app.ctrl.pump_active[]
    end
    if ui_button!(ui, widget_id("vac_burst_btn"), "Inject Gas Burst"; min_w = 160.0f0, height = 32.0f0,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        app.ctrl.trigger_burst[] = true
        push_log_line!(app.log_buf, "[EVENT] Manual gas burst injected")
    end

    new_logy = ui_toggle!(ui, widget_id("vac_logy"), "Log10 Y scale", app.log_y; height = 26.0f0)
    if new_logy != app.log_y
        app.log_y = new_logy
        app.plot_config = _make_vacuum_plot_config(app.log_y, app.plot_kind_tab, app.plot_markers)
        reset_plot_zoom!(app.plot_state)
    end

    ui_label!(ui, "Plot Style"; size_px = 12.0f0, color = th.text_muted)
    new_tab = ui_tab_bar!(ui, widget_id("vac_kind_tabs"), app.plot_kind_tab, app.tab_labels; height = 32.0f0)
    if new_tab != app.plot_kind_tab
        app.plot_kind_tab = new_tab
        app.plot_config = _make_vacuum_plot_config(app.log_y, app.plot_kind_tab, app.plot_markers)
    end

    ui_label!(ui, "Channels"; size_px = 12.0f0, color = th.text_muted)
    app.show_chamber  = ui_checkbox!(ui, widget_id("vac_chk_ch"), "Chamber (Torr)", app.show_chamber; height = 24.0f0)
    app.show_foreline = ui_checkbox!(ui, widget_id("vac_chk_fl"), "Foreline (Torr)", app.show_foreline; height = 24.0f0)
    app.show_ig       = ui_checkbox!(ui, widget_id("vac_chk_ig"), "Ion Gauge (Torr)", app.show_ig; height = 24.0f0)

    log_p = snap.chamber_torr > 0.0 ? Float32(log10(snap.chamber_torr)) : -9.0f0
    ui_metric!(ui, "log10(P_ch):", log_p; is_int = false, size_px = 14.0f0, label_color = th.text_muted, value_color = snap.alarm_active ? th.danger : th.success)
    ui_metric!(ui, "Thresh(log10):", app.alarm_thresh_slider; is_int = false, size_px = 14.0f0, label_color = th.text_muted, value_color = th.warning)

    ui_spacer!(ui; weight = 1.0f0)
    ui_label!(ui, "Right-Click Plot = Menu | Drag = Zoom"; size_px = 11.0f0, color = th.text_muted)
    end_container!(ui)

    split_second!(ui)
    ui_plot!(ui, plot_id, app.plot_state, app.series_views, app.plot_config;
             width = 400.0f0, height = 280.0f0, weight = 1.0f0)
    ui_label!(ui, "Telemetry Event Log"; size_px = 13.0f0, color = th.accent_hover)
    ui_text_area!(ui, widget_id("vac_log"), app.log_buf; height = 160.0f0, font_size = 12.0f0, mono = true)
    end_split!(ui)

    end_container!(ui)

    if begin_context_menu!(ui, widget_id("vac_plot_ctx"), plot_id; width = 168.0f0)
        if ui_menu_item!(ui, widget_id("vac_ctx_reset"), "Reset Zoom")
            reset_plot_zoom!(app.plot_state)
        end
        if ui_menu_item!(ui, widget_id("vac_ctx_csv"), "Export CSV")
            ok = export_plot_csv("vacuum_export.csv", app.series_views)
            push_log_line!(app.log_buf, ok ? "[SYS] Exported vacuum_export.csv" : "[ERR] CSV export failed")
        end
        if ui_menu_item!(ui, widget_id("vac_ctx_png"), "Export PNG")
            p = joinpath(platform_temp_dir(), "vacuum_plot.png")
            ok = export_plot_png!(p, app.series_views, app.plot_cfg, app.plot_state, ui.atlas; theme = th)
            push_log_line!(app.log_buf, ok ? "[SYS] Exported vacuum_plot.png" : "[ERR] PNG export failed")
        end
        end_context_menu!(ui)
    end

    if app.show_alarm_modal
        close_req = begin_modal!(ui, widget_id("vac_alarm_modal"), "Alarm Configuration"; width = 440.0f0, height = 230.0f0)
        ui_label!(ui, "Set Chamber Pressure Alarm Threshold (log10 Torr):"; size_px = 13.0f0, color = th.text)
        new_thresh = ui_slider!(ui, widget_id("vac_thresh_slider"), "log10(Torr)",
                                app.alarm_thresh_slider, -9.0f0, -3.0f0; width = 380.0f0)
        if new_thresh != app.alarm_thresh_slider
            app.alarm_thresh_slider = new_thresh
            app.ctrl.alarm_log10_thresh[] = Float64(new_thresh)
            @inbounds app.plot_markers[1] = PlotMarker(0x01, 10.0 ^ Float64(new_thresh); color = rgba(248, 113, 113), label = "Alarm")
        end
        app.log_buf.follow_tail = ui_checkbox!(ui, widget_id("vac_follow_tail"), "Auto-scroll event log", app.log_buf.follow_tail)
        ui_spacer!(ui; weight = 1.0f0)
        begin_hstack!(ui; gap = 8.0f0)
        ui_spacer!(ui; weight = 1.0f0)
        done_btn = ui_button!(ui, widget_id("vac_modal_done"), "Done"; min_w = 90.0f0, height = 32.0f0)
        end_container!(ui)
        end_modal!(ui)
        (close_req || done_btn) && (app.show_alarm_modal = false)
    end

    end_frame!(ui, list)
    return nothing
end

build_vacuum_frame!(list::DrawList, app::VacuumAppState, ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_vacuum_frame!(list, app, ui, w, h, app.default_metrics)
