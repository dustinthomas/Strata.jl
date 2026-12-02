# Strata ShmWorkbench — Milestone 9 Flagship 2-Process Showcase (M9-S4)
# Pairs a ~4 MiB `--trim=safe` 0 B/frame UI frontend with a stock-Julia worker
# streaming 2D PDE Texture2D heatmaps, multi-series Float64 plots, KPIs, and logs.

using Strata

mutable struct ShmWorkbenchAppState
    host::ShmBridge
    owns_host::Bool
    plot_state::PlotState
    plot_cfg::PlotConfig
    log_buf::LogBuffer
    toasts::ToastQueue
    freq::Float32
    damping::Float32
    amplitude::Float32
    paused::Bool
    frames_received::Int64
    worker_status::ShmStatus
    worker_alive::Bool
    light_mode::Bool
    status_msg::String
    default_metrics::AppMetrics
end

function ShmWorkbenchAppState(host::ShmBridge; owns_host::Bool = true)
    lb = LogBuffer(256)
    push_log_line!(lb, "ShmWorkbench UI initialized (0 B/frame)")
    return ShmWorkbenchAppState(
        host, owns_host, PlotState(),
        PlotConfig(; x_label = "x", y_label = "Amplitude", show_legend = true, show_grid = true),
        lb, ToastQueue(6),
        2.5f0, 0.08f0, 1.0f0, false, Int64(0),
        SHM_STATUS_BOOTING, false, false,
        "Waiting for stock-Julia worker...", AppMetrics()
    )
end

function step_shm_workbench!(app::ShmWorkbenchAppState, input::InputState,
                             dt::Float32, w::Float32, h::Float32)::Nothing
    app.host.is_open || return nothing
    shm_host_heartbeat!(app.host)
    if shm_acquire!(app.host)
        app.frames_received += Int64(1)
    end
    shm_drain_logs!(app.host, app.log_buf)
    app.worker_status = shm_worker_status(app.host)
    app.worker_alive = shm_worker_alive(app.host; timeout_ms = 2500.0)
    return nothing
end

function _wb_status_badge(st::ShmStatus, alive::Bool)::Tuple{String, AnnunciatorState}
    if st == SHM_STATUS_BUSY_GC
        return ("GC STALL", STATUS_WARN)
    elseif !alive || st == SHM_STATUS_STOPPED
        return ("OFFLINE", STATUS_FAULT)
    elseif st == SHM_STATUS_READY
        return ("READY", STATUS_OK)
    else
        return ("BOOTING", STATUS_LOCKED)
    end
end

