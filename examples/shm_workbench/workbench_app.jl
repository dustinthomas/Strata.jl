include("../demo_theme.jl")

# Strata ShmWorkbench — Milestone 9 Flagship 2-Process Showcase (M9-S4)
# Pairs a ~4 MiB `--trim=safe` 0 B/frame UI frontend with a stock-Julia worker
# streaming 2D PDE Texture2D heatmaps, multi-series Float64 plots, KPIs, and logs.

using Strata
using Strata.Shm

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
    sim::Int32
    sim_opts::Vector{String}
    plot_cfgs::Vector{PlotConfig}
    sim_pending::Bool
    sim_await::Bool
    sim_sent_frame::Int64
end

# Shown only when the worker log says the example env failed to load.
const WB_UI_NEED_ENV = "Sim unavailable. Instantiate examples/shm_worker_env and stay on the wave."

function ShmWorkbenchAppState(host::ShmBridge; owns_host::Bool = true)
    lb = LogBuffer(256)
    push_log_line!(lb, "ShmWorkbench UI initialized (0 B/frame)")
    cfgs = PlotConfig[
        PlotConfig(; x_label = "x", y_label = "Amplitude", show_legend = true, show_grid = true),
        PlotConfig(; x_label = "x", y_label = "z / y", show_legend = true, show_grid = true, decimate = false),
        PlotConfig(; x_label = "x", y_label = "u / v", show_legend = true, show_grid = true),
        PlotConfig(; x_label = "frequency", y_label = "dB", show_legend = true, show_grid = true),
    ]
    return ShmWorkbenchAppState(
        host, owns_host, PlotState(), cfgs[1],
        lb, ToastQueue(6),
        2.5f0, 0.08f0, 1.0f0, false, Int64(0),
        SHM_STATUS_BOOTING, false, false,
        "Waiting for stock-Julia worker...", AppMetrics(),
        Int32(0), String["Wave", "Lorenz", "Gray-Scott", "Spectrum"], cfgs,
        false, false, Int64(0),
    )
end

function _wb_parse_flags(args::Vector{String})
    shm_name = ""
    no_spawn = false
    with_worker = false
    sim_tok = ""
    dump_path = ""
    sim_timeout_s = 0.0
    min_steps = Int64(0)
    for a in args
        if startswith(a, "--shm=")
            shm_name = String(SubString(a, 7))
        elseif a == "--no-spawn"
            no_spawn = true
        elseif a == "--with-worker"
            with_worker = true
        elseif startswith(a, "--sim=")
            sim_tok = String(SubString(a, 7))
        elseif startswith(a, "--dump=")
            dump_path = String(SubString(a, 8))
        elseif startswith(a, "--sim-timeout-s=")
            v = tryparse(Float64, SubString(a, sizeof("--sim-timeout-s=") + 1))
            v !== nothing && (sim_timeout_s = max(v, 0.0))
        elseif startswith(a, "--min-steps=")
            v = tryparse(Int64, SubString(a, sizeof("--min-steps=") + 1))
            v !== nothing && (min_steps = max(v, Int64(0)))
        end
    end
    return (shm_name, no_spawn, with_worker, sim_tok, dump_path, sim_timeout_s, min_steps)
end

function wb_parse_sim_token(token::String)::Int32
    token == "wave" && return Int32(0)
    token == "lorenz" && return Int32(1)
    token == "gray-scott" && return Int32(2)
    token == "spectrum" && return Int32(3)
    v = tryparse(Int32, token)
    v === nothing && return Int32(-1)
    (v < Int32(0) || v > Int32(3)) && return Int32(-1)
    return v
end

function wb_safe_dump_path(path::String)::String
    isempty(path) && return ""
    startswith(path, "/") || return ""
    for i in eachindex(path)
        c = path[i]
        ok = ('a' <= c <= 'z') || ('A' <= c <= 'Z') || ('0' <= c <= '9') || c == '/' || c == '.' || c == '_' || c == '-'
        ok || return ""
    end
    return path
end

function wb_worker_project(manifest_present::Bool)::String
    return manifest_present ? "examples/shm_worker_env" : "."
end

