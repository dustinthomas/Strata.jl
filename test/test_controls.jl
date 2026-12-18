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
        k == ICON_NONE && continue
        idx = Int(UInt8(k)) - 1
        x = Float32((idx % 5) * 44 + 8)
        y = Float32(div(idx, 5) * 44 + 8)
        draw_icon!(list, k, x, y, 24.0f0, rgba(56, 189, 248))
    end
    cnt_before = list.count
    draw_icon!(list, ICON_NONE, 10.0f0, 10.0f0, 24.0f0, rgba(56, 189, 248))
    @test list.count == cnt_before
    @test (@allocated draw_icon!(list, ICON_NONE, 10.0f0, 10.0f0, 24.0f0, rgba(255, 255, 255))) == 0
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

    @testset "Issue #14: _format_f64_into_buf! clears undo/redo history" begin
        tb = TextBuffer("10")
        @test text_buffer_insert_bytes!(tb, collect(codeunits("5")), tb.len)
        @test text_buffer_insert_bytes!(tb, collect(codeunits("9")), tb.len)
        @test text_buffer_undo!(tb)
        @test Strata.edit_history_can_undo(tb.history)
        @test Strata.edit_history_can_redo(tb.history)

        Strata._format_f64_into_buf!(tb, 42.5, false)
        @test text_buffer_string(tb) == "42.5"
        @test !Strata.edit_history_can_undo(tb.history)
        @test !Strata.edit_history_can_redo(tb.history)
        @test tb.history.count == Int32(0)
        @test tb.history.cursor == Int32(0)
        @test tb.history.slab_used == Int32(0)
        @test !text_buffer_undo!(tb)
        @test !text_buffer_redo!(tb)
        @test text_buffer_string(tb) == "42.5"

        inp_cz = InputState()
        inp_cz.last_key = KEY_Z
        inp_cz.key_mod = MOD_CTRL
        @test !text_buffer_handle_input!(tb, inp_cz)
        @test text_buffer_string(tb) == "42.5"

        # Non-finite path (NaN) also clears history
        @test text_buffer_insert_bytes!(tb, collect(codeunits("1")), tb.len)
        @test Strata.edit_history_can_undo(tb.history)
        Strata._format_f64_into_buf!(tb, NaN, false)
        @test text_buffer_string(tb) == "0"
        @test !Strata.edit_history_can_undo(tb.history)
        @test !Strata.edit_history_can_redo(tb.history)

        # Subsequent edits still undo cleanly back to "0"
        tb.cursor = tb.len
        @test text_buffer_insert_bytes!(tb, collect(codeunits("7")), tb.len)
        @test text_buffer_string(tb) == "07"
        @test text_buffer_undo!(tb)
        @test text_buffer_string(tb) == "0"

        # Zero allocations & zero dynamic dispatch
        Strata._format_f64_into_buf!(tb, 42.5, false)
        @test (@allocated Strata._format_f64_into_buf!(tb, 42.5, false)) == 0
        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(Strata._format_f64_into_buf!, (TextBuffer, Float64, Bool))
        end

        # End-to-end ui_spinbox! (KEY_RETURN commit, KEY_ESCAPE revert, stepper commit)
        sb_inp = InputState()
        sb_ui = UIContext(empty_sdf_atlas(), sb_inp)
        sb_dl = DrawList(2048)
        sb_vp = Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0)
        sb_st = SpinBoxState(10.0)
        sb_val = 10.0
        sb_id = widget_id("sb_14")
        function _sb14_step!(v::Float64)
            reset!(sb_dl)
            begin_frame!(sb_ui, sb_vp, 0.016f0)
            out_v, _ = ui_spinbox!(sb_ui, sb_id, sb_st, v, -100.0, 1000.0; step = 1.0, width = 180.0f0)
            end_frame!(sb_ui, sb_dl)
            return out_v
        end
        sb_val = _sb14_step!(sb_val)
        sb_r = widget_rect(sb_ui, sb_id)

        # 1) Commit via KEY_RETURN after typing + backspace
        reset_frame_input!(sb_inp)
        sb_inp.mouse_x = sb_r.x + 12.0f0; sb_inp.mouse_y = sb_r.y + sb_r.h * 0.5f0
        sb_inp.mouse_clicked = true
        sb_val = _sb14_step!(sb_val)
        reset_frame_input!(sb_inp)
        input_push_text!(sb_inp, "99")
        sb_val = _sb14_step!(sb_val)
        reset_frame_input!(sb_inp)
        sb_inp.last_key = KEY_BACKSPACE
        sb_val = _sb14_step!(sb_val)
        @test text_buffer_string(sb_st.tb) == "9"
        @test Strata.edit_history_can_undo(sb_st.tb.history)
        reset_frame_input!(sb_inp)
        sb_inp.last_key = KEY_RETURN
        sb_val = _sb14_step!(sb_val)
        @test sb_val == 9.0
        @test text_buffer_string(sb_st.tb) == "9"
        @test !Strata.edit_history_can_undo(sb_st.tb.history)
        # Refocus spinbox and send Ctrl+Z
        reset_frame_input!(sb_inp)
        sb_inp.mouse_x = sb_r.x + 12.0f0; sb_inp.mouse_y = sb_r.y + sb_r.h * 0.5f0
        sb_inp.mouse_clicked = true
        sb_val = _sb14_step!(sb_val)
        reset_frame_input!(sb_inp)
        sb_inp.last_key = KEY_Z; sb_inp.key_mod = MOD_CTRL
        sb_val = _sb14_step!(sb_val)
        @test text_buffer_string(sb_st.tb) == "9"

        # 2) Revert via KEY_ESCAPE
        reset_frame_input!(sb_inp)
        sb_inp.key_mod = MOD_NONE
        input_push_text!(sb_inp, "123")
        sb_val = _sb14_step!(sb_val)
        @test text_buffer_string(sb_st.tb) == "123"
        @test Strata.edit_history_can_undo(sb_st.tb.history)
        reset_frame_input!(sb_inp)
        sb_inp.last_key = KEY_ESCAPE
        sb_val = _sb14_step!(sb_val)
        @test text_buffer_string(sb_st.tb) == "9"
        @test !Strata.edit_history_can_undo(sb_st.tb.history)
        reset_frame_input!(sb_inp)
        sb_inp.mouse_x = sb_r.x + 12.0f0; sb_inp.mouse_y = sb_r.y + sb_r.h * 0.5f0
        sb_inp.mouse_clicked = true
        sb_val = _sb14_step!(sb_val)
        reset_frame_input!(sb_inp)
        sb_inp.last_key = KEY_Z; sb_inp.key_mod = MOD_CTRL
        sb_val = _sb14_step!(sb_val)
        @test text_buffer_string(sb_st.tb) == "9"

        # 3) Stepper commit after draft edit
        reset_frame_input!(sb_inp)
        sb_inp.key_mod = MOD_NONE
        input_push_text!(sb_inp, "55")
        sb_val = _sb14_step!(sb_val)
        @test text_buffer_string(sb_st.tb) == "55"
        @test Strata.edit_history_can_undo(sb_st.tb.history)
        reset_frame_input!(sb_inp)
        sb_inp.key_mod = MOD_NONE
        sb_inp.mouse_x = sb_r.x + sb_r.w - 8.0f0; sb_inp.mouse_y = sb_r.y + 6.0f0
        sb_inp.mouse_clicked = true
        sb_val = _sb14_step!(sb_val)
        @test sb_val == 10.0
        @test text_buffer_string(sb_st.tb) == "10"
        @test !Strata.edit_history_can_undo(sb_st.tb.history)
        reset_frame_input!(sb_inp)
        sb_inp.last_key = KEY_Z; sb_inp.key_mod = MOD_CTRL
        sb_val = _sb14_step!(sb_val)
        @test text_buffer_string(sb_st.tb) == "10"

        # 4) Note 8: focused ui_spinbox! ignores UP/DOWN/RETURN while menu_keys_captured
        reset_frame_input!(sb_inp)
        sb_inp.key_mod = MOD_NONE
        sb_inp.mouse_x = sb_r.x + 12.0f0; sb_inp.mouse_y = sb_r.y + sb_r.h * 0.5f0
        sb_inp.mouse_clicked = true
        sb_val = _sb14_step!(sb_val)
        reset_frame_input!(sb_inp)
        ctx_tgt_id = widget_id("sb_ctx_tgt")
        ctx_m_id = widget_id("sb_ctx_m")
        function _sb_with_ctx!(v::Float64)
            reset!(sb_dl)
            begin_frame!(sb_ui, sb_vp, 0.016f0)
            begin_vstack!(sb_ui)
            out_v, _ = ui_spinbox!(sb_ui, sb_id, sb_st, v, -100.0, 1000.0; step = 1.0, width = 180.0f0)
            ui_button!(sb_ui, ctx_tgt_id, "T"; min_w = 80.0f0, height = 24.0f0)
            end_container!(sb_ui)
            if begin_context_menu!(sb_ui, ctx_m_id, ctx_tgt_id)
                ui_menu_item!(sb_ui, widget_id("sb_ctx_i1"), "Item1")
                end_context_menu!(sb_ui)
            end
            end_frame!(sb_ui, sb_dl)
            return out_v
        end
        sb_val = _sb_with_ctx!(sb_val)
        tr_sb = widget_rect(sb_ui, ctx_tgt_id)
        sb_inp.mouse_x = tr_sb.x + 10.0f0; sb_inp.mouse_y = tr_sb.y + 10.0f0
        sb_inp.mouse_right_clicked = true
        sb_val = _sb_with_ctx!(sb_val)
        reset_frame_input!(sb_inp)
        @test sb_ui.overlays.ctx_menu_emitted
        v_before = sb_val
        for k in (KEY_RETURN, KEY_UP, KEY_DOWN)
            sb_inp.last_key = k
            sb_val = _sb_with_ctx!(sb_val)
            @test sb_val == v_before
        end
        # Close context menu, then KEY_UP steps spinbox again
        sb_inp.last_key = KEY_ESCAPE
        sb_val = _sb_with_ctx!(sb_val)
        reset_frame_input!(sb_inp)
        @test !sb_ui.overlays.ctx_menu_emitted
        sb_inp.last_key = KEY_UP
        sb_val = _sb_with_ctx!(sb_val)
        @test sb_val == v_before + 1.0

        # CR5 Note 1: Right-click OUTSIDE context target (opens NO menu) + KEY_UP or wheel_y
        # in the SAME frame must NOT be dropped by spinbox
        reset_frame_input!(sb_inp)
        sb_inp.mouse_x = 500.0f0; sb_inp.mouse_y = 350.0f0
        sb_inp.mouse_right_clicked = true
        sb_inp.last_key = KEY_UP
        sb_val = _sb_with_ctx!(sb_val)
        reset_frame_input!(sb_inp)
        @test !sb_ui.overlays.ctx_menu_emitted
        @test sb_val == v_before + 2.0

        sb_r_ctx = widget_rect(sb_ui, sb_id)
        sb_inp.mouse_x = sb_r_ctx.x + 12.0f0; sb_inp.mouse_y = sb_r_ctx.y + sb_r_ctx.h * 0.5f0
        sb_inp.mouse_right_clicked = true
        sb_inp.wheel_y = 1.0f0
        sb_val = _sb_with_ctx!(sb_val)
        reset_frame_input!(sb_inp)
        @test !sb_ui.overlays.ctx_menu_emitted
        @test sb_val == v_before + 3.0
    end

    @testset "P1-B: ui_icon_button! variant & control_size (0 B)" begin
        ib_ui = UIContext(atlas, InputState())
        ib_list = DrawList(1024)
        function _ib_frame!(u::UIContext, l::DrawList)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 480.0f0, 240.0f0), 0.016f0)
            begin_vstack!(u; gap = 6.0f0)
            for v in instances(ControlVariant)
                ui_icon_button!(u, widget_id(Int32(UInt8(v))), ICON_PLAY, "Go"; variant = v, control_size = SIZE_SM)
            end
            ui_icon_button!(u, widget_id("ib_xs"), ICON_SETTINGS; control_size = SIZE_XS)
            ui_icon_button!(u, widget_id("ib_lg"), ICON_SAVE, "Save"; control_size = SIZE_LG)
            end_container!(u)
            end_frame!(u, l)
            return nothing
        end
        _ib_frame!(ib_ui, ib_list)
        _ib_frame!(ib_ui, ib_list)
        @test (@allocated _ib_frame!(ib_ui, ib_list)) == 0
        @test widget_rect(ib_ui, widget_id("ib_xs")).h == 24.0f0
        @test widget_rect(ib_ui, widget_id("ib_lg")).h == 38.0f0

        # Default labeled ui_icon_button! packs icon at r.x + 8 even when min_w is wide;
        # default icon-only ui_icon_button! centers icon at r.x + (r.w - isz) * 0.5
        reset!(ib_list)
        begin_frame!(ib_ui, Rect(0.0f0, 0.0f0, 480.0f0, 240.0f0), 0.016f0)
        ui_icon_button!(ib_ui, widget_id("ib_lbl_wide"), ICON_PLAY, "Run"; min_w = 200.0f0)
        end_frame!(ib_ui, ib_list)
        r_lbl = widget_rect(ib_ui, widget_id("ib_lbl_wide"))
        lbl_gx0 = Inf32
        @inbounds for i in 1:Int(ib_list.count)
            c = ib_list.commands[i]
            c.kind == Strata.CMD_SDF_GLYPH && (lbl_gx0 = min(lbl_gx0, c.p0))
        end
        # icon is at r.x + 8, isz=16, gap=6 -> label starts at r.x + 30
        @test isapprox(lbl_gx0, r_lbl.x + 8.0f0 + 16.0f0 + 6.0f0; atol = 2.0f0)
    end
