function _test_controls_frame(u::UIContext, l::DrawList, v::Rect, sb::SpinBoxState, val::Float64, live::Bool,
                              modes::Vector{String}, mode::Int32, gcfg::GaugeConfig)::Tuple{Float64, Bool, Bool, Int32}
    reset!(l)
    begin_frame!(u, v, 0.016f0)
    begin_vstack!(u; padding = Edges(10.0f0), gap = 8.0f0)
    begin_hstack!(u; gap = 8.0f0)
    ui_icon!(u, ICON_VALVE; size = 18.0f0)
    b_play = ui_icon_button!(u, widget_id("c_play"), ICON_PLAY, "Run"; height = 30.0f0)
    ui_icon_button!(u, widget_id("c_set"), ICON_SETTINGS; height = 30.0f0)
    end_container!(u)
    nv, com = ui_spinbox!(u, widget_id("c_sb"), sb, val, -100.0, 1000.0;
                          step = 1.0, units = "°C", scientific = false, live = live, width = 200.0f0)
    nmode = ui_segmented!(u, widget_id("c_seg"), modes, mode)
    begin_hstack!(u; gap = 8.0f0)
    ui_gauge!(u, widget_id("c_g1"), nv, gcfg; width = 140.0f0, height = 115.0f0)
    ui_led!(u, "Interlock", STATUS_OK)
    ui_led!(u, "Fault", STATUS_FAULT)
    ui_led!(u, "Off", STATUS_OFF)
    end_container!(u)
    end_container!(u)
    end_frame!(u, l)
    return (nv, com, b_play, nmode)
end

function _test_controls_render_only(u::UIContext, l::DrawList, v::Rect, sb::SpinBoxState, val::Float64,
                                    modes::Vector{String}, mode::Int32, gcfg::GaugeConfig)::Nothing
    _test_controls_frame(u, l, v, sb, val, false, modes, mode, gcfg)
    return nothing
end

