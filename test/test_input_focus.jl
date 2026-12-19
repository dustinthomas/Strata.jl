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

    @testset "UTF-8 Grapheme Editing, IME Preedit & Caret Rect (Issue #83)" begin
        # 1. UTF-8 & grapheme-cluster navigation, selection, backspace, delete, word movement
        sample = "Müller µm 测试"
        tb = TextBuffer("")
        inp = InputState()
        for chunk in ("Mül", "ler ", "µm ", "测试")
            reset_frame_input!(inp)
            input_push_text!(inp, chunk)
            @test text_buffer_handle_input!(tb, inp)
        end
        @test text_buffer_string(tb) == sample
        @test tb.cursor == Int32(ncodeunits(sample))

        # Left/Right across every grapheme never splits a multi-byte sequence
        reset_frame_input!(inp); inp.last_key = KEY_HOME; inp.key_mod = MOD_NONE
        text_buffer_handle_input!(tb, inp)
        @test tb.cursor == Int32(0)

        expected_offsets = Int32[0]
        for ch in collect(eachindex(sample))
            nothing
        end
        # Collect exact codepoint start offsets + end offset for "Müller µm 测试" (all single-codepoint graphemes)
        offs = Int32[Int32(i - 1) for i in eachindex(sample)]
        push!(offs, Int32(ncodeunits(sample)))

        for k in 2:length(offs)
            reset_frame_input!(inp); inp.last_key = KEY_RIGHT; inp.key_mod = MOD_NONE
            text_buffer_handle_input!(tb, inp)
            @test tb.cursor == offs[k]
        end
        for k in (length(offs) - 1):-1:1
            reset_frame_input!(inp); inp.last_key = KEY_LEFT; inp.key_mod = MOD_NONE
            text_buffer_handle_input!(tb, inp)
            @test tb.cursor == offs[k]
        end

        # Shift+Right selection across multi-byte 'ü' (index 2..3 -> bytes 1..3)
        reset_frame_input!(inp); inp.last_key = KEY_RIGHT; inp.key_mod = MOD_NONE
        text_buffer_handle_input!(tb, inp) # after 'M' (byte 1)
        reset_frame_input!(inp); inp.last_key = KEY_RIGHT; inp.key_mod = MOD_SHIFT
        text_buffer_handle_input!(tb, inp) # selects 'ü' (bytes 1..3)
        @test text_buffer_selection_range(tb) == (Int32(1), Int32(3))
        @test text_buffer_copy_selection!(tb, inp) == Int32(2)
        @test input_clipboard_string(inp) == "ü"

        # Word movement never splits multi-byte sequences
        reset_frame_input!(inp); inp.last_key = KEY_END; inp.key_mod = MOD_NONE
        text_buffer_handle_input!(tb, inp)
        reset_frame_input!(inp); inp.last_key = KEY_LEFT; inp.key_mod = MOD_CTRL
        text_buffer_handle_input!(tb, inp)
        @test isvalid(sample, Int(tb.cursor) + 1)
        @test tb.cursor == Int32(ncodeunits("Müller µm "))

        # Mid-codepoint target passed to text_buffer_move_cursor! snaps cleanly
        text_buffer_move_cursor!(tb, Int32(2), false) # byte 2 is inside 'ü' (bytes 2..3)
        @test tb.cursor == Int32(1)

        # Backspace & Delete on multi-byte characters
        reset_frame_input!(inp); inp.last_key = KEY_END; inp.key_mod = MOD_NONE
        text_buffer_handle_input!(tb, inp)
        reset_frame_input!(inp); inp.last_key = KEY_BACKSPACE
        @test text_buffer_handle_input!(tb, inp)
        @test text_buffer_string(tb) == "Müller µm 测"
        reset_frame_input!(inp); inp.last_key = KEY_HOME
        text_buffer_handle_input!(tb, inp)
        reset_frame_input!(inp); inp.last_key = KEY_RIGHT
        text_buffer_handle_input!(tb, inp) # after 'M'
        reset_frame_input!(inp); inp.last_key = KEY_DELETE
        @test text_buffer_handle_input!(tb, inp)
        @test text_buffer_string(tb) == "Mller µm 测"

        # Grapheme cluster support: combining mark ("e\u0301"), ZWJ emoji ("👨‍👩‍👧"), flag pair ("🇺🇸")
        tb_g = TextBuffer("ae\u0301b")
        @test tb_g.cursor == Int32(5) # 1 + (1+2) + 1
        reset_frame_input!(inp); inp.last_key = KEY_LEFT; inp.key_mod = MOD_NONE
        text_buffer_handle_input!(tb_g, inp)
        @test tb_g.cursor == Int32(4) # before 'b'
        text_buffer_handle_input!(tb_g, inp)
        @test tb_g.cursor == Int32(1) # before "e\u0301" (skipped combining mark + 'e' as 1 grapheme)
        reset_frame_input!(inp); inp.last_key = KEY_RIGHT; inp.key_mod = MOD_NONE
        text_buffer_handle_input!(tb_g, inp)
        @test tb_g.cursor == Int32(4) # after "e\u0301"
        reset_frame_input!(inp); inp.last_key = KEY_BACKSPACE
        @test text_buffer_handle_input!(tb_g, inp)
        @test text_buffer_string(tb_g) == "ab"

        zwj = "x👨‍👩‍👧y"
        tb_z = TextBuffer(zwj)
        reset_frame_input!(inp); inp.last_key = KEY_LEFT; inp.key_mod = MOD_NONE
        text_buffer_handle_input!(tb_z, inp) # before 'y'
        @test tb_z.cursor == Int32(ncodeunits("x👨‍👩‍👧"))
        text_buffer_handle_input!(tb_z, inp) # before ZWJ cluster
        @test tb_z.cursor == Int32(1)
        reset_frame_input!(inp); inp.last_key = KEY_DELETE
        @test text_buffer_handle_input!(tb_z, inp)
        @test text_buffer_string(tb_z) == "xy"

        flag = "a🇺🇸b"
        tb_f = TextBuffer(flag)
        reset_frame_input!(inp); inp.last_key = KEY_LEFT; inp.key_mod = MOD_NONE
        text_buffer_handle_input!(tb_f, inp) # before 'b'
        @test tb_f.cursor == Int32(9)
        text_buffer_handle_input!(tb_f, inp) # before flag pair
        @test tb_f.cursor == Int32(1)
        reset_frame_input!(inp); inp.last_key = KEY_RIGHT
        text_buffer_handle_input!(tb_f, inp)
        @test tb_f.cursor == Int32(9)
        reset_frame_input!(inp); inp.last_key = KEY_BACKSPACE
        @test text_buffer_handle_input!(tb_f, inp)
        @test text_buffer_string(tb_f) == "ab"

        # 2. SDL_TEXTINPUT chunked multi-byte decode + SDL_TEXTEDITING (0x302) & SDL_TEXTEDITING_EXT (0x305)
        ev = zeros(UInt8, 64)
        reset_frame_input!(inp)
        for chunk in ("Müller ", "µm ", "测试")
            fill!(ev, 0x00)
            write_u32_le!(ev, 0, UInt32(0x303)) # SDL_TEXTINPUT
            write_u32_le!(ev, 8, UInt32(7))     # windowID
            cb = Vector{UInt8}(chunk)
            for i in 1:length(cb)
                ev[12 + i] = cb[i]
            end
            @test sdl_event_window_id(ev) == UInt32(7)
            decode_sdl_event!(ev, inp)
        end
        @test String(inp.text_buf[1:inp.text_len]) == "Müller µm 测试"

        # SDL_TEXTEDITING (0x302): text="测试", start=1 (codepoint), length=1 (codepoint)
        reset_frame_input!(inp)
        fill!(ev, 0x00)
        write_u32_le!(ev, 0, UInt32(0x302))
        write_u32_le!(ev, 8, UInt32(9))
        eb = Vector{UInt8}("测试")
        for i in 1:length(eb)
            ev[12 + i] = eb[i]
        end
        write_i32_le!(ev, 44, Int32(1)) # start = 1 codepoint -> 3 bytes
        write_i32_le!(ev, 48, Int32(1)) # length = 1 codepoint -> 3 bytes
        @test sdl_event_window_id(ev) == UInt32(9)
        decode_sdl_event!(ev, inp)
        @test inp.text_edit_updated
        @test inp.text_edit_len == Int32(6)
        @test String(inp.text_edit_buf[1:inp.text_edit_len]) == "测试"
        @test inp.text_edit_cursor == Int32(3)
        @test inp.text_edit_sel_len == Int32(3)

        # SDL_TEXTEDITING_EXT (0x305)
        reset_frame_input!(inp)
        fill!(ev, 0x00)
        ext_str = "Müller\0"
        text_off = sizeof(Ptr{Cvoid}) == 8 ? 16 : 12
        GC.@preserve ev ext_str begin
            p = pointer(ev)
            unsafe_store!(Ptr{UInt32}(p), UInt32(0x305))
            unsafe_store!(Ptr{UInt32}(p + 8), UInt32(11))
            unsafe_store!(Ptr{Ptr{UInt8}}(p + text_off), pointer(ext_str))
            unsafe_store!(Ptr{Int32}(p + text_off + sizeof(Ptr{Cvoid})), Int32(2)) # after 'ü' -> 3 bytes
            unsafe_store!(Ptr{Int32}(p + text_off + sizeof(Ptr{Cvoid}) + 4), Int32(1)) # 'l' -> 1 byte
        end
        @test sdl_event_window_id(ev) == UInt32(11)
        decode_sdl_event!(ev, inp; free_drop = false)
        @test inp.text_edit_updated
        @test String(inp.text_edit_buf[1:inp.text_edit_len]) == "Müller"
        @test inp.text_edit_cursor == Int32(3)
        @test inp.text_edit_sel_len == Int32(1)

        # Host injection truncation at UTF-8 codepoint boundary (never splits 3-byte char)
        long_pre = repeat("测", 100) # 300 bytes > 256-byte fixed buffer
        input_text_edit!(inp, long_pre, Int32(300), Int32(0))
        @test inp.text_edit_updated
        @test inp.text_edit_len == Int32(255) # 85 * 3 = 255 <= 256
        @test isvalid(String(inp.text_edit_buf[1:inp.text_edit_len]))
        @test inp.text_edit_cursor == Int32(255)

        # 3. Preedit rendering (underline), commit, clear, focus loss, caret rect & 0 B/frame
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        ui = UIContext(atlas, inp)
        list = DrawList(512)
        fb = Framebuffer(480, 140)
        tb_ime = TextBuffer("ab")
        text_buffer_move_cursor!(tb_ime, Int32(1), false) # cursor between 'a' and 'b'
        tid = widget_id("ime_input")
        tid2 = widget_id("ime_other")

        function step_ime!(ui::UIContext, list::DrawList, tid::WidgetID, tid2::WidgetID, tb::TextBuffer)::Bool
            reset!(list)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 480.0f0, 140.0f0), 0.016f0)
            begin_vstack!(ui; padding = Edges(10.0f0), gap = 8.0f0, weight = 1.0f0)
            ch = ui_text_input!(ui, tid, tb; placeholder = "IME...", weight = 1.0f0)
            ui_button!(ui, tid2, "Other")
            end_container!(ui)
            end_frame!(ui, list)
            return ch
        end

        # Unfocused: caret_rect reports (0, false)
        reset_frame_input!(inp)
        step_ime!(ui, list, tid, tid2, tb_ime)
        cr0, foc0 = ui_caret_rect(ui)
        @test !foc0
        @test cr0 == Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)

        # Focus tid
        request_focus!(ui, tid)
        step_ime!(ui, list, tid, tid2, tb_ime)
        cr_ascii, foc_ascii = ui_caret_rect(ui)
        @test foc_ascii
        r_tid = widget_rect(ui, tid)
        expected_x_a = r_tid.x + 10.0f0 + measure_text_width(atlas, "a", ui.theme.font_md)
        @test isapprox(cr_ascii.x, expected_x_a; atol = 0.01f0)
        @test cr_ascii.h > 0.0f0 && cr_ascii.w == 2.0f0
        @test (@allocated step_ime!(ui, list, tid, tid2, tb_ime)) == 0

        # Count rects without preedit
        n_rects_no_ime = count(c -> c.kind == Strata.CMD_FILL_RECT, list.commands[1:list.count])

        # Inject preedit "测试" with caret between '测' and '试' (byte offset 3)
        reset_frame_input!(inp)
        input_text_edit!(inp, "测试", Int32(3), Int32(3))
        @test (@allocated input_text_edit!(inp, "测试", Int32(3), Int32(3))) == 0
        @test !step_ime!(ui, list, tid, tid2, tb_ime)
        @test text_buffer_string(tb_ime) == "ab" # preedit did not mutate buffer
        @test ui.ime_len == Int32(6)

        # Caret rect moved by width("测")
        cr_pre, foc_pre = ui_caret_rect(ui)
        @test foc_pre
        expected_x_pre = expected_x_a + measure_text_width(atlas, "测", ui.theme.font_md)
        @test isapprox(cr_pre.x, expected_x_pre; atol = 0.01f0)

        # DrawList contains underline rect (+ selection highlight rect) spanning preedit width
        n_rects_with_ime = count(c -> c.kind == Strata.CMD_FILL_RECT, list.commands[1:list.count])
        @test n_rects_with_ime >= n_rects_no_ime + 2
        pre_w = measure_text_width(atlas, "测试", ui.theme.font_md)
        has_underline = any(1:list.count) do idx
            c = list.commands[idx]
            c.kind == Strata.CMD_FILL_RECT &&
            isapprox(c.p0, expected_x_a; atol = 0.5f0) &&
            isapprox(c.p2, max(pre_w, 2.0f0); atol = 0.5f0) &&
            isapprox(c.p3, 1.5f0; atol = 0.01f0)
        end
        @test has_underline

        # Steady-state frame with active preedit stays 0 B/frame
        reset_frame_input!(inp)
        step_ime!(ui, list, tid, tid2, tb_ime)
        @test ui.ime_len == Int32(6) # persisted across idle frame
        @test (@allocated step_ime!(ui, list, tid, tid2, tb_ime)) == 0
        execute!(fb, list, atlas)

        # Empty preedit clears composition without mutating buffer
        reset_frame_input!(inp)
        input_text_edit!(inp, "", Int32(0), Int32(0))
        step_ime!(ui, list, tid, tid2, tb_ime)
        @test ui.ime_len == Int32(0)
        @test text_buffer_string(tb_ime) == "ab"

        # Set preedit again, then focus loss (Tab) clears it
        reset_frame_input!(inp)
        input_text_edit!(inp, "µm", Int32(2), Int32(0))
        step_ime!(ui, list, tid, tid2, tb_ime)
        @test ui.ime_len == Int32(3)
        reset_frame_input!(inp); inp.last_key = KEY_TAB
        step_ime!(ui, list, tid, tid2, tb_ime)
        @test !is_focused(ui, tid)
        @test ui.ime_len == Int32(0)

        # Refocus tid, set preedit, then commit "Müller " -> preedit cleared and text inserted
        request_focus!(ui, tid)
        reset_frame_input!(inp)
        step_ime!(ui, list, tid, tid2, tb_ime)
        input_text_edit!(inp, "mu", Int32(2), Int32(0))
        step_ime!(ui, list, tid, tid2, tb_ime)
        @test ui.ime_len == Int32(2)
        reset_frame_input!(inp)
        input_push_text!(inp, "Müller ")
        @test step_ime!(ui, list, tid, tid2, tb_ime)
        @test ui.ime_len == Int32(0)
        @test text_buffer_string(tb_ime) == "aMüller b"
        cr_post, foc_post = ui_caret_rect(ui)
        @test foc_post
        @test isapprox(cr_post.x, r_tid.x + 10.0f0 + measure_text_width(atlas, "aMüller ", ui.theme.font_md); atol = 0.01f0)

        # 4. SDLTextInputCache change-detection & static dispatch audit
        ime_cache = Strata.SDLTextInputCache()
        @test !ime_cache.valid
        @test (@allocated ui_caret_rect(ui)) == 0
        @test (@allocated Strata.sdl_sync_text_input_rect!(ime_cache, ui)) == 0
        @test ime_cache.valid
        # Second call with unchanged rect is also 0 B and skips ccall
        @test (@allocated Strata.sdl_sync_text_input_rect!(ime_cache, ui)) == 0

        # Static check: lower the keyword body method of _run_app_wm_loop!, verify :ime_cache slot
        # exists, and recursively verify every GlobalRef resolves in its module.
        body_cis = Core.CodeInfo[]
        for m in methods(Strata._run_app_wm_loop!)
            bf = Base.bodyfunction(m)
            bf === nothing && continue
            append!(body_cis, code_lowered(bf))
        end
        @test !isempty(body_cis)
        function _walk_globalrefs(x)
            if x isa GlobalRef
                @test isdefined(x.mod, x.name)
            elseif x isa Expr
                for a in x.args
                    _walk_globalrefs(a)
                end
            end
        end
        @test any(ci -> :ime_cache in ci.slotnames, body_cis)
        for ci in body_cis
            for stmt in ci.code
                _walk_globalrefs(stmt)
            end
        end

        # Backward-compatible positional constructors
        inp_legacy = InputState(
            false, 0.0f0, 0.0f0, false, false, Int32(0), false, Int32(0), Int32(0),
            UInt16(0), 0.0f0, 0.0f0, zeros(UInt8, 16), Int32(0), zeros(UInt8, 16), Int32(0), false,
            false, false, false, false, zeros(UInt8, 16), Int32(0), 1.0f0, false, true, false
        )
        @test inp_legacy.text_edit_len == Int32(0)
        ui_legacy = UIContext(
            ui.atlas, inp_legacy, ui.theme, ui.layout, ui.store, ui.focus, ui.overlays,
            ui.id_stack, ui.id_depth, ui.input_clip_stack, ui.input_clip_depth,
            ui.frame_index, ui.dt, ui.viewport, ui.hot_id, ui.active_id, ui.in_modal,
            ui.style_stack, ui.style_depth, ui.form_label_stack, ui.form_depth, ui.tree_depth,
            ui.dev, ui.cursor, ui.disabled_stack, ui.disabled_len, ui.disabled_depth,
            ui.animating, ui.tooltip_hover_id, ui.tooltip_hover_s, ui.ui_scale,
            ui.drag, ui.drag_preview, ui.time_s, ui.tab_closed_idx, ui.tab_swap_from, ui.tab_swap_to
        )
        @test ui_caret_rect(ui_legacy) == (Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0), false)

        # Static dispatch audit on all new hot functions
        assert_zero_dynamic_dispatch(input_text_edit!, (InputState, String, Int32, Int32))
        assert_zero_dynamic_dispatch(ui_caret_rect, (UIContext,))
        assert_zero_dynamic_dispatch(Strata._ui_apply_ime!, (UIContext, WidgetID, InputState))
        assert_zero_dynamic_dispatch(Strata._grapheme_prev_boundary, (Vector{UInt8}, Int32))
        assert_zero_dynamic_dispatch(Strata._grapheme_next_boundary, (Vector{UInt8}, Int32, Int32))
        assert_zero_dynamic_dispatch(Strata.sdl_set_text_input_rect!, (Int32, Int32, Int32, Int32))
        assert_zero_dynamic_dispatch(Strata.sdl_sync_text_input_rect!, (Strata.SDLTextInputCache, UIContext))
    end
