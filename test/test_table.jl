@testset "M3-S3: Virtualized Sortable ui_table!" begin
    cols = TableColumn[
        TableColumn("ID"; width = 60.0f0, weight = 0.0f0, align = ALIGN_END, mono = true),
        TableColumn("Gas"; width = 120.0f0, weight = 1.0f0, align = ALIGN_START, mono = false),
        TableColumn("Notes"; width = 120.0f0, weight = 1.0f0, sortable = false, mono = true),
    ]
    st = TableState(; sort_col = Int32(1), sort_asc = true)
    total_rows = 10_000
    row_pool = [String[string(i), "N2", "1.23e-9"] for i in 1:64]

    input = InputState()
    atlas = empty_sdf_atlas()
    ui = UIContext(atlas, input)
    list = DrawList(4096)
    vp = Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0)
    tid = widget_id("tbl_test")

    function run_table_frame(u, l, id, tst, cvec, rows_n, pool, v)
        reset!(l)
        begin_frame!(u, v, 0.016f0)
        begin_vstack!(u; padding = Edges(12.0f0))
        vis = begin_table!(u, id, tst, cvec, rows_n; height = 240.0f0)
        @inbounds for r in vis
            cells = pool[mod1(r, length(pool))]
            table_row!(u, id, tst, r, cells, cvec)
        end
        end_table!(u, rows_n, vis)
        end_container!(u)
        end_frame!(u, l)
    end

    for density in (DENSITY_COMPACT, DENSITY_COMFORTABLE, DENSITY_TOUCH, DENSITY_STANDARD)
        set_density!(ui, density)
        run_table_frame(ui, list, tid, st, cols, total_rows, row_pool, vp)
        run_table_frame(ui, list, tid, st, cols, total_rows, row_pool, vp)
        rows = [ui.layout.nodes[i].rect for i in 2:Int(ui.layout.count)
                if ui.layout.nodes[i].kind == Strata.NODE_ZSTACK]
        @test length(rows) >= 2
        @test rows[1].h == density_metrics(ui).row_h
        @test rows[2].y - rows[1].y == rows[1].h
        @test (@allocated run_table_frame(ui, list, tid, st, cols, total_rows, row_pool, vp)) == 0
    end

    run_table_frame(ui, list, tid, st, cols, total_rows, row_pool, vp)
    run_table_frame(ui, list, tid, st, cols, total_rows, row_pool, vp)
    @test ui.layout.count < Int32(200) # 10,000 rows virtualized
    @test (@allocated run_table_frame(ui, list, tid, st, cols, total_rows, row_pool, vp)) == 0

    # Verify fixed-width column header & body cell alignment
    tbl_r = widget_rect(ui, tid)
    @test tbl_r.h > 100.0f0
    # Find first header button rect (width == 60.0f0) and first row cell label rect (width == 60.0f0)
    hdr_w = 0.0f0
    cell_w = 0.0f0
    @inbounds for ni in 1:Int(ui.layout.count)
        nd = ui.layout.nodes[ni]
        if nd.kind == NODE_BUTTON && hdr_w == 0.0f0
            hdr_w = nd.rect.w
        elseif nd.kind == NODE_LABEL && ui.layout.strings[nd.text_idx] == "1" && cell_w == 0.0f0
            cell_w = nd.rect.w
        end
    end
    @test hdr_w == 60.0f0 && cell_w == 60.0f0

    # Header click toggles sort order, clicking second column changes sort_col
    reset_frame_input!(input)
    input.mouse_x = tbl_r.x + 30.0f0
    input.mouse_y = tbl_r.y - 16.0f0
    input.mouse_clicked = true
    run_table_frame(ui, list, tid, st, cols, total_rows, row_pool, vp)
    @test st.sort_changed
    @test !st.sort_asc

    reset_frame_input!(input)
    input.mouse_x = tbl_r.x + 120.0f0
    input.mouse_y = tbl_r.y - 16.0f0
    input.mouse_clicked = true
    run_table_frame(ui, list, tid, st, cols, total_rows, row_pool, vp)
    @test st.sort_changed
    @test st.sort_col == Int32(2)
    @test st.sort_asc

    # Row click updates selected_row
    reset_frame_input!(input)
    input.mouse_x = tbl_r.x + 80.0f0
    input.mouse_y = tbl_r.y + 18.0f0
    input.mouse_clicked = true
    run_table_frame(ui, list, tid, st, cols, total_rows, row_pool, vp)
    @test st.selected_row >= Int32(1)

    # Empty table (0 rows) renders cleanly without error
    reset_frame_input!(input)
    run_table_frame(ui, list, tid, st, cols, 0, row_pool, vp)
    @test ui.layout.count > Int32(0)

    # Non-sortable header cell defaults to top vertical alignment (y == rect.y, not dropped +4px)
    ns_cols = [TableColumn("NS"; width = 120.0f0, sortable = false)]
    ns_st = TableState()
    reset!(list)
    begin_frame!(ui, vp, 0.016f0)
    ns_vis = begin_table!(ui, widget_id("ns_tbl"), ns_st, ns_cols, 0; header_h = 32.0f0, height = 100.0f0)
    end_table!(ui, 0, ns_vis)
    end_frame!(ui, list)
    ns_lbl_idx = findfirst(i -> ui.layout.nodes[i].kind == NODE_LABEL, 1:Int(ui.layout.count))
    @test ns_lbl_idx !== nothing
    ns_lbl_node = ui.layout.nodes[ns_lbl_idx]
    @test Strata._unpack_text_align_v(ns_lbl_node.text_align) == TEXT_VALIGN_TOP
    @test ns_lbl_node.rect.y == 2.0f0 && ns_lbl_node.rect.h == 28.0f0

    # Zero dynamic dispatch audit
    assert_zero_dynamic_dispatch(begin_table!, (UIContext, WidgetID, TableState, Vector{TableColumn}, Int))
    assert_zero_dynamic_dispatch(Strata._table_sync_vis_keys!, (TableState, UnitRange{Int}, Vector{UInt64}))
    assert_zero_dynamic_dispatch(Strata._table_resolve_row_key!, (UIContext, TableState, Int, Vector{UInt64}))
    assert_zero_dynamic_dispatch(Strata._table_verify_editing_row!, (UIContext, TableState, Int, Vector{String}, Bool))
    assert_zero_dynamic_dispatch(table_row!, (UIContext, WidgetID, TableState, Int, Vector{String}, Vector{TableColumn}))
    assert_zero_dynamic_dispatch(end_table!, (UIContext, Int, UnitRange{Int}))
