using Test
using Strata

@testset "M12-S1: Pro Text Editing & In-Editor Ctrl+F/H Find/Replace" begin
    @testset "KEY_H and InputState.mouse_triple_clicked" begin
        @test KEY_H == Int32(104)
        inp = InputState()
        @test inp.mouse_triple_clicked == false
        ev = zeros(UInt8, 56)
        ev[1:4] .= reinterpret(UInt8, [UInt32(0x401)]) # SDL_MOUSEBUTTONDOWN
        ev[17] = UInt8(1) # left button
        ev[19] = UInt8(3) # triple click
        decode_sdl_event!(ev, inp)
        @test inp.mouse_clicked
        @test inp.mouse_double_clicked
        @test inp.mouse_triple_clicked
        reset_frame_input!(inp)
        @test inp.mouse_triple_clicked == false
    end

    @testset "TextBuffer Word Navigation & Word Deletion" begin
        tb = TextBuffer("alpha beta_12 gamma")
        inp = InputState()
        tb.cursor = Int32(0)

        # Ctrl+Right jumps to end of first word
        inp.last_key = KEY_RIGHT
        inp.key_mod = MOD_CTRL
        text_buffer_handle_input!(tb, inp)
        @test tb.cursor == Int32(5)

        # Ctrl+Right again jumps past space + "beta_12"
        text_buffer_handle_input!(tb, inp)
        @test tb.cursor == Int32(13)

        # Shift+Ctrl+Left selects "beta_12"
        inp.last_key = KEY_LEFT
        inp.key_mod = MOD_CTRL | MOD_SHIFT
        text_buffer_handle_input!(tb, inp)
        @test text_buffer_has_selection(tb)
        s0, s1 = text_buffer_selection_range(tb)
        @test text_buffer_string(tb)[(s0 + 1):s1] == "beta_12"

        # Ctrl+Backspace deletes word before cursor
        tb2 = TextBuffer("hello world")
        tb2.cursor = Int32(11)
        inp.last_key = KEY_BACKSPACE
        inp.key_mod = MOD_CTRL
        @test text_buffer_handle_input!(tb2, inp)
        @test text_buffer_string(tb2) == "hello "
        @test text_buffer_undo!(tb2)
        @test text_buffer_string(tb2) == "hello world"

        # Ctrl+Delete deletes word after cursor
        tb2.cursor = Int32(0)
        inp.last_key = KEY_DELETE
        inp.key_mod = MOD_CTRL
        @test text_buffer_handle_input!(tb2, inp)
        @test text_buffer_string(tb2) == " world"
        @test text_buffer_undo!(tb2)
        @test text_buffer_string(tb2) == "hello world"
    end

    @testset "ui_text_input! Double/Triple-Click, Drag Select & Right-Click Menu" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(1024)
        tb = TextBuffer("one two three")
        id = widget_id("m12_ti")

        # Frame 1: resolve layout rect
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 120.0f0), 0.016f0)
        ui_text_input!(ui, id, tb; width = 300.0f0, height = 36.0f0)
        end_frame!(ui, list)

        r = widget_rect(ui, id)
        @test r.w > 0.0f0

        # Double-click on "two" (12 px/char at font_md=19 in empty atlas: "one " = 48px, "two" = 48..84px)
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = r.x + 10.0f0 + 60.0f0
        inp.mouse_y = r.y + r.h * 0.5f0
        inp.mouse_clicked = true
        inp.mouse_down = true
        inp.mouse_double_clicked = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 120.0f0), 0.016f0)
        ui_text_input!(ui, id, tb; width = 300.0f0, height = 36.0f0)
        end_frame!(ui, list)
        @test text_buffer_has_selection(tb)
        s0, s1 = text_buffer_selection_range(tb)
        @test text_buffer_string(tb)[(s0 + 1):s1] == "two"

        # Triple-click selects all
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = r.x + 20.0f0
        inp.mouse_y = r.y + r.h * 0.5f0
        inp.mouse_clicked = true
        inp.mouse_down = true
        inp.mouse_triple_clicked = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 120.0f0), 0.016f0)
        ui_text_input!(ui, id, tb; width = 300.0f0, height = 36.0f0)
        end_frame!(ui, list)
        s0, s1 = text_buffer_selection_range(tb)
        @test s0 == Int32(0) && s1 == tb.len

        # Drag selection
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = r.x + 10.0f0
        inp.mouse_y = r.y + r.h * 0.5f0
        inp.mouse_clicked = true
        inp.mouse_down = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 120.0f0), 0.016f0)
        ui_text_input!(ui, id, tb; width = 300.0f0, height = 36.0f0)
        end_frame!(ui, list)
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = r.x + 10.0f0 + 48.0f0
        inp.mouse_y = r.y + r.h * 0.5f0
        inp.mouse_down = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 120.0f0), 0.016f0)
        ui_text_input!(ui, id, tb; width = 300.0f0, height = 36.0f0)
        end_frame!(ui, list)
        @test text_buffer_has_selection(tb)

        # Right-click opens context menu overlay
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_down = false
        inp.mouse_x = r.x + 25.0f0
        inp.mouse_y = r.y + r.h * 0.5f0
        inp.mouse_right_clicked = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 120.0f0), 0.016f0)
        ui_text_input!(ui, id, tb; width = 300.0f0, height = 36.0f0)
        end_frame!(ui, list)
        @test ui.overlays.count > Int32(0)

        # Disabled scope suppresses interaction
        tb_dis = TextBuffer("locked")
        reset!(list)
        reset_frame_input!(inp)
        inp.last_key = KEY_BACKSPACE
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 120.0f0), 0.016f0)
        begin_disabled!(ui, true)
        @test !ui_text_input!(ui, widget_id("m12_ti_dis"), tb_dis; width = 300.0f0, height = 36.0f0)
        end_disabled!(ui)
        end_frame!(ui, list)
        @test text_buffer_string(tb_dis) == "locked"
    end

    @testset "CodeBuffer Word Ops, Replace Next/All & Ctrl+F/H Overlay" begin
        cb = CodeBuffer("foo bar foo\nbaz Foo")
        inp = InputState()
        cb.cursor = Int32(0)

        # Word nav & word delete in CodeBuffer
        inp.last_key = KEY_RIGHT
        inp.key_mod = MOD_CTRL
        code_buffer_handle_input!(cb, inp, true)
        @test cb.cursor == Int32(3)
        inp.last_key = KEY_LEFT
        code_buffer_handle_input!(cb, inp, true)
        @test cb.cursor == Int32(0)
        inp.last_key = KEY_DELETE
        @test code_buffer_handle_input!(cb, inp, true)
        @test code_buffer_undo!(cb)
        cb.cursor = Int32(3)
        inp.last_key = KEY_BACKSPACE
        @test code_buffer_handle_input!(cb, inp, true)
        @test code_buffer_undo!(cb)
        reset_frame_input!(inp)

        # Replace next (case-sensitive) + single Ctrl+Z / Ctrl+Y
        cb.cursor = Int32(0)
        @test code_buffer_replace_next!(cb, "foo", "qux"; case_sensitive = true)
        @test code_buffer_string(cb) == "qux bar foo\nbaz Foo"
        @test code_buffer_undo!(cb)
        @test code_buffer_string(cb) == "foo bar foo\nbaz Foo"
        @test code_buffer_redo!(cb)
        @test code_buffer_string(cb) == "qux bar foo\nbaz Foo"

        # Single Replace with empty replacement + single Ctrl+Z / Ctrl+Y
        @test code_buffer_replace_next!(cb, "foo", ""; case_sensitive = true)
        @test code_buffer_string(cb) == "qux bar \nbaz Foo"
        @test code_buffer_undo!(cb)
        @test code_buffer_string(cb) == "qux bar foo\nbaz Foo"
        @test code_buffer_redo!(cb)
        @test code_buffer_string(cb) == "qux bar \nbaz Foo"
        @test code_buffer_undo!(cb)

        # Replace all (case-insensitive) + single Ctrl+Z / Ctrl+Y
        nrep = code_buffer_replace_all!(cb, "foo", "Z"; case_sensitive = false)
        @test nrep == 2
        @test code_buffer_string(cb) == "qux bar Z\nbaz Z"
        @test code_buffer_undo!(cb)
        @test code_buffer_string(cb) == "qux bar foo\nbaz Foo"
        @test code_buffer_redo!(cb)
        @test code_buffer_string(cb) == "qux bar Z\nbaz Z"

        # Replace All on 200 matches (> EditHistory op_cap=256/2): 1 Ctrl+Z restores exact text, 1 Ctrl+Y redoes it
        lines_200 = ["row_$(i) foo_tok val=$(i)" for i in 1:200]
        orig_200 = join(lines_200, "\n")
        repl_200 = replace(orig_200, "foo_tok" => "BAR_TOKEN")
        cb200 = CodeBuffer(orig_200)
        cb200.cursor = Int32(7)
        @test code_buffer_replace_all!(cb200, "foo_tok", "BAR_TOKEN") == 200
        @test code_buffer_string(cb200) == repl_200
        @test code_buffer_undo!(cb200)
        @test code_buffer_string(cb200) == orig_200
        @test cb200.cursor == Int32(7)
        @test code_buffer_redo!(cb200)
        @test code_buffer_string(cb200) == repl_200
        # Empty replacement on 200 matches
        @test code_buffer_undo!(cb200)
        @test code_buffer_replace_all!(cb200, "foo_tok", "") == 200
        @test code_buffer_string(cb200) == replace(orig_200, "foo_tok" => "")
        @test code_buffer_undo!(cb200)
        @test code_buffer_string(cb200) == orig_200
        @test code_buffer_redo!(cb200)
        @test code_buffer_string(cb200) == replace(orig_200, "foo_tok" => "")

        # Ctrl+F / Ctrl+H overlay in ui_code_editor!
        atlas = empty_sdf_atlas()
        ui = UIContext(atlas, inp)
        list = DrawList(2048)
        id = widget_id("m12_ce")
        cb2 = CodeBuffer("let x = 1\nlet y = 2")

        # Focus editor
        reset_frame_input!(inp)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 500.0f0, 300.0f0), 0.016f0)
        ui_code_editor!(ui, id, cb2; width = 480.0f0, height = 260.0f0)
        end_frame!(ui, list)
        request_focus!(ui, id)

        # Press Ctrl+F and verify find_in immediately receives focus on next frame
        reset!(list)
        reset_frame_input!(inp)
        inp.last_key = KEY_F
        inp.key_mod = MOD_CTRL
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 500.0f0, 300.0f0), 0.016f0)
        ui_code_editor!(ui, id, cb2; width = 480.0f0, height = 260.0f0)
        end_frame!(ui, list)
        @test cb2.find_open == true
        @test cb2.replace_open == false

        reset!(list)
        reset_frame_input!(inp)
        inp.key_mod = UInt16(0)
        inp.text_buf[1] = UInt8('l')
        inp.text_buf[2] = UInt8('e')
        inp.text_buf[3] = UInt8('t')
        inp.text_len = Int32(3)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 500.0f0, 300.0f0), 0.016f0)
        ui_code_editor!(ui, id, cb2; width = 480.0f0, height = 260.0f0)
        end_frame!(ui, list)
        @test text_buffer_string(cb2.find_buf) == "let"

        # Press Ctrl+H
        reset!(list)
        reset_frame_input!(inp)
        inp.last_key = KEY_H
        inp.key_mod = MOD_CTRL
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 500.0f0, 300.0f0), 0.016f0)
        ui_code_editor!(ui, id, cb2; width = 480.0f0, height = 260.0f0)
        end_frame!(ui, list)
        @test cb2.find_open == true
        @test cb2.replace_open == true
        inp.key_mod = UInt16(0)

        # Right-click context menu on code editor
        ce_r = widget_rect(ui, id)
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = ce_r.x + 80.0f0
        inp.mouse_y = ce_r.y + 30.0f0
        inp.mouse_right_clicked = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 500.0f0, 300.0f0), 0.016f0)
        ui_code_editor!(ui, id, cb2; width = 480.0f0, height = 260.0f0)
        end_frame!(ui, list)
        @test ui.overlays.count > Int32(0)

        # Escape closes overlay without quitting
        reset!(list)
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 500.0f0, 300.0f0), 0.016f0)
        ui_code_editor!(ui, id, cb2; width = 480.0f0, height = 260.0f0)
        end_frame!(ui, list)
        @test cb2.find_open == false
        @test cb2.replace_open == false
        @test inp.quit == false

        # Escape + close_requested in same frame still quits
        cb2.find_open = true
        reset!(list)
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.close_requested = true
        inp.quit = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 500.0f0, 300.0f0), 0.016f0)
        ui_code_editor!(ui, id, cb2; width = 480.0f0, height = 260.0f0)
        end_frame!(ui, list)
        @test cb2.find_open == false
        @test inp.quit == true
        inp.quit = false

        # Right-click inside push_id! with find bar open hits scoped ce_body
        cb2.find_open = true
        reset!(list)
        reset_frame_input!(inp)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 500.0f0, 300.0f0), 0.016f0)
        push_id!(ui, Int32(42))
        ui_code_editor!(ui, id, cb2; width = 480.0f0, height = 260.0f0)
        pop_id!(ui)
        end_frame!(ui, list)
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = 120.0f0
        inp.mouse_y = 90.0f0
        inp.mouse_right_clicked = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 500.0f0, 300.0f0), 0.016f0)
        push_id!(ui, Int32(42))
        ui_code_editor!(ui, id, cb2; width = 480.0f0, height = 260.0f0)
        pop_id!(ui)
        end_frame!(ui, list)
        @test ui.overlays.count > Int32(0)
        cb2.find_open = false

        # Steady-state 0 B/frame allocation check (with find bar open too!)
        cb2.find_open = true
        cb2.replace_open = true
        function _step_code!(u, l, cid, cbuf)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 500.0f0, 300.0f0), 0.016f0)
            ui_code_editor!(u, cid, cbuf; width = 480.0f0, height = 260.0f0)
            end_frame!(u, l)
            return nothing
        end
        reset_frame_input!(inp)
        _step_code!(ui, list, id, cb2)
        allocs = @allocated _step_code!(ui, list, id, cb2)
        @test allocs == 0
    end
end