# Knob lo, hi, default. Must match examples/shm_worker.jl WB_LO / WB_HI / WB_DEF.
function wb_ui_knob(sim::Int32, slot::Int32)::Tuple{Float32, Float32, Float32}
    if sim == Int32(1)
        slot == Int32(1) && return (1.0f0, 20.0f0, 10.0f0)
        slot == Int32(2) && return (10.0f0, 48.0f0, 28.0f0)
        return (0.5f0, 4.0f0, 2.667f0)
    elseif sim == Int32(2)
        slot == Int32(1) && return (0.01f0, 0.08f0, 0.054f0)
        slot == Int32(2) && return (0.03f0, 0.07f0, 0.062f0)
        return (0.05f0, 0.22f0, 0.16f0)
    elseif sim == Int32(3)
        slot == Int32(1) && return (2.0f0, 40.0f0, 12.0f0)
        slot == Int32(2) && return (1.0f0, 6.0f0, 2.5f0)
        return (0.0f0, 2.0f0, 0.35f0)
    else
        slot == Int32(1) && return (0.2f0, 12.0f0, 2.5f0)
        slot == Int32(2) && return (0.0f0, 0.5f0, 0.08f0)
        return (0.1f0, 3.0f0, 1.0f0)
    end
end

function wb_ui_knob_label(sim::Int32, slot::Int32)::String
    if sim == Int32(1)
        slot == Int32(1) && return "Sigma"
        slot == Int32(2) && return "Rho"
        return "Beta"
    elseif sim == Int32(2)
        slot == Int32(1) && return "Feed F"
        slot == Int32(2) && return "Kill k"
        return "Diffuse Du"
    elseif sim == Int32(3)
        slot == Int32(1) && return "Tone (Hz)"
        slot == Int32(2) && return "Ratio"
        return "Chirp"
    else
        slot == Int32(1) && return "Frequency (Hz)"
        slot == Int32(2) && return "Damping"
        return "Amplitude"
    end
end

function wb_field_title(sim::Int32)::String
    sim == Int32(1) && return "Lorenz density (x-z)"
    sim == Int32(2) && return "Gray-Scott v field"
    sim == Int32(3) && return "Spectrogram"
    return "2D Wave Field"
end

function wb_plot_title(sim::Int32)::String
    sim == Int32(1) && return "Lorenz phase (x-z, x-y)"
    sim == Int32(2) && return "Center row (u, v)"
    sim == Int32(3) && return "Spectrum (dB, peak hold)"
    return "Wave Cross-Section"
end

function wb_apply_ui_sim!(app::ShmWorkbenchAppState, sim::Int32; queue::Bool = true)::Nothing
    (sim < Int32(0) || sim > Int32(3)) && return nothing
    app.sim = sim
    _, _, d1 = wb_ui_knob(sim, Int32(1))
    _, _, d2 = wb_ui_knob(sim, Int32(2))
    _, _, d3 = wb_ui_knob(sim, Int32(3))
    app.freq = d1
    app.damping = d2
    app.amplitude = d3
    app.plot_cfg = app.plot_cfgs[Int(sim) + 1]
    app.sim_pending = queue
    app.sim_await = false
    return nothing
end

function wb_flush_sim_cmds!(app::ShmWorkbenchAppState)::Nothing
    app.sim_pending || return nothing
    host = app.host
    ok = shm_send_cmd!(host, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(4), arg_f64 = Float64(app.sim)))
    ok = shm_send_cmd!(host, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(1), arg_f64 = Float64(app.freq))) && ok
    ok = shm_send_cmd!(host, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(2), arg_f64 = Float64(app.damping))) && ok
    ok = shm_send_cmd!(host, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(3), arg_f64 = Float64(app.amplitude))) && ok
    ok || return nothing
    app.sim_pending = false
    app.sim_await = true
    app.sim_sent_frame = app.frames_received
    return nothing
end

function wb_reported_sim(sc)::Int32
    length(sc) < 8 && return Int32(-1)
    raw = @inbounds sc[8]
    isfinite(raw) || return Int32(-1)
    (raw < -0.5 || raw > 3.5) && return Int32(-1)
    return unsafe_trunc(Int32, round(raw))
end