end

function _quantity_frame!(ui, list, st, value, disabled, units)
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, 320f0, 80f0), 0.016f0)
    begin_vstack!(ui; align = ALIGN_START)
    begin_disabled!(ui, disabled)
    result = ui_spinbox!(ui, widget_id("quantity"), st, value, 0.0, 4000.0;
                         step = 10.0, horizontal = true, units = units, width = 150f0, height = 30f0)
    end_disabled!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    return result
end

@testset "Horizontal quantity stepping and editing" begin
    input = InputState()
    ui = UIContext(empty_sdf_atlas(), input)
    list = DrawList(1024)
    st = SpinBoxState(10.0)
    id = widget_id("quantity")
    step!(v, disabled = false, units = "kg") = _quantity_frame!(ui, list, st, v, disabled, units)
    @test step!(10.0) == (10.0, false)
    r = widget_rect(ui, id)
    @test r.w == 150f0 && r.h == 30f0
    input.mouse_x = r.x + 10f0
    input.mouse_y = r.y + r.h - 2f0
    @test step!(10.0) == (10.0, false)
    @test ui.hot_id == id
    input.mouse_down = input.mouse_clicked = true
    @test step!(10.0) == (0.0, true)
    @test step!(0.0) == (0.0, false)
    input.mouse_x = r.x + r.w - 6f0
    @test step!(0.0) == (10.0, true)
    @test ui.focus.focused_id == id
    @test step!(3995.0) == (4000.0, true)
    @test step!(4000.0) == (4000.0, false)
    @test step!(50.0, true) == (50.0, false)
    @test ui.focus.focus_count == 0
    input.mouse_y = r.y + 2f0
    input.key_mod = MOD_SHIFT
    @test step!(50.0) == (150.0, true)
    input.key_mod = MOD_NONE
    input.mouse_clicked = input.mouse_down = false
    input.last_key = KEY_UP
    for v in (3980.0, 3990.0)
        @test step!(v) == (v + 10.0, true)
    end
    @test step!(4000.0) == (4000.0, false)
    input.last_key = KEY_DOWN
    @test step!(4000.0) == (3990.0, true)
    @test step!(3990.0, true) == (3990.0, false)
    input.last_key = Int32(0)
    input.mouse_clicked = true
    input.mouse_x = r.x + r.w / 2f0
    @test step!(100.0) == (100.0, false)
    @test st.editing
    input.mouse_clicked = false
    # A long draft must scroll with the caret without covering either stepper.
    input_push_text!(input, "1234567890123456")
    @test step!(100.0) == (100.0, false)
    reset_frame_input!(input)
    input.last_key = KEY_HOME
    @test step!(100.0) == (100.0, false)
    @test st.tb.cursor == 0
    input.last_key = KEY_ESCAPE
    @test step!(100.0) == (100.0, false)
    @test !st.editing
    input.last_key = Int32(0)
    for units in ("", "L", "extremely long units")
        step!(1234.567, false, units)
        @test ui.layout.clip_depth == 0
        @test (@allocated _quantity_frame!(ui, list, st, 1234.567, false, units)) == 0
    end
end