end

@testset "Keyboard focus visibility and composite controls" begin
    input = InputState()
    ui = UIContext(empty_sdf_atlas(), input)
    list = DrawList(1024)
    options = ["First", "Second", "Third"]
    choice = Ref(Int32(1))
    gain = Ref(50f0)
    band = Ref((20f0, 80f0))
    button = widget_id("Apply")
    function controls!()
        reset!(list)
        begin_frame!(ui, Rect(0f0, 0f0, 480f0, 480f0), 0.016f0)
        begin_vstack!(ui; gap = 8f0)
        clicked = ui_button!(ui, button, "Apply")
        begin_disabled!(ui, true)
        ui_button!(ui, widget_id("disabled"), "Disabled")
        end_disabled!(ui)
        push_id!(ui, "settings")
        choice[] = ui_radio_group!(ui, widget_id("mode"), options, choice[])
        gain[] = ui_knob!(ui, widget_id("gain"), gain[], 0f0, 100f0)
        lo, hi = band[]
        band[] = ui_range_slider!(ui, widget_id("band"), lo, hi, 0f0, 100f0; step = 10f0)
        pop_id!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        return clicked
    end
    controls!()
    r = widget_rect(ui, button)
    input.mouse_x = r.x + 10f0
    input.mouse_y = r.y + 10f0
    input.mouse_clicked = true
    @test controls!()
    @test is_focused(ui, button) && !is_focus_visible(ui, button)
    reset_frame_input!(input)
    input.last_key = KEY_SPACE
    @test controls!()
    @test is_focus_visible(ui, button)
    input.last_key = KEY_TAB
    controls!()
    push_id!(ui, "settings")
    @test is_focus_visible(ui, widget_id("mode"))
    pop_id!(ui)
    input.last_key = KEY_LEFT
    controls!()
    @test choice[] == 3
    input.last_key = KEY_RIGHT
    controls!()
    @test choice[] == 1
    input.last_key = KEY_TAB
    controls!()
    input.last_key = KEY_UP
    controls!()
    @test gain[] == 55f0
    input.key_mod = MOD_SHIFT
    input.last_key = KEY_DOWN
    controls!()
    @test gain[] == 54f0
    input.key_mod = MOD_NONE
    input.last_key = KEY_TAB
    controls!()
    input.last_key = KEY_RIGHT
    controls!()
    @test band[] == (30f0, 80f0)
    @test any(i -> list.commands[i].color == ui.theme.border_focus &&
                   list.commands[i].aux == ui.tokens.focus_ring_width, 1:length(list))
    input.last_key = KEY_END
    controls!()
    @test band[] == (80f0, 80f0)
    input.last_key = KEY_TAB
    controls!()
    input.last_key = KEY_RIGHT
    controls!()
    @test band[] == (80f0, 90f0)
    @test (@allocated controls!()) == 0
    input.last_key = KEY_HOME
    controls!()
    @test band[] == (80f0, 80f0)
    input.last_key = KEY_TAB
    input.key_mod = MOD_SHIFT
    controls!()
    input.last_key = KEY_HOME
    controls!()
    @test band[] == (0f0, 80f0)
    reset_frame_input!(input)
    request_focus!(ui, button)
    controls!()
    @test is_focus_visible(ui, button)
