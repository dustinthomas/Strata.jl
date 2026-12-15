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

        # Disabled dims and ignores clicks
        reset!(list)
        begin_frame!(ui, vp, 0.016f0)
        begin_disabled!(ui, true)
        r_dis = ui_chip!(ui, widget_id("p3b_chip_dis"), "Locked"; closable = true)
        @test r_dis == (false, false)
        end_disabled!(ui)
        end_frame!(ui, list)

        # Zero steady-state allocations
        for _ in 1:3
            render_chips!()
        end
        @test (@allocated render_chips!()) == 0
    end

    # 2. begin_button_group! / end_button_group!
    @testset "begin_button_group! / end_button_group!" begin
        # Outside group: ui_button! draw commands must be byte-identical
        ui_ref = UIContext(atlas, InputState())
        list_ref = DrawList(512)
        ui_tst = UIContext(atlas, InputState())
        list_tst = DrawList(512)

        for _ in 1:3
            reset!(list_ref)
            begin_frame!(ui_ref, vp, 0.016f0)
            ui_button!(ui_ref, widget_id("solo_btn"), "Solo")
            end_frame!(ui_ref, list_ref)

            reset!(list_tst)
            begin_frame!(ui_tst, vp, 0.016f0)
            ui_button!(ui_tst, widget_id("solo_btn"), "Solo")
            end_frame!(ui_tst, list_tst)
        end
        @test list_ref.count == list_tst.count
        @test list_ref.commands[1:list_ref.count] == list_tst.commands[1:list_tst.count]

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
        @test (@allocated render_vgroup!()) == 0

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

        # 0 B/frame steady state
        for _ in 1:3
            render_cards!()
        end
        @test (@allocated render_cards!()) == 0
    end
end
