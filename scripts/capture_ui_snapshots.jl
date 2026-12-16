# Zero-Dependency Headless Visual UI Snapshot Harness (M10-S0).
# Renders full-size CPU & OpenGL 3.3 Core PNG snapshots into build/ui_snapshots/.

using Strata
using Strata.Dev

include(joinpath(@__DIR__, "..", "examples", "studio_inspector", "studio_app.jl"))
include(joinpath(@__DIR__, "..", "examples", "process_hmi", "hmi_app.jl"))
include(joinpath(@__DIR__, "..", "examples", "shm_workbench", "workbench_app.jl"))

const SNAP_DIR = joinpath(@__DIR__, "..", "build", "ui_snapshots")

function capture_cpu_png(path::String, w::Int, h::Int, atlas::SDFFontAtlas, build_fn::F)::Bool where {F}
    fb = Framebuffer(w, h)
    list = DrawList(32768)
    bg = build_fn(list)
    clear!(fb, bg)
    execute!(fb, list, atlas)
    ok = export_png(path, fb)
    return ok && isfile(path) && filesize(path) > 1000
end

function capture_gl_png(path::String, w::Int, h::Int, atlas::SDFFontAtlas, build_fn::F)::Bool where {F}
    gl = gl_create_backend("Strata Visual Check", w, h, atlas; vsync = false, hidden = true)
    list = DrawList(32768)
    pix = Vector{UInt32}(undef, w * h)
    ok = false
    try
        bg = build_fn(list)
        execute!(gl, list, bg)
        gl_read_framebuffer!(gl, pix)
        ok = export_png(path, pix, Int(gl.width), Int(gl.height))
    finally
        gl_destroy!(gl)
    end
    return ok && isfile(path) && filesize(path) > 1000
end

function _verify_snap(name::String, w::Int, h::Int, ok::Bool)::Nothing
    p = joinpath(SNAP_DIR, name)
    ok || error("Failed to capture valid PNG snapshot: $p")
    println("captured ", name, " (", w, "x", h, ", ", filesize(p), " B)")
    return nothing
end

