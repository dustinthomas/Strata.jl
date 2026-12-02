# Reproducible Visual Asset & Example Verification Harness for Strata User Manual.
# Run via: ./run.sh docs-assets

using Strata

const ASSET_DIR = joinpath(@__DIR__, "src", "assets", "manual")

# Isolate each bundled example in its own submodule so helper names never collide.
module _ExRGA
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "rga", "rga_app.jl"))
end
module _ExVacuum
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "vacuum", "vacuum_app.jl"))
end
module _ExVTools
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "vacuum_tools", "vtools_app.jl"))
end
module _ExPLife
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "particle_life", "plife_app.jl"))
end
module _ExHMI
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "process_hmi", "hmi_app.jl"))
end
module _ExStudio
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "studio_inspector", "studio_app.jl"))
end
module _ExShm
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "shm_workbench", "workbench_app.jl"))
end
module _ExGallery
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "gallery", "gallery_app.jl"))
end

# ---------------------------------------------------------------------------
# Media Export & Verification Helpers
# ---------------------------------------------------------------------------

function save_png_compressed!(path::String, fb::Framebuffer)::Nothing
    mktempdir() do td
        tmp = joinpath(td, "raw.png")
        ok = export_png(tmp, fb)
        ok || error("export_png failed for $path")
        run(`ffmpeg -y -loglevel error -i $tmp -compression_level 9 $path`)
    end
    (isfile(path) && filesize(path) > 1000) || error("Invalid compressed PNG: $path")
    println("  [PNG] ", basename(path), " (", Int(fb.width), "x", Int(fb.height), ", ", round(filesize(path) / 1024; digits = 1), " KiB)")
    return nothing
end

function record_mp4!(path::String, w::Int, h::Int, nframes::Int, render_frame_fn!::F; fps::Int = 24)::Nothing where {F}
    @assert iseven(w) && iseven(h) "yuv420p requires even dimensions"
    fb = Framebuffer(w, h)
    list = DrawList(32768)
    cmd = `ffmpeg -y -loglevel error -f rawvideo -pix_fmt bgra -s $(w)x$(h) -r $(fps) -i pipe:0 -c:v libx264 -preset medium -crf 22 -pix_fmt yuv420p -movflags +faststart $path`
    open(cmd, "w") do io
        for fi in 1:nframes
            render_frame_fn!(fb, list, fi)
            write(io, fb.pixels)
        end
    end
    (isfile(path) && filesize(path) > 4000) || error("Invalid MP4 output: $path")
    println("  [MP4] ", basename(path), " (", w, "x", h, ", ", nframes, " frames @ ", fps, "fps, ", round(filesize(path) / 1024; digits = 1), " KiB)")
    return nothing
end

function render_ui_png!(path::String, w::Int, h::Int, atlas::SDFFontAtlas, ui::UIContext,
                        draw_ui_fn!::F; warmup::Int = 2, check_zero_alloc::Bool = false)::Nothing where {F}
    fb = Framebuffer(w, h)
    list = DrawList(32768)
    vp = Rect(0.0f0, 0.0f0, Float32(w), Float32(h))
    function one_frame()
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        draw_ui_fn!(ui, list)
        end_frame!(ui, list)
        clear!(fb, ui.theme.bg)
        execute!(fb, list, atlas)
        return nothing
    end
    for _ in 1:warmup
        one_frame()
    end
    if check_zero_alloc
        alloc = @allocated one_frame()
        alloc == 0 || error("Expected 0 B/frame for $(basename(path)), got $alloc B")
    end
    save_png_compressed!(path, fb)
    return nothing
end

# ---------------------------------------------------------------------------
# 1. Index: Hello Strata & Hero Showcase
# ---------------------------------------------------------------------------

function gen_index_assets!(atlas::SDFFontAtlas)::Nothing
    ui = UIContext(atlas, InputState())
    clicks = Ref(Int32(3))
    render_ui_png!(joinpath(ASSET_DIR, "hello_strata.png"), 640, 360, atlas, ui, (u, _) -> begin
        begin_vstack!(u; gap = 12.0f0, padding = Edges(20.0f0), weight = 1.0f0)
        begin_panel!(u, "Hello Strata"; weight = 1.0f0)
        ui_label!(u, "Zero-dependency Julia GUI with 0 B/frame steady-state rendering.")
        ui_metric!(u, "Clicks", Float32(clicks[]); is_int = true)
        ui_progress!(u, 0.65f0)
        if ui_button!(u, widget_id("hello_btn"), "Click Me"; min_w = 140.0f0)
            clicks[] += Int32(1)
        end
        end_container!(u)
        end_container!(u)
    end; check_zero_alloc = true)

    # Hero Showcase: 4 flagship apps cycling 24 frames each (96 frames = 4.0s @ 24fps)
    w, h = 960, 600
    wf, hf = Float32(w), Float32(h)

    hmi = _ExHMI.ProcessHMIAppState()
    hmi_ui = UIContext(atlas, InputState())

    plife = _ExPLife.PLifeAppState()
    plife_ui = UIContext(atlas, InputState())

    studio = _ExStudio.StudioInspectorAppState()
    studio_ui = UIContext(atlas, InputState())

    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 64, tex_w = 48, tex_h = 48, log_cap_bytes = 2048, cmd_ring_cap = 32)
    host, worker = shm_create_inmemory(spec; series_labels = ["Wave A", "Wave B"])
    try
        wb = _ExShm.ShmWorkbenchAppState(host; owns_host = false)
        wb_inp = InputState()
        wb_ui = UIContext(atlas, wb_inp)
        shm_push_log!(worker, "Worker attached (0 B/frame UI)")
        record_mp4!(joinpath(ASSET_DIR, "hero_showcase.mp4"), w, h, 96, (fb, list, fi) -> begin
            if fi <= 24
                _ExHMI.step_hmi!(hmi.bridge, hmi.ctrl, 0.04)
                _ExHMI.build_hmi_frame!(list, hmi, hmi_ui, wf, hf)
                clear!(fb, hmi_ui.theme.bg)
            elseif fi <= 48
                _ExPLife.step_plife!(plife.bridge, plife.ctrl, 0.025)
                _ExPLife.build_plife_frame!(list, plife, plife_ui, wf, hf)
                clear!(fb, plife_ui.theme.bg)
            elseif fi <= 72
                studio.workspace_mode = fi <= 60 ? Int32(1) : Int32(2)
                _ExStudio.build_studio_frame!(list, studio, studio_ui, wf, hf)
                clear!(fb, studio_ui.theme.bg)
            else
                t = Float64(fi - 72) * 0.15
                shm_worker_heartbeat!(worker, SHM_STATUS_READY)
                xs = shm_writer_xs(worker); y1 = shm_writer_ys(worker, 1); y2 = shm_writer_ys(worker, 2)
                for i in 1:64
                    xs[i] = Float64(i) * 0.1
                    y1[i] = sin(xs[i] + t)
                    y2[i] = cos(xs[i] - t * 0.7)
                end
                tex = shm_writer_texture(worker)
                for iy in 1:48, ix in 1:48
                    u = Float32(0.5 + 0.5 * sin(ix * 0.25 + t) * cos(iy * 0.25))
                    tex.pixels[(iy - 1) * 48 + ix] = colormap_sample(CMAP_VIRIDIS, u).argb
                end
                shm_writer_scalars(worker)[4] = 0.42
                shm_writer_scalars(worker)[5] = 60.0
                shm_writer_set_meta!(worker, t, Int64(fi), Int32(64), Int32(1))
                shm_publish!(worker)
                _ExShm.step_shm_workbench!(wb, wb_inp, 0.016f0, wf, hf)
                _ExShm.build_shm_workbench_frame!(list, wb, wb_ui, wf, hf)
                clear!(fb, wb_ui.theme.bg)
            end
            execute!(fb, list, atlas)
        end; fps = 24)
    finally
        shm_close!(worker)
        shm_close!(host)
    end
    return nothing
