@testset "OverlayQueue, Dropdown & Form Controls (M1-S5)" begin
    atlas = empty_sdf_atlas()
    vp = Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0)

    @testset "OverlayItem isbits & reverse-Z hit-testing" begin
        @test isbitstype(OverlayItem)
        @test isbitstype(LayoutNode)
        @test isbitstype(WidgetEntry)

        q = OverlayQueue(16, 64)
        id_base = widget_id("ov_base")
        id_pop1 = widget_id("ov_pop1")
        id_pop2 = widget_id("ov_pop2")
        id_mod  = widget_id("ov_mod")

        overlay_begin_frame!(q, Vec2(0.0f0, 0.0f0))
        overlay_push_rect!(q, Z_BASE, id_base, Rect(10.0f0, 10.0f0, 200.0f0, 200.0f0), rgba(10, 10, 10), rgba(50, 50, 50))
        overlay_push_rect!(q, Z_POPUP, id_pop1, Rect(20.0f0, 20.0f0, 100.0f0, 100.0f0), rgba(20, 20, 20), rgba(60, 60, 60))
        overlay_push_rect!(q, Z_POPUP, id_pop2, Rect(40.0f0, 40.0f0, 100.0f0, 100.0f0), rgba(30, 30, 30), rgba(70, 70, 70))
        overlay_end_frame_sync!(q)

        @test overlay_hit_test(q, Vec2(50.0f0, 50.0f0)) == id_pop2 # higher index within Z_POPUP wins
        @test overlay_hit_test(q, Vec2(25.0f0, 25.0f0)) == id_pop1 # Z_POPUP beats Z_BASE
        @test overlay_hit_test(q, Vec2(15.0f0, 15.0f0)) == id_base
        @test overlay_hit_test(q, Vec2(500.0f0, 500.0f0)) == WIDGET_ID_NONE

        overlay_begin_frame!(q, Vec2(50.0f0, 50.0f0))
        @test q.pointer_hit_id == id_pop2
        @test overlay_pointer_captured(q)
        overlay_push_rect!(q, Z_MODAL, id_mod, Rect(0.0f0, 0.0f0, 100.0f0, 100.0f0), rgba(0, 0, 0), rgba(255, 255, 255))
        overlay_end_frame_sync!(q)

        overlay_begin_frame!(q, Vec2(700.0f0, 500.0f0))
        @test q.modal_active
        @test overlay_pointer_captured(q)
    end

    @testset "Dropdown inside clipped ScrollArea escapes clip on Z_POPUP (AC-7)" begin
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(1024)
        fb = Framebuffer(800, 600)
        sc_id = widget_id("sc_dd")
        dd_id = widget_id("dd_test")
        under_btn = widget_id("btn_under")
        opts = ["Alpha", "Beta", "Gamma"]

        function run_dd!(ui, list, sel::Int32)
            under_clicked = false
            begin_frame!(ui, vp, 0.016f0)
            begin_vstack!(ui; padding = Edges(20.0f0), gap = 8.0f0, weight = 1.0f0)
            begin_scroll!(ui, sc_id; height = 70.0f0, width = 240.0f0, weight = 0.0f0)
            sel = ui_dropdown!(ui, dd_id, sel, opts; width = 200.0f0, height = 34.0f0)
            end_scroll!(ui)
            under_clicked = ui_button!(ui, under_btn, "Underneath"; min_w = 200.0f0, height = 40.0f0)
            end_container!(ui)
            end_frame!(ui, list)
            return (sel, under_clicked)
        end

        sel = Int32(1)
        reset!(list); sel, _ = run_dd!(ui, list, sel)
        dd_r = widget_rect(ui, dd_id)
        sc_r = widget_rect(ui, sc_id)
        @test sc_r.h ≈ 70.0f0

        # Click dropdown trigger to open popup
        input.mouse_x = dd_r.x + 20.0f0
        input.mouse_y = dd_r.y + 15.0f0
        input.mouse_clicked = true
        reset!(list); sel, _ = run_dd!(ui, list, sel)
        @test ui.overlays.prev_count == Int32(1)
        pop_r = ui.overlays.prev_items[1].rect
        @test pop_r.y + pop_r.h > sc_r.y + sc_r.h # Popup extends BELOW ScrollArea clip!

        # Verify popup pixels render outside ScrollArea clip on Framebuffer
        clear!(fb, rgba(5, 5, 5))
        execute!(fb, list, atlas)
        bg_px = rgba(5, 5, 5).argb | 0xff000000
        py = Int(floor(pop_r.y + pop_r.h - 10.0f0))
        px_x = Int(floor(pop_r.x + 15.0f0))
        @test fb.pixels[py * 800 + px_x + 1] != bg_px

        # Click option 3 ("Gamma") outside ScrollArea clip; underneath button must NOT fire
        input.mouse_x = pop_r.x + 20.0f0
        input.mouse_y = pop_r.y + 4.0f0 + 2.5f0 * 30.0f0
        input.mouse_clicked = true
        reset!(list); sel, under_clicked = run_dd!(ui, list, sel)
        @test sel == Int32(3)
        @test !under_clicked
        @test is_focused(ui, dd_id)
        @test ui.overlays.prev_count == Int32(0) # closed on selection

        # Re-open and close with Escape (clears input.quit!)
        input.mouse_x = dd_r.x + 20.0f0
        input.mouse_y = dd_r.y + 15.0f0
        input.mouse_clicked = true
        reset!(list); sel, _ = run_dd!(ui, list, sel)
        @test ui.overlays.prev_count == Int32(1)

        input.mouse_clicked = false
        input.last_key = KEY_ESCAPE
        input.quit = true
        reset!(list); sel, _ = run_dd!(ui, list, sel)
        @test !input.quit
        @test ui.overlays.prev_count == Int32(0)

        # Re-open and close with outside click
        input.last_key = Int32(0)
        input.mouse_clicked = true
        reset!(list); sel, _ = run_dd!(ui, list, sel)
        @test ui.overlays.prev_count == Int32(1)
        input.mouse_x = 750.0f0
        input.mouse_y = 550.0f0
        reset!(list); sel, _ = run_dd!(ui, list, sel)
        @test ui.overlays.prev_count == Int32(0)
    end

    @testset "Checkbox, Toggle, Slider, TabBar & Keyboard Focus + 0 B/frame" begin
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(1024)
        chk_id = widget_id("chk_1")
        tog_id = widget_id("tog_1")
        sld_id = widget_id("sld_1")
        tab_id = widget_id("tab_1")
        tabs = ["One", "Two", "Three"]

        chk = false
        tog = false
        sld = 0.25f0
        tab = Int32(1)

        function run_forms!(ui, list, chk, tog, sld, tab)
            begin_frame!(ui, vp, 0.016f0)
            begin_vstack!(ui; padding = Edges(20.0f0), gap = 8.0f0, weight = 1.0f0)
            chk = ui_checkbox!(ui, chk_id, "Grid", chk)
            tog = ui_toggle!(ui, tog_id, "Live", tog)
            sld = ui_slider!(ui, sld_id, "Gain", sld, 0.0f0, 1.0f0; width = 200.0f0)
            tab = ui_tab_bar!(ui, tab_id, tab, tabs)
            end_container!(ui)
            end_frame!(ui, list)
            return (chk, tog, sld, tab)
        end

        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)

        # Steady-state 0 allocations
        reset!(list)
        @test (@allocated run_forms!(ui, list, chk, tog, sld, tab)) == 0

        # Click Checkbox
        rc = widget_rect(ui, chk_id)
        input.mouse_x = rc.x + 10.0f0
        input.mouse_y = rc.y + 10.0f0
        input.mouse_clicked = true
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test chk == true

        # Keyboard Space toggles focused Checkbox
        input.mouse_clicked = false
        input.last_key = KEY_SPACE
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test chk == false

        # Tab moves focus to Toggle, Enter flips it
        input.last_key = KEY_TAB
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test is_focused(ui, tog_id)
        input.last_key = KEY_RETURN
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test tog == true

        # Drag Slider to 75%, plus keyboard Left/Right/Home/End
        input.last_key = Int32(0)
        rs = widget_rect(ui, sld_id)
        input.mouse_x = rs.x + rs.w * 0.75f0
        input.mouse_y = rs.y + rs.h * 0.5f0
        input.mouse_clicked = true
        input.mouse_down = true
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test isapprox(sld, 0.75f0; atol = 0.02f0)

        input.mouse_clicked = false
        input.mouse_down = false
        input.last_key = KEY_RIGHT
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test isapprox(sld, 0.80f0; atol = 0.02f0)
        input.last_key = KEY_HOME
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test sld == 0.0f0
        input.last_key = KEY_END
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test sld == 1.0f0

        # TabBar keyboard Left/Right/Enter/Space & pointer click
        request_focus!(ui, tab_id)
        input.last_key = KEY_RIGHT
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test tab == Int32(2)
        input.last_key = KEY_RETURN
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test tab == Int32(3)
        input.last_key = KEY_SPACE
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test tab == Int32(1)
        input.last_key = KEY_LEFT
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test tab == Int32(3)
        rt = widget_rect(ui, tab_id)
        input.last_key = Int32(0)
        input.mouse_x = rt.x + 12.0f0
        input.mouse_y = rt.y + rt.h * 0.5f0
        input.mouse_clicked = true
        reset!(list); chk, tog, sld, tab = run_forms!(ui, list, chk, tog, sld, tab)
        @test tab == Int32(1)
    end

    @testset "Zero dynamic dispatch on OverlayQueue & Form Widgets" begin
        assert_zero_dynamic_dispatch(ui_checkbox!, (UIContext, WidgetID, String, Bool))
        assert_zero_dynamic_dispatch(ui_toggle!, (UIContext, WidgetID, String, Bool))
        assert_zero_dynamic_dispatch(ui_slider!, (UIContext, WidgetID, String, Float32, Float32, Float32))
        assert_zero_dynamic_dispatch(ui_tab_bar!, (UIContext, WidgetID, Int32, Vector{String}))
        assert_zero_dynamic_dispatch(ui_dropdown!, (UIContext, WidgetID, Int32, Vector{String}))
        assert_zero_dynamic_dispatch(overlay_hit_test, (OverlayQueue, Vec2))
    end
