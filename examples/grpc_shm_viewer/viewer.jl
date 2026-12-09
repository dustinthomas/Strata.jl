# Trim-safe Strata viewer for the gRPC + ShmBridge + juliac --trim example.
# Creates the ShmBridge region as SHM_HOST, polls frames at 0 B/frame, and renders
# a live Plot + Texture2D heatmap + worker telemetry.

using Strata

include("frame_reader.jl")

const GRPC_VIEWER_SERIES_LEN = 256
const GRPC_VIEWER_TEX_W      = 128
const GRPC_VIEWER_TEX_H      = 128

mutable struct GrpcViewerAppState
    host::ShmBridge
    stats::GrpcFrameStats
    plot_state::PlotState
    plot_cfg::PlotConfig
    plot_views::Vector{PlotSeriesView}
    worker_status::ShmStatus
    worker_alive::Bool
    t_start_ns::UInt64
    headless_pace_us::UInt32
    render_frames::Int64
    default_metrics::AppMetrics
end

function GrpcViewerAppState(host::ShmBridge; headless_pace_us::UInt32 = UInt32(0))
    cfg = PlotConfig(; x_label = "x", y_label = "y", show_legend = true, show_grid = true)
    pviews = PlotSeriesView[@inbounds shm_reader_plot_views(host)[1]]
    return GrpcViewerAppState(
        host,
        GrpcFrameStats(),
        PlotState(),
        cfg,
        pviews,
        SHM_STATUS_BOOTING,
        false,
        time_ns(),
        headless_pace_us,
        Int64(0),
        AppMetrics(),
    )
end

function _gv_parse_flags(args::Vector{String})::Tuple{String, Float64}
    shm_name = "/strata_grpc_example"
    seconds = 0.0
    i = 1
    n = length(args)
    while i <= n
        a = args[i]
        if a == "--shm" && i < n
            val = args[i + 1]
            isempty(val) || (shm_name = val)
            i += 2
            continue
        elseif startswith(a, "--shm=")
            val = String(SubString(a, 7))
            isempty(val) || (shm_name = val)
        elseif a == "--seconds" && i < n
            v = tryparse(Float64, args[i + 1])
            v !== nothing && (seconds = max(v, 0.0))
            i += 2
            continue
        elseif startswith(a, "--seconds=")
            v = tryparse(Float64, SubString(a, 11))
            v !== nothing && (seconds = max(v, 0.0))
        end
        i += 1
    end
    return (shm_name, seconds)
end

function _gv_status_badge(st::ShmStatus, alive::Bool)::Tuple{String, AnnunciatorState}
    if !alive || st == SHM_STATUS_STOPPED
        return ("OFFLINE", STATUS_FAULT)
    elseif st == SHM_STATUS_READY
        return ("STREAMING", STATUS_OK)
    elseif st == SHM_STATUS_BUSY_GC
        return ("BUSY", STATUS_WARN)
    else
        return ("WAITING", STATUS_LOCKED)
    end
end

function step_grpc_viewer!(app::GrpcViewerAppState, input::InputState,
                           dt::Float32, w::Float32, h::Float32)::Nothing
    app.host.is_open || return nothing
    if app.headless_pace_us > UInt32(0)
        Strata._shm_sleep_us(app.headless_pace_us)
    end
    poll_grpc_frame!(app.host, app.stats)
    app.worker_status = shm_worker_status(app.host)
    app.worker_alive = shm_worker_alive(app.host; timeout_ms = 2500.0)
    return nothing
end

