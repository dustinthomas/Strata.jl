using Test
using Strata

@testset "M11-S4: Desktop Widgets (Separator, Badge, RadioGroup, RangeSlider, Popover, WrappedText)" begin
    atlas = empty_sdf_atlas()
    inp = InputState()
    ui = UIContext(atlas, inp)
    list = DrawList(4096)

    opts = ["Alpha", "Beta", "Gamma"]
    sel = Ref(Int32(1))
    rlo = Ref(0.2f0)
    rhi = Ref(0.8f0)
    pop_open = Ref(true)
    pop_btn_clicked = Ref(false)

    function render_widgets!(click_pop_btn::Bool = false)
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
        begin_vstack!(ui; gap = 6.0f0, padding = Edges(10.0f0), weight = 1.0f0)
        ui_separator!(ui; label = "Section")
        ui_separator!(ui; vertical = true)
        ui_badge!(ui, "LIVE"; color = ui.theme.success)
        sel[] = ui_radio_group!(ui, widget_id("m11_radio"), opts, sel[])
        rlo[], rhi[] = ui_range_slider!(ui, widget_id("m11_range"), rlo[], rhi[], 0.0f0, 1.0f0; label = "Band")
        ui_text_wrapped!(ui, "Strata renders zero-allocation desktop interfaces cleanly across CPU and OpenGL backends."; width = 180.0f0)
        end_container!(ui)
        anchor = Rect(20.0f0, 20.0f0, 100.0f0, 32.0f0)
        pop_open[] = begin_popover!(ui, widget_id("m11_pop"), anchor, pop_open[]; width = 220.0f0, height = 120.0f0)
        if pop_open[]
            if ui_button!(ui, widget_id("m11_pop_ok"), "Inside Popover")
                pop_btn_clicked[] = true
            end
            end_popover!(ui)
        end
        end_frame!(ui, list)
    end

    # Warmup frames
    render_widgets!()
    render_widgets!()
    @test length(list) > 0
    @test widget_rect(ui, widget_id("m11_pop")).w ≈ 220.0f0

    # Radio click on option 2
    r2 = widget_rect(ui, WidgetID(widget_id("m11_radio").raw ⊻ (UInt64(2) * 0x9e3779b97f4a7c15)))
    @test r2.w > 0.0f0
    pop_open[] = false
    render_widgets!()
    inp.mouse_x = r2.x + 10.0f0
    inp.mouse_y = r2.y + r2.h * 0.5f0
    inp.mouse_clicked = true
    render_widgets!()
    @test sel[] == Int32(2)
    inp.mouse_clicked = false

    # Range slider drag on hi thumb
    rr = widget_rect(ui, widget_id("m11_range"))
    @test rr.w > 0.0f0
    tx0 = rr.x + 8.0f0
    tw = rr.w - 16.0f0
    inp.mouse_x = tx0 + tw * 0.8f0
    inp.mouse_y = rr.y + rr.h - 12.0f0
    inp.mouse_clicked = true
    inp.mouse_down = true
    render_widgets!()
    inp.mouse_clicked = false
    inp.mouse_x = tx0 + tw * 0.6f0
    render_widgets!()
    @test rhi[] < 0.7f0
    @test rhi[] >= rlo[]
    inp.mouse_down = false
    render_widgets!()

    # Popover outside click & Escape dismissal
    pop_open[] = true
    render_widgets!()
    @test pop_open[] == true
    inp.mouse_x = 700.0f0
    inp.mouse_y = 500.0f0
    inp.mouse_clicked = true
    render_widgets!()
    @test pop_open[] == false
    inp.mouse_clicked = false

    pop_open[] = true
    render_widgets!()
    inp.last_key = KEY_ESCAPE
    render_widgets!()
    @test pop_open[] == false
    inp.last_key = Int32(0)

    # Zero steady-state allocations
    pop_open[] = false
    render_widgets!()
    alloc = @allocated render_widgets!()
    @test alloc == 0

    # Disabled scope + multi-byte UTF-8 wrapped text
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 300.0f0), 0.016f0)
    begin_vstack!(ui; gap = 4.0f0)
    begin_disabled!(ui, true)
    ui_separator!(ui; label = "Locked")
    ui_badge!(ui, "OFF")
    @test ui_radio_group!(ui, widget_id("m11_dis_rad"), opts, Int32(1)) == Int32(1)
    @test ui_range_slider!(ui, widget_id("m11_dis_rng"), 0.2f0, 0.8f0, 0.0f0, 1.0f0) == (0.2f0, 0.8f0)
    end_disabled!(ui)
    ui_text_wrapped!(ui, "ΔT=25.0°C…ΔP=1.2e-6Torr"; width = 60.0f0)
    end_container!(ui)
    end_frame!(ui, list)
    @test length(list) > 0
end