end

@testset "Scoped dropdown preview, cancellation and focus" begin
    input = InputState()
    ui = UIContext(empty_sdf_atlas(), input)
    list = DrawList(1024)
    opts = ["One", "Two", "Three"]
    sel = Ref(Int32(2))
    function dropdown_frame!(key, show = true)
        reset_frame_input!(input)
        input.last_key = key
        reset!(list)
        begin_frame!(ui, Rect(0f0,0f0,500f0,400f0), 0.016f0)
        begin_vstack!(ui)
        push_id!(ui, "scope")
        if show
            sel[] = ui_dropdown!(ui, widget_id("choice"), sel[], opts)
        end
        focused = is_focused(ui, widget_id("choice"))
        pop_id!(ui)
        ui_button!(ui, widget_id("apply"), "Apply")
        end_container!(ui)
        end_frame!(ui, list)
        return (sel[], focused, ui.overlays.prev_count)
    end
    dropdown_frame!(Int32(0))
    @test dropdown_frame!(KEY_TAB) == (2,true,0)
    @test dropdown_frame!(KEY_RETURN) == (2,true,1)
    @test dropdown_frame!(KEY_END) == (3,true,1)
    @test dropdown_frame!(KEY_DOWN) == (1,true,1)
    @test dropdown_frame!(KEY_ESCAPE) == (2,true,0)
    @test dropdown_frame!(KEY_SPACE) == (2,true,1)
    @test dropdown_frame!(KEY_HOME) == (1,true,1)
    @test dropdown_frame!(KEY_UP) == (3,true,1)
    @test (@allocated dropdown_frame!(KEY_UP)) == 0
    @test dropdown_frame!(KEY_END) == (3,true,1)
    @test dropdown_frame!(KEY_RETURN) == (3,true,0)
    dropdown_frame!(KEY_RETURN)
    dropdown_frame!(KEY_HOME)
    pop!(opts)
    @test dropdown_frame!(KEY_ESCAPE) == (2,true,0)
    dropdown_frame!(KEY_SPACE)
    dropdown_frame!(KEY_HOME)
    @test dropdown_frame!(KEY_TAB) == (1,false,0)
    @test is_focused(ui, widget_id("apply"))
    dropdown_frame!(KEY_TAB)
    dropdown_frame!(KEY_SPACE)
    dropdown_frame!(Int32(0), false)
    @test dropdown_frame!(Int32(0)) == (1,true,0)
    empty!(opts)
    @test dropdown_frame!(KEY_RETURN) == (0,true,0)
