function _test_canvas_frame(u::UIContext, l::DrawList, v::Rect, cid::WidgetID, tid::WidgetID, open_modal::Bool)::Tuple{Rect, Bool}
    reset!(l)
    begin_frame!(u, v, 0.016f0)
    begin_vstack!(u; padding = Edges(10.0f0), gap = 8.0f0)
    ui_button!(u, tid, "Hover Me")
    ui_tooltip!(u, tid, "Canvas must stay below tooltip"; delay_s = 0.0f0)
    ui_canvas!(u, cid; width = 300.0f0, height = 200.0f0)
    end_container!(u)
    if open_modal
        begin_modal!(u, widget_id("c_modal"), "Modal"; width = 220.0f0, height = 120.0f0)
        ui_label!(u, "Blocking")
        end_modal!(u)
    end
    end_base!(u, l)
    cr, can_int = begin_canvas!(u, l, cid)
    draw!(l, Rect(cr.x - 20.0f0, cr.y - 20.0f0, cr.w + 40.0f0, cr.h + 40.0f0), Fill(rgba(200, 60, 60)))
    end_canvas!(u, l)
    end_overlays!(u, l)
    return (cr, can_int)
end

function _test_canvas_render_only(u::UIContext, l::DrawList, v::Rect, cid::WidgetID, tid::WidgetID)::Nothing
    _test_canvas_frame(u, l, v, cid, tid, false)
    return nothing
end

@testset "M5-S2: First-Class ui_canvas! & 2-Stage Flush Z-Order" begin
    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(1024)
    vp = Rect(0.0f0, 0.0f0, 640.0f0, 480.0f0)
    cid = widget_id("test_canvas")
    tid = widget_id("test_target")

    # Hovering button opens Z_POPUP tooltip after canvas draws -> tooltip commands appear AFTER canvas commands
    _test_canvas_frame(ui, list, vp, cid, tid, false)
    br = widget_rect(ui, tid)
    input.mouse_x = br.x + 10.0f0
    input.mouse_y = br.y + 10.0f0
    cr, can_int = _test_canvas_frame(ui, list, vp, cid, tid, false)
    @test cr.w >= 300.0f0 && cr.h >= 200.0f0
    @test can_int

    canvas_idx = findfirst(i -> list.commands[i].kind == Strata.CMD_FILL_RECT && list.commands[i].color == rgba(200, 60, 60), 1:Int(list.count))
    @test canvas_idx !== nothing
    @test list.commands[canvas_idx - 1].kind == Strata.CMD_SET_CLIP
    @test list.commands[canvas_idx + 1].kind == Strata.CMD_RESET_CLIP
    # Tooltip rect & text are emitted in end_overlays! strictly AFTER the canvas block
    @test Int(list.count) > canvas_idx + 1

    # Modal active blocks canvas interaction (`can_int == false`) on steady-state modal frame
    _test_canvas_frame(ui, list, vp, cid, tid, true)
    _, can_int_modal = _test_canvas_frame(ui, list, vp, cid, tid, true)
    @test !can_int_modal

    # Steady-state 0 B/frame
    _test_canvas_render_only(ui, list, vp, cid, tid)
    _test_canvas_render_only(ui, list, vp, cid, tid)
    @test (@allocated _test_canvas_render_only(ui, list, vp, cid, tid)) == 0

    assert_zero_dynamic_dispatch(ui_canvas!, (UIContext, WidgetID))
    assert_zero_dynamic_dispatch(end_base!, (UIContext, DrawList))
    assert_zero_dynamic_dispatch(begin_canvas!, (UIContext, DrawList, WidgetID))
    assert_zero_dynamic_dispatch(end_canvas!, (UIContext, DrawList))
    assert_zero_dynamic_dispatch(end_overlays!, (UIContext, DrawList))
end
