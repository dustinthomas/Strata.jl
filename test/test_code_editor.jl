using Test
using Strata

function _render_code_editor_test!(list::DrawList, ui::UIContext, cb::CodeBuffer, syn::SyntaxMode)::Bool
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, 720.0f0, 480.0f0), 0.016f0)
    changed = ui_code_editor!(ui, widget_id("ce_main"), cb; syntax = syn, width = 680.0f0, height = 440.0f0)
    end_frame!(ui, list)
    return changed
end

@testset "Multi-Line ui_code_editor! (CodeBuffer, Line Numbers & Syntax Tint)" begin
    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(16384)

    src = "# Strata sample\nfunction demo(x)\n    return x + 42\nend"
    cb = CodeBuffer(src; capacity = 4096)
    @test cb.line_count == Int32(4)
    ln, col = code_buffer_line_col(cb)
    @test ln == Int32(4)
    @test col == Int32(4)

    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    @test (@allocated _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)) == 0

    # Click to focus and test multi-line editing
    r = widget_rect(ui, widget_id("ce_main"))
    input.mouse_x = r.x + 80.0f0; input.mouse_y = r.y + 10.0f0; input.mouse_clicked = true
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.mouse_clicked = false
    @test is_focused(ui, widget_id("ce_main"))

    # Move to end of buffer, press Enter, insert text
    cb.cursor = cb.len
    input.last_key = KEY_RETURN
    @test _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = Int32(0)
    @test cb.line_count == Int32(5)

    input_push_text!(input, "x = 1")
    @test _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.text_len = Int32(0)
    @test endswith(code_buffer_string(cb), "\nx = 1")

    # Backspace & vertical navigation
    input.last_key = KEY_BACKSPACE
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = Int32(0)
    @test endswith(code_buffer_string(cb), "\nx = ")

    input.last_key = KEY_UP
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = Int32(0)
    ln2, _ = code_buffer_line_col(cb)
    @test ln2 == Int32(4)

    # Full navigation + Tab + Delete + Shift selection + Cut/Paste
    input.last_key = KEY_DOWN
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = KEY_HOME
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = KEY_RIGHT
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = KEY_LEFT
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = KEY_END
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = KEY_TAB
    @test _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = KEY_LEFT; input.key_mod = MOD_SHIFT
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.key_mod = MOD_NONE; input.last_key = KEY_DELETE
    @test _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = KEY_HOME
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = KEY_DELETE
    @test _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = Int32(0)

    # Clipboard Ctrl+A / Ctrl+C / Ctrl+X / Ctrl+V
    input.last_key = KEY_A; input.key_mod = MOD_CTRL
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    input.last_key = KEY_C
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    @test input.clipboard_len == cb.len
    input.last_key = KEY_X
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    @test cb.len == Int32(0)
    input.last_key = KEY_V
    _render_code_editor_test!(list, ui, cb, SYNTAX_JULIA)
    @test cb.len == input.clipboard_len
    input.last_key = Int32(0); input.key_mod = MOD_NONE

    # INI syntax mode also 0 B/frame
    cb_ini = CodeBuffer("[process]\ntemp_sp = 250.0\n# comment")
    _render_code_editor_test!(list, ui, cb_ini, SYNTAX_INI)
    _render_code_editor_test!(list, ui, cb_ini, SYNTAX_INI)
    @test (@allocated _render_code_editor_test!(list, ui, cb_ini, SYNTAX_INI)) == 0

    # UTF-8 multi-byte cursor movement & deletion (°C)
    cb_u = CodeBuffer("T=25°C")
    cb_u.cursor = cb_u.len
    input.last_key = KEY_LEFT
    code_buffer_handle_input!(cb_u, input, true)
    @test cb_u.cursor == Int32(ncodeunits("T=25°"))
    input.last_key = KEY_LEFT
    code_buffer_handle_input!(cb_u, input, true)
    @test cb_u.cursor == Int32(ncodeunits("T=25"))
    input.last_key = KEY_RIGHT
    code_buffer_handle_input!(cb_u, input, true)
    @test cb_u.cursor == Int32(ncodeunits("T=25°"))
    input.last_key = KEY_BACKSPACE
    code_buffer_handle_input!(cb_u, input, true)
    @test code_buffer_string(cb_u) == "T=25C"
    input.last_key = Int32(0)

    # Bug 1: Vertical navigation across multi-byte UTF-8 (2-byte, CJK, 4-byte emoji, Greek)
    cb_v1 = CodeBuffer("abcd\nééé")
    cb_v1.cursor = Int32(3) # after 'c', (line=1, col=4)
    @test code_buffer_line_col(cb_v1) == (Int32(1), Int32(4))
    input.last_key = KEY_DOWN
    code_buffer_handle_input!(cb_v1, input, true)
    @test cb_v1.cursor == Int32(ncodeunits("abcd\nééé"))
    @test code_buffer_line_col(cb_v1) == (Int32(2), Int32(4))

    cb_v2 = CodeBuffer("ab\nééé")
    cb_v2.cursor = Int32(2) # after 'b', col 3
    input.last_key = KEY_DOWN
    code_buffer_handle_input!(cb_v2, input, true)
    @test cb_v2.cursor == Int32(ncodeunits("ab\néé"))
    input.last_key = KEY_DELETE
    code_buffer_handle_input!(cb_v2, input, true)
    s_v2 = code_buffer_string(cb_v2)
    @test isvalid(s_v2) && s_v2 == "ab\néé"

    cb_v3 = CodeBuffer("ab\nééé")
    cb_v3.cursor = Int32(2)
    input.last_key = KEY_DOWN
    code_buffer_handle_input!(cb_v3, input, true)
    input.last_key = Int32(0)
    input_push_text!(input, "Z")
    code_buffer_handle_input!(cb_v3, input, true)
    input.text_len = Int32(0)
    s_v3 = code_buffer_string(cb_v3)
    @test isvalid(s_v3) && s_v3 == "ab\nééZé"

    # Mixed 4-byte emoji + CJK + Greek vertical round-trip preserving desired_col
    cb_mix = CodeBuffer("a1b2\n🚀中αβ\nxyz")
    cb_mix.cursor = Int32(1) # col 2
    input.last_key = KEY_DOWN
    code_buffer_handle_input!(cb_mix, input, true)
    @test cb_mix.cursor == Int32(ncodeunits("a1b2\n🚀"))
    input.last_key = KEY_RIGHT
    code_buffer_handle_input!(cb_mix, input, true)
    @test cb_mix.cursor == Int32(ncodeunits("a1b2\n🚀中"))
    @test code_buffer_line_col(cb_mix) == (Int32(2), Int32(3))
    input.last_key = KEY_DOWN
    code_buffer_handle_input!(cb_mix, input, true)
    @test cb_mix.cursor == Int32(ncodeunits("a1b2\n🚀中αβ\nxy"))
    input.last_key = KEY_UP
    code_buffer_handle_input!(cb_mix, input, true)
    @test cb_mix.cursor == Int32(ncodeunits("a1b2\n🚀中"))
    input.last_key = KEY_DELETE
    code_buffer_handle_input!(cb_mix, input, true)
    @test isvalid(code_buffer_string(cb_mix))
    @test code_buffer_string(cb_mix) == "a1b2\n🚀中β\nxyz"
    input.last_key = Int32(0)

    # Bug 2: code_buffer_replace_keep_view! snaps cursor to valid UTF-8 boundary
    cb_r1 = CodeBuffer("abcdefghij")
    cb_r1.cursor = Int32(5)
    code_buffer_replace_keep_view!(cb_r1, "αβγ")
    @test cb_r1.cursor == Int32(4) # before 'γ'
    @test cb_r1.sel_anchor == Int32(-1)
    input.last_key = KEY_DELETE
    code_buffer_handle_input!(cb_r1, input, true)
    @test isvalid(code_buffer_string(cb_r1)) && code_buffer_string(cb_r1) == "αβ"

    cb_r2 = CodeBuffer("abcdefghij")
    cb_r2.cursor = Int32(5)
    code_buffer_replace_keep_view!(cb_r2, "αβγ")
    input.last_key = Int32(0)
    input_push_text!(input, "Z")
    code_buffer_handle_input!(cb_r2, input, true)
    input.text_len = Int32(0)
    @test isvalid(code_buffer_string(cb_r2)) && code_buffer_string(cb_r2) == "αβZγ"

    for bad_pos in (1, 2, 3)
        cb_em = CodeBuffer("abcdefghij")
        cb_em.cursor = Int32(bad_pos)
        code_buffer_replace_keep_view!(cb_em, "🚀🔥")
        @test cb_em.cursor == Int32(0)
    end
    for bad_pos in (5, 6, 7)
        cb_em = CodeBuffer("abcdefghij")
        cb_em.cursor = Int32(bad_pos)
        code_buffer_replace_keep_view!(cb_em, "🚀🔥")
        @test cb_em.cursor == Int32(4)
    end
    cb_em_end = CodeBuffer("abcdefghij")
    cb_em_end.cursor = Int32(10)
    code_buffer_replace_keep_view!(cb_em_end, "🚀🔥")
    @test cb_em_end.cursor == Int32(8)

    # Loaded TrueType SDF atlas rendering + visual selection highlight (0 B/frame)
    sdf_atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1536)
    ui_sdf = UIContext(sdf_atlas, input)
    cb_sel = CodeBuffer("# comment\nx = 42\ny = \"hi\"")
    _render_code_editor_test!(list, ui_sdf, cb_sel, SYNTAX_JULIA)
    request_focus!(ui_sdf, widget_id("ce_main"))
    cb_sel.sel_anchor = Int32(0); cb_sel.cursor = Int32(9)
    _render_code_editor_test!(list, ui_sdf, cb_sel, SYNTAX_JULIA)
    @test (@allocated _render_code_editor_test!(list, ui_sdf, cb_sel, SYNTAX_JULIA)) == 0

    @testset "Issue #42: Oversized EditHistory edits clear fixed 64 KiB slab safely" begin
        # 1. Exact #42 repro: 72,000 B (> 65,536 B slab) + small insert + Ctrl+A + Backspace + Ctrl+Z
        base_70k = repeat("line_0123456789\n", 4500)
        cb42 = CodeBuffer(base_70k)
        @test length(cb42.history.slab) == 65536

        input.last_key = Int32(0)
        input.key_mod = MOD_NONE
        input_push_text!(input, "MARKER")
        @test code_buffer_handle_input!(cb42, input, true)
        input.text_len = Int32(0)
        @test code_buffer_string(cb42) == base_70k * "MARKER"
        @test Strata.edit_history_can_undo(cb42.history)

        input.last_key = KEY_A
        input.key_mod = MOD_CTRL
        code_buffer_handle_input!(cb42, input, true)
        input.last_key = KEY_BACKSPACE
        input.key_mod = MOD_NONE
        @test code_buffer_handle_input!(cb42, input, true)
        input.last_key = Int32(0)
        input.key_mod = MOD_NONE
        @test cb42.len == Int32(0)
        @test code_buffer_string(cb42) == ""
        @test !Strata.edit_history_can_undo(cb42.history)
        @test cb42.history.count == Int32(0)
        @test cb42.history.slab_used == Int32(0)
        @test length(cb42.history.slab) == 65536

        # Ctrl+Z after clear must be a no-op and leave buffer unchanged
        input.last_key = KEY_Z
        input.key_mod = MOD_CTRL
        @test !code_buffer_handle_input!(cb42, input, true)
        @test cb42.len == Int32(0)
        @test code_buffer_string(cb42) == ""
        @test length(cb42.history.slab) == 65536
        input.last_key = Int32(0)
        input.key_mod = MOD_NONE

        # Subsequent small edit after clear records & undoes/redoes cleanly
        input_push_text!(input, "ok")
        @test code_buffer_handle_input!(cb42, input, true)
        input.text_len = Int32(0)
        @test code_buffer_string(cb42) == "ok"
        @test code_buffer_undo!(cb42)
        @test code_buffer_string(cb42) == ""
        @test code_buffer_redo!(cb42)
        @test code_buffer_string(cb42) == "ok"
        @test length(cb42.history.slab) == 65536

        # 2. Replace All with 50 KB old span + 100 KB new span on 64 KiB slab clears history cleanly
        orig_grp = "HEAD\n" * repeat("ab", 25_000) * "\nTAIL"
        repl_grp = "HEAD\n" * repeat("XYZW", 25_000) * "\nTAIL"
        cb_grp = CodeBuffer(orig_grp)
        cb_grp.cursor = cb_grp.len
        input_push_text!(input, "!")
        @test code_buffer_handle_input!(cb_grp, input, true)
        input.text_len = Int32(0)
        @test Strata.edit_history_can_undo(cb_grp.history)
        @test length(cb_grp.history.slab) == 65536

        @test code_buffer_replace_all!(cb_grp, "ab", "XYZW") == 25_000
        @test code_buffer_string(cb_grp) == repl_grp * "!"
        @test !Strata.edit_history_can_undo(cb_grp.history)
        @test cb_grp.history.count == Int32(0)
        @test cb_grp.history.slab_used == Int32(0)
        @test length(cb_grp.history.slab) == 65536
        @test !code_buffer_undo!(cb_grp)
        @test code_buffer_string(cb_grp) == repl_grp * "!"

        # 3. Replace All where each half <= 64 KiB individually (40 KB + 40 KB = 80 KB > 64 KiB) clears history cleanly
        orig_40k = "HEAD\n" * repeat("ab", 20_000) * "\nTAIL"
        repl_40k = "HEAD\n" * repeat("cd", 20_000) * "\nTAIL"
        cb_40k = CodeBuffer(orig_40k)
        cb_40k.cursor = cb_40k.len
        input_push_text!(input, "!")
        @test code_buffer_handle_input!(cb_40k, input, true)
        input.text_len = Int32(0)
        @test code_buffer_replace_all!(cb_40k, "ab", "cd") == 20_000
        @test code_buffer_string(cb_40k) == repl_40k * "!"
        @test !Strata.edit_history_can_undo(cb_40k.history)
        @test cb_40k.history.count == Int32(0)
        @test length(cb_40k.history.slab) == 65536
        @test !code_buffer_undo!(cb_40k)
        @test code_buffer_string(cb_40k) == repl_40k * "!"

        # 4. Replace Next oversized group clears history cleanly
        cb_rn = CodeBuffer("aa" * repeat("x", 40_000))
        cb_rn.cursor = cb_rn.len
        input_push_text!(input, "!")
        @test code_buffer_handle_input!(cb_rn, input, true)
        input.text_len = Int32(0)
        cb_rn.cursor = Int32(0)
        rep_rn = repeat("y", 65_535)
        @test code_buffer_replace_next!(cb_rn, "aa", rep_rn)
        @test code_buffer_string(cb_rn) == rep_rn * repeat("x", 40_000) * "!"
        @test !Strata.edit_history_can_undo(cb_rn.history)
        @test !code_buffer_undo!(cb_rn)
        @test length(cb_rn.history.slab) == 65536

        # 5. Edits just under (65,535 B), at (65,536 B), and just over (65,537 B) slab capacity
        s_65535 = repeat("u", 65_535)
        cb_under = CodeBuffer(s_65535)
        cb_under.sel_anchor = Int32(0); cb_under.cursor = cb_under.len
        input.last_key = KEY_BACKSPACE; input.key_mod = MOD_NONE
        @test code_buffer_handle_input!(cb_under, input, true)
        @test cb_under.len == Int32(0)
        @test code_buffer_undo!(cb_under)
        @test code_buffer_string(cb_under) == s_65535
        @test code_buffer_redo!(cb_under)
        @test cb_under.len == Int32(0)
        @test length(cb_under.history.slab) == 65536

        s_65535_pre = repeat("e", 65_535)
        cb_exact = CodeBuffer(s_65535_pre)
        input.last_key = Int32(0); input.key_mod = MOD_NONE
        input_push_text!(input, "Z")
        @test code_buffer_handle_input!(cb_exact, input, true)
        input.text_len = Int32(0)
        @test cb_exact.len == Int32(65_536)
        cb_exact.sel_anchor = Int32(0); cb_exact.cursor = cb_exact.len
        input.last_key = KEY_BACKSPACE
        @test code_buffer_handle_input!(cb_exact, input, true)
        @test cb_exact.len == Int32(0)
        @test code_buffer_undo!(cb_exact)
        @test code_buffer_string(cb_exact) == s_65535_pre * "Z"
        @test !code_buffer_undo!(cb_exact) # prior 1-byte insert was evicted cleanly
        @test code_buffer_redo!(cb_exact)
        @test cb_exact.len == Int32(0)
        @test length(cb_exact.history.slab) == 65536

        s_65536_pre = repeat("o", 65_536)
        cb_over = CodeBuffer(s_65536_pre)
        input.last_key = Int32(0); input.key_mod = MOD_NONE
        input_push_text!(input, "Z")
        @test code_buffer_handle_input!(cb_over, input, true)
        input.text_len = Int32(0)
        @test cb_over.len == Int32(65_537)
        cb_over.sel_anchor = Int32(0); cb_over.cursor = cb_over.len
        input.last_key = KEY_BACKSPACE
        @test code_buffer_handle_input!(cb_over, input, true)
        @test cb_over.len == Int32(0)
        @test !Strata.edit_history_can_undo(cb_over.history)
        @test !code_buffer_undo!(cb_over)
        @test cb_over.len == Int32(0)
        @test length(cb_over.history.slab) == 65536

        # 6. Large paste (> 64 KiB) & TextBuffer > 8 KiB edit clear history cleanly
        cb_paste = CodeBuffer("head\n")
        input.last_key = Int32(0); input.key_mod = MOD_NONE
        input_push_text!(input, "A")
        @test code_buffer_handle_input!(cb_paste, input, true)
        input.text_len = Int32(0)
        payload_70k = repeat("p", 70_000)
        if length(input.clipboard_buf) < 70_000
            resize!(input.clipboard_buf, 70_000)
        end
        @inbounds for i in 1:70_000
            input.clipboard_buf[i] = UInt8('p')
        end
        input.clipboard_len = Int32(70_000)
        input.last_key = KEY_V
        input.key_mod = MOD_CTRL
        @test code_buffer_handle_input!(cb_paste, input, true)
        @test code_buffer_string(cb_paste) == "head\nA" * payload_70k
        @test !Strata.edit_history_can_undo(cb_paste.history)
        @test !code_buffer_undo!(cb_paste)
        @test code_buffer_string(cb_paste) == "head\nA" * payload_70k
        @test length(cb_paste.history.slab) == 65536
        input.clipboard_len = Int32(0)
        input.last_key = Int32(0)
        input.key_mod = MOD_NONE

        tb_big = TextBuffer(repeat("a", 10_000))
        @test text_buffer_insert_bytes!(tb_big, UInt8['Z'], Int32(1))
        text_buffer_select_all!(tb_big)
        @test text_buffer_backspace!(tb_big)
        @test text_buffer_string(tb_big) == ""
        @test !Strata.edit_history_can_undo(tb_big.history)
        @test !text_buffer_undo!(tb_big)
        @test text_buffer_string(tb_big) == ""
        @test length(tb_big.history.slab) == 8192

        # Oversized paste via Ctrl+V into TextBuffer (both default 8 KiB and 64 KiB EditHistory)
        if length(input.clipboard_buf) < 70_000
            resize!(input.clipboard_buf, 70_000)
        end
        @inbounds for i in 1:70_000
            input.clipboard_buf[i] = UInt8('p')
        end
        tb_paste = TextBuffer("head:")
        @test text_buffer_insert_bytes!(tb_paste, UInt8['A'], Int32(1))
        input.clipboard_len = Int32(70_000)
        input.last_key = KEY_V
        input.key_mod = MOD_CTRL
        @test text_buffer_handle_input!(tb_paste, input)
        @test text_buffer_string(tb_paste) == "head:A" * payload_70k
        @test !Strata.edit_history_can_undo(tb_paste.history)
        @test !text_buffer_undo!(tb_paste)
        @test text_buffer_string(tb_paste) == "head:A" * payload_70k
        @test length(tb_paste.history.slab) == 8192

        tb_paste_64k = TextBuffer("head:")
        tb_paste_64k.history = EditHistory()
        @test length(tb_paste_64k.history.slab) == 65536
        @test text_buffer_insert_bytes!(tb_paste_64k, UInt8['A'], Int32(1))
        @test text_buffer_handle_input!(tb_paste_64k, input)
        @test text_buffer_string(tb_paste_64k) == "head:A" * payload_70k
        @test !Strata.edit_history_can_undo(tb_paste_64k.history)
        @test !text_buffer_undo!(tb_paste_64k)
        @test text_buffer_string(tb_paste_64k) == "head:A" * payload_70k
        @test length(tb_paste_64k.history.slab) == 65536
        input.clipboard_len = Int32(0)
        input.last_key = Int32(0)
        input.key_mod = MOD_NONE

        # 7. Direct _history_ensure_group_space! redo-tail truncation, eviction, and overflow
        h = EditHistory()
        big_30k = fill(UInt8('a'), 30_000)
        Strata.edit_history_record!(h, Strata.EDIT_OP_INSERT, Int32(0), big_30k, 0, 30_000, Int32(0), Int32(30_000))
        Strata.edit_history_record!(h, Strata.EDIT_OP_INSERT, Int32(30_000), big_30k, 0, 30_000, Int32(30_000), Int32(60_000))
        h.cursor = Int32(1)
        @test Strata._history_ensure_group_space!(h, 2, 40_000)
        @test h.count == Int32(0)
        @test length(h.slab) == 65536

        Strata.edit_history_record!(h, Strata.EDIT_OP_INSERT, Int32(0), big_30k, 0, 30_000, Int32(0), Int32(30_000))
        @test !Strata._history_ensure_group_space!(h, 2, 65_537)
        @test !Strata.edit_history_can_undo(h)
        @test h.count == Int32(0)
        @test h.slab_used == Int32(0)
        @test length(h.slab) == 65536

        # 8. Steady-state 0 B allocation on fixed 64 KiB slab
        function _steady_edit_undo_redo!(cb::CodeBuffer, inp::InputState)
            inp.last_key = Int32(0)
            inp.key_mod = MOD_NONE
            input_push_text!(inp, "q")
            code_buffer_handle_input!(cb, inp, true)
            inp.text_len = Int32(0)
            code_buffer_undo!(cb)
            code_buffer_redo!(cb)
            code_buffer_undo!(cb)
            return nothing
        end
        _steady_edit_undo_redo!(cb42, input)
        @test (@allocated _steady_edit_undo_redo!(cb42, input)) == 0
    end

    @testset "Issue #46: CodeEditor Replace/Replace All Int32 guard & buffer release" begin
        # 1. No retained process-global replacement scratch buffers
        @test !isdefined(Strata, :_CODE_REPLACE_SCRATCH)
        @test !isdefined(Strata, :_CODE_STR_SCRATCH_N)
        @test !isdefined(Strata, :_CODE_STR_SCRATCH_R)

        # 2. Exact Issue #46 repro: _code_replace_next_bytes! overflow rejected with no history entry
        cb = CodeBuffer("aaa foo bbb")
        cb.cursor = Int32(0)
        big_len = 2^31 + 16
        nfoo = Vector{UInt8}(codeunits("foo"))
        @test !Strata._code_replace_next_bytes!(cb, nfoo, 3, UInt8[], big_len)
        @test cb.history.count == Int32(0)
        @test cb.history.cursor == Int32(0)
        @test cb.history.slab_used == Int32(0)
        @test cb.cursor == Int32(0)
        @test cb.sel_anchor == Int32(-1)
        @test code_buffer_string(cb) == "aaa foo bbb"
        @test !code_buffer_undo!(cb)
        @test code_buffer_string(cb) == "aaa foo bbb"

        # 3. Exact typemax(Int32) + 1 boundary with prior history preserved
        @test code_buffer_replace_next!(cb, "aaa", "AAA")
        @test code_buffer_string(cb) == "AAA foo bbb"
        hist_cnt = cb.history.count
        cb.cursor = Int32(0)
        exact_over_rlen = Int(typemax(Int32)) - 7 # 11 - 3 + (typemax(Int32) - 7) == typemax(Int32) + 1
        @test !Strata._code_replace_next_bytes!(cb, nfoo, 3, UInt8[], exact_over_rlen)
        @test code_buffer_string(cb) == "AAA foo bbb"
        @test cb.cursor == Int32(0)
        @test cb.sel_anchor == Int32(-1)
        @test cb.history.count == hist_cnt
        @test code_buffer_undo!(cb)
        @test code_buffer_string(cb) == "aaa foo bbb"
        @test code_buffer_redo!(cb)
        @test code_buffer_string(cb) == "AAA foo bbb"

        # 4. Huge Int and negative rlen rejected cleanly in _code_replace_next_bytes!
        huge_len = div(typemax(Int), 4)
        @test !Strata._code_replace_next_bytes!(cb, nfoo, 3, UInt8[], huge_len)
        @test !Strata._code_replace_next_bytes!(cb, nfoo, 3, UInt8[], -1)
        @test code_buffer_string(cb) == "AAA foo bbb"
        @test cb.history.count == hist_cnt

        # 5. _code_replace_all_bytes! cumulative multi-match overflow (each single rlen <= typemax(Int32))
        cb_all = CodeBuffer("foo mid foo")
        cb_all.cursor = Int32(0)
        @test code_buffer_replace_next!(cb_all, "mid", "MID")
        @test code_buffer_string(cb_all) == "foo MID foo"
        all_hist_cnt = cb_all.history.count
        all_hist_cur = cb_all.history.cursor
        cb_all.cursor = Int32(2)
        rlen_half = (Int(typemax(Int32)) ÷ 2) + 16
        @test Strata._code_replace_all_bytes!(cb_all, nfoo, 3, UInt8[], rlen_half) == 0
        @test code_buffer_string(cb_all) == "foo MID foo"
        @test cb_all.cursor == Int32(2)
        @test cb_all.history.count == all_hist_cnt
        @test cb_all.history.cursor == all_hist_cur
        @test code_buffer_undo!(cb_all)
        @test code_buffer_string(cb_all) == "foo mid foo"
        @test code_buffer_redo!(cb_all)
        @test code_buffer_string(cb_all) == "foo MID foo"

        # Huge Int and negative rlen rejected cleanly in _code_replace_all_bytes!
        @test Strata._code_replace_all_bytes!(cb_all, nfoo, 3, UInt8[], huge_len) == 0
        @test Strata._code_replace_all_bytes!(cb_all, nfoo, 3, UInt8[], -1) == 0
        @test code_buffer_string(cb_all) == "foo MID foo"
        @test cb_all.history.count == all_hist_cnt

        # 6. Exact typemax(Int32) boundary ACCEPTED (without allocating 2 GiB) & typemax+1 REJECTED for all 3 guards
        tmax = Int(typemax(Int32))
        @test Strata._code_replace_len_fits(5, 5, tmax, 1)
        @test !Strata._code_replace_len_fits(5, 5, tmax + 1, 1)
        @test Strata._code_replace_len_fits(11, 3, tmax - 8, 1)
        @test !Strata._code_replace_len_fits(11, 3, tmax - 7, 1)
        @test Strata._code_replace_len_fits(tmax, 3, 3, 1)
        @test Strata._code_replace_len_fits(11, 3, 1_073_741_821, 2)
        @test !Strata._code_replace_len_fits(11, 3, 1_073_741_822, 2)

        cb_sp = CodeBuffer("hello")
        @test !Strata._code_splice_bytes!(cb_sp, 0, 5, UInt8[], big_len)
        @test !Strata._code_splice_bytes!(cb_sp, -1, 1, UInt8[], 0)
        @test !Strata._code_splice_bytes!(cb_sp, 0, 6, UInt8[], 0)
        rep_world6 = Vector{UInt8}(codeunits("WORLD!"))
        @test !Strata._code_splice_bytes!(cb_sp, 0, 5, rep_world6, 6; max_len = 5)
        @test code_buffer_string(cb_sp) == "hello"
        @test Strata._code_splice_bytes!(cb_sp, 0, 5, rep_world6, 6; max_len = 6)
        @test code_buffer_string(cb_sp) == "WORLD!"

        rep_wxyz = Vector{UInt8}(codeunits("WXYZ"))
        cb_rn_ex = CodeBuffer("aaa foo bbb")
        cb_rn_ex.cursor = Int32(0)
        @test !Strata._code_replace_next_bytes!(cb_rn_ex, nfoo, 3, rep_wxyz, 4; max_len = 11)
        @test code_buffer_string(cb_rn_ex) == "aaa foo bbb"
        @test cb_rn_ex.history.count == Int32(0)
        @test Strata._code_replace_next_bytes!(cb_rn_ex, nfoo, 3, rep_wxyz, 4; max_len = 12)
        @test code_buffer_string(cb_rn_ex) == "aaa WXYZ bbb"
        @test code_buffer_undo!(cb_rn_ex)
        @test code_buffer_string(cb_rn_ex) == "aaa foo bbb"

        cb_ra_ex = CodeBuffer("foo mid foo")
        @test Strata._code_replace_all_bytes!(cb_ra_ex, nfoo, 3, rep_wxyz, 4; max_len = 12) == 0
        @test code_buffer_string(cb_ra_ex) == "foo mid foo"
        @test cb_ra_ex.history.count == Int32(0)
        @test Strata._code_replace_all_bytes!(cb_ra_ex, nfoo, 3, rep_wxyz, 4; max_len = 13) == 2
        @test code_buffer_string(cb_ra_ex) == "WXYZ mid WXYZ"
        @test code_buffer_undo!(cb_ra_ex)
        @test code_buffer_string(cb_ra_ex) == "foo mid foo"
        nbar = Vector{UInt8}(codeunits("bar"))
        @test Strata._code_replace_all_bytes!(cb_ra_ex, nfoo, 3, nbar, 3; max_len = 11) == 2
        @test code_buffer_string(cb_ra_ex) == "bar mid bar"

        # _code_grown_cap: doubles below/at typemax(Int32)/2, resizes to exact new_len above it
        @test Strata._code_grown_cap(1024, 1500) == 2048
        @test Strata._code_grown_cap(div(tmax, 2), div(tmax, 2) + 1) == div(tmax, 2) * 2
        @test Strata._code_grown_cap(div(tmax, 2) + 1, 1_200_000_000) == 1_200_000_000

        h_ov = EditHistory()
        Strata.edit_history_record!(h_ov, Strata.EDIT_OP_INSERT, Int32(0), UInt8[0x61], 0, 1, Int32(0), Int32(1))
        @test h_ov.count == Int32(1)
        @test !Strata._code_prepare_replace_history!(h_ov, 2, tmax, 1)
        @test h_ov.count == Int32(0)
        @test h_ov.slab_used == Int32(0)

        # 6b. UTF-8 ("é", 2 bytes) typemax(Int32) boundary & overflow guards
        cb_u8 = CodeBuffer("café foo é")
        @test ncodeunits("café foo é") == 12
        ne_utf8 = Vector{UInt8}(codeunits("é"))
        ree_utf8 = Vector{UInt8}(codeunits("éé"))
        @test Strata._code_replace_len_fits(12, 2, tmax - 10, 1)
        @test !Strata._code_replace_len_fits(12, 2, tmax - 9, 1)
        @test Strata._code_replace_len_fits(12, 2, 1_073_741_819, 2)
        @test !Strata._code_replace_len_fits(12, 2, 1_073_741_820, 2)
        cb_u8.cursor = Int32(0)
        @test !Strata._code_replace_next_bytes!(cb_u8, ne_utf8, 2, UInt8[], tmax - 9)
        @test Strata._code_replace_all_bytes!(cb_u8, ne_utf8, 2, UInt8[], 1_073_741_820) == 0
        @test code_buffer_string(cb_u8) == "café foo é"
        @test cb_u8.history.count == Int32(0)
        @test !Strata._code_replace_next_bytes!(cb_u8, ne_utf8, 2, ree_utf8, 4; max_len = 13)
        @test Strata._code_replace_next_bytes!(cb_u8, ne_utf8, 2, ree_utf8, 4; max_len = 14)
        @test code_buffer_string(cb_u8) == "caféé foo é"
        @test code_buffer_undo!(cb_u8)
        @test code_buffer_string(cb_u8) == "café foo é"
        @test Strata._code_replace_all_bytes!(cb_u8, ne_utf8, 2, ree_utf8, 4; max_len = 15) == 0
        @test Strata._code_replace_all_bytes!(cb_u8, ne_utf8, 2, ree_utf8, 4; max_len = 16) == 2
        @test code_buffer_string(cb_u8) == "caféé foo éé"
        @test code_buffer_undo!(cb_u8)
        @test code_buffer_string(cb_u8) == "café foo é"
        @test code_buffer_redo!(cb_u8)
        @test code_buffer_string(cb_u8) == "caféé foo éé"

        # 7. Large in-place Replace All (400 KB grow -> shrink -> empty) clears undo & retains no globals
        cb_big = CodeBuffer(repeat("a", 50_000))
        cb_big.cursor = Int32(0)
        @test code_buffer_replace_next!(cb_big, "a", "Z")
        @test cb_big.history.count > Int32(0)
        @test Strata.edit_history_can_undo(cb_big.history)
        @test code_buffer_replace_all!(cb_big, "Z", "a") == 1
        @test code_buffer_replace_all!(cb_big, "a", "BBBBBBBB") == 50_000
        @test code_buffer_string(cb_big) == repeat("BBBBBBBB", 50_000)
        @test cb_big.history.count == Int32(0)
        @test cb_big.history.cursor == Int32(0)
        @test cb_big.history.slab_used == Int32(0)
        @test !Strata.edit_history_can_undo(cb_big.history)
        @test !code_buffer_undo!(cb_big)
        @test length(cb_big.history.slab) == 65536
        @test code_buffer_replace_all!(cb_big, "BBBBBBBB", "a") == 50_000
        @test code_buffer_string(cb_big) == repeat("a", 50_000)
        @test code_buffer_replace_all!(cb_big, "a", "") == 50_000
        @test code_buffer_string(cb_big) == ""
        @test !isdefined(Strata, :_CODE_REPLACE_SCRATCH)

        # 8. Steady-state 0 B allocation for _code_replace_all_bytes! on pre-sized >4096 B buffer
        cb_ss = CodeBuffer(repeat("ab", 5000); capacity = 32768)
        nb_ab = Vector{UInt8}(codeunits("ab"))
        rb_cd = Vector{UInt8}(codeunits("cde"))
        rb_ab = Vector{UInt8}(codeunits("ab"))
        function _steady_replace_all!(c::CodeBuffer, na::Vector{UInt8}, rc::Vector{UInt8}, ra::Vector{UInt8})
            Strata._code_replace_all_bytes!(c, na, 2, rc, 3)
            Strata._code_replace_all_bytes!(c, rc, 3, ra, 2)
            return nothing
        end
        _steady_replace_all!(cb_ss, nb_ab, rb_cd, rb_ab)
        @test (@allocated _steady_replace_all!(cb_ss, nb_ab, rb_cd, rb_ab)) == 0

        # 9. Greedy left-to-right overlapping-prefix growing Replace All + Undo/Redo
        cb_ov = CodeBuffer("xaaayaaaz")
        cb_ov.cursor = Int32(2)
        @test code_buffer_replace_all!(cb_ov, "aa", "BBBB") == 2
        @test code_buffer_string(cb_ov) == "xBBBBayBBBBaz"
        @test cb_ov.cursor == Int32(11)
        @test code_buffer_undo!(cb_ov)
        @test code_buffer_string(cb_ov) == "xaaayaaaz"
        @test cb_ov.cursor == Int32(2)
        @test code_buffer_redo!(cb_ov)
        @test code_buffer_string(cb_ov) == "xBBBBayBBBBaz"
        @test cb_ov.cursor == Int32(11)

        # 10. Multi-line Replace All inserting/removing newlines updates line_count & line_col
        cb_ml = CodeBuffer("a;b;c")
        @test cb_ml.line_count == Int32(1)
        @test code_buffer_replace_all!(cb_ml, ";", "\n") == 2
        @test cb_ml.line_count == Int32(3)
        @test code_buffer_line_col(cb_ml) == (Int32(3), Int32(1))
        @test code_buffer_undo!(cb_ml)
        @test cb_ml.line_count == Int32(1)
        @test code_buffer_string(cb_ml) == "a;b;c"
        @test code_buffer_redo!(cb_ml)
        @test cb_ml.line_count == Int32(3)
        @test code_buffer_string(cb_ml) == "a\nb\nc"

        # 11. Same-length, shrinking, empty (partial & full), case-insensitive, single/no match, empty needle, Replace Next
        cb_m = CodeBuffer("xfooyfooz")
        @test code_buffer_replace_all!(cb_m, "foo", "bar") == 2
        @test code_buffer_string(cb_m) == "xbarybarz"
        @test code_buffer_undo!(cb_m)
        @test code_buffer_string(cb_m) == "xfooyfooz"

        @test code_buffer_replace_all!(cb_m, "foo", "q") == 2
        @test code_buffer_string(cb_m) == "xqyqz"
        @test code_buffer_undo!(cb_m)
        @test code_buffer_string(cb_m) == "xfooyfooz"

        @test code_buffer_replace_all!(cb_m, "foo", "") == 2
        @test code_buffer_string(cb_m) == "xyz"
        @test code_buffer_undo!(cb_m)
        @test code_buffer_string(cb_m) == "xfooyfooz"

        cb_full = CodeBuffer("foofoo")
        @test code_buffer_replace_all!(cb_full, "foo", "") == 2
        @test code_buffer_string(cb_full) == ""
        @test code_buffer_undo!(cb_full)
        @test code_buffer_string(cb_full) == "foofoo"
        @test code_buffer_redo!(cb_full)
        @test code_buffer_string(cb_full) == ""

        cb_ci = CodeBuffer("Foo fOo")
        @test code_buffer_replace_all!(cb_ci, "FOO", "x"; case_sensitive = false) == 2
        @test code_buffer_string(cb_ci) == "x x"
        @test code_buffer_undo!(cb_ci)
        @test code_buffer_string(cb_ci) == "Foo fOo"

        cb_one = CodeBuffer("a")
        @test code_buffer_replace_all!(cb_one, "a", "hello") == 1
        @test code_buffer_string(cb_one) == "hello"
        @test code_buffer_replace_all!(cb_one, "nope", "x") == 0
        @test code_buffer_replace_all!(cb_one, "", "x") == 0
        @test !code_buffer_replace_next!(cb_one, "", "x")

        # Replace Next wrap-around + empty replacement undo/redo
        cb_rn2 = CodeBuffer("one two one")
        cb_rn2.cursor = Int32(5)
        @test code_buffer_replace_next!(cb_rn2, "one", "1")
        @test code_buffer_string(cb_rn2) == "one two 1"
        @test code_buffer_replace_next!(cb_rn2, "one", "")
        @test code_buffer_string(cb_rn2) == " two 1"
        @test code_buffer_undo!(cb_rn2)
        @test code_buffer_string(cb_rn2) == "one two 1"
        @test code_buffer_undo!(cb_rn2)
        @test code_buffer_string(cb_rn2) == "one two one"
        @test code_buffer_redo!(cb_rn2)
        @test code_buffer_string(cb_rn2) == "one two 1"
    end

    @testset "Issue #79: Programmatic CodeBuffer replacement clears undo/redo history" begin
        function _cb79_type!(cb::CodeBuffer, txt::String)
            inp = InputState()
            input_push_text!(inp, txt)
            @test code_buffer_handle_input!(cb, inp, true)
            return nothing
        end
        function _cb79_ctrl_z!(cb::CodeBuffer)::Bool
            inp = InputState()
            inp.last_key = KEY_Z
            inp.key_mod = MOD_CTRL
            return code_buffer_handle_input!(cb, inp, true)
        end
        function _cb79_primed()::CodeBuffer
            cb = CodeBuffer("abc")
            _cb79_type!(cb, "XYZ")
            _cb79_type!(cb, "123")
            @test code_buffer_string(cb) == "abcXYZ123"
            @test code_buffer_undo!(cb)
            @test Strata.edit_history_can_undo(cb.history)
            @test Strata.edit_history_can_redo(cb.history)
            return cb
        end
        function _cb79_check_cleared!(cb::CodeBuffer, expect::String)
            @test !Strata.edit_history_can_undo(cb.history)
            @test !Strata.edit_history_can_redo(cb.history)
            @test cb.history.count == Int32(0)
            @test cb.history.cursor == Int32(0)
            @test cb.history.slab_used == Int32(0)
            @test !code_buffer_undo!(cb)
            @test code_buffer_string(cb) == expect
            @test !_cb79_ctrl_z!(cb)
            @test code_buffer_string(cb) == expect
            @test !code_buffer_redo!(cb)
            @test code_buffer_string(cb) == expect
            # new user edits after the replacement still undo normally
            cb.cursor = cb.len
            _cb79_type!(cb, "!")
            @test code_buffer_string(cb) == expect * "!"
            @test code_buffer_undo!(cb)
            @test code_buffer_string(cb) == expect
        end

        # Exact issue repro: edit, replace programmatically, Ctrl+Z must not corrupt the text
        cb_repro = CodeBuffer("abc")
        _cb79_type!(cb_repro, "XYZ")
        @test Strata.edit_history_can_undo(cb_repro.history)
        code_buffer_set!(cb_repro, "completely different text")
        @test code_buffer_string(cb_repro) == "completely different text"
        @test !_cb79_ctrl_z!(cb_repro)
        @test code_buffer_string(cb_repro) == "completely different text"

        cb_set = _cb79_primed()
        code_buffer_set!(cb_set, "completely different text")
        _cb79_check_cleared!(cb_set, "completely different text")

        cb_keep = _cb79_primed()
        cb_keep.scroll_y = 24.0f0
        code_buffer_replace_keep_view!(cb_keep, "completely different text")
        @test cb_keep.scroll_y == 24.0f0
        _cb79_check_cleared!(cb_keep, "completely different text")
    end

    @testset "Context menu captures UP/DOWN/LEFT/RIGHT/RETURN from focused code editor" begin
        cb_ctx = CodeBuffer("line1\nline2\nline3")
        inp_ctx = InputState()
        ui_ctx = UIContext(atlas, inp_ctx)
        list_ctx = DrawList(8192)
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        er = widget_rect(ui_ctx, widget_id("ce_main"))
        # Focus editor and select "line1"
        inp_ctx.mouse_x = er.x + 40.0f0; inp_ctx.mouse_y = er.y + 15.0f0; inp_ctx.mouse_clicked = true
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        reset_frame_input!(inp_ctx)
        @test is_focused(ui_ctx, widget_id("ce_main"))
        cb_ctx.sel_anchor = Int32(0)
        cb_ctx.cursor = Int32(5)

        # Open context menu via right-click; next frame has menu_keys_captured = true
        inp_ctx.mouse_x = er.x + 40.0f0; inp_ctx.mouse_y = er.y + 15.0f0; inp_ctx.mouse_right_clicked = true
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        reset_frame_input!(inp_ctx)
        @test ui_ctx.overlays.ctx_menu_emitted

        # KEY_DOWN twice (Cut -> Copy), plus KEY_LEFT/KEY_RIGHT must NOT edit or move cursor
        inp_ctx.last_key = KEY_DOWN
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        @test cb_ctx.cursor == Int32(5)
        inp_ctx.last_key = KEY_DOWN
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        @test cb_ctx.cursor == Int32(5)
        inp_ctx.last_key = KEY_LEFT
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        @test cb_ctx.cursor == Int32(5)
        inp_ctx.last_key = KEY_RIGHT
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        @test cb_ctx.cursor == Int32(5)
        @test code_buffer_string(cb_ctx) == "line1\nline2\nline3"

        # KEY_RETURN activates Copy and does NOT insert a newline
        inp_ctx.last_key = KEY_RETURN
        @test !_render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        reset_frame_input!(inp_ctx)
        @test cb_ctx.cursor == Int32(5)
        @test code_buffer_string(cb_ctx) == "line1\nline2\nline3"
        @test inp_ctx.clipboard_len == Int32(5)
        @test String(inp_ctx.clipboard_buf[1:5]) == "line1"
        @test !ui_ctx.overlays.ctx_menu_emitted

        # Once context menu is closed, KEY_DOWN moves the editor cursor again
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        inp_ctx.last_key = KEY_DOWN
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        @test cb_ctx.cursor > Int32(5)

        # Note 7: Right-click + KEY_DOWN/KEY_RETURN in the SAME frame -> buffer & cursor unchanged
        cb_ctx.sel_anchor = Int32(0)
        cb_ctx.cursor = Int32(5)
        inp_ctx.mouse_x = er.x + 40.0f0; inp_ctx.mouse_y = er.y + 15.0f0
        inp_ctx.mouse_right_clicked = true
        inp_ctx.last_key = KEY_DOWN
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        reset_frame_input!(inp_ctx)
        @test cb_ctx.cursor == Int32(5)
        @test code_buffer_string(cb_ctx) == "line1\nline2\nline3"
        @test ui_ctx.overlays.ctx_menu_emitted

        # Close menu via Escape, then test right-click + KEY_RETURN in the SAME frame
        inp_ctx.last_key = KEY_ESCAPE
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        reset_frame_input!(inp_ctx)
        @test !ui_ctx.overlays.ctx_menu_emitted

        inp_ctx.mouse_x = er.x + 40.0f0; inp_ctx.mouse_y = er.y + 15.0f0
        inp_ctx.mouse_right_clicked = true
        inp_ctx.last_key = KEY_RETURN
        @test !_render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        reset_frame_input!(inp_ctx)
        @test cb_ctx.cursor == Int32(5)
        @test code_buffer_string(cb_ctx) == "line1\nline2\nline3"
        @test ui_ctx.overlays.ctx_menu_emitted

        # CR5 Note 1: Right-click OUTSIDE editor (opens NO menu) + KEY_DOWN/KEY_RETURN
        # in the SAME frame must still reach the focused editor
        inp_ctx.last_key = KEY_ESCAPE
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        reset_frame_input!(inp_ctx)
        @test !ui_ctx.overlays.ctx_menu_emitted

        inp_ctx.mouse_x = er.x + er.w + 20.0f0; inp_ctx.mouse_y = er.y + er.h + 20.0f0
        inp_ctx.mouse_right_clicked = true
        inp_ctx.last_key = KEY_DOWN
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        reset_frame_input!(inp_ctx)
        @test !ui_ctx.overlays.ctx_menu_emitted
        @test cb_ctx.cursor > Int32(5)

        cb_ctx.cursor = Int32(5)
        inp_ctx.mouse_x = er.x + er.w + 20.0f0; inp_ctx.mouse_y = er.y + er.h + 20.0f0
        inp_ctx.mouse_right_clicked = true
        inp_ctx.last_key = KEY_RETURN
        _render_code_editor_test!(list_ctx, ui_ctx, cb_ctx, SYNTAX_JULIA)
        reset_frame_input!(inp_ctx)
        @test !ui_ctx.overlays.ctx_menu_emitted
        @test code_buffer_string(cb_ctx) == "line1\n\nline2\nline3"
    end

    if @isdefined(assert_zero_dynamic_dispatch)
        @testset "Zero dynamic dispatch (code_typed)" begin
            assert_zero_dynamic_dispatch(code_buffer_rebuild_lines!, (CodeBuffer,))
            assert_zero_dynamic_dispatch(code_buffer_set!, (CodeBuffer, String))
            assert_zero_dynamic_dispatch(code_buffer_replace_keep_view!, (CodeBuffer, String))
            assert_zero_dynamic_dispatch(code_buffer_line_col, (CodeBuffer,))
            assert_zero_dynamic_dispatch(code_buffer_handle_input!, (CodeBuffer, InputState, Bool))
            assert_zero_dynamic_dispatch(ui_text_area!, (UIContext, WidgetID, CodeBuffer))
            assert_zero_dynamic_dispatch(Strata._emit_text_area!, (DrawList, Strata.LayoutBuffer, Strata.LayoutNode, UIContext))
            assert_zero_dynamic_dispatch(ui_code_editor!, (UIContext, WidgetID, CodeBuffer))
            assert_zero_dynamic_dispatch(draw_sdf_bytes_range!, (DrawList, SDFFontAtlas, Float32, Float32, Vector{UInt8}, Int, Int, Float32, ColorRGBA))
            assert_zero_dynamic_dispatch(measure_bytes_range_width, (SDFFontAtlas, Vector{UInt8}, Int, Int, Float32))
            assert_zero_dynamic_dispatch(Strata.edit_history_record!, (EditHistory, UInt8, Int32, Vector{UInt8}, Int, Int, Int32, Int32))
            assert_zero_dynamic_dispatch(Strata._history_ensure_group_space!, (EditHistory, Int, Int))
            assert_zero_dynamic_dispatch(Strata._history_evict_until_space!, (typeof(Strata._history_evict_half!), EditHistory, Int, Int))
            assert_zero_dynamic_dispatch(Strata._code_grown_cap, (Int, Int))
            assert_zero_dynamic_dispatch(Strata._code_replace_len_fits, (Int, Int, Int, Int))
            assert_zero_dynamic_dispatch(Strata._code_splice_bytes!, (CodeBuffer, Int, Int, Vector{UInt8}, Int))
            assert_zero_dynamic_dispatch(Strata._code_replace_next_bytes!, (CodeBuffer, Vector{UInt8}, Int, Vector{UInt8}, Int))
            assert_zero_dynamic_dispatch(Strata._code_replace_all_bytes!, (CodeBuffer, Vector{UInt8}, Int, Vector{UInt8}, Int))
            assert_zero_dynamic_dispatch(code_buffer_replace_next!, (CodeBuffer, String, String))
            assert_zero_dynamic_dispatch(code_buffer_replace_all!, (CodeBuffer, String, String))
            assert_zero_dynamic_dispatch(code_buffer_undo!, (CodeBuffer,))
            assert_zero_dynamic_dispatch(code_buffer_redo!, (CodeBuffer,))
        end
    end