function wb_wave_fallback_status(lb::LogBuffer, opts::Vector{String}, wanted::Int32)::String
    n = log_line_count(lb)
    n <= 0 && return ""
    lo = max(1, n - 11)
    for i in n:-1:lo
        line = log_get_line(lb, i)
        if occursin("failed a step", line)
            err = ""
            if i > lo
                for j in (i - 1):-1:lo
                    earlier = log_get_line(lb, j)
                    # A previous failure ends this one. An install line between the
                    # error and this failure must not hide the error text.
                    if occursin("failed a step", earlier)
                        break
                    end
                    k = findfirst(" error: ", earlier)
                    k === nothing && continue
                    err = earlier[last(k) + 1:end]
                    break
                end
            end
            wi = Int(wanted) + 1
            name = (1 <= wi <= length(opts)) ? opts[wi] : "Sim"
            detail = isempty(err) ? "step failed" : err
            return name * " failed a step: " * detail * ". Returning to the wave."
        end
        if occursin("examples/shm_worker_env", line)
            return WB_UI_NEED_ENV
        end
    end
    return ""
end

function wb_reconcile_worker_sim!(app::ShmWorkbenchAppState)::Nothing
    app.sim_pending && return nothing
    # The frame in flight at send time, and the next one, can still name the
    # previous sim. After that window, keep following the worker so a later
    # fallback still moves the dropdown.
    if app.sim_await
        app.frames_received < app.sim_sent_frame + Int64(2) && return nothing
    elseif app.frames_received <= Int64(0)
        return nothing
    end
    reported = wb_reported_sim(shm_reader_scalars(app.host))
    (reported < Int32(0) || reported > Int32(3)) && return nothing
    if reported == app.sim
        app.sim_await = false
        return nothing
    end
    wanted = app.sim
    # The switch already queued its own knobs onto the sim the worker kept.
    # Re-send that sim's defaults so the sliders and the worker match.
    wb_apply_ui_sim!(app, reported; queue = true)
    if wanted != Int32(0) && reported == Int32(0)
        msg = wb_wave_fallback_status(app.log_buf, app.sim_opts, wanted)
        isempty(msg) || (app.status_msg = msg)
    end
    return nothing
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
    demo_theme!(ui, app.light_mode ? light_theme() : dark_theme(), w, h)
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

    wb_reconcile_worker_sim!(app)
    ui_label!(ui, "Simulation"; size_px = 13.0f0, color = th.text_muted)
    shown = app.sim + Int32(1)
    picked = ui_dropdown!(ui, widget_id("wb_sim"), shown, app.sim_opts; width = 220.0f0, height = 36.0f0)
    if picked != shown
        wb_apply_ui_sim!(app, picked - Int32(1))
    end
    wb_flush_sim_cmds!(app)

    k1lo, k1hi, _ = wb_ui_knob(app.sim, Int32(1))
    k2lo, k2hi, _ = wb_ui_knob(app.sim, Int32(2))
    k3lo, k3hi, _ = wb_ui_knob(app.sim, Int32(3))
    new_freq = ui_slider!(ui, widget_id("wb_freq"), wb_ui_knob_label(app.sim, Int32(1)), app.freq, k1lo, k1hi)
    if abs(new_freq - app.freq) > 1.0f-4
        app.freq = new_freq
        shm_send_cmd!(app.host, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(1), arg_f64 = Float64(new_freq)))
    end
    new_damp = ui_slider!(ui, widget_id("wb_damp"), wb_ui_knob_label(app.sim, Int32(2)), app.damping, k2lo, k2hi)
    if abs(new_damp - app.damping) > 1.0f-4
        app.damping = new_damp
        shm_send_cmd!(app.host, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(2), arg_f64 = Float64(new_damp)))
    end
    new_amp = ui_slider!(ui, widget_id("wb_amp"), wb_ui_knob_label(app.sim, Int32(3)), app.amplitude, k3lo, k3hi)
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
    begin_panel!(ui, wb_field_title(app.sim); weight = 0.44f0, padding = Edges(8.0f0))
    ui_image!(ui, widget_id("wb_img"), shm_reader_texture(app.host); weight = 1.0f0)
    end_container!(ui)

    begin_panel!(ui, wb_plot_title(app.sim); weight = 0.56f0, padding = Edges(8.0f0))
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
    wsim = Int32(0)
    if length(sc) >= 8
        raw = @inbounds sc[8]
        if raw >= 0.0 && raw <= 3.0
            wsim = unsafe_trunc(Int32, round(raw))
        end
    end
    ui_status_item!(ui, app.sim_opts[Int(wsim) + 1]; color = th.text)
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