end

function _filter_frame!(ui, list, vp, anchor, open, options, selected, density)
    reset!(list)
    begin_frame!(ui, vp, 0.016f0)
    set_density!(ui, density)
    begin_vstack!(ui)
    begin_scroll!(ui, widget_id("scroll"); height = 60f0)
    ui_button!(ui, widget_id("filters"), "Filters")
    open = begin_popover!(ui, widget_id("popup"), anchor, open; width = 220f0, height = 140f0)
    if open
        selected = ui_dropdown!(ui, widget_id("status"), selected, options; width = 180f0)
        ui_button!(ui, widget_id("apply"), "Apply")
        end_popover!(ui)
    end
    end_scroll!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    return open, selected
end

@testset "Equipment filters inside a scroller" begin
    vp = Rect(100f0, 80f0, 400f0, 360f0)
    anchor = Rect(440f0, 395f0, 50f0, 35f0)
    @test Strata._anchored_popup(vp, anchor, 900f0, 900f0) == Rect(104f0,84f0,392f0,352f0)
    opts = ["Status $i" for i in 1:80]
    for density in instances(UIDensity)
        inp = InputState()
        ui = UIContext(empty_sdf_atlas(), inp)
        list = DrawList(1024)
        function frame(key, open = true, selected = Int32(1))
            inp.last_key = key
            _filter_frame!(ui, list, vp, anchor, open, opts, selected, density)
        end
        frame(0, false)
        ui.focus.focused_id = widget_id("filters")
        @test frame(KEY_RETURN) == (true, 1)
        r = widget_rect(ui, widget_id("popup"))
        @test r.x + r.w == 496f0 && r.y + r.h < anchor.y
        @test is_focused(ui, widget_id("status"))
        @test ui.focus.prev_focus_count == 2
        frame(KEY_TAB)
        @test is_focused(ui, widget_id("apply"))
        frame(KEY_TAB)
        @test is_focused(ui, widget_id("status"))
        frame(KEY_RETURN)
        @test frame(KEY_END) == (true, 80)
        drop = ui.overlays.prev_items[2]
        @test 0 < drop.str_count < length(opts)
        @test drop.selected == drop.str_count
        @test drop.rect.y >= 84 && drop.rect.y + drop.rect.h <= 436
        @test drop.rect.x >= 104 && drop.rect.x + drop.rect.w <= 496
        @test (@allocated _filter_frame!(ui, list, vp, anchor, true, opts, Int32(80), density)) == 0
        inp.quit = true
        @test frame(KEY_ESCAPE, true, Int32(80)) == (true, 1)
        @test !inp.quit && is_focused(ui, widget_id("status"))
        @test frame(KEY_ESCAPE) == (false, 1)
        @test is_focused(ui, widget_id("filters"))
        frame(0)
        frame(KEY_RETURN)
        drop = ui.overlays.prev_items[2]
        inp.mouse_x, inp.mouse_y = drop.rect.x + 12f0, drop.rect.y + 10f0
        inp.wheel_y = -2f0
        @test frame(0) == (true, 1)
        @test ui.overlays.dropdown_first == 3
        inp.wheel_y = 0f0
        inp.mouse_clicked = true
        @test frame(0) == (true, 3)
        @test ui.overlays.prev_count == 1
        inp.mouse_x, inp.mouse_y = 110f0, 90f0
        @test frame(0) == (false, 1)
        @test is_focused(ui, widget_id("filters"))
    end
end
