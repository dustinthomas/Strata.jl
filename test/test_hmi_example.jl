using Test
using Strata

include(joinpath(@__DIR__, "..", "examples", "process_hmi", "hmi_app.jl"))

@testset "Vacuum & Thermal Process Workstation HMI Tests" begin
    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(16384)
    app = ProcessHMIAppState()

    # Warmup step_hmi! & verify 0 allocations
    step_hmi!(app.bridge, app.ctrl, 0.05)
    @test (@allocated step_hmi!(app.bridge, app.ctrl, 0.05)) == 0

    # Steady-state 0 B/frame in dark & light themes (with Dual-Y, Linked Stacked Plots, Chrome, Toasts)
    build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)
    build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)
    @test (@allocated build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)) == 0
    app.light_mode = true
    build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)
    @test (@allocated build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)) == 0
    app.light_mode = false

    # Full run history StripBuffer retains > 200 samples without clipping at 160
    s0, _, _ = acquire_latest!(app.bridge)
    t0 = s0.temp_c
    p0 = s0.chamber_torr
    for _ in 1:210
        step_hmi!(app.bridge, app.ctrl, 0.05)
    end
    s1, _, _ = acquire_latest!(app.bridge)
    @test strip_length(s1.temp_buf) > 200
    @test strip_length(s1.press_buf) > 200
    @test s1.temp_c > t0
    @test s1.chamber_torr < p0
    @test s1.vent_locked

    # Linked Dual-Y + C1/C2 cursor readout still 0 B/frame with > 200 history points
    build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)
    @test (@allocated build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)) == 0
    dx, hz = plot_cursor_delta(app.plot_link)
    @test dx != 0.0 && hz > 0.0

    # MANUAL mode + interactive P&ID valve click inside ui_canvas! + interlock enforcement
    app.ctrl.mode[] = Int32(1)
    app.mode_sel = Int32(1)
    step_hmi!(app.bridge, app.ctrl, 0.05)
    build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)
    pr = widget_rect(ui, widget_id("hmi_pid"))
    v1r, _, v3r = _pid_valve_rects(pr)

    input.mouse_x = v3r.x + 10.0f0; input.mouse_y = v3r.y + 10.0f0; input.mouse_clicked = true
    build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)
    input.mouse_clicked = false
    step_hmi!(app.bridge, app.ctrl, 0.05)
    s_v3, _, _ = acquire_latest!(app.bridge)
    @test !s_v3.v3_vent

    was_v1 = s_v3.v1_gate
    input.mouse_x = v1r.x + 10.0f0; input.mouse_y = v1r.y + 10.0f0; input.mouse_clicked = true
    build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)
    input.mouse_clicked = false
    step_hmi!(app.bridge, app.ctrl, 0.05)
    s_v1, _, _ = acquire_latest!(app.bridge)
    @test s_v1.v1_gate == !was_v1

    # SettingsStore save/load round-trip
    mktempdir() do dir
        ini_path = joinpath(dir, "hmi.ini")
        app.temp_sp = 333.0
        app.light_mode = true
        @test save_hmi_settings(app, ini_path)
        app.temp_sp = 100.0
        app.light_mode = false
        @test load_hmi_settings!(app, ini_path)
        @test app.temp_sp == 333.0
        @test app.light_mode == true
    end

    # Loopback UDP io_poll telemetry ingestion into ProcessHMIAppState (0 B)
    rx_app = ProcessHMIAppState(; udp_port = UInt16(0))
    @test io_open_udp!(rx_app.udp_ep; host = "127.0.0.1", port = UInt16(0))
    rx_app.udp_active = true
    port = io_local_port(rx_app.udp_ep)
    tx_ep = IOPollEndpoint()
    @test io_open_udp!(tx_ep; host = "127.0.0.1", port = UInt16(0))
    pkt = Vector{UInt8}(codeunits("T=312.5,P=2.5e-6,F=0.015,R=59.2,H=44.0\n"))
    @test io_send_udp(tx_ep, "127.0.0.1", port, pkt, length(pkt)) == length(pkt)
    Strata.platform_sleep_us(UInt32(5000))
    @test poll_hmi_io!(rx_app)
    @test (@allocated poll_hmi_io!(rx_app)) == 0
    s_udp, _, _ = acquire_latest!(rx_app.bridge)
    @test abs(s_udp.temp_c - 312.5) < 1e-6
    @test abs(s_udp.chamber_torr - 2.5e-6) < 1e-12
    @test abs(s_udp.turbo_krpm - 59.2) < 1e-6
    io_close!(tx_ep); io_close!(rx_app.udp_ep)

    # Live dev_slot! hot-injection via DesignScene / SGUI1 at 0 B/frame
    build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)
    n_empty = ui.layout.count
    inj = DesignScene("hmi_inject")
    design_add_node!(inj, Int32(1), DW_BUTTON, "inj_btn", "Live Injected"; w = 140.0f0, h = 30.0f0)
    design_add_node!(inj, Int32(1), DW_SLIDER, "inj_sld", "Trim"; min_val = 0.0f0, max_val = 10.0f0, default_val = 3.0f0)
    @test sgui_deserialize!(app.dev_slot_scene, sgui_serialize(inj))
    Strata._design_sync_ops!(app.dev_slot_scene)
    build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)
    build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)
    @test ui.layout.count > n_empty
    @test (@allocated build_hmi_frame!(list, app, ui, 1380.0f0, 880.0f0)) == 0
end
