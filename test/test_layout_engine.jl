@testset "Flat 2-Pass Immediate-Mode Layout Engine & WidgetStateStore" begin
    @testset "Core UI types are isbits" begin
        @test isbitstype(Edges)
        @test isbitstype(Align)
        @test isbitstype(WidgetID)
        @test isbitstype(Theme)
        @test isbitstype(WidgetEntry)
        @test isbitstype(NodeKind)
        @test isbitstype(LayoutNode)
    end

    @testset "WidgetID determinism & parent scoping" begin
        a1 = widget_id("save_btn")
        a2 = widget_id("save_btn")
        b1 = widget_id("cancel_btn")
        @test a1 == a2
        @test a1 != b1
        @test a1 != WIDGET_ID_NONE

        c1 = widget_id("item", widget_id(1))
        c2 = widget_id("item", widget_id(2))
        @test c1 != c2
        @test c1 != widget_id("item")
    end

    @testset "WidgetStateStore insert, lookup, update & stale eviction" begin
        store = WidgetStateStore(16)
        id1 = widget_id("btn_a")
        id2 = widget_id("btn_b")
        @test state_find_slot(store, id1) == Int32(0)

        r1 = Rect(10.0f0, 20.0f0, 100.0f0, 40.0f0)
        state_update_rect!(store, id1, r1, UInt32(1))
        s1 = state_find_slot(store, id1)
        @test s1 > Int32(0)
        @test store.entries[s1].last_rect == r1

        # Insert many stale entries on frame 1, then advance to frame 10 and insert more -> stale evicted without losing id2
        for k in 1:10
            state_update_rect!(store, widget_id(k), Rect(0.0f0, 0.0f0, 1.0f0, 1.0f0), UInt32(1))
        end
        state_update_rect!(store, id2, Rect(5.0f0, 6.0f0, 7.0f0, 8.0f0), UInt32(10))
        for k in 100:110
            state_update_rect!(store, widget_id(k), Rect(0.0f0, 0.0f0, 1.0f0, 1.0f0), UInt32(10))
        end
        @test state_find_slot(store, widget_id(1)) == Int32(0)
        s2 = state_find_slot(store, id2)
        @test s2 > Int32(0)
        @test store.entries[s2].last_rect == Rect(5.0f0, 6.0f0, 7.0f0, 8.0f0)
    end

    @testset "2-Pass Layout Geometry (HStack flex, VStack align, ZStack, Panel)" begin
        atlas = empty_sdf_atlas()
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(512)

        id_left = widget_id("left_rect")
        id_right = widget_id("right_rect")

        begin_frame!(ui, Rect(0.0f0, 0.0f0, 340.0f0, 200.0f0), 0.016f0)
        begin_panel!(ui, "Panel"; padding = Edges(10.0f0), gap = 8.0f0, weight = 1.0f0)
        begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER, weight = 1.0f0)
        ui_rect!(ui, rgba(255, 0, 0); width = 0.0f0, height = 20.0f0, weight = 1.0f0)
        ui_rect!(ui, rgba(0, 255, 0); width = 0.0f0, height = 40.0f0, weight = 2.0f0)
        end_container!(ui)
        end_container!(ui)
        end_frame!(ui, list)

        # Node 1: root ZStack, Node 2: Panel, Node 3: HStack, Node 4: left rect (weight 1), Node 5: right rect (weight 2)
        panel_r = ui.layout.nodes[2].rect
        hstack_r = ui.layout.nodes[3].rect
        left_r = ui.layout.nodes[4].rect
        right_r = ui.layout.nodes[5].rect
        @test panel_r == Rect(0.0f0, 0.0f0, 340.0f0, 200.0f0)
        @test hstack_r.x == 10.0f0
        @test hstack_r.y == 10.0f0 + ui.theme.panel_header_h
        @test hstack_r.w == 320.0f0
        # 320 - 10 gap = 310 -> 1:2 split
        @test isapprox(left_r.w, 310.0f0 / 3.0f0; atol = 0.05f0)
        @test isapprox(right_r.w, 620.0f0 / 3.0f0; atol = 0.05f0)
        @test left_r.h == 20.0f0 && right_r.h == 40.0f0
        @test isapprox(left_r.y, hstack_r.y + (hstack_r.h - 20.0f0) * 0.5f0; atol = 0.05f0)
    end

    @testset "Dynamic 100-button loop hit-testing & 0 B steady-state allocations" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        input = InputState()
        ui = UIContext(atlas, input; node_cap = 256)
        list = DrawList(4096)

        function run_dynamic_list!(ui::UIContext, list::DrawList, n::Int)::Int
            clicked_idx = 0
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 4000.0f0), 0.016f0)
            begin_vstack!(ui; gap = 4.0f0, weight = 1.0f0)
            for i in 1:n
                push_id!(ui, i)
                if ui_button!(ui, widget_id("row_btn"), "Row"; min_w = 120.0f0, height = 32.0f0)
                    clicked_idx = i
                end
                pop_id!(ui)
            end
            end_container!(ui)
            end_frame!(ui, list)
            return clicked_idx
        end

        # Frame 1: populate WidgetStateStore rects
        reset!(list)
        @test run_dynamic_list!(ui, list, 100) == 0

        # Click inside button #37's resolved rect
        push_id!(ui, 37)
        # Recompute exact scoped ID the same way ui_button! does
        parent37 = ui.id_stack[1]
        pop_id!(ui)
        btn37_id = WidgetID(Strata._fnv_mix_u64(widget_id("row_btn").raw, parent37.raw))
        r37 = widget_rect(ui, btn37_id)
        @test r37.w > 0.0f0 && r37.h == 32.0f0

        input.mouse_x = r37.x + r37.w * 0.5f0
        input.mouse_y = r37.y + r37.h * 0.5f0
        input.mouse_clicked = true
        input.mouse_down = true
        reset!(list)
        @test run_dynamic_list!(ui, list, 100) == 37

        # Steady-state 0 allocations!
        input.mouse_clicked = false
        input.mouse_down = false
        reset!(list)
        @test (@allocated run_dynamic_list!(ui, list, 100)) == 0
    end

    @testset "200-widget dashboard layout+emit budget & zero dynamic dispatch" begin
        atlas = empty_sdf_atlas()
        input = InputState()
        ui = UIContext(atlas, input; node_cap = 512)
        list = DrawList(4096)

        function run_200!(ui::UIContext, list::DrawList)::Nothing
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 1280.0f0, 720.0f0), 0.016f0)
            begin_vstack!(ui; gap = 4.0f0, weight = 1.0f0)
            for r in 1:40
                begin_hstack!(ui; gap = 6.0f0)
                push_id!(ui, r)
                ui_label!(ui, "Item")
                ui_button!(ui, widget_id("b"), "Act")
                ui_progress!(ui, 0.5f0; weight = 1.0f0)
                ui_rect!(ui, rgba(56, 189, 248); width = 20.0f0, height = 20.0f0)
                pop_id!(ui)
                end_container!(ui)
            end
            end_container!(ui)
            end_frame!(ui, list)
            return nothing
        end

        reset!(list); run_200!(ui, list)
        reset!(list)
        @test (@allocated run_200!(ui, list)) == 0
        if Base.JLOptions().code_coverage == 0
            min_ms = Inf
            for _ in 1:3
                t0 = time_ns()
                reset!(list); run_200!(ui, list)
                min_ms = min(min_ms, (time_ns() - t0) * 1e-6)
            end
            @test min_ms < 2.0
        end

        assert_zero_dynamic_dispatch(begin_frame!, (UIContext, Rect, Float32))
        assert_zero_dynamic_dispatch(Strata._sanitize_dt, (Float32,))
        assert_zero_dynamic_dispatch(end_frame!, (UIContext, DrawList))
        assert_zero_dynamic_dispatch(resolve_layout!, (LayoutBuffer, Rect, SDFFontAtlas, Theme))
        assert_zero_dynamic_dispatch(emit_layout!, (DrawList, UIContext))
        assert_zero_dynamic_dispatch(state_find_slot, (WidgetStateStore, WidgetID))
        assert_zero_dynamic_dispatch(state_update_rect!, (WidgetStateStore, WidgetID, Rect, UInt32))
        assert_zero_dynamic_dispatch(ui_button!, (UIContext, WidgetID, String))
    end

    @testset "WCAG Contrast Selection (_contrast_on, #60)" begin
        _ref_lin(u::UInt8) = begin
            s = Float64(u) / 255.0
            s <= 0.04045 ? (s / 12.92) : ((s + 0.055) / 1.055)^2.4
        end
        _ref_lum(c::ColorRGBA) = 0.2126 * _ref_lin(UInt8(color_r(c))) +
                                 0.7152 * _ref_lin(UInt8(color_g(c))) +
                                 0.0722 * _ref_lin(UInt8(color_b(c)))
        function _ref_cr(a::ColorRGBA, b::ColorRGBA)
            la = _ref_lum(a); lb = _ref_lum(b)
            hi, lo = la >= lb ? (la, lb) : (lb, la)
            return (hi + 0.05) / (lo + 0.05)
        end

        white = rgba(255, 255, 255)
        dark = rgba(15, 23, 42)

        # 1. Real theme colors (including #60's danger & accent_alt regressions)
        @test Strata._contrast_on(dark_theme().danger, dark_theme().text) == dark
        @test _ref_cr(dark_theme().danger, Strata._contrast_on(dark_theme().danger, dark_theme().text)) > 6.4
        @test Strata._contrast_on(dark_theme().accent_alt, dark_theme().text) == dark
        @test _ref_cr(dark_theme().accent_alt, Strata._contrast_on(dark_theme().accent_alt, dark_theme().text)) > 4.7
        @test Strata._contrast_on(light_theme().accent_alt, light_theme().text) == dark
        @test Strata._contrast_on(light_theme().warning, light_theme().text) == dark
        @test Strata._contrast_on(light_theme().accent, light_theme().text) == white
        @test Strata._contrast_on(high_contrast_theme().danger, high_contrast_theme().text) == dark
        @test Strata._contrast_on(high_contrast_theme().accent, high_contrast_theme().text) == dark

        for th in (dark_theme(), light_theme(), compact_theme(), high_contrast_theme())
            for bg in (th.bg, th.surface, th.surface_alt, th.accent, th.accent_alt, th.success, th.warning, th.danger)
                chosen = Strata._contrast_on(bg, th.text)
                c_chosen = _ref_cr(bg, chosen)
                c_opt = max(_ref_cr(bg, white), _ref_cr(bg, dark), _ref_cr(bg, th.text))
                @test isapprox(c_chosen, c_opt; atol = 1e-4)
                @test c_chosen >= 4.5
            end
        end

        # 2. Saturated & sRGB linearization boundary cases
        @test Strata._contrast_on(rgba(0, 255, 45), dark_theme().text) == dark
        @test _ref_cr(rgba(0, 255, 45), Strata._contrast_on(rgba(0, 255, 45), dark_theme().text)) > 13.0
        @test Strata._contrast_on(rgba(255, 0, 0), dark_theme().text) == dark
        @test Strata._contrast_on(rgba(0, 0, 255), light_theme().text) == white
        @test Strata._contrast_on(rgba(118, 118, 118), dark_theme().text) == white

        # Direct luminance & contrast helpers (kills linear/power branch and weight mutants)
        @test isapprox(Strata._srgb_relative_luminance(rgba(10, 0, 0)), Float32(0.2126 * (10 / 255 / 12.92)); atol = 1e-7)
        @test isapprox(Strata._srgb_relative_luminance(rgba(11, 0, 0)), Float32(0.2126 * ((11 / 255 + 0.055) / 1.055)^2.4); atol = 1e-7)
        @test isapprox(Strata._srgb_relative_luminance(rgba(255, 0, 0)), 0.2126f0; atol = 1e-6)
        @test isapprox(Strata._srgb_relative_luminance(rgba(0, 255, 0)), 0.7152f0; atol = 1e-6)
        @test isapprox(Strata._srgb_relative_luminance(rgba(0, 0, 255)), 0.0722f0; atol = 1e-6)
        @test isapprox(Strata._wcag_contrast_ratio(0.0f0, 1.0f0), 21.0f0; atol = 1e-5)
        @test isapprox(Strata._wcag_contrast_ratio(1.0f0, 0.0f0), 21.0f0; atol = 1e-5)
        @test isapprox(Strata._wcag_contrast_ratio(Strata._srgb_relative_luminance(rgba(0x77, 0x77, 0x77)), Strata._srgb_relative_luminance(white)), 4.478f0; atol = 1e-3)
        @test isapprox(Strata._wcag_contrast_ratio(0.2f0, 0.2f0), 1.0f0; atol = 1e-6)

        # 3. Fallback selection & tie-breaking
        @test Strata._contrast_on(rgba(0, 0, 0), rgba(100, 100, 100)) == white
        @test Strata._contrast_on(rgba(255, 255, 255), rgba(140, 140, 140)) == dark
        @test Strata._contrast_on(dark_theme().accent, dark_theme().text_muted) == white

        black = rgba(0, 0, 0)
        @test Strata._contrast_on(white, black) == black

        fb_white_alpha = rgba(255, 255, 255, 200)
        @test Strata._contrast_on(black, fb_white_alpha) == fb_white_alpha

        fb_dark_alpha = rgba(15, 23, 42, 200)
        @test Strata._contrast_on(white, fb_dark_alpha) == fb_dark_alpha

        # 4. Full 5-step RGB grid sweep (140,608 colors)
        for fb in (dark_theme().text, light_theme().text)
            bad_floor = 0
            suboptimal = 0
            for r in 0:5:255, g in 0:5:255, b in 0:5:255
                bg = rgba(r, g, b)
                chosen = Strata._contrast_on(bg, fb)
                c_chosen = _ref_cr(bg, chosen)
                c_opt = max(_ref_cr(bg, white), _ref_cr(bg, dark), _ref_cr(bg, fb))
                c_chosen < 4.2 && (bad_floor += 1)
                abs(c_chosen - c_opt) > 1e-4 && (suboptimal += 1)
            end
            @test bad_floor == 0
            @test suboptimal == 0
        end

        # 5. Zero allocations & zero dynamic dispatch
        _call_contrast(bg::ColorRGBA, fb::ColorRGBA) = Strata._contrast_on(bg, fb)
        @test _call_contrast(dark_theme().danger, dark_theme().text) == dark
        @test (@allocated _call_contrast(dark_theme().danger, dark_theme().text)) == 0
        assert_zero_dynamic_dispatch(Strata._contrast_on, (ColorRGBA, ColorRGBA))
        assert_zero_dynamic_dispatch(Strata._srgb_relative_luminance, (ColorRGBA,))
        assert_zero_dynamic_dispatch(elevation_shadow, (ThemeTokens, ElevationLevel))
        assert_zero_dynamic_dispatch(with_tokens, (ThemeTokens,))
        assert_zero_dynamic_dispatch(ui_chip!, (UIContext, WidgetID, String))
        assert_zero_dynamic_dispatch(begin_button_group!, (UIContext,))
        assert_zero_dynamic_dispatch(end_button_group!, (UIContext,))
        assert_zero_dynamic_dispatch(begin_card!, (UIContext,))
        assert_zero_dynamic_dispatch(end_card!, (UIContext,))
    end

    @testset "begin_frame! dt sanitization (#15)" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(512)
        vp = Rect(0.0f0, 0.0f0, 400.0f0, 240.0f0)
        tb = TextBuffer("abc")
        tid = widget_id("dt15_ti")
        bid = widget_id("dt15_btn")

        function _step_dt_frame!(dl::DrawList, u::UIContext, tbuf::TextBuffer,
                                 t_id::WidgetID, b_id::WidgetID, dt::Float32)::Nothing
            reset!(dl)
            begin_frame!(u, vp, dt)
            begin_vstack!(u; gap = 6.0f0)
            ui_text_input!(u, t_id, tbuf)
            ui_button!(u, b_id, "Hover"; min_w = 100.0f0, height = 32.0f0)
            ui_tooltip!(u, b_id, "Tip"; delay_s = 0.5f0)
            ui_spinner!(u; size = 22.0f0)
            end_container!(u)
            end_frame!(u, dl)
            return nothing
        end

        function _first_spinner_endpoint(dl::DrawList)::Tuple{Float32, Float32}
            for i in 1:Int(dl.count)
                c = dl.commands[i]
                if c.kind == Strata.CMD_STROKE_LINE
                    return (c.p2, c.p3)
                end
            end
            return (NaN32, NaN32)
        end

        function _all_spinner_lines_finite(dl::DrawList)::Bool
            n = 0
            for i in 1:Int(dl.count)
                c = dl.commands[i]
                if c.kind == Strata.CMD_STROKE_LINE
                    n += 1
                    (isfinite(c.p0) && isfinite(c.p1) && isfinite(c.p2) && isfinite(c.p3)) || return false
                end
            end
            return n == 12
        end

        # 1. Ordinary finite dt values pass through unchanged
        for d in (0.0f0, nextfloat(0.0f0), 0.016f0, 0.1f0, 0.2f0, 0.4f0, 1.0f0)
            reset!(list)
            begin_frame!(ui, vp, d)
            @test ui.dt === d
            end_frame!(ui, list)
        end

        # Warmup to populate widget rects, focus, tooltip hover, and hover animation
        ui.time_s = 0.0
        request_focus!(ui, tid)
        _step_dt_frame!(list, ui, tb, tid, bid, 0.016f0)
        br = widget_rect(ui, bid)
        inp.mouse_x = br.x + br.w * 0.5f0
        inp.mouse_y = br.y + br.h * 0.5f0
        inp.mouse_clicked = false
        inp.mouse_down = false
        _step_dt_frame!(list, ui, tb, tid, bid, 0.016f0)
        _step_dt_frame!(list, ui, tb, tid, bid, 0.016f0)

        # 2. Non-finite and negative dt sanitized to +0.0f0 without poisoning timers
        for bad_dt in (NaN32, Inf32, -Inf32, -0.5f0, -1.0f20, -0.0f0)
            prev_t = ui.time_s
            prev_blink = tb.blink_t
            prev_tip = ui.tooltip_hover_s

            _step_dt_frame!(list, ui, tb, tid, bid, bad_dt)

            @test isfinite(ui.dt) && ui.dt == 0.0f0 && !signbit(ui.dt)
            @test isfinite(ui.time_s) && ui.time_s == prev_t
            @test isfinite(tb.blink_t) && tb.blink_t == prev_blink
            @test isfinite(ui.tooltip_hover_s) && ui.tooltip_hover_s == prev_tip

            slot = state_find_slot(ui.store, bid)
            @test slot > Int32(0)
            e = ui.store.entries[slot]
            @test isfinite(e.hover_t) && 0.0f0 <= e.hover_t <= 1.0f0
            @test isfinite(e.active_t) && 0.0f0 <= e.active_t <= 1.0f0
            @test _all_spinner_lines_finite(list)

            # Subsequent valid frame recovers cleanly
            _step_dt_frame!(list, ui, tb, tid, bid, 0.016f0)
            @test isfinite(ui.time_s) && isapprox(ui.time_s, prev_t + Float64(0.016f0); atol = 1e-6)
            @test isfinite(tb.blink_t) && isapprox(tb.blink_t, prev_blink + 0.016f0; atol = 1.0f-5)
            @test isfinite(ui.tooltip_hover_s) && isapprox(ui.tooltip_hover_s, prev_tip + 0.016f0; atol = 1.0f-5)
        end

        # 3. Huge finite dt (1e20, floatmax(Float32)) is clamped and does not freeze spinner or blink
        t_before = ui.time_s
        blink_before = tb.blink_t
        _step_dt_frame!(list, ui, tb, tid, bid, 1.0f20)
        @test isfinite(ui.dt) && 0.0f0 < ui.dt <= 1.0f0
        @test isfinite(ui.time_s) && ui.time_s - t_before <= 1.0 + 1e-6
        @test isfinite(tb.blink_t) && tb.blink_t - blink_before <= 1.0f0 + 1.0f-5
        @test isfinite(ui.tooltip_hover_s) && ui.tooltip_hover_s >= 0.0f0
        @test _all_spinner_lines_finite(list)

        p2_a, p3_a = _first_spinner_endpoint(list)
        t_after = ui.time_s
        blink_after = tb.blink_t
        _step_dt_frame!(list, ui, tb, tid, bid, 0.016f0)
        @test ui.time_s > t_after && isapprox(ui.time_s - t_after, Float64(0.016f0); atol = 1e-5)
        @test tb.blink_t > blink_after && isapprox(tb.blink_t - blink_after, 0.016f0; atol = 1.0f-4)
        p2_b, p3_b = _first_spinner_endpoint(list)
        @test p2_b != p2_a || p3_b != p3_a

        _step_dt_frame!(list, ui, tb, tid, bid, floatmax(Float32))
        @test isfinite(ui.dt) && 0.0f0 < ui.dt <= 1.0f0

        # 4. Zero steady-state allocations & zero dynamic dispatch
        function _alloc_begin_end!(u::UIContext, dl::DrawList, v::Rect, d::Float32)::Nothing
            reset!(dl)
            begin_frame!(u, v, d)
            end_frame!(u, dl)
            return nothing
        end
        for d in (0.016f0, NaN32, Inf32, -Inf32, -0.5f0, 1.0f20)
            _alloc_begin_end!(ui, list, vp, d)
            @test (@allocated _alloc_begin_end!(ui, list, vp, d)) == 0
        end

        assert_zero_dynamic_dispatch(begin_frame!, (UIContext, Rect, Float32))
        assert_zero_dynamic_dispatch(Strata._sanitize_dt, (Float32,))
    end
