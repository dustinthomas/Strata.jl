@testset "ScrollArea, 10k-Row Virtual List & SplitPane (M1-S4)" begin
    atlas = empty_sdf_atlas()
    vp = Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0)

    @testset "ScrollArea wheel scrolling, clamping & input clipping" begin
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(1024)
        fb = Framebuffer(800, 600)
        sc_id = widget_id("sc_test")
        btn_top_id = widget_id("btn_top")
        btn_bot_id = widget_id("btn_bot")

        function run_scroll_frame!(ui, list)
            c_top = false
            c_bot = false
            begin_frame!(ui, vp, 0.016f0)
            begin_vstack!(ui; padding = Edges(20.0f0), weight = 1.0f0)
            begin_scroll!(ui, sc_id; height = 120.0f0, width = 260.0f0, weight = 0.0f0, gap = 8.0f0)
            c_top = ui_button!(ui, btn_top_id, "TopBtn"; height = 40.0f0)
            ui_spacer!(ui; weight = 0.0f0, min_px = 180.0f0)
            c_bot = ui_button!(ui, btn_bot_id, "BotBtn"; height = 40.0f0)
            end_scroll!(ui)
            end_container!(ui)
            end_frame!(ui, list)
            return (c_top, c_bot)
        end

        # Frame 1: measure layout & establish rects
        reset!(list); run_scroll_frame!(ui, list)
        sc_r = widget_rect(ui, sc_id)
        bot_r = widget_rect(ui, btn_bot_id)
        @test sc_r.h ≈ 120.0f0
        @test bot_r.y > sc_r.y + sc_r.h # BotBtn is clipped below scroll viewport

        # Clicking BotBtn's layout coordinates outside ScrollArea viewport must NOT trigger click!
        input.mouse_x = bot_r.x + 10.0f0
        input.mouse_y = bot_r.y + 10.0f0
        input.mouse_clicked = true
        input.mouse_down = true
        reset!(list); c_top, c_bot = run_scroll_frame!(ui, list)
        @test !c_bot

        # Wheel scroll down (negative wheel_y scrolls content down / increases scroll_y)
        input.mouse_clicked = false
        input.mouse_down = false
        input.mouse_x = sc_r.x + 40.0f0
        input.mouse_y = sc_r.y + 40.0f0
        input.wheel_y = -5.0f0
        reset!(list); run_scroll_frame!(ui, list)
        slot = state_find_slot(ui.store, sc_id)
        @test slot > Int32(0)
        sy = ui.store.entries[slot].scroll_y
        @test sy > 0.0f0

        # Scroll up past 0 clamps cleanly to 0
        input.wheel_y = 50.0f0
        reset!(list); run_scroll_frame!(ui, list)
        @test ui.store.entries[state_find_slot(ui.store, sc_id)].scroll_y == 0.0f0

        # Scrollbar thumb drag moves scroll_y
        input.wheel_y = 0.0f0
        input.mouse_x = sc_r.x + sc_r.w - 6.0f0
        input.mouse_y = sc_r.y + sc_r.h - 20.0f0
        input.mouse_clicked = true
        input.mouse_down = true
        reset!(list); run_scroll_frame!(ui, list)
        @test ui.store.entries[state_find_slot(ui.store, sc_id)].scroll_y > 0.0f0
        input.mouse_clicked = false
        input.mouse_down = false
        reset!(list); run_scroll_frame!(ui, list)

        # Scissor clip pixel check on Framebuffer: pixels outside scroll rect remain bg
        clear!(fb, rgba(10, 10, 10))
        execute!(fb, list, atlas)
        bg_px = rgba(10, 10, 10).argb | 0xff000000
        outside_y = min(599, Int(floor(sc_r.y + sc_r.h + 25.0f0)))
        outside_x = Int(floor(sc_r.x + 40.0f0))
        @test fb.pixels[outside_y * 800 + outside_x + 1] == bg_px
    end

    @testset "10,000-row virtual list: 0 B/frame & < 0.25 ms" begin
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(2048)
        vl_id = widget_id("vlist_10k")
        row_h = 24.0f0
        gap_px = 4.0f0
        stride = row_h + gap_px
        total_rows = 10_000
        content_h = Float32(total_rows) * stride

        function run_vlist!(ui, list)
            begin_frame!(ui, vp, 0.016f0)
            begin_vstack!(ui; padding = Edges(16.0f0), weight = 1.0f0)
            vis = scroll_visible_range(ui, vl_id, total_rows, stride)
            top_pad = Float32(max(first(vis) - 1, 0)) * stride
            begin_scroll!(ui, vl_id; height = 320.0f0, weight = 0.0f0, gap = gap_px, content_height = content_h)
            top_pad > 0.0f0 && ui_spacer!(ui; weight = 0.0f0, min_px = top_pad)
            for row in vis
                push_id!(ui, row)
                ui_metric!(ui, "Row", Float32(row); is_int = true, size_px = 14.0f0)
                pop_id!(ui)
            end
            end_scroll!(ui)
            end_container!(ui)
            end_frame!(ui, list)
            return vis
        end

        vis0 = (reset!(list); run_vlist!(ui, list))
        @test first(vis0) == 1
        @test length(vis0) <= 20
        reset!(list); run_vlist!(ui, list)
        reset!(list)
        @test (@allocated run_vlist!(ui, list)) == 0

        if Base.JLOptions().code_coverage == 0
            min_ms = Inf
            for _ in 1:5
                t0 = time_ns()
                reset!(list); run_vlist!(ui, list)
                min_ms = min(min_ms, (time_ns() - t0) * 1e-6)
            end
            @test min_ms < 0.25
        end
    end

    @testset "SplitPane horizontal/vertical geometry, drag & min_px clamp" begin
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(1024)
        sp_id = widget_id("split_h")
        p1_id = widget_id("pane1_btn")
        p2_id = widget_id("pane2_btn")

        function run_split!(ui, list; vert::Bool = false)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
            begin_split!(ui, sp_id; vertical = vert, default_ratio = 0.4f0, min_px = 120.0f0, weight = 1.0f0)
            ui_button!(ui, p1_id, "Pane1"; weight = 1.0f0)
            split_second!(ui)
            ui_button!(ui, p2_id, "Pane2"; weight = 1.0f0)
            end_split!(ui)
            end_frame!(ui, list)
        end

        reset!(list); run_split!(ui, list)
        r1 = widget_rect(ui, p1_id)
        r2 = widget_rect(ui, p2_id)
        @test r1.w > 200.0f0
        @test r2.x > r1.x + r1.w

        # Drag divider to far left (x=10) -> clamped to min_px (120)
        bar_x = r1.x + r1.w + 4.0f0
        input.mouse_x = bar_x
        input.mouse_y = 300.0f0
        input.mouse_clicked = true
        input.mouse_down = true
        reset!(list); run_split!(ui, list)

        input.mouse_clicked = false
        input.mouse_x = 10.0f0
        reset!(list); run_split!(ui, list)
        r1_clamped = widget_rect(ui, p1_id)
        @test r1_clamped.w >= 119.5f0 && r1_clamped.w <= 121.0f0

        # Release and verify persistence
        input.mouse_down = false
        reset!(list); run_split!(ui, list)
        @test widget_rect(ui, p1_id).w ≈ r1_clamped.w

        # Vertical SplitPane check
        sp_v = widget_id("split_v")
        pv1 = widget_id("pv1")
        pv2 = widget_id("pv2")
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
        begin_split!(ui, sp_v; vertical = true, default_ratio = 0.5f0, min_px = 100.0f0, weight = 1.0f0)
        ui_button!(ui, pv1, "Top"; weight = 1.0f0)
        split_second!(ui)
        ui_button!(ui, pv2, "Bot"; weight = 1.0f0)
        end_split!(ui)
        end_frame!(ui, list)
        @test widget_rect(ui, pv2).y > widget_rect(ui, pv1).y + widget_rect(ui, pv1).h
    end

    @testset "Borderless ScrollArea (bordered = false)" begin
        bg_col = rgba(24, 30, 42)
        bg_px = bg_col.argb | 0xff000000

        for th in (dark_theme(), light_theme())
            input = InputState()
            ui = UIContext(atlas, input; theme = th)
            list_def = DrawList(1024)
            list_bl = DrawList(1024)
            fb_def = Framebuffer(800, 600)
            fb_bl = Framebuffer(800, 600)
            sc_def = widget_id("sc_def")
            sc_bl = widget_id("sc_bl")

            # Frame with default (bordered = true)
            begin_frame!(ui, vp, 0.016f0)
            begin_vstack!(ui; padding = Edges(20.0f0), weight = 1.0f0)
            begin_scroll!(ui, sc_def; height = 120.0f0, width = 260.0f0, weight = 0.0f0, gap = 8.0f0)
            ui_spacer!(ui; weight = 0.0f0, min_px = 40.0f0)
            end_scroll!(ui)
            end_container!(ui)
            end_frame!(ui, list_def)

            # Frame with bordered = false
            begin_frame!(ui, vp, 0.016f0)
            begin_vstack!(ui; padding = Edges(20.0f0), weight = 1.0f0)
            begin_scroll!(ui, sc_bl; height = 120.0f0, width = 260.0f0, weight = 0.0f0, gap = 8.0f0, bordered = false)
            ui_spacer!(ui; weight = 0.0f0, min_px = 40.0f0)
            end_scroll!(ui)
            end_container!(ui)
            end_frame!(ui, list_bl)

            # Default emits outer Fill + Stroke RoundedRect; borderless omits both
            @test list_def.count - list_bl.count == 2

            clear!(fb_def, bg_col)
            execute!(fb_def, list_def, atlas)
            clear!(fb_bl, bg_col)
            execute!(fb_bl, list_bl, atlas)

            sc_r = widget_rect(ui, sc_bl)
            bx = Int(floor(sc_r.x + 20.0f0))
            top_y = Int(floor(sc_r.y))
            mid_y = Int(floor(sc_r.y + 60.0f0))
            @test fb_def.pixels[top_y * 800 + bx + 1] != bg_px
            @test fb_def.pixels[mid_y * 800 + bx + 1] != bg_px
            @test fb_bl.pixels[top_y * 800 + bx + 1] == bg_px
            @test fb_bl.pixels[mid_y * 800 + bx + 1] == bg_px
        end

        # Clipping, wheel scroll, scrollbar rendering, thumb drag, and edge alignment
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(1024)
        fb = Framebuffer(800, 600)
        sc_id = widget_id("sc_borderless")
        btn_top_id = widget_id("bl_btn_top")
        btn_bot_id = widget_id("bl_btn_bot")

        function run_borderless_scroll!(ui, list, vp, sc_id, btn_top_id, btn_bot_id)::Bool
            begin_frame!(ui, vp, 0.016f0)
            begin_vstack!(ui; padding = Edges(20.0f0), weight = 1.0f0)
            begin_scroll!(ui, sc_id; height = 120.0f0, width = 260.0f0, weight = 0.0f0, gap = 8.0f0, bordered = false)
            ui_button!(ui, btn_top_id, "TopBtn"; height = 40.0f0)
            ui_spacer!(ui; weight = 0.0f0, min_px = 180.0f0)
            c_bot = ui_button!(ui, btn_bot_id, "BotBtn"; height = 40.0f0)
            end_scroll!(ui)
            end_container!(ui)
            end_frame!(ui, list)
            return c_bot
        end

        reset!(list); run_borderless_scroll!(ui, list, vp, sc_id, btn_top_id, btn_bot_id)
        sc_r = widget_rect(ui, sc_id)
        bot_r = widget_rect(ui, btn_bot_id)
        @test sc_r.h ≈ 120.0f0
        @test bot_r.y > sc_r.y + sc_r.h

        # Clicking clipped BotBtn must not fire
        input.mouse_x = bot_r.x + 10.0f0
        input.mouse_y = bot_r.y + 10.0f0
        input.mouse_clicked = true
        input.mouse_down = true
        reset!(list); c_bot = run_borderless_scroll!(ui, list, vp, sc_id, btn_top_id, btn_bot_id)
        @test !c_bot

        # Framebuffer pixels outside scroll rect and along borderless frame remain bg_px,
        # while scrollbar gutter renders the scrollbar thumb/track
        clear!(fb, bg_col)
        execute!(fb, list, atlas)
        outside_y = min(599, Int(floor(sc_r.y + sc_r.h + 25.0f0)))
        outside_x = Int(floor(sc_r.x + 40.0f0))
        @test fb.pixels[outside_y * 800 + outside_x + 1] == bg_px
        border_x = Int(floor(sc_r.x))
        border_y = Int(floor(sc_r.y + 40.0f0))
        @test fb.pixels[border_y * 800 + border_x + 1] == bg_px
        sb_x = Int(floor(sc_r.x + sc_r.w - 7.0f0))
        sb_y = Int(floor(sc_r.y + 20.0f0))
        @test fb.pixels[sb_y * 800 + sb_x + 1] != bg_px

        # Wheel scroll down and clamp back to 0
        input.mouse_clicked = false
        input.mouse_down = false
        input.mouse_x = sc_r.x + 40.0f0
        input.mouse_y = sc_r.y + 40.0f0
        input.wheel_y = -5.0f0
        reset!(list); run_borderless_scroll!(ui, list, vp, sc_id, btn_top_id, btn_bot_id)
        @test ui.store.entries[state_find_slot(ui.store, sc_id)].scroll_y > 0.0f0

        input.wheel_y = 50.0f0
        reset!(list); run_borderless_scroll!(ui, list, vp, sc_id, btn_top_id, btn_bot_id)
        @test ui.store.entries[state_find_slot(ui.store, sc_id)].scroll_y == 0.0f0

        # Scrollbar thumb drag moves scroll_y
        input.wheel_y = 0.0f0
        input.mouse_x = sc_r.x + sc_r.w - 6.0f0
        input.mouse_y = sc_r.y + sc_r.h - 20.0f0
        input.mouse_clicked = true
        input.mouse_down = true
        reset!(list); run_borderless_scroll!(ui, list, vp, sc_id, btn_top_id, btn_bot_id)
        @test ui.store.entries[state_find_slot(ui.store, sc_id)].scroll_y > 0.0f0
        input.mouse_clicked = false
        input.mouse_down = false
        reset!(list); run_borderless_scroll!(ui, list, vp, sc_id, btn_top_id, btn_bot_id)

        # Zero steady-state allocations
        reset!(list)
        @test (@allocated run_borderless_scroll!(ui, list, vp, sc_id, btn_top_id, btn_bot_id)) == 0

        # Top-edge child is not clipped by a 1px border inset when bordered = false
        edge_id = widget_id("sc_edge")
        edge_col = rgba(230, 80, 90)
        list_edge = DrawList(256)
        fb_edge = Framebuffer(800, 600)
        begin_frame!(ui, vp, 0.016f0)
        begin_vstack!(ui; padding = Edges(20.0f0), weight = 1.0f0)
        begin_scroll!(ui, edge_id; height = 100.0f0, width = 200.0f0, weight = 0.0f0,
                      padding = Edges(0.0f0), gap = 0.0f0, bordered = false)
        ui_rect!(ui, edge_col; height = 20.0f0, radius = 0.0f0)
        end_scroll!(ui)
        end_container!(ui)
        end_frame!(ui, list_edge)
        edge_r = widget_rect(ui, edge_id)
        clear!(fb_edge, bg_col)
        execute!(fb_edge, list_edge, atlas)
        @test fb_edge.pixels[Int(floor(edge_r.y)) * 800 + Int(floor(edge_r.x)) + 1] == (edge_col.argb | 0xff000000)
    end

    @testset "Zero dynamic dispatch on ScrollArea & SplitPane" begin
        begin_scroll_borderless!(u, id) = begin_scroll!(u, id; bordered = false)
        assert_zero_dynamic_dispatch(begin_scroll!, (UIContext, WidgetID))
        assert_zero_dynamic_dispatch(begin_scroll_borderless!, (UIContext, WidgetID))
        assert_zero_dynamic_dispatch(scroll_visible_range, (UIContext, WidgetID, Int, Float32))
        assert_zero_dynamic_dispatch(begin_split!, (UIContext, WidgetID))
        assert_zero_dynamic_dispatch(end_frame!, (UIContext, DrawList))
    end
end