end

# ---------------------------------------------------------------------------
# 2. Getting Started (3-step tutorial + animation)
# ---------------------------------------------------------------------------

function gen_getting_started_assets!(atlas::SDFFontAtlas)::Nothing
    # Step 1: Counter
    ui1 = UIContext(atlas, InputState())
    render_ui_png!(joinpath(ASSET_DIR, "gs_step1_counter.png"), 640, 360, atlas, ui1, (u, _) -> begin
        begin_vstack!(u; gap = 10.0f0, padding = Edges(16.0f0), weight = 1.0f0)
        begin_panel!(u, "Step 1: Counter"; weight = 1.0f0)
        ui_metric!(u, "Count", 5.0f0; is_int = true)
        ui_button!(u, widget_id("gs1_inc"), "Increment"; min_w = 130.0f0)
        end_container!(u)
        end_container!(u)
    end)

    # Step 2: Live animated progress + slider
    ui2 = UIContext(atlas, InputState())
    render_ui_png!(joinpath(ASSET_DIR, "gs_step2_animated.png"), 640, 360, atlas, ui2, (u, _) -> begin
        begin_vstack!(u; gap = 10.0f0, padding = Edges(16.0f0), weight = 1.0f0)
        begin_panel!(u, "Step 2: Live Controls"; weight = 1.0f0)
        ui_metric!(u, "Count", 12.0f0; is_int = true)
        ui_slider!(u, widget_id("gs2_spd"), "Speed", 1.4f0, 0.1f0, 3.0f0; width = 260.0f0)
        ui_progress!(u, 0.72f0)
        ui_button!(u, widget_id("gs2_inc"), "Increment"; min_w = 130.0f0)
        end_container!(u)
        end_container!(u)
    end)

    # Step 3: Light theme toggle
    ui3 = UIContext(atlas, InputState(); theme = light_theme())
    render_ui_png!(joinpath(ASSET_DIR, "gs_step3_light.png"), 640, 360, atlas, ui3, (u, _) -> begin
        begin_vstack!(u; gap = 10.0f0, padding = Edges(16.0f0), weight = 1.0f0)
        begin_panel!(u, "Step 3: Theme Toggle (Light)"; weight = 1.0f0)
        ui_metric!(u, "Count", 12.0f0; is_int = true)
        ui_toggle!(u, widget_id("gs3_lt"), "Light Theme", true)
        ui_slider!(u, widget_id("gs3_spd"), "Speed", 1.4f0, 0.1f0, 3.0f0; width = 260.0f0)
        ui_progress!(u, 0.72f0)
        end_container!(u)
        end_container!(u)
    end)

    # Animated 72-frame video
    ui_anim = UIContext(atlas, InputState())
    vp = Rect(0.0f0, 0.0f0, 640.0f0, 360.0f0)
    record_mp4!(joinpath(ASSET_DIR, "getting_started_demo.mp4"), 640, 360, 72, (fb, list, fi) -> begin
        is_light = fi > 42
        set_theme!(ui_anim, is_light ? light_theme() : dark_theme())
        spd = 0.5f0 + 2.0f0 * (0.5f0 + 0.5f0 * sin(Float32(fi) * 0.12f0))
        prog = Float32((fi % 48) / 48.0)
        cnt = Int32(div(fi, 8))
        reset!(list)
        begin_frame!(ui_anim, vp, 0.016f0)
        begin_vstack!(ui_anim; gap = 10.0f0, padding = Edges(16.0f0), weight = 1.0f0)
        begin_panel!(ui_anim, is_light ? "Dashboard (Light Theme)" : "Dashboard (Dark Theme)"; weight = 1.0f0)
        ui_metric!(ui_anim, "Count", Float32(cnt); is_int = true)
        ui_toggle!(ui_anim, widget_id("gsa_lt"), "Light Theme", is_light)
        ui_slider!(ui_anim, widget_id("gsa_spd"), "Speed", spd, 0.1f0, 3.0f0; width = 260.0f0)
        ui_progress!(ui_anim, prog)
        ui_button!(ui_anim, widget_id("gsa_inc"), "Increment"; min_w = 130.0f0)
        end_container!(ui_anim)
        end_container!(ui_anim)
        end_frame!(ui_anim, list)
        clear!(fb, ui_anim.theme.bg)
        execute!(fb, list, atlas)
    end)
    return nothing
end

# ---------------------------------------------------------------------------
# 3. Guide: Layout & Widgets
# ---------------------------------------------------------------------------

