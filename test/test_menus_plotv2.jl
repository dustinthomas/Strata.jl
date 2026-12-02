@testset "M3-S4: Z_POPUP Context Menus, Tooltips & Plot v2" begin
    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(2048)
    vp = Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0)

    btn_id = widget_id("ctx_target")
    bg_btn_id = widget_id("bg_btn")
    edge_btn_id = widget_id("edge_btn")
    menu_id = widget_id("ctx_menu")
    item1_id = widget_id("ctx_act1")
    item2_id = widget_id("ctx_act2")

    xs = Float64[0.0, 1.0, 2.0, 3.0, 4.0]
    ys1 = Float64[1.0e-8, 2.0e-8, 5.0e-7, 3.0e-8, 1.5e-8]
    ys2 = Float64[2.0e-9, 4.0e-9, 1.0e-8, 8.0e-9, 5.0e-9]
    sv = PlotSeriesView[
        PlotSeriesView(xs, ys1, rgba(56, 145, 245); label = "Chamber"),
        PlotSeriesView(xs, ys2, rgba(52, 195, 115); label = "Ion Gauge"),
    ]
    markers = PlotMarker[
        PlotMarker(0x00, 2.0; color = rgba(250, 204, 21), label = "Peak"),
        PlotMarker(0x01, 1.0e-7; color = rgba(248, 113, 113), label = "Alarm"),
    ]
    cfg = PlotConfig(; title = "Plot v2", log_y = true, show_legend = true, markers = markers)
    ps = PlotState()
    pid = widget_id("plot_v2")

    function run_m3s4_frame(u, l, bid, bgid, mid, i1, i2, p_id, p_st, svec, pcfg, v)
        reset!(l)
        begin_frame!(u, v, 0.016f0)
        begin_vstack!(u; padding = Edges(16.0f0), gap = 8.0f0)
        ui_button!(u, bid, "Right-Click Me"; min_w = 150.0f0, height = 34.0f0)
        ui_tooltip!(u, bid, "Helpful tooltip"; delay_s = 0.0f0)
        ui_plot!(u, p_id, p_st, svec, pcfg; width = 500.0f0, height = 260.0f0)
        bg_fired = ui_button!(u, bgid, "Background Action"; min_w = 150.0f0, height = 34.0f0)
        end_container!(u)

        act1 = false
        act2 = false
        if begin_context_menu!(u, mid, bid; width = 170.0f0)
            act1 = ui_menu_item!(u, i1, "Action 1")
            act2 = ui_menu_item!(u, i2, "Action 2")
            end_context_menu!(u)
        end
        end_frame!(u, l)
        return (act1, act2, bg_fired)
    end

    function count_cmd_kind(l::DrawList, kind::Strata.CmdKind)::Int
        c = 0
        @inbounds for i in 1:Int(l.count)
            l.commands[i].kind == kind && (c += 1)
        end
        return c
    end

    # Frame 1 establishes rects
    run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg, vp)
    br = widget_rect(ui, btn_id)
    bgr = widget_rect(ui, bg_btn_id)
    @test br.w >= 150.0f0
    @test bgr.w >= 150.0f0

    # Functional Plot v2 assertions: legend + markers vs no-legend + no-markers
    lines_with = count_cmd_kind(list, Strata.CMD_STROKE_LINE)
    rrects_with = count_cmd_kind(list, Strata.CMD_FILL_ROUNDED_RECT)
    cfg_no_leg = PlotConfig(; title = "Plot v2", log_y = true, show_legend = false, markers = markers)
    run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg_no_leg, vp)
    @test count_cmd_kind(list, Strata.CMD_FILL_ROUNDED_RECT) < rrects_with

    cfg_no_mark = PlotConfig(; title = "Plot v2", log_y = true, show_legend = true, markers = PlotMarker[])
    run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg_no_mark, vp)
    lines_without = count_cmd_kind(list, Strata.CMD_STROKE_LINE)
    @test lines_with == lines_without + 2

    # Out-of-range & non-positive log_y markers are skipped
    oob_markers = PlotMarker[
        PlotMarker(0x01, -1.0; label = "NegY"),
        PlotMarker(0x00, 999.0; label = "OutX"),
    ]
    cfg_oob = PlotConfig(; title = "Plot v2", log_y = true, show_legend = true, markers = oob_markers)
    run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg_oob, vp)
    @test count_cmd_kind(list, Strata.CMD_STROKE_LINE) == lines_without

    # Hover target triggers OVERLAY_TOOLTIP on Z_POPUP; leaving target hides it
    reset_frame_input!(input)
    input.mouse_x = br.x + 20.0f0
    input.mouse_y = br.y + 15.0f0
    run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg, vp)
    @test ui.overlays.count == Int32(1)
    @test ui.overlays.items[1].kind == OVERLAY_TOOLTIP
    @test (@allocated run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg, vp)) == 0

    reset_frame_input!(input)
    input.mouse_x = 700.0f0
    input.mouse_y = 500.0f0
    run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg, vp)
    @test ui.overlays.count == Int32(0)

    # Right-click target opens context menu on Z_POPUP
    reset_frame_input!(input)
    input.mouse_x = br.x + 20.0f0
    input.mouse_y = br.y + 15.0f0
    input.mouse_right_clicked = true
    run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg, vp)
    @test ui.overlays.count >= Int32(2)
    mr = widget_rect(ui, menu_id)
    @test mr.w == 170.0f0 && mr.h > 40.0f0

    # Outside left-click directly on background button closes menu WITHOUT firing bg_btn! (AC-4)
    reset_frame_input!(input)
    input.mouse_x = bgr.x + 20.0f0
    input.mouse_y = bgr.y + 15.0f0
    input.mouse_clicked = true
    a1, a2, bgf = run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg, vp)
    @test !a1 && !a2 && !bgf
    @test ui.overlays.count == Int32(0)

    # Re-open and click item 2 inside context menu
    reset_frame_input!(input)
    input.mouse_x = br.x + 20.0f0
    input.mouse_y = br.y + 15.0f0
    input.mouse_right_clicked = true
    run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg, vp)
    mr = widget_rect(ui, menu_id)
    reset_frame_input!(input)
    input.mouse_x = mr.x + 30.0f0
    input.mouse_y = mr.y + 4.0f0 + 28.0f0 + 12.0f0
    input.mouse_clicked = true
    a1, a2, bgf = run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg, vp)
    @test !a1 && a2 && !bgf

    # Escape closes an open context menu
    reset_frame_input!(input)
    input.mouse_x = br.x + 20.0f0
    input.mouse_y = br.y + 15.0f0
    input.mouse_right_clicked = true
    run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg, vp)
    reset_frame_input!(input)
    input.last_key = KEY_ESCAPE
    input.quit = true
    run_m3s4_frame(ui, list, btn_id, bg_btn_id, menu_id, item1_id, item2_id, pid, ps, sv, cfg, vp)
    @test !input.quit
    @test ui.overlays.count == Int32(0)

    # Viewport-edge clamping of context menu and tooltip
    function run_edge_frame(u, l, eid, mid, i1, v)
        reset!(l)
        begin_frame!(u, v, 0.016f0)
        begin_vstack!(u; padding = Edges(700.0f0, 560.0f0, 0.0f0, 0.0f0))
        ui_button!(u, eid, "Edge"; min_w = 90.0f0, height = 34.0f0)
        ui_tooltip!(u, eid, "Clamped edge tooltip text"; delay_s = 0.0f0)
        end_container!(u)
        if begin_context_menu!(u, mid, eid; width = 180.0f0)
            ui_menu_item!(u, i1, "Edge Item")
            end_context_menu!(u)
        end
        end_frame!(u, l)
    end
    reset_frame_input!(input)
    run_edge_frame(ui, list, edge_btn_id, menu_id, item1_id, vp)
    er = widget_rect(ui, edge_btn_id)
    reset_frame_input!(input)
    input.mouse_x = er.x + er.w - 5.0f0
    input.mouse_y = er.y + er.h - 5.0f0
    input.mouse_right_clicked = true
    run_edge_frame(ui, list, edge_btn_id, menu_id, item1_id, vp)
    tr = ui.overlays.items[1].rect
    mr_edge = widget_rect(ui, menu_id)
    @test tr.x + tr.w <= vp.w - 4.0f0 + 0.01f0
    @test tr.y + tr.h <= vp.h - 4.0f0 + 0.01f0
    @test mr_edge.x + mr_edge.w <= vp.w - 4.0f0 + 0.01f0
    @test mr_edge.y + mr_edge.h <= vp.h - 4.0f0 + 0.01f0

    # CSV export (Shell utility)
    mktempdir() do td
        tmp_csv = joinpath(td, "plot.csv")
        @test export_plot_csv(tmp_csv, sv)
        csv_txt = read(tmp_csv, String)
        @test startswith(csv_txt, "series,x,y\n")
        @test occursin("Chamber,", csv_txt)
        @test occursin("Ion Gauge,", csv_txt)
    end
    @test !export_plot_csv("", sv)
    @test !export_plot_csv("/nonexistent_dir_xyz/test.csv", sv)

    # Zero dynamic dispatch audit
    assert_zero_dynamic_dispatch(begin_context_menu!, (UIContext, WidgetID, WidgetID))
    assert_zero_dynamic_dispatch(ui_menu_item!, (UIContext, WidgetID, String))
    assert_zero_dynamic_dispatch(end_context_menu!, (UIContext,))
    assert_zero_dynamic_dispatch(ui_tooltip!, (UIContext, WidgetID, String))
    assert_zero_dynamic_dispatch(Strata._emit_plot_markers!, (DrawList, SDFFontAtlas, Rect, PlotDomain, PlotConfig))
    assert_zero_dynamic_dispatch(Strata._emit_plot_legend!, (DrawList, SDFFontAtlas, Theme, Rect, Vector{PlotSeriesView}))
end
