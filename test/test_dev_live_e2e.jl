using Test
using Strata

@testset "M10-S6: Zero-Dep Native DevClient End-to-End Live Attach" begin
    atlas = empty_sdf_atlas()
    inp = InputState()
    ui = UIContext(atlas, inp)
    list = DrawList(4096)
    sc = DesignScene("live_slot")

    function _render_target!(list, ui, sc)
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
        begin_vstack!(ui; id = widget_id("e2e_root"), padding = Edges(12.0f0))
        ui_button!(ui, widget_id("e2e_btn"), "Live Target")
        dev_slot!(ui, "e2e_slot", sc)
        end_container!(ui)
        end_frame!(ui, list)
        return nothing
    end
    _render_target!(list, ui, sc)
    g = dev_knob!(ui, "Gain", 1.0f0; min_v = 0.0f0, max_v = 10.0f0)
    @test g == 1.0f0

    srv = DevServer(; token = UInt64(0xabcdef1234567890))
    @test dev_server_start!(srv; port = UInt16(0))
    cli = DevClient()
    @test dev_client_connect!(cli, "127.0.0.1", srv.port; token = UInt64(0xabcdef1234567890))

    function _pump!(n_iters = 30)
        for _ in 1:n_iters
            dev_server_poll!(srv, ui)
            dev_client_poll!(cli)
            Strata.platform_sleep_us(UInt32(1_000))
        end
    end
    _pump!(40)
    @test cli.authenticated && cli.caps == DEV_CAP_ALL

    # Idle poll steady state 0 B/frame
    dev_client_poll!(cli)
    @test (@allocated dev_client_poll!(cli)) == 0

    # Ping/Pong + Tree Snapshot + Overlay Toggle
    @test dev_client_ping!(cli)
    @test dev_client_req_tree!(cli)
    @test dev_client_set_overlay!(cli; enabled = true, grid = true, grid_px = 32.0f0)
    _pump!(30)
    @test cli.last_pong_req > UInt16(0)
    @test cli.tree_count >= Int32(3)
    @test ui.dev.enabled && ui.dev.grid_px == 32.0f0

    # Remote Override + Knob Mutation
    @test dev_client_set_override!(cli, DevOverride(widget_id("e2e_btn").raw; mask = DEV_OVR_DX, dx = 40.0f0))
    @test dev_client_req_knobs!(cli)
    @test dev_client_set_knob!(cli, "Gain", 4.5)
    _pump!(30)
    @test cli.knob_count == Int32(1) && cli.knobs[1].name == "Gain"
    @test dev_knob!(ui, "Gain", 1.0f0; min_v = 0.0f0, max_v = 10.0f0) == 4.5f0

    # Live SYNC_SCENE push
    pushed_sc = DesignScene("pushed")
    design_add_node!(pushed_sc, Int32(1), DW_BUTTON, "dyn_btn", "Injected!")
    @test dev_client_sync_scene!(cli, pushed_sc)
    _pump!(30)
    @test dev_server_consume_scene!(srv, sc)
    @test length(sc.nodes) == 2
    _render_target!(list, ui, sc)

    dev_client_disconnect!(cli)
    dev_server_stop!(srv)

    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(dev_client_poll!, (DevClient,))
        assert_zero_dynamic_dispatch(dev_decode_tree_snapshot!, (Vector{RemoteTreeNode}, Vector{UInt8}, Int))
    end
end