end

@testset "Grid sizing follows the resolved inner width" begin
    grid = Strata._make_node(Strata.NODE_GRID; value = 100f0, gap = 8f0, tb_idx = Int32(3))
    @test Strata._grid_columns(grid, prevfloat(208f0)) == 1
    @test Strata._grid_columns(grid, 208f0) == 2
    @test Strata._grid_columns(grid, 316f0) == 3
    @test Strata._grid_columns(grid, 4096f0) == 3
    for w in (0f0, -1f0, NaN32, Inf32)
        @test Strata._grid_columns(grid, w) == 1
    end
    fixed = Strata._make_node(Strata.NODE_GRID; tb_idx = Int32(5))
    @test Strata._grid_columns(fixed, 1f0) == 5
    assert_zero_dynamic_dispatch(Strata._grid_columns, (LayoutNode, Float32))

    function grid_geometry!(ui, list, w)
        reset!(list)
        begin_frame!(ui, Rect(0f0, 0f0, w, 300f0), 0.016f0)
        begin_vstack!(ui; gap = 0f0)
        idx = Strata.push_node!(ui.layout, Strata._make_node(Strata.NODE_GRID;
            value = 100f0, gap = 8f0, tb_idx = Int32(3), padding = Edges(4f0)))
        Strata._push_parent!(ui.layout, idx)
        for h in (20f0, 40f0, 10f0, 30f0, 15f0)
            ui_rect!(ui, rgba(0, 0, 0); height = h)
        end
        end_container!(ui)
        ui_rect!(ui, rgba(0, 0, 0); height = 8f0)
        end_container!(ui)
        end_frame!(ui, list)
        return nothing
    end
    ui = UIContext(empty_sdf_atlas(), InputState())
    list = DrawList(64)
    for (w, cols, h) in ((324f0, 3, 86f0), (216f0, 2, 109f0), (108f0, 1, 155f0), (324f0, 3, 86f0))
        grid_geometry!(ui, list, w)
        nodes = ui.layout.nodes
        @test nodes[3].rect.h == h
        @test nodes[4].rect.w == 100f0
        @test nodes[4 + cols].rect.x == 4f0
        @test nodes[4 + cols].rect.y == nodes[4].rect.y + nodes[4].rect.h + 8f0
        @test nodes[9].rect.y == h
        @test (@allocated grid_geometry!(ui, list, w)) == 0
    end
