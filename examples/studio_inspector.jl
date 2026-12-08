# Thin trim-safe @main entrypoint for Strata Studio / Inspector (M7-S5 + M8-S5).
# Supports --headless via run_app! (0 B/frame) and interactive OS multi-window
# DockSpace Pop-Out / Re-Dock via WindowManager.

using Strata

include("studio_inspector/studio_app.jl")

function _studio_step_windows!(wm::WindowManager, app::StudioInspectorAppState,
                               metrics::AppMetrics, dt::Float32)::Nothing
    # Render primary Studio window
    if length(wm.windows) >= 1 && wm.windows[1].open
        w1 = wm.windows[1]
        if w1.input.window_visible && !w1.input.window_minimized
            w1.ui.dt = dt
            build_studio_frame!(w1.list, app, w1.ui, Float32(w1.width), Float32(w1.height), metrics)
            wm_present_window!(wm, Int32(1), w1.ui.theme.bg)
        end
        if w1.input.quit || w1.input.close_requested
            wm.quit_all = true
        end
    end

    # Handle DockSpace Pop-Out requests -> spawn secondary OS window
    pop_id = dock_popout_requested!(app.dock)
    if pop_id != WIDGET_ID_NONE
        pi = dock_find_pane(app.dock, pop_id)
        if pi > Int32(0)
            dock_set_floating!(app.dock, pi, true)
            title = (@inbounds app.dock.pane_titles[pi]) * " (Strata Studio)"
            wm_open_window!(wm, title, 480, 560; tag = pop_id, primary = false)
        end
    end

    # Render & manage open secondary OS windows
    @inbounds for i in 2:length(wm.windows)
        wi = wm.windows[i]
        wi.open || continue
        if wi.input.window_visible && !wi.input.window_minimized
            wi.ui.dt = dt
            build_studio_detached_pane_frame!(wi.list, app, wi.tag, wi.ui, Float32(wi.width), Float32(wi.height), metrics)
            wm_present_window!(wm, Int32(i), wi.ui.theme.bg)
        end
        if wi.input.close_requested || app.redock_req_id == wi.tag
            pi = dock_find_pane(app.dock, wi.tag)
            pi > Int32(0) && dock_set_floating!(app.dock, pi, false)
            wm_close_window!(wm, Int32(i))
            app.redock_req_id == wi.tag && (app.redock_req_id = WIDGET_ID_NONE)
        end
    end
    return nothing
end

function run_studio_multiwindow!(app::StudioInspectorAppState, cfg::AppConfig)::Cint
    fpath = default_system_font_path()
    atlas = ncodeunits(fpath) > 0 ? load_sdf_font(fpath; base_px = 40, atlas_size = 1536) : empty_sdf_atlas()
    wm = WindowManager(atlas; backend = cfg.backend, vsync = cfg.vsync, headless = false)
    wm_open_window!(wm, cfg.title, cfg.width, cfg.height; tag = widget_id("studio_main"), primary = true)
    metrics = app.default_metrics
    t_prev = time_ns()
    frame_work_ms = Int32(0)
    skipped_frames = Int32(0)

    while !wm.quit_all && wm_open_count(wm) > 0
        any_shown, any_hidden_or_min, any_foc, any_exp, min_rw, any_full = Strata._wm_visibility_summary(wm)
        dev_cap = (app.dev_client.connected || app.dev_client.connecting) ? Int32(16) : Int32(-1)
        wait_ms = Strata._frame_wait_ms(
            idle_wait = cfg.idle_wait, visible = any_shown,
            minimized = !any_shown && any_hidden_or_min,
            focused = any_foc, exposed = any_exp, redraw_ms = min_rw,
            elapsed_ms = frame_work_ms, dev_cap_ms = dev_cap,
            vsync = cfg.vsync, idle_throttle = !any_full
        )
        wm_poll_events!(wm; timeout_ms = wait_ms)
        (app.dev_client.connected || app.dev_client.connecting) && dev_client_poll!(app.dev_client)
        t_now = time_ns()
        dt = clamp(Float32((t_now - t_prev) * 1e-9), 0.0001f0, 0.1f0)
        t_prev = t_now
        tr0 = time_ns()
        _studio_step_windows!(wm, app, metrics, dt)
        if any_hidden_or_min
            skipped_frames += Int32(1)
            skipped_frames % Int32(16) == Int32(0) && Strata.wm_sync_window_flags!(wm)
        else
            skipped_frames = Int32(0)
        end
        frame_work_ms = Int32(clamp(Int64((time_ns() - tr0) ÷ Int64(1_000_000)), Int64(0), Int64(1000)))
        if any_shown
            metrics.fps = metrics.fps * 0.9f0 + (1.0f0 / dt) * 0.1f0
            metrics.frame_count += Int64(1)
        end
        metrics.rss_acc += dt
        if metrics.rss_acc >= 0.5f0
            metrics.rss_mib = app_sample_rss_mib!(metrics.statm_buf)
            metrics.rss_acc = 0.0f0
        end
    end
    dev_client_disconnect!(app.dev_client)
    wm_destroy!(wm)
    return Cint(0)
end

function (@main)(args::Vector{String})::Cint
    app = StudioInspectorAppState()
    base = AppConfig(
        title = "Strata Studio / Inspector (Phase B)",
        width = 1380,
        height = 860,
        vsync = true,
        idle_wait = true,
        backend = BACKEND_GL,
        frames = 20
    )
    cfg = isempty(args) ? base : parse_app_args(base, args)
    if cfg.headless || cfg.show_help
        return run_app!(app, build_studio_frame!; config = cfg, args = args)
    end
    return run_studio_multiwindow!(app, cfg)
end