end

@testset "Rich tables use visible source rows and aligned tracks" begin
    function rich_frame!(ui, list, t, width = 740f0, disabled = false)
        reset!(list)
        begin_frame!(ui, Rect(0f0, 0f0, width, 350f0), 0.016f0)
        begin_vstack!(ui; gap = 0f0)
        begin_disabled!(ui, disabled)
        event = ui_table!(ui, widget_id("fab"), t; height = 318f0)
        end_disabled!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        return event
    end

    function point!(inp, r; click = false)
        reset_frame_input!(inp)
        inp.mouse_x = r.x + r.w/2
        inp.mouse_y = r.y + r.h/2
        inp.mouse_clicked = inp.mouse_down = click
    end

    cols = [TableColumn("Tool"; width = 146f0, weight = 1f0),
            TableColumn("Status"; width = 124f0, sortable = false),
            TableColumn("Cycle"; width = 150f0),
            TableColumn("Units"; width = 100f0, mono = true, align = ALIGN_END),
            TableColumn("Action"; width = 108f0, align = ALIGN_CENTER, sortable = false)]
    detail = widget_id("view")
    cells = [TableCell("Etcher"; secondary = "Bay A", icon = ICON_SETTINGS),
             TableCell("Idle"; badge = true, color = rgba(200, 144, 48)),
             TableCell("60%"; progress = 0.6f0), TableCell("245"),
             TableCell("View"; action = detail, icon = ICON_MORE)]
    plain = TableRow([TableCell("Pump")])
    rows = [table_group("North"), TableRow(cells), plain, table_group("South"),
            TableRow([TableCell("Tank")]; min_height = 72f0)]
    append!(rows, fill(plain, 10_000))
    t = RichTable(cols, rows; sticky_columns = 1)
    ui = UIContext(empty_sdf_atlas(), InputState())
    list = DrawList(8192)
    inp = ui.input
    @test isbitstype(TableEvent)
    @test TableCell(; progress = -1).progress == 0f0
    @test TableCell(; progress = 2).progress == 1f0
    @test_throws ArgumentError TableCell(; progress = NaN)
    @test_throws ArgumentError TableCell(; badge = true, action = detail)
    @test table_cell_rect(t, 1, 1).w == 0
    for density in (DENSITY_COMPACT, DENSITY_COMFORTABLE, DENSITY_TOUCH, DENSITY_STANDARD)
        set_density!(ui, density)
        rich_frame!(ui, list, t)
        rich_frame!(ui, list, t)
        @test (@allocated rich_frame!(ui, list, t)) == 0
        @test ui.layout.count < 100
        @test table_cell_rect(t, 2, 1).h > table_cell_rect(t, 3, 1).h
        @test table_cell_rect(t, 2, 1).w > cols[1].width
        @test table_cell_rect(t, 1000, 1).w == 0
        for ci in eachindex(cols)
            a, b = table_cell_rect(t, 0, ci), table_cell_rect(t, 2, ci)
            @test (a.x, a.w) == (b.x, b.w)
        end
    end
    @test table_cell_rect(t, 5, 0).h == 72f0
    @test table_cell_rect(t, 1, 1).w == 0
    @test table_cell_rect(t, 2, 8).w == 0
    point!(inp, table_cell_rect(t, 0, 4); click = true)
    rich_frame!(ui, list, t)
    @test t.state.sort_col == 4 && t.state.sort_changed && t.state.sort_asc
    rich_frame!(ui, list, t)
    @test !t.state.sort_asc
    point!(inp, table_cell_rect(t, 2, 1); click = true)
    @test rich_frame!(ui, list, t).row == 2
    @test table_is_row_selected(t.state, 2)
    @test t.state.hovered_row == 2
    point!(inp, table_cell_rect(t, 3, 1); click = true)
    inp.key_mod = MOD_CTRL
    rich_frame!(ui, list, t)
    @test table_is_row_selected(t.state, 2) && table_is_row_selected(t.state, 3)
    inp.key_mod = MOD_NONE
    point!(inp, table_cell_rect(t, 2, 5); click = true)
    clicked_action = rich_frame!(ui, list, t)
    @test (clicked_action.row, clicked_action.column, clicked_action.action) == (2, 5, detail)
    @test clicked_action.anchor == table_cell_rect(t, 2, 5)
    @test t.state.selected_row == 3
    @test rich_frame!(ui, list, t, 740f0, true).row == 0
    point!(inp, clicked_action.anchor; click = true)
    rich_frame!(ui, list, t)
    point!(inp, clicked_action.anchor)
    inp.last_key = KEY_RETURN
    @test rich_frame!(ui, list, t).action == detail
    @test ui.focus.show_ring
    point!(inp, table_cell_rect(t, 1, 0); click = true)
    @test rich_frame!(ui, list, t).row == 1
    @test !rows[1].expanded
    point!(inp, Rect(0f0, 0f0, 0f0, 0f0))
    rich_frame!(ui, list, t)
    @test table_cell_rect(t, 2, 0).h == 0
    @test table_cell_rect(t, 4, 0).y < 100f0
    inp.last_key = KEY_SPACE
    rich_frame!(ui, list, t)
    @test rows[1].expanded
    reset_frame_input!(inp)
    rich_frame!(ui, list, t)
    inp.last_key = KEY_DOWN
    for _ in 1:18
        rich_frame!(ui, list, t)
    end
    @test t.state.selected_row == 19
    @test t.sy > 0
    @test table_cell_rect(t, 19, 0).h > 0
    inp.last_key = KEY_UP
    rich_frame!(ui, list, t)
    @test t.state.selected_row == 18
    point!(inp, table_cell_rect(t, 18, 0))
    inp.wheel_y = 100f0
    rich_frame!(ui, list, t, 390f0)
    reset_frame_input!(inp)
    rich_frame!(ui, list, t, 390f0)
    before = table_cell_rect(t, 2, 1)
    point!(inp, before)
    inp.key_mod = MOD_SHIFT
    inp.wheel_y = -100f0
    rich_frame!(ui, list, t, 390f0)
    @test t.sx > 0 && t.sy == 0
    @test table_cell_rect(t, 2, 1) == before
    @test table_cell_rect(t, 2, 2).w == 0
    @test table_cell_rect(t, 2, 5).w == cols[5].width
    @test table_cell_rect(t, 0, 5).x == table_cell_rect(t, 2, 5).x
    inp.key_mod = MOD_NONE
    point!(inp, before; click = true)
    @test rich_frame!(ui, list, t, 390f0).column == 1
    point!(inp, table_cell_rect(t, 2, 5); click = true)
    @test rich_frame!(ui, list, t, 390f0).action == detail
    point!(inp, before)
    inp.wheel_x = 100f0
    rich_frame!(ui, list, t, 390f0)
    @test t.sx == 0
    point!(inp, before)
    inp.wheel_y = -1f6
    rich_frame!(ui, list, t, 390f0)
    @test table_cell_rect(t, length(rows), 0).h > 0
    @test ui.layout.count < 100
    @test (@allocated rich_frame!(ui, list, t, 390f0)) == 0
    reset_frame_input!(inp)
    resize!(rows, 3)
    rich_frame!(ui, list, t)
    rich_frame!(ui, list, t)
    @test t.sy == 0
    table_set_col_visible!(t.state, 1, false)
    rich_frame!(ui, list, t)
    @test table_cell_rect(t, 2, 1).w == 0
    @test table_cell_rect(t, 2, 2).x == 0
    rows[3].min_height = 80f0
    table_refresh!(t)
    @test (@allocated rich_frame!(ui, list, t)) == 0
    @test table_cell_rect(t, 3, 0).h == 80f0
    empty!(rows)
    rich_frame!(ui, list, t)
    @test isempty(t.visible)
    @test table_cell_rect(t, 1, 0).h == 0
    # Right alignment must refer to the data edge, even with unequal digit counts.
    numbers = RichTable([TableColumn("Qty"; width = 112f0, mono = true, align = ALIGN_END)],
                        [TableRow([TableCell("7")]), TableRow([TableCell("127")])])
    rich_frame!(ui, list, numbers)
    rich_frame!(ui, list, numbers)
    digits = [cmd.p0 for cmd in @view(list.commands[1:list.count])
              if cmd.kind == Strata.CMD_GLYPH && cmd.extra == UInt8('7')]
    @test length(digits) == 2
    @test first(digits) == last(digits)
    @test first(digits) > 80f0
    assert_zero_dynamic_dispatch(ui_table!, (UIContext, WidgetID, RichTable))
end