end

@testset "Grid spans, track geometry and reflow in a nested pane" begin
    @test grid_columns(prevfloat(316f0), 100f0; gap = 8f0) == 2
    @test grid_columns(316f0, 100f0; gap = 8f0) == 3
    @test grid_columns(316f0, 100f0; gap = 8f0, max_columns = 2) == 2
    @test grid_columns(316f0, NaN32) == 1
    row = Rect(5f0, 10f0, 316f0, 40f0)
    @test grid_cell_rect(row, 3, 2; span = 2, gap = 8f0) == Rect(113f0, 10f0, 208f0, 40f0)
    @test grid_cell_rect(row, 3, 0; span = typemax(Int), gap = 8f0) == row
    @test grid_cell_rect(row, 3, 3; gap = 500f0).w == 0f0
    for w in (1301f0, 1380f0, 1483f0)
        fractional = Rect(0f0, 0f0, w, 24f0)
        first = grid_cell_rect(fractional, 3, 1; gap = 16f0)
        last = grid_cell_rect(fractional, 3, 3; gap = 16f0)
        @test first.w == last.w && last.x + last.w <= w
    end
    assert_zero_dynamic_dispatch(grid_columns, (Float32, Float32))
    assert_zero_dynamic_dispatch(grid_cell_rect, (Rect, Int, Int))
    function spans!(ui, list, w, fixed)
        reset!(list)
        begin_frame!(ui, Rect(0f0, 0f0, w, 400f0), 0.016f0)
        begin_vstack!(ui; gap = 0f0)
        if fixed
            begin_grid!(ui, 3; gap = 8f0)
        else
            begin_responsive_grid!(ui; min_column_width = 100f0, max_columns = 3, gap = 8f0)
        end
        for (i, span, h) in ((1, 2, 24f0), (2, 2, 30f0), (3, 1, 40f0), (4, 9, 50f0))
            begin_grid_cell!(ui; span, id = widget_id(i))
            ui_rect!(ui, ui.theme.accent; height = h)
            end_container!(ui)
        end
        end_container!(ui)
        ui_canvas!(ui, widget_id("next"); height = 5f0, weight = 0f0)
        end_container!(ui)
        end_frame!(ui, list)
    end
    ui = UIContext(empty_sdf_atlas(), InputState())
    list = DrawList()
    for (w, fixed, cols) in ((316f0, true, 3), (316f0, false, 3), (208f0, false, 2),
                             (70f0, false, 1), (316f0, false, 3))
        spans!(ui, list, w, fixed)
        a, b, c, d = ntuple(i -> widget_rect(ui, widget_id(i)), 4)
        @test a == grid_cell_rect(Rect(0f0, 0f0, w, 24f0), cols, 1; span = 2, gap = 8f0)
        @test b.y == 32f0 && b.x == 0f0
        @test b.h == (cols == 3 ? 40f0 : 30f0)
        @test c.y == (cols == 3 ? b.y : b.y + b.h + 8f0)
        @test d.x == 0f0 && d.w == w && d.y == c.y + c.h + 8f0
        @test widget_rect(ui, widget_id("next")).y == d.y + 50f0
        @test (@allocated spans!(ui, list, w, fixed)) == 0
    end
    function flow!(ui, list, w)
        reset!(list)
        begin_frame!(ui, Rect(0f0, 0f0, 900f0, 300f0), 0.016f0)
        begin_hstack!(ui; gap = 0f0)
        begin_vstack!(ui; width = w, gap = 0f0)
        begin_reflow!(ui; stack_below = 300f0, gap = 10f0, padding = Edges(5f0))
        for i in 1:2
            ui_canvas!(ui, widget_id(i); width = 0f0, weight = 1f0, height = Float32(i * 30))
        end
        end_container!(ui)
        ui_canvas!(ui, widget_id(3); weight = 0f0, height = 10f0)
        end_container!(ui)
        end_container!(ui)
        end_frame!(ui, list)
    end
    for w in (310f0, 309f0, 410f0, 200f0)
        flow!(ui, list, w)
        a, b, c = ntuple(i -> widget_rect(ui, widget_id(i)), 3)
        @test a.x == a.y == 5f0
        if w >= 310f0
            @test a.w == b.w == (w - 20f0) / 2
            @test a.x + a.w + 10f0 == b.x && b.y == a.y
            @test c.y == 70f0
        else
            @test a.h == 30f0 && b.h == 60f0
            @test a.w == b.w == w - 10f0 && a.x == b.x
            @test b.y == 45f0 && c.y == 110f0
        end
        @test (@allocated flow!(ui, list, w)) == 0
    end
