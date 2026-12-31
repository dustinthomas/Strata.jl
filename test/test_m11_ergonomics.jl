using Test
using Strata

@testset "M11-S6: EditHistory Undo/Redo + Find, 2D Scroll, Resizable Table & Keyboard Nav" begin
    # 1. TextBuffer Undo/Redo + 0 B
    tb = TextBuffer("hello")
    inp = InputState()
    txt = UInt8[' ', 'w', 'o', 'r', 'l', 'd']
    @test text_buffer_insert_bytes!(tb, txt, Int32(6)) == true
    @test text_buffer_string(tb) == "hello world"
    @test text_buffer_undo!(tb) == true
    @test text_buffer_string(tb) == "hello"
    @test text_buffer_redo!(tb) == true
    @test text_buffer_string(tb) == "hello world"

    inp.key_mod = MOD_CTRL
    inp.last_key = KEY_Z
    @test text_buffer_handle_input!(tb, inp) == true
    @test text_buffer_string(tb) == "hello"
    inp.last_key = KEY_Y
    @test text_buffer_handle_input!(tb, inp) == true
    @test text_buffer_string(tb) == "hello world"

    function tb_edit_cycle!(b::TextBuffer, s::Vector{UInt8})
        text_buffer_insert_bytes!(b, s, Int32(1))
        text_buffer_undo!(b)
        text_buffer_redo!(b)
        text_buffer_backspace!(b)
        text_buffer_undo!(b)
        return nothing
    end
    tb_edit_cycle!(tb, txt)
    @test (@allocated tb_edit_cycle!(tb, txt)) == 0

    # 2. CodeBuffer Undo/Redo + Find + 0 B
    cb = CodeBuffer("alpha\nbeta\ngamma\nbeta2")
    inp.key_mod = UInt16(0); inp.last_key = Int32(0)
    inp.text_len = Int32(1); inp.text_buf[1] = UInt8('!')
    @test code_buffer_handle_input!(cb, inp, true) == true
    @test endswith(code_buffer_string(cb), "beta2!")
    inp.text_len = Int32(0)
    @test code_buffer_undo!(cb) == true
    @test endswith(code_buffer_string(cb), "beta2")
    @test code_buffer_redo!(cb) == true
    @test endswith(code_buffer_string(cb), "beta2!")
    @test code_buffer_undo!(cb) == true

    cb.cursor = Int32(0)
    @test code_buffer_find_next!(cb, "beta") == true
    @test cb.sel_anchor == Int32(6)
    @test cb.cursor == Int32(10)
    @test code_buffer_find_next!(cb, "beta") == true
    @test cb.sel_anchor == Int32(17)
    @test code_buffer_find_next!(cb, "missing_xyz") == false
    cb.cursor = Int32(0)
    @test code_buffer_find_next!(cb, "BETA"; case_sensitive = false) == true
    @test cb.sel_anchor == Int32(6)
    @test (@allocated code_buffer_find_next!(cb, "beta")) == 0

    # 3. 2D ScrollArea + Resizable Table Columns + Menu/Tree Keyboard Nav
    atlas = empty_sdf_atlas()
    ui = UIContext(atlas, inp)
    list = DrawList(4096)
    cols = [TableColumn("Name"; width = 120.0f0), TableColumn("Val"; width = 80.0f0)]
    row_cells = ["Row", "1.0"]
    tst = TableState()
    menu_act = Ref(false)

    function render_ergo!()
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
        begin_menu_bar!(ui)
        if begin_menu!(ui, widget_id("m11_m"), "File")
            ui_menu_item!(ui, widget_id("m11_mi1"), "Open") && (menu_act[] = true)
            end_menu!(ui)
        end
        end_menu_bar!(ui)
        begin_scroll!(ui, widget_id("m11_s2d"); height = 100.0f0, content_height = 300.0f0, content_width = 1200.0f0, horizontal = true)
        ui_spacer!(ui; min_px = 40.0f0)
        end_scroll!(ui)
        vis = begin_table!(ui, widget_id("m11_tbl"), tst, cols, 5; height = 160.0f0)
        for r in vis
            table_row!(ui, widget_id("m11_tbl"), tst, r, row_cells, cols)
        end
        end_table!(ui, 5, vis)
        end_frame!(ui, list)
    end
    render_ergo!()
    render_ergo!()
    @test length(tst.col_widths) == 2
    @test tst.col_widths[1] == 120.0f0

    # Shift + wheel horizontal scroll
    sr = widget_rect(ui, widget_id("m11_s2d"))
    inp.mouse_x = sr.x + 20.0f0; inp.mouse_y = sr.y + 20.0f0
    inp.key_mod = MOD_SHIFT; inp.wheel_y = -1.0f0
    render_ergo!()
    inp.wheel_y = 0.0f0; inp.key_mod = UInt16(0)
    s_slot = state_find_slot(ui.store, widget_id("m11_s2d"))
    @test s_slot > Int32(0) && ui.store.entries[s_slot].scroll_x > 0.0f0

    # Table column divider drag
    push_id!(ui, Int32(widget_id("m11_tbl").raw & 0x7fffffff))
    push_id!(ui, 1)
    hr = widget_rect(ui, Strata._scoped_id(ui, widget_id("tbl_hdr")))
    pop_id!(ui); pop_id!(ui)
    @test hr.w > 0.0f0
    inp.mouse_x = hr.x + hr.w
    inp.mouse_y = hr.y + hr.h * 0.5f0
    inp.mouse_clicked = true; inp.mouse_down = true
    render_ergo!()
    @test ui_cursor(ui) == CURSOR_HRESIZE
    inp.mouse_clicked = false; inp.mouse_x += 30.0f0
    render_ergo!()
    @test isapprox(tst.col_widths[1], 150.0f0; atol = 1.0f0)
    inp.mouse_down = false
    render_ergo!()
    @test (@allocated render_ergo!()) == 0

    # 4. Keyboard navigation: Tree (Enter/Right/Left), Menu (Down/Return), Dropdown (Down/Escape)
    tree_open_res = Ref(false)
    dd_sel = Ref(Int32(1))
    dd_opts = ["One", "Two", "Three"]
    function render_kb!()
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
        begin_menu_bar!(ui)
        if begin_menu!(ui, widget_id("kb_m"), "File")
            ui_menu_item!(ui, widget_id("kb_mi1"), "Open") && (menu_act[] = true)
            ui_menu_item!(ui, widget_id("kb_mi2"), "Save") && (menu_act[] = true)
            end_menu!(ui)
        end
        end_menu_bar!(ui)
        begin_vstack!(ui; gap = 6.0f0)
        op, _ = begin_tree_node!(ui, widget_id("kb_tree"), "Root"; default_open = false)
        tree_open_res[] = op
        op && end_tree_node!(ui)
        dd_sel[] = ui_dropdown!(ui, widget_id("kb_dd"), dd_sel[], dd_opts)
        end_container!(ui)
        end_frame!(ui, list)
    end
    render_kb!()
    request_focus!(ui, widget_id("kb_tree"))
    render_kb!()
    inp.last_key = KEY_RETURN
    render_kb!()
    @test tree_open_res[] == true
    inp.last_key = KEY_LEFT
    render_kb!()
    @test tree_open_res[] == false
    inp.last_key = KEY_RIGHT
    render_kb!()
    @test tree_open_res[] == true

    # Open menu -> KEY_DOWN -> KEY_RETURN
    ui.overlays.menu_bar_open_id = widget_id("kb_m")
    inp.last_key = KEY_DOWN
    render_kb!()
    inp.last_key = KEY_RETURN
    render_kb!()
    @test menu_act[] == true
    @test ui.overlays.menu_bar_open_id == WIDGET_ID_NONE

    # Open dropdown -> KEY_DOWN -> KEY_ESCAPE
    request_focus!(ui, widget_id("kb_dd"))
    inp.last_key = KEY_RETURN
    render_kb!()
    inp.last_key = KEY_DOWN
    render_kb!()
    @test dd_sel[] == Int32(2)
    inp.last_key = KEY_ESCAPE
    render_kb!()
    inp.last_key = Int32(0)
end