function build_grpc_viewer_frame!(list::DrawList, app::GrpcViewerAppState, ui::UIContext,
                                  w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    app.render_frames += Int64(1)
    reset!(list)
    th = ui.theme

    sc = shm_reader_scalars(app.host)
    point_count = length(sc) >= 3 ? Float32(@inbounds sc[3]) : Float32(app.stats.last_valid_len)

    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 8.0f0, padding = Edges(10.0f0), weight = 1.0f0)

    # Top bar
    begin_menu_bar!(ui)
    ui_label!(ui, "Strata gRPC + ShmBridge Viewer"; size_px = 14.0f0, color = th.text, bold = true)
    ui_spacer!(ui; weight = 1.0f0)
    ui_app_metrics!(ui, metrics; size_px = 13.0f0)
    end_menu_bar!(ui)

    # Split body: left telemetry + right visualizers
    begin_split!(ui, widget_id("gv_split"); vertical = false, default_ratio = 0.26f0, min_px = 230.0f0, weight = 1.0f0)

    begin_panel!(ui, "gRPC -> ShmBridge Telemetry"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)
    w_lbl, w_st = _gv_status_badge(app.worker_status, app.worker_alive)
    ui_led!(ui, w_lbl, w_st)
    ui_metric!(ui, "Client PID:", Float32(shm_worker_pid(app.host)); is_int = true, size_px = 13.0f0, value_color = th.accent_hover)
    ui_metric!(ui, "Frames Rx:", Float32(app.stats.frames_received); is_int = true, size_px = 13.0f0, value_color = th.success)
    ui_metric!(ui, "Dropped:", Float32(app.stats.frames_dropped); is_int = true, size_px = 13.0f0, value_color = th.warning)
    ui_metric!(ui, "Last Seq:", Float32(max(app.stats.last_seq, Int64(0))); is_int = true, size_px = 13.0f0, value_color = th.text)
    ui_metric!(ui, "Sim Time (s):", Float32(app.stats.last_sim_time); size_px = 13.0f0, value_color = th.text)
    ui_metric!(ui, "Points:", point_count; is_int = true, size_px = 13.0f0, value_color = th.accent_hover)
    ui_spacer!(ui; weight = 1.0f0)
    end_container!(ui)

    split_second!(ui)
    begin_hstack!(ui; gap = 8.0f0, weight = 1.0f0)
    begin_panel!(ui, "Synthetic Field (128x128 ARGB8888)"; weight = 0.45f0, padding = Edges(8.0f0))
    if app.stats.frames_received > Int64(0) && app.stats.last_tex_valid > Int32(0)
        ui_image!(ui, widget_id("gv_tex"), shm_reader_texture(app.host); weight = 1.0f0)
    else
        ui_label!(ui, "Waiting for texture frame..."; size_px = 13.0f0, color = th.text_muted)
        ui_spacer!(ui; weight = 1.0f0)
    end
    end_container!(ui)

    begin_panel!(ui, "Streamed Waveform (Float64)"; weight = 0.55f0, padding = Edges(8.0f0))
    if app.stats.frames_received > Int64(0) && app.stats.last_valid_len > Int32(0)
        pv = @inbounds shm_reader_plot_views(app.host)[1]
        @inbounds app.plot_views[1] = PlotSeriesView(
            pv.xs, pv.ys, pv.color, pv.fillto, pv.stroke_w, pv.point_r,
            pv.label, pv.colors, pv.y_axis, pv.start_idx, app.stats.last_valid_len, pv.y_err,
        )
        ui_plot!(ui, widget_id("gv_plot"), app.plot_state, app.plot_views, app.plot_cfg; weight = 1.0f0)
    else
        ui_label!(ui, "Waiting for waveform frame..."; size_px = 13.0f0, color = th.text_muted)
        ui_spacer!(ui; weight = 1.0f0)
    end
    end_container!(ui)
    end_container!(ui)

    end_split!(ui)

    begin_status_bar!(ui)
    ui_status_item!(ui, w_lbl; color = th.accent_hover)
    ui_status_item!(ui, "Host creates SHM; restart viewer then client if either restarts"; color = th.text_muted, weight = 1.0f0)
    ui_metric!(ui, "Rx:", Float32(app.stats.frames_received); is_int = true, size_px = 13.0f0, value_color = th.success)
    end_status_bar!(ui)

    end_container!(ui)
    end_frame!(ui, list)
    return nothing
end

build_grpc_viewer_frame!(list::DrawList, app::GrpcViewerAppState, ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_grpc_viewer_frame!(list, app, ui, w, h, app.default_metrics)

function _gv_resolve_headless_timing(cfg::AppConfig, args::Vector{String}, seconds::Float64)::Tuple{AppConfig, UInt32}
    has_frames_flag = any(a -> startswith(a, "--frames="), args)
    target_frames = cfg.frames
    pace_us = UInt32(0)
    if cfg.headless && seconds > 0.0
        if !has_frames_flag
            target_frames = clamp(round(Int, seconds * 100.0), 1, 100_000)
            pace_us = UInt32(10_000)
        else
            pace_us = unsafe_trunc(UInt32, clamp(round((seconds * 1.0e6) / max(target_frames, 1)), 0.0, 1_000_000.0))
        end
        cfg = AppConfig(
            title = cfg.title,
            width = cfg.width,
            height = cfg.height,
            vsync = cfg.vsync,
            idle_wait = cfg.idle_wait,
            headless = cfg.headless,
            backend = cfg.backend,
            frames = target_frames,
            show_help = cfg.show_help,
        )
    end
    return (cfg, pace_us)
end

function (@main)(args::Vector{String})::Cint
    base = AppConfig(
        title = "Strata gRPC + ShmBridge Viewer",
        width = 1200,
        height = 760,
        vsync = true,
        idle_wait = false,
        backend = BACKEND_GL,
        frames = 20,
    )
    cfg = isempty(args) ? base : parse_app_args(base, args)
    if cfg.show_help
        return run_app!(nothing, (l, s, u, w, h, m) -> nothing; config = cfg, args = args)
    end

    shm_name, seconds = _gv_parse_flags(args)
    cfg, pace_us = _gv_resolve_headless_timing(cfg, args, seconds)

    spec = ShmSpec(
        ; n_scalars = 4,
        n_series = 1,
        series_len = GRPC_VIEWER_SERIES_LEN,
        tex_w = GRPC_VIEWER_TEX_W,
        tex_h = GRPC_VIEWER_TEX_H,
        log_cap_bytes = 256,
        cmd_ring_cap = 8,
    )
    host = shm_create(
        shm_name, spec;
        series_labels = String["gRPC Stream"],
        series_colors = ColorRGBA[rgba(56, 189, 248)],
    )
    app = GrpcViewerAppState(host; headless_pace_us = pace_us)
    app.t_start_ns = time_ns()
    try
        rc = run_app!(app, build_grpc_viewer_frame!; config = cfg, step_fn = step_grpc_viewer!, args = args)
        if cfg.headless
            elapsed_s = max(Float64(time_ns() - app.t_start_ns) / 1.0e9, 1.0e-6)
            mean_fps = Float64(app.stats.frames_received) / elapsed_s
            render_fps = Float64(app.render_frames) / elapsed_s
            @ccall printf("frames_received=%lld\n"::Cstring; Clonglong(app.stats.frames_received)::Clonglong)::Cint
            @ccall printf("frames_dropped=%lld\n"::Cstring; Clonglong(app.stats.frames_dropped)::Clonglong)::Cint
            @ccall printf("mean_fps=%.2f\n"::Cstring; Cdouble(mean_fps)::Cdouble)::Cint
            @ccall printf("render_fps=%.2f\n"::Cstring; Cdouble(render_fps)::Cdouble)::Cint
        end
        return rc
    finally
        shm_close!(host)
    end
end