@testset "M5-S3: Pure-Core Vector Icons & Controls-Safe ui_spinbox!" begin
    # 1. All 22 IconKind variants render cleanly across CPU & GL tessellation at 0 B
    list = DrawList(2048)
    fb = Framebuffer(240, 240)
    clear!(fb, rgba(15, 23, 42))
    for k in instances(IconKind)
        idx = Int(UInt8(k)) - 1
        x = Float32((idx % 5) * 44 + 8)
        y = Float32(div(idx, 5) * 44 + 8)
        draw_icon!(list, k, x, y, 24.0f0, rgba(56, 189, 248))
    end
    @test list.count >= Int32(22)
    execute!(fb, list, empty_sdf_atlas())
    @test count(p -> p != rgba(15, 23, 42).argb, fb.pixels) > 200
    mesh = MeshBuffer(2048, 4096, 8)
    tessellate!(mesh, list, empty_sdf_atlas(), Int32(240), Int32(240))
    @test mesh.vcount > Int32(40)
    @test (@allocated draw_icon!(list, ICON_VALVE, 10.0f0, 10.0f0, 20.0f0, rgba(255, 255, 255))) == 0

    # 2. Float64 zero-alloc formatting & scientific parsing
    tb = TextBuffer(; capacity = 32)
    Strata._format_f64_into_buf!(tb, 2.5e-6, true)
    @test text_buffer_string(tb) == "2.50e-06"
    v_p, ok_p = Strata._parse_f64_from_buf(tb.bytes, tb.len)
    @test ok_p && isapprox(v_p, 2.5e-6; rtol = 1e-6)
    Strata._format_f64_into_buf!(tb, -42.5, false)
    @test text_buffer_string(tb) == "-42.5"
    v_n, ok_n = Strata._parse_f64_from_buf(tb.bytes, tb.len)
    @test ok_n && v_n == -42.5
    @test !Strata._parse_f64_from_buf(UInt8[UInt8('a'), UInt8('b')], Int32(2))[2]
    @test Strata._parse_f64_from_buf(Vector{UInt8}(codeunits("+1.5e+2")), Int32(7)) == (150.0, true)
    @test !Strata._parse_f64_from_buf(Vector{UInt8}(codeunits("1.5e")), Int32(4))[2]

    # 3. ui_icon_button!, ui_spinbox!, ui_segmented!, ui_gauge!, ui_led!
    atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1536)
    input = InputState()
    ui = UIContext(atlas, input)
    vp = Rect(0.0f0, 0.0f0, 640.0f0, 360.0f0)
    sb = SpinBoxState(100.0)
    val = 100.0
    modes = ["MANUAL", "AUTO", "VENT"]
    mode = Int32(1)
    gcfg = GaugeConfig(; min_val = 0.0, max_val = 500.0, warn_val = 350.0, fault_val = 450.0, units = "°C", label = "Chamber")
    _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    sbr = widget_rect(ui, widget_id("c_sb"))
    pbr = widget_rect(ui, widget_id("c_play"))
    segr = widget_rect(ui, widget_id("c_seg"))

    # Click icon button
    input.mouse_x = pbr.x + 10.0f0; input.mouse_y = pbr.y + 10.0f0; input.mouse_clicked = true
    _, _, bp, _ = _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    @test bp
    input.mouse_clicked = false

    # Click spinbox up stepper with Shift (10x step)
    input.mouse_x = sbr.x + sbr.w - 8.0f0
    input.mouse_y = sbr.y + 6.0f0
    input.mouse_clicked = true
    input.key_mod = MOD_SHIFT
    val, com, _, _ = _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    @test com && val == 110.0
    input.mouse_clicked = false

    # Click spinbox down stepper with Ctrl (0.1x step)
    input.mouse_y = sbr.y + sbr.h - 6.0f0
    input.mouse_clicked = true
    input.key_mod = MOD_CTRL
    val, com, _, _ = _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    @test com && isapprox(val, 109.9; atol = 1e-6)
    input.mouse_clicked = false; input.key_mod = MOD_NONE

    # Scroll wheel + KEY_UP / KEY_DOWN when focused
    input.mouse_x = sbr.x + 20.0f0; input.mouse_y = sbr.y + 10.0f0; input.wheel_y = 1.0f0
    val, com, _, _ = _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    @test com && isapprox(val, 110.9; atol = 1e-6)
    input.wheel_y = 0.0f0
    input.last_key = KEY_UP
    val, com, _, _ = _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    @test com && isapprox(val, 111.9; atol = 1e-6)
    input.last_key = KEY_DOWN
    val, com, _, _ = _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    @test com && isapprox(val, 110.9; atol = 1e-6)
    input.last_key = Int32(0)

    # Explicit commit (`live = false`): typing updates draft without committing until Enter; Esc reverts
    input.mouse_clicked = true
    _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    input.mouse_clicked = false
    text_buffer_select_all!(sb.tb)
    input_push_text!(input, "250")
    val_mid, com_mid, _, _ = _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    input.text_len = Int32(0)
    @test !com_mid && isapprox(val_mid, 110.9; atol = 1e-6) && sb.draft_dirty
    input.last_key = KEY_RETURN
    val, com, _, _ = _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    @test com && val == 250.0 && !sb.draft_dirty
    input.last_key = Int32(0)

    # Live mode (`live = true`) + Escape revert
    input.mouse_clicked = true
    _test_controls_frame(ui, list, vp, sb, val, true, modes, mode, gcfg)
    input.mouse_clicked = false
    text_buffer_select_all!(sb.tb)
    input_push_text!(input, "360")
    val, com, _, _ = _test_controls_frame(ui, list, vp, sb, val, true, modes, mode, gcfg)
    input.text_len = Int32(0)
    @test com && val == 360.0
    input.last_key = KEY_ESCAPE
    _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    input.last_key = Int32(0)

    # Segmented selector click + Left/Right keyboard
    input.mouse_x = segr.x + segr.w * 0.5f0; input.mouse_y = segr.y + 10.0f0; input.mouse_clicked = true
    _, _, _, mode = _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    @test mode == Int32(2)
    input.mouse_clicked = false
    input.last_key = KEY_RIGHT
    _, _, _, mode = _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    @test mode == Int32(3)
    input.last_key = KEY_LEFT
    _, _, _, mode = _test_controls_frame(ui, list, vp, sb, val, false, modes, mode, gcfg)
    @test mode == Int32(2)
    input.last_key = Int32(0)

    # Steady-state 0 B/frame
    _test_controls_render_only(ui, list, vp, sb, val, modes, mode, gcfg)
    _test_controls_render_only(ui, list, vp, sb, val, modes, mode, gcfg)
    @test (@allocated _test_controls_render_only(ui, list, vp, sb, val, modes, mode, gcfg)) == 0

    assert_zero_dynamic_dispatch(draw_icon!, (DrawList, IconKind, Float32, Float32, Float32, ColorRGBA))
    assert_zero_dynamic_dispatch(ui_icon!, (UIContext, IconKind))
    assert_zero_dynamic_dispatch(ui_icon_button!, (UIContext, WidgetID, IconKind, String))
    assert_zero_dynamic_dispatch(ui_spinbox!, (UIContext, WidgetID, SpinBoxState, Float64, Float64, Float64))
    assert_zero_dynamic_dispatch(ui_gauge!, (UIContext, WidgetID, Float64, GaugeConfig))
    assert_zero_dynamic_dispatch(ui_led!, (UIContext, String, AnnunciatorState))
    assert_zero_dynamic_dispatch(ui_segmented!, (UIContext, WidgetID, Vector{String}, Int32))

    # Segmented control measures wide enough for bold longest label across all slots (D-05)
    ui_c = UIContext(atlas, InputState(); theme = compact_theme())
    dl_c = DrawList(512)
    seg_lbls = ["Dark", "Light", "Compact", "AAA"]
    begin_frame!(ui_c, Rect(0.0f0, 0.0f0, 800.0f0, 100.0f0), 0.016f0)
    begin_hstack!(ui_c; align = ALIGN_START)
    ui_segmented!(ui_c, widget_id("seg_fit"), seg_lbls, Int32(3); height = 28.0f0)
    end_container!(ui_c)
    end_frame!(ui_c, dl_c)
    sr_fit = widget_rect(ui_c, widget_id("seg_fit"))
    max_lw = maximum(measure_text_width(atlas, s, ui_c.theme.font_sm; bold = true) for s in seg_lbls)
    @test sr_fit.w >= Float32(length(seg_lbls)) * (max_lw + 24.0f0) - 0.5f0

    # ICON_REFRESH dispatches to its own arc/arrow geometry, not ICON_DOWNLOAD (D-14)
    dl_ref = DrawList(64); dl_dwn = DrawList(64)
    draw_icon!(dl_ref, ICON_REFRESH, 0.0f0, 0.0f0, 24.0f0, rgba(255, 255, 255))
    draw_icon!(dl_dwn, ICON_DOWNLOAD, 0.0f0, 0.0f0, 24.0f0, rgba(255, 255, 255))
    @test dl_ref.count != dl_dwn.count || dl_ref.commands[1:dl_ref.count] != dl_dwn.commands[1:dl_dwn.count]
end