@testset "EditHistory _history_evict_half!" begin
    record!(h, kind, pos, data, cb, ca) = Strata.edit_history_record!(
        h, kind, Int32(pos), Vector{UInt8}(data), 0, ncodeunits(data), Int32(cb), Int32(ca)
    )
    slab_bytes(h, n = Int(h.slab_used)) = String(h.slab[1:n])
    function fill_independent!(h, n; start_char = 'a')
        for i in 1:n
            ch = string(Char(Int(start_char) + i - 1))
            record!(h, Strata.EDIT_OP_INSERT, i - 1, ch, i - 1, i)
        end
        return h
    end

    @testset "empty and single-op histories clear" begin
        h = EditHistory(; op_cap = 16, slab_cap = 256)
        Strata._history_evict_half!(h)
        @test h.count == Int32(0)
        @test h.cursor == Int32(0)
        @test h.slab_used == Int32(0)

        fill_independent!(h, 1)
        @test h.count == Int32(1)
        @test h.slab_used == Int32(1)
        @test slab_bytes(h) == "a"
        Strata._history_evict_half!(h)
        @test h.count == Int32(0)
        @test h.cursor == Int32(0)
        @test h.slab_used == Int32(0)
    end

    @testset "evicts oldest half, compacts slab, preserves kept ops" begin
        h = EditHistory(; op_cap = 16, slab_cap = 256)
        fill_independent!(h, 16)
        @test h.count == Int32(16)
        @test h.cursor == Int32(16)
        @test h.slab_used == Int32(16)
        @test slab_bytes(h) == "abcdefghijklmnop"

        Strata._history_evict_half!(h)

        @test h.count == Int32(8)
        @test h.cursor == Int32(8)
        @test h.slab_used == Int32(8)
        @test slab_bytes(h) == "ijklmnop"
        @test !Strata.edit_history_can_redo(h)
        @test Strata.edit_history_can_undo(h)
        for i in 1:8
            op = h.ops[i]
            @test op.kind == Strata.EDIT_OP_INSERT
            @test op.pos == Int32(7 + i)          # original positions 8:15
            @test op.slab_off == Int32(i - 1)
            @test op.len == Int32(1)
            @test op.cursor_before == Int32(7 + i)
            @test op.cursor_after == Int32(8 + i)
        end

        # Odd count: 5 ops drop 2, keep the last 3, including a multi-byte payload.
        h2 = EditHistory(; op_cap = 16, slab_cap = 256)
        record!(h2, Strata.EDIT_OP_INSERT, 0, "ww", 0, 2)
        record!(h2, Strata.EDIT_OP_INSERT, 2, "xx", 2, 4)
        record!(h2, Strata.EDIT_OP_INSERT, 4, "yy", 4, 6)
        record!(h2, Strata.EDIT_OP_INSERT, 6, "zz", 6, 8)
        record!(h2, Strata.EDIT_OP_DELETE, 0, "QQ", 8, 6)
        @test h2.count == Int32(5)
        @test h2.slab_used == Int32(10)
        @test slab_bytes(h2) == "wwxxyyzzQQ"
        Strata._history_evict_half!(h2)
        @test h2.count == Int32(3)
        @test h2.cursor == Int32(3)
        @test h2.slab_used == Int32(6)
        @test slab_bytes(h2) == "yyzzQQ"
        @test h2.ops[1].kind == Strata.EDIT_OP_INSERT && h2.ops[1].pos == Int32(4) && h2.ops[1].slab_off == Int32(0)
        @test h2.ops[2].kind == Strata.EDIT_OP_INSERT && h2.ops[2].pos == Int32(6) && h2.ops[2].slab_off == Int32(2)
        @test h2.ops[3].kind == Strata.EDIT_OP_DELETE && h2.ops[3].pos == Int32(0) && h2.ops[3].slab_off == Int32(4)
        @test h2.ops[3].cursor_before == Int32(8) && h2.ops[3].cursor_after == Int32(6)
    end

    @testset "cursor in the evicted half resets to 0 and redo remains" begin
        h = EditHistory(; op_cap = 16, slab_cap = 256)
        fill_independent!(h, 16)
        h.cursor = Int32(3)   # inside the half that will be dropped
        Strata._history_evict_half!(h)
        @test h.count == Int32(8)
        @test h.cursor == Int32(0)
        @test !Strata.edit_history_can_undo(h)
        @test Strata.edit_history_can_redo(h)
        @test slab_bytes(h) == "ijklmnop"
    end

    @testset "does not split a continuation group at the midpoint" begin
        # 16 ops; ops 8-10 are one undo group (8 starts, 9-10 have EDIT_OP_CONT).
        # Midpoint drop would be 8, which would start keeping at op 9 (a CONT).
        # Eviction must extend drop through the group and keep ops 11-16 intact.
        h = EditHistory(; op_cap = 16, slab_cap = 256)
        fill_independent!(h, 7; start_char = 'a')
        record!(h, Strata.EDIT_OP_DELETE, 0, "ABC", 7, 4)                          # op 8, group start
        record!(h, Strata.EDIT_OP_INSERT | Strata.EDIT_OP_CONT, 0, "XY", 4, 6)     # op 9
        record!(h, Strata.EDIT_OP_INSERT | Strata.EDIT_OP_CONT, 2, "Z", 6, 7)      # op 10
        for i in 11:16
            ch = string(Char(Int('A') + i - 11))
            record!(h, Strata.EDIT_OP_INSERT, 10 + i, ch, 10 + i, 11 + i)
        end
        @test h.count == Int32(16)
        @test (h.ops[8].kind & Strata.EDIT_OP_CONT) == 0x00
        @test (h.ops[9].kind & Strata.EDIT_OP_CONT) != 0x00
        @test (h.ops[10].kind & Strata.EDIT_OP_CONT) != 0x00

        Strata._history_evict_half!(h)

        @test h.count == Int32(6)
        @test h.cursor == Int32(6)
        @test h.slab_used == Int32(6)
        @test slab_bytes(h) == "ABCDEF"
        # First kept op must be a group start, not a CONT leftover from a split group.
        @test (h.ops[1].kind & Strata.EDIT_OP_CONT) == 0x00
        @test h.ops[1].kind == Strata.EDIT_OP_INSERT
        @test h.ops[1].pos == Int32(21)
        @test h.ops[1].slab_off == Int32(0)
        for i in 2:6
            @test (h.ops[i].kind & Strata.EDIT_OP_CONT) == 0x00
            @test h.ops[i].slab_off == Int32(i - 1)
        end
    end

    @testset "clears the ring when a continuation group covers the remainder" begin
        # Two-op group: dropping half would leave only the CONT tail, so the
        # whole history is discarded rather than splitting the group.
        h = EditHistory(; op_cap = 16, slab_cap = 256)
        record!(h, Strata.EDIT_OP_DELETE, 0, "old", 3, 0)
        record!(h, Strata.EDIT_OP_INSERT | Strata.EDIT_OP_CONT, 0, "new!", 0, 4)
        @test h.count == Int32(2)
        Strata._history_evict_half!(h)
        @test h.count == Int32(0)
        @test h.cursor == Int32(0)
        @test h.slab_used == Int32(0)

        # Four-op group: midpoint plus CONT walk reaches the end, so clear.
        h = EditHistory(; op_cap = 16, slab_cap = 256)
        record!(h, Strata.EDIT_OP_DELETE, 0, "wxyz", 4, 0)
        record!(h, Strata.EDIT_OP_INSERT | Strata.EDIT_OP_CONT, 0, "a", 0, 1)
        record!(h, Strata.EDIT_OP_INSERT | Strata.EDIT_OP_CONT, 1, "b", 1, 2)
        record!(h, Strata.EDIT_OP_INSERT | Strata.EDIT_OP_CONT, 2, "c", 2, 3)
        @test h.count == Int32(4)
        Strata._history_evict_half!(h)
        @test h.count == Int32(0)
        @test h.cursor == Int32(0)
        @test h.slab_used == Int32(0)
    end

    @testset "full ring of one continuation group clears before the next record" begin
        # count == length(ops). The CONT walk must stop on `drop < cnt`.
        # `drop <= cnt` reads ops[count + 1] and throws instead of clearing.
        h = EditHistory(; op_cap = 16, slab_cap = 256)
        record!(h, Strata.EDIT_OP_INSERT, 0, "a", 0, 1)
        for _ in 1:15
            record!(h, Strata.EDIT_OP_INSERT | Strata.EDIT_OP_CONT, 0, "b", 0, 1)
        end
        @test h.count == Int32(16)
        @test length(h.ops) == 16
        record!(h, Strata.EDIT_OP_INSERT, 0, "c", 0, 1)
        @test h.count == Int32(1)
        @test h.slab_used == Int32(1)
    end

    @testset "edit_history_record! evicts when the slab is full" begin
        h = EditHistory(; op_cap = 32, slab_cap = 256)
        payload = "ABCDEFGHIJKLMNOP"   # 16 bytes; 16 ops fill the 256-byte slab
        for i in 1:16
            off = (i - 1) * 16
            record!(h, Strata.EDIT_OP_INSERT, off, payload, off, off + 16)
        end
        @test h.count == Int32(16)
        @test h.slab_used == Int32(256)
        record!(h, Strata.EDIT_OP_INSERT, 256, payload, 256, 272)
        # Evict 8 ops (128 bytes), then append the new 16-byte payload.
        @test h.count == Int32(9)
        @test h.cursor == Int32(9)
        @test h.slab_used == Int32(144)
        @test slab_bytes(h, 128) == payload^8
        @test slab_bytes(h) == payload^8 * payload
        @test h.ops[1].slab_off == Int32(0)
        @test h.ops[9].slab_off == Int32(128)
        @test h.ops[9].pos == Int32(256)
        @test h.ops[9].len == Int32(16)
    end

    @testset "TextBuffer undo stops at evicted history and redo is consistent" begin
        # TextBuffer history cap is 128 ops. The 129th independent insert evicts
        # the oldest 64, so undo can only walk back to the state after those 64.
        alphabet(n) = String(UInt8['a' + UInt8((i - 1) % 26) for i in 1:n])
        tb = TextBuffer("")
        for i in 1:129
            ch = UInt8['a' + UInt8((i - 1) % 26)]
            @test text_buffer_insert_bytes!(tb, ch, Int32(1))
        end
        @test text_buffer_string(tb) == alphabet(129)
        @test tb.history.count == Int32(65)    # 64 kept + the 129th insert
        @test tb.history.cursor == Int32(65)
        @test slab_bytes(tb.history) == alphabet(129)[65:129]

        for _ in 1:65
            @test text_buffer_undo!(tb)
        end
        @test text_buffer_string(tb) == alphabet(64)
        @test tb.history.cursor == Int32(0)
        @test text_buffer_undo!(tb) == false
        @test text_buffer_string(tb) == alphabet(64)

        for _ in 1:65
            @test text_buffer_redo!(tb)
        end
        @test text_buffer_string(tb) == alphabet(129)
        @test text_buffer_redo!(tb) == false
        @test text_buffer_string(tb) == alphabet(129)
    end

    @testset "eviction loop progress guard (#75)" begin
        # 1. Bounded-timeout subprocess with broken _history_evict_half!
        #    Without the progress guard, edit_history_record! spins forever on a full slab.
        proj_dir = normpath(joinpath(@__DIR__, ".."))
        child_script = """
        using Strata
        # Warm up on a throwaway history before breaking eviction
        warm_h = EditHistory(; op_cap = 16, slab_cap = 256)
        warm_p = fill(UInt8('w'), 16)
        for i in 1:17
            Strata.edit_history_record!(warm_h, Strata.EDIT_OP_INSERT, Int32(0), warm_p, 0, 16, Int32(0), Int32(16))
        end
        Strata._history_ensure_group_space!(warm_h, 1, 16)

        evict_calls = Ref(0)
        @eval Strata function _history_evict_half!(h::EditHistory)::Nothing
            \$evict_calls[] += 1
            # First call is a no-op. A later call clears so a missing guard cannot spin.
            if \$evict_calls[] > 1
                edit_history_clear!(h)
            end
            return nothing
        end
        println(stdout, "READY")
        flush(stdout)

        function expect_evict_once(fail_code, thunk)
            evict_calls[] = 0
            err = try
                thunk()
                nothing
            catch e
                e
            end
            if !(err isa ErrorException && occursin("EditHistory eviction made no progress", err.msg) && evict_calls[] == 1)
                println(stderr, "Check ", fail_code, " failed: ", repr(err), " calls=", evict_calls[])
                exit(fail_code)
            end
            return nothing
        end

        p16 = fill(UInt8('a'), 16)
        h_slab = EditHistory(; op_cap = 32, slab_cap = 256)
        for i in 1:16
            off = Int32((i - 1) * 16)
            Strata.edit_history_record!(h_slab, Strata.EDIT_OP_INSERT, off, p16, 0, 16, off, off + Int32(16))
        end
        expect_evict_once(2, () -> Strata.edit_history_record!(h_slab, Strata.EDIT_OP_INSERT, Int32(256), p16, 0, 16, Int32(256), Int32(272)))

        h_ops = EditHistory(; op_cap = 16, slab_cap = 256)
        p1 = UInt8[0x61]
        for i in 1:16
            Strata.edit_history_record!(h_ops, Strata.EDIT_OP_INSERT, Int32(i - 1), p1, 0, 1, Int32(i - 1), Int32(i))
        end
        expect_evict_once(3, () -> Strata.edit_history_record!(h_ops, Strata.EDIT_OP_INSERT, Int32(16), p1, 0, 1, Int32(16), Int32(17)))

        expect_evict_once(4, () -> Strata._history_ensure_group_space!(h_slab, 1, 16))
        exit(0)
        """
        jcmd = Base.julia_cmd()
        parts = String[jcmd.exec[1]]
        for a in jcmd.exec[2:end]
            (startswith(a, "--startup-file") || startswith(a, "--project") ||
             startswith(a, "--code-coverage") || startswith(a, "--warn-overwrite")) && continue
            push!(parts, a)
        end
        append!(parts, ["--startup-file=no", "--project=$proj_dir", "--code-coverage=none", "--warn-overwrite=no", "-e", child_script])
        cmd = Cmd(parts)
        out_pipe = Pipe()
        err_pipe = Pipe()
        proc = run(pipeline(cmd; stdout = out_pipe, stderr = err_pipe); wait = false)
        close(out_pipe.in)
        close(err_pipe.in)

        ready = false
        timed_out = false
        err_text = ""
        try
            ready_task = @async begin
                while !eof(out_pipe)
                    ln = readline(out_pipe)
                    ln == "READY" && return true
                end
                return false
            end
            err_task = @async read(err_pipe, String)
            t_start = time()
            while !istaskdone(ready_task) && (time() - t_start) < 120.0
                sleep(0.02)
            end
            if istaskdone(ready_task)
                ready = fetch(ready_task)
            end
            if ready
                t_wait = time()
                while process_running(proc) && (time() - t_wait) < 3.0
                    sleep(0.02)
                end
                if process_running(proc)
                    timed_out = true
                    kill(proc, Base.SIGKILL)
                end
            elseif process_running(proc)
                timed_out = true
                kill(proc, Base.SIGKILL)
            end
            wait(proc)
            err_text = fetch(err_task)
        finally
            close(out_pipe)
            close(err_pipe)
        end
        if !timed_out && !success(proc) && !isempty(err_text)
            println(stderr, "Subprocess stderr:\n", err_text)
        end
        @test ready
        @test !timed_out
        @test success(proc)

        # 2. In-process guard tests with 1-shot spy eviction functions (instant, no hang on mutant)
        function make_oneshot(mutator)
            calls = Ref(0)
            return calls, function (eh::EditHistory)
                calls[] += 1
                if calls[] == 1
                    mutator(eh)
                else
                    Strata.edit_history_clear!(eh)
                end
                return nothing
            end
        end
        function full_slab_history()
            eh = EditHistory(; op_cap = 32, slab_cap = 256)
            p16_str = "xxxxxxxxxxxxxxxx"
            for i in 1:16
                off = (i - 1) * 16
                record!(eh, Strata.EDIT_OP_INSERT, off, p16_str, off, off + 16)
            end
            return eh
        end

        for (label, mutator) in (
            ("no-op eviction", eh -> nothing),
            ("count grows while slab shrinks", eh -> (eh.count += Int32(1); eh.slab_used -= Int32(16))),
            ("slab grows while count shrinks", eh -> (eh.count -= Int32(1); eh.slab_used += Int32(16))),
            ("negative count", eh -> (eh.count = Int32(-1); eh.slab_used -= Int32(16))),
            ("negative slab_used", eh -> (eh.count -= Int32(1); eh.slab_used = Int32(-1))),
        )
            eh = full_slab_history()
            calls, spy = make_oneshot(mutator)
            @test_throws "EditHistory eviction made no progress" Strata._history_evict_until_space!(spy, eh, 1, 16)
            @test calls[] == 1
        end

        # In-process one-shot. edit_history_record! and _history_ensure_group_space!
        # must call _history_evict_half! exactly once. invokelatest sees the override
        # from inside this testset; the subprocess above is not the killer.
        begin
            wire_calls = Ref(0)
            @eval Strata function _history_evict_half!(h::EditHistory)::Nothing
                $wire_calls[] += 1
                if $wire_calls[] > 1
                    edit_history_clear!(h)
                end
                return nothing
            end
            function assert_wired!(thunk)
                wire_calls[] = 0
                err = try
                    Base.invokelatest(thunk)
                    nothing
                catch e
                    e
                end
                msg = err isa ErrorException ? err.msg : ""
                @test err isa ErrorException
                @test occursin("EditHistory eviction made no progress", msg)
                @test wire_calls[] == 1
                return nothing
            end
            try
                h_wire_slab = full_slab_history()
                p_wire = fill(UInt8('a'), 16)
                assert_wired!(() -> Strata.edit_history_record!(
                    h_wire_slab, Strata.EDIT_OP_INSERT, Int32(256), p_wire, 0, 16, Int32(256), Int32(272)))

                h_wire_ops = EditHistory(; op_cap = 16, slab_cap = 256)
                p_one = UInt8[0x61]
                for i in 1:16
                    Strata.edit_history_record!(h_wire_ops, Strata.EDIT_OP_INSERT, Int32(i - 1), p_one, 0, 1, Int32(i - 1), Int32(i))
                end
                assert_wired!(() -> Strata.edit_history_record!(
                    h_wire_ops, Strata.EDIT_OP_INSERT, Int32(16), p_one, 0, 1, Int32(16), Int32(17)))

                h_wire_ens = full_slab_history()
                assert_wired!(() -> Strata._history_ensure_group_space!(h_wire_ens, 1, 16))
            finally
                path = normpath(joinpath(@__DIR__, "..", "src", "ui_state.jl"))
                lines = readlines(path)
                start = findfirst(l -> startswith(lstrip(l), "function _history_evict_half!"), lines)
                finish = findnext(==("end"), lines, start + 1)
                Core.eval(Strata, Meta.parse(join(lines[start:finish], "\n")))
            end
        end

        # Valid progress when only slab_used shrinks (count == 0, slab_used == 256 -> cleared to (0, 0))
        h_only_slab = EditHistory(; op_cap = 16, slab_cap = 256)
        h_only_slab.slab_used = Int32(256)
        Strata._history_evict_until_space!(Strata._history_evict_half!, h_only_slab, 1, 16)
        @test h_only_slab.count == Int32(0)
        @test h_only_slab.slab_used == Int32(0)

        # Valid progress when only count shrinks (need_ops = 1, need_bytes = 0)
        h_only_cnt = EditHistory(; op_cap = 16, slab_cap = 256)
        fill_independent!(h_only_cnt, 16)
        calls_cnt, spy_cnt = make_oneshot(eh -> (eh.count = Int32(8)))
        Strata._history_evict_until_space!(spy_cnt, h_only_cnt, 1, 0)
        @test calls_cnt[] == 1
        @test h_only_cnt.count == Int32(8)
        @test h_only_cnt.slab_used == Int32(16)

        # Exact boundary fits without eviction
        h_fit = EditHistory(; op_cap = 16, slab_cap = 256)
        fill_independent!(h_fit, 15)
        record!(h_fit, Strata.EDIT_OP_INSERT, 15, "p", 15, 16)
        @test h_fit.count == Int32(16)
        @test h_fit.slab_used == Int32(16)

        h_sfit = EditHistory(; op_cap = 32, slab_cap = 256)
        p16 = fill(UInt8('z'), 16)
        for i in 1:15
            Strata.edit_history_record!(h_sfit, Strata.EDIT_OP_INSERT, Int32((i - 1) * 16), p16, 0, 16, Int32(0), Int32(16))
        end
        Strata.edit_history_record!(h_sfit, Strata.EDIT_OP_INSERT, Int32(240), p16, 0, 16, Int32(0), Int32(16))
        @test h_sfit.count == Int32(16)
        @test h_sfit.slab_used == Int32(256)

        # len == 0 is a no-op; isempty(h.ops) clears and returns nothing
        Strata.edit_history_record!(h_sfit, Strata.EDIT_OP_INSERT, Int32(0), p16, 0, 0, Int32(0), Int32(0))
        @test h_sfit.count == Int32(16)
        @test h_sfit.slab_used == Int32(256)
        h_empty_ops = EditHistory(Strata.EditOp[], Vector{UInt8}(undef, 256), Int32(0), Int32(0), Int32(0))
        h_empty_ops.slab_used = Int32(10)
        Strata.edit_history_record!(h_empty_ops, Strata.EDIT_OP_INSERT, Int32(0), p16, 0, 1, Int32(0), Int32(1))
        @test h_empty_ops.slab_used == Int32(0)

        # _history_ensure_group_space! exact cap boundaries and redo-tail truncation
        h_grp = EditHistory(; op_cap = 16, slab_cap = 256)
        @test Strata._history_ensure_group_space!(h_grp, length(h_grp.ops), 1)
        @test !Strata._history_ensure_group_space!(h_grp, length(h_grp.ops) + 1, 1)
        @test Strata._history_ensure_group_space!(h_grp, 1, length(h_grp.slab))
        @test !Strata._history_ensure_group_space!(h_grp, 1, length(h_grp.slab) + 1)

        fill_independent!(h_grp, 4)
        h_grp.cursor = Int32(0)
        @test Strata._history_ensure_group_space!(h_grp, 1, 1)
        @test h_grp.count == Int32(0)
        @test h_grp.slab_used == Int32(0)

        fill_independent!(h_grp, 4)
        h_grp.cursor = Int32(1)
        @test Strata._history_ensure_group_space!(h_grp, 1, 1)
        @test h_grp.count == Int32(1)
        @test h_grp.slab_used == Int32(1)

        # 3. Zero-allocation steady-state check including eviction
        function _steady_record_evict!(eh::EditHistory, buf::Vector{UInt8})
            for i in 1:20
                Strata.edit_history_record!(eh, Strata.EDIT_OP_INSERT, Int32(0), buf, 0, 16, Int32(0), Int32(16))
            end
            return nothing
        end
        h_alloc = EditHistory(; op_cap = 32, slab_cap = 256)
        _steady_record_evict!(h_alloc, p16)
        _steady_record_evict!(h_alloc, p16)
        @test (@allocated _steady_record_evict!(h_alloc, p16)) == 0
    end

    @testset "P1-B: Button & Badge Variants, Sizes, Leading Icons & Default Visual Identity (0 B)" begin
        b_atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        b_ui = UIContext(b_atlas, InputState())
        b_list = DrawList(4096)

        # Default visual identity: VARIANT_PRIMARY + SIZE_MD + ICON_NONE matches explicit legacy defaults
        function _btn_default!(u::UIContext, l::DrawList)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
            ui_button!(u, widget_id("def_btn"), "Apply")
            ui_badge!(u, "OK")
            end_frame!(u, l)
        end
        function _btn_legacy!(u::UIContext, l::DrawList)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
            ui_button!(u, widget_id("def_btn"), "Apply";
                       min_w = 96.0f0, height = 36.0f0, font_size = u.theme.font_md,
                       bg = u.theme.accent, bg_hover = u.theme.accent_hover,
                       bg_active = u.theme.accent_active, border = u.theme.border_focus)
            ui_badge!(u, "OK"; color = u.theme.accent, size_px = max(u.theme.font_sm - 2.0f0, 11.0f0))
            end_frame!(u, l)
        end
        b_list2 = DrawList(4096)
        b_ui2 = UIContext(b_atlas, InputState())
        _btn_default!(b_ui, b_list)
        _btn_legacy!(b_ui2, b_list2)
        @test b_list.count == b_list2.count
        @test b_list.commands[1:b_list.count] == b_list2.commands[1:b_list2.count]

        # 7 variants x 4 sizes + icons at 0 B
        function _btn_matrix!(u::UIContext, l::DrawList)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
            begin_vstack!(u; gap = 4.0f0)
            for v in instances(ControlVariant)
                begin_hstack!(u; gap = 6.0f0, align = ALIGN_START)
                for s in instances(ControlSize)
                    bid = WidgetID(UInt64(1000) + UInt64(UInt8(v)) * UInt64(10) + UInt64(UInt8(s)))
                    ui_button!(u, bid, "Btn"; variant = v, size = s, icon = s == SIZE_MD ? ICON_SAVE : ICON_NONE)
                end
                ui_badge!(u, "Tag"; variant = v, size = SIZE_SM, icon = ICON_CHECK)
                end_container!(u)
            end
            end_container!(u)
            end_frame!(u, l)
            return nothing
        end
        _btn_matrix!(b_ui, b_list)
        _btn_matrix!(b_ui, b_list)
        @test (@allocated _btn_matrix!(b_ui, b_list)) == 0
        @test b_list.count > Int32(0)

        # Measurement with icon & size heights match _resolve_control_metrics
        r_no_icon = widget_rect(b_ui, WidgetID(UInt64(1000) + UInt64(UInt8(SIZE_SM))))
        r_icon = widget_rect(b_ui, WidgetID(UInt64(1000) + UInt64(UInt8(SIZE_MD))))
        @test r_icon.h == 36.0f0
        @test r_no_icon.h == 28.0f0
        @test r_icon.w > r_no_icon.w
    end

    @testset "P1-D: Per-Element TextAlign Across Widgets & Zero-Alloc" begin
        @test isbitstype(TextAlign) && sizeof(TextAlign) == 2
        @test isbitstype(TextAlignH) && sizeof(TextAlignH) == 1
        @test isbitstype(TextAlignV) && sizeof(TextAlignV) == 1

        ta_atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        ta_inp = InputState()
        ta_ui = UIContext(ta_atlas, ta_inp)
        ta_list = DrawList(4096)

        # Helper to find min/max glyph x,y in a DrawList
        function _glyph_bounds(l::DrawList)
            x0 = Inf32; y0 = Inf32; x1 = -Inf32; y1 = -Inf32; cnt = 0
            @inbounds for i in 1:Int(l.count)
                c = l.commands[i]
                if c.kind == Strata.CMD_SDF_GLYPH
                    cnt += 1
                    x0 = min(x0, c.p0); y0 = min(y0, c.p1)
                    x1 = max(x1, c.p0 + c.p2); y1 = max(y1, c.p1 + c.p3)
                end
            end
            return (cnt, x0, y0, x1, y1)
        end

        # All 9 H x V combinations on ui_button! verify monotonic glyph coordinates
        xs = Float32[]
        ys = Float32[]
        for v in (TEXT_VALIGN_TOP, TEXT_VALIGN_CENTER, TEXT_VALIGN_BOTTOM)
            for h in (TEXT_ALIGN_START, TEXT_ALIGN_CENTER, TEXT_ALIGN_END)
                ta = TextAlign(h, v)
                reset!(ta_list)
                begin_frame!(ta_ui, Rect(0.0f0, 0.0f0, 220.0f0, 60.0f0), 0.016f0)
                ui_button!(ta_ui, widget_id("ta_btn"), "Hi"; min_w = 220.0f0, height = 60.0f0, icon = ICON_PLAY, text_align = ta)
                end_frame!(ta_ui, ta_list)
                cnt, gx0, gy0, _, _ = _glyph_bounds(ta_list)
                @test cnt >= 2
                v == TEXT_VALIGN_TOP && push!(xs, gx0)
                h == TEXT_ALIGN_START && push!(ys, gy0)
            end
        end
        @test xs[1] < xs[2] < xs[3]
        @test ys[1] < ys[2] < ys[3]

        # ui_text_input! right-aligned click-to-cursor and caret offset + overflow fallback
        tb_ta = TextBuffer("ABCD")
        function _ti_frame!(u::UIContext, l::DrawList, buf::TextBuffer, ta::TextAlign)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 240.0f0, 44.0f0), 0.016f0)
            ui_text_input!(u, widget_id("ta_ti"), buf; width = 240.0f0, height = 44.0f0, text_align = ta)
            end_frame!(u, l)
        end
        _ti_frame!(ta_ui, ta_list, tb_ta, TEXT_END)
        _, ex0, _, _, _ = _glyph_bounds(ta_list)
        _ti_frame!(ta_ui, ta_list, tb_ta, TEXT_START)
        _, sx0, _, _, _ = _glyph_bounds(ta_list)
        @test ex0 > sx0 + 40.0f0

        # Click near start of box in TEXT_END -> cursor moves to 0 (not end)
        ta_inp.mouse_x = 12.0f0; ta_inp.mouse_y = 20.0f0; ta_inp.mouse_clicked = true
        _ti_frame!(ta_ui, ta_list, tb_ta, TEXT_END)
        ta_inp.mouse_clicked = false
        @test tb_ta.cursor == Int32(0)

        # Click near right edge in TEXT_END -> cursor moves to end (4)
        ta_inp.mouse_x = 228.0f0; ta_inp.mouse_y = 20.0f0; ta_inp.mouse_clicked = true
        _ti_frame!(ta_ui, ta_list, tb_ta, TEXT_END)
        ta_inp.mouse_clicked = false
        @test tb_ta.cursor == Int32(4)

        # Overflow falls back to START (dx == 0)
        tb_long = TextBuffer("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        _ti_frame!(ta_ui, ta_list, tb_long, TEXT_END)
        _, ox0, _, _, _ = _glyph_bounds(ta_list)
        _ti_frame!(ta_ui, ta_list, tb_long, TEXT_START)
        _, oxs, _, _, _ = _glyph_bounds(ta_list)
        @test isapprox(ox0, oxs; atol = 0.5f0)

        # All widgets with text_align at 0 B
        cb_st = ComboBoxState()
        dd_opts = ["Alpha", "Beta", "Gamma"]
        ta_cols = [TableColumn("K"; width = 100.0f0, align = ALIGN_END), TableColumn("V"; width = 100.0f0, align = ALIGN_CENTER)]
        ta_row = ["100", "OK"]
        ta_tst = TableState()
        function _all_ta_frame!(u::UIContext, l::DrawList)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 600.0f0, 480.0f0), 0.016f0)
            begin_vstack!(u; gap = 4.0f0)
            ui_label!(u, "Centered"; weight = 1.0f0, text_align = TEXT_CENTER)
            ui_text_wrapped!(u, "Wrapped right aligned text"; width = 220.0f0, text_align = TEXT_END)
            ui_button!(u, widget_id("ta_b2"), "Go"; icon = ICON_PLAY, text_align = TEXT_END)
            ui_icon_button!(u, widget_id("ta_ib2"), ICON_SAVE, "Save"; min_w = 140.0f0, text_align = TEXT_END)
            ui_badge!(u, "Tag"; icon = ICON_CHECK, text_align = TEXT_START)
            ui_text_input!(u, widget_id("ta_ti2"), tb_ta; text_align = TEXT_CENTER)
            ui_dropdown!(u, widget_id("ta_dd"), Int32(1), dd_opts; text_align = TEXT_END)
            ui_combobox!(u, widget_id("ta_cb"), cb_st, dd_opts, Int32(1); text_align = TEXT_CENTER)
            begin_form!(u; label_width = 110.0f0)
            begin_form_row!(u, "Port:"; label_align = TEXT_END)
            ui_label!(u, "8080")
            end_form_row!(u)
            end_form!(u)
            vis = begin_table!(u, widget_id("ta_tbl"), ta_tst, ta_cols, 1; height = 70.0f0)
            for r in vis
                table_row!(u, widget_id("ta_tbl"), ta_tst, r, ta_row, ta_cols; text_align = TEXT_END)
            end
            end_table!(u, 1, vis)
            end_container!(u)
            end_frame!(u, l)
            return nothing
        end
        _all_ta_frame!(ta_ui, ta_list)
        _all_ta_frame!(ta_ui, ta_list)
        @test (@allocated _all_ta_frame!(ta_ui, ta_list)) == 0
    end

    @testset "CR Blocking Fixes: Default-Arg Regression Pinning (Explicit Numbers)" begin
        reg_atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        reg_inp = InputState()
        reg_ui = UIContext(reg_atlas, reg_inp)
        reg_list = DrawList(4096)

        # 1. Menu-bar button stays centered (x = r.x + 14, not r.x + 4)
        reset!(reg_list)
        begin_frame!(reg_ui, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
        begin_menu_bar!(reg_ui)
        begin_menu!(reg_ui, widget_id("reg_m"), "File") && end_menu!(reg_ui)
        end_menu_bar!(reg_ui)
        end_frame!(reg_ui, reg_list)
        mr = widget_rect(reg_ui, widget_id("reg_m"))
        tw_file = measure_text_width(reg_atlas, "File", reg_ui.theme.font_sm)
        m_gx0 = Inf32
        @inbounds for i in 1:Int(reg_list.count)
            c = reg_list.commands[i]
            c.kind == Strata.CMD_SDF_GLYPH && (m_gx0 = min(m_gx0, c.p0))
        end
        expected_gx = mr.x + max((mr.w - tw_file) * 0.5f0, 4.0f0)
        @test abs(m_gx0 - expected_gx) < 2.0f0
        @test m_gx0 > mr.x + 8.0f0

        # 2. Default ui_label! in stretched HStack beside 36px button stays top-aligned (y at r.y, not +6.125px)
        reset!(reg_list)
        begin_frame!(reg_ui, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
        begin_hstack!(reg_ui; gap = 8.0f0)
        ui_label!(reg_ui, "Top")
        ui_button!(reg_ui, widget_id("reg_hb"), "Go")
        end_container!(reg_ui)
        end_frame!(reg_ui, reg_list)
        # First glyph of "Top" vs a lone label at same y=0
        top_gy0 = Inf32
        @inbounds for i in 1:Int(reg_list.count)
            c = reg_list.commands[i]
            if c.kind == Strata.CMD_SDF_GLYPH
                top_gy0 = c.p1
                break
            end
        end
        reset!(reg_list)
        begin_frame!(reg_ui, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
        ui_label!(reg_ui, "Top")
        end_frame!(reg_ui, reg_list)
        lone_gy0 = Inf32
        @inbounds for i in 1:Int(reg_list.count)
            c = reg_list.commands[i]
            if c.kind == Strata.CMD_SDF_GLYPH
                lone_gy0 = c.p1
                break
            end
        end
        @test isapprox(top_gy0, lone_gy0; atol = 0.01f0)

        # 3. Slider settled radii (rest=7, hover=8, focus=8) & stroke (accent vs border_focus) + RangeSlider radius=7
        function _sld_step!(u::UIContext, l::DrawList, dt::Float32)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), dt)
            ui_slider!(u, widget_id("reg_sld"), "S", 0.5f0, 0.0f0, 1.0f0)
            ui_range_slider!(u, widget_id("reg_rsld"), 0.2f0, 0.8f0, 0.0f0, 1.0f0)
            end_frame!(u, l)
        end
        function _circle_radii_and_strokes(l::DrawList)
            out = Tuple{Float32, ColorRGBA}[]
            @inbounds for i in 1:Int(l.count)
                c = l.commands[i]
                if c.kind == Strata.CMD_STROKE_CIRCLE
                    push!(out, (c.p2, c.color))
                end
            end
            return out
        end
        reset_frame_input!(reg_inp)
        reg_inp.mouse_x = -10.0f0; reg_inp.mouse_y = -10.0f0
        clear_focus!(reg_ui)
        for _ in 1:40; _sld_step!(reg_ui, reg_list, 0.05f0); end
        cs_rest = _circle_radii_and_strokes(reg_list)
        @test cs_rest[1] == (7.0f0, reg_ui.theme.accent)
        @test cs_rest[2][1] == 7.0f0 && cs_rest[3][1] == 7.0f0

        sr = widget_rect(reg_ui, widget_id("reg_sld"))
        reg_inp.mouse_x = sr.x + sr.w * 0.5f0; reg_inp.mouse_y = sr.y + sr.h * 0.5f0
        for _ in 1:40; _sld_step!(reg_ui, reg_list, 0.05f0); end
        cs_hov = _circle_radii_and_strokes(reg_list)
        @test cs_hov[1] == (8.0f0, reg_ui.theme.accent)

        # Range slider hovered stays radius 7
        rsr = widget_rect(reg_ui, widget_id("reg_rsld"))
        reg_inp.mouse_x = rsr.x + rsr.w * 0.5f0; reg_inp.mouse_y = rsr.y + rsr.h * 0.5f0
        for _ in 1:40; _sld_step!(reg_ui, reg_list, 0.05f0); end
        cs_rhov = _circle_radii_and_strokes(reg_list)
        @test cs_rhov[2][1] == 7.0f0 && cs_rhov[3][1] == 7.0f0

        # Slider focused without hover: radius 8 and stroke border_focus
        reg_inp.mouse_x = -10.0f0; reg_inp.mouse_y = -10.0f0
        request_focus!(reg_ui, widget_id("reg_sld"))
        for _ in 1:40; _sld_step!(reg_ui, reg_list, 0.05f0); end
        cs_foc = _circle_radii_and_strokes(reg_list)
        @test cs_foc[1] == (8.0f0, reg_ui.theme.border_focus)

        # 4. Empty+placeholder text_input with TEXT_END hit-test & TEXT_TOP_START caret y
        tb_empty = TextBuffer("")
        reset_frame_input!(reg_inp)
        reg_inp.mouse_x = -10.0f0; reg_inp.mouse_y = -10.0f0
        clear_focus!(reg_ui)
        function _ti_empty!(u::UIContext, l::DrawList, ta::TextAlign)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 240.0f0, 60.0f0), 0.016f0)
            ui_text_input!(u, widget_id("reg_ti_e"), tb_empty; placeholder = "Search...", width = 240.0f0, height = 60.0f0, text_align = ta)
            end_frame!(u, l)
        end
        _ti_empty!(reg_ui, reg_list, TEXT_END)
        @test reg_ui.hot_id == WIDGET_ID_NONE
        # Check placeholder dx matches _text_input_dx
        pw = measure_text_width(reg_atlas, "Search...", reg_ui.theme.font_md)
        dx_exp = (240.0f0 - 20.0f0) - pw
        @test isapprox(Strata._text_input_dx(reg_atlas, tb_empty, "Search...", 220.0f0, reg_ui.theme.font_md, TEXT_ALIGN_END), dx_exp; atol = 0.01f0)

        # TEXT_TOP_START caret y follows top alignment (y < r.y + 6)
        tb_top = TextBuffer("Hi")
        request_focus!(reg_ui, widget_id("reg_ti_t"))
        reset!(reg_list)
        begin_frame!(reg_ui, Rect(0.0f0, 0.0f0, 240.0f0, 60.0f0), 0.016f0)
        ui_text_input!(reg_ui, widget_id("reg_ti_t"), tb_top; width = 240.0f0, height = 60.0f0, text_align = TEXT_TOP_START)
        end_frame!(reg_ui, reg_list)
        cr, foc_c = ui_caret_rect(reg_ui)
        @test foc_c && cr.y < 6.0f0
    end

    @testset "P3-C: Slider Ticks, Step Snapping & Vertical Sliders" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(4096)

        function _count_lines(l::DrawList)
            c = 0
            @inbounds for i in 1:Int(l.count)
                l.commands[i].kind == Strata.CMD_STROKE_LINE && (c += 1)
            end
            return c
        end
        function _collect_lines(l::DrawList)
            out = Tuple{Float32, Float32, Float32, Float32, ColorRGBA}[]
            @inbounds for i in 1:Int(l.count)
                cmd = l.commands[i]
                cmd.kind == Strata.CMD_STROKE_LINE && push!(out, (cmd.p0, cmd.p1, cmd.p2, cmd.p3, cmd.color))
            end
            return out
        end

        # 1. Step snapping via mouse drag (dividing span, non-dividing span, step > span, invalid step, plain frame)
        function _run_h_slider!(v::Float32, lo::Float32, hi::Float32; step::Float32 = 0.0f0, ticks::Int32 = Int32(0), disabled::Bool = false)
            reset!(list)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
            disabled && begin_disabled!(ui, true)
            res = ui_slider!(ui, widget_id("p3c_hs"), "Gain", v, lo, hi; width = 200.0f0, step = step, ticks = ticks)
            disabled && end_disabled!(ui)
            end_frame!(ui, list)
            return res
        end

        # Plain frame does not re-snap unsnapped caller value
        reset_frame_input!(inp)
        clear_focus!(ui)
        @test _run_h_slider!(0.33f0, 0.0f0, 1.0f0; step = 0.1f0) == 0.33f0
        sr = widget_rect(ui, widget_id("p3c_hs"))
        @test sr.w >= 200.0f0

        # Dividing span [0, 100], step = 10
        val = 0.0f0
        for frac in (0.14f0, 0.26f0, 0.74f0, 0.98f0)
            inp.mouse_x = sr.x + sr.w * frac
            inp.mouse_y = sr.y + sr.h * 0.5f0
            inp.mouse_clicked = true; inp.mouse_down = true
            val = _run_h_slider!(val, 0.0f0, 100.0f0; step = 10.0f0)
            inp.mouse_clicked = false; inp.mouse_down = false
            _run_h_slider!(val, 0.0f0, 100.0f0; step = 10.0f0)
            @test isapprox(val, round(frac * 10.0f0) * 10.0f0; atol = 1.0f-4)
        end

        # Non-dividing span [0, 1], step = 0.3 -> {0.0, 0.3, 0.6, 0.9, 1.0}
        inp.mouse_x = sr.x + sr.w * 0.28f0
        inp.mouse_y = sr.y + sr.h * 0.5f0
        inp.mouse_clicked = true; inp.mouse_down = true
        v_nd = _run_h_slider!(0.0f0, 0.0f0, 1.0f0; step = 0.3f0)
        @test isapprox(v_nd, 0.3f0; atol = 1.0f-5)
        inp.mouse_clicked = false
        inp.mouse_x = sr.x + sr.w * 0.98f0
        v_nd = _run_h_slider!(v_nd, 0.0f0, 1.0f0; step = 0.3f0)
        @test v_nd == 1.0f0
        inp.mouse_down = false
        _run_h_slider!(v_nd, 0.0f0, 1.0f0; step = 0.3f0)

        # step > span ([0, 1], step = 2.0): snaps to endpoints 0.0 / 1.0, no NaN
        inp.mouse_x = sr.x + sr.w * 0.3f0
        inp.mouse_y = sr.y + sr.h * 0.5f0
        inp.mouse_clicked = true; inp.mouse_down = true
        v_big = _run_h_slider!(0.5f0, 0.0f0, 1.0f0; step = 2.0f0)
        @test v_big == 0.0f0
        inp.mouse_clicked = false
        inp.mouse_x = sr.x + sr.w * 0.8f0
        v_big = _run_h_slider!(v_big, 0.0f0, 1.0f0; step = 2.0f0)
        @test v_big == 1.0f0
        inp.mouse_down = false
        _run_h_slider!(v_big, 0.0f0, 1.0f0; step = 2.0f0)

        # Degenerate range min_v == max_v with step > 0
        @test _run_h_slider!(5.0f0, 5.0f0, 5.0f0; step = 0.5f0) == 5.0f0

        # Keyboard stepping (horizontal): stepped, non-dividing endpoint, step > span, Home/End, invalid steps
        reset_frame_input!(inp)
        request_focus!(ui, widget_id("p3c_hs"))
        _run_h_slider!(0.6f0, 0.0f0, 1.0f0; step = 0.3f0)
        inp.last_key = KEY_RIGHT
        v_k = _run_h_slider!(0.6f0, 0.0f0, 1.0f0; step = 0.3f0)
        @test isapprox(v_k, 0.9f0; atol = 1.0f-5)
        v_k = _run_h_slider!(v_k, 0.0f0, 1.0f0; step = 0.3f0)
        @test v_k == 1.0f0
        inp.last_key = KEY_LEFT
        v_k = _run_h_slider!(v_k, 0.0f0, 1.0f0; step = 0.3f0)
        @test isapprox(v_k, 0.9f0; atol = 1.0f-5)
        inp.last_key = KEY_HOME
        @test _run_h_slider!(v_k, 0.0f0, 1.0f0; step = 0.3f0) == 0.0f0
        inp.last_key = KEY_END
        @test _run_h_slider!(0.0f0, 0.0f0, 1.0f0; step = 0.3f0) == 1.0f0
        inp.last_key = KEY_RIGHT
        @test _run_h_slider!(0.0f0, 0.0f0, 1.0f0; step = 2.0f0) == 1.0f0
        inp.last_key = KEY_LEFT
        @test _run_h_slider!(1.0f0, 0.0f0, 1.0f0; step = 2.0f0) == 0.0f0

        # Fine-step KEY_LEFT from max_v (Float32 rounding must not get stuck at max_v)
        for (lo_f, hi_f, st_f, exp1, exp2) in (
            (0.0f0, 100.0f0, 0.01f0, 99.99f0, 99.98f0),
            (0.0f0, 1000.0f0, 0.01f0, 999.99f0, 999.98f0),
            (0.0f0, 1.0f0, 0.0001f0, 0.9999f0, 0.9998f0),
        )
            inp.last_key = KEY_LEFT
            vf1 = _run_h_slider!(hi_f, lo_f, hi_f; step = st_f)
            @test vf1 < hi_f
            @test isapprox(vf1, exp1; atol = st_f * 2.0f0)
            vf2 = _run_h_slider!(vf1, lo_f, hi_f; step = st_f)
            @test vf2 < vf1
            @test isapprox(vf2, exp2; atol = st_f * 2.0f0)
        end

        # Off-grid keyboard step lands on the next grid mark in direction (no skipping)
        inp.last_key = KEY_RIGHT
        v_og = _run_h_slider!(0.16f0, 0.0f0, 1.0f0; step = 0.1f0)
        @test isapprox(v_og, 0.2f0; atol = 1.0f-5)
        v_og = _run_h_slider!(v_og, 0.0f0, 1.0f0; step = 0.1f0)
        @test isapprox(v_og, 0.3f0; atol = 1.0f-5)
        inp.last_key = KEY_LEFT
        @test isapprox(_run_h_slider!(0.16f0, 0.0f0, 1.0f0; step = 0.1f0), 0.1f0; atol = 1.0f-5)
        inp.last_key = KEY_RIGHT
        @test isapprox(_run_h_slider!(0.14f0, 0.0f0, 1.0f0; step = 0.1f0), 0.2f0; atol = 1.0f-5)
        inp.last_key = KEY_LEFT
        @test isapprox(_run_h_slider!(0.14f0, 0.0f0, 1.0f0; step = 0.1f0), 0.1f0; atol = 1.0f-5)
        inp.last_key = KEY_RIGHT
        @test _run_h_slider!(0.95f0, 0.0f0, 1.0f0; step = 0.3f0) == 1.0f0
        inp.last_key = KEY_LEFT
        @test isapprox(_run_h_slider!(0.95f0, 0.0f0, 1.0f0; step = 0.3f0), 0.9f0; atol = 1.0f-5)
        # 1-ulp near-grid decimal literals must step to the next mark instead of stalling
        inp.last_key = KEY_RIGHT
        @test _run_h_slider!(0.9f0, 0.0f0, 1.0f0; step = 0.1f0) == 1.0f0
        inp.last_key = KEY_LEFT
        @test isapprox(_run_h_slider!(0.9f0, 0.0f0, 1.0f0; step = 0.1f0), 0.8f0; atol = 1.0f-5)
        inp.last_key = KEY_LEFT
        @test isapprox(_run_h_slider!(0.05f0, 0.0f0, 100.0f0; step = 0.01f0), 0.04f0; atol = 1.0f-5)
        inp.last_key = KEY_RIGHT
        @test isapprox(_run_h_slider!(0.05f0, 0.0f0, 100.0f0; step = 0.01f0), 0.06f0; atol = 1.0f-5)
        # Halfway values step directionally via keyboard
        inp.last_key = KEY_RIGHT
        @test isapprox(_run_h_slider!(0.15f0, 0.0f0, 1.0f0; step = 0.1f0), 0.2f0; atol = 1.0f-5)
        inp.last_key = KEY_LEFT
        @test isapprox(_run_h_slider!(0.15f0, 0.0f0, 1.0f0; step = 0.1f0), 0.1f0; atol = 1.0f-5)
        assert_zero_dynamic_dispatch(Strata._slider_near_grid, (Float32, Float32))
        assert_zero_dynamic_dispatch(Strata._step_slider_walk, (Float32, Int32, Float32, Float32, Float64, Float64, Float64))
        assert_zero_dynamic_dispatch(Strata._step_slider_key, (Float32, Int32, Float32, Float32, Float32, Float32))
        function _steady_key_left_frame!(u::UIContext, l::DrawList)::Float32
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
            res = ui_slider!(u, widget_id("p3c_hs"), "Gain", 100.0f0, 0.0f0, 100.0f0; width = 200.0f0, step = 0.01f0)
            end_frame!(u, l)
            return res
        end
        _steady_key_left_frame!(ui, list)
        @test (@allocated _steady_key_left_frame!(ui, list)) == 0
        @test (@allocated Strata._step_slider_key(100.0f0, Int32(-1), 0.0f0, 100.0f0, 100.0f0, 0.01f0)) == 0

        # Invalid steps (0, -0.5, NaN, Inf, -Inf): fallback to 5% span
        for bad_step in (0.0f0, -0.5f0, NaN32, Inf32, -Inf32)
            inp.last_key = KEY_RIGHT
            @test isapprox(_run_h_slider!(0.5f0, 0.0f0, 1.0f0; step = bad_step), 0.55f0; atol = 1.0f-5)
        end
        inp.last_key = Int32(0)

        # 2. Ticks (0, 1, negative, 2, 11, huge clamped to 101), independent of step, hit-testing unchanged
        clear_focus!(ui)
        @test (_run_h_slider!(0.5f0, 0.0f0, 1.0f0; ticks = Int32(0)); _count_lines(list)) == 0
        @test (_run_h_slider!(0.5f0, 0.0f0, 1.0f0; ticks = Int32(1)); _count_lines(list)) == 0
        @test (_run_h_slider!(0.5f0, 0.0f0, 1.0f0; ticks = Int32(-5)); _count_lines(list)) == 0
        _run_h_slider!(0.5f0, 0.0f0, 1.0f0; ticks = Int32(2))
        l2 = _collect_lines(list)
        @test length(l2) == 2
        @test isapprox(l2[1][1], sr.x; atol = 0.01f0)
        @test isapprox(l2[2][1], sr.x + sr.w; atol = 0.01f0)
        _run_h_slider!(0.5f0, 0.0f0, 1.0f0; ticks = Int32(11), step = 0.0f0)
        l11 = _collect_lines(list)
        @test length(l11) == 11
        for i in 0:10
            @test isapprox(l11[i + 1][1], sr.x + sr.w * (Float32(i) / 10.0f0); atol = 0.05f0)
        end
        _run_h_slider!(0.5f0, 0.0f0, 1.0f0; ticks = Int32(5000))
        @test _count_lines(list) == Int(Strata.SLIDER_MAX_TICKS)
        @test widget_rect(ui, widget_id("p3c_hs")) == sr

        # 3. Vertical slider: default dimensions, bottom=min, top=max, keys, ticks, anim, focus, is_int, disabled
        function _run_v_slider!(v::Float32, lo::Float32, hi::Float32; step::Float32 = 0.0f0, ticks::Int32 = Int32(0), is_int::Bool = false, disabled::Bool = false, dt::Float32 = 0.016f0)
            reset!(list)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 300.0f0), dt)
            begin_vstack!(ui; align = ALIGN_START)
            disabled && begin_disabled!(ui, true)
            res = ui_slider!(ui, widget_id("p3c_vs"), "Level", v, lo, hi; is_int = is_int, step = step, ticks = ticks, vertical = true)
            disabled && end_disabled!(ui)
            end_container!(ui)
            end_frame!(ui, list)
            return res
        end

        reset_frame_input!(inp)
        clear_focus!(ui)
        _run_v_slider!(0.5f0, 0.0f0, 100.0f0; ticks = Int32(5))
        vr = widget_rect(ui, widget_id("p3c_vs"))
        @test vr.w < vr.h
        @test vr.w >= 56.0f0 && vr.h >= 180.0f0
        lv5 = _collect_lines(list)
        @test length(lv5) == 5
        # Vertical ticks are horizontal lines (y0 == y1) ordered bottom-to-top
        @test isapprox(lv5[1][2], lv5[1][4]; atol = 0.01f0)
        @test lv5[1][2] > lv5[5][2]

        # Drag at bottom -> min, top -> max, mid -> ~50, stepped
        t_top, t_bot = Strata._vslider_track_bounds(vr, ui.theme.font_sm, true)
        inp.mouse_x = vr.x + vr.w * 0.5f0
        inp.mouse_y = t_bot
        inp.mouse_clicked = true; inp.mouse_down = true
        @test _run_v_slider!(50.0f0, 0.0f0, 100.0f0) == 0.0f0
        inp.mouse_clicked = false
        inp.mouse_y = t_top
        @test _run_v_slider!(0.0f0, 0.0f0, 100.0f0) == 100.0f0
        inp.mouse_y = t_top + (t_bot - t_top) * 0.25f0
        @test isapprox(_run_v_slider!(0.0f0, 0.0f0, 100.0f0; step = 10.0f0), 80.0f0; atol = 1.0f-4)
        inp.mouse_down = false

        # Vertical keyboard (Up/Down, Right/Left, Home/End)
        request_focus!(ui, widget_id("p3c_vs"))
        inp.last_key = KEY_UP
        @test isapprox(_run_v_slider!(20.0f0, 0.0f0, 100.0f0; step = 10.0f0), 30.0f0; atol = 1.0f-4)
        inp.last_key = KEY_DOWN
        @test isapprox(_run_v_slider!(30.0f0, 0.0f0, 100.0f0; step = 10.0f0), 20.0f0; atol = 1.0f-4)
        inp.last_key = KEY_RIGHT
        @test isapprox(_run_v_slider!(20.0f0, 0.0f0, 100.0f0; step = 10.0f0), 30.0f0; atol = 1.0f-4)
        inp.last_key = KEY_LEFT
        @test isapprox(_run_v_slider!(30.0f0, 0.0f0, 100.0f0; step = 10.0f0), 20.0f0; atol = 1.0f-4)
        inp.last_key = KEY_HOME
        @test _run_v_slider!(30.0f0, 0.0f0, 100.0f0; step = 10.0f0) == 0.0f0
        inp.last_key = KEY_END
        @test _run_v_slider!(30.0f0, 0.0f0, 100.0f0; step = 10.0f0) == 100.0f0
        inp.last_key = KEY_DOWN
        vv1 = _run_v_slider!(100.0f0, 0.0f0, 100.0f0; step = 0.01f0)
        @test vv1 < 100.0f0 && isapprox(vv1, 99.99f0; atol = 0.02f0)
        vv2 = _run_v_slider!(vv1, 0.0f0, 100.0f0; step = 0.01f0)
        @test vv2 < vv1 && isapprox(vv2, 99.98f0; atol = 0.02f0)
        inp.last_key = Int32(0)

        # Hover animation & settling + focus ring on vertical slider
        clear_focus!(ui)
        reset_frame_input!(inp)
        inp.mouse_x = -10.0f0; inp.mouse_y = -10.0f0
        for _ in 1:40; _run_v_slider!(50.0f0, 0.0f0, 100.0f0; dt = 0.05f0); end
        @test !ui_needs_redraw(ui)
        inp.mouse_x = vr.x + vr.w * 0.5f0; inp.mouse_y = vr.y + vr.h * 0.5f0
        _run_v_slider!(50.0f0, 0.0f0, 100.0f0; dt = 0.05f0)
        @test ui_needs_redraw(ui)
        for _ in 1:40; _run_v_slider!(50.0f0, 0.0f0, 100.0f0; dt = 0.05f0); end
        @test !ui_needs_redraw(ui)

        # Vertical disabled + is_int finite/NaN
        @test _run_v_slider!(40.0f0, 0.0f0, 100.0f0; is_int = true, disabled = true) == 40.0f0
        @test (_run_v_slider!(NaN32, 0.0f0, 100.0f0; is_int = true); Int(list.count) > 0)

        # 4. Range slider step snapping + lo <= hi invariant + ticks + disabled
        function _run_rng!(lo::Float32, hi::Float32; step::Float32 = 0.0f0, ticks::Int32 = Int32(0), disabled::Bool = false)
            reset!(list)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
            disabled && begin_disabled!(ui, true)
            res = ui_range_slider!(ui, widget_id("p3c_rng"), lo, hi, 0.0f0, 100.0f0; label = "Band", step = step, ticks = ticks)
            disabled && end_disabled!(ui)
            end_frame!(ui, list)
            return res
        end
        reset_frame_input!(inp)
        clear_focus!(ui)
        @test _run_rng!(13.0f0, 77.0f0; step = 10.0f0, ticks = Int32(11)) == (13.0f0, 77.0f0)
        @test _count_lines(list) == 11
        rr = widget_rect(ui, widget_id("p3c_rng"))
        rtx0 = rr.x + 8.0f0
        rtw = rr.w - 16.0f0

        # Drag lo thumb past hi -> clamped to <= hi, snapped to step
        inp.mouse_x = rtx0 + rtw * 0.2f0; inp.mouse_y = rr.y + rr.h - 12.0f0
        inp.mouse_clicked = true; inp.mouse_down = true
        rlo, rhi = _run_rng!(20.0f0, 60.0f0; step = 10.0f0)
        inp.mouse_clicked = false
        inp.mouse_x = rtx0 + rtw * 0.85f0
        rlo, rhi = _run_rng!(rlo, rhi; step = 10.0f0)
        @test rlo == 60.0f0 && rhi == 60.0f0 && rlo <= rhi
        inp.mouse_down = false
        _run_rng!(rlo, rhi; step = 10.0f0)

        # Drag hi thumb to max endpoint with non-dividing step = 30 on [0, 100]
        inp.mouse_x = rtx0 + rtw * 0.6f0; inp.mouse_y = rr.y + rr.h - 12.0f0
        inp.mouse_clicked = true; inp.mouse_down = true
        rlo, rhi = _run_rng!(20.0f0, 60.0f0; step = 30.0f0)
        inp.mouse_clicked = false
        inp.mouse_x = rtx0 + rtw * 0.99f0
        rlo, rhi = _run_rng!(rlo, rhi; step = 30.0f0)
        @test rhi == 100.0f0 && rlo <= rhi
        inp.mouse_down = false
        _run_rng!(rlo, rhi; step = 30.0f0)

        # Disabled range slider
        inp.mouse_x = rtx0 + rtw * 0.5f0; inp.mouse_clicked = true; inp.mouse_down = true
        @test _run_rng!(20.0f0, 80.0f0; step = 10.0f0, ticks = Int32(5), disabled = true) == (20.0f0, 80.0f0)
        @test _count_lines(list) == 5
        inp.mouse_clicked = false; inp.mouse_down = false

        # 5. Default-path identity (explicit defaults vs omitted kwargs)
        function _dump_cmds(l::DrawList)
            return [(l.commands[i].kind, l.commands[i].p0, l.commands[i].p1, l.commands[i].p2, l.commands[i].p3, l.commands[i].color) for i in 1:Int(l.count)]
        end
        reset_frame_input!(inp); clear_focus!(ui)
        l_a = DrawList(512); l_b = DrawList(512)
        ui_a = UIContext(atlas, InputState()); ui_b = UIContext(atlas, InputState())
        reset!(l_a); begin_frame!(ui_a, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
        va = ui_slider!(ui_a, widget_id("id_s"), "S", 0.4f0, 0.0f0, 1.0f0)
        ra = ui_range_slider!(ui_a, widget_id("id_r"), 0.2f0, 0.8f0, 0.0f0, 1.0f0)
        end_frame!(ui_a, l_a)
        reset!(l_b); begin_frame!(ui_b, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
        vb = ui_slider!(ui_b, widget_id("id_s"), "S", 0.4f0, 0.0f0, 1.0f0; step = 0.0f0, ticks = Int32(0), vertical = false)
        rb = ui_range_slider!(ui_b, widget_id("id_r"), 0.2f0, 0.8f0, 0.0f0, 1.0f0; step = 0.0f0, ticks = Int32(0))
        end_frame!(ui_b, l_b)
        @test va == vb && ra == rb
        @test _dump_cmds(l_a) == _dump_cmds(l_b)

        # 6. Zero steady-state allocations on all new paths
        reset_frame_input!(inp); clear_focus!(ui)
        function _steady_p3c_frame!(u::UIContext, l::DrawList)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 500.0f0, 400.0f0), 0.016f0)
            begin_vstack!(u; gap = 6.0f0)
            ui_slider!(u, widget_id("alloc_hs"), "H", 0.5f0, 0.0f0, 1.0f0; step = 0.1f0, ticks = Int32(11))
            ui_slider!(u, widget_id("alloc_vs"), "V", 50.0f0, 0.0f0, 100.0f0; step = 10.0f0, ticks = Int32(11), vertical = true)
            ui_slider!(u, widget_id("alloc_vsi"), "VI", 50.0f0, 0.0f0, 100.0f0; is_int = true, step = 10.0f0, ticks = Int32(6), vertical = true)
            ui_range_slider!(u, widget_id("alloc_rng"), 20.0f0, 80.0f0, 0.0f0, 100.0f0; label = "R", step = 10.0f0, ticks = Int32(11))
            end_container!(u)
            end_frame!(u, l)
            return Int(l.count)
        end
        for _ in 1:40; _steady_p3c_frame!(ui, list); end
        @test _steady_p3c_frame!(ui, list) > 0
        @test (@allocated _steady_p3c_frame!(ui, list)) == 0

        # 7. Zero dynamic dispatch audit
        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(Strata._snap_slider_value, (Float32, Float32, Float32, Float32))
            assert_zero_dynamic_dispatch(Strata._step_slider_key, (Float32, Int32, Float32, Float32, Float32, Float32))
            assert_zero_dynamic_dispatch(Strata._slider_drag_value, (UIContext, Rect, Vec2, Bool, Bool, Float32, Float32, Float32, Float32, Float32, Bool))
            assert_zero_dynamic_dispatch(Strata._slider_key_value, (Int32, Bool, Float32, Float32, Float32, Float32, Float32))
            assert_zero_dynamic_dispatch(Strata._slider_node_flags, (Bool, Bool, Bool, Bool))
            assert_zero_dynamic_dispatch(Strata._measure_slider, (Strata.LayoutNode, Strata.LayoutBuffer, SDFFontAtlas))
            assert_zero_dynamic_dispatch(Strata._clamp_slider_ticks, (Int32,))
            assert_zero_dynamic_dispatch(Strata._vslider_track_bounds, (Rect, Float32, Bool))
            assert_zero_dynamic_dispatch(Strata._emit_slider!, (DrawList, Strata.LayoutNode, String, SDFFontAtlas, Theme))
            assert_zero_dynamic_dispatch(Strata._emit_slider_vertical!, (DrawList, Strata.LayoutNode, String, SDFFontAtlas, Theme))
            assert_zero_dynamic_dispatch(Strata._emit_range_slider!, (DrawList, Strata.LayoutNode, String, SDFFontAtlas, Theme))
            assert_zero_dynamic_dispatch(ui_slider!, (UIContext, WidgetID, String, Float32, Float32, Float32))
            assert_zero_dynamic_dispatch(ui_range_slider!, (UIContext, WidgetID, Float32, Float32, Float32, Float32))
        end
    end
