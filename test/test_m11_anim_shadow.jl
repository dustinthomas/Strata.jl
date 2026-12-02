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
end