function gen_layout_and_widgets_assets!(atlas::SDFFontAtlas)::Nothing
    # 3a. Containers: SplitPane + Form + Grid + 10k-row Virtualized ScrollArea
    ui_c = UIContext(atlas, InputState())
    render_ui_png!(joinpath(ASSET_DIR, "guide_containers.png"), 960, 540, atlas, ui_c, (u, _) -> begin
        begin_vstack!(u; gap = 8.0f0, padding = Edges(12.0f0), weight = 1.0f0)
        begin_split!(u, widget_id("gc_split"); vertical = false, default_ratio = 0.46f0, weight = 1.0f0)
            begin_panel!(u, "Form & 2-Column Grid"; weight = 1.0f0)
            begin_form!(u; label_width = 110.0f0)
                begin_form_row!(u, "Host")
                    ui_label!(u, "127.0.0.1:9449"; mono = true)
                end_form_row!(u)
                begin_form_row!(u, "Sampling")
                    ui_slider!(u, widget_id("gc_rate"), "", 60.0f0, 10.0f0, 120.0f0; width = 180.0f0)
                end_form_row!(u)
            end_form!(u)
            begin_grid!(u, 2; gap = 8.0f0)
                ui_button!(u, widget_id("gc_b1"), "Connect")
                ui_button!(u, widget_id("gc_b2"), "Calibrate")
                ui_button!(u, widget_id("gc_b3"), "Snapshot")
                ui_button!(u, widget_id("gc_b4"), "Reset")
            end_container!(u)
            end_container!(u)
        split_second!(u)
            begin_panel!(u, "Virtualized ScrollArea (10,000 Rows @ 0 B/frame)"; weight = 1.0f0)
            vis = scroll_visible_range(u, widget_id("gc_scroll"), 10_000, 24.0f0)
            begin_scroll!(u, widget_id("gc_scroll"); weight = 1.0f0)
                first(vis) > 1 && ui_spacer!(u; weight = 0.0f0, min_px = Float32(first(vis) - 1) * 24.0f0)
                for row in vis
                    push_id!(u, Int32(row))
                    ui_label!(u, "Row #" * string(row) * " — Telemetry Packet OK"; mono = true)
                    pop_id!(u)
                end
                last(vis) < 10_000 && ui_spacer!(u; weight = 0.0f0, min_px = Float32(10_000 - last(vis)) * 24.0f0)
            end_scroll!(u)
            end_container!(u)
        end_split!(u)
        end_container!(u)
    end)

    # 3b. Interactive Widget & Instrumentation Gallery
    ui_w = UIContext(atlas, InputState())
    tb = TextBuffer("Channel-04 Ready")
    sb = SpinBoxState(1.25e-6; scientific = true)
    gcfg = GaugeConfig(; min_val = 0.0, max_val = 100.0, warn_val = 70.0, fault_val = 88.0, units = "C", label = "Heater")
    render_ui_png!(joinpath(ASSET_DIR, "guide_widgets_gallery.png"), 960, 580, atlas, ui_w, (u, _) -> begin
        begin_vstack!(u; gap = 10.0f0, padding = Edges(14.0f0), weight = 1.0f0)
        ui_tab_bar!(u, widget_id("gw_tabs"), Int32(1), ["Controls", "Instrumentation", "Diagnostics"])
        begin_hstack!(u; gap = 12.0f0, weight = 1.0f0)
            begin_panel!(u, "Standard Controls"; weight = 0.5f0)
                ui_button!(u, widget_id("gw_btn"), "Primary Action")
                ui_checkbox!(u, widget_id("gw_chk"), "Enable Interlock", true)
                ui_toggle!(u, widget_id("gw_tog"), "Auto-Zero", true)
                ui_slider!(u, widget_id("gw_sld"), "Gain", 0.68f0, 0.0f0, 1.0f0; width = 260.0f0)
                ui_text_input!(u, widget_id("gw_txt"), tb; width = 260.0f0)
                ui_dropdown!(u, widget_id("gw_dd"), Int32(2), ["Linear", "Log10", "Normalized"]; width = 220.0f0)
                ui_segmented!(u, widget_id("gw_seg"), ["OFF", "IDLE", "RUN", "AUTO"], Int32(3))
            end_container!(u)
            begin_panel!(u, "Engineering Instrumentation"; weight = 0.5f0)
                ui_spinbox!(u, widget_id("gw_sb"), sb, 1.25e-6, 1e-9, 1e-3; step = 1e-7, units = "Torr", scientific = true, width = 240.0f0)
                begin_hstack!(u; gap = 12.0f0, align = ALIGN_CENTER)
                    ui_gauge!(u, widget_id("gw_g1"), 62.4, gcfg; width = 160.0f0, height = 130.0f0)
                    begin_vstack!(u; gap = 6.0f0)
                        ui_led!(u, "TURBO OK", STATUS_OK)
                        ui_led!(u, "FOREWARN", STATUS_WARN)
                        ui_led!(u, "OVERTEMP", STATUS_FAULT)
                        ui_led!(u, "INTERLOCK", STATUS_LOCKED)
                    end_container!(u)
                end_container!(u)
                begin_hstack!(u; gap = 8.0f0)
                    ui_icon_button!(u, widget_id("gw_i1"), ICON_PLAY, "Start")
                    ui_icon_button!(u, widget_id("gw_i2"), ICON_PAUSE, "Pause")
                    ui_icon_button!(u, widget_id("gw_i3"), ICON_STOP, "Stop")
                    ui_icon_button!(u, widget_id("gw_i4"), ICON_SAVE, "Save")
                end_container!(u)
            end_container!(u)
        end_container!(u)
        end_container!(u)
    end)

    # 3c. Dark vs Light Theme + push_style!
    function render_theme_card!(u::UIContext)
        begin_vstack!(u; gap = 10.0f0, padding = Edges(14.0f0), weight = 1.0f0)
        begin_panel!(u, "Theme & Scoped Style"; weight = 1.0f0)
        ui_label!(u, "Default theme tokens adapt automatically.")
        ui_slider!(u, widget_id("gt_s"), "Threshold", 0.55f0, 0.0f0, 1.0f0; width = 240.0f0)
        ui_progress!(u, 0.78f0)
        begin_hstack!(u; gap = 8.0f0)
            ui_button!(u, widget_id("gt_b1"), "Default Accent")
            push_style!(u; accent = u.theme.danger, accent_hover = u.theme.danger)
            ui_button!(u, widget_id("gt_b2"), "Danger Override")
            pop_style!(u)
        end_container!(u)
        end_container!(u)
        end_container!(u)
    end
    render_ui_png!(joinpath(ASSET_DIR, "guide_theme_dark.png"), 640, 360, atlas, UIContext(atlas, InputState(); theme = dark_theme()), (u, _) -> render_theme_card!(u))
    render_ui_png!(joinpath(ASSET_DIR, "guide_theme_light.png"), 640, 360, atlas, UIContext(atlas, InputState(); theme = light_theme()), (u, _) -> render_theme_card!(u))

    # 3d. Chrome + Modal + Toasts
    ui_m = UIContext(atlas, InputState())
    tq = ToastQueue(4)
    push_toast!(tq, "Calibration saved to settings.ini"; severity = TOAST_SUCCESS, duration_s = 5.0f0)
    render_ui_png!(joinpath(ASSET_DIR, "guide_chrome_modal.png"), 960, 540, atlas, ui_m, (u, _) -> begin
        begin_vstack!(u; gap = 0.0f0, weight = 1.0f0)
        begin_menu_bar!(u)
            begin_menu!(u, widget_id("gm_f"), "File") && end_menu!(u)
            begin_menu!(u, widget_id("gm_v"), "View") && end_menu!(u)
            begin_menu!(u, widget_id("gm_h"), "Help") && end_menu!(u)
        end_menu_bar!(u)
        begin_vstack!(u; gap = 8.0f0, padding = Edges(12.0f0), weight = 1.0f0)
            if begin_section!(u, widget_id("gm_sec1"), "Vacuum Chamber Parameters"; default_open = true)
                ui_label!(u, "Base Pressure: 1.4e-7 Torr"; mono = true)
                end_section!(u)
            end
            if begin_section!(u, widget_id("gm_sec2"), "Pump Interlocks"; default_open = true)
                ui_led!(u, "Roughing Pump Ready", STATUS_OK)
                end_section!(u)
            end
        end_container!(u)
        begin_status_bar!(u)
            ui_status_item!(u, "READY")
            ui_status_item!(u, "0 B/frame"; mono = true)
        end_status_bar!(u)
        end_container!(u)
        if begin_modal!(u, widget_id("gm_modal"), "Confirm Bakeout Cycle"; width = 420.0f0, height = 200.0f0)
        end
        ui_label!(u, "Start 150 C thermal bakeout for 4 hours?")
        begin_hstack!(u; gap = 8.0f0)
            ui_spacer!(u; weight = 1.0f0)
            ui_button!(u, widget_id("gm_cancel"), "Cancel"; min_w = 90.0f0)
            ui_button!(u, widget_id("gm_ok"), "Confirm"; min_w = 90.0f0)
        end_container!(u)
        end_modal!(u)
        ui_toasts!(u, tq)
    end)

    # 3e. Command Palette
    ui_p = UIContext(atlas, InputState())
    cp_st = CommandPaletteState()
    open_command_palette!(cp_st)
    cmds = CommandItem[
        CommandItem(Int32(1), "Toggle Dark / Light Theme", "View", "Ctrl+T"),
        CommandItem(Int32(2), "Open Engineer Dev Mode", "Dev", "F12"),
        CommandItem(Int32(3), "Export Plot CSV", "File", "Ctrl+E"),
        CommandItem(Int32(4), "Reset Dock Layout", "Window", "Ctrl+Shift+R"),
    ]
    render_ui_png!(joinpath(ASSET_DIR, "guide_command_palette.png"), 960, 540, atlas, ui_p, (u, _) -> begin
        begin_vstack!(u; padding = Edges(16.0f0), weight = 1.0f0)
        begin_panel!(u, "Workspace"; weight = 1.0f0)
        ui_label!(u, "Press Ctrl+K to open the fuzzy Command Palette.")
        end_container!(u)
        end_container!(u)
        ui_command_palette!(u, widget_id("gcp_pal"), cp_st, cmds; width = 480.0f0, height = 300.0f0)
    end)

    # 3f. Custom 2D Canvas (ui_canvas! + begin_canvas!/end_canvas!)
    ui_cv = UIContext(atlas, InputState())
    fb_cv = Framebuffer(760, 420)
    list_cv = DrawList(4096)
    vp_cv = Rect(0.0f0, 0.0f0, 760.0f0, 420.0f0)
    for _ in 1:2
        reset!(list_cv)
        begin_frame!(ui_cv, vp_cv, 0.016f0)
        begin_vstack!(ui_cv; padding = Edges(14.0f0), gap = 8.0f0, weight = 1.0f0)
        begin_panel!(ui_cv, "Custom 2D Canvas (begin_canvas! / end_canvas!)"; weight = 1.0f0)
        ui_canvas!(ui_cv, widget_id("gcv_id"); width = 680.0f0, height = 300.0f0, weight = 1.0f0)
        end_container!(ui_cv)
        end_container!(ui_cv)
        end_base!(ui_cv, list_cv)
        r, _ = begin_canvas!(ui_cv, list_cv, widget_id("gcv_id"))
        if r.w > 0.0f0
            draw!(list_cv, Rect(r.x, r.y, r.w, r.h), Fill(rgba(15, 23, 42)))
            draw!(list_cv, RoundedRect(r.x + 24.0f0, r.y + 24.0f0, 180.0f0, 110.0f0, 12.0f0), Fill(rgba(30, 58, 138)))
            draw!(list_cv, RoundedRect(r.x + 24.0f0, r.y + 24.0f0, 180.0f0, 110.0f0, 12.0f0), Stroke(rgba(96, 165, 250), 2.0f0))
            draw!(list_cv, Circle(r.x + 340.0f0, r.y + 150.0f0, 68.0f0), Fill(rgba(16, 185, 129, 180)))
            draw!(list_cv, Circle(r.x + 340.0f0, r.y + 150.0f0, 68.0f0), Stroke(rgba(52, 211, 153), 2.5f0))
            draw!(list_cv, Triangle(Vec2(r.x + 520.0f0, r.y + 230.0f0), Vec2(r.x + 600.0f0, r.y + 60.0f0), Vec2(r.x + 680.0f0, r.y + 230.0f0)), Fill(rgba(245, 158, 11, 200)))
            draw!(list_cv, Crosshair(Vec2(r.x + 340.0f0, r.y + 150.0f0), 28.0f0, 8.0f0), Stroke(rgba(248, 250, 252), 2.0f0))
            end_canvas!(ui_cv, list_cv)
        end
        end_overlays!(ui_cv, list_cv)
        clear!(fb_cv, ui_cv.theme.bg)
        execute!(fb_cv, list_cv, atlas)
    end
    save_png_compressed!(joinpath(ASSET_DIR, "guide_canvas_2d.png"), fb_cv)
    return nothing
