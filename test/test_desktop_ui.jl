using Test
using Strata

mutable struct DesktopTestState
    sel_node::Int32
    combo_st::ComboBoxState
    combo_sel::Int32
    combo_opts::Vector{String}
    cp_st::ColorPickerState
    picked_col::ColorRGBA
    pal_st::CommandPaletteState
    pal_items::Vector{CommandItem}
    last_cmd::Int32
    tb_form::TextBuffer
end

function _render_desktop_test!(list::DrawList, ui::UIContext, st::DesktopTestState)::Nothing
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, 1000.0f0, 700.0f0), 0.016f0)
    begin_hstack!(ui; gap = 10.0f0, padding = Edges(10.0f0), weight = 1.0f0)

    # Tree pane
    begin_panel!(ui, "Tree"; width = 220.0f0)
    open1, clk1 = begin_tree_node!(ui, widget_id("t_root"), "Workspace"; default_open = true, selected = st.sel_node == 1)
    clk1 && (st.sel_node = Int32(1))
    if open1
        if ui_tree_leaf!(ui, widget_id("t_leaf1"), "main.jl"; selected = st.sel_node == 2)
            st.sel_node = Int32(2)
        end
        if ui_tree_leaf!(ui, widget_id("t_leaf2"), "app.ini"; selected = st.sel_node == 3)
            st.sel_node = Int32(3)
        end
        end_tree_node!(ui)
    end
    end_container!(ui)

    # Grid + Form + Scoped Style + ComboBox + ColorPicker
    begin_vstack!(ui; gap = 10.0f0, weight = 1.0f0)
    begin_grid!(ui, 3; gap = 8.0f0, row_height = 36.0f0)
    push_style!(ui; accent = ui.theme.danger, radius_sm = 2.0f0)
    ui_button!(ui, widget_id("g_b1"), "Danger")
    pop_style!(ui)
    ui_button!(ui, widget_id("g_b2"), "Normal")
    ui_button!(ui, widget_id("g_b3"), "Third")
    ui_button!(ui, widget_id("g_b4"), "Fourth")
    end_container!(ui)

    begin_form!(ui; label_width = 120.0f0)
    begin_form_row!(ui, "Name")
    ui_text_input!(ui, widget_id("f_name"), st.tb_form; weight = 1.0f0)
    end_form_row!(ui)
    begin_form_row!(ui, "Preset")
    st.combo_sel = ui_combobox!(ui, widget_id("f_combo"), st.combo_st, st.combo_opts, st.combo_sel; weight = 1.0f0)
    end_form_row!(ui)
    begin_form_row!(ui, "Accent")
    st.picked_col, _ = ui_color_picker!(ui, widget_id("f_cp"), st.cp_st; width = 220.0f0, height = 160.0f0)
    end_form_row!(ui)
    end_form!(ui)
    end_container!(ui)

    end_container!(ui)
    cmd = ui_command_palette!(ui, widget_id("cmd_pal"), st.pal_st, st.pal_items)
    cmd > Int32(0) && (st.last_cmd = cmd)
    end_frame!(ui, list)
    return nothing
end