end

@testset "Scalar transitions and redraw ownership" begin
    zero_state = ScalarTransition(0f0)
    @test isbitstype(ScalarTransition)
    @test_throws ArgumentError ScalarTransition(Inf32)
    for (curve, expected) in ((EASE_LINEAR, 0.25f0), (EASE_SMOOTHSTEP, 0.15625f0), (EASE_OUT_CUBIC, 0.578125f0))
        moving = step_transition(zero_state, 1f0, .25f0, 1f0, curve)
        @test moving.value == expected
        @test step_transition(moving, 1f0, .75f0, 1f0, curve) == ScalarTransition(1f0)
        reverse = step_transition(moving, 0f0, 0f0, 1f0, curve)
        @test reverse.start == reverse.value == expected
        @test step_transition(reverse, 0f0, 2f0, 1f0, curve) == zero_state
    end
    for dt in (0f0, -1f0, Inf32, NaN32)
        @test step_transition(zero_state, 1f0, dt, 1f0).elapsed == 0f0
        @test step_transition(zero_state, 1f0, 0f0, dt) == ScalarTransition(1f0)
    end
    @test step_transition(zero_state, NaN32, 1f0, 1f0) == zero_state
    @test step_transition(step_transition(zero_state, 1f0, .5f0, 1f0), NaN32, .5f0, 1f0) == ScalarTransition(1f0)
    @test step_transition(ScalarTransition(floatmax(Float32)), -floatmax(Float32), .5f0, 1f0).value == 0f0
    ui = UIContext(empty_sdf_atlas(), InputState())
    ui.dt = .5f0
    moving = ui_transition!(ui, zero_state, 1f0, 1f0)
    @test moving.value == .5f0 && ui_needs_redraw(ui)
    ui.animating = false
    @test ui_transition!(ui, moving, 1f0, 1f0) == ScalarTransition(1f0)
    @test !ui.animating
    ui.animating = true
    @test ui_transition!(ui, zero_state, 0f0, 1f0) == zero_state
    @test ui.animating
    @test (@allocated ui_transition!(ui, zero_state, 1f0, 1f0)) == 0
    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(step_transition, (ScalarTransition, Float32, Float32, Float32, EasingCurve))
        assert_zero_dynamic_dispatch(ui_transition!, (UIContext, ScalarTransition, Float32, Float32, EasingCurve))
    end