end

@testset "Responsive grids in a scrolling split pane" begin
    function split_grid!(ui, list, w, h)
        reset!(list)
        begin_frame!(ui, Rect(0f0, 0f0, w, h), 0.016f0)
        begin_split!(ui, widget_id("divider"); default_ratio = 0.5f0, min_px = 0f0)
        begin_scroll!(ui, widget_id("scroll"); padding = Edges(0f0))
        begin_responsive_grid!(ui; min_column_width = 100f0, max_columns = 3,
                               gap = 8f0, row_height = 30f0, id = widget_id("channels"))
        for i in 1:6
            ui_button!(ui, widget_id(i), "Read")
        end
        end_container!(ui)
        end_scroll!(ui)
        split_second!(ui)
        ui_label!(ui, "Details")
        end_split!(ui)
        end_frame!(ui, list)
        return nothing
    end
    ui = UIContext(empty_sdf_atlas(), InputState())
    list = DrawList(512)
    for (width, height, cols) in ((316f0, 80f0, 3), (316f0, 60f0, 2), (200f0, 300f0, 1), (316f0, 80f0, 3))
        w = 2f0 * width + Strata.SPLIT_BAR_PX
        split_grid!(ui, list, w, height)
        first = widget_rect(ui, widget_id(1))
        @test first.h == 30f0
        @test widget_rect(ui, widget_id(cols + 1)).y == first.y + 38f0
        @test widget_rect(ui, widget_id("channels")).h == (6 ÷ cols) * 38f0 - 8f0
        @test (@allocated split_grid!(ui, list, w, height)) == 0
    end
