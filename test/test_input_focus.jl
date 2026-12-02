@testset "Unified SDL2 Event Decoder, Focus Ring & Zero-Alloc TextInput" begin
    function write_u32_le!(buf::Vector{UInt8}, off::Int, val::UInt32)
        buf[off + 1] = UInt8(val & 0xff)
        buf[off + 2] = UInt8((val >> 8) & 0xff)
        buf[off + 3] = UInt8((val >> 16) & 0xff)
        buf[off + 4] = UInt8((val >> 24) & 0xff)
    end
    function write_i32_le!(buf::Vector{UInt8}, off::Int, val::Int32)
        write_u32_le!(buf, off, reinterpret(UInt32, val))
    end
    function write_u16_le!(buf::Vector{UInt8}, off::Int, val::UInt16)
        buf[off + 1] = UInt8(val & 0xff)
        buf[off + 2] = UInt8((val >> 8) & 0xff)
    end

    @testset "Raw 56-byte SDL2 Event Buffer Decoder" begin
        buf = zeros(UInt8, 64)
        input = InputState()

        # SDL_KEYDOWN with Shift modifier
        fill!(buf, 0x00)
        write_u32_le!(buf, 0, UInt32(0x300)) # SDL_KEYDOWN
        write_i32_le!(buf, 20, KEY_TAB)
        write_u16_le!(buf, 24, MOD_SHIFT)
        decode_sdl_event!(buf, input)
        @test input.last_key == KEY_TAB
        @test (input.key_mod & MOD_SHIFT) != UInt16(0)
        @test !input.quit

        # SDL_TEXTINPUT ("Hi€")
        fill!(buf, 0x00)
        write_u32_le!(buf, 0, UInt32(0x303)) # SDL_TEXTINPUT
        txt = Vector{UInt8}("Hi€")
        for i in 1:length(txt)
            buf[12 + i] = txt[i]
        end
        decode_sdl_event!(buf, input)
        @test input.text_len == Int32(length(txt))
        @test input.text_buf[1:input.text_len] == txt

        # SDL_MOUSEWHEEL normal and flipped
        reset_frame_input!(input)
        fill!(buf, 0x00)
        write_u32_le!(buf, 0, UInt32(0x403)) # SDL_MOUSEWHEEL
        write_i32_le!(buf, 16, Int32(1))
        write_i32_le!(buf, 20, Int32(-3))
        write_u32_le!(buf, 24, UInt32(0))
        decode_sdl_event!(buf, input)
        @test input.wheel_x == 1.0f0 && input.wheel_y == -3.0f0

        fill!(buf, 0x00)
        write_u32_le!(buf, 0, UInt32(0x403))
        write_i32_le!(buf, 16, Int32(0))
        write_i32_le!(buf, 20, Int32(2))
        write_u32_le!(buf, 24, UInt32(1)) # SDL_MOUSEWHEEL_FLIPPED
        decode_sdl_event!(buf, input)
        @test input.wheel_y == -5.0f0

        # Mouse motion, click, release, resize, quit
        fill!(buf, 0x00); write_u32_le!(buf, 0, UInt32(0x400)); write_i32_le!(buf, 20, Int32(42)); write_i32_le!(buf, 24, Int32(84))
        decode_sdl_event!(buf, input)
        @test input.mouse_x == 42.0f0 && input.mouse_y == 84.0f0

        fill!(buf, 0x00); write_u32_le!(buf, 0, UInt32(0x401)); buf[17] = UInt8(1)
        write_i32_le!(buf, 20, Int32(50)); write_i32_le!(buf, 24, Int32(60))
        decode_sdl_event!(buf, input)
        @test input.mouse_down && input.mouse_clicked && input.mouse_x == 50.0f0

        fill!(buf, 0x00); write_u32_le!(buf, 0, UInt32(0x402)); buf[17] = UInt8(1)
        decode_sdl_event!(buf, input)
        @test !input.mouse_down

        fill!(buf, 0x00); write_u32_le!(buf, 0, UInt32(0x200)); buf[13] = UInt8(5)
        write_i32_le!(buf, 16, Int32(800)); write_i32_le!(buf, 20, Int32(600))
        decode_sdl_event!(buf, input)
        @test input.resized && input.new_width == Int32(800) && input.new_height == Int32(600)

        fill!(buf, 0x00); write_u32_le!(buf, 0, UInt32(0x100))
        decode_sdl_event!(buf, input)
        @test input.quit
    end

    @testset "Focus Ring (Tab, Shift+Tab, Enter/Space, click-outside, request_focus!)" begin
        atlas = empty_sdf_atlas()
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(512)
        tb = TextBuffer("abc")

        id_b1 = widget_id("b1")
        id_t1 = widget_id("t1")
        id_b2 = widget_id("b2")

        function step_focus_ui!(ui::UIContext, list::DrawList, tb::TextBuffer)
            reset!(list)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
            begin_vstack!(ui; gap = 8.0f0, weight = 1.0f0)
            c1 = ui_button!(ui, id_b1, "One")
            ui_text_input!(ui, id_t1, tb)
            c2 = ui_button!(ui, id_b2, "Two")
            end_container!(ui)
            end_frame!(ui, list)
            return (c1, c2)
        end

        # Frame 1 populates prev_focus_order
        step_focus_ui!(ui, list, tb)
        @test !is_focused(ui, id_b1)

        # Tab forward: none -> b1 -> t1 -> b2 -> b1
        input.last_key = KEY_TAB; input.key_mod = MOD_NONE
        step_focus_ui!(ui, list, tb); @test is_focused(ui, id_b1)
        step_focus_ui!(ui, list, tb); @test is_focused(ui, id_t1)
        step_focus_ui!(ui, list, tb); @test is_focused(ui, id_b2)
        step_focus_ui!(ui, list, tb); @test is_focused(ui, id_b1)

        # Shift+Tab backward: b1 -> b2
        input.key_mod = MOD_SHIFT
        step_focus_ui!(ui, list, tb); @test is_focused(ui, id_b2)

        # Enter & Space activate focused button b2
        input.key_mod = MOD_NONE; input.last_key = KEY_RETURN
        @test step_focus_ui!(ui, list, tb) == (false, true)
        input.last_key = KEY_SPACE
        @test step_focus_ui!(ui, list, tb) == (false, true)

        # Click outside clears focus
        reset_frame_input!(input)
        input.mouse_x = 390.0f0; input.mouse_y = 190.0f0
        input.mouse_clicked = true; input.mouse_down = true
        step_focus_ui!(ui, list, tb)
        @test !is_focused(ui, id_b2)

        # request_focus! focuses on next frame
        reset_frame_input!(input); input.mouse_down = false
        request_focus!(ui, id_t1)
        step_focus_ui!(ui, list, tb)
        @test is_focused(ui, id_t1)
    end

    @testset "TextBuffer editing, UTF-8 boundaries, selection, clipboard & 0-alloc" begin
        tb = TextBuffer("ab")
        @test text_buffer_string(tb) == "ab"
        @test tb.len == Int32(2) && tb.cursor == Int32(2)
        @test !text_buffer_has_selection(tb)
        @test text_buffer_selection_range(tb) == (Int32(2), Int32(2))

        # Move left/right & insert UTF-8 multi-byte ("é€")
        input = InputState()
        reset_frame_input!(input)
        input.last_key = KEY_LEFT
        @test !text_buffer_handle_input!(tb, input)
        @test tb.cursor == Int32(1)

        reset_frame_input!(input)
        input_push_text!(input, "é€")
        @test text_buffer_handle_input!(tb, input)
        @test text_buffer_string(tb) == "aé€b"
        @test tb.len == Int32(7) # 1 + 2 + 3 + 1
        @test tb.cursor == Int32(6)

        # Backspace deletes '€' (3 bytes) cleanly
        reset_frame_input!(input); input.last_key = KEY_BACKSPACE
        @test text_buffer_handle_input!(tb, input)
        @test text_buffer_string(tb) == "aéb"
        @test tb.cursor == Int32(3)

        # Left then Delete deletes 'é' (2 bytes) cleanly
        reset_frame_input!(input); input.last_key = KEY_LEFT
        text_buffer_handle_input!(tb, input)
        @test tb.cursor == Int32(1)
        reset_frame_input!(input); input.last_key = KEY_DELETE
        @test text_buffer_handle_input!(tb, input)
        @test text_buffer_string(tb) == "ab"

        # Boundary no-ops: Backspace at 0, Delete at len
        reset_frame_input!(input); input.last_key = KEY_HOME
        text_buffer_handle_input!(tb, input)
        @test tb.cursor == Int32(0)
        @test !text_buffer_backspace!(tb)

        reset_frame_input!(input); input.last_key = KEY_END
        text_buffer_handle_input!(tb, input)
        @test tb.cursor == tb.len
        @test !text_buffer_delete!(tb)

        # Shift selection both directions & replacement
        tb2 = TextBuffer("hello world")
        reset_frame_input!(input); input.last_key = KEY_HOME; input.key_mod = MOD_NONE
        text_buffer_handle_input!(tb2, input)
        reset_frame_input!(input); input.last_key = KEY_RIGHT; input.key_mod = MOD_SHIFT
        for _ in 1:5
            text_buffer_handle_input!(tb2, input)
        end
        @test text_buffer_has_selection(tb2)
        @test text_buffer_selection_range(tb2) == (Int32(0), Int32(5))

        # Copy + Cut + Paste
        reset_frame_input!(input); input.last_key = KEY_C; input.key_mod = MOD_CTRL
        @test !text_buffer_handle_input!(tb2, input)
        @test input_clipboard_string(input) == "hello"
        @test input.clipboard_dirty

        reset_frame_input!(input); input.last_key = KEY_X; input.key_mod = MOD_CTRL
        @test text_buffer_handle_input!(tb2, input)
        @test text_buffer_string(tb2) == " world"

        reset_frame_input!(input); input.last_key = KEY_END; input.key_mod = MOD_NONE
        text_buffer_handle_input!(tb2, input)
        reset_frame_input!(input); input.last_key = KEY_V; input.key_mod = MOD_CTRL
        @test text_buffer_handle_input!(tb2, input)
        @test text_buffer_string(tb2) == " worldhello"

        # Ctrl+A + Backspace clears all (also tests reverse anchor > cursor after Shift+Left)
        reset_frame_input!(input); input.last_key = KEY_LEFT; input.key_mod = MOD_SHIFT
        text_buffer_handle_input!(tb2, input)
        @test text_buffer_selection_range(tb2) == (Int32(10), Int32(11))
        reset_frame_input!(input); input.last_key = KEY_A; input.key_mod = MOD_CTRL
        text_buffer_handle_input!(tb2, input)
        @test text_buffer_selection_range(tb2) == (Int32(0), Int32(11))
        @test text_buffer_delete!(tb2)
        @test text_buffer_string(tb2) == ""

        # Small capacity growth & middle insert/delete/selection edge cases (mutation hardening)
        tb_small = TextBuffer(""; capacity = 4)
        @test !text_buffer_insert_bytes!(tb_small, UInt8[0x41], Int32(0))
        input_push_text!(input, "abcdefgh")
        input.key_mod = MOD_NONE; input.last_key = Int32(0)
        @test text_buffer_handle_input!(tb_small, input)
        @test text_buffer_string(tb_small) == "abcdefgh"

        tb_mid = TextBuffer("abcd"; capacity = 16)
        text_buffer_move_cursor!(tb_mid, Int32(2), false)
        @test text_buffer_insert_bytes!(tb_mid, Vector{UInt8}("XY"), Int32(2))
        @test text_buffer_string(tb_mid) == "abXYcd"
        text_buffer_move_cursor!(tb_mid, Int32(4), false)
        @test text_buffer_backspace!(tb_mid)
        @test text_buffer_string(tb_mid) == "abXcd"
        text_buffer_move_cursor!(tb_mid, Int32(2), false)
        @test text_buffer_delete!(tb_mid)
        @test text_buffer_string(tb_mid) == "abcd"

        # Middle selection deletion & backspace-on-selection
        text_buffer_move_cursor!(tb_mid, Int32(1), false)
        text_buffer_move_cursor!(tb_mid, Int32(3), true)
        @test text_buffer_delete_selection!(tb_mid)
        @test text_buffer_string(tb_mid) == "ad"
        @test !text_buffer_delete_selection!(tb_mid)

        tb_bs = TextBuffer("abcd"; capacity = 16)
        text_buffer_move_cursor!(tb_bs, Int32(1), false)
        text_buffer_move_cursor!(tb_bs, Int32(3), true)
        @test text_buffer_backspace!(tb_bs)
        @test text_buffer_string(tb_bs) == "ad"

        # Ctrl suppresses text_buf insertion
        reset_frame_input!(input)
        input.key_mod = MOD_CTRL; input.last_key = KEY_A
        input_push_text!(input, "q")
        text_buffer_handle_input!(tb_bs, input)
        @test text_buffer_string(tb_bs) == "ad"

        # Non-zero start selection copy
        tb_cp = TextBuffer("abcd"; capacity = 16)
        text_buffer_move_cursor!(tb_cp, Int32(1), false)
        text_buffer_move_cursor!(tb_cp, Int32(3), true)
        @test text_buffer_copy_selection!(tb_cp, input) == Int32(2)
        @test input_clipboard_string(input) == "bc"

        # Steady-state 0 allocations for text_buffer_handle_input!
        tb_alloc = TextBuffer("steady"; capacity = 128)
        reset_frame_input!(input)
        input.last_key = KEY_LEFT; input.key_mod = MOD_NONE
        text_buffer_handle_input!(tb_alloc, input)
        @test (@allocated text_buffer_handle_input!(tb_alloc, input)) == 0

        reset_frame_input!(input)
        input_push_text!(input, "z")
        @test (@allocated text_buffer_handle_input!(tb_alloc, input)) == 0
        reset_frame_input!(input); input.last_key = KEY_BACKSPACE
        @test (@allocated text_buffer_handle_input!(tb_alloc, input)) == 0
    end

    @testset "ui_text_input! end-to-end 0-alloc & static dispatch" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(512)
        fb = Framebuffer(400, 120)
        tb = TextBuffer("Strata")
        tid = widget_id("name_input")

        function run_ti!(ui::UIContext, list::DrawList, tid::WidgetID, tb::TextBuffer)::Bool
            reset!(list)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 120.0f0), 0.016f0)
            begin_vstack!(ui; padding = Edges(10.0f0), weight = 1.0f0)
            ch = ui_text_input!(ui, tid, tb; placeholder = "Type...", weight = 1.0f0)
            end_container!(ui)
            end_frame!(ui, list)
            return ch
        end

        run_ti!(ui, list, tid, tb)
        r = widget_rect(ui, tid)
        @test r.w > 0.0f0

        # Click to focus, then type, then Escape blurs without quitting
        input.mouse_x = r.x + 15.0f0; input.mouse_y = r.y + r.h * 0.5f0
        input.mouse_clicked = true; input.mouse_down = true
        run_ti!(ui, list, tid, tb)
        @test is_focused(ui, tid)

        reset_frame_input!(input); input.mouse_down = false
        input_push_text!(input, "!")
        @test run_ti!(ui, list, tid, tb)
        execute!(fb, list, atlas)
        @test (@allocated run_ti!(ui, list, tid, tb)) == 0

        reset_frame_input!(input); input.last_key = KEY_ESCAPE; input.quit = true
        run_ti!(ui, list, tid, tb)
        @test !is_focused(ui, tid)
        @test !input.quit

        assert_zero_dynamic_dispatch(text_buffer_handle_input!, (TextBuffer, InputState))
        assert_zero_dynamic_dispatch(text_buffer_insert_bytes!, (TextBuffer, Vector{UInt8}, Int32))
        assert_zero_dynamic_dispatch(text_buffer_backspace!, (TextBuffer,))
        assert_zero_dynamic_dispatch(text_buffer_delete!, (TextBuffer,))
        assert_zero_dynamic_dispatch(ui_text_input!, (UIContext, WidgetID, TextBuffer))
        assert_zero_dynamic_dispatch(sdl_wait_or_poll_events_into!, (Vector{UInt8}, InputState, Int32))
        assert_zero_dynamic_dispatch(sdl_wait_or_poll_events!, (SDLWindow, InputState, Int32))
        assert_zero_dynamic_dispatch(sdl_wait_or_poll_events!, (GLBackend, InputState, Int32))

        # Same-frame KEYDOWN(V, MOD_CTRL) followed by KEYUP(CTRL, 0) preserves MOD_CTRL
        ev_down = zeros(UInt8, 56)
        ev_up = zeros(UInt8, 56)
        GC.@preserve ev_down ev_up begin
            p1 = pointer(ev_down)
            unsafe_store!(Ptr{UInt32}(p1), UInt32(0x300)) # SDL_KEYDOWN
            unsafe_store!(Ptr{Int32}(p1 + 20), KEY_V)
            unsafe_store!(Ptr{UInt16}(p1 + 24), MOD_CTRL)
            p2 = pointer(ev_up)
            unsafe_store!(Ptr{UInt32}(p2), UInt32(0x301)) # SDL_KEYUP
            unsafe_store!(Ptr{Int32}(p2 + 20), Int32(0x400000e0))
            unsafe_store!(Ptr{UInt16}(p2 + 24), MOD_NONE)
        end
        reset_frame_input!(input)
        decode_sdl_event!(ev_down, input)
        decode_sdl_event!(ev_up, input)
        @test input.last_key == KEY_V
        @test (input.key_mod & MOD_CTRL) != UInt16(0)
    end

    @testset "Right-click, Double-click, SDL_DROPFILE & Native Picker (M2-S2)" begin
        input = InputState()
        ev = zeros(UInt8, 56)

        # Right mouse button down + up
        GC.@preserve ev begin
            p = pointer(ev)
            unsafe_store!(Ptr{UInt32}(p), UInt32(0x401)) # SDL_MOUSEBUTTONDOWN
            unsafe_store!(Ptr{UInt8}(p + 16), UInt8(3))  # SDL_BUTTON_RIGHT
            unsafe_store!(Ptr{UInt8}(p + 18), UInt8(1))  # clicks = 1
            unsafe_store!(Ptr{Int32}(p + 20), Int32(120))
            unsafe_store!(Ptr{Int32}(p + 24), Int32(240))
        end
        decode_sdl_event!(ev, input)
        @test input.mouse_right_down
        @test input.mouse_right_clicked
        @test !input.mouse_clicked
        @test input.mouse_x == 120.0f0
        @test input.mouse_y == 240.0f0

        reset_frame_input!(input)
        @test !input.mouse_right_clicked
        @test input.mouse_right_down

        GC.@preserve ev begin
            p = pointer(ev)
            unsafe_store!(Ptr{UInt32}(p), UInt32(0x402)) # SDL_MOUSEBUTTONUP
            unsafe_store!(Ptr{UInt8}(p + 16), UInt8(3))
        end
        decode_sdl_event!(ev, input)
        @test !input.mouse_right_down

        # Left double-click
        GC.@preserve ev begin
            p = pointer(ev)
            unsafe_store!(Ptr{UInt32}(p), UInt32(0x401))
            unsafe_store!(Ptr{UInt8}(p + 16), UInt8(1)) # SDL_BUTTON_LEFT
            unsafe_store!(Ptr{UInt8}(p + 18), UInt8(2)) # clicks = 2
        end
        decode_sdl_event!(ev, input)
        @test input.mouse_clicked
        @test input.mouse_double_clicked
        reset_frame_input!(input)
        @test !input.mouse_double_clicked

        # SDL_DROPFILE (0x1000, file pointer at offset 8)
        drop_str = Vector{UInt8}(codeunits("/tmp/my scan/Test1.asc\0"))
        fill!(ev, 0x00)
        GC.@preserve ev drop_str begin
            p = pointer(ev)
            unsafe_store!(Ptr{UInt32}(p), UInt32(0x1000))
            unsafe_store!(Ptr{Ptr{UInt8}}(p + 8), pointer(drop_str))
        end
        decode_sdl_event!(ev, input; free_drop = false)
        @test input_has_dropped_file(input)
        @test input_dropped_path(input) == "/tmp/my scan/Test1.asc"
        reset_frame_input!(input)
        @test !input_has_dropped_file(input)
        @test input_dropped_path(input) == ""

        # Native picker helpers (headless-safe)
        @test Strata._shell_quote("a'b c") == "'a'\\''b c'"
        @test Strata._shell_quote("") == "''"
        c_open = Strata._build_file_picker_cmd("Open", "/tmp", "asc", false)
        c_dir = Strata._build_file_picker_cmd("Folder", "/tmp", "", true)
        if Sys.iswindows()
            @test occursin("OpenFileDialog", c_open)
            @test occursin("FolderBrowserDialog", c_dir)
            @test Strata._popen_read_line("cmd /c echo /tmp/Test1.asc") == "/tmp/Test1.asc"
        elseif Sys.isapple()
            @test occursin("osascript", c_open)
            @test occursin("choose folder", c_dir)
            @test Strata._popen_read_line("printf '/tmp/Test1.asc\\n'") == "/tmp/Test1.asc"
        else
            @test occursin("zenity", c_open)
            @test occursin("--directory", c_dir)
            @test Strata._popen_read_line("printf '/tmp/Test1.asc\\n'") == "/tmp/Test1.asc"
        end

        assert_zero_dynamic_dispatch(reset_frame_input!, (InputState,))
        assert_zero_dynamic_dispatch(input_has_dropped_file, (InputState,))
        assert_zero_dynamic_dispatch(decode_sdl_event!, (Vector{UInt8}, InputState))
        assert_zero_dynamic_dispatch(Strata._popen_read_line, (String,))
    end
end
