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

@testset "P3-A: Nested Submenus, Separators & Rich Menu Items" begin
    atlas = empty_sdf_atlas()
    vp = Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0)

    function _overlay_dropdown_rects(u::UIContext)::Vector{Rect}
        rs = Rect[]
        for i in 1:Int(u.overlays.count)
            it = u.overlays.items[i]
            it.kind == OVERLAY_DROPDOWN && push!(rs, it.rect)
        end
        return rs
    end

    # 1. Menu Bar: hover dwell, diagonal move, click open, leaf click closes chain,
    #    separator, disabled, checkable, icon, 3-level chain, z-order, and 0 B/frame
    inp = InputState()
    ui = UIContext(atlas, inp)
    list = DrawList(4096)

    m_file = widget_id("p3a_file")
    mi_open = widget_id("p3a_open")
    mi_dis = widget_id("p3a_dis")
    mi_chk = widget_id("p3a_chk")
    sub_1 = widget_id("p3a_sub1")
    sub_2 = widget_id("p3a_sub2")
    mi_s1_a = widget_id("p3a_s1a")
    mi_s2_leaf = widget_id("p3a_s2leaf")

    chk_val = Ref(false)
    leaf_clicked = Ref(false)
    dis_clicked = Ref(false)
    open_clicked = Ref(false)

    function run_p3a_bar!(u::UIContext, l::DrawList, dt::Float32 = 0.016f0)
        reset!(l)
        begin_frame!(u, vp, dt)
        begin_menu_bar!(u)
        if begin_menu!(u, m_file, "File"; width = 180.0f0)
            ui_menu_item!(u, mi_open, "Open"; icon = ICON_FOLDER, shortcut = "Ctrl+O") && (open_clicked[] = true)
            ui_menu_separator!(u)
            ui_menu_item!(u, mi_dis, "Disabled"; disabled = true) && (dis_clicked[] = true)
            ui_menu_item!(u, mi_chk, "Auto Save"; checkable = true, checked = chk_val[]) && (chk_val[] = !chk_val[])
            if begin_submenu!(u, sub_1, "Recent"; icon = ICON_FILE, width = 160.0f0)
                ui_menu_item!(u, mi_s1_a, "Item A")
                if begin_submenu!(u, sub_2, "More"; width = 150.0f0)
                    ui_menu_item!(u, mi_s2_leaf, "Deep Leaf"; icon = ICON_SAVE) && (leaf_clicked[] = true)
                    end_submenu!(u)
                end
                end_submenu!(u)
            end
            end_menu!(u)
        end
        end_menu_bar!(u)
        end_frame!(u, l)
        return nothing
    end

    # Establish rects and open File menu by click
    run_p3a_bar!(ui, list)
    fr = widget_rect(ui, m_file)
    reset_frame_input!(inp)
    inp.mouse_x = fr.x + 10.0f0
    inp.mouse_y = fr.y + 10.0f0
    inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    reset_frame_input!(inp)
    run_p3a_bar!(ui, list)
    @test ui.overlays.menu_bar_open_id == Strata._scoped_id(ui, m_file)
    rects = _overlay_dropdown_rects(ui)
    @test length(rects) == 1
    root_r = rects[1]

    # Row positions inside root_r:
    # row 1: Open (30px), row 2: separator (2*4+1 = 9px), row 3: Disabled (30px),
    # row 4: Auto Save (30px), row 5: Recent submenu (30px)
    sep_y = root_r.y + 4.0f0 + 30.0f0 + 4.5f0
    dis_y = root_r.y + 4.0f0 + 30.0f0 + 9.0f0 + 15.0f0
    chk_y = dis_y + 30.0f0
    sub1_y = chk_y + 30.0f0

    # Separator is non-clickable & non-hoverable
    inp.mouse_x = root_r.x + 20.0f0
    inp.mouse_y = sep_y
    inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    @test ui.overlays.menu_bar_open_id == Strata._scoped_id(ui, m_file)
    reset_frame_input!(inp)

    # Disabled item never returns true, never hover-highlights, and does not close menu
    inp.mouse_x = root_r.x + 20.0f0
    inp.mouse_y = dis_y
    run_p3a_bar!(ui, list)
    @test ui.overlays.items[1].hovered == Int32(0)
    inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    @test !dis_clicked[]
    @test ui.overlays.items[1].hovered == Int32(0)
    @test ui.overlays.menu_bar_open_id == Strata._scoped_id(ui, m_file)
    reset_frame_input!(inp)

    # Dwell reset on leave: hover 0.10s -> leave -> return for one 0.016s frame must NOT open
    inp.mouse_x = root_r.x + 20.0f0
    inp.mouse_y = sub1_y
    run_p3a_bar!(ui, list, 0.016f0)
    run_p3a_bar!(ui, list, 0.10f0)
    @test length(_overlay_dropdown_rects(ui)) == 1
    inp.mouse_y = chk_y
    run_p3a_bar!(ui, list, 0.05f0)
    @test ui.overlays.bar_chain.sub_hover_cand_id == WIDGET_ID_NONE
    @test ui.overlays.bar_chain.sub_hover_s == 0.0f0
    inp.mouse_y = sub1_y
    run_p3a_bar!(ui, list, 0.016f0)
    @test length(_overlay_dropdown_rects(ui)) == 1

    # Hovering submenu row before dwell does NOT open it; after dwell (>= 0.12s) opens it
    inp.mouse_x = root_r.x + 20.0f0
    inp.mouse_y = sub1_y
    run_p3a_bar!(ui, list, 0.04f0)
    @test length(_overlay_dropdown_rects(ui)) == 1
    run_p3a_bar!(ui, list, 0.05f0)
    @test length(_overlay_dropdown_rects(ui)) == 1
    run_p3a_bar!(ui, list, 0.08f0)
    rects = _overlay_dropdown_rects(ui)
    @test length(rects) == 2
    sub1_r = rects[2]
    @test sub1_r.x >= root_r.x + root_r.w - 3.0f0

    # Diagonal move across sibling row (< dwell) then into child keeps child open
    inp.mouse_x = root_r.x + 20.0f0
    inp.mouse_y = chk_y
    run_p3a_bar!(ui, list, 0.03f0)
    @test length(_overlay_dropdown_rects(ui)) == 2
    inp.mouse_x = sub1_r.x + 20.0f0
    inp.mouse_y = sub1_r.y + 4.0f0 + 30.0f0 + 15.0f0 # More submenu row
    run_p3a_bar!(ui, list, 0.05f0)
    @test length(_overlay_dropdown_rects(ui)) == 2

    # Click opens depth-2 submenu immediately; verify Z-order parent -> child -> grandchild
    inp.mouse_clicked = true
    run_p3a_bar!(ui, list, 0.016f0)
    reset_frame_input!(inp)
    run_p3a_bar!(ui, list, 0.016f0)
    rects = _overlay_dropdown_rects(ui)
    @test length(rects) == 3
    @test rects[1] == root_r
    @test rects[2].x > rects[1].x
    @test rects[3].x > rects[2].x
    # Verify 0 B/frame with an open 3-level submenu chain + separator + disabled + checkable + icon
    @test (@allocated run_p3a_bar!(ui, list, 0.016f0)) == 0

    # Escape closes innermost level one at a time
    inp.last_key = KEY_ESCAPE
    inp.quit = true
    run_p3a_bar!(ui, list)
    @test !inp.quit
    @test length(_overlay_dropdown_rects(ui)) == 2
    inp.last_key = KEY_ESCAPE
    run_p3a_bar!(ui, list)
    @test length(_overlay_dropdown_rects(ui)) == 1
    inp.last_key = KEY_ESCAPE
    run_p3a_bar!(ui, list)
    @test ui.overlays.menu_bar_open_id == WIDGET_ID_NONE
    reset_frame_input!(inp)

    # Re-open, open both submenus via click, and click Deep Leaf -> returns true & closes whole chain
    inp.mouse_x = fr.x + 10.0f0; inp.mouse_y = fr.y + 10.0f0; inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    reset_frame_input!(inp)
    inp.mouse_x = root_r.x + 20.0f0; inp.mouse_y = sub1_y; inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    reset_frame_input!(inp)
    rects = _overlay_dropdown_rects(ui)
    sub1_r = rects[2]
    inp.mouse_x = sub1_r.x + 20.0f0; inp.mouse_y = sub1_r.y + 4.0f0 + 30.0f0 + 15.0f0; inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    reset_frame_input!(inp)
    rects = _overlay_dropdown_rects(ui)
    @test length(rects) == 3
    sub2_r = rects[3]
    inp.mouse_x = sub2_r.x + 20.0f0; inp.mouse_y = sub2_r.y + 15.0f0; inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    @test leaf_clicked[]
    @test ui.overlays.menu_bar_open_id == WIDGET_ID_NONE
    @test length(_overlay_dropdown_rects(ui)) == 0
    reset_frame_input!(inp)

    # Leave-dwell closes open submenu when pointer leaves menu chain
    inp.mouse_x = fr.x + 10.0f0; inp.mouse_y = fr.y + 10.0f0; inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    reset_frame_input!(inp)
    inp.mouse_x = root_r.x + 20.0f0; inp.mouse_y = sub1_y; inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    reset_frame_input!(inp)
    @test length(_overlay_dropdown_rects(ui)) == 2
    inp.mouse_x = 750.0f0; inp.mouse_y = 550.0f0
    run_p3a_bar!(ui, list, 0.15f0)
    @test length(_overlay_dropdown_rects(ui)) == 1
    # Outside click closes root menu
    inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    @test ui.overlays.menu_bar_open_id == WIDGET_ID_NONE
    reset_frame_input!(inp)

    # Checkable item: draws ICON_CHECK only when checked = true, and clicking returns true
    inp.mouse_x = fr.x + 10.0f0; inp.mouse_y = fr.y + 10.0f0; inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    reset_frame_input!(inp)
    run_p3a_bar!(ui, list)
    cmds_unchecked = Int(list.count)
    inp.mouse_x = root_r.x + 20.0f0; inp.mouse_y = chk_y; inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    @test chk_val[] == true
    reset_frame_input!(inp)
    inp.mouse_x = fr.x + 10.0f0; inp.mouse_y = fr.y + 10.0f0; inp.mouse_clicked = true
    run_p3a_bar!(ui, list)
    reset_frame_input!(inp)
    run_p3a_bar!(ui, list)
    cmds_checked = Int(list.count)
    @test cmds_checked > cmds_unchecked

    # Keyboard traversal: KEY_UP/KEY_DOWN skip separator (2) and disabled (3),
    # KEY_RIGHT opens submenu & focuses first item, KEY_LEFT closes child and returns focus to parent row
    # Currently kb_idx == 5 (from Recent submenu above)
    inp.last_key = KEY_UP # 5 -> 4 (Auto Save)
    run_p3a_bar!(ui, list)
    @test ui.overlays.items[1].hovered == Int32(4)
    inp.last_key = KEY_UP # 4 -> skips disabled (3) and sep (2) -> 1 (Open)
    run_p3a_bar!(ui, list)
    @test ui.overlays.items[1].hovered == Int32(1)
    inp.last_key = KEY_DOWN # 1 -> skips sep (2) and disabled (3) -> 4 (Auto Save)
    run_p3a_bar!(ui, list)
    @test ui.overlays.items[1].hovered == Int32(4)
    inp.last_key = KEY_DOWN # -> row 5 (Recent submenu)
    run_p3a_bar!(ui, list)
    @test ui.overlays.items[1].hovered == Int32(5)
    inp.last_key = KEY_RIGHT # opens Recent & focuses first item (1)
    run_p3a_bar!(ui, list)
    rects = _overlay_dropdown_rects(ui)
    @test length(rects) == 2
    @test ui.overlays.items[2].hovered == Int32(1)
    inp.last_key = KEY_UP # stays on 1 (or skips leading disabled)
    run_p3a_bar!(ui, list)
    @test ui.overlays.items[2].hovered == Int32(1)
    inp.last_key = KEY_LEFT # closes Recent, returns focus to parent row 5
    run_p3a_bar!(ui, list)
    @test length(_overlay_dropdown_rects(ui)) == 1
    @test ui.overlays.items[1].hovered == Int32(5)
    reset_frame_input!(inp)

    # 2. Context menu submenus: depth 2..4 work, depth 5 (> 4) degrades safely, flip-left near right edge
    inp2 = InputState()
    ui2 = UIContext(atlas, inp2)
    list2 = DrawList(4096)
    ctx_tgt = widget_id("p3a_ctx_tgt")
    ctx_menu = widget_id("p3a_ctx_m")
    d5_opened = Ref(false)

    function run_p3a_ctx!(u::UIContext, l::DrawList, tgt_pad_l::Float32 = 20.0f0)
        reset!(l)
        begin_frame!(u, vp, 0.016f0)
        begin_vstack!(u; padding = Edges(20.0f0, 20.0f0, 0.0f0, tgt_pad_l))
        ui_button!(u, ctx_tgt, "Target"; min_w = 100.0f0, height = 32.0f0)
        end_container!(u)
        if begin_context_menu!(u, ctx_menu, ctx_tgt; width = 160.0f0)
            if begin_submenu!(u, widget_id("d1"), "Depth 1"; width = 160.0f0)
                if begin_submenu!(u, widget_id("d2"), "Depth 2"; width = 160.0f0)
                    if begin_submenu!(u, widget_id("d3"), "Depth 3"; width = 160.0f0)
                        if begin_submenu!(u, widget_id("d4"), "Depth 4"; width = 160.0f0)
                            if begin_submenu!(u, widget_id("d5"), "Depth 5"; width = 160.0f0)
                                d5_opened[] = true
                                ui_menu_item!(u, widget_id("d5_i"), "Unreachable")
                                end_submenu!(u)
                            end
                            end_submenu!(u)
                        end
                        end_submenu!(u)
                    end
                    end_submenu!(u)
                end
                end_submenu!(u)
            end
            end_context_menu!(u)
        end
        end_frame!(u, l)
        return nothing
    end

    run_p3a_ctx!(ui2, list2, 20.0f0)
    tr = widget_rect(ui2, ctx_tgt)
    inp2.mouse_x = tr.x + 10.0f0; inp2.mouse_y = tr.y + 10.0f0; inp2.mouse_right_clicked = true
    run_p3a_ctx!(ui2, list2, 20.0f0)
    reset_frame_input!(inp2)
    # Open depths 1..4 via KEY_RIGHT, then verify depth 5 does NOT open
    for _ in 1:4
        inp2.last_key = KEY_DOWN
        run_p3a_ctx!(ui2, list2, 20.0f0)
        inp2.last_key = KEY_RIGHT
        run_p3a_ctx!(ui2, list2, 20.0f0)
    end
    @test length(_overlay_dropdown_rects(ui2)) == 5 # root + 4 submenus
    inp2.last_key = KEY_RIGHT
    run_p3a_ctx!(ui2, list2, 20.0f0)
    @test !d5_opened[]
    @test length(_overlay_dropdown_rects(ui2)) == 5
    @test (@allocated run_p3a_ctx!(ui2, list2, 20.0f0)) == 0

    # Flip-left near right viewport edge
    inp3 = InputState()
    ui3 = UIContext(atlas, inp3)
    list3 = DrawList(4096)
    run_p3a_ctx!(ui3, list3, 660.0f0)
    tr3 = widget_rect(ui3, ctx_tgt)
    inp3.mouse_x = tr3.x + 10.0f0; inp3.mouse_y = tr3.y + 10.0f0; inp3.mouse_right_clicked = true
    run_p3a_ctx!(ui3, list3, 660.0f0)
    reset_frame_input!(inp3)
    inp3.last_key = KEY_DOWN; run_p3a_ctx!(ui3, list3, 660.0f0)
    inp3.last_key = KEY_RIGHT; run_p3a_ctx!(ui3, list3, 660.0f0)
    rs3 = _overlay_dropdown_rects(ui3)
    @test length(rs3) == 2
    @test rs3[2].x < rs3[1].x # flipped to the left!
    @test rs3[2].x >= vp.x + 4.0f0

    # 3. Begin/end balance checks
    inp_bal = InputState()
    ui_bal = UIContext(atlas, inp_bal)
    list_bal = DrawList(512)
    begin_frame!(ui_bal, vp, 0.016f0)
    @test_throws ErrorException end_submenu!(ui_bal)
    end_frame!(ui_bal, list_bal)

    ui_bal.overlays.menu_bar_open_id = Strata._scoped_id(ui_bal, widget_id("bal_m"))
    begin_frame!(ui_bal, vp, 0.016f0)
    begin_menu_bar!(ui_bal)
    if begin_menu!(ui_bal, widget_id("bal_m"), "File")
        ui_bal.overlays.bar_chain.open_sub_ids[1] = Strata._scoped_id(ui_bal, widget_id("bal_s"))
        @test begin_submenu!(ui_bal, widget_id("bal_s"), "Sub")
        @test_throws ErrorException end_menu!(ui_bal)
    end
    end_menu_bar!(ui_bal)
    end_frame!(ui_bal, list_bal)
    # Note 6: unbalanced end_menu! clears open_sub_ids; next frame does not reopen stale submenu
    @test Strata._menu_open_sub_count(ui_bal.overlays.bar_chain) == Int32(0)
    @test all(==(WIDGET_ID_NONE), ui_bal.overlays.bar_chain.open_sub_ids)
    begin_frame!(ui_bal, vp, 0.016f0)
    begin_menu_bar!(ui_bal)
    if begin_menu!(ui_bal, widget_id("bal_m"), "File")
        @test !begin_submenu!(ui_bal, widget_id("bal_s"), "Sub")
        end_menu!(ui_bal)
    end
    end_menu_bar!(ui_bal)
    end_frame!(ui_bal, list_bal)
    @test length(_overlay_dropdown_rects(ui_bal)) == 1

    # Note 6: unbalanced end_context_menu! and mid-menu abort recover cleanly on next frame
    inp_bc = InputState()
    ui_bc = UIContext(atlas, inp_bc)
    list_bc = DrawList(512)
    bc_tgt = widget_id("bc_tgt")
    bc_m = widget_id("bc_m")
    bc_s = widget_id("bc_s")
    begin_frame!(ui_bc, vp, 0.016f0)
    begin_vstack!(ui_bc); ui_button!(ui_bc, bc_tgt, "T"; min_w = 80.0f0, height = 30.0f0); end_container!(ui_bc)
    end_frame!(ui_bc, list_bc)
    tr_bc = widget_rect(ui_bc, bc_tgt)
    inp_bc.mouse_x = tr_bc.x + 10.0f0; inp_bc.mouse_y = tr_bc.y + 10.0f0; inp_bc.mouse_right_clicked = true
    begin_frame!(ui_bc, vp, 0.016f0)
    begin_vstack!(ui_bc); ui_button!(ui_bc, bc_tgt, "T"; min_w = 80.0f0, height = 30.0f0); end_container!(ui_bc)
    if begin_context_menu!(ui_bc, bc_m, bc_tgt)
        ui_bc.overlays.ctx_chain.open_sub_ids[1] = Strata._scoped_id(ui_bc, bc_s)
        @test begin_submenu!(ui_bc, bc_s, "Sub")
        @test_throws ErrorException end_context_menu!(ui_bc)
    end
    end_frame!(ui_bc, list_bc)
    @test Strata._menu_open_sub_count(ui_bc.overlays.ctx_chain) == Int32(0)
    @test all(==(WIDGET_ID_NONE), ui_bc.overlays.ctx_chain.open_sub_ids)
    reset_frame_input!(inp_bc)
    begin_frame!(ui_bc, vp, 0.016f0)
    begin_vstack!(ui_bc); ui_button!(ui_bc, bc_tgt, "T"; min_w = 80.0f0, height = 30.0f0); end_container!(ui_bc)
    if begin_context_menu!(ui_bc, bc_m, bc_tgt)
        @test !begin_submenu!(ui_bc, bc_s, "Sub")
        end_context_menu!(ui_bc)
    end
    end_frame!(ui_bc, list_bc)
    @test length(_overlay_dropdown_rects(ui_bc)) == 1

    # Mid-menu exception before end_submenu!/end_menu! -> begin_frame! clears stale submenu
    begin_frame!(ui_bal, vp, 0.016f0)
    begin_menu_bar!(ui_bal)
    if begin_menu!(ui_bal, widget_id("bal_m"), "File")
        ui_bal.overlays.bar_chain.open_sub_ids[1] = Strata._scoped_id(ui_bal, widget_id("bal_s"))
        @test begin_submenu!(ui_bal, widget_id("bal_s"), "Sub")
        # Simulate user callback throwing without calling end_submenu! or end_menu!
    end
    begin_frame!(ui_bal, vp, 0.016f0)
    @test Strata._menu_open_sub_count(ui_bal.overlays.bar_chain) == Int32(0)
    begin_menu_bar!(ui_bal)
    if begin_menu!(ui_bal, widget_id("bal_m"), "File")
        @test !begin_submenu!(ui_bal, widget_id("bal_s"), "Sub")
        end_menu!(ui_bal)
    end
    end_menu_bar!(ui_bal)
    end_frame!(ui_bal, list_bal)
    @test length(_overlay_dropdown_rects(ui_bal)) == 1

    # 3b. Blocker 2: Menu bar submenu + context menu open together in the same frame survive 0.2s
    inp_dual = InputState()
    ui_dual = UIContext(atlas, inp_dual)
    list_dual = DrawList(4096)
    dm_file = widget_id("dual_file")
    dm_sub = widget_id("dual_sub")
    dc_tgt = widget_id("dual_ctx_tgt")
    dc_menu = widget_id("dual_ctx_m")
    dc_sub = widget_id("dual_ctx_sub")
    bar_r1_clicked = Ref(false)
    bar_r2_clicked = Ref(false)
    ctx_leaf_clicked = Ref(false)
    function run_dual!(u::UIContext, l::DrawList, dt::Float32 = 0.016f0)
        reset!(l)
        begin_frame!(u, vp, dt)
        begin_menu_bar!(u)
        if begin_menu!(u, dm_file, "File"; width = 160.0f0)
            if begin_submenu!(u, dm_sub, "Recent"; width = 150.0f0)
                ui_menu_item!(u, widget_id("dual_r1"), "R1") && (bar_r1_clicked[] = true)
                ui_menu_item!(u, widget_id("dual_r2"), "R2") && (bar_r2_clicked[] = true)
                end_submenu!(u)
            end
            end_menu!(u)
        end
        end_menu_bar!(u)
        begin_vstack!(u; padding = Edges(60.0f0, 20.0f0, 20.0f0, 20.0f0))
        ui_button!(u, dc_tgt, "CtxTarget"; min_w = 100.0f0, height = 32.0f0)
        end_container!(u)
        if begin_context_menu!(u, dc_menu, dc_tgt; width = 160.0f0)
            ui_menu_item!(u, widget_id("dual_c0"), "CtxLeaf") && (ctx_leaf_clicked[] = true)
            if begin_submenu!(u, dc_sub, "CtxSub"; width = 150.0f0)
                ui_menu_item!(u, widget_id("dual_c1"), "C1")
                end_submenu!(u)
            end
            end_context_menu!(u)
        end
        end_frame!(u, l)
        return nothing
    end
    run_dual!(ui_dual, list_dual)
    dfr = widget_rect(ui_dual, dm_file)
    dtr = widget_rect(ui_dual, dc_tgt)
    inp_dual.mouse_x = dfr.x + 10.0f0; inp_dual.mouse_y = dfr.y + 10.0f0; inp_dual.mouse_clicked = true
    run_dual!(ui_dual, list_dual)
    reset_frame_input!(inp_dual)
    inp_dual.last_key = KEY_DOWN; run_dual!(ui_dual, list_dual)
    inp_dual.last_key = KEY_RIGHT; run_dual!(ui_dual, list_dual)
    reset_frame_input!(inp_dual)
    @test length(_overlay_dropdown_rects(ui_dual)) == 2 # bar root + bar submenu
    # Open context menu while bar submenu is open
    inp_dual.mouse_x = dtr.x + 10.0f0; inp_dual.mouse_y = dtr.y + 10.0f0; inp_dual.mouse_right_clicked = true
    run_dual!(ui_dual, list_dual)
    reset_frame_input!(inp_dual)
    @test length(_overlay_dropdown_rects(ui_dual)) == 3 # bar(2) + ctx(1)
    # Move pointer inside bar submenu and step 0.2s total: both popups survive
    bar_sub_r = _overlay_dropdown_rects(ui_dual)[2]
    inp_dual.mouse_x = bar_sub_r.x + 20.0f0; inp_dual.mouse_y = bar_sub_r.y + 15.0f0
    run_dual!(ui_dual, list_dual, 0.10f0)
    run_dual!(ui_dual, list_dual, 0.10f0)
    @test length(_overlay_dropdown_rects(ui_dual)) == 3
    @test ui_dual.overlays.menu_bar_open_id == Strata._scoped_id(ui_dual, dm_file)
    @test ui_dual.overlays.ctx_menu_emitted == true
    @test ui_dual.overlays.bar_chain.open_sub_ids[1] == Strata._scoped_id(ui_dual, dm_sub)
    @test ui_dual.overlays.ctx_chain.open_sub_ids[1] == WIDGET_ID_NONE
    @test ui_dual.overlays.ctx_chain.sub_close_s == 0.0f0
    @test (@allocated run_dual!(ui_dual, list_dual, 0.016f0)) == 0
    # CR2 Blocker: when both menus are open, KEY_DOWN and KEY_RETURN target ONLY the topmost context menu
    bar_sub_sid = Strata._scoped_id(ui_dual, dm_sub)
    bar_sub_drop_id = Strata._scoped_id(ui_dual, widget_id(Int32(78), bar_sub_sid))
    bar_sub_slot = Strata.state_find_slot(ui_dual.store, bar_sub_drop_id)
    @test bar_sub_slot > Int32(0)
    @test Int32(round(ui_dual.store.entries[bar_sub_slot].drag_offset)) == Int32(1)
    inp_dual.last_key = KEY_DOWN
    run_dual!(ui_dual, list_dual, 0.016f0)
    reset_frame_input!(inp_dual)
    @test Int32(round(ui_dual.store.entries[bar_sub_slot].drag_offset)) == Int32(1)
    @test ui_dual.overlays.items[ui_dual.overlays.count].kind == OVERLAY_DROPDOWN
    @test ui_dual.overlays.items[ui_dual.overlays.count].hovered == Int32(1)
    inp_dual.last_key = KEY_RETURN
    run_dual!(ui_dual, list_dual, 0.016f0)
    reset_frame_input!(inp_dual)
    @test ctx_leaf_clicked[] == true
    @test !bar_r1_clicked[] && !bar_r2_clicked[]
    @test ui_dual.overlays.menu_bar_open_id == Strata._scoped_id(ui_dual, dm_file)
    @test length(_overlay_dropdown_rects(ui_dual)) == 2

    # Note 7: Right-click context target + KEY_DOWN / KEY_RETURN in the SAME frame
    # must NOT move bar submenu kb_idx or double-act on bar/context items
    bar_r1_clicked[] = false; bar_r2_clicked[] = false; ctx_leaf_clicked[] = false
    inp_dual.mouse_x = dtr.x + 10.0f0; inp_dual.mouse_y = dtr.y + 10.0f0
    inp_dual.mouse_right_clicked = true
    inp_dual.last_key = KEY_DOWN
    run_dual!(ui_dual, list_dual, 0.016f0)
    reset_frame_input!(inp_dual)
    @test Int32(round(ui_dual.store.entries[bar_sub_slot].drag_offset)) == Int32(1)
    @test !bar_r1_clicked[] && !bar_r2_clicked[] && !ctx_leaf_clicked[]
    @test length(_overlay_dropdown_rects(ui_dual)) == 3

    # Close context menu, then right-click + KEY_RETURN in the SAME frame
    inp_dual.last_key = KEY_ESCAPE
    run_dual!(ui_dual, list_dual, 0.016f0)
    reset_frame_input!(inp_dual)
    @test length(_overlay_dropdown_rects(ui_dual)) == 2
    inp_dual.mouse_x = dtr.x + 10.0f0; inp_dual.mouse_y = dtr.y + 10.0f0
    inp_dual.mouse_right_clicked = true
    inp_dual.last_key = KEY_RETURN
    run_dual!(ui_dual, list_dual, 0.016f0)
    reset_frame_input!(inp_dual)
    @test Int32(round(ui_dual.store.entries[bar_sub_slot].drag_offset)) == Int32(1)
    @test !bar_r1_clicked[] && !bar_r2_clicked[] && !ctx_leaf_clicked[]
    @test ui_dual.overlays.menu_bar_open_id == Strata._scoped_id(ui_dual, dm_file)
    @test length(_overlay_dropdown_rects(ui_dual)) == 3

    # CR5 Note 1: Right-click OUTSIDE context target (opens NO context menu) + KEY_DOWN/KEY_ESCAPE
    # in the SAME frame must still reach the open menu bar / submenu
    inp_dual.last_key = KEY_ESCAPE
    run_dual!(ui_dual, list_dual, 0.016f0)
    reset_frame_input!(inp_dual)
    @test !ui_dual.overlays.ctx_menu_emitted
    @test length(_overlay_dropdown_rects(ui_dual)) == 2

    inp_dual.mouse_x = 550.0f0; inp_dual.mouse_y = 350.0f0
    inp_dual.mouse_right_clicked = true
    inp_dual.last_key = KEY_DOWN
    run_dual!(ui_dual, list_dual, 0.016f0)
    reset_frame_input!(inp_dual)
    @test !ui_dual.overlays.ctx_menu_emitted
    @test Int32(round(ui_dual.store.entries[bar_sub_slot].drag_offset)) == Int32(2)

    inp_dual.mouse_x = 550.0f0; inp_dual.mouse_y = 350.0f0
    inp_dual.mouse_right_clicked = true
    inp_dual.last_key = KEY_ESCAPE
    run_dual!(ui_dual, list_dual, 0.016f0)
    reset_frame_input!(inp_dual)
    @test !ui_dual.overlays.ctx_menu_emitted
    @test length(_overlay_dropdown_rects(ui_dual)) == 1

    # 3c. Blocker 4: Icon drawing and exact check-mark command counts
    function _run_single_item_menu!(icon::IconKind, checkable::Bool, checked::Bool)
        inp_i = InputState()
        ui_i = UIContext(atlas, inp_i)
        list_i = DrawList(2048)
        m_id = widget_id("iso_m")
        it_id = widget_id("iso_it")
        fn = () -> begin
            reset!(list_i)
            begin_frame!(ui_i, vp, 0.016f0)
            begin_menu_bar!(ui_i)
            if begin_menu!(ui_i, m_id, "M"; width = 180.0f0)
                ui_menu_item!(ui_i, it_id, "Item"; icon = icon, checkable = checkable, checked = checked)
                end_menu!(ui_i)
            end
            end_menu_bar!(ui_i)
            end_frame!(ui_i, list_i)
        end
        fn()
        mr = widget_rect(ui_i, m_id)
        inp_i.mouse_x = mr.x + 10.0f0; inp_i.mouse_y = mr.y + 10.0f0; inp_i.mouse_clicked = true
        fn()
        reset_frame_input!(inp_i)
        inp_i.mouse_x = 750.0f0; inp_i.mouse_y = 550.0f0 # off all rows
        fn()
        return list_i
    end

    ref_folder = DrawList(64)
    draw_icon!(ref_folder, ICON_FOLDER, 0.0f0, 0.0f0, 14.0f0, ColorRGBA(0xffffffff))
    @test ref_folder.count > Int32(0)
    list_plain = _run_single_item_menu!(ICON_NONE, false, false)
    list_folder = _run_single_item_menu!(ICON_FOLDER, false, false)
    @test Int(list_folder.count) - Int(list_plain.count) == Int(ref_folder.count)

    ref_check = DrawList(64)
    draw_icon!(ref_check, ICON_CHECK, 0.0f0, 0.0f0, 14.0f0, ColorRGBA(0xffffffff))
    @test ref_check.count > Int32(0)
    list_chk_off = _run_single_item_menu!(ICON_NONE, true, false)
    list_chk_on = _run_single_item_menu!(ICON_NONE, true, true)
    line_cnt_plain = count(i -> list_plain.commands[i].kind == Strata.CMD_STROKE_LINE, 1:Int(list_plain.count))
    line_cnt_off = count(i -> list_chk_off.commands[i].kind == Strata.CMD_STROKE_LINE, 1:Int(list_chk_off.count))
    line_cnt_on = count(i -> list_chk_on.commands[i].kind == Strata.CMD_STROKE_LINE, 1:Int(list_chk_on.count))
    @test line_cnt_off == line_cnt_plain
    @test line_cnt_on - line_cnt_off == Int(ref_check.count)
    @test Int(list_chk_on.count) - Int(list_chk_off.count) == Int(ref_check.count)

    # 3c. Full-width row hit-testing (2px gutter) & top/bottom padding dismiss (Note 1)
    @testset "Full-width row hit and padding dismiss" begin
        inp_p = InputState()
        ui_p = UIContext(atlas, inp_p)
        list_p = DrawList(4096)
        bar_clicked = Ref(false)
        ctx_clicked = Ref(false)
        m_p = widget_id("pad_m")
        it_p = widget_id("pad_it")
        ctx_t = widget_id("pad_ctx_tgt")
        ctx_m = widget_id("pad_ctx_m")
        ctx_it = widget_id("pad_ctx_it")

        run_pad_bar! = () -> begin
            reset!(list_p)
            begin_frame!(ui_p, vp, 0.016f0)
            begin_menu_bar!(ui_p)
            if begin_menu!(ui_p, m_p, "File"; width = 180.0f0)
                ui_menu_item!(ui_p, it_p, "Open") && (bar_clicked[] = true)
                end_menu!(ui_p)
            end
            end_menu_bar!(ui_p)
            end_frame!(ui_p, list_p)
        end

        open_pad_bar! = () -> begin
            bar_clicked[] = false
            reset_frame_input!(inp_p)
            run_pad_bar!()
            mr = widget_rect(ui_p, m_p)
            inp_p.mouse_x = mr.x + 10.0f0; inp_p.mouse_y = mr.y + 10.0f0; inp_p.mouse_clicked = true
            run_pad_bar!()
            reset_frame_input!(inp_p)
            run_pad_bar!()
            return _overlay_dropdown_rects(ui_p)[1]
        end

        # Left 2px gutter activates enabled row and closes menu
        rr = open_pad_bar!()
        inp_p.mouse_x = rr.x + 1.5f0; inp_p.mouse_y = rr.y + 15.0f0; inp_p.mouse_clicked = true
        run_pad_bar!()
        @test bar_clicked[]
        @test ui_p.overlays.menu_bar_open_id == WIDGET_ID_NONE

        # Right 2px gutter activates enabled row and closes menu
        rr = open_pad_bar!()
        inp_p.mouse_x = rr.x + rr.w - 1.5f0; inp_p.mouse_y = rr.y + 15.0f0; inp_p.mouse_clicked = true
        run_pad_bar!()
        @test bar_clicked[]
        @test ui_p.overlays.menu_bar_open_id == WIDGET_ID_NONE

        # Top 2px padding dismisses menu without activating item
        rr = open_pad_bar!()
        inp_p.mouse_x = rr.x + 20.0f0; inp_p.mouse_y = rr.y + 1.5f0; inp_p.mouse_clicked = true
        run_pad_bar!()
        @test !bar_clicked[]
        @test ui_p.overlays.menu_bar_open_id == WIDGET_ID_NONE

        # Bottom 2px padding dismisses menu without activating item
        rr = open_pad_bar!()
        inp_p.mouse_x = rr.x + 20.0f0; inp_p.mouse_y = rr.y + rr.h - 1.5f0; inp_p.mouse_clicked = true
        run_pad_bar!()
        @test !bar_clicked[]
        @test ui_p.overlays.menu_bar_open_id == WIDGET_ID_NONE

        # Context menu: left/right gutter activates, top/bottom padding dismisses
        run_pad_ctx! = () -> begin
            reset!(list_p)
            begin_frame!(ui_p, vp, 0.016f0)
            begin_vstack!(ui_p; padding = Edges(20.0f0))
            ui_button!(ui_p, ctx_t, "Target"; min_w = 100.0f0, height = 30.0f0)
            end_container!(ui_p)
            if begin_context_menu!(ui_p, ctx_m, ctx_t; width = 180.0f0)
                ui_menu_item!(ui_p, ctx_it, "Action") && (ctx_clicked[] = true)
                end_context_menu!(ui_p)
            end
            end_frame!(ui_p, list_p)
        end

        open_pad_ctx! = () -> begin
            ctx_clicked[] = false
            reset_frame_input!(inp_p)
            run_pad_ctx!()
            tr = widget_rect(ui_p, ctx_t)
            inp_p.mouse_x = tr.x + 10.0f0; inp_p.mouse_y = tr.y + 10.0f0; inp_p.mouse_right_clicked = true
            run_pad_ctx!()
            reset_frame_input!(inp_p)
            run_pad_ctx!()
            return _overlay_dropdown_rects(ui_p)[1]
        end

        cr = open_pad_ctx!()
        inp_p.mouse_x = cr.x + 1.5f0; inp_p.mouse_y = cr.y + 15.0f0; inp_p.mouse_clicked = true
        run_pad_ctx!()
        @test ctx_clicked[]
        reset_frame_input!(inp_p)
        run_pad_ctx!()
        @test isempty(_overlay_dropdown_rects(ui_p))

        cr = open_pad_ctx!()
        inp_p.mouse_x = cr.x + 20.0f0; inp_p.mouse_y = cr.y + 1.5f0; inp_p.mouse_clicked = true
        run_pad_ctx!()
        @test !ctx_clicked[]
        reset_frame_input!(inp_p)
        run_pad_ctx!()
        @test isempty(_overlay_dropdown_rects(ui_p))
    end

    # 3d. Over-capacity menus (40 items and 140 items with long labels) stay 0 B/frame (Note 4)
    @testset "Large menu capacities and 0 B/frame" begin
        inp_lg = InputState()
        ui_lg = UIContext(atlas, inp_lg)
        list_lg = DrawList(8192)
        m_lg = widget_id("lg_m")
        ids_40 = [widget_id("lg_it", widget_id(Int32(i))) for i in 1:40]
        labels_40 = ["Long Menu Item Label Number $(lpad(i, 2, '0')) -- Extra Width" for i in 1:40]

        run_lg40! = (u, l) -> begin
            reset!(l)
            begin_frame!(u, vp, 0.016f0)
            begin_menu_bar!(u)
            if begin_menu!(u, m_lg, "Large40"; width = 260.0f0)
                @inbounds for i in 1:40
                    ui_menu_item!(u, ids_40[i], labels_40[i])
                end
                end_menu!(u)
            end
            end_menu_bar!(u)
            end_frame!(u, l)
            return nothing
        end

        run_lg40!(ui_lg, list_lg)
        ui_lg.overlays.menu_bar_open_id = Strata._scoped_id(ui_lg, m_lg)
        for _ in 1:3
            run_lg40!(ui_lg, list_lg)
        end
        @test length(ui_lg.overlays.menu_stack[1].labels) == Strata.MENU_LEVEL_INIT_CAP
        @test (@allocated run_lg40!(ui_lg, list_lg)) == 0

        # Also test > old str_cap (140 items) steady-state 0 B/frame
        ids_140 = [widget_id("lg140_it", widget_id(Int32(i))) for i in 1:140]
        labels_140 = ["Item $(lpad(i, 3, '0')) Long Description" for i in 1:140]
        m_lg2 = widget_id("lg_m2")
        run_lg140! = (u, l) -> begin
            reset!(l)
            begin_frame!(u, vp, 0.016f0)
            begin_menu_bar!(u)
            if begin_menu!(u, m_lg2, "Large140"; width = 260.0f0)
                @inbounds for i in 1:140
                    ui_menu_item!(u, ids_140[i], labels_140[i])
                end
                end_menu!(u)
            end
            end_menu_bar!(u)
            end_frame!(u, l)
            return nothing
        end
        ui_lg.overlays.menu_bar_open_id = Strata._scoped_id(ui_lg, m_lg2)
        for _ in 1:4
            run_lg140!(ui_lg, list_lg)
        end
        @test (@allocated run_lg140!(ui_lg, list_lg)) == 0

        # CR5 Note 3: Prove initial capacity (64 / 256) on the FIRST frame exceeding
        # the old caps (32 / 128) after small-menu warmup: 0 B/frame and no resize!
        inp_cap = InputState()
        ui_cap = UIContext(atlas, inp_cap)
        list_cap = DrawList(8192)
        init_lvl_cap = length(ui_cap.overlays.menu_stack[1].labels)
        init_str_cap = length(ui_cap.overlays.strings)
        @test init_lvl_cap == 64
        @test init_str_cap == 256

        m_cap1 = widget_id("cap_m1")
        ids_cap50 = [widget_id("cap_it", widget_id(Int32(i))) for i in 1:50]
        labels_cap50 = ["Cap Item $(lpad(i, 2, '0'))" for i in 1:50]
        run_cap_n! = (u, l, n::Int) -> begin
            reset!(l)
            begin_frame!(u, vp, 0.016f0)
            begin_menu_bar!(u)
            if begin_menu!(u, m_cap1, "Cap1"; width = 220.0f0)
                @inbounds for i in 1:n
                    ui_menu_item!(u, ids_cap50[i], labels_cap50[i])
                end
                end_menu!(u)
            end
            end_menu_bar!(u)
            end_frame!(u, l)
            return nothing
        end
        run_cap_n!(ui_cap, list_cap, 4)
        ui_cap.overlays.menu_bar_open_id = Strata._scoped_id(ui_cap, m_cap1)
        run_cap_n!(ui_cap, list_cap, 4)
        run_cap_n!(ui_cap, list_cap, 4)
        # First frame with 40 items (> old cap 32, <= 64): must not allocate or resize
        @test (@allocated run_cap_n!(ui_cap, list_cap, 40)) == 0
        @test length(ui_cap.overlays.menu_stack[1].labels) == init_lvl_cap

        # 3-level chain: 50 strings per level = 150 total strings (> old str_cap 128, <= 256)
        m_cap2 = widget_id("cap_m2")
        sub_cap1 = widget_id("cap_sub1")
        sub_cap2 = widget_id("cap_sub2")
        ids_s1 = [widget_id("cap_s1", widget_id(Int32(i))) for i in 1:50]
        ids_s2 = [widget_id("cap_s2", widget_id(Int32(i))) for i in 1:50]
        ids_s3 = [widget_id("cap_s3", widget_id(Int32(i))) for i in 1:50]
        run_cap_chain! = (u, l, per_lvl::Int) -> begin
            reset!(l)
            begin_frame!(u, vp, 0.016f0)
            begin_menu_bar!(u)
            if begin_menu!(u, m_cap2, "CapChain"; width = 220.0f0)
                @inbounds for i in 1:(per_lvl - 1)
                    ui_menu_item!(u, ids_s1[i], labels_cap50[i])
                end
                if begin_submenu!(u, sub_cap1, "Sub1")
                    @inbounds for i in 1:(per_lvl - 1)
                        ui_menu_item!(u, ids_s2[i], labels_cap50[i])
                    end
                    if begin_submenu!(u, sub_cap2, "Sub2")
                        @inbounds for i in 1:per_lvl
                            ui_menu_item!(u, ids_s3[i], labels_cap50[i])
                        end
                        end_submenu!(u)
                    end
                    end_submenu!(u)
                end
                end_menu!(u)
            end
            end_menu_bar!(u)
            end_frame!(u, l)
            return nothing
        end
        run_cap_chain!(ui_cap, list_cap, 2)
        ui_cap.overlays.menu_bar_open_id = Strata._scoped_id(ui_cap, m_cap2)
        ui_cap.overlays.bar_chain.open_sub_ids[1] = Strata._scoped_id(ui_cap, sub_cap1)
        ui_cap.overlays.bar_chain.open_sub_ids[2] = Strata._scoped_id(ui_cap, sub_cap2)
        run_cap_chain!(ui_cap, list_cap, 2)
        run_cap_chain!(ui_cap, list_cap, 2)
        # First frame with 150 total strings (> old str_cap 128, <= 256): 0 B and no resize
        @test (@allocated run_cap_chain!(ui_cap, list_cap, 50)) == 0
        @test length(ui_cap.overlays.strings) == init_str_cap
        for d in 1:3
            @test length(ui_cap.overlays.menu_stack[d].labels) == init_lvl_cap
        end

        # Context-menu target capacity (CTX_TARGET_INIT_CAP = 64):
        # First frame recording 40 targets (> old cap 32, <= 64) after small warmup must be 0 B and not resize.
        ui_ctx_cap = UIContext(atlas, InputState())
        list_ctx_cap = DrawList(4096)
        @test length(ui_ctx_cap.overlays.ctx_target_ids) == 64
        @test length(ui_ctx_cap.overlays.prev_ctx_target_ids) == 64
        ctx_mids = [widget_id("ctx_cap_m", widget_id(Int32(i))) for i in 1:70]
        ctx_tids = [widget_id("ctx_cap_t", widget_id(Int32(i))) for i in 1:70]
        run_ctx_targets! = (u, l, n::Int) -> begin
            reset!(l)
            begin_frame!(u, vp, 0.016f0)
            @inbounds for i in 1:n
                if begin_context_menu!(u, ctx_mids[i], ctx_tids[i])
                    end_context_menu!(u)
                end
            end
            end_frame!(u, l)
            return nothing
        end
        for _ in 1:3
            run_ctx_targets!(ui_ctx_cap, list_ctx_cap, 4)
        end
        @test (@allocated run_ctx_targets!(ui_ctx_cap, list_ctx_cap, 40)) == 0
        @test length(ui_ctx_cap.overlays.ctx_target_ids) == 64
        @test length(ui_ctx_cap.overlays.prev_ctx_target_ids) == 64
        @test ui_ctx_cap.overlays.ctx_target_count == Int32(40)
        @test ui_ctx_cap.overlays.prev_ctx_target_count == Int32(40)

        # Growth fallback beyond 64 targets still works and settles back to 0 B/frame
        run_ctx_targets!(ui_ctx_cap, list_ctx_cap, 70)
        @test ui_ctx_cap.overlays.ctx_target_count == Int32(70)
        @test ui_ctx_cap.overlays.prev_ctx_target_count == Int32(70)
        @test length(ui_ctx_cap.overlays.ctx_target_ids) >= 70
        @test length(ui_ctx_cap.overlays.prev_ctx_target_ids) >= 70
        run_ctx_targets!(ui_ctx_cap, list_ctx_cap, 70)
        @test (@allocated run_ctx_targets!(ui_ctx_cap, list_ctx_cap, 70)) == 0
    end

    # 3e. Disabled and hovered rich-item colors (Note 5)
    @testset "Disabled _dim_disabled and hovered _contrast_on colors" begin
        col_atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        lth = light_theme()
        hov_fg = Strata._contrast_on(lth.accent, lth.text)
        @test hov_fg != lth.text # light_theme accent needs light contrast foreground

        function _run_color_menu(th, hover_row::Bool; plain::Bool = false,
                                 icon::IconKind = ICON_NONE, checkable::Bool = false,
                                 checked::Bool = false, disabled::Bool = false)
            inp_c = InputState()
            ui_c = UIContext(col_atlas, inp_c; theme = th)
            list_c = DrawList(4096)
            m_c = widget_id("col_m")
            it_c = widget_id("col_it")
            fn_c = () -> begin
                reset!(list_c)
                begin_frame!(ui_c, vp, 0.016f0)
                begin_menu_bar!(ui_c)
                if begin_menu!(ui_c, m_c, "M"; width = 180.0f0)
                    if plain
                        ui_menu_item!(ui_c, it_c, "Item")
                    else
                        ui_menu_item!(ui_c, it_c, "Item"; icon = icon, checkable = checkable,
                                      checked = checked, disabled = disabled)
                    end
                    end_menu!(ui_c)
                end
                end_menu_bar!(ui_c)
                end_frame!(ui_c, list_c)
            end
            fn_c()
            mr = widget_rect(ui_c, m_c)
            inp_c.mouse_x = mr.x + 10.0f0; inp_c.mouse_y = mr.y + 10.0f0; inp_c.mouse_clicked = true
            fn_c()
            reset_frame_input!(inp_c)
            fn_c()
            if hover_row
                rr = _overlay_dropdown_rects(ui_c)[1]
                inp_c.mouse_x = rr.x + 20.0f0; inp_c.mouse_y = rr.y + 15.0f0
                fn_c()
            else
                inp_c.mouse_x = 750.0f0; inp_c.mouse_y = 550.0f0
                fn_c()
            end
            return list_c
        end

        # Disabled item uses _dim_disabled(theme.text, true)
        dim_expected = Strata._dim_disabled(lth.text, true)
        list_dis = _run_color_menu(lth, false; disabled = true)
        dis_glyphs = [list_dis.commands[i].color for i in 1:Int(list_dis.count)
                      if list_dis.commands[i].kind == Strata.CMD_SDF_GLYPH]
        @test dim_expected in dis_glyphs

        # Hovered checkable+checked item uses _contrast_on for check mark and label
        list_chk = _run_color_menu(lth, true; checkable = true, checked = true)
        chk_lines = [list_chk.commands[i].color for i in 1:Int(list_chk.count)
                     if list_chk.commands[i].kind == Strata.CMD_STROKE_LINE]
        chk_glyphs = [list_chk.commands[i].color for i in 1:Int(list_chk.count)
                      if list_chk.commands[i].kind == Strata.CMD_SDF_GLYPH]
        @test hov_fg in chk_lines
        @test hov_fg in chk_glyphs

        # Hovered icon item uses _contrast_on for label
        list_ico = _run_color_menu(lth, true; icon = ICON_FOLDER)
        ico_glyphs = [list_ico.commands[i].color for i in 1:Int(list_ico.count)
                      if list_ico.commands[i].kind == Strata.CMD_SDF_GLYPH]
        @test hov_fg in ico_glyphs

        # Hovered plain old-API item still draws theme.text (byte-identical to fae5ddc)
        list_plain_hov = _run_color_menu(lth, true; plain = true)
        plain_glyphs = [list_plain_hov.commands[i].color for i in 1:Int(list_plain_hov.count)
                        if list_plain_hov.commands[i].kind == Strata.CMD_SDF_GLYPH]
        @test lth.text in plain_glyphs
        @test !(hov_fg in plain_glyphs)
    end

    # 3f. Focused ui_text_input! + open context menu captures KEY_LEFT/KEY_RIGHT (Note 8)
    @testset "Text input LEFT/RIGHT gated while context menu open" begin
        inp_ti = InputState()
        ui_ti = UIContext(atlas, inp_ti)
        list_ti = DrawList(2048)
        tb_ti = TextBuffer("hello")
        ti_id = widget_id("ti_ctx_gate")
        run_ti! = () -> begin
            reset!(list_ti)
            begin_frame!(ui_ti, vp, 0.016f0)
            begin_vstack!(ui_ti; padding = Edges(20.0f0))
            ui_text_input!(ui_ti, ti_id, tb_ti; width = 200.0f0, height = 30.0f0)
            end_container!(ui_ti)
            end_frame!(ui_ti, list_ti)
        end
        run_ti!()
        tr = widget_rect(ui_ti, ti_id)
        inp_ti.mouse_x = tr.x + 10.0f0; inp_ti.mouse_y = tr.y + 10.0f0; inp_ti.mouse_clicked = true
        run_ti!()
        reset_frame_input!(inp_ti)
        @test is_focused(ui_ti, ti_id)
        tb_ti.cursor = Int32(3)

        # Open context menu via right-click
        inp_ti.mouse_x = tr.x + 10.0f0; inp_ti.mouse_y = tr.y + 10.0f0; inp_ti.mouse_right_clicked = true
        run_ti!()
        reset_frame_input!(inp_ti)
        @test ui_ti.overlays.ctx_menu_emitted

        # KEY_LEFT / KEY_RIGHT must NOT move text input caret while context menu is open
        inp_ti.last_key = KEY_LEFT
        run_ti!()
        @test tb_ti.cursor == Int32(3)
        inp_ti.last_key = KEY_RIGHT
        run_ti!()
        @test tb_ti.cursor == Int32(3)

        # Close menu via Escape, then KEY_LEFT and KEY_RIGHT move caret again
        inp_ti.last_key = KEY_ESCAPE
        run_ti!()
        reset_frame_input!(inp_ti)
        @test !ui_ti.overlays.ctx_menu_emitted
        @test is_focused(ui_ti, ti_id)

        inp_ti.last_key = KEY_LEFT
        run_ti!()
        @test tb_ti.cursor == Int32(2)
        inp_ti.last_key = KEY_RIGHT
        run_ti!()
        @test tb_ti.cursor == Int32(3)

        # CR5 Note 1: Right-click OUTSIDE text input (opens NO menu) + KEY_LEFT/KEY_RIGHT
        # in the SAME frame still moves caret; right-click ON text input + KEY_LEFT blocks it
        inp_ti.mouse_x = tr.x + tr.w + 50.0f0; inp_ti.mouse_y = tr.y + tr.h + 50.0f0
        inp_ti.mouse_right_clicked = true
        inp_ti.last_key = KEY_LEFT
        run_ti!()
        reset_frame_input!(inp_ti)
        @test !ui_ti.overlays.ctx_menu_emitted
        @test tb_ti.cursor == Int32(2)

        inp_ti.mouse_x = tr.x + tr.w + 50.0f0; inp_ti.mouse_y = tr.y + tr.h + 50.0f0
        inp_ti.mouse_right_clicked = true
        inp_ti.last_key = KEY_RIGHT
        run_ti!()
        reset_frame_input!(inp_ti)
        @test !ui_ti.overlays.ctx_menu_emitted
        @test tb_ti.cursor == Int32(3)

        inp_ti.mouse_x = tr.x + 10.0f0; inp_ti.mouse_y = tr.y + 10.0f0
        inp_ti.mouse_right_clicked = true
        inp_ti.last_key = KEY_LEFT
        run_ti!()
        reset_frame_input!(inp_ti)
        @test ui_ti.overlays.ctx_menu_emitted
        @test tb_ti.cursor == Int32(3)
    end

    # 4. Zero dynamic dispatch audit for new/updated menu APIs
    assert_zero_dynamic_dispatch(begin_submenu!, (UIContext, WidgetID, String))
    assert_zero_dynamic_dispatch(end_submenu!, (UIContext,))
    assert_zero_dynamic_dispatch(ui_menu_separator!, (UIContext,))
    assert_zero_dynamic_dispatch(ui_menu_item!, (UIContext, WidgetID, String))
    assert_zero_dynamic_dispatch(Strata._menu_first_navigable, (Strata.MenuLevel, Int))
    assert_zero_dynamic_dispatch(Strata._menu_kb_step_down!, (Strata.MenuLevel, Strata.MenuChainState, Int))
    assert_zero_dynamic_dispatch(Strata._menu_kb_step_up!, (Strata.MenuLevel, Strata.MenuChainState, Int))
    assert_zero_dynamic_dispatch(Strata._menu_kb_handle_key!, (UIContext, Strata.MenuLevel, Strata.MenuChainState, Int32, Int))
    assert_zero_dynamic_dispatch(Strata._menu_kb_sync_and_store!, (UIContext, Strata.MenuLevel, Int))
    assert_zero_dynamic_dispatch(Strata._menu_finalize_level_kb!, (UIContext, Strata.MenuLevel, Int32, Int32))
    assert_zero_dynamic_dispatch(Strata._menu_click_in_padding, (Strata.MenuChainState, Strata.MenuLevel, Int32, UIContext))
    assert_zero_dynamic_dispatch(Strata._emit_overlay_rich_row!, (DrawList, SDFFontAtlas, Theme, Rect, Float32, Float32, String, String, Strata.MenuItemMeta, Bool, Bool))
    assert_zero_dynamic_dispatch(Strata._overlay_record_ctx_target!, (Strata.OverlayQueue, WidgetID))
    assert_zero_dynamic_dispatch(Strata._overlay_hits_ctx_target, (UIContext, Vec2))
end