end

@testset "Viewport and scoped container breakpoints" begin
    ui = UIContext(empty_sdf_atlas(), InputState())
    list = DrawList(64)
    function breakpoint_frame!(ui, list, w)
        reset!(list)
        begin_frame!(ui, Rect(0f0, 0f0, w, 120f0), 0.016f0)
        pane = widget_id("pane")
        push_id!(ui, "scope")
        begin_vstack!(ui; id = pane)
        bp = ui_breakpoint(ui, pane)
        end_container!(ui)
        pop_id!(ui)
        other = ui_breakpoint(ui, pane)
        viewport = ui_breakpoint(ui)
        end_frame!(ui, list)
        return (viewport, bp, other, ui_needs_redraw(ui))
    end
    prev = BP_SMALL
    for (w, bp) in ((2240f0, BP_WIDE), (1600f0, BP_LARGE), (1599f0, BP_MEDIUM),
                    (960f0, BP_MEDIUM), (959f0, BP_SMALL))
        @test breakpoint_frame!(ui, list, w) == (bp, prev, BP_SMALL, bp != prev)
        @test breakpoint_frame!(ui, list, w) == (bp, bp, BP_SMALL, false)
        @test (@allocated breakpoint_frame!(ui, list, w)) == 0
        prev = bp
    end
    @test BP_SMALL < BP_MEDIUM < BP_LARGE < BP_WIDE
    assert_zero_dynamic_dispatch(ui_breakpoint, (UIContext, WidgetID))