end

@testset "Coordinated motion and reduced motion" begin
    @test all(isbitstype, (CubicBezier, MotionValue, MotionTransition, MotionSettings))
    @test_throws ArgumentError CubicBezier(-0.1f0, 0f0, 1f0, 1f0)
    @test_throws ArgumentError CubicBezier(0f0, NaN32, 1f0, 1f0)
    @test_throws ArgumentError MotionValue(rgba(0,0,0); scale = Inf32)
    linear = CubicBezier(0.1f0, 0.1f0, 0.6f0, 0.6f0)
    @test step_transition(ScalarTransition(0f0), 1f0, 0.3f0, 1f0, linear).value ≈ 0.3f0
    a = MotionValue(rgba(0,0,0,128); opacity = 0f0)
    b = MotionValue(rgba(100,200,50,128); scale = 2f0, offset = Vec2(8f0,-4f0))
    start = MotionTransition(a)
    @test stagger_delay(1) == stagger_delay(0) == 0f0
    @test stagger_delay(4, 0.125f0) == 0.375f0
    wait = step_transition(start, b, 0.125f0, 1f0; delay = 0.25f0)
    @test wait.value == a && wait.elapsed == -0.125f0
    mid = step_transition(wait, b, 0.625f0, 1f0, EASE_LINEAR; delay = 0.25f0)
    @test mid.value.opacity == 0.5f0 && mid.value.scale == 1.5f0
    @test motion_rect(Rect(0f0,0f0,20f0,20f0), mid.value) == Rect(-1f0,-7f0,30f0,30f0)
    @test motion_color(mid.value) == rgba(50,100,25,64)
    back = step_transition(mid, a, 0f0, 1f0)
    @test back.start == back.value == mid.value
    @test step_transition(back, a, 1f0, 1f0) == start
    @test step_transition(wait, a, 0f0, 1f0) == start
    curve = CubicBezier(0.25f0, 1f0, 0.75f0, 4f0/3f0)
    ui = UIContext(empty_sdf_atlas(), InputState())
    ui.dt = 0.5f0
    cross = ui_transition!(ui, ScalarTransition(0f0), 1f0, 1f0, curve)
    @test cross.value == 1f0 && ui_needs_redraw(ui)
    ui.animating = false
    ui.dt = 0.25f0
    over = ui_transition!(ui, cross, 1f0, 1f0, curve)
    @test over.value > 1f0 && ui_needs_redraw(ui)
    ui.animating = false
    @test ui_transition!(ui, over, 1f0, 1f0, curve) == ScalarTransition(1f0)
    @test !ui_needs_redraw(ui)
    pose = step_transition(start, b, 0.75f0, 1f0, curve)
    @test pose.value.scale > 2f0 && pose.value.color == b.color && pose.value.opacity == 1f0
    set_motion!(ui, MotionSettings(; reduced = true))
    @test ui_transition!(ui, mid, a, 1f0, curve; delay = 2f0) == start
    @test ui_transition!(ui, over, 0f0, 1f0) == ScalarTransition(0f0)
    @test Strata.state_step_anim!(ui.store, widget_id("instant"), true, true, 0f0, ui.frame_index) == (1f0,1f0,false)
    begin_frame!(ui, Rect(0f0,0f0,100f0,60f0), 0.016f0)
    ui_spinner!(ui)
    end_frame!(ui, DrawList(64))
    @test !ui_needs_redraw(ui)
    @test !motion_settings(UIContext(empty_sdf_atlas(), InputState())).reduced
    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(step_transition, (MotionTransition, MotionValue, Float32, Float32, CubicBezier))
        assert_zero_dynamic_dispatch(ui_transition!, (UIContext, MotionTransition, MotionValue, Float32, CubicBezier))
    end