function build_shm_workbench_frame!(list::DrawList, app::ShmWorkbenchAppState, ui::UIContext,
                                    w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    reset!(list)
    step_toasts!(app.toasts, ui.dt > 0.0f0 ? ui.dt : 0.016f0)
    set_theme!(ui, app.light_mode ? light_theme() : dark_theme())
    th = ui.theme
    sc = shm_reader_scalars(app.host)
    worker_rss = length(sc) >= 7 ? Float32(@inbounds sc[7]) : 0.0f0

    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 0.0f0, padding = Edges(0.0f0), weight = 1.0f0)

    # Menu Bar
    begin_menu_bar!(ui)
    if begin_menu!(ui, widget_id("wb_m_file"), "File"; width = 180.0f0)
        if ui_menu_item!(ui, widget_id("wb_mi_rst"), "Reset Field")
            shm_send_cmd!(app.host, ShmCommand(SHM_CMD_RESET))
            push_toast!(app.toasts, "Sent SHM_CMD_RESET"; severity = TOAST_INFO)
        end
        if ui_menu_item!(ui, widget_id("wb_mi_gc"), "Trigger Worker GC")
            shm_send_cmd!(app.host, ShmCommand(SHM_CMD_TRIGGER_GC))
            push_toast!(app.toasts, "Triggered 500ms Worker GC Stall"; severity = TOAST_WARN)
        end
        ui_menu_item!(ui, widget_id("wb_mi_quit"), "Quit") && (ui.input.quit = true)
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("wb_m_view"), "View"; width = 190.0f0)
        ui_menu_item!(ui, widget_id("wb_mi_th"), "Toggle Theme"; shortcut = "Ctrl+T") && (app.light_mode = !app.light_mode)
        end_menu!(ui)
    end
    ui_spacer!(ui; weight = 1.0f0)
    ui_label!(ui, "ShmWorkbench"; size_px = 13.5f0, color = th.text_muted, bold = true)
    ui_spacer!(ui; weight = 0.0f0, min_px = 12.0f0)
    ui_app_metrics!(ui, metrics; size_px = 13.5f0)
    ui_spacer!(ui; weight = 0.0f0, min_px = 8.0f0)
    ui_metric!(ui, "Worker RAM(MiB):", worker_rss; is_int = false, size_px = 13.5f0, label_color = th.text_muted, value_color = th.warning)
    end_menu_bar!(ui)
    shortcut_pressed(ui, KEY_T, MOD_CTRL) && (app.light_mode = !app.light_mode)

    # Main Split Body
    begin_vstack!(ui; gap = 8.0f0, padding = Edges(8.0f0), weight = 1.0f0)
    begin_split!(ui, widget_id("wb_split"); vertical = false, default_ratio = 0.27f0, min_px = 260.0f0, weight = 1.0f0)

    # Left: Worker Controls & Zero-Copy Telemetry
    begin_panel!(ui, "Worker Controls"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)
    w_lbl, w_st = _wb_status_badge(app.worker_status, app.worker_alive)
    ui_led!(ui, w_lbl, w_st)
    ui_metric!(ui, "Worker PID:", Float32(shm_worker_pid(app.host)); is_int = true, size_px = 13.0f0, value_color = th.accent_hover)

    new_freq = ui_slider!(ui, widget_id("wb_freq"), "Frequency (Hz)", app.freq, 0.2f0, 12.0f0)
    if abs(new_freq - app.freq) > 1.0f-4
        app.freq = new_freq
        shm_send_cmd!(app.host, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(1), arg_f64 = Float64(new_freq)))
    end
    new_damp = ui_slider!(ui, widget_id("wb_damp"), "Damping", app.damping, 0.0f0, 0.5f0)
    if abs(new_damp - app.damping) > 1.0f-4
        app.damping = new_damp
        shm_send_cmd!(app.host, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(2), arg_f64 = Float64(new_damp)))
    end
    new_amp = ui_slider!(ui, widget_id("wb_amp"), "Amplitude", app.amplitude, 0.1f0, 3.0f0)
    if abs(new_amp - app.amplitude) > 1.0f-4
        app.amplitude = new_amp
        shm_send_cmd!(app.host, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(3), arg_f64 = Float64(new_amp)))
    end

    begin_hstack!(ui; gap = 6.0f0, height = 34.0f0)
    if ui_button!(ui, widget_id("wb_pause"), app.paused ? "Resume" : "Pause"; weight = 1.0f0, height = 32.0f0)
        app.paused = !app.paused
        shm_send_cmd!(app.host, ShmCommand(SHM_CMD_ACTION; param_id = Int32(1)))
    end
    if ui_button!(ui, widget_id("wb_reset"), "Reset"; weight = 1.0f0, height = 32.0f0)
        shm_send_cmd!(app.host, ShmCommand(SHM_CMD_RESET))
    end
    end_container!(ui)

    push_style!(ui; accent = th.warning, accent_hover = th.warning)
    if ui_button!(ui, widget_id("wb_gc"), "Trigger Worker GC Stall"; height = 34.0f0)
        shm_send_cmd!(app.host, ShmCommand(SHM_CMD_TRIGGER_GC))
        push_toast!(app.toasts, "Worker GC Stall Triggered"; severity = TOAST_WARN)
    end
    pop_style!(ui)

    meta = shm_reader_meta(app.host)
    energy = length(sc) >= 4 ? Float32(@inbounds sc[4]) : 0.0f0
    whz = length(sc) >= 5 ? Float32(@inbounds sc[5]) : 0.0f0
    ui_metric!(ui, "Sim Time (s):", Float32(meta.sim_time); size_px = 13.0f0, value_color = th.text)
    ui_metric!(ui, "Worker Steps:", Float32(meta.step_count); is_int = true, size_px = 13.0f0, value_color = th.success)
    ui_metric!(ui, "Field Energy:", energy; size_px = 13.0f0, value_color = th.accent_hover)
    ui_metric!(ui, "Worker Hz:", whz; size_px = 13.0f0, value_color = th.success)
    ui_metric!(ui, "Worker RAM(MiB):", worker_rss; size_px = 13.0f0, value_color = th.warning)
    ui_spacer!(ui; weight = 1.0f0)
    end_container!(ui)

    # Right: Live 2D Texture2D + Plot v3 + Worker Log Stream
    split_second!(ui)
    begin_vstack!(ui; gap = 8.0f0, weight = 1.0f0)
    begin_hstack!(ui; gap = 8.0f0, weight = 0.68f0)
    begin_panel!(ui, "2D PDE Field (Texture2D)"; weight = 0.44f0, padding = Edges(8.0f0))
    ui_image!(ui, widget_id("wb_img"), shm_reader_texture(app.host); weight = 1.0f0)
    end_container!(ui)

    begin_panel!(ui, "Wave Cross-Section (Plot v3)"; weight = 0.56f0, padding = Edges(8.0f0))
    ui_plot!(ui, widget_id("wb_plot"), app.plot_state, shm_reader_plot_views(app.host), app.plot_cfg; weight = 1.0f0)
    end_container!(ui)
    end_container!(ui)

    begin_panel!(ui, "Worker Log Stream (UTF-8 LogRing)"; weight = 0.32f0, padding = Edges(8.0f0))
    ui_text_area!(ui, widget_id("wb_logs"), app.log_buf; mono = true, font_size = 13.0f0, weight = 1.0f0)
    end_container!(ui)
    end_container!(ui)

    end_split!(ui)
    end_container!(ui)

    # Status Bar
    begin_status_bar!(ui)
    ui_status_item!(ui, w_lbl; color = th.accent_hover)
    ui_status_item!(ui, app.status_msg; color = th.text_muted, weight = 1.0f0)
    ui_metric!(ui, "Frames Rx:", Float32(app.frames_received); is_int = true, size_px = 13.5f0, value_color = th.accent_hover)
    end_status_bar!(ui)

    end_container!(ui)
    ui_toasts!(ui, app.toasts)
    end_frame!(ui, list)
    return nothing
end

build_shm_workbench_frame!(list::DrawList, app::ShmWorkbenchAppState, ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_shm_workbench_frame!(list, app, ui, w, h, app.default_metrics)
