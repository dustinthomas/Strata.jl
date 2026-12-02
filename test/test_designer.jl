using Test
using Strata

@testset "M10-S3: NODE_FREE_CANVAS/ITEM & Visual UI Builder (DesignScene)" begin
    atlas = empty_sdf_atlas()
    inp = InputState()
    ui = UIContext(atlas, inp)
    list = DrawList(4096)

    # 1. NODE_FREE_CANVAS + NODE_FREE_ITEM relative placement + scoped ui_canvas!
    begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
    begin_free_canvas!(ui; id = widget_id("fc"))
    begin_free_item!(ui, 40.0f0, 60.0f0, 150.0f0, 36.0f0)
    ui_button!(ui, widget_id("fb1"), "FreeBtn")
    end_container!(ui)
    end_container!(ui)
    push_id!(ui, "scope_a"); ui_canvas!(ui, widget_id("sc_cvs"); width = 100.0f0, height = 80.0f0); pop_id!(ui)
    end_frame!(ui, list)
    r_fb1 = widget_rect(ui, widget_id("fb1"))
    @test r_fb1.x ≈ 40.0f0 && r_fb1.y ≈ 60.0f0 && r_fb1.w ≈ 150.0f0 && r_fb1.h ≈ 36.0f0
    push_id!(ui, "scope_a"); r_sc, _ = begin_canvas!(ui, list, widget_id("sc_cvs")); end_canvas!(ui, list); pop_id!(ui)
    @test r_sc.w >= 100.0f0 && r_sc.h >= 80.0f0

    # 2. DesignScene CRUD, reparent cycle rejection, undo/redo, Play Mode 0 B/frame
    sc = DesignScene("demo_panel")
    p_id = design_add_node!(sc, Int32(1), DW_PANEL, "ctrl_panel", "Controls"; weight = 1.0f0)
    b_id = design_add_node!(sc, p_id, DW_BUTTON, "run_btn", "Run"; w = 140.0f0, h = 34.0f0)
    s_id = design_add_node!(sc, p_id, DW_SLIDER, "gain", "Gain"; min_val = 0.0f0, max_val = 10.0f0, default_val = 2.5f0)
    fc_id = design_add_node!(sc, Int32(1), DW_FREE_CANVAS, "free_area", "Canvas"; w = 300.0f0, h = 180.0f0, weight = 1.0f0)
    g_id = design_add_node!(sc, fc_id, DW_GAUGE, "p_gauge", "Pressure"; place = PLACE_FREE, rel_x = 24.0f0, rel_y = 20.0f0, w = 150.0f0, h = 120.0f0)
    @test p_id > Int32(1) && b_id > p_id && g_id > fc_id

    # Reparent cycle must be rejected
    @test !design_reparent_node!(sc, p_id, b_id)
    @test design_move_node!(sc, g_id, 48.0f0, 32.0f0, 160.0f0, 130.0f0)

    # Undo/Redo delete
    n_before = length(sc.nodes)
    @test design_delete_node!(sc, s_id)
    @test length(sc.nodes) == n_before - 1
    @test design_undo!(sc)
    @test length(sc.nodes) == n_before
    @test design_redo!(sc)
    @test length(sc.nodes) == n_before - 1
    @test design_undo!(sc)

    # Play Mode 0 B/frame
    sc.play_mode = true
    function _run_play(list, ui, sc)
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
        render_design_scene!(ui, sc; play_mode = true)
        end_frame!(ui, list)
        return nothing
    end
    _run_play(list, ui, sc)
    _run_play(list, ui, sc)
    @test (@allocated _run_play(list, ui, sc)) == 0

    # Edit canvas + click-pick + drag-move + dev_slot! zero overhead when off & empty
    sc.play_mode = false
    function _draw_edit(list, ui, sc)
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
        ui_design_canvas!(ui, list, widget_id("d_cvs"), sc; width = 780.0f0, height = 580.0f0)
        end_frame!(ui, list)
    end
    _draw_edit(list, ui, sc)
    _draw_edit(list, ui, sc)
    gidx = design_find_node(sc, g_id)
    gr = sc.node_rects[gidx]
    inp.mouse_x = gr.x + gr.w * 0.5f0
    inp.mouse_y = gr.y + gr.h * 0.5f0
    inp.mouse_clicked = true; inp.mouse_down = true
    _draw_edit(list, ui, sc)
    inp.mouse_clicked = false
    inp.mouse_x += 32.0f0; inp.mouse_y += 16.0f0
    _draw_edit(list, ui, sc)
    inp.mouse_down = false
    _draw_edit(list, ui, sc)
    @test sc.nodes[gidx].rel_x >= 64.0f0

    @testset "_design_pick_at branch & canvas-click coverage (#75)" begin
        # 1. Real ui_design_canvas! edit-mode click-to-pick (unselected node -> selected)
        bidx = design_find_node(sc, b_id)
        br = sc.node_rects[bidx]
        @test br.w > 0.0f0 && br.h > 0.0f0
        @test sc.selected_id == g_id
        inp.mouse_x = br.x + br.w * 0.5f0
        inp.mouse_y = br.y + br.h * 0.5f0
        inp.mouse_clicked = true; inp.mouse_down = true
        _draw_edit(list, ui, sc)
        inp.mouse_clicked = false; inp.mouse_down = false
        _draw_edit(list, ui, sc)
        @test sc.selected_id == b_id

        # Click back onto g_id's updated rect
        gr2 = sc.node_rects[gidx]
        inp.mouse_x = gr2.x + gr2.w * 0.5f0
        inp.mouse_y = gr2.y + gr2.h * 0.5f0
        inp.mouse_clicked = true; inp.mouse_down = true
        _draw_edit(list, ui, sc)
        inp.mouse_clicked = false; inp.mouse_down = false
        _draw_edit(list, ui, sc)
        @test sc.selected_id == g_id

        # Click outside all node rects in a small canvas scene keeps selection unchanged
        miss_sc = DesignScene("miss_cvs")
        miss_sc.selected_id = Int32(1)
        miss_sc.node_rects[1] = Rect(20.0f0, 20.0f0, 40.0f0, 30.0f0)
        @test Strata._design_pick_at(miss_sc, Vec2(200.0f0, 200.0f0)) == Int32(0)
        @test miss_sc.selected_id == Int32(1)

        # 2. Empty scene
        empty_pick = DesignScene("empty_pick")
        empty!(empty_pick.nodes)
        empty!(empty_pick.node_rects)
        @test Strata._design_pick_at(empty_pick, Vec2(10.0f0, 10.0f0)) == Int32(0)

        # 3. Z-order (reverse scan), exact edges/corners, miss, and degenerate rects over valid nodes
        pick_sc = DesignScene("pick")
        id1 = Int32(1)
        id2 = design_add_node!(pick_sc, id1, DW_BUTTON, "b2", "B2")
        zw_id = design_add_node!(pick_sc, id1, DW_BUTTON, "zw", "ZW")
        zh_id = design_add_node!(pick_sc, id1, DW_BUTTON, "zh", "ZH")
        pick_sc.node_rects[1] = Rect(10.0f0, 10.0f0, 200.0f0, 160.0f0)
        pick_sc.node_rects[2] = Rect(50.0f0, 40.0f0, 80.0f0, 40.0f0)
        pick_sc.node_rects[3] = Rect(150.0f0, 50.0f0, 0.0f0, 60.0f0)   # w == 0 over id1
        pick_sc.node_rects[4] = Rect(140.0f0, 120.0f0, 60.0f0, 0.0f0)  # h == 0 over id1

        @test Strata._design_pick_at(pick_sc, Vec2(80.0f0, 60.0f0)) == id2     # front-most in overlap
        @test Strata._design_pick_at(pick_sc, Vec2(50.0f0, 40.0f0)) == id2     # exact min corner
        @test Strata._design_pick_at(pick_sc, Vec2(130.0f0, 80.0f0)) == id2    # exact max corner
        @test Strata._design_pick_at(pick_sc, Vec2(20.0f0, 20.0f0)) == id1     # underlying node only
        @test Strata._design_pick_at(pick_sc, Vec2(300.0f0, 300.0f0)) == Int32(0) # miss all

        # Degenerate zero-width / zero-height rects must be skipped even when point is on them
        @test Strata._design_pick_at(pick_sc, Vec2(150.0f0, 80.0f0)) == id1
        @test Strata._design_pick_at(pick_sc, Vec2(170.0f0, 120.0f0)) == id1

        # 4. Standalone degenerate rects (zero and negative w/h) with no underlying node
        deg_sc = DesignScene("deg")
        d2 = design_add_node!(deg_sc, Int32(1), DW_BUTTON, "d2", "D2")
        d3 = design_add_node!(deg_sc, Int32(1), DW_BUTTON, "d3", "D3")
        d4 = design_add_node!(deg_sc, Int32(1), DW_BUTTON, "d4", "D4")
        @test d2 > Int32(1) && d3 > d2 && d4 > d3
        deg_sc.node_rects[1] = Rect(10.0f0, 10.0f0, 0.0f0, 50.0f0)
        deg_sc.node_rects[2] = Rect(10.0f0, 10.0f0, 50.0f0, 0.0f0)
        deg_sc.node_rects[3] = Rect(10.0f0, 10.0f0, -5.0f0, 50.0f0)
        deg_sc.node_rects[4] = Rect(10.0f0, 10.0f0, 50.0f0, -5.0f0)
        @test Strata._design_pick_at(deg_sc, Vec2(10.0f0, 30.0f0)) == Int32(0)
        @test Strata._design_pick_at(deg_sc, Vec2(30.0f0, 10.0f0)) == Int32(0)
        @test Strata._design_pick_at(deg_sc, Vec2(8.0f0, 30.0f0)) == Int32(0)
        @test Strata._design_pick_at(deg_sc, Vec2(30.0f0, 8.0f0)) == Int32(0)

        # 5. Zero allocation
        Strata._design_pick_at(pick_sc, Vec2(80.0f0, 60.0f0))
        @test (@allocated Strata._design_pick_at(pick_sc, Vec2(80.0f0, 60.0f0))) == 0
    end

    dev_enable!(ui, false)
    empty_sc = DesignScene("empty")
    @test (@allocated dev_slot!(ui, "slot_x", nothing)) == 0
    @test (@allocated dev_slot!(ui, "slot_x", empty_sc)) == 0

    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(render_design_scene!, (UIContext, DesignScene))
        assert_zero_dynamic_dispatch(dev_slot!, (UIContext, String, DesignScene))
        assert_zero_dynamic_dispatch(Strata._design_pick_at, (DesignScene, Vec2))
    end
end