end

# ---------------------------------------------------------------------------
# 4. Guide: Plots, Heatmaps & Data UI
# ---------------------------------------------------------------------------

function gen_plots_and_data_assets!(atlas::SDFFontAtlas)::Nothing
    # 4a. Plot v3: Dual-Y + Linked Cursors
    xs = collect(0.0:0.1:20.0)
    y1 = [sin(x) * exp(-0.05 * x) + 1.2 for x in xs]
    y2 = [25.0 + 40.0 * (1.0 - exp(-0.15 * x)) for x in xs]
    s1 = PlotSeriesView(xs, y1, rgba(56, 189, 248); label = "Signal (V)", y_axis = 0x00, stroke_w = 2.5f0)
    s2 = PlotSeriesView(xs, y2, rgba(245, 158, 11); label = "Temp (C)", y_axis = 0x01, stroke_w = 2.5f0)
    cfg = PlotConfig(; x_label = "Time (s)", y_label = "Amplitude (V)", y2_label = "Temp (C)",
                     markers = [PlotMarker(0x01, 1.5; color = rgba(239, 68, 68), label = "Limit")])
    ps = PlotState()
    lg = PlotLinkGroup(; cursors_enabled = true, c1_x = 4.2, c2_x = 12.6)
    series_v3 = [s1, s2]
    ui_pl = UIContext(atlas, InputState())
    render_ui_png!(joinpath(ASSET_DIR, "guide_plot_v3.png"), 960, 540, atlas, ui_pl, (u, _) -> begin
        begin_panel!(u, "Plot v3: Dual-Y & Linked C1/C2 Cursors"; padding = Edges(14.0f0), gap = 8.0f0, weight = 1.0f0)
        ui_plot!(u, widget_id("gp_v3"), ps, series_v3, cfg; weight = 1.0f0, link = lg)
        end_container!(u)
    end; check_zero_alloc = true)

    # 4b. Streaming StripBuffer MP4
    sb1 = StripBuffer(256)
    sb2 = StripBuffer(256)
    ps_s = PlotState()
    cfg_s = PlotConfig(; x_label = "Sample Time (s)", y_label = "Channel Value")
    ui_s = UIContext(atlas, InputState())
    vp_s = Rect(0.0f0, 0.0f0, 840.0f0, 420.0f0)
    for k in 1:80
        t = Float64(k) * 0.08
        strip_push!(sb1, t, sin(t * 2.0) + 0.25 * cos(t * 5.0))
        strip_push!(sb2, t, 0.7 * cos(t * 1.5))
    end
    record_mp4!(joinpath(ASSET_DIR, "streaming_strip_plot.mp4"), 840, 420, 72, (fb, list, fi) -> begin
        t = Float64(80 + fi) * 0.08
        strip_push!(sb1, t, sin(t * 2.0) + 0.25 * cos(t * 5.0))
        strip_push!(sb2, t, 0.7 * cos(t * 1.5))
        v1 = strip_view(sb1, rgba(56, 189, 248); label = "Sensor A")
        v2 = strip_view(sb2, rgba(52, 211, 153); label = "Sensor B")
        reset!(list)
        begin_frame!(ui_s, vp_s, 0.016f0)
        begin_panel!(ui_s, "Live Streaming StripBuffer (0 B/frame)"; padding = Edges(12.0f0), weight = 1.0f0)
        ui_plot!(ui_s, widget_id("gp_strip"), ps_s, [v1, v2], cfg_s; weight = 1.0f0)
        end_container!(ui_s)
        end_frame!(ui_s, list)
        clear!(fb, ui_s.theme.bg)
        execute!(fb, list, atlas)
    end)

    # 4c. Heatmaps (4 Colormaps side by side)
    mat = [sin(x * 0.18) * cos(y * 0.18) + 0.3 * sin((x + y) * 0.12) for y in 1:48, x in 1:48]
    hs1 = HeatmapState(48, 48; cmap = CMAP_VIRIDIS);   update_heatmap!(hs1, mat)
    hs2 = HeatmapState(48, 48; cmap = CMAP_INFERNO);   update_heatmap!(hs2, mat)
    hs3 = HeatmapState(48, 48; cmap = CMAP_PLASMA);    update_heatmap!(hs3, mat)
    hs4 = HeatmapState(48, 48; cmap = CMAP_GRAYSCALE); update_heatmap!(hs4, mat)
    ui_hm = UIContext(atlas, InputState())
    render_ui_png!(joinpath(ASSET_DIR, "guide_heatmaps.png"), 960, 460, atlas, ui_hm, (u, _) -> begin
        begin_vstack!(u; padding = Edges(14.0f0), gap = 8.0f0, weight = 1.0f0)
        ui_label!(u, "Perceptual Colormap Presets (ui_heatmap!)"; bold = true)
        begin_grid!(u, 2; gap = 12.0f0, weight = 1.0f0)
            ui_heatmap!(u, widget_id("hm_v"), hs1, mat; title = "CMAP_VIRIDIS", height = 180.0f0)
            ui_heatmap!(u, widget_id("hm_i"), hs2, mat; title = "CMAP_INFERNO", height = 180.0f0)
            ui_heatmap!(u, widget_id("hm_p"), hs3, mat; title = "CMAP_PLASMA", height = 180.0f0)
            ui_heatmap!(u, widget_id("hm_g"), hs4, mat; title = "CMAP_GRAYSCALE", height = 180.0f0)
        end_container!(u)
        end_container!(u)
    end)

    # 4d. Data & Desktop Widgets (Table, Tree, ColorPicker, CodeEditor)
    cols = [TableColumn("Mass"; width = 80.0f0, mono = true), TableColumn("Species"; weight = 1.0f0), TableColumn("Torr"; width = 110.0f0, mono = true)]
    trows = [["2", "H2", "1.2e-8"], ["18", "H2O", "4.5e-7"], ["28", "N2", "8.1e-8"], ["32", "O2", "2.1e-8"], ["40", "Ar", "9.3e-9"]]
    tst = TableState(; sort_col = Int32(2))
    cpick = ColorPickerState(rgba(56, 189, 248))
    cbuf = CodeBuffer("function step!(st, dt)\n    st.x += st.vx * dt\n    return nothing\nend\n")
    ui_dw = UIContext(atlas, InputState())
    render_ui_png!(joinpath(ASSET_DIR, "guide_data_widgets.png"), 960, 560, atlas, ui_dw, (u, _) -> begin
        begin_hstack!(u; gap = 12.0f0, padding = Edges(12.0f0), weight = 1.0f0)
            begin_vstack!(u; gap = 10.0f0, weight = 0.5f0)
                begin_panel!(u, "Sortable Table"; weight = 0.55f0)
                vis = begin_table!(u, widget_id("gd_tbl"), tst, cols, length(trows); weight = 1.0f0)
                for ri in vis
                    table_row!(u, widget_id("gd_tbl"), tst, ri, trows[ri], cols)
                end
                end_table!(u, length(trows), vis)
                end_container!(u)
                begin_panel!(u, "Hierarchical Tree"; weight = 0.45f0)
                open_r, _ = begin_tree_node!(u, widget_id("gd_t1"), "src"; default_open = true)
                if open_r
                    ui_tree_leaf!(u, widget_id("gd_t2"), "types.jl"; selected = true)
                    ui_tree_leaf!(u, widget_id("gd_t3"), "layout_engine.jl")
                    end_tree_node!(u)
                end
                open_e, _ = begin_tree_node!(u, widget_id("gd_t4"), "examples"; default_open = false)
                open_e && end_tree_node!(u)
                end_container!(u)
            end_container!(u)
            begin_vstack!(u; gap = 10.0f0, weight = 0.5f0)
                begin_panel!(u, "Syntax-Tinted CodeEditor"; weight = 0.55f0)
                ui_code_editor!(u, widget_id("gd_ed"), cbuf; syntax = SYNTAX_JULIA, weight = 1.0f0)
                end_container!(u)
                begin_panel!(u, "HSV ColorPicker"; weight = 0.45f0)
                ui_color_picker!(u, widget_id("gd_cp"), cpick; width = 260.0f0, height = 150.0f0)
                end_container!(u)
            end_container!(u)
        end_container!(u)
    end)

    # 4e. File Dialog
    ui_fd = UIContext(atlas, InputState())
    fds = FileDialogState()
    open_file_dialog!(fds; mode = FILE_DIALOG_OPEN, title = "Open RGA Scan", start_dir = "/data/scans", filter_ext = ".csv")
    file_dialog_set_entries!(fds, [
        FileEntry("archive", true, 0),
        FileEntry("baseline_scan.csv", false, 48_120),
        FileEntry("leak_check_04.csv", false, 92_400),
        FileEntry("notes.txt", false, 1_240),
    ])
    render_ui_png!(joinpath(ASSET_DIR, "guide_file_dialog.png"), 760, 480, atlas, ui_fd, (u, _) -> begin
        begin_vstack!(u; padding = Edges(12.0f0), weight = 1.0f0)
        ui_label!(u, "Main Application Window")
        end_container!(u)
        ui_file_dialog!(u, widget_id("gfd_dlg"), fds; width = 560.0f0, height = 380.0f0)
    end)
    return nothing