end

@testset "Responsive page geometry, bounds and overflow" begin
    limits = SizeLimits(; min_width = 120f0, max_width = 480f0, min_height = 60f0, max_height = 300f0)
    bp = Breakpoints(400f0, 600f0, 800f0)
    @test isbitstype(Breakpoints) && isbitstype(SizeLimits) && isbitstype(PageOverflow)
    @test_throws ArgumentError Breakpoints(10f0, 10f0, 15f0)
    @test_throws ArgumentError Breakpoints(1f0, 2f0, Inf32)
    @test_throws ArgumentError SizeLimits(; min_width = 120f0, max_width = 12f0)
    @test_throws ArgumentError SizeLimits(; max_height = NaN32)
    @test constrained_rect(Rect(10f0, 15f0, 300f0, 200f0), limits; width = 40f0, height = 20f0) ==
          Rect(100f0, 15f0, 120f0, 60f0)
    tiny = Rect(5f0, 7f0, 30f0, 20f0)
    @test constrained_rect(tiny, limits) == tiny
    @test page_geometry(tiny; reserved = Edges(60f0)).bounds == Rect(35f0, 27f0, 0f0, 0f0)
    padding = (Edges(2f0, 4f0), Edges(6f0, 8f0), Edges(10f0, 12f0), Edges(14f0, 16f0))
    reserved = Edges(40f0, 20f0, 30f0, 80f0)
    for (i, w) in enumerate((499f0, 500f0, 700f0, 900f0))
        g = page_geometry(Rect(5f0, 10f0, w, 500f0); reserved, padding, breakpoints = bp, limits)
        @test isbits(g)
        @test Int(g.breakpoint) == i - 1
        @test g.available == Rect(85f0, 50f0, w - 100f0, 430f0)
        @test g.bounds.y == 50f0 + padding[i].top
        @test g.bounds.h == 300f0 && g.bounds.w == min(w - 100f0 - 2 * padding[i].left, 480f0)
        @test 2 * g.bounds.x + g.bounds.w == 170f0 + w - 100f0
    end
    function page_frame!(ui, list, policy, w, bp, reserved, padding, limits)
        reset!(list)
        begin_frame!(ui, Rect(5f0, 10f0, w, 500f0), 0.016f0)
        page = begin_page!(ui, widget_id("page"); reserved, padding, limits, breakpoints = bp, overflow = policy)
        seen = ui_breakpoint(ui, widget_id("page"); breakpoints = bp)
        ui_canvas!(ui, widget_id("plot"); height = 800f0, weight = 0f0, width = 0f0)
        end_page!(ui)
        end_frame!(ui, list)
        return page.bounds, seen
    end
    ui, list = UIContext(empty_sdf_atlas(), InputState()), DrawList()
    for overflow in (PAGE_CLIP, PAGE_SCROLL)
        for w in (900f0, 475f0, 900f0)
            r, _ = page_frame!(ui, list, overflow, w, bp, reserved, padding, limits)
            @test ui_needs_redraw(ui) || w == 900f0
            @test r == widget_rect(ui, widget_id("page"))
            @test ui.input_clip_depth == 0
            @test last(page_frame!(ui, list, overflow, w, bp, reserved, padding, limits)) == width_class(r.w, bp)
            @test !ui_needs_redraw(ui)
            @test (@allocated page_frame!(ui, list, overflow, w, bp, reserved, padding, limits)) == 0
        end
        ui.input.wheel_y = -1f0
        ui.input.mouse_x = 10f0
        ui.input.mouse_y = 100f0
        r, _ = page_frame!(ui, list, overflow, 900f0, bp, reserved, padding, limits)
        @test widget_rect(ui, widget_id("plot")).y == r.y
        ui.input.mouse_x = 400f0
        page_frame!(ui, list, overflow, 900f0, bp, reserved, padding, limits)
        @test widget_rect(ui, widget_id("plot")).y == r.y - (overflow == PAGE_SCROLL ? 36f0 : 0f0)
        ui.input.wheel_y = 0f0
    end
    # Tall content must never paint or receive input in the dock.
    bg, fg = rgba(8, 12, 14), rgba(80, 160, 210)
    fb = Framebuffer(120, 100)
    for policy in (PAGE_CLIP, PAGE_SCROLL)
        reset!(list)
        clear!(fb, bg)
        begin_frame!(ui, Rect(0f0, 0f0, 120f0, 100f0), 0.016f0)
        begin_page!(ui, widget_id("bounded"); reserved = Edges(10f0, 10f0, 30f0, 10f0), overflow = policy)
        @test !Strata._hit_visible(ui, ui.viewport, Vec2(30f0, 80f0))
        @test Strata._hit_visible(ui, ui.viewport, Vec2(30f0, 40f0))
        ui_rect!(ui, fg; height = 150f0, radius = 0f0)
        end_page!(ui)
        @test Strata._hit_visible(ui, ui.viewport, Vec2(30f0, 80f0))
        end_frame!(ui, list)
        execute!(fb, list, ui.atlas)
        @test fb.pixels[40 * 120 + 31] == fg.argb
        @test fb.pixels[80 * 120 + 31] == bg.argb
    end
    assert_zero_dynamic_dispatch(width_class, (Float32, Breakpoints))
    assert_zero_dynamic_dispatch(page_geometry, (Rect,))
    assert_zero_dynamic_dispatch(constrained_rect, (Rect, SizeLimits))
end

function _semantic_form!(ui, list, text, options, snapshot, invalid, modal)
    reset!(list)
    begin_frame!(ui, Rect(10f0, 20f0, 440f0, 640f0), 0.016f0)
    begin_vstack!(ui)
    push_id!(ui, "line")
    begin_field!(ui, "Équipement")
    ui_text_input!(ui, widget_id("id"), text; placeholder = "ID")
    end_field!(ui; hint = "Exemple", error = invalid ? "Identifiant requis" : "")
    begin_field!(ui, "État")
    ui_dropdown!(ui, widget_id("state"), Int32(2), options)
    end_field!(ui)
    pop_id!(ui)
    ui_checkbox!(ui, widget_id("check"), "Oui", true)
    ui_toggle!(ui, widget_id("toggle"), "Actif", false)
    ui_slider!(ui, widget_id("level"), "Niveau", 12f0, 0f0, 20f0)
    ui_progress!(ui, 0.6f0)
    begin_disabled!(ui)
    ui_icon_button!(ui, widget_id("save"), ICON_SAVE)
    end_disabled!(ui)
    ui_button!(ui, widget_id("ok"), "OK")
    end_container!(ui)
    if modal
        begin_modal!(ui, widget_id("dialog"), "Fermer")
        ui_button!(ui, widget_id("cancel"), "Annuler")
        end_modal!(ui)
    end
    end_frame!(ui, list)
    accessibility_snapshot!(snapshot, ui; language = "fr-CA")