end

@testset "Subtle Tinted Badges (#216)" begin
    sb_atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
    sb_list_a = DrawList(1024)
    sb_list_b = DrawList(1024)

    function _render_one_badge!(u::UIContext, l::DrawList, f::Function)
        reset!(l)
        begin_frame!(u, Rect(0.0f0, 0.0f0, 320.0f0, 120.0f0), 0.016f0)
        f(u)
        end_frame!(u, l)
        return nothing
    end

    # 1. Default identity: default args match subtle = false
    u_a = UIContext(sb_atlas, InputState())
    u_b = UIContext(sb_atlas, InputState())
    for (lbl, kw_fn) in (
        ("OK",     (u, s) -> ui_badge!(u, "OK"; subtle = s)),
        ("LIVE",   (u, s) -> ui_badge!(u, "LIVE"; color = u.theme.success, subtle = s)),
        ("Subtle", (u, s) -> ui_badge!(u, "Subtle"; variant = VARIANT_SUBTLE, subtle = s)),
    )
        if lbl == "OK"
            _render_one_badge!(u_a, sb_list_a, u -> ui_badge!(u, "OK"))
        elseif lbl == "LIVE"
            _render_one_badge!(u_a, sb_list_a, u -> ui_badge!(u, "LIVE"; color = u.theme.success))
        else
            _render_one_badge!(u_a, sb_list_a, u -> ui_badge!(u, "Subtle"; variant = VARIANT_SUBTLE))
        end
        _render_one_badge!(u_b, sb_list_b, u -> kw_fn(u, false))
        @test sb_list_a.count == sb_list_b.count
        @test sb_list_a.commands[1:sb_list_a.count] == sb_list_b.commands[1:sb_list_b.count]
    end

    # 2. Subtle alpha, hairline border, border=false, explicit text_color, VARIANT_GHOST fallback
    function _find_cmd(l::DrawList, kind::Strata.CmdKind)
        @inbounds for i in 1:Int(l.count)
            c = l.commands[i]
            c.kind == kind && return c
        end
        return nothing
    end

    th = dark_theme()
    set_theme!(u_a, th)
    _render_one_badge!(u_a, sb_list_a, u -> ui_badge!(u, "PROD"; color = th.success, subtle = true))
    fill_cmd = _find_cmd(sb_list_a, Strata.CMD_FILL_ROUNDED_RECT)
    stroke_cmd = _find_cmd(sb_list_a, Strata.CMD_STROKE_ROUNDED_RECT)
    @test fill_cmd !== nothing
    @test stroke_cmd !== nothing
    @test color_a(fill_cmd.color) == 0x28
    @test color_r(fill_cmd.color) == color_r(th.success)
    @test color_g(fill_cmd.color) == color_g(th.success)
    @test color_b(fill_cmd.color) == color_b(th.success)
    @test color_a(stroke_cmd.color) == 0x4d
    @test color_r(stroke_cmd.color) == color_r(th.success)
    @test color_g(stroke_cmd.color) == color_g(th.success)
    @test color_b(stroke_cmd.color) == color_b(th.success)

    _render_one_badge!(u_a, sb_list_a, u -> ui_badge!(u, "PROD"; color = th.success, subtle = true, border = false))
    @test _find_cmd(sb_list_a, Strata.CMD_FILL_ROUNDED_RECT) !== nothing
    @test _find_cmd(sb_list_a, Strata.CMD_STROKE_ROUNDED_RECT) === nothing

    custom_tc = rgba(255, 128, 0)
    _render_one_badge!(u_a, sb_list_a, u -> ui_badge!(u, "CUST"; color = th.success, subtle = true, text_color = custom_tc))
    glyph_cmd = _find_cmd(sb_list_a, Strata.CMD_SDF_GLYPH)
    @test glyph_cmd !== nothing
    @test glyph_cmd.color == custom_tc

    _render_one_badge!(u_a, sb_list_a, u -> ui_badge!(u, "GHOST"; variant = VARIANT_GHOST, subtle = true))
    ghost_fill = _find_cmd(sb_list_a, Strata.CMD_FILL_ROUNDED_RECT)
    @test ghost_fill !== nothing
    @test color_a(ghost_fill.color) == 0x28
    @test color_r(ghost_fill.color) == color_r(th.text_muted)
    @test color_g(ghost_fill.color) == color_g(th.text_muted)
    @test color_b(ghost_fill.color) == color_b(th.text_muted)

    # 3. All 5 semantic status colors & WCAG contrast across all 4 themes
    for theme in (dark_theme(), light_theme(), compact_theme(), high_contrast_theme())
        set_theme!(u_a, theme)
        statuses = (
            (:success, theme.success),
            (:accent, theme.accent),
            (:warning, theme.warning),
            (:danger, theme.danger),
            (:neutral, theme.text_muted),
        )
        for (tag, hue) in statuses
            _render_one_badge!(u_a, sb_list_a, u -> ui_badge!(u, "STAT"; color = hue, subtle = true))
            fc = _find_cmd(sb_list_a, Strata.CMD_FILL_ROUNDED_RECT)
            gc = _find_cmd(sb_list_a, Strata.CMD_SDF_GLYPH)
            @test fc !== nothing && gc !== nothing
            eff_bg = Strata._lerp_rgba(with_alpha(theme.surface, 0xff), with_alpha(hue, 0xff), Float32(color_a(fc.color)) / 255.0f0)
            ratio = wcag_contrast_ratio(eff_bg, gc.color)
            @test ratio >= 4.5f0
            if tag == :success
                @test color_g(gc.color) > color_r(gc.color) && color_g(gc.color) >= color_b(gc.color)
            elseif tag == :accent
                @test color_b(gc.color) > color_r(gc.color) && color_b(gc.color) > color_g(gc.color)
            elseif tag == :warning
                @test color_r(gc.color) >= color_g(gc.color) && color_g(gc.color) > color_b(gc.color)
            elseif tag == :danger
                @test color_r(gc.color) > color_g(gc.color) && color_r(gc.color) > color_b(gc.color)
            end
        end
    end

    # 4. CPU rendering regression & disabled scope
    function _render_badge_fb(theme::Theme, subtle::Bool, border::Bool, disabled::Bool = false)
        fb = Framebuffer(160, 48)
        clear!(fb, with_alpha(theme.surface, 0xff))
        u = UIContext(sb_atlas, InputState())
        set_theme!(u, theme)
        l = DrawList(1024)
        begin_frame!(u, Rect(0.0f0, 0.0f0, 160.0f0, 48.0f0), 0.016f0)
        begin_vstack!(u; padding = Edges(6.0f0))
        disabled && begin_disabled!(u, true)
        ui_badge!(u, "STATUS"; color = theme.success, subtle = subtle, border = border)
        disabled && end_disabled!(u)
        end_container!(u)
        end_frame!(u, l)
        execute!(fb, l, sb_atlas)
        return fb
    end

    for theme in (dark_theme(), light_theme())
        surf_px = with_alpha(theme.surface, 0xff).argb
        fb_solid = _render_badge_fb(theme, false, true)
        fb_subtle = _render_badge_fb(theme, true, true)
        fb_nobdr = _render_badge_fb(theme, true, false)
        fb_dis = _render_badge_fb(theme, true, true, true)
        # Sample an interior pill pixel near left padding (avoiding glyphs and border)
        sample_idx = 16 * Int(fb_solid.width) + 10 + 1
        px_solid = fb_solid.pixels[sample_idx]
        px_subtle = fb_subtle.pixels[sample_idx]
        px_nobdr = fb_nobdr.pixels[sample_idx]
        @test px_subtle != surf_px
        @test px_subtle != px_solid
        @test px_nobdr != surf_px
        @test fb_dis.pixels != fb_subtle.pixels
        # Subtle pill stays closer in green channel to surface than full-saturation solid pill
        dist_subtle = abs(Int(color_g(ColorRGBA(px_subtle))) - Int(color_g(theme.surface)))
        dist_solid = abs(Int(color_g(ColorRGBA(px_solid))) - Int(color_g(theme.surface)))
        @test dist_subtle < dist_solid
    end

    # 5. Zero steady-state allocations for all 5 semantic subtle badges (icons, bordered, borderless)
    u_alloc = UIContext(sb_atlas, InputState())
    l_alloc = DrawList(4096)
    function _subtle_frame!(u::UIContext, l::DrawList)
        reset!(l)
        begin_frame!(u, Rect(0.0f0, 0.0f0, 800.0f0, 200.0f0), 0.016f0)
        begin_hstack!(u; gap = 6.0f0, align = ALIGN_START)
        t = u.theme
        ui_badge!(u, "PROD"; color = t.success, subtle = true, icon = ICON_CHECK)
        ui_badge!(u, "STBY"; color = t.accent, subtle = true, icon = ICON_INFO)
        ui_badge!(u, "ENG";  color = t.warning, subtle = true, border = false)
        ui_badge!(u, "ALRT"; color = t.danger, subtle = true, icon = ICON_WARNING)
        ui_badge!(u, "DOWN"; color = t.text_muted, subtle = true, border = false)
        end_container!(u)
        end_frame!(u, l)
        return nothing
    end
    _subtle_frame!(u_alloc, l_alloc)
    _subtle_frame!(u_alloc, l_alloc)
    @test (@allocated _subtle_frame!(u_alloc, l_alloc)) == 0
    @test l_alloc.count > Int32(0)
end
