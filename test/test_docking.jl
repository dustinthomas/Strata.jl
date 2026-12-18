using Test
using Strata

@testset "M8-S2 & M8-S3: Binary Split-Tree DockSpace & Layout Persistence" begin
    @testset "Split tree, tabs, close/reopen, pop-out & drag-to-dock" begin
        ds = DockSpace()
        id_exp = widget_id("dk_exp")
        id_ed  = widget_id("dk_ed")
        id_prv = widget_id("dk_prv")
        id_ins = widget_id("dk_ins")

        n_ed = dock_add_pane!(ds, id_ed, "Editor")
        n_exp = dock_add_pane!(ds, id_exp, "Explorer"; target_node = n_ed, zone = DOCK_LEFT, ratio = 0.25f0)
        n_ins = dock_add_pane!(ds, id_ins, "Inspector"; target_node = n_ed, zone = DOCK_RIGHT, ratio = 0.70f0)
        n_prv = dock_add_pane!(ds, id_prv, "Preview"; target_node = n_ed, zone = DOCK_CENTER)
        @test n_prv == n_ed

        dock_layout!(ds, Rect(0.0f0, 0.0f0, 1000.0f0, 600.0f0))
        @test dock_pane_visible(ds, id_exp)
        @test dock_pane_visible(ds, id_ed)
        @test dock_pane_visible(ds, id_ins)
        @test !dock_pane_visible(ds, id_prv) # 2nd tab in n_ed

        r_exp = dock_pane_rect(ds, id_exp)
        r_ed  = dock_pane_rect(ds, id_ed)
        r_ins = dock_pane_rect(ds, id_ins)
        @test r_exp.x < r_ed.x < r_ins.x
        @test r_exp.w > 100.0f0 && r_ed.w > 200.0f0 && r_ins.w > 100.0f0

        # Switch tab to Preview by clicking tab 2 in n_ed
        atlas = empty_sdf_atlas()
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(4096)
        ds_id = widget_id("dk_root")

        function _dock_frame(u, l, did, d)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 1000.0f0, 600.0f0), 0.016f0)
            begin_dock_space!(u, did, d)
            if begin_dock_pane!(u, d, id_exp)
                ui_label!(u, "Explorer")
                end_dock_pane!(u)
            end
            if begin_dock_pane!(u, d, id_ed)
                ui_button!(u, widget_id("dk_btn"), "Run")
                end_dock_pane!(u)
            end
            if begin_dock_pane!(u, d, id_prv)
                ui_label!(u, "Preview")
                end_dock_pane!(u)
            end
            if begin_dock_pane!(u, d, id_ins)
                ui_label!(u, "Inspector")
                end_dock_pane!(u)
            end
            end_dock_space!(u)
            end_frame!(u, l)
        end

        _dock_frame(ui, list, ds_id, ds)
        _dock_frame(ui, list, ds_id, ds)
        @test (@allocated _dock_frame(ui, list, ds_id, ds)) == 0

        # Click tab 2 ("Preview") on n_ed
        ned_rect = ds.nodes[n_ed].rect
        tr2 = Strata._dock_tab_rect(ned_rect, ds.tab_bar_h, 2, 2)
        input.mouse_x = tr2.x + 10.0f0; input.mouse_y = tr2.y + 8.0f0
        input.mouse_clicked = true; input.mouse_down = true
        _dock_frame(ui, list, ds_id, ds)
        input.mouse_clicked = false
        @test dock_pane_visible(ds, id_prv) && !dock_pane_visible(ds, id_ed)

        # Drag Preview tab to bottom of n_ed -> splits n_ed vertically
        input.mouse_x = ned_rect.x + ned_rect.w * 0.5f0
        input.mouse_y = ned_rect.y + ned_rect.h - 10.0f0
        _dock_frame(ui, list, ds_id, ds)
        @test ds.drag_active && ds.hover_zone == DOCK_BOTTOM
        input.mouse_down = false
        _dock_frame(ui, list, ds_id, ds)
        @test dock_pane_visible(ds, id_ed) && dock_pane_visible(ds, id_prv)
        @test dock_pane_rect(ds, id_prv).y > dock_pane_rect(ds, id_ed).y

        # Pop-out button click on Inspector leaf -> sets popout_req_id
        nins_rect = ds.nodes[dock_find_pane(ds, id_ins) > 0 ? ds.panes[dock_find_pane(ds, id_ins)].node_idx : Int32(1)].rect
        input.mouse_x = nins_rect.x + nins_rect.w - 34.0f0
        input.mouse_y = nins_rect.y + 10.0f0
        input.mouse_clicked = true
        _dock_frame(ui, list, ds_id, ds)
        input.mouse_clicked = false
        @test dock_popout_requested!(ds) == id_ins

        # Float Inspector & Re-Dock
        pi_ins = dock_find_pane(ds, id_ins)
        dock_set_floating!(ds, pi_ins, true)
        dock_layout!(ds, Rect(0.0f0, 0.0f0, 1000.0f0, 600.0f0))
        @test !dock_pane_visible(ds, id_ins)
        dock_set_floating!(ds, pi_ins, false)
        dock_layout!(ds, Rect(0.0f0, 0.0f0, 1000.0f0, 600.0f0))
        @test dock_pane_visible(ds, id_ins)

        # Split bar drag resize (horizontal & vertical)
        r_exp_before = dock_pane_rect(ds, id_exp)
        sp_h_idx = findfirst(i -> ds.nodes[i].kind == DOCK_NODE_SPLIT_H, 1:Int(ds.node_count))
        @test sp_h_idx !== nothing
        sr_h = Strata._dock_split_bar_rect(ds, ds.nodes[sp_h_idx])
        input.mouse_x = sr_h.x + 2.0f0; input.mouse_y = sr_h.y + 40.0f0
        input.mouse_clicked = true; input.mouse_down = true
        _dock_frame(ui, list, ds_id, ds)
        input.mouse_clicked = false
        input.mouse_x = sr_h.x + 80.0f0
        _dock_frame(ui, list, ds_id, ds)
        input.mouse_down = false
        _dock_frame(ui, list, ds_id, ds)
        @test dock_pane_rect(ds, id_exp).w > r_exp_before.w

        r_ed_before = dock_pane_rect(ds, id_ed)
        sp_v_idx = findfirst(i -> ds.nodes[i].kind == DOCK_NODE_SPLIT_V, 1:Int(ds.node_count))
        @test sp_v_idx !== nothing
        sr_v = Strata._dock_split_bar_rect(ds, ds.nodes[sp_v_idx])
        input.mouse_x = sr_v.x + 20.0f0; input.mouse_y = sr_v.y + 2.0f0
        input.mouse_clicked = true; input.mouse_down = true
        _dock_frame(ui, list, ds_id, ds)
        input.mouse_clicked = false
        input.mouse_y = sr_v.y + 50.0f0
        _dock_frame(ui, list, ds_id, ds)
        input.mouse_down = false
        _dock_frame(ui, list, ds_id, ds)
        @test dock_pane_rect(ds, id_ed).h > r_ed_before.h

        # Close & Reopen pane
        pi_exp = dock_find_pane(ds, id_exp)
        @test dock_close_pane!(ds, pi_exp)
        dock_layout!(ds, Rect(0.0f0, 0.0f0, 1000.0f0, 600.0f0))
        @test !dock_pane_visible(ds, id_exp)
        @test dock_reopen_pane!(ds, pi_exp)
        dock_layout!(ds, Rect(0.0f0, 0.0f0, 1000.0f0, 600.0f0))
        @test dock_pane_visible(ds, id_exp)

        # Zone detection
        @test Strata._dock_detect_zone(Rect(0.0f0, 0.0f0, 200.0f0, 200.0f0), Vec2(10.0f0, 100.0f0)) == DOCK_LEFT
        @test Strata._dock_detect_zone(Rect(0.0f0, 0.0f0, 200.0f0, 200.0f0), Vec2(190.0f0, 100.0f0)) == DOCK_RIGHT
        @test Strata._dock_detect_zone(Rect(0.0f0, 0.0f0, 200.0f0, 200.0f0), Vec2(100.0f0, 10.0f0)) == DOCK_TOP
        @test Strata._dock_detect_zone(Rect(0.0f0, 0.0f0, 200.0f0, 200.0f0), Vec2(100.0f0, 100.0f0)) == DOCK_CENTER

        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(dock_layout!, (DockSpace, Rect))
            assert_zero_dynamic_dispatch(dock_pane_visible, (DockSpace, WidgetID))
            assert_zero_dynamic_dispatch(dock_pane_rect, (DockSpace, WidgetID))
            assert_zero_dynamic_dispatch(begin_dock_pane!, (UIContext, DockSpace, WidgetID))
        end
    end

    @testset "Core layout serialization & INI SettingsStore persistence" begin
        ds1 = DockSpace()
        p1 = widget_id("ser_a"); p2 = widget_id("ser_b"); p3 = widget_id("ser_c")
        n1 = dock_add_pane!(ds1, p1, "A")
        n2 = dock_add_pane!(ds1, p2, "B"; target_node = n1, zone = DOCK_LEFT, ratio = 0.30f0)
        dock_add_pane!(ds1, p3, "C"; target_node = n1, zone = DOCK_BOTTOM, ratio = 0.65f0)
        dock_layout!(ds1, Rect(0.0f0, 0.0f0, 1200.0f0, 800.0f0))

        raw = dock_serialize_layout(ds1)
        @test startswith(raw, "DOCK1;")

        # Malformed strings (including cycles & OOB split children) must fail safely without mutating ds1
        @test !dock_deserialize_layout!(ds1, "GARBAGE")
        @test !dock_deserialize_layout!(ds1, "DOCK1;R=99;N=1:L:0:1;P=")
        @test !dock_deserialize_layout!(ds1, "DOCK1;R=1;N=1:X:0:1;P=")
        @test !dock_deserialize_layout!(ds1, "DOCK1;R=1;N=1:H:0:1:2:500,2:L:1:1;P=$(p1.raw):2:1:1:0")
        @test !dock_deserialize_layout!(ds1, "DOCK1;R=1;N=1:H:0:99:2:500,2:L:1:1;P=$(p1.raw):2:1:1:0")
        @test dock_pane_visible(ds1, p1) && dock_pane_visible(ds1, p2) && dock_pane_visible(ds1, p3)

        # Round-trip into a fresh DockSpace + SettingsStore INI file
        ds2 = DockSpace()
        dock_add_pane!(ds2, p1, "A")
        dock_add_pane!(ds2, p2, "B")
        dock_add_pane!(ds2, p3, "C")

        st = SettingsStore()
        save_dock_layout!(st, ds1)
        mktempdir() do td
            ini_path = joinpath(td, "dock.ini")
            @test settings_save(st, ini_path)
            st2 = SettingsStore()
            @test settings_load!(st2, ini_path)
            @test load_dock_layout!(st2, ds2)
        end
        dock_layout!(ds2, Rect(0.0f0, 0.0f0, 1200.0f0, 800.0f0))
        @test dock_pane_rect(ds2, p1) == dock_pane_rect(ds1, p1)
        @test dock_pane_rect(ds2, p2) == dock_pane_rect(ds1, p2)
        @test dock_pane_rect(ds2, p3) == dock_pane_rect(ds1, p3)
    end
end

@testset "Dock tab density preserves the app's tab height" begin
    ui = UIContext(empty_sdf_atlas(), InputState())
    ds = DockSpace()
    pane = widget_id("density_pane")
    dock_add_pane!(ds, pane, "Details")
    list = DrawList(512)
    for (d, custom, expected) in ((DENSITY_TOUCH, 28f0, 48f0),
                                  (DENSITY_COMPACT, 28f0, 22f0),
                                  (DENSITY_STANDARD, 28f0, 28f0),
                                  (DENSITY_TOUCH, 34f0, 34f0))
        reset!(list)
        ds.tab_bar_h = custom
        set_density!(ui, d)
        begin_frame!(ui, Rect(0f0, 0f0, 480f0, 320f0), 0.016f0)
        begin_dock_space!(ui, widget_id("density_dock"), ds)
        @test dock_pane_rect(ds, pane).y - ds.bounds.y == expected + 1f0
        end_dock_space!(ui)
        end_frame!(ui, list)
        @test ds.tab_bar_h == custom
    end
end
