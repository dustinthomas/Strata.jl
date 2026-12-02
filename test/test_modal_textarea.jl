@testset "M2-S4: Z_MODAL & LogBuffer TextArea" begin
    # LogBuffer ring-buffer semantics
    lb = LogBuffer(8)
    @test log_line_count(lb) == 0
    for i in 1:12
        push_log_line!(lb, "line $i")
    end
    @test log_line_count(lb) == 8
    @test log_get_line(lb, 1) == "line 5"
    @test log_get_line(lb, 8) == "line 12"
    @test log_get_line(lb, 0) == ""
    @test log_get_line(lb, 9) == ""
    clear_log!(lb)
    @test log_line_count(lb) == 0

    # Virtualized ui_text_area!
    big_lb = LogBuffer(256)
    for i in 1:200
        push_log_line!(big_lb, "log entry $i")
    end
    input = InputState()
    atlas = empty_sdf_atlas()
    ui = UIContext(atlas, input)
    list = DrawList(2048)
    vp = Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0)
    ta_id = widget_id("log_area")

    function run_text_area(u, l, tid, logb, v)
        reset!(l)
        begin_frame!(u, v, 0.016f0)
        begin_vstack!(u; padding = Edges(10.0f0))
        ui_text_area!(u, tid, logb; width = 500.0f0, height = 180.0f0)
        end_container!(u)
        end_frame!(u, l)
    end
    run_text_area(ui, list, ta_id, big_lb, vp)
    run_text_area(ui, list, ta_id, big_lb, vp)
    @test ui.layout.count < Int32(40) # Virtualized: ~10-15 visible lines, not 200!
    @test (@allocated run_text_area(ui, list, ta_id, big_lb, vp)) == 0

    # Z_MODAL blocks background hits & keys, allows modal children, closes on outside click or Escape
    bg_btn_id = widget_id("bg_btn")
    modal_id = widget_id("confirm_modal")
    modal_btn_id = widget_id("modal_ok")

    function run_modal_frame(u, l, show_m, v)
        reset!(l)
        begin_frame!(u, v, 0.016f0)
        begin_vstack!(u; padding = Edges(20.0f0))
        bg_clicked = ui_button!(u, bg_btn_id, "Background"; min_w = 140.0f0, height = 40.0f0)
        end_container!(u)
        m_clicked = false
        m_close = false
        if show_m
            m_close = begin_modal!(u, modal_id, "Confirm"; width = 360.0f0, height = 200.0f0)
            ui_label!(u, "Proceed with action?")
            m_clicked = ui_button!(u, modal_btn_id, "OK"; min_w = 100.0f0, height = 36.0f0)
            end_modal!(u)
        end
        end_frame!(u, l)
        return (bg_clicked, m_clicked, m_close)
    end

    # Frame 1 & 2 with modal open establish hit rects and modal_active = true
    run_modal_frame(ui, list, true, vp)
    run_modal_frame(ui, list, true, vp)
    bg_r = widget_rect(ui, bg_btn_id)
    mod_r = widget_rect(ui, modal_id)
    ok_r = widget_rect(ui, modal_btn_id)
    @test mod_r.x > 0.0f0 && mod_r.y > 0.0f0
    @test ok_r.w >= 100.0f0

    # Clicking background button while modal is active MUST be blocked
    reset_frame_input!(input)
    input.mouse_x = bg_r.x + bg_r.w * 0.5f0
    input.mouse_y = bg_r.y + bg_r.h * 0.5f0
    input.mouse_clicked = true
    bg_c, m_c, m_cl = run_modal_frame(ui, list, true, vp)
    @test !bg_c
    @test !m_c
    @test m_cl # clicked outside modal card -> requests close

    # Clicking OK button inside modal MUST work
    reset_frame_input!(input)
    input.mouse_x = ok_r.x + ok_r.w * 0.5f0
    input.mouse_y = ok_r.y + ok_r.h * 0.5f0
    input.mouse_clicked = true
    bg_c, m_c, m_cl = run_modal_frame(ui, list, true, vp)
    @test !bg_c
    @test m_c
    @test !m_cl

    # Escape inside modal requests close & clears quit
    reset_frame_input!(input)
    input.last_key = KEY_ESCAPE
    input.quit = true
    _, _, m_cl = run_modal_frame(ui, list, true, vp)
    @test m_cl
    @test !input.quit

    # Zero steady-state allocations with modal active
    reset_frame_input!(input)
    run_modal_frame(ui, list, true, vp)
    @test (@allocated run_modal_frame(ui, list, true, vp)) == 0

    # Background keyboard activation & Tab focus ring are blocked while modal is active
    request_focus!(ui, bg_btn_id)
    reset_frame_input!(input)
    run_modal_frame(ui, list, true, vp)
    reset_frame_input!(input)
    input.last_key = KEY_RETURN
    bg_c, _, _ = run_modal_frame(ui, list, true, vp)
    @test !bg_c
    reset_frame_input!(input)
    input.last_key = KEY_TAB
    run_modal_frame(ui, list, true, vp)
    @test is_focused(ui, modal_btn_id)

    # Zero dynamic dispatch audit
    assert_zero_dynamic_dispatch(begin_modal!, (UIContext, WidgetID, String))
    assert_zero_dynamic_dispatch(end_modal!, (UIContext,))
    assert_zero_dynamic_dispatch(ui_text_area!, (UIContext, WidgetID, LogBuffer))
    assert_zero_dynamic_dispatch(push_log_line!, (LogBuffer, String))
    assert_zero_dynamic_dispatch(log_get_line, (LogBuffer, Int))
    assert_zero_dynamic_dispatch(overlay_push_modal_capture!, (OverlayQueue, WidgetID, Rect))
end