@testset "Phase B Desktop UI (Grid, Form, StyleStack, Tree, ComboBox, ColorPicker, Palette)" begin
    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(16384)

    st = DesktopTestState(
        Int32(1),
        ComboBoxState(), Int32(1), ["Cobalt Dark", "Slate Light", "Amber Controls", "Oceanic"],
        ColorPickerState(rgba(59, 130, 246)), rgba(59, 130, 246),
        CommandPaletteState(),
        [CommandItem(Int32(101), "Toggle Theme", "View", "Ctrl+T"),
         CommandItem(Int32(102), "Save Settings", "File", "Ctrl+S"),
         CommandItem(Int32(103), "Reset Accent", "Style", "")],
        Int32(0),
        TextBuffer("Strata")
    )

    _render_desktop_test!(list, ui, st)
    _render_desktop_test!(list, ui, st)
    @test (@allocated _render_desktop_test!(list, ui, st)) == 0

    @testset "Grid, Form & Scoped Style Stack" begin
        b1 = widget_rect(ui, widget_id("g_b1"))
        b2 = widget_rect(ui, widget_id("g_b2"))
        b3 = widget_rect(ui, widget_id("g_b3"))
        b4 = widget_rect(ui, widget_id("g_b4"))
        @test abs(b1.y - b2.y) < 0.1f0
        @test abs(b2.y - b3.y) < 0.1f0
        @test b4.y > b1.y + 30.0f0
        @test abs(b4.x - b1.x) < 0.1f0
        @test abs(b1.w - b2.w) < 0.1f0

        # Form rows align inputs to same X (after label_width)
        fn = widget_rect(ui, widget_id("f_name"))
        fc = widget_rect(ui, widget_id("f_combo"))
        @test abs(fn.x - fc.x) < 0.5f0

        # Style stack restores theme cleanly & ui_button! honors radius_sm
        base_accent = ui.theme.accent
        push_style!(ui; accent = rgba(255, 0, 0), radius_sm = 2.0f0)
        @test ui.theme.accent == rgba(255, 0, 0)
        @test ui.theme.radius_sm == 2.0f0
        pop_style!(ui)
        @test ui.theme.accent == base_accent
        @test any(i -> list.commands[i].kind == Strata.CMD_FILL_ROUNDED_RECT && list.commands[i].aux == 2.0f0, 1:length(list))
    end

    @testset "Tree View Expand/Collapse & Leaf Selection" begin
        l2 = widget_rect(ui, widget_id("t_leaf2"))
        @test l2.w > 0.0f0
        input.mouse_x = l2.x + 10.0f0; input.mouse_y = l2.y + 10.0f0; input.mouse_clicked = true
        _render_desktop_test!(list, ui, st)
        input.mouse_clicked = false
        @test st.sel_node == Int32(3)

        # Collapse root via chevron click
        tr = widget_rect(ui, widget_id("t_root"))
        input.mouse_x = tr.x + 10.0f0; input.mouse_y = tr.y + 10.0f0; input.mouse_clicked = true
        _render_desktop_test!(list, ui, st)
        input.mouse_clicked = false
        _render_desktop_test!(list, ui, st)
        @test st.sel_node == Int32(1)
        # Re-expand root with KEY_RIGHT while focused
        input.last_key = KEY_RIGHT
        _render_desktop_test!(list, ui, st)
        input.last_key = Int32(0)
        _render_desktop_test!(list, ui, st)
        @test widget_rect(ui, widget_id("t_leaf1")).w > 0.0f0
    end

    @testset "Searchable ComboBox" begin
        cr = widget_rect(ui, widget_id("f_combo"))
        input.mouse_x = cr.x + 10.0f0; input.mouse_y = cr.y + 10.0f0; input.mouse_clicked = true
        _render_desktop_test!(list, ui, st)
        input.mouse_clicked = false
        @test st.combo_st.is_open
        # Second frame then re-click open box toggles closed & keeps focus
        _render_desktop_test!(list, ui, st)
        input.mouse_clicked = true
        _render_desktop_test!(list, ui, st)
        input.mouse_clicked = false
        @test !st.combo_st.is_open
        @test is_focused(ui, widget_id("f_combo"))
        # Re-open & filter
        input.mouse_clicked = true
        _render_desktop_test!(list, ui, st)
        input.mouse_clicked = false
        @test st.combo_st.is_open
        input_push_text!(input, "amb")
        _render_desktop_test!(list, ui, st)
        input.text_len = Int32(0)
        @test st.combo_st.match_count == Int32(1)
        @test st.combo_st.matched_idx[1] == Int32(3)
        input.last_key = KEY_RETURN
        _render_desktop_test!(list, ui, st)
        input.last_key = Int32(0)
        @test st.combo_sel == Int32(3)
        @test !st.combo_st.is_open
    end

    @testset "HSV Color Picker" begin
        c0 = hsv_to_rgba(0.25f0, 0.8f0, 0.9f0)
        h, s, v = rgba_to_hsv(c0)
        @test abs(h - 0.25f0) < 0.02f0
        @test abs(s - 0.8f0) < 0.02f0
        @test abs(v - 0.9f0) < 0.02f0

        cpr = widget_rect(ui, widget_id("f_cp"))
        sv_r, hue_r, _ = Strata._cp_rects(cpr)
        input.mouse_x = sv_r.x + sv_r.w * 0.2f0; input.mouse_y = sv_r.y + sv_r.h * 0.8f0
        input.mouse_clicked = true; input.mouse_down = true
        _render_desktop_test!(list, ui, st)
        input.mouse_clicked = false; input.mouse_down = false
        @test abs(st.cp_st.s - 0.2f0) < 0.05f0
        @test abs(st.cp_st.v - 0.2f0) < 0.05f0

        input.mouse_x = hue_r.x + 5.0f0; input.mouse_y = hue_r.y + hue_r.h * 0.5f0
        input.mouse_clicked = true; input.mouse_down = true
        _render_desktop_test!(list, ui, st)
        input.mouse_clicked = false; input.mouse_down = false
        @test abs(st.cp_st.h - 0.5f0) < 0.05f0
    end

    @testset "Ctrl+K Command Palette (Z_MODAL)" begin
        open_command_palette!(st.pal_st)
        _render_desktop_test!(list, ui, st)
        @test st.pal_st.is_open
        @test st.pal_st.match_count == Int32(3)
        input_push_text!(input, "save")
        _render_desktop_test!(list, ui, st)
        input.text_len = Int32(0)
        @test st.pal_st.match_count == Int32(1)
        input.last_key = KEY_RETURN
        _render_desktop_test!(list, ui, st)
        input.last_key = Int32(0)
        @test st.last_cmd == Int32(102)
        @test !st.pal_st.is_open
    end

    @testset "Issue #14: ComboBox & Command Palette programmatic resets clear undo/redo history" begin
        inp14 = InputState()
        ui14 = UIContext(empty_sdf_atlas(), inp14)
        list14 = DrawList(16384)
        st14 = DesktopTestState(
            Int32(1),
            ComboBoxState(), Int32(1), ["Cobalt Dark", "Slate Light", "Amber Controls", "Oceanic"],
            ColorPickerState(rgba(59, 130, 246)), rgba(59, 130, 246),
            CommandPaletteState(),
            [CommandItem(Int32(101), "Toggle Theme", "View", "Ctrl+T"),
             CommandItem(Int32(102), "Save Settings", "File", "Ctrl+S"),
             CommandItem(Int32(103), "Reset Accent", "Style", "")],
            Int32(0),
            TextBuffer("Strata")
        )
        _render_desktop_test!(list14, ui14, st14)
        cr14 = widget_rect(ui14, widget_id("f_combo"))

        # 1) ComboBox KEY_RETURN filter reset (_combobox_handle_keys!)
        reset_frame_input!(inp14)
        inp14.mouse_x = cr14.x + 10.0f0; inp14.mouse_y = cr14.y + 10.0f0
        inp14.mouse_clicked = true
        _render_desktop_test!(list14, ui14, st14)
        @test st14.combo_st.is_open

        reset_frame_input!(inp14)
        input_push_text!(inp14, "amb")
        _render_desktop_test!(list14, ui14, st14)
        reset_frame_input!(inp14)
        inp14.last_key = KEY_BACKSPACE
        _render_desktop_test!(list14, ui14, st14)
        @test text_buffer_string(st14.combo_st.filter) == "am"
        @test Strata.edit_history_can_undo(st14.combo_st.filter.history)

        reset_frame_input!(inp14)
        inp14.last_key = KEY_RETURN
        _render_desktop_test!(list14, ui14, st14)
        @test !st14.combo_st.is_open
        @test st14.combo_sel == Int32(3)
        @test text_buffer_string(st14.combo_st.filter) == ""
        @test st14.combo_st.filter.sel_anchor == Int32(-1)
        @test !Strata.edit_history_can_undo(st14.combo_st.filter.history)
        @test !Strata.edit_history_can_redo(st14.combo_st.filter.history)
        @test st14.combo_st.filter.history.count == Int32(0)
        @test st14.combo_st.filter.history.cursor == Int32(0)
        @test st14.combo_st.filter.history.slab_used == Int32(0)
        @test !text_buffer_undo!(st14.combo_st.filter)
        @test !text_buffer_redo!(st14.combo_st.filter)
        inp_cz = InputState(); inp_cz.last_key = KEY_Z; inp_cz.key_mod = MOD_CTRL
        @test !text_buffer_handle_input!(st14.combo_st.filter, inp_cz)
        @test text_buffer_string(st14.combo_st.filter) == ""

        # 2) ComboBox popup click filter reset (_combobox_popup!)
        reset_frame_input!(inp14)
        inp14.mouse_x = cr14.x + 10.0f0; inp14.mouse_y = cr14.y + 10.0f0
        inp14.mouse_clicked = true
        _render_desktop_test!(list14, ui14, st14)
        @test st14.combo_st.is_open

        reset_frame_input!(inp14)
        input_push_text!(inp14, "sl")
        _render_desktop_test!(list14, ui14, st14)
        reset_frame_input!(inp14)
        inp14.last_key = KEY_BACKSPACE
        _render_desktop_test!(list14, ui14, st14)
        @test text_buffer_string(st14.combo_st.filter) == "s"
        @test Strata.edit_history_can_undo(st14.combo_st.filter.history)

        reset_frame_input!(inp14)
        inp14.mouse_x = cr14.x + 10.0f0
        inp14.mouse_y = cr14.y + cr14.h + 4.0f0 + 4.0f0 + 14.0f0
        inp14.mouse_clicked = true
        _render_desktop_test!(list14, ui14, st14)
        @test !st14.combo_st.is_open
        @test st14.combo_sel == Int32(2)
        @test text_buffer_string(st14.combo_st.filter) == ""
        @test st14.combo_st.filter.sel_anchor == Int32(-1)
        @test !Strata.edit_history_can_undo(st14.combo_st.filter.history)
        @test !Strata.edit_history_can_redo(st14.combo_st.filter.history)
        @test st14.combo_st.filter.history.count == Int32(0)
        @test st14.combo_st.filter.history.cursor == Int32(0)
        @test st14.combo_st.filter.history.slab_used == Int32(0)
        @test !text_buffer_handle_input!(st14.combo_st.filter, inp_cz)
        @test text_buffer_string(st14.combo_st.filter) == ""

        # Subsequent typing into combo filter still undoes cleanly
        @test text_buffer_insert_bytes!(st14.combo_st.filter, collect(codeunits("o")), Int32(1))
        @test text_buffer_string(st14.combo_st.filter) == "o"
        @test text_buffer_undo!(st14.combo_st.filter)
        @test text_buffer_string(st14.combo_st.filter) == ""

        # 3) CommandPalette open_command_palette! query reset
        open_command_palette!(st14.pal_st)
        reset_frame_input!(inp14)
        _render_desktop_test!(list14, ui14, st14)
        reset_frame_input!(inp14)
        input_push_text!(inp14, "save")
        _render_desktop_test!(list14, ui14, st14)
        reset_frame_input!(inp14)
        inp14.last_key = KEY_BACKSPACE
        _render_desktop_test!(list14, ui14, st14)
        @test text_buffer_string(st14.pal_st.query) == "sav"
        @test Strata.edit_history_can_undo(st14.pal_st.query.history)

        reset_frame_input!(inp14)
        inp14.last_key = KEY_RETURN
        _render_desktop_test!(list14, ui14, st14)
        @test !st14.pal_st.is_open

        open_command_palette!(st14.pal_st)
        @test text_buffer_string(st14.pal_st.query) == ""
        @test !Strata.edit_history_can_undo(st14.pal_st.query.history)
        @test !Strata.edit_history_can_redo(st14.pal_st.query.history)
        @test st14.pal_st.query.history.count == Int32(0)
        @test st14.pal_st.query.history.cursor == Int32(0)
        @test st14.pal_st.query.history.slab_used == Int32(0)

        reset_frame_input!(inp14)
        _render_desktop_test!(list14, ui14, st14)
        reset_frame_input!(inp14)
        inp14.last_key = KEY_Z; inp14.key_mod = MOD_CTRL
        _render_desktop_test!(list14, ui14, st14)
        @test text_buffer_string(st14.pal_st.query) == ""
        @test !text_buffer_redo!(st14.pal_st.query)

        # New edit in reopened palette still undoes cleanly back to ""
        reset_frame_input!(inp14)
        inp14.key_mod = MOD_NONE
        input_push_text!(inp14, "t")
        _render_desktop_test!(list14, ui14, st14)
        @test text_buffer_string(st14.pal_st.query) == "t"
        reset_frame_input!(inp14)
        inp14.last_key = KEY_Z; inp14.key_mod = MOD_CTRL
        _render_desktop_test!(list14, ui14, st14)
        @test text_buffer_string(st14.pal_st.query) == ""
    end

    @testset "ComboBox keys gated while context menu open (Note 8)" begin
        inp_cb = InputState()
        ui_cb = UIContext(empty_sdf_atlas(), inp_cb)
        list_cb = DrawList(2048)
        vp_cb = Rect(0.0f0, 0.0f0, 600.0f0, 400.0f0)
        cb_st = ComboBoxState()
        cb_opts = ["Alpha", "Beta", "Gamma"]
        cb_sel = Ref(Int32(1))
        cb_id = widget_id("cb_gate")
        tgt_id = widget_id("cb_ctx_tgt")
        cm_id = widget_id("cb_ctx_m")
        function _run_cb_ctx!()
            reset!(list_cb)
            begin_frame!(ui_cb, vp_cb, 0.016f0)
            begin_vstack!(ui_cb; padding = Edges(10.0f0), gap = 10.0f0)
            cb_sel[] = ui_combobox!(ui_cb, cb_id, cb_st, cb_opts, cb_sel[]; width = 180.0f0)
            ui_button!(ui_cb, tgt_id, "T"; min_w = 80.0f0, height = 28.0f0)
            end_container!(ui_cb)
            if begin_context_menu!(ui_cb, cm_id, tgt_id)
                ui_menu_item!(ui_cb, widget_id("cb_ci1"), "One")
                end_context_menu!(ui_cb)
            end
            end_frame!(ui_cb, list_cb)
        end
        _run_cb_ctx!()
        cbr = widget_rect(ui_cb, cb_id)
        tr_cb = widget_rect(ui_cb, tgt_id)
        # Focus combobox, open it and type "Be" to match Beta (index 2)
        inp_cb.mouse_x = cbr.x + 10.0f0; inp_cb.mouse_y = cbr.y + 10.0f0; inp_cb.mouse_clicked = true
        _run_cb_ctx!()
        reset_frame_input!(inp_cb)
        input_push_text!(inp_cb, "Be")
        _run_cb_ctx!()
        reset_frame_input!(inp_cb)
        @test cb_st.is_open && cb_st.match_count == Int32(1) && cb_sel[] == Int32(1)

        # Open context menu; UP/DOWN/RETURN must NOT change combobox selection
        inp_cb.mouse_x = tr_cb.x + 10.0f0; inp_cb.mouse_y = tr_cb.y + 10.0f0; inp_cb.mouse_right_clicked = true
        _run_cb_ctx!()
        reset_frame_input!(inp_cb)
        @test ui_cb.overlays.ctx_menu_emitted
        for k in (KEY_RETURN, KEY_UP, KEY_DOWN)
            inp_cb.last_key = k
            _run_cb_ctx!()
            @test cb_sel[] == Int32(1)
        end

        # Close context menu via Escape, then KEY_RETURN commits match (Beta = 2)
        inp_cb.last_key = KEY_ESCAPE
        _run_cb_ctx!()
        reset_frame_input!(inp_cb)
        @test !ui_cb.overlays.ctx_menu_emitted
        inp_cb.last_key = KEY_RETURN
        _run_cb_ctx!()
        @test cb_sel[] == Int32(2)

        # CR5 Note 1: Right-click OUTSIDE context target (opens NO menu) + KEY_RETURN
        # in the SAME frame still reaches focused combobox
        reset_frame_input!(inp_cb)
        inp_cb.mouse_x = cbr.x + 10.0f0; inp_cb.mouse_y = cbr.y + 10.0f0; inp_cb.mouse_clicked = true
        _run_cb_ctx!()
        reset_frame_input!(inp_cb)
        input_push_text!(inp_cb, "Al")
        _run_cb_ctx!()
        reset_frame_input!(inp_cb)
        @test cb_st.is_open && cb_st.match_count == Int32(1)
        inp_cb.mouse_x = 500.0f0; inp_cb.mouse_y = 350.0f0
        inp_cb.mouse_right_clicked = true
        inp_cb.last_key = KEY_RETURN
        _run_cb_ctx!()
        reset_frame_input!(inp_cb)
        @test !ui_cb.overlays.ctx_menu_emitted
        @test cb_sel[] == Int32(1)
    end

    if @isdefined(assert_zero_dynamic_dispatch)
        @testset "Zero dynamic dispatch (code_typed)" begin
            assert_zero_dynamic_dispatch(begin_grid!, (UIContext, Int))
            assert_zero_dynamic_dispatch(begin_form!, (UIContext,))
            assert_zero_dynamic_dispatch(begin_form_row!, (UIContext, String))
            assert_zero_dynamic_dispatch(pop_style!, (UIContext,))
            assert_zero_dynamic_dispatch(begin_tree_node!, (UIContext, WidgetID, String))
            assert_zero_dynamic_dispatch(end_tree_node!, (UIContext,))
            assert_zero_dynamic_dispatch(ui_tree_leaf!, (UIContext, WidgetID, String))
            assert_zero_dynamic_dispatch(ui_combobox!, (UIContext, WidgetID, ComboBoxState, Vector{String}, Int32))
            assert_zero_dynamic_dispatch(hsv_to_rgba, (Float32, Float32, Float32, UInt8))
            assert_zero_dynamic_dispatch(rgba_to_hsv, (ColorRGBA,))
            assert_zero_dynamic_dispatch(ui_color_picker!, (UIContext, WidgetID, ColorPickerState))
            assert_zero_dynamic_dispatch(ui_command_palette!, (UIContext, WidgetID, CommandPaletteState, Vector{CommandItem}))
            assert_zero_dynamic_dispatch(open_command_palette!, (CommandPaletteState,))
        end
    end