end

# ---------------------------------------------------------------------------
# 5. Guide: Docking & Multi-Window
# ---------------------------------------------------------------------------

function gen_docking_assets!(atlas::SDFFontAtlas)::Nothing
    ds = DockSpace()
    id_tree = widget_id("dk_tree")
    id_ed = widget_id("dk_editor")
    id_plot = widget_id("dk_plot")
    id_log = widget_id("dk_log")
    p_tree = dock_add_pane!(ds, id_tree, "Explorer"; zone = DOCK_LEFT, ratio = 0.25f0)
    p_ed   = dock_add_pane!(ds, id_ed, "Editor"; zone = DOCK_RIGHT, target_node = ds.panes[p_tree].node_idx, ratio = 0.28f0)
    ed_node = ds.panes[p_ed].node_idx
    dock_add_pane!(ds, id_plot, "Telemetry"; zone = DOCK_CENTER, target_node = ed_node)
    dock_add_pane!(ds, id_log, "Console"; zone = DOCK_BOTTOM, target_node = ed_node, ratio = 0.70f0)

    lb = LogBuffer(16)
    push_log_line!(lb, "[INFO] DockSpace initialized (4 panes)")
    push_log_line!(lb, "[INFO] Layout persisted via save_dock_layout!")

    ui_dk = UIContext(atlas, InputState())
    function draw_dock(u::UIContext, active_tab::Int32)
        ds.nodes[ds.panes[2].node_idx] = Strata._with_dock_node(ds.nodes[ds.panes[2].node_idx]; active_tab = active_tab)
        begin_vstack!(u; padding = Edges(8.0f0), weight = 1.0f0)
        begin_dock_space!(u, widget_id("gdk_root"), ds; weight = 1.0f0)
            if begin_dock_pane!(u, ds, id_tree)
                ui_label!(u, "Project Files"; bold = true)
                ui_tree_leaf!(u, widget_id("dkt1"), "main.jl"; selected = true)
                ui_tree_leaf!(u, widget_id("dkt2"), "ui.sgui")
                end_dock_pane!(u)
            end
            if begin_dock_pane!(u, ds, id_ed)
                ui_label!(u, "Editor Pane — main.jl"; bold = true)
                ui_label!(u, "run_app!(state, render_fn!; config = cfg)"; mono = true)
                end_dock_pane!(u)
            end
            if begin_dock_pane!(u, ds, id_plot)
                ui_label!(u, "Telemetry Pane"; bold = true)
                ui_progress!(u, 0.82f0)
                end_dock_pane!(u)
            end
            if begin_dock_pane!(u, ds, id_log)
                ui_text_area!(u, widget_id("dkl_ta"), lb; weight = 1.0f0)
                end_dock_pane!(u)
            end
        end_dock_space!(u)
        end_container!(u)
    end

    render_ui_png!(joinpath(ASSET_DIR, "guide_dockspace.png"), 960, 540, atlas, ui_dk, (u, _) -> draw_dock(u, Int32(1)))

    vp_dk = Rect(0.0f0, 0.0f0, 960.0f0, 540.0f0)
    record_mp4!(joinpath(ASSET_DIR, "dockspace_tabs_split.mp4"), 960, 540, 72, (fb, list, fi) -> begin
        tab = fi <= 36 ? Int32(1) : Int32(2)
        ratio = 0.22f0 + 0.12f0 * sin(Float32(fi) * 0.09f0)
        ds.nodes[1] = Strata._with_dock_node(ds.nodes[1]; ratio = ratio)
        reset!(list)
        begin_frame!(ui_dk, vp_dk, 0.016f0)
        draw_dock(ui_dk, tab)
        end_frame!(ui_dk, list)
        clear!(fb, ui_dk.theme.bg)
        execute!(fb, list, atlas)
    end)
    return nothing