@testset "P3-B: Chips, Button Groups & Cards" begin
    atlas = empty_sdf_atlas()
    inp = InputState()
    ui = UIContext(atlas, inp)
    list = DrawList(4096)
    vp = Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0)

    # 1. ui_chip! click vs close hit-test, selected/disabled, keyboard, wrap, 0 B/frame
    @testset "ui_chip!" begin
        sel = Ref(false)
        closed_cnt = Ref(0)
        clicked_cnt = Ref(0)
        show_c1 = Ref(true)
        c1_id = widget_id("p3b_chip_close")
        c2_id = widget_id("p3b_chip_plain")

        function render_chips!()
            reset!(list)
            begin_frame!(ui, vp, 0.016f0)
            begin_wrap!(ui; gap = 6.0f0, row_gap = 6.0f0, width = 120.0f0)
            if show_c1[]
                res1 = ui_chip!(ui, c1_id, "Filter Tag"; selected = sel[], closable = true, icon = ICON_FILTER)
                if res1[1]
                    clicked_cnt[] += 1
                    sel[] = !sel[]
                end
                if res1[2]
                    closed_cnt[] += 1
                end
            end
            res2 = ui_chip!(ui, c2_id, "Static Chip"; selected = false, closable = false)
            res2[1] && (clicked_cnt[] += 1)
            ui_chip!(ui, widget_id("p3b_chip_w1"), "Wrap Alpha"; variant = VARIANT_OUTLINE)
            ui_chip!(ui, widget_id("p3b_chip_w2"), "Wrap Beta"; variant = VARIANT_SUBTLE)
            ui_chip!(ui, widget_id("p3b_chip_w3"), "Wrap Gamma"; variant = VARIANT_PRIMARY)
            end_wrap!(ui)
            end_frame!(ui, list)
            return res2
        end

        @test render_chips!() isa Tuple{Bool, Bool}
        render_chips!()
        r1 = widget_rect(ui, c1_id)
        r2 = widget_rect(ui, c2_id)
        @test r1.w > 0.0f0 && r1.h > 0.0f0
        @test r2.w > 0.0f0 && r2.h > 0.0f0

        # Multi-row wrapping check (narrow viewport forces wrap)
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 120.0f0, 400.0f0), 0.016f0)
        begin_wrap!(ui; gap = 6.0f0, row_gap = 6.0f0)
        ui_chip!(ui, widget_id("p3b_wrap_a"), "Wrap Alpha"; variant = VARIANT_OUTLINE)
        ui_chip!(ui, widget_id("p3b_wrap_b"), "Wrap Beta"; variant = VARIANT_SUBTLE)
        ui_chip!(ui, widget_id("p3b_wrap_c"), "Wrap Gamma"; variant = VARIANT_PRIMARY)
        end_wrap!(ui)
        end_frame!(ui, list)
        @test widget_rect(ui, widget_id("p3b_wrap_c")).y > widget_rect(ui, widget_id("p3b_wrap_a")).y

        # Body click -> (true, false), toggles selected
        inp.mouse_x = r1.x + r1.w * 0.35f0
        inp.mouse_y = r1.y + r1.h * 0.5f0
        inp.mouse_clicked = true
        render_chips!()
        @test clicked_cnt[] == 1
        @test closed_cnt[] == 0
        @test sel[] == true
        inp.mouse_clicked = false

        # Close x click -> (false, true), must NOT report clicked
        inp.mouse_x = r1.x + r1.w - 8.0f0
        inp.mouse_y = r1.y + r1.h * 0.5f0
        inp.mouse_clicked = true
        render_chips!()
        @test clicked_cnt[] == 1
        @test closed_cnt[] == 1
        inp.mouse_clicked = false

        # closable=false: clicking right edge is body click, never close
        inp.mouse_x = r2.x + r2.w - 4.0f0
        inp.mouse_y = r2.y + r2.h * 0.5f0
        inp.mouse_clicked = true
        render_chips!()
        @test clicked_cnt[] == 2
        @test closed_cnt[] == 1
        inp.mouse_clicked = false

        # Keyboard activation when focused on c1: Space -> click, Delete -> close
        request_focus!(ui, c1_id)
        inp.last_key = KEY_SPACE
        render_chips!()
        @test clicked_cnt[] == 3
        @test closed_cnt[] == 1
        inp.last_key = KEY_DELETE
        render_chips!()
        @test clicked_cnt[] == 3
        @test closed_cnt[] == 2
        inp.last_key = Int32(0)

        # Same-frame chord invariants: ui_chip! must NEVER return (true, true); closed wins
        # 1) Same-frame close-x click + Enter on focused closable chip => (false, true)
        request_focus!(ui, c1_id)
        inp.mouse_x = r1.x + r1.w - 8.0f0
        inp.mouse_y = r1.y + r1.h * 0.5f0
        inp.mouse_clicked = true
        inp.last_key = KEY_RETURN
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        res_chord1 = ui_chip!(ui, c1_id, "Filter Tag"; selected = sel[], closable = true, icon = ICON_FILTER)
        end_frame!(ui, list)
        @test res_chord1 == (false, true)
        inp.mouse_clicked = false
        inp.last_key = Int32(0)

        # 2) Same-frame body click + Delete on focused closable chip => (false, true)
        request_focus!(ui, c1_id)
        inp.mouse_x = r1.x + r1.w * 0.35f0
        inp.mouse_y = r1.y + r1.h * 0.5f0
        inp.mouse_clicked = true
        inp.last_key = KEY_DELETE
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        res_chord2 = ui_chip!(ui, c1_id, "Filter Tag"; selected = sel[], closable = true, icon = ICON_FILTER)
        end_frame!(ui, list)
        @test res_chord2 == (false, true)
        inp.mouse_clicked = false
        inp.last_key = Int32(0)

        # 3) Same-frame body click + Backspace on focused closable chip => (false, true)
        request_focus!(ui, c1_id)
        inp.mouse_x = r1.x + r1.w * 0.35f0
        inp.mouse_y = r1.y + r1.h * 0.5f0
        inp.mouse_clicked = true
        inp.last_key = KEY_BACKSPACE
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        res_chord3 = ui_chip!(ui, c1_id, "Filter Tag"; selected = sel[], closable = true, icon = ICON_FILTER)
        end_frame!(ui, list)
        @test res_chord3 == (false, true)
        inp.mouse_clicked = false
        inp.last_key = Int32(0)

        # 4) Non-closable chip + Delete / Backspace => (false, false); body click + Delete => (true, false)
        request_focus!(ui, c2_id)
        inp.last_key = KEY_DELETE
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        res_nc_del = ui_chip!(ui, c2_id, "Static Chip"; selected = false, closable = false)
        end_frame!(ui, list)
        @test res_nc_del == (false, false)
        inp.last_key = KEY_BACKSPACE
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        res_nc_bs = ui_chip!(ui, c2_id, "Static Chip"; selected = false, closable = false)
        end_frame!(ui, list)
        @test res_nc_bs == (false, false)
        inp.mouse_x = r2.x + r2.w * 0.5f0
        inp.mouse_y = r2.y + r2.h * 0.5f0
        inp.mouse_clicked = true
        inp.last_key = KEY_DELETE
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        res_nc_click_del = ui_chip!(ui, c2_id, "Static Chip"; selected = false, closable = false)
        end_frame!(ui, list)
        @test res_nc_click_del == (true, false)
        inp.mouse_clicked = false
        inp.last_key = Int32(0)
        # Re-establish layout rects for render_chips! before allocation check
        render_chips!()
        r1 = widget_rect(ui, c1_id)
        r2 = widget_rect(ui, c2_id)

        # Selected vs unselected rendering color difference
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        ui_chip!(ui, widget_id("p3b_chip_sel"), "Sel"; selected = true)
        ui_chip!(ui, widget_id("p3b_chip_unsel"), "Unsel"; selected = false)
        end_frame!(ui, list)
        nodes = ui.layout.nodes
        cnt = Int(ui.layout.count)
        i_sel = findfirst(k -> nodes[k].id == Strata._scoped_id(ui, widget_id("p3b_chip_sel")), 1:cnt)
        i_unsel = findfirst(k -> nodes[k].id == Strata._scoped_id(ui, widget_id("p3b_chip_unsel")), 1:cnt)
        @test i_sel !== nothing && i_unsel !== nothing
        @test nodes[i_sel].color_bg != nodes[i_unsel].color_bg

        # Disabled dims and ignores real pointer press+release on body and close x
        # (and the identical pointer sequence on an enabled chip returns click/close)
        dis_id = widget_id("p3b_chip_dis")
        en_id = widget_id("p3b_chip_en_ctrl")
        dis_inp = InputState()
        dis_ui = UIContext(atlas, dis_inp)
        function run_chip_frame(u::UIContext, cid::WidgetID, disabled::Bool)
            reset!(list)
            begin_frame!(u, vp, 0.016f0)
            begin_hstack!(u; align = ALIGN_START)
            disabled && begin_disabled!(u, true)
            res = ui_chip!(u, cid, "Locked"; closable = true)
            disabled && end_disabled!(u)
            end_container!(u)
            end_frame!(u, list)
            return res
        end
        # Frame 1: lay out disabled chip so widget_rect is non-empty
        @test run_chip_frame(dis_ui, dis_id, true) == (false, false)
        r_dis = widget_rect(dis_ui, dis_id)
        @test r_dis.w > 0.0f0 && r_dis.h > 0.0f0
        # Move pointer over body, press + release -> (false, false)
        dis_inp.mouse_x = r_dis.x + r_dis.w * 0.35f0
        dis_inp.mouse_y = r_dis.y + r_dis.h * 0.5f0
        dis_inp.mouse_clicked = true
        dis_inp.mouse_down = true
        @test run_chip_frame(dis_ui, dis_id, true) == (false, false)
        dis_inp.mouse_clicked = false
        dis_inp.mouse_down = false
        @test run_chip_frame(dis_ui, dis_id, true) == (false, false)
        # Move pointer over close x, press + release -> (false, false)
        dis_inp.mouse_x = r_dis.x + r_dis.w - 8.0f0
        dis_inp.mouse_y = r_dis.y + r_dis.h * 0.5f0
        dis_inp.mouse_clicked = true
        dis_inp.mouse_down = true
        @test run_chip_frame(dis_ui, dis_id, true) == (false, false)
        dis_inp.mouse_clicked = false
        dis_inp.mouse_down = false
        @test run_chip_frame(dis_ui, dis_id, true) == (false, false)

        # Control: identical sequence on an enabled chip returns (true, false) then (false, true)
        en_inp = InputState()
        en_ui = UIContext(atlas, en_inp)
        @test run_chip_frame(en_ui, en_id, false) == (false, false)
        r_en = widget_rect(en_ui, en_id)
        @test r_en.w > 0.0f0 && r_en.h > 0.0f0
        en_inp.mouse_x = r_en.x + r_en.w * 0.35f0
        en_inp.mouse_y = r_en.y + r_en.h * 0.5f0
        en_inp.mouse_clicked = true
        en_inp.mouse_down = true
        @test run_chip_frame(en_ui, en_id, false) == (true, false)
        en_inp.mouse_clicked = false
        en_inp.mouse_down = false
        @test run_chip_frame(en_ui, en_id, false) == (false, false)
        en_inp.mouse_x = r_en.x + r_en.w - 8.0f0
        en_inp.mouse_y = r_en.y + r_en.h * 0.5f0
        en_inp.mouse_clicked = true
        en_inp.mouse_down = true
        @test run_chip_frame(en_ui, en_id, false) == (false, true)
        en_inp.mouse_clicked = false
        en_inp.mouse_down = false
        @test run_chip_frame(en_ui, en_id, false) == (false, false)

        # Zero steady-state allocations
        for _ in 1:3
            render_chips!()
        end
        @test (@allocated render_chips!()) == 0

        # Regression (#214): unconstrained chips must never clip short labels with ellipsis
        @testset "Intrinsic width & no ellipsis (#214)" begin
            reg_labels = ("All (8)", "Productive (3)", "Engineering (1)")
            reg_sizes = (SIZE_XS, SIZE_SM, SIZE_MD, SIZE_LG)
            reg_aligns = (TEXT_START, TEXT_CENTER, TEXT_END)

            function _chip_glyph_stats(dl::DrawList)
                sdf_cnt = 0
                sdf_ell = 0
                bmp_cnt = 0
                bmp_dots = 0
                @inbounds for k in 1:Int(dl.count)
                    c = dl.commands[k]
                    if c.kind == Strata.CMD_SDF_GLYPH
                        sdf_cnt += 1
                        c.extra == 0x97 && (sdf_ell += 1)
                    elseif c.kind == Strata.CMD_GLYPH
                        bmp_cnt += 1
                        c.extra == UInt8('.') && (bmp_dots += 1)
                    end
                end
                return (sdf_cnt, sdf_ell, bmp_cnt, bmp_dots)
            end

            function _check_unconstrained_chips(test_atlas::SDFFontAtlas)
                reg_inp = InputState()
                reg_ui = UIContext(test_atlas, reg_inp)
                reg_list = DrawList(4096)
                reg_vp = Rect(0.0f0, 0.0f0, 1200.0f0, 600.0f0)
                cid = widget_id("chip_214_reg")
                for sz in reg_sizes, ic in (ICON_NONE, ICON_FILTER), cl in (false, true), ta in reg_aligns
                    for lbl in reg_labels
                        # Non-zero left padding exercises Float32 r.x cancellation path
                        reset!(reg_list)
                        begin_frame!(reg_ui, reg_vp, 0.016f0)
                        begin_hstack!(reg_ui; gap = 8.0f0, padding = Edges(0.0f0, 0.0f0, 0.0f0, 273.5f0))
                        ui_chip!(reg_ui, cid, lbl; size = sz, icon = ic, closable = cl, text_align = ta)
                        end_container!(reg_ui)
                        end_frame!(reg_ui, reg_list)

                        r = widget_rect(reg_ui, cid)
                        _, fs, pad_x, close_sz = Strata._resolve_chip_metrics(reg_ui.theme, sz)
                        tw = measure_text_width(test_atlas, lbl, fs)
                        isz = ic != ICON_NONE ? clamp(fs * 0.85f0, 10.0f0, 18.0f0) : 0.0f0
                        icon_w = ic != ICON_NONE ? (isz + 5.0f0) : 0.0f0
                        close_w = cl ? (close_sz + 6.0f0) : 0.0f0
                        @test r.x == 273.5f0
                        @test r.w >= tw + pad_x * 2.0f0 + icon_w + close_w

                        sc, se, bc, bd = _chip_glyph_stats(reg_list)
                        expected_glyphs = count(ch -> !isspace(ch), lbl)
                        if test_atlas.loaded
                            @test se == 0
                            @test sc == expected_glyphs
                        else
                            @test bd == 0
                            @test bc == expected_glyphs
                        end
                    end
                end

                # Constrained parent still truncates with ellipsis
                narrow_id = widget_id("chip_214_narrow")
                reset!(reg_list)
                begin_frame!(reg_ui, Rect(0.0f0, 0.0f0, 80.0f0, 400.0f0), 0.016f0)
                begin_wrap!(reg_ui; gap = 6.0f0, row_gap = 6.0f0, width = 80.0f0)
                ui_chip!(reg_ui, narrow_id, "Engineering (1)"; size = SIZE_MD, icon = ICON_FILTER, closable = true)
                end_wrap!(reg_ui)
                end_frame!(reg_ui, reg_list)
                nr = widget_rect(reg_ui, narrow_id)
                @test nr.w <= 80.0f0
                sc, se, bc, bd = _chip_glyph_stats(reg_list)
                if test_atlas.loaded
                    @test se > 0
                else
                    @test bd == 3
                end

                # Steady-state 0 B/frame check for multi-chip row
                id1 = widget_id("chip_214_a")
                id2 = widget_id("chip_214_b")
                id3 = widget_id("chip_214_c")
                function render_reg_row!()
                    reset!(reg_list)
                    begin_frame!(reg_ui, reg_vp, 0.016f0)
                    begin_hstack!(reg_ui; gap = 8.0f0, padding = Edges(0.0f0, 0.0f0, 0.0f0, 273.5f0))
                    ui_chip!(reg_ui, id1, "All (8)"; size = SIZE_SM, icon = ICON_FILTER, closable = true)
                    ui_chip!(reg_ui, id2, "Productive (3)"; size = SIZE_MD, closable = true)
                    ui_chip!(reg_ui, id3, "Engineering (1)"; size = SIZE_LG, icon = ICON_FILTER)
                    end_container!(reg_ui)
                    end_frame!(reg_ui, reg_list)
                    return nothing
                end
                for _ in 1:3
                    render_reg_row!()
                end
                @test (@allocated render_reg_row!()) == 0
            end

            _check_unconstrained_chips(atlas)
            ttf_atlas = Strata._load_app_atlas()
            if ttf_atlas.loaded
                _check_unconstrained_chips(ttf_atlas)
            end
        end
    end

    # 2. begin_button_group! / end_button_group!
    @testset "begin_button_group! / end_button_group!" begin
        # Outside group: solo ui_button! & ui_icon_button! draw commands must match pre-P3-B origin/master (commit fae5ddc).
        # Reference DrawCommand tuples captured from git archive fae5ddc (/tmp/strata-p3b-ref) via
        # ~/herdr-prompts/style-diff/capture_solo_buttons_fae5ddc.jl on empty_sdf_atlas().
        cmd_tuple(c::Strata.DrawCommand) = (c.kind, c.p0, c.p1, c.p2, c.p3, c.p4, c.p5, c.aux, c.color, c.extra, c._pad1, c._pad2)

        ref_solo_btn_primary_md_normal = [
            (Strata.CMD_FILL_ROUNDED_RECT, 0.0f0, 0.0f0, 96.0f0, 36.0f0, 0.0f0, 0.0f0, 6.0f0, ColorRGBA(0xf12b6cee), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_ROUNDED_RECT, 0.0f0, 0.0f0, 96.0f0, 36.0f0, 6.0f0, 0.0f0, 2.0f0, ColorRGBA(0xff93c5fd), 0x00, 0x00, 0x00),
            (Strata.CMD_SET_CLIP, 4.0f0, 2.0f0, 88.0f0, 32.0f0, 0.0f0, 0.0f0, 0.0f0, ColorRGBA(0x00000000), 0x00, 0x00, 0x00),
            (Strata.CMD_GLYPH, 24.0f0, 7.075f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 2.0f0, ColorRGBA(0xffffffff), 0x53, 0x00, 0x00),
            (Strata.CMD_GLYPH, 36.0f0, 7.075f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 2.0f0, ColorRGBA(0xffffffff), 0x6f, 0x00, 0x00),
            (Strata.CMD_GLYPH, 48.0f0, 7.075f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 2.0f0, ColorRGBA(0xffffffff), 0x6c, 0x00, 0x00),
            (Strata.CMD_GLYPH, 60.0f0, 7.075f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 2.0f0, ColorRGBA(0xffffffff), 0x6f, 0x00, 0x00),
            (Strata.CMD_RESET_CLIP, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, ColorRGBA(0x00000000), 0x00, 0x00, 0x00),
        ]
        ref_solo_btn_secondary_sm_hovered = [
            (Strata.CMD_FILL_ROUNDED_RECT, 0.0f0, 0.0f0, 80.0f0, 28.0f0, 0.0f0, 0.0f0, 6.0f0, ColorRGBA(0xf2172033), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_ROUNDED_RECT, 0.0f0, 0.0f0, 80.0f0, 28.0f0, 6.0f0, 0.0f0, 2.0f0, ColorRGBA(0xff475569), 0x00, 0x00, 0x00),
            (Strata.CMD_SET_CLIP, 4.0f0, 2.0f0, 72.0f0, 24.0f0, 0.0f0, 0.0f0, 0.0f0, ColorRGBA(0x00000000), 0x00, 0x00, 0x00),
            (Strata.CMD_GLYPH, 16.0f0, 4.8f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 2.0f0, ColorRGBA(0xffffffff), 0x53, 0x00, 0x00),
            (Strata.CMD_GLYPH, 28.0f0, 4.8f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 2.0f0, ColorRGBA(0xffffffff), 0x61, 0x00, 0x00),
            (Strata.CMD_GLYPH, 40.0f0, 4.8f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 2.0f0, ColorRGBA(0xffffffff), 0x76, 0x00, 0x00),
            (Strata.CMD_GLYPH, 52.0f0, 4.8f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 2.0f0, ColorRGBA(0xffffffff), 0x65, 0x00, 0x00),
            (Strata.CMD_RESET_CLIP, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, ColorRGBA(0x00000000), 0x00, 0x00, 0x00),
        ]
        ref_solo_btn_outline_lg_focused = [
            (Strata.CMD_FILL_ROUNDED_RECT, 0.0f0, 0.0f0, 136.0f0, 44.0f0, 0.0f0, 0.0f0, 10.200001f0, ColorRGBA(0x1c020407), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_ROUNDED_RECT, 0.0f0, 0.0f0, 136.0f0, 44.0f0, 10.200001f0, 0.0f0, 2.4f0, ColorRGBA(0xdc93c5fd), 0x00, 0x00, 0x00),
            (Strata.CMD_SET_CLIP, 4.0f0, 2.0f0, 128.0f0, 40.0f0, 0.0f0, 0.0f0, 0.0f0, ColorRGBA(0x00000000), 0x00, 0x00, 0x00),
            (Strata.CMD_GLYPH, 14.0f0, 9.120001f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 3.0f0, ColorRGBA(0xfff8fafc), 0x43, 0x00, 0x00),
            (Strata.CMD_GLYPH, 32.0f0, 9.120001f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 3.0f0, ColorRGBA(0xfff8fafc), 0x61, 0x00, 0x00),
            (Strata.CMD_GLYPH, 50.0f0, 9.120001f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 3.0f0, ColorRGBA(0xfff8fafc), 0x6e, 0x00, 0x00),
            (Strata.CMD_GLYPH, 68.0f0, 9.120001f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 3.0f0, ColorRGBA(0xfff8fafc), 0x63, 0x00, 0x00),
            (Strata.CMD_GLYPH, 86.0f0, 9.120001f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 3.0f0, ColorRGBA(0xfff8fafc), 0x65, 0x00, 0x00),
            (Strata.CMD_GLYPH, 104.0f0, 9.120001f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 3.0f0, ColorRGBA(0xfff8fafc), 0x6c, 0x00, 0x00),
            (Strata.CMD_RESET_CLIP, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, ColorRGBA(0x00000000), 0x00, 0x00, 0x00),
        ]
        ref_solo_icon_btn_normal = [
            (Strata.CMD_FILL_ROUNDED_RECT, 0.0f0, 0.0f0, 34.0f0, 30.0f0, 0.0f0, 0.0f0, 6.0f0, ColorRGBA(0xf81c3766), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_ROUNDED_RECT, 0.0f0, 0.0f0, 34.0f0, 30.0f0, 6.0f0, 0.0f0, 1.0f0, ColorRGBA(0xff475569), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_CIRCLE, 17.0f0, 15.0f0, 3.84f0, 0.0f0, 0.0f0, 0.0f0, 1.6f0, ColorRGBA(0xfff8fafc), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_LINE, 21.48f0, 15.0f0, 23.4f0, 15.0f0, 0.0f0, 0.0f0, 1.6f0, ColorRGBA(0xfff8fafc), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_LINE, 19.24f0, 18.879795f0, 20.2f0, 20.542562f0, 0.0f0, 0.0f0, 1.6f0, ColorRGBA(0xfff8fafc), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_LINE, 14.76f0, 18.879793f0, 13.799999f0, 20.542562f0, 0.0f0, 0.0f0, 1.6f0, ColorRGBA(0xfff8fafc), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_LINE, 12.52f0, 15.0f0, 10.6f0, 14.999999f0, 0.0f0, 0.0f0, 1.6f0, ColorRGBA(0xfff8fafc), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_LINE, 14.76f0, 11.120206f0, 13.8f0, 9.4574375f0, 0.0f0, 0.0f0, 1.6f0, ColorRGBA(0xfff8fafc), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_LINE, 19.24f0, 11.120206f0, 20.199999f0, 9.4574375f0, 0.0f0, 0.0f0, 1.6f0, ColorRGBA(0xfff8fafc), 0x00, 0x00, 0x00),
        ]
        ref_solo_icon_btn_hovered_focused = [
            (Strata.CMD_FILL_ROUNDED_RECT, 0.0f0, 0.0f0, 44.0f0, 30.0f0, 0.0f0, 0.0f0, 6.0f0, ColorRGBA(0xfa254d90), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_ROUNDED_RECT, 0.0f0, 0.0f0, 44.0f0, 30.0f0, 6.0f0, 0.0f0, 2.4f0, ColorRGBA(0xdc93c5fd), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_CIRCLE, 20.08f0, 13.08f0, 6.0f0, 0.0f0, 0.0f0, 0.0f0, 2.4f0, ColorRGBA(0xfff8fafc), 0x00, 0x00, 0x00),
            (Strata.CMD_STROKE_LINE, 24.400002f0, 17.400002f0, 30.16f0, 23.16f0, 0.0f0, 0.0f0, 2.4f0, ColorRGBA(0xfff8fafc), 0x00, 0x00, 0x00),
        ]

        # 1) Solo primary MD normal
        ui_ref = UIContext(atlas, InputState())
        list_ref = DrawList(512)
        for _ in 1:3
            reset!(list_ref)
            begin_frame!(ui_ref, vp, 0.016f0)
            begin_hstack!(ui_ref; align = ALIGN_START)
            ui_button!(ui_ref, widget_id("solo_btn_1"), "Solo")
            end_container!(ui_ref)
            end_frame!(ui_ref, list_ref)
        end
        @test [cmd_tuple(c) for c in list_ref.commands[1:list_ref.count]] == ref_solo_btn_primary_md_normal

        # 2) Solo secondary SM hovered
        inp_s2 = InputState()
        ui_s2 = UIContext(atlas, inp_s2)
        bid_s2 = widget_id("solo_btn_2")
        reset!(list_ref)
        begin_frame!(ui_s2, vp, 0.016f0)
        begin_hstack!(ui_s2; align = ALIGN_START)
        ui_button!(ui_s2, bid_s2, "Save"; variant = VARIANT_SECONDARY, size = SIZE_SM)
        end_container!(ui_s2)
        end_frame!(ui_s2, list_ref)
        rs2 = widget_rect(ui_s2, bid_s2)
        inp_s2.mouse_x = rs2.x + rs2.w * 0.5f0
        inp_s2.mouse_y = rs2.y + rs2.h * 0.5f0
        for _ in 1:4
            reset!(list_ref)
            begin_frame!(ui_s2, vp, 0.016f0)
            begin_hstack!(ui_s2; align = ALIGN_START)
            ui_button!(ui_s2, bid_s2, "Save"; variant = VARIANT_SECONDARY, size = SIZE_SM)
            end_container!(ui_s2)
            end_frame!(ui_s2, list_ref)
        end
        @test [cmd_tuple(c) for c in list_ref.commands[1:list_ref.count]] == ref_solo_btn_secondary_sm_hovered

        # 3) Solo outline LG focused
        ui_s3 = UIContext(atlas, InputState())
        bid_s3 = widget_id("solo_btn_3")
        reset!(list_ref)
        begin_frame!(ui_s3, vp, 0.016f0)
        begin_hstack!(ui_s3; align = ALIGN_START)
        ui_button!(ui_s3, bid_s3, "Cancel"; variant = VARIANT_OUTLINE, size = SIZE_LG)
        end_container!(ui_s3)
        end_frame!(ui_s3, list_ref)
        request_focus!(ui_s3, bid_s3)
        reset!(list_ref)
        begin_frame!(ui_s3, vp, 0.016f0)
        begin_hstack!(ui_s3; align = ALIGN_START)
        ui_button!(ui_s3, bid_s3, "Cancel"; variant = VARIANT_OUTLINE, size = SIZE_LG)
        end_container!(ui_s3)
        end_frame!(ui_s3, list_ref)
        @test [cmd_tuple(c) for c in list_ref.commands[1:list_ref.count]] == ref_solo_btn_outline_lg_focused

        # 4) Solo icon button normal
        ui_ib1 = UIContext(atlas, InputState())
        for _ in 1:3
            reset!(list_ref)
            begin_frame!(ui_ib1, vp, 0.016f0)
            begin_hstack!(ui_ib1; align = ALIGN_START)
            ui_icon_button!(ui_ib1, widget_id("solo_ib_1"), ICON_SETTINGS)
            end_container!(ui_ib1)
            end_frame!(ui_ib1, list_ref)
        end
        @test [cmd_tuple(c) for c in list_ref.commands[1:list_ref.count]] == ref_solo_icon_btn_normal

        # 5) Solo icon button hovered + focused
        inp_ib2 = InputState()
        ui_ib2 = UIContext(atlas, inp_ib2)
        bid_ib2 = widget_id("solo_ib_2")
        reset!(list_ref)
        begin_frame!(ui_ib2, vp, 0.016f0)
        begin_hstack!(ui_ib2; align = ALIGN_START)
        ui_icon_button!(ui_ib2, bid_ib2, ICON_SEARCH; variant = VARIANT_PRIMARY, size = 28.0f0)
        end_container!(ui_ib2)
        end_frame!(ui_ib2, list_ref)
        rib2 = widget_rect(ui_ib2, bid_ib2)
        inp_ib2.mouse_x = rib2.x + rib2.w * 0.5f0
        inp_ib2.mouse_y = rib2.y + rib2.h * 0.5f0
        request_focus!(ui_ib2, bid_ib2)
        for _ in 1:4
            reset!(list_ref)
            begin_frame!(ui_ib2, vp, 0.016f0)
            begin_hstack!(ui_ib2; align = ALIGN_START)
            ui_icon_button!(ui_ib2, bid_ib2, ICON_SEARCH; variant = VARIANT_PRIMARY, size = 28.0f0)
            end_container!(ui_ib2)
            end_frame!(ui_ib2, list_ref)
        end
        @test [cmd_tuple(c) for c in list_ref.commands[1:list_ref.count]] == ref_solo_icon_btn_hovered_focused

        # Horizontal connected group (gap = 0): clipped outer corners, middle square, 2 dividers + 1 outer border
        function render_hgroup!()
            reset!(list)
            begin_frame!(ui, vp, 0.016f0)
            begin_button_group!(ui; vertical = false, gap = 0.0f0)
            ui_button!(ui, widget_id("hg_1"), "First")
            ui_button!(ui, widget_id("hg_2"), "Middle")
            ui_button!(ui, widget_id("hg_3"), "Last")
            end_button_group!(ui)
            end_frame!(ui, list)
        end
        render_hgroup!()
        render_hgroup!()
        cmds_h = list.commands[1:list.count]
        @test count(c -> c.kind == Strata.CMD_SET_CLIP, cmds_h) >= 2
        @test count(c -> c.kind == Strata.CMD_STROKE_LINE, cmds_h) == 2
        # Outer border is a single RoundedRect stroke emitted at exit
        @test count(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT, cmds_h) == 1
        # Concrete geometry for first / middle / last horizontal children and vertical dividers
        rh1 = widget_rect(ui, widget_id("hg_1"))
        rh2 = widget_rect(ui, widget_id("hg_2"))
        rh3 = widget_rect(ui, widget_id("hg_3"))
        @test rh2.x ≈ rh1.x + rh1.w
        @test rh3.x ≈ rh2.x + rh2.w
        rad_h = ui.theme.radius_sm
        # First child: clip to rh1, shifted RoundedRect fill (w + rad_h)
        i_clip1 = findfirst(c -> c.kind == Strata.CMD_SET_CLIP && c.p0 == rh1.x && c.p1 == rh1.y && c.p2 == rh1.w && c.p3 == rh1.h, cmds_h)
        @test i_clip1 !== nothing
        @test cmds_h[i_clip1 + 1].kind == Strata.CMD_FILL_ROUNDED_RECT
        @test cmds_h[i_clip1 + 1].p0 == rh1.x && cmds_h[i_clip1 + 1].p1 == rh1.y
        @test cmds_h[i_clip1 + 1].p2 == rh1.w + rad_h && cmds_h[i_clip1 + 1].p3 == rh1.h
        @test cmds_h[i_clip1 + 1].aux ≈ rad_h
        @test cmds_h[i_clip1 + 2].kind == Strata.CMD_RESET_CLIP
        # Middle child: square fill (CMD_FILL_RECT matching rh2)
        @test any(c -> c.kind == Strata.CMD_FILL_RECT && c.p0 == rh2.x && c.p1 == rh2.y && c.p2 == rh2.w && c.p3 == rh2.h, cmds_h)
        # Last child: clip to rh3, shifted RoundedRect fill (x - rad_h, w + rad_h)
        i_clip3 = findfirst(c -> c.kind == Strata.CMD_SET_CLIP && c.p0 == rh3.x && c.p1 == rh3.y && c.p2 == rh3.w && c.p3 == rh3.h, cmds_h)
        @test i_clip3 !== nothing
        @test cmds_h[i_clip3 + 1].kind == Strata.CMD_FILL_ROUNDED_RECT
        @test cmds_h[i_clip3 + 1].p0 == rh3.x - rad_h && cmds_h[i_clip3 + 1].p1 == rh3.y
        @test cmds_h[i_clip3 + 1].p2 == rh3.w + rad_h && cmds_h[i_clip3 + 1].p3 == rh3.h
        @test cmds_h[i_clip3 + 1].aux ≈ rad_h
        @test cmds_h[i_clip3 + 2].kind == Strata.CMD_RESET_CLIP
        # Dividers: exactly 2 vertical 1px lines at seams rh2.x and rh3.x
        h_divs = filter(c -> c.kind == Strata.CMD_STROKE_LINE, cmds_h)
        @test length(h_divs) == 2
        @test h_divs[1].p0 == rh2.x && h_divs[1].p2 == rh2.x && h_divs[1].p1 == rh1.y + 1.0f0 && h_divs[1].p3 == rh1.y + rh1.h - 1.0f0 && h_divs[1].aux == 1.0f0
        @test h_divs[2].p0 == rh3.x && h_divs[2].p2 == rh3.x && h_divs[2].p1 == rh1.y + 1.0f0 && h_divs[2].p3 == rh1.y + rh1.h - 1.0f0 && h_divs[2].aux == 1.0f0
        # Outer stroke covers union bbox
        h_outer = filter(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT, cmds_h)[1]
        @test h_outer.p0 == rh1.x && h_outer.p1 == rh1.y && h_outer.p2 == rh1.w + rh2.w + rh3.w && h_outer.p3 == rh1.h && h_outer.p4 ≈ rad_h
        @test (@allocated render_hgroup!()) == 0

        # Vertical connected group (gap = 0)
        function render_vgroup!()
            reset!(list)
            begin_frame!(ui, vp, 0.016f0)
            begin_button_group!(ui; vertical = true, gap = 0.0f0)
            ui_button!(ui, widget_id("vg_1"), "Top")
            ui_button!(ui, widget_id("vg_2"), "Mid")
            ui_button!(ui, widget_id("vg_3"), "Bot")
            end_button_group!(ui)
            end_frame!(ui, list)
        end
        render_vgroup!()
        render_vgroup!()
        cmds_v = list.commands[1:list.count]
        @test count(c -> c.kind == Strata.CMD_STROKE_LINE, cmds_v) == 2
        @test count(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT, cmds_v) == 1
        @test widget_rect(ui, widget_id("vg_2")).y > widget_rect(ui, widget_id("vg_1")).y
        rv1 = widget_rect(ui, widget_id("vg_1"))
        rv2 = widget_rect(ui, widget_id("vg_2"))
        rv3 = widget_rect(ui, widget_id("vg_3"))
        @test rv2.y ≈ rv1.y + rv1.h
        @test rv3.y ≈ rv2.y + rv2.h
        # First child: clip to rv1, shifted RoundedRect fill (h + rad_h)
        iv_clip1 = findfirst(c -> c.kind == Strata.CMD_SET_CLIP && c.p0 == rv1.x && c.p1 == rv1.y && c.p2 == rv1.w && c.p3 == rv1.h, cmds_v)
        @test iv_clip1 !== nothing
        @test cmds_v[iv_clip1 + 1].kind == Strata.CMD_FILL_ROUNDED_RECT
        @test cmds_v[iv_clip1 + 1].p0 == rv1.x && cmds_v[iv_clip1 + 1].p1 == rv1.y
        @test cmds_v[iv_clip1 + 1].p2 == rv1.w && cmds_v[iv_clip1 + 1].p3 == rv1.h + rad_h
        @test cmds_v[iv_clip1 + 1].aux ≈ rad_h
        # Middle child: square fill (CMD_FILL_RECT matching rv2)
        @test any(c -> c.kind == Strata.CMD_FILL_RECT && c.p0 == rv2.x && c.p1 == rv2.y && c.p2 == rv2.w && c.p3 == rv2.h, cmds_v)
        # Last child: clip to rv3, shifted RoundedRect fill (y - rad_h, h + rad_h)
        iv_clip3 = findfirst(c -> c.kind == Strata.CMD_SET_CLIP && c.p0 == rv3.x && c.p1 == rv3.y && c.p2 == rv3.w && c.p3 == rv3.h, cmds_v)
        @test iv_clip3 !== nothing
        @test cmds_v[iv_clip3 + 1].kind == Strata.CMD_FILL_ROUNDED_RECT
        @test cmds_v[iv_clip3 + 1].p0 == rv3.x && cmds_v[iv_clip3 + 1].p1 == rv3.y - rad_h
        @test cmds_v[iv_clip3 + 1].p2 == rv3.w && cmds_v[iv_clip3 + 1].p3 == rv3.h + rad_h
        @test cmds_v[iv_clip3 + 1].aux ≈ rad_h
        # Dividers: exactly 2 horizontal 1px lines at seams rv2.y and rv3.y
        v_divs = filter(c -> c.kind == Strata.CMD_STROKE_LINE, cmds_v)
        @test length(v_divs) == 2
        @test v_divs[1].p1 == rv2.y && v_divs[1].p3 == rv2.y && v_divs[1].p0 == rv1.x + 1.0f0 && v_divs[1].p2 == rv1.x + rv1.w - 1.0f0 && v_divs[1].aux == 1.0f0
        @test v_divs[2].p1 == rv3.y && v_divs[2].p3 == rv3.y && v_divs[2].p0 == rv1.x + 1.0f0 && v_divs[2].p2 == rv1.x + rv1.w - 1.0f0 && v_divs[2].aux == 1.0f0
        @test (@allocated render_vgroup!()) == 0

        # ui_icon_button! inside a connected group
        function render_ib_group!()
            reset!(list)
            begin_frame!(ui, vp, 0.016f0)
            begin_button_group!(ui; vertical = false, gap = 0.0f0)
            ui_icon_button!(ui, widget_id("ibg_1"), ICON_SEARCH)
            ui_icon_button!(ui, widget_id("ibg_2"), ICON_FILTER)
            ui_icon_button!(ui, widget_id("ibg_3"), ICON_CLOSE)
            end_button_group!(ui)
            end_frame!(ui, list)
        end
        render_ib_group!()
        render_ib_group!()
        cmds_ibg = list.commands[1:list.count]
        rib_1 = widget_rect(ui, widget_id("ibg_1"))
        rib_2 = widget_rect(ui, widget_id("ibg_2"))
        rib_3 = widget_rect(ui, widget_id("ibg_3"))
        @test count(c -> c.kind == Strata.CMD_SET_CLIP, cmds_ibg) >= 2
        @test any(c -> c.kind == Strata.CMD_FILL_RECT && c.p0 == rib_2.x && c.p2 == rib_2.w, cmds_ibg)
        @test count(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT, cmds_ibg) == 1
        # Filter vertical divider lines (exclude icon stroke lines which don't span full height)
        ibg_divs = filter(c -> c.kind == Strata.CMD_STROKE_LINE && c.p0 == c.p2 && c.p1 == rib_1.y + 1.0f0 && c.p3 == rib_1.y + rib_1.h - 1.0f0, cmds_ibg)
        @test length(ibg_divs) == 2
        @test ibg_divs[1].p0 == rib_2.x && ibg_divs[2].p0 == rib_3.x
        @test (@allocated render_ib_group!()) == 0

        # Nested groups (group inside card, group nested inside group, and solo button outside)
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        begin_hstack!(ui; align = ALIGN_START, gap = 8.0f0)
        begin_card!(ui; id = widget_id("nest_card"))
        begin_button_group!(ui; vertical = false, gap = 0.0f0)
        d_outer = ui.layout.stack_depth
        outer_pidx = ui.layout.parent_stack[d_outer]
        ui_button!(ui, widget_id("nc_1"), "One")
        begin_button_group!(ui; vertical = true, gap = 0.0f0)
        @test ui.layout.stack_depth == d_outer + Int32(1)
        @test ui.layout.nodes[ui.layout.parent_stack[ui.layout.stack_depth]].kind == Strata.NODE_BUTTON_GROUP
        ui_button!(ui, widget_id("nc_2a"), "SubA")
        ui_button!(ui, widget_id("nc_2b"), "SubB")
        end_button_group!(ui)
        @test ui.layout.stack_depth == d_outer
        @test ui.layout.parent_stack[d_outer] == outer_pidx
        @test ui.layout.nodes[outer_pidx].kind == Strata.NODE_BUTTON_GROUP
        @test (ui.layout.nodes[outer_pidx].flags & Strata.NODE_FLAG_VERTICAL) == 0x00
        ui_button!(ui, widget_id("nc_3"), "Three")
        end_button_group!(ui)
        end_card!(ui)
        ui_button!(ui, widget_id("solo_after_group"), "Solo")
        end_container!(ui)
        end_frame!(ui, list)
        @test ui.layout.stack_depth == Int32(0)
        nc3_idx = findfirst(k -> ui.layout.nodes[k].id == Strata._scoped_id(ui, widget_id("nc_3")), 1:Int(ui.layout.count))
        @test nc3_idx !== nothing
        @test ui.layout.nodes[nc3_idx].parent == outer_pidx
        @test Strata._button_group_slot(ui.layout, ui.layout.nodes[nc3_idx], Int32(nc3_idx)) == 0x03
        solo_idx = findfirst(k -> ui.layout.nodes[k].id == Strata._scoped_id(ui, widget_id("solo_after_group")), 1:Int(ui.layout.count))
        @test solo_idx !== nothing
        @test Strata._button_group_slot(ui.layout, ui.layout.nodes[solo_idx], Int32(solo_idx)) == 0x00
        rs_after = widget_rect(ui, widget_id("solo_after_group"))
        @test rs_after.w == 96.0f0 && rs_after.h == 36.0f0
        @test any(c -> c.kind == Strata.CMD_FILL_ROUNDED_RECT && c.p0 == rs_after.x && c.p1 == rs_after.y && c.p2 == 96.0f0 && c.p3 == 36.0f0 && c.aux ≈ ui.theme.radius_sm, list.commands[1:list.count])

        # gap > 0: separate buttons, no shared dividers
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        begin_button_group!(ui; vertical = false, gap = 8.0f0)
        ui_button!(ui, widget_id("gg_1"), "A")
        ui_button!(ui, widget_id("gg_2"), "B")
        end_button_group!(ui)
        end_frame!(ui, list)
        cmds_g = list.commands[1:list.count]
        @test count(c -> c.kind == Strata.CMD_STROKE_LINE, cmds_g) == 0
        @test widget_rect(ui, widget_id("gg_2")).x >= widget_rect(ui, widget_id("gg_1")).x + widget_rect(ui, widget_id("gg_1")).w + 7.5f0

        # Unbalanced end_button_group! does not pop enclosing vstack
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        begin_vstack!(ui)
        d0 = ui.layout.stack_depth
        end_button_group!(ui)
        @test ui.layout.stack_depth == d0
        end_container!(ui)
        end_frame!(ui, list)

        # Focused controls inside connected gap-0 groups (_emit_grouped_stroke! branches 0x01..0x06)
        ui_fg = UIContext(atlas, InputState())
        list_fg = DrawList(512)
        fcol = ui_fg.theme.border_focus
        fbw = ui_fg.tokens.focus_ring_width
        rad_fg = ui_fg.theme.radius_sm

        # 1) Horizontal gap-0 group of 3 ui_button! widgets (slots 0x01, 0x02, 0x03)
        function render_focused_hgroup!()
            reset!(list_fg)
            begin_frame!(ui_fg, vp, 0.016f0)
            begin_button_group!(ui_fg; vertical = false, gap = 0.0f0)
            ui_button!(ui_fg, widget_id("fhg_1"), "First")
            ui_button!(ui_fg, widget_id("fhg_2"), "Middle")
            ui_button!(ui_fg, widget_id("fhg_3"), "Last")
            end_button_group!(ui_fg)
            end_frame!(ui_fg, list_fg)
        end
        render_focused_hgroup!()
        rh_f1 = widget_rect(ui_fg, widget_id("fhg_1"))
        rh_f2 = widget_rect(ui_fg, widget_id("fhg_2"))
        rh_f3 = widget_rect(ui_fg, widget_id("fhg_3"))

        request_focus!(ui_fg, widget_id("fhg_1"))
        render_focused_hgroup!()
        cmds_fh1 = list_fg.commands[1:list_fg.count]
        ih1 = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fh1)
        @test ih1 !== nothing
        @test cmds_fh1[ih1 - 1].kind == Strata.CMD_SET_CLIP
        @test cmds_fh1[ih1 - 1].p0 == rh_f1.x && cmds_fh1[ih1 - 1].p1 == rh_f1.y && cmds_fh1[ih1 - 1].p2 == rh_f1.w && cmds_fh1[ih1 - 1].p3 == rh_f1.h
        @test cmds_fh1[ih1].p0 == rh_f1.x && cmds_fh1[ih1].p1 == rh_f1.y && cmds_fh1[ih1].p2 == rh_f1.w + rad_fg && cmds_fh1[ih1].p3 == rh_f1.h
        @test cmds_fh1[ih1].p4 ≈ rad_fg && cmds_fh1[ih1].aux ≈ fbw && cmds_fh1[ih1].color == fcol
        @test cmds_fh1[ih1 + 1].kind == Strata.CMD_RESET_CLIP

        request_focus!(ui_fg, widget_id("fhg_2"))
        render_focused_hgroup!()
        cmds_fh2 = list_fg.commands[1:list_fg.count]
        ih2 = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fh2)
        @test ih2 !== nothing
        @test cmds_fh2[ih2 - 1].kind != Strata.CMD_SET_CLIP
        @test cmds_fh2[ih2 + 1].kind != Strata.CMD_RESET_CLIP
        @test cmds_fh2[ih2].p0 == rh_f2.x && cmds_fh2[ih2].p1 == rh_f2.y && cmds_fh2[ih2].p2 == rh_f2.w && cmds_fh2[ih2].p3 == rh_f2.h
        @test cmds_fh2[ih2].p4 == 0.0f0 && cmds_fh2[ih2].aux ≈ fbw && cmds_fh2[ih2].color == fcol

        request_focus!(ui_fg, widget_id("fhg_3"))
        render_focused_hgroup!()
        cmds_fh3 = list_fg.commands[1:list_fg.count]
        ih3 = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fh3)
        @test ih3 !== nothing
        @test cmds_fh3[ih3 - 1].kind == Strata.CMD_SET_CLIP
        @test cmds_fh3[ih3 - 1].p0 == rh_f3.x && cmds_fh3[ih3 - 1].p1 == rh_f3.y && cmds_fh3[ih3 - 1].p2 == rh_f3.w && cmds_fh3[ih3 - 1].p3 == rh_f3.h
        @test cmds_fh3[ih3].p0 == rh_f3.x - rad_fg && cmds_fh3[ih3].p1 == rh_f3.y && cmds_fh3[ih3].p2 == rh_f3.w + rad_fg && cmds_fh3[ih3].p3 == rh_f3.h
        @test cmds_fh3[ih3].p4 ≈ rad_fg && cmds_fh3[ih3].aux ≈ fbw && cmds_fh3[ih3].color == fcol
        @test cmds_fh3[ih3 + 1].kind == Strata.CMD_RESET_CLIP

        # Warm frame @allocated == 0 with a grouped button focused
        render_focused_hgroup!()
        @test any(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, list_fg.commands[1:list_fg.count])
        @test (@allocated render_focused_hgroup!()) == 0

        # 2) Vertical gap-0 group of 3 ui_button! widgets (slots 0x04, 0x05, 0x06)
        function render_focused_vgroup!()
            reset!(list_fg)
            begin_frame!(ui_fg, vp, 0.016f0)
            begin_button_group!(ui_fg; vertical = true, gap = 0.0f0)
            ui_button!(ui_fg, widget_id("fvg_1"), "Top")
            ui_button!(ui_fg, widget_id("fvg_2"), "Mid")
            ui_button!(ui_fg, widget_id("fvg_3"), "Bot")
            end_button_group!(ui_fg)
            end_frame!(ui_fg, list_fg)
        end
        render_focused_vgroup!()
        rv_f1 = widget_rect(ui_fg, widget_id("fvg_1"))
        rv_f2 = widget_rect(ui_fg, widget_id("fvg_2"))
        rv_f3 = widget_rect(ui_fg, widget_id("fvg_3"))

        request_focus!(ui_fg, widget_id("fvg_1"))
        render_focused_vgroup!()
        cmds_fv1 = list_fg.commands[1:list_fg.count]
        iv1 = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fv1)
        @test iv1 !== nothing
        @test cmds_fv1[iv1 - 1].kind == Strata.CMD_SET_CLIP
        @test cmds_fv1[iv1 - 1].p0 == rv_f1.x && cmds_fv1[iv1 - 1].p1 == rv_f1.y && cmds_fv1[iv1 - 1].p2 == rv_f1.w && cmds_fv1[iv1 - 1].p3 == rv_f1.h
        @test cmds_fv1[iv1].p0 == rv_f1.x && cmds_fv1[iv1].p1 == rv_f1.y && cmds_fv1[iv1].p2 == rv_f1.w && cmds_fv1[iv1].p3 == rv_f1.h + rad_fg
        @test cmds_fv1[iv1].p4 ≈ rad_fg && cmds_fv1[iv1].aux ≈ fbw && cmds_fv1[iv1].color == fcol
        @test cmds_fv1[iv1 + 1].kind == Strata.CMD_RESET_CLIP

        request_focus!(ui_fg, widget_id("fvg_2"))
        render_focused_vgroup!()
        cmds_fv2 = list_fg.commands[1:list_fg.count]
        iv2 = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fv2)
        @test iv2 !== nothing
        @test cmds_fv2[iv2 - 1].kind != Strata.CMD_SET_CLIP
        @test cmds_fv2[iv2 + 1].kind != Strata.CMD_RESET_CLIP
        @test cmds_fv2[iv2].p0 == rv_f2.x && cmds_fv2[iv2].p1 == rv_f2.y && cmds_fv2[iv2].p2 == rv_f2.w && cmds_fv2[iv2].p3 == rv_f2.h
        @test cmds_fv2[iv2].p4 == 0.0f0 && cmds_fv2[iv2].aux ≈ fbw && cmds_fv2[iv2].color == fcol

        request_focus!(ui_fg, widget_id("fvg_3"))
        render_focused_vgroup!()
        cmds_fv3 = list_fg.commands[1:list_fg.count]
        iv3 = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fv3)
        @test iv3 !== nothing
        @test cmds_fv3[iv3 - 1].kind == Strata.CMD_SET_CLIP
        @test cmds_fv3[iv3 - 1].p0 == rv_f3.x && cmds_fv3[iv3 - 1].p1 == rv_f3.y && cmds_fv3[iv3 - 1].p2 == rv_f3.w && cmds_fv3[iv3 - 1].p3 == rv_f3.h
        @test cmds_fv3[iv3].p0 == rv_f3.x && cmds_fv3[iv3].p1 == rv_f3.y - rad_fg && cmds_fv3[iv3].p2 == rv_f3.w && cmds_fv3[iv3].p3 == rv_f3.h + rad_fg
        @test cmds_fv3[iv3].p4 ≈ rad_fg && cmds_fv3[iv3].aux ≈ fbw && cmds_fv3[iv3].color == fcol
        @test cmds_fv3[iv3 + 1].kind == Strata.CMD_RESET_CLIP

        # 3) Focused ui_icon_button! inside a gap-0 group with a custom focus width
        set_tokens!(ui_fg, with_tokens(ui_fg.tokens; focus_ring_width = 3.25f0))
        function render_focused_ibgroup!()
            reset!(list_fg)
            begin_frame!(ui_fg, vp, 0.016f0)
            begin_button_group!(ui_fg; vertical = false, gap = 0.0f0)
            ui_icon_button!(ui_fg, widget_id("fibg_1"), ICON_SEARCH)
            ui_icon_button!(ui_fg, widget_id("fibg_2"), ICON_FILTER)
            ui_icon_button!(ui_fg, widget_id("fibg_3"), ICON_CLOSE)
            end_button_group!(ui_fg)
            end_frame!(ui_fg, list_fg)
        end
        render_focused_ibgroup!()
        rib_f1 = widget_rect(ui_fg, widget_id("fibg_1"))
        rib_f2 = widget_rect(ui_fg, widget_id("fibg_2"))
        rib_f3 = widget_rect(ui_fg, widget_id("fibg_3"))

        request_focus!(ui_fg, widget_id("fibg_1"))
        render_focused_ibgroup!()
        cmds_fib1 = list_fg.commands[1:list_fg.count]
        iib1 = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fib1)
        @test iib1 !== nothing
        @test cmds_fib1[iib1 - 1].kind == Strata.CMD_SET_CLIP
        @test cmds_fib1[iib1 - 1].p0 == rib_f1.x && cmds_fib1[iib1 - 1].p1 == rib_f1.y && cmds_fib1[iib1 - 1].p2 == rib_f1.w && cmds_fib1[iib1 - 1].p3 == rib_f1.h
        @test cmds_fib1[iib1].p0 == rib_f1.x && cmds_fib1[iib1].p1 == rib_f1.y && cmds_fib1[iib1].p2 == rib_f1.w + rad_fg && cmds_fib1[iib1].p3 == rib_f1.h
        @test cmds_fib1[iib1].p4 ≈ rad_fg && cmds_fib1[iib1].aux == 3.25f0 && cmds_fib1[iib1].color == fcol
        @test cmds_fib1[iib1 + 1].kind == Strata.CMD_RESET_CLIP

        request_focus!(ui_fg, widget_id("fibg_2"))
        render_focused_ibgroup!()
        cmds_fib2 = list_fg.commands[1:list_fg.count]
        iib2 = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fib2)
        @test iib2 !== nothing
        @test cmds_fib2[iib2 - 1].kind != Strata.CMD_SET_CLIP
        @test cmds_fib2[iib2 + 1].kind != Strata.CMD_RESET_CLIP
        @test cmds_fib2[iib2].p0 == rib_f2.x && cmds_fib2[iib2].p1 == rib_f2.y && cmds_fib2[iib2].p2 == rib_f2.w && cmds_fib2[iib2].p3 == rib_f2.h
        @test cmds_fib2[iib2].p4 == 0.0f0 && cmds_fib2[iib2].aux == 3.25f0 && cmds_fib2[iib2].color == fcol

        request_focus!(ui_fg, widget_id("fibg_3"))
        render_focused_ibgroup!()
        cmds_fib3 = list_fg.commands[1:list_fg.count]
        iib3 = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fib3)
        @test iib3 !== nothing
        @test cmds_fib3[iib3 - 1].kind == Strata.CMD_SET_CLIP
        @test cmds_fib3[iib3 - 1].p0 == rib_f3.x && cmds_fib3[iib3 - 1].p1 == rib_f3.y && cmds_fib3[iib3 - 1].p2 == rib_f3.w && cmds_fib3[iib3 - 1].p3 == rib_f3.h
        @test cmds_fib3[iib3].p0 == rib_f3.x - rad_fg && cmds_fib3[iib3].p1 == rib_f3.y && cmds_fib3[iib3].p2 == rib_f3.w + rad_fg && cmds_fib3[iib3].p3 == rib_f3.h
        @test cmds_fib3[iib3].p4 ≈ rad_fg && cmds_fib3[iib3].aux == 3.25f0 && cmds_fib3[iib3].color == fcol
        @test cmds_fib3[iib3 + 1].kind == Strata.CMD_RESET_CLIP

        set_tokens!(ui_fg, with_tokens(ui_fg.tokens; focus_ring_width = fbw))
        # 4) Focused ui_chip! inside a gap-0 group (pill radius min(r.w, r.h) * 0.5f0)
        function render_focused_chipgroup!()
            reset!(list_fg)
            begin_frame!(ui_fg, vp, 0.016f0)
            begin_button_group!(ui_fg; vertical = false, gap = 0.0f0)
            ui_chip!(ui_fg, widget_id("fcg_1"), "One")
            ui_chip!(ui_fg, widget_id("fcg_2"), "Two")
            ui_chip!(ui_fg, widget_id("fcg_3"), "Three")
            end_button_group!(ui_fg)
            end_frame!(ui_fg, list_fg)
        end
        render_focused_chipgroup!()
        rc_f1 = widget_rect(ui_fg, widget_id("fcg_1"))
        rc_f2 = widget_rect(ui_fg, widget_id("fcg_2"))
        rc_f3 = widget_rect(ui_fg, widget_id("fcg_3"))
        rad_c1 = min(rc_f1.w, rc_f1.h) * 0.5f0
        rad_c3 = min(rc_f3.w, rc_f3.h) * 0.5f0

        request_focus!(ui_fg, widget_id("fcg_1"))
        render_focused_chipgroup!()
        cmds_fc1 = list_fg.commands[1:list_fg.count]
        ic1 = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fc1)
        @test ic1 !== nothing
        @test cmds_fc1[ic1 - 1].kind == Strata.CMD_SET_CLIP
        @test cmds_fc1[ic1 - 1].p0 == rc_f1.x && cmds_fc1[ic1 - 1].p1 == rc_f1.y && cmds_fc1[ic1 - 1].p2 == rc_f1.w && cmds_fc1[ic1 - 1].p3 == rc_f1.h
        @test cmds_fc1[ic1].p0 == rc_f1.x && cmds_fc1[ic1].p1 == rc_f1.y && cmds_fc1[ic1].p2 == rc_f1.w + rad_c1 && cmds_fc1[ic1].p3 == rc_f1.h
        @test cmds_fc1[ic1].p4 ≈ rad_c1 && cmds_fc1[ic1].aux ≈ fbw && cmds_fc1[ic1].color == fcol
        @test cmds_fc1[ic1 + 1].kind == Strata.CMD_RESET_CLIP

        request_focus!(ui_fg, widget_id("fcg_2"))
        render_focused_chipgroup!()
        cmds_fc2 = list_fg.commands[1:list_fg.count]
        ic2 = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fc2)
        @test ic2 !== nothing
        @test cmds_fc2[ic2 - 1].kind != Strata.CMD_SET_CLIP
        @test cmds_fc2[ic2 + 1].kind != Strata.CMD_RESET_CLIP
        @test cmds_fc2[ic2].p0 == rc_f2.x && cmds_fc2[ic2].p1 == rc_f2.y && cmds_fc2[ic2].p2 == rc_f2.w && cmds_fc2[ic2].p3 == rc_f2.h
        @test cmds_fc2[ic2].p4 == 0.0f0 && cmds_fc2[ic2].aux ≈ fbw && cmds_fc2[ic2].color == fcol

        request_focus!(ui_fg, widget_id("fcg_3"))
        render_focused_chipgroup!()
        cmds_fc3 = list_fg.commands[1:list_fg.count]
        ic3 = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fc3)
        @test ic3 !== nothing
        @test cmds_fc3[ic3 - 1].kind == Strata.CMD_SET_CLIP
        @test cmds_fc3[ic3 - 1].p0 == rc_f3.x && cmds_fc3[ic3 - 1].p1 == rc_f3.y && cmds_fc3[ic3 - 1].p2 == rc_f3.w && cmds_fc3[ic3 - 1].p3 == rc_f3.h
        @test cmds_fc3[ic3].p0 == rc_f3.x - rad_c3 && cmds_fc3[ic3].p1 == rc_f3.y && cmds_fc3[ic3].p2 == rc_f3.w + rad_c3 && cmds_fc3[ic3].p3 == rc_f3.h
        @test cmds_fc3[ic3].p4 ≈ rad_c3 && cmds_fc3[ic3].aux ≈ fbw && cmds_fc3[ic3].color == fcol
        @test cmds_fc3[ic3 + 1].kind == Strata.CMD_RESET_CLIP

        # 5) Focused solo ui_button! outside any group emits normal unshifted, unclipped focus ring
        function render_focused_solo!()
            reset!(list_fg)
            begin_frame!(ui_fg, vp, 0.016f0)
            begin_hstack!(ui_fg; align = ALIGN_START)
            ui_button!(ui_fg, widget_id("fsolo_1"), "Solo")
            end_container!(ui_fg)
            end_frame!(ui_fg, list_fg)
        end
        render_focused_solo!()
        r_solo = widget_rect(ui_fg, widget_id("fsolo_1"))
        request_focus!(ui_fg, widget_id("fsolo_1"))
        render_focused_solo!()
        cmds_fsolo = list_fg.commands[1:list_fg.count]
        isolo = findfirst(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT && c.color == fcol, cmds_fsolo)
        @test isolo !== nothing
        @test cmds_fsolo[isolo - 1].kind != Strata.CMD_SET_CLIP
        @test cmds_fsolo[isolo + 1].kind != Strata.CMD_RESET_CLIP
        @test cmds_fsolo[isolo].p0 == r_solo.x && cmds_fsolo[isolo].p1 == r_solo.y && cmds_fsolo[isolo].p2 == r_solo.w && cmds_fsolo[isolo].p3 == r_solo.h
        @test cmds_fsolo[isolo].p4 ≈ rad_fg && cmds_fsolo[isolo].aux ≈ fbw && cmds_fsolo[isolo].color == fcol
    end

    # 3. begin_card! / end_card!
    @testset "begin_card! / end_card!" begin
        function render_cards!()
            reset!(list)
            begin_frame!(ui, vp, 0.016f0)
            begin_hstack!(ui; gap = 12.0f0)
            begin_card!(ui; elevation = ELEV_LG, variant = VARIANT_SECONDARY, width = 180.0f0, height = 100.0f0)
            ui_label!(ui, "Elevated LG")
            end_card!(ui)
            begin_card!(ui; elevation = ELEV_NONE, variant = VARIANT_SECONDARY, width = 180.0f0, height = 100.0f0)
            ui_label!(ui, "Flat")
            end_card!(ui)
            begin_card!(ui; variant = VARIANT_OUTLINE, width = 180.0f0, height = 100.0f0)
            ui_label!(ui, "Outline")
            end_card!(ui)
            begin_card!(ui; variant = VARIANT_GLASS, width = 180.0f0, height = 100.0f0)
            ui_label!(ui, "Glass")
            end_card!(ui)
            end_container!(ui)
            end_frame!(ui, list)
        end

        render_cards!()
        render_cards!()
        cmds_c = list.commands[1:list.count]
        # ELEV_LG card + VARIANT_GLASS (with default ELEV_SM) emit DropShadow; ELEV_NONE and VARIANT_OUTLINE do not
        shadows = filter(c -> c.kind == Strata.CMD_DROP_SHADOW, cmds_c)
        @test length(shadows) == 2
        @test shadows[1].p4 ≈ ui.tokens.shadow_blur_lg

        # Check ELEV_NONE alone emits 0 DropShadows
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        begin_card!(ui; elevation = ELEV_NONE, width = 150.0f0, height = 80.0f0)
        ui_label!(ui, "No Shadow")
        end_card!(ui)
        end_frame!(ui, list)
        @test count(c -> c.kind == Strata.CMD_DROP_SHADOW, list.commands[1:list.count]) == 0

        # Check VARIANT_OUTLINE emits 0 DropShadows and 0 RoundedRect fills (stroke only)
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        begin_card!(ui; elevation = ELEV_LG, variant = VARIANT_OUTLINE, width = 150.0f0, height = 80.0f0)
        ui_label!(ui, "Outline Only")
        end_card!(ui)
        end_frame!(ui, list)
        cmds_o = list.commands[1:list.count]
        @test count(c -> c.kind == Strata.CMD_DROP_SHADOW, cmds_o) == 0
        @test count(c -> c.kind == Strata.CMD_FILL_ROUNDED_RECT, cmds_o) == 0
        @test count(c -> c.kind == Strata.CMD_STROKE_ROUNDED_RECT, cmds_o) == 1

        # Unbalanced end_card! is safe no-op
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        begin_vstack!(ui)
        d0 = ui.layout.stack_depth
        end_card!(ui)
        @test ui.layout.stack_depth == d0
        end_container!(ui)
        end_frame!(ui, list)

        # Card nodes must NOT use LayoutNode.flags bits that collide with HOVERED/PRESSED/IS_INT/FOCUSED/CHECKED
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        begin_card!(ui; id = widget_id("card_def"))
        end_card!(ui)
        begin_card!(ui; elevation = ELEV_LG, variant = VARIANT_SECONDARY, id = widget_id("card_lg"))
        end_card!(ui)
        begin_card!(ui; elevation = ELEV_MD, variant = VARIANT_GLASS, id = widget_id("card_glass"))
        end_card!(ui)
        begin_card!(ui; elevation = ELEV_LG, variant = VARIANT_OUTLINE, id = widget_id("card_out"))
        end_card!(ui)
        end_frame!(ui, list)
        cnodes = ui.layout.nodes
        ccnt = Int(ui.layout.count)
        forbidden_mask = Strata.NODE_FLAG_HOVERED | Strata.NODE_FLAG_PRESSED |
                         Strata.NODE_FLAG_IS_INT | Strata.NODE_FLAG_FOCUSED | Strata.NODE_FLAG_CHECKED
        for cname in ("card_def", "card_lg", "card_glass", "card_out")
            cidx = findfirst(k -> cnodes[k].id == Strata._scoped_id(ui, widget_id(cname)), 1:ccnt)
            @test cidx !== nothing
            @test (cnodes[cidx].flags & forbidden_mask) == 0x00
            @test cnodes[cidx].flags == 0x00
        end

        # Concrete DrawCommand verification for each card variant & elevation
        # ELEV_NONE, ELEV_SM, ELEV_MD, ELEV_LG (VARIANT_SECONDARY)
        for (elev, expect_shadow) in ((ELEV_NONE, false), (ELEV_SM, true), (ELEV_MD, true), (ELEV_LG, true))
            reset!(list)
            begin_frame!(ui, vp, 0.016f0)
            begin_hstack!(ui; align = ALIGN_START)
            begin_card!(ui; elevation = elev, variant = VARIANT_SECONDARY, width = 160.0f0, height = 90.0f0)
            end_card!(ui)
            end_container!(ui)
            end_frame!(ui, list)
            cmds_ev = list.commands[1:list.count]
            expected_bg = elev == ELEV_NONE ? ui.theme.surface : ui.tokens.surface_elevated
            if expect_shadow
                scol, sblur, sdy = elevation_shadow(ui.tokens, elev)
                @test length(cmds_ev) == 3
                @test cmds_ev[1].kind == Strata.CMD_DROP_SHADOW
                @test cmds_ev[1].p0 == 0.0f0 && cmds_ev[1].p1 == 0.0f0
                @test cmds_ev[1].p2 == 160.0f0 && cmds_ev[1].p3 == 90.0f0
                @test cmds_ev[1].p4 ≈ sblur
                @test cmds_ev[1].aux ≈ ui.tokens.radius_lg
                @test cmds_ev[1].color == scol
                @test cmds_ev[1]._pad2 == reinterpret(UInt8, Int8(round(Int8, sdy)))
                fill_idx, stroke_idx = 2, 3
            else
                @test length(cmds_ev) == 2
                fill_idx, stroke_idx = 1, 2
            end
            @test cmds_ev[fill_idx].kind == Strata.CMD_FILL_ROUNDED_RECT
            @test cmds_ev[fill_idx].p2 == 160.0f0 && cmds_ev[fill_idx].p3 == 90.0f0
            @test cmds_ev[fill_idx].aux ≈ ui.tokens.radius_lg
            @test cmds_ev[fill_idx].color == expected_bg
            @test cmds_ev[stroke_idx].kind == Strata.CMD_STROKE_ROUNDED_RECT
            @test cmds_ev[stroke_idx].p2 == 160.0f0 && cmds_ev[stroke_idx].p3 == 90.0f0
            @test cmds_ev[stroke_idx].p4 ≈ ui.tokens.radius_lg
            @test cmds_ev[stroke_idx].aux ≈ ui.theme.border_width
            @test cmds_ev[stroke_idx].color == ui.theme.border
        end

        # VARIANT_OUTLINE concrete DrawCommand check
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        begin_hstack!(ui; align = ALIGN_START)
        begin_card!(ui; elevation = ELEV_LG, variant = VARIANT_OUTLINE, width = 160.0f0, height = 90.0f0)
        end_card!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        cmds_vo = list.commands[1:list.count]
        @test length(cmds_vo) == 1
        @test cmds_vo[1].kind == Strata.CMD_STROKE_ROUNDED_RECT
        @test cmds_vo[1].p2 == 160.0f0 && cmds_vo[1].p3 == 90.0f0
        @test cmds_vo[1].p4 ≈ ui.tokens.radius_lg
        @test cmds_vo[1].aux ≈ ui.theme.border_width
        @test cmds_vo[1].color == ui.theme.border

        # VARIANT_GLASS concrete DrawCommand check (shadow + blur backdrop + glass border)
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        begin_hstack!(ui; align = ALIGN_START)
        begin_card!(ui; elevation = ELEV_MD, variant = VARIANT_GLASS, width = 160.0f0, height = 90.0f0)
        end_card!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        cmds_vg = list.commands[1:list.count]
        scol_md, sblur_md, _ = elevation_shadow(ui.tokens, ELEV_MD)
        @test any(c -> c.kind == Strata.CMD_DROP_SHADOW && c.p4 ≈ sblur_md && c.color == scol_md && c.aux ≈ ui.tokens.radius_lg, cmds_vg)
        @test any(c -> c.kind == Strata.CMD_BLUR_BACKDROP && c.p2 == 160.0f0 && c.p3 == 90.0f0 && c.aux ≈ ui.tokens.radius_lg, cmds_vg)

        # Direct begin_card! inside begin_free_canvas! places at (0, 0) without (variant, elevation) shift
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        begin_free_canvas!(ui; id = widget_id("fc_card_test"), padding = Edges(10.0f0), width = 400.0f0, height = 240.0f0)
        begin_card!(ui; id = widget_id("fc_direct_card"), variant = VARIANT_DESTRUCTIVE, elevation = ELEV_LG, width = 120.0f0, height = 60.0f0)
        ui_label!(ui, "Direct")
        end_card!(ui)
        begin_free_item!(ui, 40.0f0, 50.0f0, 140.0f0, 70.0f0)
        begin_card!(ui; id = widget_id("fc_item_card"), variant = VARIANT_SECONDARY, elevation = ELEV_SM)
        ui_label!(ui, "Item")
        end_card!(ui)
        end_container!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        fc_r = widget_rect(ui, widget_id("fc_card_test"))
        dc_r = widget_rect(ui, widget_id("fc_direct_card"))
        ic_r = widget_rect(ui, widget_id("fc_item_card"))
        @test dc_r == Rect(fc_r.x + 10.0f0, fc_r.y + 10.0f0, 120.0f0, 60.0f0)
        @test ic_r == Rect(fc_r.x + 50.0f0, fc_r.y + 60.0f0, 140.0f0, 70.0f0)
        scol_lg, sblur_lg, _ = elevation_shadow(ui.tokens, ELEV_LG)
        @test any(c -> c.kind == Strata.CMD_DROP_SHADOW && c.p4 ≈ sblur_lg && c.color == scol_lg, list.commands[1:list.count])

        # 0 B/frame steady state
        for _ in 1:3
            render_cards!()
        end
        @test (@allocated render_cards!()) == 0
    end

    # 4. Menu key capture gates ui_chip!, ui_button!, and ui_icon_button!
    @testset "Menu key capture gates ui_chip!, ui_button!, and ui_icon_button!" begin
        inp_mk = InputState()
        ui_mk = UIContext(atlas, inp_mk)
        list_mk = DrawList(512)
        vp_mk = Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0)

        id_tgt = widget_id("mk_ctx_target")
        id_ctx = widget_id("mk_ctx_menu")
        id_mit = widget_id("mk_ctx_item")
        id_chip = widget_id("mk_chip")
        id_gbtn = widget_id("mk_grp_btn")
        id_gib = widget_id("mk_grp_ib")
        id_solo = widget_id("mk_solo_btn")

        function render_mk!()
            reset!(list_mk)
            begin_frame!(ui_mk, vp_mk, 0.016f0)
            begin_vstack!(ui_mk; gap = 8.0f0, padding = Edges(16.0f0))
            ui_button!(ui_mk, id_tgt, "Ctx Target")
            if begin_context_menu!(ui_mk, id_ctx, id_tgt)
                ui_menu_item!(ui_mk, id_mit, "Action")
                end_context_menu!(ui_mk)
            end
            chip_res = ui_chip!(ui_mk, id_chip, "Closable"; closable = true)
            begin_button_group!(ui_mk; vertical = false, gap = 0.0f0)
            gbtn_res = ui_button!(ui_mk, id_gbtn, "Grouped")
            gib_res = ui_icon_button!(ui_mk, id_gib, ICON_SEARCH)
            end_button_group!(ui_mk)
            solo_res = ui_button!(ui_mk, id_solo, "Solo")
            end_container!(ui_mk)
            end_frame!(ui_mk, list_mk)
            return (chip_res, gbtn_res, gib_res, solo_res)
        end

        # Warm up layout so prev_ctx_target_ids and widget_rects are populated
        render_mk!()
        render_mk!()
        rtgt = widget_rect(ui_mk, id_tgt)
        @test rtgt.w > 0.0f0 && rtgt.h > 0.0f0

        # Not-blocked case (no menu open -> menu_keys_captured == false)
        request_focus!(ui_mk, id_chip)
        inp_mk.last_key = KEY_RETURN
        @test render_mk!()[1] == (true, false)
        @test !ui_mk.overlays.menu_keys_captured
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_SPACE
        @test render_mk!()[1] == (true, false)
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_DELETE
        @test render_mk!()[1] == (false, true)
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_BACKSPACE
        @test render_mk!()[1] == (false, true)

        request_focus!(ui_mk, id_gbtn)
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_RETURN
        @test render_mk!()[2] == true
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_SPACE
        @test render_mk!()[2] == true

        request_focus!(ui_mk, id_gib)
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_RETURN
        @test render_mk!()[3] == true
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_SPACE
        @test render_mk!()[3] == true

        request_focus!(ui_mk, id_solo)
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_RETURN
        @test render_mk!()[4] == true
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_SPACE
        @test render_mk!()[4] == true

        # Blocked case 1: same-frame right-click on ctx_target latches menu_keys_captured
        request_focus!(ui_mk, id_chip)
        reset_frame_input!(inp_mk)
        inp_mk.mouse_x = rtgt.x + rtgt.w * 0.5f0
        inp_mk.mouse_y = rtgt.y + rtgt.h * 0.5f0
        inp_mk.mouse_right_clicked = true
        inp_mk.last_key = KEY_DELETE
        @test render_mk!()[1] == (false, false)
        @test ui_mk.overlays.menu_keys_captured

        # Blocked case 2: menu stays open on subsequent frames (Space/Delete/Backspace)
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_SPACE
        @test render_mk!()[1] == (false, false)
        @test ui_mk.overlays.menu_keys_captured

        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_BACKSPACE
        @test render_mk!()[1] == (false, false)
        @test ui_mk.overlays.menu_keys_captured

        request_focus!(ui_mk, id_gbtn)
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_SPACE
        @test render_mk!()[2] == false
        @test ui_mk.overlays.menu_keys_captured

        request_focus!(ui_mk, id_gib)
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_SPACE
        @test render_mk!()[3] == false
        @test ui_mk.overlays.menu_keys_captured

        request_focus!(ui_mk, id_solo)
        reset_frame_input!(inp_mk)
        inp_mk.last_key = KEY_SPACE
        @test render_mk!()[4] == false
        @test ui_mk.overlays.menu_keys_captured

        # Blocked KEY_RETURN while menu is open (also re-open for each widget so menu stays open)
        for (fid, idx) in ((id_chip, 1), (id_gbtn, 2), (id_gib, 3), (id_solo, 4))
            reset_frame_input!(inp_mk)
            inp_mk.mouse_x = rtgt.x + rtgt.w * 0.5f0
            inp_mk.mouse_y = rtgt.y + rtgt.h * 0.5f0
            inp_mk.mouse_right_clicked = true
            render_mk!() # open context menu cleanly
            request_focus!(ui_mk, fid)
            reset_frame_input!(inp_mk)
            inp_mk.last_key = KEY_RETURN
            res = render_mk!()
            @test ui_mk.overlays.menu_keys_captured
            @test res[idx] == (idx == 1 ? (false, false) : false)
        end
    end
end