end

module ResponsiveDashboardTest
using Strata
include(joinpath(@__DIR__, "..", "examples", "responsive", "dashboard.jl"))
end

@testset "Cooling loop dashboard reflows without losing channel state" begin
    app = ResponsiveDashboardTest.RelayDashboard()
    ui = UIContext(empty_sdf_atlas(), InputState())
    list = DrawList(32768)
    metrics = AppMetrics()
    function dashboard_frame!(ui, list, app, metrics, width)
        ResponsiveDashboardTest.step_relay!(app, ui.input, 0.016f0, width, 900f0)
        ResponsiveDashboardTest.build_relay!(list, app, ui, width, 900f0, metrics)
    end
    for (width, cols) in ((900f0, 1), (1440f0, 2), (1920f0, 3), (2560f0, 4), (900f0, 1))
        dashboard_frame!(ui, list, app, metrics, width)
        first = widget_rect(ui, widget_id(1))
        @test first.w >= 432f0
        @test widget_rect(ui, widget_id(cols)).y == first.y
        @test widget_rect(ui, widget_id(cols + 1)).y > first.y
        @test (@allocated dashboard_frame!(ui, list, app, metrics, width)) == 0
    end
    btn = widget_rect(ui, widget_id(2, widget_id("inspect")))
    ui.input.mouse_x = btn.x + btn.w / 2f0
    ui.input.mouse_y = btn.y + btn.h / 2f0
    ui.input.mouse_clicked = true
    dashboard_frame!(ui, list, app, metrics, 900f0)
    @test app.show_details && app.selected == 2
    ui.input.mouse_clicked = false
    dashboard_frame!(ui, list, app, metrics, 1920f0)
    @test app.selected == 2
    @test widget_rect(ui, widget_id("reset")).x > widget_rect(ui, widget_id(3)).x
    selector = widget_rect(ui, widget_id("density"))
    ui.input.mouse_x = selector.x + 10f0
    ui.input.mouse_y = selector.y + 10f0
    ui.input.mouse_clicked = true
    dashboard_frame!(ui, list, app, metrics, 1920f0)
    ui.input.mouse_y = selector.y + selector.h + 8f0 + 3.5f0 * 30f0
    dashboard_frame!(ui, list, app, metrics, 1920f0)
    ui.input.mouse_clicked = false
    dashboard_frame!(ui, list, app, metrics, 1920f0)
    @test ui.tokens.density == DENSITY_TOUCH
    @test widget_rect(ui, widget_id("pause")).h == 48f0
    @test app.selected == 2
    for d in (DENSITY_COMPACT, DENSITY_STANDARD, DENSITY_COMFORTABLE, DENSITY_TOUCH)
        app.density = d
        dashboard_frame!(ui, list, app, metrics, 1440f0)
        @test (@allocated dashboard_frame!(ui, list, app, metrics, 1440f0)) == 0
    end
end
