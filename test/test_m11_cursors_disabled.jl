using Test
using Strata

@testset "M11-S1: OS Cursors, Scoped Disabled State & ui_needs_redraw" begin
    atlas = empty_sdf_atlas()
    inp = InputState()
    ui = UIContext(atlas, inp)
    list = DrawList(4096)
    tb = TextBuffer("abc")
    chk = Ref(false)
    clicks = Ref(0)

    function render_s1!(u::UIContext, l::DrawList, disable_sub::Bool)
        reset!(l)
        begin_frame!(u, Rect(0.0f0, 0.0f0, 640.0f0, 480.0f0), 0.016f0)
        begin_split!(u, widget_id("s1_split"); vertical = false, default_ratio = 0.5f0)
        begin_vstack!(u; gap = 8.0f0, padding = Edges(8.0f0))
        if ui_button!(u, widget_id("s1_btn"), "Active Btn"; height = 34.0f0)
            clicks[] += 1
        end
        ui_text_input!(u, widget_id("s1_ti"), tb; height = 34.0f0)
        begin_disabled!(u, disable_sub)
        if ui_button!(u, widget_id("s1_dis_btn"), "Disabled Btn"; height = 34.0f0)
            clicks[] += 100
        end
        begin_disabled!(u, false)
        chk[] = ui_checkbox!(u, widget_id("s1_dis_chk"), "Nested Disabled", chk[])
        end_disabled!(u)
        inner_dis = ui_is_disabled(u)
        end_disabled!(u)
        outer_dis = ui_is_disabled(u)
        end_container!(u)
        split_second!(u)
        end_split!(u)
        end_frame!(u, l)
        return (inner_dis, outer_dis)
    end

    # Warmup layout rects
    in_d, out_d = render_s1!(ui, list, true)
    @test in_d == true
    @test out_d == false
    @test ui_cursor(ui) == CURSOR_ARROW
    @test !ui_needs_redraw(ui)

    # 1. Hover active button -> CURSOR_HAND
    br = widget_rect(ui, widget_id("s1_btn"))
    inp.mouse_x = br.x + br.w * 0.5f0
    inp.mouse_y = br.y + br.h * 0.5f0
    render_s1!(ui, list, true)
    @test ui_cursor(ui) == CURSOR_HAND

    # 2. Hover text input -> CURSOR_IBEAM
    tr = widget_rect(ui, widget_id("s1_ti"))
    inp.mouse_x = tr.x + tr.w * 0.5f0
    inp.mouse_y = tr.y + tr.h * 0.5f0
    render_s1!(ui, list, true)
    @test ui_cursor(ui) == CURSOR_IBEAM

    # 3. Hover split divider -> CURSOR_HRESIZE
    sr = widget_rect(ui, widget_id("s1_split"))
    inp.mouse_x = sr.x + sr.w * 0.5f0
    inp.mouse_y = sr.y + sr.h * 0.5f0
    render_s1!(ui, list, true)
    @test ui_cursor(ui) == CURSOR_HRESIZE

    # 4. Click disabled button & checkbox -> ignored, cursor stays CURSOR_ARROW, focus skips disabled
    dbr = widget_rect(ui, widget_id("s1_dis_btn"))
    inp.mouse_x = dbr.x + dbr.w * 0.5f0
    inp.mouse_y = dbr.y + dbr.h * 0.5f0
    inp.mouse_clicked = true
    render_s1!(ui, list, true)
    @test clicks[] == 0
    @test ui_cursor(ui) == CURSOR_ARROW
    @test ui.focus.focused_id == WIDGET_ID_NONE

    dcr = widget_rect(ui, widget_id("s1_dis_chk"))
    inp.mouse_x = dcr.x + dcr.w * 0.5f0
    inp.mouse_y = dcr.y + dcr.h * 0.5f0
    render_s1!(ui, list, true)
    @test chk[] == false
    inp.mouse_clicked = false

    # 5. Zero allocations in steady state & DrawCommand size invariant
    inp.mouse_x = -10.0f0; inp.mouse_y = -10.0f0
    render_s1!(ui, list, true)
    @test (@allocated render_s1!(ui, list, true)) == 0
    @test sizeof(DrawCommand) == 36

    # 6. Scoped disabled visually dims SpinBox, ProgressBar, IconButton, and Segmented (D-06)
    function _alpha_sum_disabled_widgets(dis::Bool)
        u = UIContext(empty_sdf_atlas(), InputState())
        l = DrawList(1024)
        sb = SpinBoxState(12.0)
        begin_frame!(u, Rect(0.0f0, 0.0f0, 500.0f0, 300.0f0), 0.016f0)
        begin_vstack!(u; gap = 6.0f0)
        begin_disabled!(u, dis)
        ui_spinbox!(u, widget_id("dis_sb"), sb, 12.0, 0.0, 100.0)
        ui_progress!(u, 0.5f0)
        ui_icon_button!(u, widget_id("dis_ib"), ICON_PLAY, "Play")
        ui_segmented!(u, widget_id("dis_seg"), ["A", "B"], Int32(1))
        end_disabled!(u)
        end_container!(u)
        end_frame!(u, l)
        return sum(Int(color_a(c.color)) for c in l.commands[1:l.count])
    end
    @test _alpha_sum_disabled_widgets(true) < _alpha_sum_disabled_widgets(false)

    # 7. Light theme buttons pick bright contrasting text on saturated blue accent (D-04)
    u_lt = UIContext(empty_sdf_atlas(), InputState(); theme = light_theme())
    l_lt = DrawList(256)
    begin_frame!(u_lt, Rect(0.0f0, 0.0f0, 300.0f0, 100.0f0), 0.016f0)
    ui_button!(u_lt, widget_id("lt_btn"), "Primary")
    end_frame!(u_lt, l_lt)
    btn_node = u_lt.layout.nodes[u_lt.layout.count]
    @test color_r(btn_node.color_text) > UInt8(200)

    # 8. _sdl_sys_cursor_id maps all 8 CursorKind enum values to distinct SDL2 system cursor IDs
    @testset "_sdl_sys_cursor_id exact SDL2 system cursor mapping" begin
        expected_ids = (
            (CURSOR_ARROW,     Cint(0)),
            (CURSOR_IBEAM,     Cint(1)),
            (CURSOR_CROSSHAIR, Cint(3)),
            (CURSOR_NWSE,      Cint(5)),
            (CURSOR_NESW,      Cint(6)),
            (CURSOR_HRESIZE,   Cint(7)),
            (CURSOR_VRESIZE,   Cint(8)),
            (CURSOR_HAND,      Cint(11)),
        )
        for (kind, cid) in expected_ids
            @test Strata._sdl_sys_cursor_id(kind) === cid
        end
        @test length(unique(Cint[Strata._sdl_sys_cursor_id(k) for (k, _) in expected_ids])) == 8
    end