end

# ---------------------------------------------------------------------------
# 6. Guide: AOT & ShmBridge
# ---------------------------------------------------------------------------

function gen_shm_assets!(atlas::SDFFontAtlas)::Nothing
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 64, tex_w = 48, tex_h = 48, log_cap_bytes = 2048, cmd_ring_cap = 32)
    host, worker = shm_create_inmemory(spec; series_labels = ["Wave 1", "Wave 2"])
    try
        wb = _ExShm.ShmWorkbenchAppState(host; owns_host = false)
        wb_inp = InputState()
        wb_ui = UIContext(atlas, wb_inp)
        shm_push_log!(worker, "Worker attached (pid=12345, grid=48x48)")

        function step_and_pub!(t::Float64, step_i::Int64)
            shm_worker_heartbeat!(worker, SHM_STATUS_READY)
            xs = shm_writer_xs(worker); y1 = shm_writer_ys(worker, 1); y2 = shm_writer_ys(worker, 2)
            for i in 1:64
                xs[i] = Float64(i) * 0.1
                y1[i] = sin(xs[i] + t)
                y2[i] = cos(xs[i] - t * 0.6)
            end
            tex = shm_writer_texture(worker)
            for iy in 1:48, ix in 1:48
                u = Float32(0.5 + 0.5 * sin(ix * 0.25 + t) * cos(iy * 0.25))
                tex.pixels[(iy - 1) * 48 + ix] = colormap_sample(CMAP_VIRIDIS, u).argb
            end
            shm_writer_scalars(worker)[4] = 0.42
            shm_writer_scalars(worker)[5] = 60.0
            shm_writer_scalars(worker)[7] = 192.4
            shm_writer_set_meta!(worker, t, step_i, Int32(64), Int32(1))
            shm_publish!(worker)
        end

        step_and_pub!(2.5, Int64(42))
        fb = Framebuffer(1040, 650)
        list = DrawList(32768)
        for _ in 1:2
            _ExShm.step_shm_workbench!(wb, wb_inp, 0.016f0, 1040.0f0, 650.0f0)
            _ExShm.build_shm_workbench_frame!(list, wb, wb_ui, 1040.0f0, 650.0f0)
        end
        clear!(fb, wb_ui.theme.bg)
        execute!(fb, list, atlas)
        save_png_compressed!(joinpath(ASSET_DIR, "guide_shm_workbench.png"), fb)
        save_png_compressed!(joinpath(ASSET_DIR, "app_shm_lab.png"), fb)

        record_mp4!(joinpath(ASSET_DIR, "shm_workbench_live.mp4"), 960, 600, 72, (fbv, listv, fi) -> begin
            step_and_pub!(2.5 + Float64(fi) * 0.12, Int64(42 + fi))
            _ExShm.step_shm_workbench!(wb, wb_inp, 0.016f0, 960.0f0, 600.0f0)
            _ExShm.build_shm_workbench_frame!(listv, wb, wb_ui, 960.0f0, 600.0f0)
            clear!(fbv, wb_ui.theme.bg)
            execute!(fbv, listv, atlas)
        end)
    finally
        shm_close!(worker)
        shm_close!(host)
    end
    return nothing
