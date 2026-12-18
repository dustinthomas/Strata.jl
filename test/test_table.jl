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