end

function _action_frame!(ui, list, selected, invalid, disabled, loading)
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, 320f0, 140f0), 0.016f0)
    begin_vstack!(ui)
    a = ui_button!(ui, widget_id("apply"), "Apply"; selected, invalid, disabled, loading)
    b = ui_icon_button!(ui, widget_id("save"), ICON_SAVE; selected, invalid, disabled, loading)
    end_container!(ui)
    end_frame!(ui, list)
    return a, b
end

@testset "Shared button states" begin
    for (i, id) in enumerate((widget_id("apply"), widget_id("save")))
        inp = InputState()
        ui = UIContext(empty_sdf_atlas(), inp)
        list = DrawList(512)
        frame(args...) = _action_frame!(ui, list, args...)
        node() = ui.layout.nodes[i + 2]
        frame(false, false, false, false)
        rest = node().color_bg
        frame(true, false, false, false)
        @test node().color_bg != rest && node().color_border == ui.theme.accent
        ui.focus.focused_id = id
        inp.last_key = KEY_SPACE
        @test frame(true, true, false, false)[i]
        @test node().tb_idx == Int32(ICON_WARNING)
        @test node().color_border == ui.theme.danger
        @test node().flags & Strata.NODE_FLAG_PRESSED != 0
        @test node().flags & Strata.NODE_FLAG_FOCUSED != 0
        @test !frame(false, true, false, true)[i]
        @test node().tb_idx == Int32(ICON_MORE)
        @test ui.focus.focus_count == 0 && Strata._node_disabled(node())
        inp.last_key = 0
        r = widget_rect(ui, id)
        inp.mouse_x, inp.mouse_y = r.x + 10f0, r.y + 10f0
        inp.mouse_clicked = inp.mouse_down = true
        @test !frame(false, false, true, false)[i]
        @test node().flags == 0 && Strata._node_disabled(node())
        @test frame(false, false, false, false)[i]
        @test node().flags & Strata.NODE_FLAG_HOVERED != 0
        @test ui.focus.focus_count == 2
        @test (@allocated _action_frame!(ui, list, true, true, false, true)) == 0
    end
end