function main()::Cint
    cpu_only = "--cpu-only" in ARGS
    mkpath(SNAP_DIR)
    atlas = Strata._load_app_atlas()
    w, h = 1280, 800
    wf, hf = Float32(w), Float32(h)

    # 1. Strata Studio (Dark CPU + GL, Light CPU)
    st_app = StudioInspectorAppState()
    st_ui = UIContext(atlas, InputState())
    _verify_snap("studio_dark_cpu.png", w, h, capture_cpu_png(joinpath(SNAP_DIR, "studio_dark_cpu.png"), w, h, atlas, list -> begin
        build_studio_frame!(list, st_app, st_ui, wf, hf)
        st_ui.theme.bg
    end))
    if !cpu_only
        _verify_snap("studio_dark_gl.png", w, h, capture_gl_png(joinpath(SNAP_DIR, "studio_dark_gl.png"), w, h, atlas, list -> begin
            build_studio_frame!(list, st_app, st_ui, wf, hf)
            st_ui.theme.bg
        end))
    end
    st_app.light_mode = true
    _verify_snap("studio_light_cpu.png", w, h, capture_cpu_png(joinpath(SNAP_DIR, "studio_light_cpu.png"), w, h, atlas, list -> begin
        build_studio_frame!(list, st_app, st_ui, wf, hf)
        st_ui.theme.bg
    end))
    st_app.light_mode = false

    # 2. Process HMI (Dark CPU)
    hmi = ProcessHMIAppState()
    step_hmi!(hmi.bridge, hmi.ctrl, 0.05)
    hmi_ui = UIContext(atlas, InputState())
    _verify_snap("hmi_dark_cpu.png", w, h, capture_cpu_png(joinpath(SNAP_DIR, "hmi_dark_cpu.png"), w, h, atlas, list -> begin
        build_hmi_frame!(list, hmi, hmi_ui, wf, hf)
        hmi_ui.theme.bg
    end))

    # 3. ShmWorkbench (Dark CPU with populated in-memory worker frame)
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 64, tex_w = 48, tex_h = 48, log_cap_bytes = 2048, cmd_ring_cap = 32)
    host, worker = shm_create_inmemory(spec; series_labels = ["Wave 1", "Wave 2"])
    try
        shm_worker_heartbeat!(worker, SHM_STATUS_READY)
        xs = shm_writer_xs(worker); y1 = shm_writer_ys(worker, 1); y2 = shm_writer_ys(worker, 2)
        for i in 1:64
            xs[i] = Float64(i) * 0.1
            y1[i] = sin(xs[i])
            y2[i] = cos(xs[i])
        end
        tex = shm_writer_texture(worker)
        for iy in 1:48, ix in 1:48
            u = Float32(0.5 + 0.5 * sin(ix * 0.25) * cos(iy * 0.25))
            tex.pixels[(iy - 1) * 48 + ix] = colormap_sample(CMAP_VIRIDIS, u).argb
        end
        shm_writer_scalars(worker)[4] = 0.42
        shm_writer_scalars(worker)[5] = 60.0
        shm_writer_scalars(worker)[7] = 192.4
        shm_writer_set_meta!(worker, 2.5, Int64(42), Int32(64), Int32(1))
        shm_publish!(worker)
        shm_push_log!(worker, "Worker attached (pid=12345, grid=48x48)")

        wb = ShmWorkbenchAppState(host; owns_host = false)
        wb_inp = InputState()
        wb_ui = UIContext(atlas, wb_inp)
        step_shm_workbench!(wb, wb_inp, 0.016f0, wf, hf)
        _verify_snap("shm_workbench_cpu.png", w, h, capture_cpu_png(joinpath(SNAP_DIR, "shm_workbench_cpu.png"), w, h, atlas, list -> begin
            build_shm_workbench_frame!(list, wb, wb_ui, wf, hf)
            wb_ui.theme.bg
        end))
    finally
        shm_close!(worker)
        shm_close!(host)
    end

    # 4. M10-S1 Engineer Dev Mode Overlay + Separate Dev Inspector HUD (CPU + GL)
    if isdefined(Strata, :emit_dev_overlay!) && isdefined(Strata, :emit_dev_hud!)
        dev_app = StudioInspectorAppState()
        dev_inp = InputState()
        dev_ui_ctx = UIContext(atlas, dev_inp)
        hud_ui = UIContext(atlas, dev_inp)
        dev_enable!(dev_ui_ctx, true)
        render_dev_snap = list -> begin
            build_studio_frame!(list, dev_app, dev_ui_ctx, wf, hf)
            # Register sample live knobs so DevKnobs section renders cleanly
            _ = dev_knob!(dev_ui_ctx, "Gain", 1.25f0; min_v = 0.0f0, max_v = 5.0f0)
            _ = dev_knob!(dev_ui_ctx, "Grid", true)
            # Select an interactive widget if none selected yet
            if dev_ui_ctx.dev.selected_key == UInt64(0) && dev_ui_ctx.layout.count >= Int32(12)
                for idx in 2:Int(dev_ui_ctx.layout.count)
                    nd = dev_ui_ctx.layout.nodes[idx]
                    if nd.id.raw != UInt64(0) && nd.rect.w > 40.0f0 && nd.rect.h > 20.0f0 && nd.rect.x < 960.0f0
                        dev_ui_ctx.dev.selected_key = dev_ui_ctx.dev.node_keys[idx]
                        dev_ui_ctx.dev.selected_node_idx = Int32(idx)
                        break
                    end
                end
            end
            emit_dev_overlay!(list, dev_ui_ctx)
            emit_dev_hud!(list, dev_ui_ctx, hud_ui)
            dev_ui_ctx.theme.bg
        end
        _verify_snap("dev_overlay_cpu.png", w, h, capture_cpu_png(joinpath(SNAP_DIR, "dev_overlay_cpu.png"), w, h, atlas, render_dev_snap))
        if !cpu_only
            _verify_snap("dev_overlay_gl.png", w, h, capture_gl_png(joinpath(SNAP_DIR, "dev_overlay_gl.png"), w, h, atlas, render_dev_snap))
        end
    end

    # 5. M10-S3 Visual Builder (DesignScene Edit + Play CPU & GL)
    if isdefined(Strata, :DesignScene) && isdefined(Strata, :ui_design_canvas!)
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
        render_design = play -> (list -> begin
            dsc.play_mode = play
            reset!(list)
            begin_frame!(dui, Rect(0.0f0, 0.0f0, wf, hf), 0.016f0)
            begin_vstack!(dui; padding = Edges(12.0f0), gap = 8.0f0, weight = 1.0f0)
            ui_design_canvas!(dui, list, widget_id("snap_design_cvs"), dsc; width = wf - 24.0f0, height = hf - 24.0f0, weight = 1.0f0)
            end_container!(dui)
            end_frame!(dui, list)
            dui.theme.bg
        end)
        _verify_snap("designer_edit_cpu.png", w, h, capture_cpu_png(joinpath(SNAP_DIR, "designer_edit_cpu.png"), w, h, atlas, list -> begin
            render_design(false)(list)
            render_design(false)(list)
        end))
        if !cpu_only
            _verify_snap("designer_edit_gl.png", w, h, capture_gl_png(joinpath(SNAP_DIR, "designer_edit_gl.png"), w, h, atlas, render_design(false)))
        end
        _verify_snap("designer_play_cpu.png", w, h, capture_cpu_png(joinpath(SNAP_DIR, "designer_play_cpu.png"), w, h, atlas, render_design(true)))
    end

    # 6. M10-S7 Strata Studio Designer & Live Attach Workspaces (CPU + GL)
    st_app.workspace_mode = Int32(2)
    _verify_snap("studio_designer_cpu.png", w, h, capture_cpu_png(joinpath(SNAP_DIR, "studio_designer_cpu.png"), w, h, atlas, list -> begin
        build_studio_frame!(list, st_app, st_ui, wf, hf)
        build_studio_frame!(list, st_app, st_ui, wf, hf)
        st_ui.theme.bg
    end))
    if !cpu_only
        _verify_snap("studio_designer_gl.png", w, h, capture_gl_png(joinpath(SNAP_DIR, "studio_designer_gl.png"), w, h, atlas, list -> begin
            build_studio_frame!(list, st_app, st_ui, wf, hf)
            st_ui.theme.bg
        end))
    end

    st_app.workspace_mode = Int32(3)
    st_app.dev_client.authenticated = true
    st_app.dev_client.ack_count = Int32(4)
    st_app.dev_client.tree = Strata.RemoteTreeNode[
        Strata.RemoteTreeNode(UInt64(1), Strata.NODE_VSTACK, 0x00, UInt16(0), UInt32(1), Rect(0.0f0, 0.0f0, 1380.0f0, 880.0f0)),
        Strata.RemoteTreeNode(UInt64(2), Strata.NODE_PANEL, 0x00, UInt16(1), UInt32(2), Rect(8.0f0, 36.0f0, 320.0f0, 800.0f0)),
        Strata.RemoteTreeNode(UInt64(3), Strata.NODE_GAUGE, 0x00, UInt16(1), UInt32(3), Rect(340.0f0, 210.0f0, 280.0f0, 114.0f0)),
        Strata.RemoteTreeNode(UInt64(4), Strata.NODE_PLOT, 0x00, UInt16(1), UInt32(4), Rect(340.0f0, 330.0f0, 1030.0f0, 250.0f0)),
        Strata.RemoteTreeNode(UInt64(5), Strata.NODE_PLOT, 0x00, UInt16(1), UInt32(5), Rect(340.0f0, 588.0f0, 1030.0f0, 250.0f0))
    ]
    st_app.dev_client.tree_count = Int32(5)
    st_app.dev_client.selected_key = UInt64(4)
    st_app.dev_client.knobs = Strata.RemoteKnobInfo[
        Strata.RemoteKnobInfo(UInt64(11), Strata.KNOB_F32, false, 1.5, 0.1, 5.0, Int32(0), Int32(0), Int32(0), "Sim Speed"),
        Strata.RemoteKnobInfo(UInt64(12), Strata.KNOB_F32, false, 1.2, 0.2, 3.0, Int32(0), Int32(0), Int32(0), "Heater Gain"),
        Strata.RemoteKnobInfo(UInt64(13), Strata.KNOB_BOOL, true, 0.0, 0.0, 1.0, Int32(0), Int32(0), Int32(0), "Grid Overlay")
    ]
    st_app.dev_client.knob_count = Int32(3)
    _verify_snap("studio_attach_cpu.png", w, h, capture_cpu_png(joinpath(SNAP_DIR, "studio_attach_cpu.png"), w, h, atlas, list -> begin
        build_studio_frame!(list, st_app, st_ui, wf, hf)
        st_ui.theme.bg
    end))

    return Cint(0)
end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(Int(main()))
end