end

@testset "Field messages and first invalid focus" begin
    ui = UIContext(empty_sdf_atlas(), InputState())
    list = DrawList(4096)
    tb = TextBuffer()
    function validation_frame!(ui, list, tb, first_bad, second_bad, submit, nested)
        reset!(list)
        begin_frame!(ui, Rect(0f0, 0f0, 340f0, 180f0), 0.016f0)
        begin_scroll!(ui, widget_id("outer"); smooth = true)
        begin_disabled!(ui)
        begin_field!(ui, "Locked")
        ui_button!(ui, widget_id("locked"), "Locked")
        end_field!(ui; error = "Unavailable")
        end_disabled!(ui)
        begin_field!(ui, "Name")
        push_id!(ui, "site")
        ui_text_input!(ui, widget_id("name"), tb)
        pop_id!(ui)
        end_field!(ui; hint = "Full name", error = first_bad ? "Enter a name" : "")
        ui_spacer!(ui; weight = 0f0, min_px = 300f0)
        nested && begin_scroll!(ui, widget_id("inner"); weight = 0f0, height = 144f0)
        nested && ui_spacer!(ui; weight = 0f0, min_px = 300f0)
        begin_field!(ui, "Review")
        ui_button!(ui, widget_id("review"), "Confirm")
        end_field!(ui; error = second_bad ? "Confirm review" : "")
        nested && end_scroll!(ui)
        end_scroll!(ui)
        found = submit && focus_first_invalid!(ui)
        end_frame!(ui, list)
        return found
    end
    scroll_pos(ui, id) = ui.store.entries[Strata.state_find_slot(ui.store, widget_id(id))].scroll_y
    @test validation_frame!(ui, list, tb, true, true, true, false)
    @test ui.focus.requested_focus == ui.focus.focus_order[1]
    @test ui.focus.requested_focus != widget_id("name")
    @test !("Full name" in ui.layout.strings[1:ui.layout.str_count])
    validation_frame!(ui, list, tb, true, true, false, false)
    @test ui.focus.focused_id == ui.focus.focus_order[1]
    @test !ui.layout.reveal_invalid
    @test validation_frame!(ui, list, tb, false, true, true, true)
    @test "Full name" in ui.layout.strings[1:ui.layout.str_count]
    @test ui.focus.requested_focus == widget_id("review")
    @test scroll_pos(ui, "inner") > 0f0
    @test scroll_pos(ui, "outer") > 300f0
    validation_frame!(ui, list, tb, false, true, false, true)
    @test is_focused(ui, widget_id("review"))
    field = ui.layout.nodes[ui.layout.first_invalid].rect
    @test 0f0 <= field.y < field.y + field.h <= 180f0
    @test validation_frame!(ui, list, tb, true, true, true, true)
    @test scroll_pos(ui, "outer") < 150f0
    @test !validation_frame!(ui, list, tb, false, false, true, true)
    @test ui.focus.requested_focus == Strata.WIDGET_ID_NONE
    validation_frame!(ui, list, tb, false, true, true, true)
    @test (@allocated validation_frame!(ui, list, tb, false, true, true, true)) == 0
    assert_zero_dynamic_dispatch(focus_first_invalid!, (UIContext,))
end
