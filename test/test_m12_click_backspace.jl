using Test
using Strata

# Regression: a plain click leaves sel_anchor == cursor (empty selection); Backspace must not leave a stale anchor.
@testset "M12: click then Backspace/typing leaves no stale selection (TextInput)" begin
    atlas = empty_sdf_atlas(); inp = InputState(); ui = UIContext(atlas, inp); list = DrawList(1024)
    tb = TextBuffer("hello world"); id = widget_id("m12_click_bksp")
    function step!()
        reset!(list); begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 120.0f0), 0.016f0)
        ui_text_input!(ui, id, tb; width = 300.0f0, height = 36.0f0); end_frame!(ui, list)
    end
    reset_frame_input!(inp); step!(); step!()
    r = widget_rect(ui, id)
    # click after "hello" (12 px/char, 10 px padding in the empty atlas), then release
    reset_frame_input!(inp); inp.mouse_x = r.x + 10.0f0 + 60.0f0; inp.mouse_y = r.y + r.h * 0.5f0
    inp.mouse_clicked = true; inp.mouse_down = true; step!()
    reset_frame_input!(inp); inp.mouse_down = false; step!()
    @test tb.cursor == Int32(5)
    reset_frame_input!(inp); inp.last_key = KEY_BACKSPACE; step!()
    @test text_buffer_string(tb) == "hell world"
    @test !text_buffer_has_selection(tb)
    @test tb.sel_anchor <= tb.len
    reset_frame_input!(inp); input_push_text!(inp, "X"); step!()
    @test text_buffer_string(tb) == "hellX world"
    # click at the end, Backspace, type: typed text must not be swallowed and the cursor must stay <= len
    tb2 = TextBuffer("abc"); tb2.cursor = Int32(3)
    inp2 = InputState(); inp2.last_key = KEY_LEFT; inp2.key_mod = MOD_SHIFT; text_buffer_handle_input!(tb2, inp2)
    inp2 = InputState(); inp2.last_key = KEY_RIGHT; inp2.key_mod = MOD_SHIFT; text_buffer_handle_input!(tb2, inp2)   # anchor == cursor == 3
    @test text_buffer_backspace!(tb2)
    @test text_buffer_string(tb2) == "ab" && tb2.cursor == Int32(2) && !text_buffer_has_selection(tb2)
    inp3 = InputState(); input_push_text!(inp3, "x"); text_buffer_handle_input!(tb2, inp3)
    @test text_buffer_string(tb2) == "abx" && tb2.cursor == tb2.len
end