end

@testset "Plain multiline field" begin
    input = InputState()
    ui = UIContext(empty_sdf_atlas(), input)
    list = DrawList(4096)
    cb = CodeBuffer("aβ")
    id = widget_id("notes")
    function notes!(key=Int32(0), mods=MOD_NONE; locked=false, disabled=false)
        input.last_key = key
        input.key_mod = mods
        reset!(list)
        begin_frame!(ui, Rect(0f0,0f0,300f0,220f0), 0.016f0)
        begin_vstack!(ui)
        begin_disabled!(ui, disabled)
        changed = ui_text_area!(ui, id, cb; height = 76f0, placeholder = "Notes", read_only = locked)
        end_disabled!(ui)
        ui_button!(ui, widget_id("save"), "Save")
        end_container!(ui)
        end_frame!(ui, list)
        return changed
    end
    notes!()
    @test !notes!(KEY_TAB)
    @test is_focused(ui, id)
    @test !notes!(KEY_LEFT)
    @test notes!(KEY_RETURN)
    @test code_buffer_string(cb) == "a\nβ"
    data = codeunits("café\n東京")
    copyto!(input.clipboard_buf, data)
    input.clipboard_len = Int32(length(data))
    @test notes!(KEY_V, MOD_CTRL)
    @test code_buffer_string(cb) == "a\ncafé\n東京β"
    @test code_buffer_line_col(cb) == (3,3)
    @test !notes!(KEY_TAB)
    @test is_focused(ui, widget_id("save"))
    @test !notes!(KEY_TAB, MOD_SHIFT)
    @test code_buffer_string(cb) == "a\ncafé\n東京β"
    @test !notes!(KEY_LEFT, MOD_SHIFT)
    @test !notes!(KEY_C, MOD_CTRL; locked = true)
    @test String(input.clipboard_buf[1:input.clipboard_len]) == "京"
    @test !notes!(KEY_DELETE; locked = true)
    @test !notes!(KEY_RETURN; disabled = true)
    @test !notes!(KEY_F, MOD_CTRL) && !cb.find_open
    @test notes!(KEY_DELETE)
    @test code_buffer_string(cb) == "a\ncafé\n東β"
    @test notes!(KEY_Z, MOD_CTRL)
    @test code_buffer_string(cb) == "a\ncafé\n東京β"
    for _ in 1:10
        notes!(KEY_RETURN)
    end
    @test cb.scroll_y > 0
    caret, focused = ui_caret_rect(ui)
    r = widget_rect(ui, id)
    @test focused && r.y <= caret.y <= r.y + r.h - caret.h
    @test (@allocated notes!()) == 0
    notes!(KEY_A, MOD_CTRL)
    notes!(KEY_BACKSPACE)
    @test cb.len == 0 && cb.scroll_y == 0
    @test !notes!()
    @test (@allocated notes!()) == 0
    code_buffer_set!(cb, "one\ntwo")
    input.mouse_x = r.x + 10f0
    input.mouse_y = r.y + 8f0 + 1.35f0 * ui.theme.font_md
    input.mouse_clicked = true
    notes!()
    @test code_buffer_line_col(cb) == (2,1)
    input.mouse_clicked = false
    @test notes!(KEY_RETURN)
    @test code_buffer_string(cb) == "one\n\ntwo"
    code_buffer_set!(cb, repeat("β", 80))
    notes!(KEY_END)
    long_caret, focused = ui_caret_rect(ui)
    @test focused && long_caret.x + long_caret.w <= r.x + r.w
    notes!(KEY_HOME)
    @test ui_caret_rect(ui)[1].x ≈ r.x + 10f0
    input.text_buf[1] = UInt8('a')
    input.text_len = Int32(1)
    notes!()
    @test (@allocated notes!()) == 0
    @test startswith(code_buffer_string(cb), "aaβ")
end