end

# ---------------------------------------------------------------------------
# 7. Guide: Engineer Dev Mode, DesignScene & Studio
# ---------------------------------------------------------------------------

function gen_dev_and_studio_assets!(atlas::SDFFontAtlas)::Nothing
    w, h = 1040, 650
    wf, hf = Float32(w), Float32(h)

    # 7a. Engineer Dev Mode Overlay + HUD
    dev_app = _ExStudio.StudioInspectorAppState()
    dev_inp = InputState()
    dev_ui = UIContext(atlas, dev_inp)
    hud_ui = UIContext(atlas, dev_inp)
    dev_enable!(dev_ui, true)
    fb = Framebuffer(w, h)
    list = DrawList(32768)
    for _ in 1:2
        _ExStudio.build_studio_frame!(list, dev_app, dev_ui, wf, hf)
        _ = dev_knob!(dev_ui, "Gain", 1.25f0; min_v = 0.0f0, max_v = 5.0f0)
        _ = dev_knob!(dev_ui, "Snap Grid", true)
        if dev_ui.dev.selected_key == UInt64(0)
            for idx in 2:Int(dev_ui.layout.count)
                nd = dev_ui.layout.nodes[idx]
                if nd.id.raw != UInt64(0) && nd.rect.w > 40.0f0 && nd.rect.h > 20.0f0 && nd.rect.x < 720.0f0
                    dev_ui.dev.selected_key = dev_ui.dev.node_keys[idx]
                    dev_ui.dev.selected_node_idx = Int32(idx)
                    break
                end
            end
        end
        emit_dev_overlay!(list, dev_ui)
        emit_dev_hud!(list, dev_ui, hud_ui)
    end
    clear!(fb, dev_ui.theme.bg)
    execute!(fb, list, atlas)
    save_png_compressed!(joinpath(ASSET_DIR, "guide_dev_overlay.png"), fb)

    # 7b. DesignScene Edit vs Play
    dsc = DesignScene("demo_panel"; grid_px = 16.0f0)
    p_id = design_add_node!(dsc, Int32(1), DW_PANEL, "ctrl_panel", "Vacuum Controls"; weight = 0.45f0)
    design_add_node!(dsc, p_id, DW_SLIDER, "setpoint", "Setpoint"; min_val = 0.0f0, max_val = 100.0f0, default_val = 42.0f0, w = 240.0f0)
    design_add_node!(dsc, p_id, DW_CHECKBOX, "interlock", "Interlock Armed"; default_val = 1.0f0)
    design_add_node!(dsc, p_id, DW_BUTTON, "ignite", "Start Pump"; w = 160.0f0, h = 34.0f0)
    fc_id = design_add_node!(dsc, Int32(1), DW_FREE_CANVAS, "pid_cvs", "P&ID Canvas"; w = 500.0f0, h = 260.0f0, weight = 0.55f0)
    g_id = design_add_node!(dsc, fc_id, DW_GAUGE, "ch_gauge", "Chamber"; place = PLACE_FREE, rel_x = 32.0f0, rel_y = 24.0f0, w = 180.0f0, h = 140.0f0)
    design_add_node!(dsc, fc_id, DW_LED, "pump_led", "Pump Ready"; place = PLACE_FREE, rel_x = 240.0f0, rel_y = 32.0f0, w = 160.0f0, h = 28.0f0)
    dsc.selected_id = g_id

    dui = UIContext(atlas, InputState())
    render_ui_png!(joinpath(ASSET_DIR, "guide_designer_edit.png"), 960, 560, atlas, dui, (u, l) -> begin
        dsc.play_mode = false
        begin_vstack!(u; padding = Edges(12.0f0), gap = 8.0f0, weight = 1.0f0)
        ui_design_canvas!(u, l, widget_id("gd_edit"), dsc; width = 936.0f0, height = 536.0f0, weight = 1.0f0)
        end_container!(u)
    end)
    render_ui_png!(joinpath(ASSET_DIR, "guide_designer_play.png"), 960, 560, atlas, dui, (u, l) -> begin
        dsc.play_mode = true
        begin_vstack!(u; padding = Edges(12.0f0), gap = 8.0f0, weight = 1.0f0)
        ui_design_canvas!(u, l, widget_id("gd_play"), dsc; width = 936.0f0, height = 536.0f0, weight = 1.0f0)
        end_container!(u)
    end)

    # 7c. Studio Live Attach Workspace + Studio IDE screenshot
    st = _ExStudio.StudioInspectorAppState()
    st_ui = UIContext(atlas, InputState())
    fb_st = Framebuffer(w, h)
    for _ in 1:2
        _ExStudio.build_studio_frame!(list, st, st_ui, wf, hf)
    end
    clear!(fb_st, st_ui.theme.bg)
    execute!(fb_st, list, atlas)
    save_png_compressed!(joinpath(ASSET_DIR, "app_studio.png"), fb_st)

    st.workspace_mode = Int32(3)
    st.dev_client.authenticated = true
    st.dev_client.ack_count = Int32(4)
    st.dev_client.tree = RemoteTreeNode[
        RemoteTreeNode(UInt64(1), NODE_VSTACK, 0x00, UInt16(0), UInt32(1), Rect(0.0f0, 0.0f0, 1280.0f0, 800.0f0)),
        RemoteTreeNode(UInt64(2), NODE_PANEL, 0x00, UInt16(1), UInt32(2), Rect(8.0f0, 36.0f0, 320.0f0, 720.0f0)),
        RemoteTreeNode(UInt64(3), Strata.NODE_GAUGE, 0x00, UInt16(1), UInt32(3), Rect(340.0f0, 210.0f0, 280.0f0, 114.0f0)),
        RemoteTreeNode(UInt64(4), NODE_PLOT, 0x00, UInt16(1), UInt32(4), Rect(340.0f0, 330.0f0, 920.0f0, 240.0f0)),
    ]
    st.dev_client.tree_count = Int32(4)
    st.dev_client.selected_key = UInt64(4)
    st.dev_client.knobs = RemoteKnobInfo[
        RemoteKnobInfo(UInt64(11), KNOB_F32, false, 1.5, 0.1, 5.0, Int32(0), Int32(0), Int32(0), "Sim Speed"),
        RemoteKnobInfo(UInt64(12), KNOB_F32, false, 1.2, 0.2, 3.0, Int32(0), Int32(0), Int32(0), "Heater Gain"),
        RemoteKnobInfo(UInt64(13), KNOB_BOOL, true, 0.0, 0.0, 1.0, Int32(0), Int32(0), Int32(0), "Grid Overlay"),
    ]
    st.dev_client.knob_count = Int32(3)
    for _ in 1:2
        _ExStudio.build_studio_frame!(list, st, st_ui, wf, hf)
    end
    clear!(fb_st, st_ui.theme.bg)
    execute!(fb_st, list, atlas)
    save_png_compressed!(joinpath(ASSET_DIR, "guide_studio_attach.png"), fb_st)
    return nothing
