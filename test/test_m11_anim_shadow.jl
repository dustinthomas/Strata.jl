using Test
using Strata

@testset "M11-S2: Micro-Animations, Layered Shadows, Tooltip Dwell & Ellipsis" begin
    atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
    inp = InputState()
    ui = UIContext(atlas, inp)
    list = DrawList(4096)

    @testset "Zero-Alloc Ellipsis Truncation" begin
        reset!(list)
        cx_full = draw_sdf_text_ellipsis!(list, atlas, 10.0f0, 10.0f0, "Short", 16.0f0, rgba(255, 255, 255), 200.0f0)
        @test cx_full > 10.0f0
        reset!(list)
        cx_trunc = draw_sdf_text_ellipsis!(list, atlas, 10.0f0, 10.0f0, "Very Long Panel Header That Must Truncate", 16.0f0, rgba(255, 255, 255), 90.0f0)
        @test cx_trunc <= 100.5f0
        @test (@allocated draw_sdf_text_ellipsis!(list, atlas, 10.0f0, 10.0f0, "Very Long Panel Header That Must Truncate", 16.0f0, rgba(255, 255, 255), 90.0f0)) == 0
    end

    @testset "hover_t / active_t Animation & ui_needs_redraw Settling" begin
        tog = Ref(false)
        function step_anim!(u::UIContext, l::DrawList, dt::Float32)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 400.0f0, 240.0f0), dt)
            ui_button!(u, widget_id("anim_btn"), "Hover"; height = 34.0f0)
            tog[] = ui_toggle!(u, widget_id("anim_tog"), "Toggle", tog[])
            end_frame!(u, l)
            return nothing
        end

        step_anim!(ui, list, 0.016f0)
        br = widget_rect(ui, widget_id("anim_btn"))
        inp.mouse_x = br.x + br.w * 0.5f0
        inp.mouse_y = br.y + br.h * 0.5f0
        step_anim!(ui, list, 0.016f0)
        @test ui_needs_redraw(ui)
        for _ in 1:40
            step_anim!(ui, list, 0.05f0)
        end
        @test !ui_needs_redraw(ui)
    end

    @testset "Tooltip Dwell Timer & Layered Popup Shadow" begin
        ui2 = UIContext(atlas, InputState())
        function step_tip!(u::UIContext, l::DrawList, dt::Float32)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 400.0f0, 240.0f0), dt)
            bid = widget_id("dwell_btn")
            ui_button!(u, bid, "Target"; min_w = 100.0f0, height = 34.0f0)
            ui_tooltip!(u, bid, "Delayed tooltip"; delay_s = 0.35f0)
            end_frame!(u, l)
            return nothing
        end

        step_tip!(ui2, list, 0.016f0)
        br = widget_rect(ui2, widget_id("dwell_btn"))
        ui2.input.mouse_x = br.x + br.w * 0.5f0
        ui2.input.mouse_y = br.y + br.h * 0.5f0

        # Frame 1 of hover: dwell = 0.0 < 0.35 -> hidden, ui_needs_redraw = true
        step_tip!(ui2, list, 0.10f0)
        @test Int(ui2.overlays.count) == 0
        @test ui_needs_redraw(ui2)

        # Advance past 0.35s -> tooltip appears with layered shadow commands
        step_tip!(ui2, list, 0.20f0)
        @test Int(ui2.overlays.count) == 0
        step_tip!(ui2, list, 0.20f0)
        @test Int(ui2.overlays.count) == 1
        @test ui2.overlays.items[1].kind == OVERLAY_TOOLTIP
        # Layered shadow emits 3 RoundedRect commands before the tooltip box
        @test Int(list.count) >= 6
    end

    @testset "P1-C: Unified hover_t / active_t Settling Across All Interactive Controls (0 B)" begin
        chk_v = Ref(false)
        seg_v = Ref(Int32(1))
        tab_v = Ref(Int32(1))
        dd_v = Ref(Int32(1))
        sld_v = Ref(0.4f0)
        seg_opts = ["One", "Two", "Three"]
        tab_opts = ["TabA", "TabB"]
        dd_opts = ["Item1", "Item2"]

        function _p1c_frame!(u::UIContext, l::DrawList, dt::Float32)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 640.0f0, 480.0f0), dt)
            begin_vstack!(u; gap = 4.0f0, padding = Edges(8.0f0))
            chk_v[] = ui_checkbox!(u, widget_id("p1c_chk"), "Check", chk_v[])
            seg_v[] = ui_segmented!(u, widget_id("p1c_seg"), seg_opts, seg_v[])
            tab_v[] = ui_tab_bar!(u, widget_id("p1c_tab"), tab_v[], tab_opts)
            dd_v[] = ui_dropdown!(u, widget_id("p1c_dd"), dd_v[], dd_opts)
            sld_v[] = ui_slider!(u, widget_id("p1c_sld"), "Gain", sld_v[], 0.0f0, 1.0f0)
            if begin_section!(u, widget_id("p1c_sec"), "Section")
                open_t, _ = begin_tree_node!(u, widget_id("p1c_tree"), "Root")
                open_t && end_tree_node!(u)
                end_section!(u)
            end
            end_container!(u)
            end_frame!(u, l)
            return nothing
        end

        u3 = UIContext(atlas, InputState())
        _p1c_frame!(u3, list, 0.016f0)
        for _ in 1:40
            _p1c_frame!(u3, list, 0.05f0)
        end
        @test !ui_needs_redraw(u3)

        for wid in (
            widget_id("p1c_chk"), widget_id("p1c_seg"), widget_id("p1c_tab"),
            widget_id("p1c_dd"), widget_id("p1c_sld"), widget_id("p1c_sec"),
            widget_id("p1c_tree"),
        )
            r = widget_rect(u3, wid)
            @test r.w > 0.0f0 && r.h > 0.0f0
            u3.input.mouse_x = r.x + r.w * 0.5f0
            u3.input.mouse_y = r.y + r.h * 0.5f0
            _p1c_frame!(u3, list, 0.016f0)
            @test ui_needs_redraw(u3)
            for _ in 1:40
                _p1c_frame!(u3, list, 0.05f0)
            end
            @test !ui_needs_redraw(u3)
        end

        u3.input.mouse_x = -10.0f0; u3.input.mouse_y = -10.0f0
        for _ in 1:40
            _p1c_frame!(u3, list, 0.05f0)
        end
        @test !ui_needs_redraw(u3)
        @test (@allocated _p1c_frame!(u3, list, 0.016f0)) == 0
    end

    @testset "P2-A: Token-driven Layered Shadow & ElevationLevel (0 B)" begin
        l_def = DrawList(128)
        tk_def = theme_tokens(dark_theme())
        r = Rect(40.0f0, 40.0f0, 120.0f0, 80.0f0)
        Strata._emit_layered_shadow!(l_def, r, 6.0f0, tk_def, ELEV_MD)
        @test Int(l_def.count) == 3
        @test l_def.commands[1].color == ColorRGBA(0x0a000000)
        @test l_def.commands[2].color == ColorRGBA(0x14000000)
        @test l_def.commands[3].color == ColorRGBA(0x20000000)
        @test (@allocated Strata._emit_layered_shadow!(l_def, r, 6.0f0, tk_def, ELEV_MD)) == 0

        l_none = DrawList(64)
        Strata._emit_layered_shadow!(l_none, r, 6.0f0, tk_def, ELEV_NONE)
        @test Int(l_none.count) == 0

        l_lg = DrawList(64)
        tk_red = with_tokens(tk_def; shadow_color = ColorRGBA(0x40ff0000), shadow_blur_lg = 16.0f0)
        Strata._emit_layered_shadow!(l_lg, r, 6.0f0, tk_red, ELEV_LG)
        @test Int(l_lg.count) == 3
        @test l_lg.commands[3].color == ColorRGBA(0x40ff0000)
        @test l_lg.commands[1].p2 > l_def.commands[1].p2
    end
end