end

@testset "Visible accessibility semantics" begin
    @test isbitstype(AccessibleNode)
    ui = UIContext(empty_sdf_atlas(), InputState())
    list, text = DrawList(2048), TextBuffer("private")
    options = ["Arrêt", "En cours"]
    s = AccessibilitySnapshot(1)
    push_id!(ui, "line")
    request_focus!(ui, widget_id("id"))
    pop_id!(ui)
    _semantic_form!(ui, list, text, options, s, true, false)
    @test length(s) == 8 && s.language == "fr-CA"
    @test s[1].role == ROLE_TEXTBOX && s[1].focused && s[1].invalid
    @test accessible_name(s, 1) == "Équipement" && accessible_value(s, 1) == ""
    @test accessible_description(s, 1) == "Identifiant requis"
    @test s[1].id != widget_id("id")
    @test s[2].role == ROLE_COMBOBOX && !s[2].expanded
    @test accessible_name(s, 2) == "État" && accessible_value(s, 2) == options[2]
    @test s[3].role == ROLE_CHECKBOX && s[3].checked
    @test s[4].role == ROLE_SWITCH && !s[4].checked
    @test s[5].role == ROLE_SLIDER && s[5].value == 12f0
    @test s[6].role == ROLE_PROGRESS && s[6].value == 0.6f0
    @test s[7].role == ROLE_BUTTON && s[7].disabled && isempty(accessible_name(s,7))
    set_accessible_name!(s, 7, "Enregistrer")
    @test accessible_name(s, 7) == "Enregistrer"
    @test !s[8].disabled && accessible_name(s,8) == "OK"
    ui.focus.show_ring = false
    accessibility_snapshot!(s, ui)
    @test s[1].focused && isempty(accessible_name(s,7))
    @test (@allocated _semantic_form!(ui, list, text, options, s, false, false)) == 0
    @test !s[1].invalid && accessible_description(s, 1) == "Exemple"
    @test !request_focus!(ui, s[6]) && !request_focus!(ui, s[7])
    @test request_focus!(ui, s[2]) && ui_needs_redraw(ui)
    _semantic_form!(ui, list, text, options, s, false, false)
    @test s[2].focused && !s[1].focused
    ui.input.last_key = KEY_RETURN
    _semantic_form!(ui, list, text, options, s, false, false)
    @test s[2].expanded
    ui.input.last_key = 0
    _semantic_form!(ui, list, text, options, s, false, true)
    @test length(s) == 2 && s[1].role == ROLE_DIALOG && accessible_name(s, 1) == "Fermer"
    @test accessible_name(s, 2) == "Annuler"
    @test_throws BoundsError accessible_name(s, 3)
    @test_throws BoundsError set_accessible_name!(s, 0, "")
    reset!(list)
    begin_frame!(ui, Rect(0f0,0f0,320f0,240f0), 0.016f0)
    begin_vstack!(ui)
    begin_scroll!(ui, widget_id("scroll"); height = 60f0, weight = 0f0, padding = Edges(0f0), gap = 0f0)
    for i in 1:4
        ui_button!(ui, widget_id(i), "Row"; height = 40f0)
    end
    end_scroll!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    accessibility_snapshot!(s, ui)
    @test length(s) == 2 && s[2].bounds.h < 40f0
    @test s[2].bounds.y + s[2].bounds.h <= 60f0
    assert_zero_dynamic_dispatch(accessibility_snapshot!, (AccessibilitySnapshot, UIContext))
end