end

# ---------------------------------------------------------------------------
# 8. Bundled Examples Gallery (Remaining 6 Apps + 3 Live Videos)
# ---------------------------------------------------------------------------

function gen_examples_gallery_assets!(atlas::SDFFontAtlas)::Nothing
    w, h = 1040, 650
    wf, hf = Float32(w), Float32(h)
    fb = Framebuffer(w, h)
    list = DrawList(32768)

    # Demo (Scene 4) + live video
    dst = Strata.DemoState(w, h; scene = 4, stress_count = 300)
    dinp = InputState()
    dui = UIContext(atlas, dinp)
    for _ in 1:2
        Strata.step_demo!(dst, dinp, 0.016f0, wf, hf)
        Strata.render_demo!(fb, list, dst, dinp, dui)
    end
    save_png_compressed!(joinpath(ASSET_DIR, "app_demo.png"), fb)

    dst_v = Strata.DemoState(800, 500; scene = 2, stress_count = 400)
    dui_v = UIContext(atlas, dinp)
    record_mp4!(joinpath(ASSET_DIR, "app_demo_live.mp4"), 800, 500, 72, (fbv, listv, fi) -> begin
        dst_v.scene = fi <= 36 ? Int32(2) : Int32(4)
        Strata.step_demo!(dst_v, dinp, 0.016f0, 800.0f0, 500.0f0)
        Strata.render_demo!(fbv, listv, dst_v, dinp, dui_v)
    end)

    # RGA
    rga = _ExRGA.RGAAppState()
    rga_ui = UIContext(atlas, InputState())
    for _ in 1:2
        _ExRGA.build_rga_frame!(list, rga, rga_ui, wf, hf)
    end
    clear!(fb, rga_ui.theme.bg)
    execute!(fb, list, atlas)
    save_png_compressed!(joinpath(ASSET_DIR, "app_rga.png"), fb)

    # Vacuum Monitor
    vac = _ExVacuum.VacuumAppState()
    vac_ui = UIContext(atlas, InputState())
    for _ in 1:2
        _ExVacuum.step_vacuum_sample!(vac.bridge, vac.ctrl, 0.05)
        _ExVacuum.step_vacuum_interactive!(vac, 0.016f0)
        _ExVacuum.build_vacuum_frame!(list, vac, vac_ui, wf, hf)
    end
    clear!(fb, vac_ui.theme.bg)
    execute!(fb, list, atlas)
    save_png_compressed!(joinpath(ASSET_DIR, "app_vacuum.png"), fb)

    # Vacuum Tools
    vt = _ExVTools.VToolsAppState()
    vt_ui = UIContext(atlas, InputState())
    for _ in 1:2
        _ExVTools.build_vtools_frame!(list, vt, vt_ui, wf, hf)
    end
    clear!(fb, vt_ui.theme.bg)
    execute!(fb, list, atlas)
    save_png_compressed!(joinpath(ASSET_DIR, "app_vtools.png"), fb)

    # ParticleLife 2D + live video
    pl = _ExPLife.PLifeAppState()
    pl_ui = UIContext(atlas, InputState())
    for _ in 1:3
        _ExPLife.step_plife!(pl.bridge, pl.ctrl, 0.025)
        _ExPLife.build_plife_frame!(list, pl, pl_ui, wf, hf)
    end
    clear!(fb, pl_ui.theme.bg)
    execute!(fb, list, atlas)
    save_png_compressed!(joinpath(ASSET_DIR, "app_plife.png"), fb)

    record_mp4!(joinpath(ASSET_DIR, "app_plife_live.mp4"), 800, 500, 72, (fbv, listv, fi) -> begin
        _ExPLife.step_plife!(pl.bridge, pl.ctrl, 0.025)
        _ExPLife.build_plife_frame!(listv, pl, pl_ui, 800.0f0, 500.0f0)
        clear!(fbv, pl_ui.theme.bg)
        execute!(fbv, listv, atlas)
    end)

    # Process HMI + live video
    hmi = _ExHMI.ProcessHMIAppState()
    hmi_ui = UIContext(atlas, InputState())
    for _ in 1:3
        _ExHMI.step_hmi!(hmi.bridge, hmi.ctrl, 0.05)
        _ExHMI.build_hmi_frame!(list, hmi, hmi_ui, wf, hf)
    end
    clear!(fb, hmi_ui.theme.bg)
    execute!(fb, list, atlas)
    save_png_compressed!(joinpath(ASSET_DIR, "app_hmi.png"), fb)

    record_mp4!(joinpath(ASSET_DIR, "app_hmi_live.mp4"), 800, 500, 72, (fbv, listv, fi) -> begin
        _ExHMI.step_hmi!(hmi.bridge, hmi.ctrl, 0.05)
        _ExHMI.build_hmi_frame!(listv, hmi, hmi_ui, 800.0f0, 500.0f0)
        clear!(fbv, hmi_ui.theme.bg)
        execute!(fbv, listv, atlas)
    end)

    # Interactive Widget Gallery
    gal = _ExGallery.GalleryAppState()
    gal_ui = UIContext(atlas, InputState())
    gal_m = AppMetrics()
    for _ in 1:2
        _ExGallery.build_gallery_frame!(list, gal, gal_ui, wf, hf, gal_m)
    end
    clear!(fb, gal_ui.theme.bg)
    execute!(fb, list, atlas)
    save_png_compressed!(joinpath(ASSET_DIR, "app_gallery.png"), fb)

    return nothing
end

function main()::Cint
    mkpath(ASSET_DIR)
    atlas = Strata._load_app_atlas()
    println("Generating Strata User Manual assets into: ", ASSET_DIR)
    gen_index_assets!(atlas)
    gen_getting_started_assets!(atlas)
    gen_layout_and_widgets_assets!(atlas)
    gen_plots_and_data_assets!(atlas)
    gen_docking_assets!(atlas)
    gen_shm_assets!(atlas)
    gen_dev_and_studio_assets!(atlas)
    gen_examples_gallery_assets!(atlas)
    println("All User Manual assets generated and verified successfully.")
    return Cint(0)
end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(Int(main()))
end
