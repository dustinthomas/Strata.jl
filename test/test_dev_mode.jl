using Test
using Strata

@testset "M10-S1: Core Engineer Dev Mode, Input Masking, Overrides & Knobs" begin
    @test isbitstype(DevOverride)
    @test isbitstype(DevKnobEntry)
    @test sizeof(DrawCommand) == 36

    # Lazy zero-length DevState when disabled
    atlas = empty_sdf_atlas()
    real_in = InputState()
    ui = UIContext(atlas, real_in)
    dev_ui = UIContext(atlas, real_in)
    list = DrawList(4096)
    @test isempty(ui.dev.node_keys)
    @test isempty(ui.dev.overrides.entries)
    @test isempty(ui.dev.knobs.entries)

    # ui_spinbox! Escape clears input.quit
    sb = SpinBoxState(10.0)
    real_in.last_key = KEY_ESCAPE
    real_in.quit = true
    request_focus!(ui, widget_id("m10_sb"))
    begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
    ui_spinbox!(ui, widget_id("m10_sb"), sb, 10.0, 0.0, 100.0)
    end_frame!(ui, list)
    @test !real_in.quit
    real_in.last_key = Int32(0)

    # DevOverrideTable insert, lookup, Knuth backward-shift delete
    tbl = DevOverrideTable()
    for k in UInt64(1):UInt64(40)
        dev_set_override!(tbl, DevOverride(k; mask = DEV_OVR_DX, dx = Float32(k)))
    end
    @test tbl.count == Int32(40)
    @test dev_clear_override!(tbl, UInt64(15))
    @test !dev_clear_override!(tbl, UInt64(15))
    @test tbl.count == Int32(39)
    ok20, ov20 = dev_get_override(tbl, UInt64(20))
    @test ok20 && ov20.dx == 20.0f0
    dev_clear_all_overrides!(tbl)
    @test tbl.count == Int32(0)

    # Build a small sample app frame and verify Dev OFF -> 0 B/frame
    clicked_count = Ref(0)
    function sample_app!(list::DrawList, ui::UIContext, inp::InputState, w::Float32, h::Float32)
        reset!(list)
        use_in = dev_intercept_input!(ui, inp)
        ui.input = use_in
        begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
        begin_vstack!(ui; id = widget_id("root_col"), padding = Edges(16.0f0), gap = 10.0f0, weight = 1.0f0)
        begin_panel!(ui, "Panel A"; id = widget_id("panel_a"), padding = Edges(10.0f0), gap = 8.0f0)
        if ui_button!(ui, widget_id("btn_a"), "Action"; min_w = 120.0f0, height = 34.0f0)
            clicked_count[] += 1
        end
        ui_label!(ui, "SubLabel"; size_px = 14.0f0)
        end_container!(ui)
        ui_label!(ui, "Sibling"; size_px = 14.0f0)
        end_container!(ui)
        end_frame!(ui, list)
        return nothing
    end

    sample_app!(list, ui, real_in, 800.0f0, 600.0f0)
    sample_app!(list, ui, real_in, 800.0f0, 600.0f0)
    @test (@allocated sample_app!(list, ui, real_in, 800.0f0, 600.0f0)) == 0
    @test clicked_count[] == 0

    # Toggle Dev Mode with F12, Escape clears selection / never quits app
    real_in.last_key = KEY_F12
    sample_app!(list, ui, real_in, 800.0f0, 600.0f0)
    @test ui.dev.enabled && ui.dev.pick_mode

    # Clicking btn_a in Pick Mode selects it WITHOUT triggering clicked_count
    br = widget_rect(ui, widget_id("btn_a"))
    real_in.mouse_x = br.x + 10.0f0
    real_in.mouse_y = br.y + 10.0f0
    real_in.mouse_clicked = true
    dev_update_interaction!(ui, real_in)
    sample_app!(list, ui, real_in, 800.0f0, 600.0f0)
    real_in.mouse_clicked = false
    @test clicked_count[] == 0
    @test ui.dev.selected_key == widget_id("btn_a").raw

    # Drag move + SE corner resize + keyboard nudge + G/R toggles
    real_in.mouse_x = br.x + br.w
    real_in.mouse_y = br.y + br.h
    real_in.mouse_clicked = true
    real_in.mouse_down = true
    dev_update_interaction!(ui, real_in)
    real_in.mouse_clicked = false
    real_in.mouse_x += 32.0f0
    real_in.mouse_y += 16.0f0
    dev_update_interaction!(ui, real_in)
    real_in.mouse_down = false
    dev_update_interaction!(ui, real_in)
    ok_rs, ov_rs = dev_get_override(ui.dev.overrides, widget_id("btn_a").raw)
    @test ok_rs && (ov_rs.mask & DEV_OVR_W) != 0x0000

    real_in.last_key = KEY_G
    dev_update_interaction!(ui, real_in)
    @test !ui.dev.show_grid
    real_in.last_key = KEY_R
    dev_update_interaction!(ui, real_in)
    @test !ui.dev.show_rulers
    real_in.last_key = KEY_RIGHT
    dev_update_interaction!(ui, real_in)
    real_in.last_key = Int32(0)
    ui.dev.show_grid = true
    ui.dev.show_rulers = true
    dev_clear_override!(ui, widget_id("btn_a").raw)

    # Descendant translation + explicit resize override on panel_a
    pa_key = widget_id("panel_a").raw
    dev_set_override!(ui, DevOverride(pa_key; mask = DEV_OVR_DX | DEV_OVR_DY | DEV_OVR_W | DEV_OVR_H,
                                      dx = 24.0f0, dy = 12.0f0, fixed_w = 240.0f0, fixed_h = 160.0f0))
    sample_app!(list, ui, real_in, 800.0f0, 600.0f0)
    pa_r = widget_rect(ui, widget_id("panel_a"))
    btn_r2 = widget_rect(ui, widget_id("btn_a"))
    @test pa_r.w ≈ 240.0f0 && pa_r.h ≈ 160.0f0
    @test btn_r2.x >= pa_r.x && btn_r2.y >= pa_r.y

    # Hide override zeros widget_rect and refreshes store
    dev_set_override!(ui, DevOverride(widget_id("btn_a").raw; mask = DEV_OVR_HIDDEN, flags = DEV_OVR_FLAG_HIDDEN))
    sample_app!(list, ui, real_in, 800.0f0, 600.0f0)
    @test widget_rect(ui, widget_id("btn_a")).w == 0.0f0
    dev_clear_override!(ui, widget_id("btn_a").raw)
    dev_clear_override!(ui, pa_key)

    # Immediate-mode dev_knob! & dev_command! (0 B/frame)
    g = dev_knob!(ui, "Gain", 1.5f0; min_v = 0.0f0, max_v = 5.0f0)
    @test g == 1.5f0
    b = dev_knob!(ui, "Show", true)
    @test b === true
    c = dev_command!(ui, "Pulse")
    @test c === false
    @test (@allocated dev_knob!(ui, "Gain", 1.5f0; min_v = 0.0f0, max_v = 5.0f0)) == 0
    @test (@allocated dev_knob!(ui, "Show", true)) == 0
    @test (@allocated dev_command!(ui, "Pulse")) == 0

    # Overlay + Separate dev_ui HUD steady-state 0 B/frame
    function render_dev_full!(list::DrawList, app_ui::UIContext, dev_ui::UIContext, inp::InputState)
        sample_app!(list, app_ui, inp, 800.0f0, 600.0f0)
        emit_dev_overlay!(list, app_ui)
        hud_r = emit_dev_hud!(list, app_ui, dev_ui)
        dev_update_interaction!(app_ui, inp; hud_rect = hud_r, dev_ui_focused = dev_ui.focus.focused_id != WIDGET_ID_NONE)
        return nothing
    end
    render_dev_full!(list, ui, dev_ui, real_in)
    render_dev_full!(list, ui, dev_ui, real_in)
    @test (@allocated render_dev_full!(list, ui, dev_ui, real_in)) == 0

    # draw_sdf_hex64! 0 B/frame
    @test (@allocated draw_sdf_hex64!(list, atlas, 10.0f0, 10.0f0, UInt64(0x1234abcd), 12.0f0, rgba(255, 255, 255))) == 0

    # Escape with Dev Mode enabled clears quit and exits Dev Mode cleanly
    ui.dev.selected_key = UInt64(0)
    real_in.last_key = KEY_ESCAPE
    real_in.quit = true
    dev_intercept_input!(ui, real_in)
    @test !real_in.quit
    @test !ui.dev.enabled

    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(resolve_layout_dev!, (UIContext,))
        assert_zero_dynamic_dispatch(dev_intercept_input!, (UIContext, InputState))
        assert_zero_dynamic_dispatch(emit_dev_overlay!, (DrawList, UIContext))
        assert_zero_dynamic_dispatch(emit_dev_hud!, (DrawList, UIContext, UIContext))
        assert_zero_dynamic_dispatch(dev_knob!, (UIContext, String, Float32))
        assert_zero_dynamic_dispatch(draw_sdf_hex64!, (DrawList, SDFFontAtlas, Float32, Float32, UInt64, Float32, ColorRGBA))
    end
end