@testset "Hot-Path Optimizations Regression Tests" begin
    @testset "WidgetStateStore compact ids array invariants & 0-alloc probing" begin
        store = WidgetStateStore(16)
        ids = [widget_id("hp_widget_" * string(i)) for i in 1:40]
        # Insert enough entries to trigger growth + compaction
        for i in 1:20
            slot = state_get_or_insert!(store, ids[i], UInt32(1))
            @test slot > Int32(0)
            @test store.ids[slot] == ids[i].raw
            @test store.entries[slot].id.raw == ids[i].raw
        end
        # Same-frame re-query hits without mutating slot or allocating
        s1 = state_get_or_insert!(store, ids[5], UInt32(1))
        @test state_find_slot(store, ids[5]) == s1
        alloc_find = @allocated state_find_slot(store, ids[5])
        alloc_get = @allocated state_get_or_insert!(store, ids[5], UInt32(1))
        @test alloc_find == 0
        @test alloc_get == 0
        # Advance frame so first 20 expire, insert 20 new entries to trigger compaction
        for i in 21:40
            slot = state_get_or_insert!(store, ids[i], UInt32(10))
            @test slot > Int32(0)
        end
        # Verify parallel ids/entries invariant across entire table
        @test length(store.ids) == Int(store.capacity)
        @test length(store.entries) == Int(store.capacity)
        for idx in 1:Int(store.capacity)
            @test store.ids[idx] == store.entries[idx].id.raw
        end
        for i in 21:40
            @test state_find_slot(store, ids[i]) > Int32(0)
        end
        for i in 1:20
            @test state_find_slot(store, ids[i]) == Int32(0)
        end
    end

    @testset "ASCII fast-path parity & 0-alloc in font_atlas" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        samples = [
            "",
            "Hello, Strata 1.7!",
            "Pressure: 1.42e-7 Torr | 294.3 K",
            "Chamber μ-Torr ΔP 25°C 100Ω",
            "Tab\tNewline\nCtrl\x01End",
        ]
        for s in samples, mono in (false, true), bold in (false, true)
            w_str = measure_text_width(atlas, s, 15.0f0; mono = mono, bold = bold)
            bytes = Vector{UInt8}(codeunits(s))
            w_bytes = measure_bytes_width(atlas, bytes, Int32(length(bytes)), 15.0f0; mono = mono, bold = bold)
            @test w_str == w_bytes
            # Warmup then verify 0 B allocation
            measure_text_width(atlas, s, 15.0f0; mono = mono, bold = bold)
            @test (@allocated measure_text_width(atlas, s, 15.0f0; mono = mono, bold = bold)) == 0
            @test (@allocated measure_bytes_width(atlas, bytes, Int32(length(bytes)), 15.0f0; mono = mono, bold = bold)) == 0
        end
        dl = DrawList(256)
        draw_sdf_text!(dl, atlas, 10.0f0, 20.0f0, "Nominal 98.4%", 14.0f0, rgba(255, 255, 255))
        reset!(dl)
        @test (@allocated draw_sdf_text!(dl, atlas, 10.0f0, 20.0f0, "Nominal 98.4%", 14.0f0, rgba(255, 255, 255))) == 0
    end

    @testset "GL batch merging & redundant CMD_SET_CLIP skip" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        dl = DrawList(64)
        mesh = Strata.MeshBuffer()
        # Repeated identical set_clip! calls must coalesce into 1 batch
        set_clip!(dl, 10.0f0, 20.0f0, 200.0f0, 100.0f0)
        draw!(dl, Rect(12.0f0, 22.0f0, 40.0f0, 20.0f0), Fill(rgba(255, 0, 0)))
        set_clip!(dl, 10.0f0, 20.0f0, 200.0f0, 100.0f0)
        draw!(dl, Rect(60.0f0, 22.0f0, 40.0f0, 20.0f0), Fill(rgba(0, 255, 0)))
        # Different clip must split into a second batch
        set_clip!(dl, 50.0f0, 40.0f0, 100.0f0, 80.0f0)
        draw!(dl, Rect(55.0f0, 45.0f0, 30.0f0, 20.0f0), Fill(rgba(0, 0, 255)))
        reset_clip!(dl)
        draw!(dl, Rect(0.0f0, 0.0f0, 10.0f0, 10.0f0), Fill(rgba(255, 255, 255)))
        # Redundant reset_clip! must stay merged into the 3rd batch
        reset_clip!(dl)
        draw!(dl, Rect(20.0f0, 0.0f0, 10.0f0, 10.0f0), Fill(rgba(200, 200, 200)))
        Strata.tessellate!(mesh, dl, atlas, Int32(320), Int32(240), 1.0f0, 1.0f0)
        @test mesh.bcount == Int32(3)
        @test mesh.batches[1].index_count == Int32(12)
        @test mesh.batches[2].index_count == Int32(6)
        @test mesh.batches[3].index_count == Int32(12)
        @test (@allocated Strata.tessellate!(mesh, dl, atlas, Int32(320), Int32(240), 1.0f0, 1.0f0)) == 0
    end

    @testset "CPU shadow & rounded-rect stroke bit-exact parity" begin
        fb = Framebuffer(160, 120)
        # Reassociating half-extents and radius changes rounding at this pixel.
        probe = Framebuffer(64, 64)
        clear!(probe, rgba(4, 8, 34))
        shadow = DropShadow(28.210468f0, 2.5537682f0, 48.9161f0, 28.52436f0,
                            3.9376287f0, 19.890846f0, -2.9129906f0, -2f0, 2f0, true)
        rasterize!(probe, shadow, Fill(rgba(21, 109, 210, 147)))
        @test probe.pixels[8 * 64 + 24 + 1] == 0xff071b43

        # Reference shadow pixel check (knockout=true and knockout=false, fractional coords, clipped)
        for knockout in (true, false), spread in (0.0f0, 3.0f0, -2.0f0), (dx, dy) in ((0.0f0, 6.0f0), (-4.0f0, -3.0f0))
            clear!(fb, rgba(16, 24, 40))
            sh = DropShadow(32.5f0, 24.5f0, 84.0f0, 60.0f0, 12.0f0, 14.0f0, spread, dx, dy, knockout)
            col = rgba(0, 0, 0, 140)
            rasterize!(fb, sh, Fill(col))
            # Build exact reference framebuffer with original scalar formula
            fb_ref = Framebuffer(160, 120)
            clear!(fb_ref, rgba(16, 24, 40))
            x, y, w, h = sh.x, sh.y, sh.w, sh.h
            r = Strata._glass_mag(sh.radius)
            b = Strata._glass_mag(sh.blur)
            dx_u = Strata._unpack_i8_px(Strata._pack_i8_px(sh.dx))
            dy_u = Strata._unpack_i8_px(Strata._pack_i8_px(sh.dy))
            chx = w * 0.5f0; chy = h * 0.5f0
            ccx = x + chx; ccy = y + chy
            scx = ccx + dx_u; scy = ccy + dy_u
            shx = chx + spread; shy = chy + spread
            rs = clamp(r + spread, 0.0f0, min(shx, shy))
            rc = clamp(r, 0.0f0, min(chx, chy))
            sigma = max(b * 0.5f0, 1.0f-3)
            pad = 3.0f0 * sigma + 1.0f0
            rx0 = clamp(floor(Int, scx - shx - pad), 0, 160)
            ry0 = clamp(floor(Int, scy - shy - pad), 0, 120)
            rx1 = clamp(ceil(Int, scx + shx + pad), rx0, 160)
            ry1 = clamp(ceil(Int, scy + shy + pad), ry0, 120)
            fa = Float32(Strata.color_a(col))
            for py_i in ry0:(ry1 - 1), px_i in rx0:(rx1 - 1)
                px = Float32(px_i) + 0.5f0
                py = Float32(py_i) + 0.5f0
                knock = knockout ? Strata._shadow_knockout(px, py, ccx, ccy, chx, chy, rc) : 1.0f0
                if knock > 0.0f0
                    d = Strata._glass_rounded_box_sdf(px, py, scx, scy, shx, shy, rs)
                    cov = Strata._shadow_coverage(d, sigma)
                    eff_a = Strata._quant_u8(fa * cov * knock + Strata._glass_dither(px_i, py_i))
                    if eff_a > 0x00000000
                        idx = py_i * 160 + px_i + 1
                        fb_ref.pixels[idx] = Strata.blend_argb(fb_ref.pixels[idx], col.argb, eff_a)
                    end
                end
            end
            @test fb.pixels == fb_ref.pixels
        end
    end
end
