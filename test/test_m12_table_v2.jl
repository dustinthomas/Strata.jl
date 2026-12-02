using Test
using Strata

@testset "M12-S5: Qt-Grade ui_table! v2" begin
    @testset "Multi-Row Selection (Single, Ctrl+Click, Shift+Click)" begin
        st = TableState()
        table_select_row!(st, 3)
        @test table_is_row_selected(st, 3)
        @test !table_is_row_selected(st, 2)

        # Ctrl+Click additive toggle
        table_select_row!(st, 5; additive = true)
        @test table_is_row_selected(st, 3)
        @test table_is_row_selected(st, 5)
        table_select_row!(st, 3; additive = true)
        @test !table_is_row_selected(st, 3)
        @test table_is_row_selected(st, 5)

        # Shift+Click range
        table_select_row!(st, 2)
        table_select_row!(st, 6; range = true)
        for r in 2:6
            @test table_is_row_selected(st, r)
        end
        @test !table_is_row_selected(st, 1)
        @test !table_is_row_selected(st, 7)

        table_clear_selection!(st)
        @test !table_is_row_selected(st, 4)
    end

    @testset "Column Visibility, Ellipsis Tooltip & Inline Cell Edit (0 B/frame)" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(2048)
        tid = widget_id("m12_tbl")
        cols = [
            TableColumn("Name"; width = 80.0f0),
            TableColumn("Description"; width = 100.0f0),
            TableColumn("Value"; width = 80.0f0)
        ]
        st = TableState()
        @test table_col_visible(st, 1) && table_col_visible(st, 2) && table_col_visible(st, 3)

        # Hide column 2
        table_set_col_visible!(st, 2, false)
        @test !table_col_visible(st, 2)
        table_set_col_visible!(st, 2, true)
        @test table_col_visible(st, 2)

        data = [
            ["Alpha", "VeryLongCellTextThatOverflowsColumnWidth", "1.23"],
            ["Beta", "Short", "4.56"],
            ["Gamma", "Mid", "7.89"]
        ]

        function _render_tbl!(u, l, id, s, c, rows; editable = false)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 420.0f0, 220.0f0), 0.016f0)
            rng = begin_table!(u, id, s, c, length(rows); height = 180.0f0)
            for r in rng
                table_row!(u, id, s, r, rows[r], c; editable = editable)
            end
            end_table!(u, length(rows), rng)
            end_frame!(u, l)
            return nothing
        end

        _render_tbl!(ui, list, tid, st, cols, data; editable = true)
        # Verify ellipsis command or draw list populated cleanly
        @test length(list) > 5

        # Double-click row 2 col 1 to start inline editing (scroll_r is the table body rect)
        scroll_r = widget_rect(ui, tid)
        @test scroll_r.w > 0.0f0
        reset_frame_input!(inp)
        inp.mouse_x = scroll_r.x + 20.0f0
        inp.mouse_y = scroll_r.y + 4.0f0 + 28.0f0 * 1.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _render_tbl!(ui, list, tid, st, cols, data; editable = true)
        @test st.editing_row == Int32(2)
        @test st.editing_col == Int32(1)

        # Immediately type 'X' on the next frame without a second click (focus auto-acquired)
        reset_frame_input!(inp)
        inp.text_buf[1] = UInt8('X')
        inp.text_len = Int32(1)
        _render_tbl!(ui, list, tid, st, cols, data; editable = true)
        @test endswith(text_buffer_string(st.edit_buf), "X")

        # Modal active suppresses Return commit on inline edit
        reset_frame_input!(inp)
        for k in (Int32(0), KEY_RETURN)
            reset_frame_input!(inp)
            inp.last_key = k
            reset!(list)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 420.0f0, 220.0f0), 0.016f0)
            rng = begin_table!(ui, tid, st, cols, length(data); height = 180.0f0)
            for r in rng
                table_row!(ui, tid, st, r, data[r], cols; editable = true)
            end
            end_table!(ui, length(data), rng)
            begin_modal!(ui, widget_id("m12_tbl_blk_modal"), "Block")
            end_modal!(ui)
            end_frame!(ui, list)
        end
        @test st.editing_row == Int32(2)
        @test st.edit_committed == false

        # Commit with Enter when no modal is active (1 idle frame clears retained modal_active)
        reset_frame_input!(inp)
        _render_tbl!(ui, list, tid, st, cols, data; editable = true)
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _render_tbl!(ui, list, tid, st, cols, data; editable = true)
        @test st.editing_row == Int32(0)
        @test st.edit_committed == true

        # Hovering an overflowing cell after dwell triggers tooltip overlay
        long_rows = [["ExtremelyLongOverflowingCellValueThatExceedsColumnWidth", "1.0"], ["Short", "2.0"]]
        reset_frame_input!(inp)
        _render_tbl!(ui, list, tid, st, cols, long_rows; editable = false)
        for _ in 1:4
            reset_frame_input!(inp)
            inp.mouse_x = scroll_r.x + 20.0f0
            inp.mouse_y = scroll_r.y + 4.0f0 + 14.0f0
            reset!(list)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 420.0f0, 220.0f0), 0.2f0)
            rng2 = begin_table!(ui, tid, st, cols, length(long_rows); height = 180.0f0)
            for r in rng2
                table_row!(ui, tid, st, r, long_rows[r], cols; editable = false)
            end
            end_table!(ui, length(long_rows), rng2)
            end_frame!(ui, list)
        end
        @test ui.overlays.count > Int32(0)

        # Steady-state 0 B/frame check
        function _step_tbl_0b!(u, l, id, s, c, rows)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 420.0f0, 220.0f0), 0.016f0)
            rng = begin_table!(u, id, s, c, length(rows); height = 180.0f0)
            for r in rng
                table_row!(u, id, s, r, rows[r], c; editable = true)
            end
            end_table!(u, length(rows), rng)
            end_frame!(u, l)
            return nothing
        end
        reset_frame_input!(inp)
        _step_tbl_0b!(ui, list, tid, st, cols, data)
        @test (@allocated _step_tbl_0b!(ui, list, tid, st, cols, data)) == 0

        # Column header rects align with data column rects even when header text > col.width (D-02)
        cols_al = [
            TableColumn("Subsystem"; width = 140.0f0),
            TableColumn("Milestone"; width = 70.0f0),
            TableColumn("Notes (Long Header)"; width = 120.0f0, weight = 1.0f0),
            TableColumn("Alloc"; width = 60.0f0),
        ]
        rows_al = [["Core", "M1", "Hello", "0 B"]]
        st_al = TableState()
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 620.0f0, 220.0f0), 0.016f0)
        rng_al = begin_table!(ui, widget_id("tbl_align"), st_al, cols_al, 1; height = 180.0f0)
        for r in rng_al
            table_row!(ui, widget_id("tbl_align"), st_al, r, rows_al[r], cols_al)
        end
        end_table!(ui, 1, rng_al)
        end_frame!(ui, list)
        tbl_sid = widget_id("tbl_align")
        hdr_btns = [n.rect for n in ui.layout.nodes[1:ui.layout.count] if n.kind == NODE_BUTTON]
        cell_lbls = [n.rect for n in ui.layout.nodes[1:ui.layout.count] if n.kind == NODE_LABEL && (n.flags & Strata.NODE_FLAG_ELLIPSIS) != 0x00]
        @test length(hdr_btns) == 4 && length(cell_lbls) == 4
        @inbounds for ci in 1:4
            @test isapprox(hdr_btns[ci].x, cell_lbls[ci].x; atol = 2.0f0)
            @test isapprox(hdr_btns[ci].w, cell_lbls[ci].w; atol = 2.0f0)
        end

        # High row index (~40M) & >64 columns: no Int32 InexactError and no id collision
        cols_wide = [TableColumn("C$i"; width = 50.0f0) for i in 1:70]
        row_wide_a = ["v$i" for i in 1:70]
        row_wide_b = ["w$i" for i in 1:70]
        st_wide = TableState()
        st_wide.editing_row = Int32(40_000_000)
        st_wide.editing_col = Int32(1)
        ui_wide = UIContext(atlas, inp; node_cap = 512)
        dl_wide = DrawList(4096)
        reset_frame_input!(inp)
        begin_frame!(ui_wide, Rect(0.0f0, 0.0f0, 8000.0f0, 220.0f0), 0.016f0)
        begin_table!(ui_wide, widget_id("tbl_wide"), st_wide, cols_wide, 40_000_001; height = 180.0f0)
        table_row!(ui_wide, widget_id("tbl_wide"), st_wide, 40_000_000, row_wide_a, cols_wide; editable = true)
        table_row!(ui_wide, widget_id("tbl_wide"), st_wide, 40_000_001, row_wide_b, cols_wide; editable = true)
        end_table!(ui_wide, 40_000_001, 40_000_000:40_000_001)
        end_frame!(ui_wide, dl_wide)

        # Row 40_000_000 col 1 is NODE_TEXT_INPUT, remaining 69 + 70 = 139 are NODE_LABEL ellipsis cells
        @test count(n -> n.kind == NODE_TEXT_INPUT, ui_wide.layout.nodes[1:ui_wide.layout.count]) == 1
        cell_ids = UInt64[]
        for n in ui_wide.layout.nodes[1:ui_wide.layout.count]
            if n.kind == NODE_TEXT_INPUT || (n.kind == NODE_LABEL && (n.flags & Strata.NODE_FLAG_ELLIPSIS) != 0x00)
                push!(cell_ids, n.id.raw)
            end
        end
        @test length(cell_ids) == 140
        @test all(!=(UInt64(0)), cell_ids)
        @test length(unique(cell_ids)) == 140
    end

    @testset "Issue #3: Int32 overflow, mask growth cap, and word-fill range selection" begin
        # 1. Out-of-range selection ignored without allocating or mutating state
        st = TableState()
        table_select_row!(st, 1)
        @test table_is_row_selected(st, 1)
        len0 = length(st.selected_mask)
        for bad_r in (0, -5, Int(typemax(Int32)) + 10, 1 << 40)
            table_select_row!(st, bad_r)
            table_select_row!(st, bad_r; additive = true)
            table_select_row!(st, bad_r; range = true)
            @test st.selected_row == Int32(1)
            @test st.anchor_row == Int32(1)
            @test table_is_row_selected(st, 1)
            @test !table_is_row_selected(st, bad_r)
            @test length(st.selected_mask) == len0
            @test isempty(st.selected_ranges)
        end

        # 2. Mask growth cap + sorted range list above 8,388,608 rows (no 256 MiB allocation)
        st_big = TableState()
        table_select_row!(st_big, Int(typemax(Int32)))
        @test st_big.selected_row == typemax(Int32)
        @test table_is_row_selected(st_big, Int(typemax(Int32)))
        @test !table_is_row_selected(st_big, 1)
        @test length(st_big.selected_mask) == 4

        table_select_row!(st_big, Int(typemax(Int32)); additive = true)
        @test st_big.selected_row == Int32(0)
        @test !table_is_row_selected(st_big, Int(typemax(Int32)))
        @test length(st_big.selected_mask) == 4

        # Shift-select 1..20_000_000 spans across the 8,388,608-row dense mask cap
        st_20m = TableState()
        table_select_row!(st_20m, 1)
        table_select_row!(st_20m, 20_000_000; range = true)
        @test length(st_20m.selected_mask) <= Strata._TABLE_MAX_MASK_WORDS
        @test table_is_row_selected(st_20m, 1)
        @test table_is_row_selected(st_20m, 8_388_608)
        @test table_is_row_selected(st_20m, 8_388_609)
        @test table_is_row_selected(st_20m, 10_000_000)
        @test table_is_row_selected(st_20m, 20_000_000)
        @test !table_is_row_selected(st_20m, 20_000_001)

        # Ctrl-click 10M then 11M keeps both selected without growing dense mask
        st_cc = TableState()
        table_select_row!(st_cc, 10_000_000; additive = true)
        table_select_row!(st_cc, 11_000_000; additive = true)
        @test table_is_row_selected(st_cc, 10_000_000)
        @test table_is_row_selected(st_cc, 11_000_000)
        @test !table_is_row_selected(st_cc, 10_500_000)
        @test length(st_cc.selected_mask) == 4

        # Ctrl-click 10M again toggles it off while keeping 11M
        table_select_row!(st_cc, 10_000_000; additive = true)
        @test !table_is_row_selected(st_cc, 10_000_000)
        @test table_is_row_selected(st_cc, 11_000_000)

        # Reverse Shift-select from anchor 20M down to row 5
        table_select_row!(st_20m, 20_000_000)
        table_select_row!(st_20m, 5; range = true)
        @test !table_is_row_selected(st_20m, 4)
        @test table_is_row_selected(st_20m, 5)
        @test table_is_row_selected(st_20m, 8_388_608)
        @test table_is_row_selected(st_20m, 8_388_609)
        @test table_is_row_selected(st_20m, 10_000_000)
        @test table_is_row_selected(st_20m, 20_000_000)
        @test !table_is_row_selected(st_20m, 20_000_001)

        # Split and re-merge a range above cap via Ctrl-click
        table_select_row!(st_20m, 15_000_000; additive = true)
        @test table_is_row_selected(st_20m, 14_999_999)
        @test !table_is_row_selected(st_20m, 15_000_000)
        @test table_is_row_selected(st_20m, 15_000_001)
        table_select_row!(st_20m, 15_000_000; additive = true)
        @test table_is_row_selected(st_20m, 15_000_000)
        @test length(st_20m.selected_ranges) == 1

        # Full range 1..Int(typemax(Int32)) & clear
        st_rng = TableState()
        table_select_row!(st_rng, 1)
        table_select_row!(st_rng, Int(typemax(Int32)); range = true)
        @test length(st_rng.selected_mask) <= Strata._TABLE_MAX_MASK_WORDS
        @test length(st_rng.selected_ranges) == 1
        @test table_is_row_selected(st_rng, 1)
        @test table_is_row_selected(st_rng, Strata._TABLE_MAX_MASK_ROWS)
        @test table_is_row_selected(st_rng, Strata._TABLE_MAX_MASK_ROWS + 1)
        @test table_is_row_selected(st_rng, 10_000_000)
        @test table_is_row_selected(st_rng, 1_000_000_000)
        @test table_is_row_selected(st_rng, Int(typemax(Int32)) - 1)
        @test table_is_row_selected(st_rng, Int(typemax(Int32)))
        @test (@allocated table_is_row_selected(st_rng, 10_000_000)) == 0
        table_clear_selection!(st_rng)
        @test !table_is_row_selected(st_rng, 10_000_000)
        @test isempty(st_rng.selected_ranges)

        # 3. Word-fill range selection accuracy across 64-bit word boundaries
        st_w = TableState()
        table_select_row!(st_w, 64)
        table_select_row!(st_w, 64; range = true)
        @test table_is_row_selected(st_w, 64)
        @test !table_is_row_selected(st_w, 63)
        @test !table_is_row_selected(st_w, 65)

        table_select_row!(st_w, 63)
        table_select_row!(st_w, 66; range = true)
        for r in 63:66
            @test table_is_row_selected(st_w, r)
        end
        @test !table_is_row_selected(st_w, 62)
        @test !table_is_row_selected(st_w, 67)

        table_select_row!(st_w, 1)
        table_select_row!(st_w, 200; range = true)
        @test all(r -> table_is_row_selected(st_w, r), 1:200)
        @test !table_is_row_selected(st_w, 201)

        # Additive range preserves earlier bit outside range
        table_clear_selection!(st_w)
        table_select_row!(st_w, 3)
        table_select_row!(st_w, 63; additive = true)
        table_select_row!(st_w, 130; additive = true, range = true)
        @test table_is_row_selected(st_w, 3)
        @test !table_is_row_selected(st_w, 62)
        @test all(r -> table_is_row_selected(st_w, r), 63:130)
        @test !table_is_row_selected(st_w, 131)

        # 4. Rendering & interaction for row_idx > typemax(Int32) and total_rows > typemax(Int32)
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui_hi = UIContext(atlas, inp; node_cap = 512)
        dl_hi = DrawList(4096)
        cols_hi = [TableColumn("C$i"; width = 50.0f0) for i in 1:70]
        row_a = ["a$i" for i in 1:70]
        row_b = ["b$i" for i in 1:70]
        st_hi = TableState()
        total_hi = 3_000_000_000
        r_hi1 = 2_147_483_700
        r_hi2 = 2_147_483_701

        reset_frame_input!(inp)
        begin_frame!(ui_hi, Rect(0.0f0, 0.0f0, 8000.0f0, 220.0f0), 0.016f0)
        begin_table!(ui_hi, widget_id("tbl_hi"), st_hi, cols_hi, total_hi; height = 180.0f0)
        table_row!(ui_hi, widget_id("tbl_hi"), st_hi, r_hi1, row_a, cols_hi; editable = true)
        table_row!(ui_hi, widget_id("tbl_hi"), st_hi, r_hi2, row_b, cols_hi; editable = true)
        end_table!(ui_hi, total_hi, 1:2)
        end_frame!(ui_hi, dl_hi)

        hi_ids = UInt64[]
        for n in ui_hi.layout.nodes[1:ui_hi.layout.count]
            if n.kind == NODE_TEXT_INPUT || (n.kind == NODE_LABEL && (n.flags & Strata.NODE_FLAG_ELLIPSIS) != 0x00)
                push!(hi_ids, n.id.raw)
            end
        end
        @test length(hi_ids) == 140
        @test all(!=(UInt64(0)), hi_ids)
        @test length(unique(hi_ids)) == 140

        # Hover/click & KEY_DOWN/KEY_UP over huge table without InexactError
        tbl_r = widget_rect(ui_hi, widget_id("tbl_hi"))
        for k in (KEY_DOWN, KEY_UP)
            reset_frame_input!(inp)
            inp.mouse_x = tbl_r.x + 20.0f0
            inp.mouse_y = tbl_r.y + 18.0f0
            inp.mouse_clicked = true
            inp.last_key = k
            reset!(dl_hi)
            begin_frame!(ui_hi, Rect(0.0f0, 0.0f0, 8000.0f0, 220.0f0), 0.016f0)
            begin_table!(ui_hi, widget_id("tbl_hi"), st_hi, cols_hi, total_hi; height = 180.0f0)
            table_row!(ui_hi, widget_id("tbl_hi"), st_hi, r_hi1, row_a, cols_hi; editable = true)
            table_row!(ui_hi, widget_id("tbl_hi"), st_hi, r_hi2, row_b, cols_hi; editable = true)
            end_table!(ui_hi, total_hi, 1:2)
            end_frame!(ui_hi, dl_hi)
        end
    end

    @testset "Issue #31: Two tables side-by-side do not collide on cell tooltips or inline edit IDs" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp; node_cap = 512)
        list = DrawList(4096)
        vp = Rect(0.0f0, 0.0f0, 900.0f0, 300.0f0)
        tid_a = widget_id("tbl_a")
        tid_b = widget_id("tbl_b")
        cols = [
            TableColumn("C1"; width = 90.0f0),
            TableColumn("C2"; width = 90.0f0),
            TableColumn("C3"; width = 90.0f0),
        ]
        rows_a = [
            ["A1_LongCellText", "A1_LongCellText_Col2Overflow", "A1_LongCellText_Col3Overflow"],
            ["A2_LongCellText", "A2_LongCellText_Col2Overflow", "A2_LongCellText_Col3Overflow"],
            ["A3_LongCellText", "A3_ExtremelyLongOverflowingCellTextForTableATooltip", "A3_LongCellText_Col3Overflow"],
        ]
        rows_b = [
            ["B1_LongCellText", "B1_LongCellText_Col2Overflow", "B1_LongCellText_Col3Overflow"],
            ["B2_LongCellText", "B2_LongCellText_Col2Overflow", "B2_LongCellText_Col3Overflow"],
            ["B3_LongCellText", "B3_ExtremelyLongOverflowingCellTextForTableBTooltip", "B3_LongCellText_Col3Overflow"],
        ]
        st_a = TableState()
        st_b = TableState()

        function _render_two_tables!(u, l, v, ida, idb, sa, sb, c, ra, rb; editable = false)
            reset!(l)
            begin_frame!(u, v, 0.2f0)
            begin_hstack!(u; gap = 16.0f0)
            va = begin_table!(u, ida, sa, c, length(ra); height = 220.0f0)
            for r in va
                table_row!(u, ida, sa, r, ra[r], c; editable = editable)
            end
            end_table!(u, length(ra), va)
            vb = begin_table!(u, idb, sb, c, length(rb); height = 220.0f0)
            for r in vb
                table_row!(u, idb, sb, r, rb[r], c; editable = editable)
            end
            end_table!(u, length(rb), vb)
            end_container!(u)
            end_frame!(u, l)
            return nothing
        end

        reset_frame_input!(inp)
        _render_two_tables!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b)
        @test ui.id_depth == Int32(0)

        # Cell IDs across both tables must be unique (no collision)
        cell_ids = UInt64[]
        for n in ui.layout.nodes[1:ui.layout.count]
            if n.kind == NODE_LABEL && (n.flags & Strata.NODE_FLAG_ELLIPSIS) != 0x00
                push!(cell_ids, n.id.raw)
            end
        end
        @test length(cell_ids) == 18
        @test length(unique(cell_ids)) == 18

        # Hover row 3, col 2 in Table A (first table in draw order) -> tooltip must fire
        ra_rect = widget_rect(ui, tid_a)
        rb_rect = widget_rect(ui, tid_b)
        @test ra_rect.w > 0.0f0 && rb_rect.w > 0.0f0
        for _ in 1:4
            reset_frame_input!(inp)
            inp.mouse_x = ra_rect.x + 4.0f0 + 4.0f0 + 90.0f0 + 4.0f0 + 30.0f0
            inp.mouse_y = ra_rect.y + 4.0f0 + 28.0f0 * 2.5f0
            _render_two_tables!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b)
        end
        @test ui.overlays.count > Int32(0)

        # Hover row 3, col 2 in Table B -> tooltip must also fire
        for _ in 1:4
            reset_frame_input!(inp)
            inp.mouse_x = rb_rect.x + 4.0f0 + 4.0f0 + 90.0f0 + 4.0f0 + 30.0f0
            inp.mouse_y = rb_rect.y + 4.0f0 + 28.0f0 * 2.5f0
            _render_two_tables!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b)
        end
        @test ui.overlays.count > Int32(0)

        # Double-click row 2, col 1 in Table A; even if Table B is also editing (2, 1), typing 'Z' edits Table A
        reset_frame_input!(inp)
        inp.mouse_x = ra_rect.x + 30.0f0
        inp.mouse_y = ra_rect.y + 4.0f0 + 28.0f0 * 1.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _render_two_tables!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b; editable = true)
        @test st_a.editing_row == Int32(2) && st_a.editing_col == Int32(1)
        @test st_b.editing_row == Int32(0)

        st_b.editing_row = Int32(2)
        st_b.editing_col = Int32(1)
        Strata._tb_seed_text!(st_b.edit_buf, "B_orig")
        reset_frame_input!(inp)
        inp.text_buf[1] = UInt8('Z')
        inp.text_len = Int32(1)
        _render_two_tables!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b; editable = true)
        @test endswith(text_buffer_string(st_a.edit_buf), "Z")
        @test text_buffer_string(st_b.edit_buf) == "B_orig"

        # 0 B/frame steady state with two side-by-side tables
        function _step_two_tables_0b!(u, l, v, ida, idb, sa, sb, c, ra, rb)
            reset!(l)
            begin_frame!(u, v, 0.016f0)
            begin_hstack!(u; gap = 16.0f0)
            va = begin_table!(u, ida, sa, c, length(ra); height = 220.0f0)
            for r in va
                table_row!(u, ida, sa, r, ra[r], c; editable = true)
            end
            end_table!(u, length(ra), va)
            vb = begin_table!(u, idb, sb, c, length(rb); height = 220.0f0)
            for r in vb
                table_row!(u, idb, sb, r, rb[r], c; editable = true)
            end
            end_table!(u, length(rb), vb)
            end_container!(u)
            end_frame!(u, l)
            return nothing
        end
        st_a.editing_row = Int32(0); st_a.editing_col = Int32(0)
        st_b.editing_row = Int32(0); st_b.editing_col = Int32(0)
        reset_frame_input!(inp)
        _step_two_tables_0b!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b)
        @test (@allocated _step_two_tables_0b!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b)) == 0
    end

    @testset "Issue #34: Gap double-click ignored and Esc/Return handled for scrolled-out edits" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp; node_cap = 512)
        list = DrawList(4096)
        vp = Rect(0.0f0, 0.0f0, 900.0f0, 260.0f0)
        tid = widget_id("tbl_34")
        cols = [
            TableColumn("C1"; width = 100.0f0),
            TableColumn("C2"; width = 100.0f0),
            TableColumn("C3"; width = 100.0f0),
            TableColumn("C4"; width = 100.0f0),
        ]
        rows = [["R$(r)_1", "R$(r)_2", "R$(r)_3", "R$(r)_4"] for r in 1:100]
        st = TableState()

        function _step34!(u, l, v, id, s, c, rvec)
            reset!(l)
            begin_frame!(u, v, 0.016f0)
            rng = begin_table!(u, id, s, c, length(rvec); height = 180.0f0)
            for r in rng
                table_row!(u, id, s, r, rvec[r], c; editable = true)
            end
            end_table!(u, length(rvec), rng)
            end_frame!(u, l)
            return rng
        end

        reset_frame_input!(inp)
        _step34!(ui, list, vp, tid, st, cols, rows)
        scroll_r = widget_rect(ui, tid)
        @test scroll_r.w > 600.0f0
        row2_y = scroll_r.y + 4.0f0 + 28.0f0 * 1.5f0
        row_x0 = scroll_r.x + 4.0f0 # scroll inner x

        # 1a. Double-clicking each column center edits that exact column
        for ci in 1:4
            st.editing_row = Int32(0); st.editing_col = Int32(0)
            reset_frame_input!(inp)
            inp.mouse_x = row_x0 + 4.0f0 + Float32(ci - 1) * 104.0f0 + 50.0f0
            inp.mouse_y = row2_y
            inp.mouse_clicked = true
            inp.mouse_double_clicked = true
            _step34!(ui, list, vp, tid, st, cols, rows)
            @test st.editing_row == Int32(2)
            @test st.editing_col == Int32(ci)
        end

        # 1b. Double-clicking left padding, 4-px gap between col 3 & 4, or blank area right of col 4 must NOT edit col 1
        gap34_x = row_x0 + 4.0f0 + 3.0f0 * 100.0f0 + 2.0f0 * 4.0f0 + 2.0f0
        for bad_x in (row_x0 + 1.0f0, gap34_x, row_x0 + 520.0f0)
            st.editing_row = Int32(0); st.editing_col = Int32(0)
            reset_frame_input!(inp)
            inp.mouse_x = bad_x
            inp.mouse_y = row2_y
            inp.mouse_clicked = true
            inp.mouse_double_clicked = true
            _step34!(ui, list, vp, tid, st, cols, rows)
            @test st.editing_row == Int32(0)
            @test st.editing_col == Int32(0)
        end

        # 2. Esc while editing row is scrolled out of view must cancel edit & clear quit flag
        reset_frame_input!(inp)
        inp.mouse_x = row_x0 + 4.0f0 + 50.0f0
        inp.mouse_y = scroll_r.y + 4.0f0 + 28.0f0 * 2.5f0 # row 3
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step34!(ui, list, vp, tid, st, cols, rows)
        @test st.editing_row == Int32(3) && st.editing_col == Int32(1)

        # Scroll down until row 3 is outside visible range
        vis = 1:1
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = scroll_r.x + 50.0f0
            inp.mouse_y = scroll_r.y + 50.0f0
            inp.wheel_y = -20.0f0
            vis = _step34!(ui, list, vp, tid, st, cols, rows)
            !(3 in vis) && break
        end
        @test !(3 in vis)

        # Plain window close (no KEY_ESCAPE) preserves quit = true
        reset_frame_input!(inp)
        inp.quit = true
        _step34!(ui, list, vp, tid, st, cols, rows)
        @test inp.quit == true
        @test st.editing_row == Int32(3)

        # Esc cancels scrolled-out edit and clears quit
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        _step34!(ui, list, vp, tid, st, cols, rows)
        @test inp.quit == false
        @test st.editing_row == Int32(0)
        @test st.editing_col == Int32(0)

        # Scroll back to top: no stale NODE_TEXT_INPUT emitted
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = scroll_r.x + 50.0f0
            inp.mouse_y = scroll_r.y + 50.0f0
            inp.wheel_y = 20.0f0
            vis = _step34!(ui, list, vp, tid, st, cols, rows)
            (3 in vis) && break
        end
        @test 3 in vis
        @test !any(n -> n.kind == NODE_TEXT_INPUT, ui.layout.nodes[1:ui.layout.count])

        # Return commits scrolled-out edit cleanly
        reset_frame_input!(inp)
        inp.mouse_x = row_x0 + 4.0f0 + 50.0f0
        inp.mouse_y = scroll_r.y + 4.0f0 + 28.0f0 * 2.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step34!(ui, list, vp, tid, st, cols, rows)
        @test st.editing_row == Int32(3) && st.editing_col == Int32(1)
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = scroll_r.x + 50.0f0
            inp.mouse_y = scroll_r.y + 50.0f0
            inp.wheel_y = -20.0f0
            vis = _step34!(ui, list, vp, tid, st, cols, rows)
            !(3 in vis) && break
        end
        @test !(3 in vis)
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step34!(ui, list, vp, tid, st, cols, rows)
        @test st.edit_committed == false
        @test st.edit_pending_commit == true
        @test st.editing_row == Int32(3)
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = scroll_r.x + 50.0f0
            inp.mouse_y = scroll_r.y + 50.0f0
            inp.wheel_y = 20.0f0
            vis = _step34!(ui, list, vp, tid, st, cols, rows)
            st.edit_committed && break
        end
        @test 3 in vis
        @test st.edit_committed == true
        @test st.edit_commit_row == Int32(3)
        @test st.edit_commit_col == Int32(1)
        @test st.editing_row == Int32(0)
        @test st.editing_col == Int32(0)

        # Character typed in the same frame as KEY_RETURN is preserved
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = scroll_r.x + 50.0f0
            inp.mouse_y = scroll_r.y + 50.0f0
            inp.wheel_y = 20.0f0
            vis = _step34!(ui, list, vp, tid, st, cols, rows)
            (2 in vis) && break
        end
        reset_frame_input!(inp)
        inp.mouse_x = row_x0 + 4.0f0 + 50.0f0
        inp.mouse_y = row2_y
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step34!(ui, list, vp, tid, st, cols, rows)
        @test st.editing_row == Int32(2) && st.editing_col == Int32(1)
        # Idle frame so ui_text_input! acquires focus
        reset_frame_input!(inp)
        _step34!(ui, list, vp, tid, st, cols, rows)
        reset_frame_input!(inp)
        inp.text_buf[1] = UInt8('!')
        inp.text_len = Int32(1)
        inp.last_key = KEY_RETURN
        _step34!(ui, list, vp, tid, st, cols, rows)
        @test st.edit_committed == true
        @test occursin("!", text_buffer_string(st.edit_buf))
    end

    @testset "Issue #51: Inline edit cancels when editing row is deleted" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp; node_cap = 512)
        list = DrawList(4096)
        vp = Rect(0.0f0, 0.0f0, 600.0f0, 260.0f0)
        tid = widget_id("tbl_51")
        cols = [
            TableColumn("C1"; width = 100.0f0),
            TableColumn("C2"; width = 100.0f0),
        ]

        function _step51!(u, l, v, id, s, c, rvec)
            reset!(l)
            begin_frame!(u, v, 0.016f0)
            rng = begin_table!(u, id, s, c, length(rvec); height = 180.0f0)
            for r in rng
                table_row!(u, id, s, r, rvec[r], c; editable = true)
            end
            end_table!(u, length(rvec), rng)
            end_frame!(u, l)
            return rng
        end

        # S5b: Return after rows deleted must not commit a phantom row
        rows40 = [["R$(r)_1", "R$(r)_2"] for r in 1:40]
        st = TableState()
        reset_frame_input!(inp)
        _step51!(ui, list, vp, tid, st, cols, rows40)
        scroll_r = widget_rect(ui, tid)
        @test scroll_r.w > 200.0f0

        # Double-click row 6 col 1
        reset_frame_input!(inp)
        inp.mouse_x = scroll_r.x + 4.0f0 + 4.0f0 + 50.0f0
        inp.mouse_y = scroll_r.y + 4.0f0 + 28.0f0 * 5.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step51!(ui, list, vp, tid, st, cols, rows40)
        @test st.editing_row == Int32(6)
        @test st.editing_col == Int32(1)

        # Idle frame so editor acquires focus, then type '!'
        reset_frame_input!(inp)
        _step51!(ui, list, vp, tid, st, cols, rows40)
        reset_frame_input!(inp)
        inp.text_buf[1] = UInt8('!')
        inp.text_len = Int32(1)
        _step51!(ui, list, vp, tid, st, cols, rows40)
        @test endswith(text_buffer_string(st.edit_buf), "!")

        # Shrink rows to 4 and press KEY_RETURN
        rows4 = rows40[1:4]
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step51!(ui, list, vp, tid, st, cols, rows4)
        @test st.edit_committed == false
        @test st.edit_commit_row == Int32(0)
        @test st.editing_row == Int32(0)
        @test st.editing_col == Int32(0)
        @test ui.focus.focused_id == WIDGET_ID_NONE
        @test !any(n -> n.kind == NODE_TEXT_INPUT, ui.layout.nodes[1:ui.layout.count])

        # S5d/S5e: Idle frames after row deletion cancel stale editor, and regrow does not resurrect it
        st2 = TableState()
        reset_frame_input!(inp)
        _step51!(ui, list, vp, tid, st2, cols, rows40)
        reset_frame_input!(inp)
        inp.mouse_x = scroll_r.x + 4.0f0 + 4.0f0 + 50.0f0
        inp.mouse_y = scroll_r.y + 4.0f0 + 28.0f0 * 5.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step51!(ui, list, vp, tid, st2, cols, rows40)
        @test st2.editing_row == Int32(6)
        @test st2.editing_col == Int32(1)

        reset_frame_input!(inp)
        inp.text_buf[1] = UInt8('S')
        inp.text_len = Int32(1)
        _step51!(ui, list, vp, tid, st2, cols, rows40)
        @test endswith(text_buffer_string(st2.edit_buf), "S")

        # Shrink to 4 rows and run 30 idle frames (no keys)
        reset_frame_input!(inp)
        _step51!(ui, list, vp, tid, st2, cols, rows4)
        @test st2.editing_row == Int32(0)
        @test st2.editing_col == Int32(0)
        @test st2.edit_committed == false
        @test ui.focus.focused_id == WIDGET_ID_NONE
        for _ in 1:29
            reset_frame_input!(inp)
            _step51!(ui, list, vp, tid, st2, cols, rows4)
        end
        @test st2.editing_row == Int32(0)
        @test st2.editing_col == Int32(0)
        @test st2.edit_committed == false
        @test ui.focus.focused_id == WIDGET_ID_NONE

        # Regrow back to 40 rows: stale editor must NOT reappear
        reset_frame_input!(inp)
        _step51!(ui, list, vp, tid, st2, cols, rows40)
        @test st2.editing_row == Int32(0)
        @test !any(n -> n.kind == NODE_TEXT_INPUT, ui.layout.nodes[1:ui.layout.count])

        # All rows deleted (total_rows == 0) + Return
        st3 = TableState()
        reset_frame_input!(inp)
        inp.mouse_x = scroll_r.x + 4.0f0 + 4.0f0 + 50.0f0
        inp.mouse_y = scroll_r.y + 4.0f0 + 28.0f0 * 1.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step51!(ui, list, vp, tid, st3, cols, rows40)
        @test st3.editing_row == Int32(2)
        @test st3.editing_col == Int32(1)
        rows0 = Vector{String}[]
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step51!(ui, list, vp, tid, st3, cols, rows0)
        @test st3.edit_committed == false
        @test st3.editing_row == Int32(0)
        @test st3.editing_col == Int32(0)

        # Last-row boundary: editing_row == total_rows (row 6 of 6) commits cleanly
        rows6 = rows40[1:6]
        st_last = TableState()
        reset_frame_input!(inp)
        _step51!(ui, list, vp, tid, st_last, cols, rows6)
        reset_frame_input!(inp)
        inp.mouse_x = scroll_r.x + 4.0f0 + 4.0f0 + 50.0f0
        inp.mouse_y = scroll_r.y + 4.0f0 + 28.0f0 * 5.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step51!(ui, list, vp, tid, st_last, cols, rows6)
        @test st_last.editing_row == Int32(6)
        @test st_last.editing_col == Int32(1)
        reset_frame_input!(inp)
        _step51!(ui, list, vp, tid, st_last, cols, rows6)
        reset_frame_input!(inp)
        inp.text_buf[1] = UInt8('L')
        inp.text_len = Int32(1)
        _step51!(ui, list, vp, tid, st_last, cols, rows6)
        @test endswith(text_buffer_string(st_last.edit_buf), "L")
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step51!(ui, list, vp, tid, st_last, cols, rows6)
        @test st_last.edit_committed == true
        @test st_last.edit_commit_row == Int32(6)
        @test st_last.edit_commit_col == Int32(1)
        @test st_last.editing_row == Int32(0)
        @test st_last.editing_col == Int32(0)

        # Off-by-one boundary: total_rows == editing_row - 1 (5 rows while editing row 6) cancels edit
        st_bdy = TableState()
        reset_frame_input!(inp)
        _step51!(ui, list, vp, tid, st_bdy, cols, rows6)
        reset_frame_input!(inp)
        inp.mouse_x = scroll_r.x + 4.0f0 + 4.0f0 + 50.0f0
        inp.mouse_y = scroll_r.y + 4.0f0 + 28.0f0 * 5.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step51!(ui, list, vp, tid, st_bdy, cols, rows6)
        @test st_bdy.editing_row == Int32(6)
        @test st_bdy.editing_col == Int32(1)
        reset_frame_input!(inp)
        _step51!(ui, list, vp, tid, st_bdy, cols, rows6)
        rows5 = rows40[1:5]
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step51!(ui, list, vp, tid, st_bdy, cols, rows5)
        @test st_bdy.edit_committed == false
        @test st_bdy.edit_commit_row == Int32(0)
        @test st_bdy.editing_row == Int32(0)
        @test st_bdy.editing_col == Int32(0)
        @test ui.focus.focused_id == WIDGET_ID_NONE
    end

    @testset "Issue #52: Inline edit only commits/cancels when its editor is focused" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp; node_cap = 512)
        list = DrawList(4096)
        vp = Rect(0.0f0, 0.0f0, 800.0f0, 360.0f0)
        cols = [
            TableColumn("C1"; width = 100.0f0),
            TableColumn("C2"; width = 100.0f0),
        ]

        # S8: Another ui_text_input! has focus -> Return/Escape must NOT commit or cancel table edit
        tid_s8 = widget_id("tbl_52_s8")
        other_id = widget_id("other_input_52")
        other_tb = TextBuffer("hello")
        rows10 = [["R$(r)_1", "R$(r)_2"] for r in 1:10]
        st_s8 = TableState()

        function _step_s8!(u, l, v, tid, st, c, rvec, oid, otb; input_first = false)
            reset!(l)
            begin_frame!(u, v, 0.016f0)
            begin_vstack!(u; gap = 8.0f0)
            if input_first
                ui_text_input!(u, oid, otb; width = 200.0f0, height = 30.0f0)
            end
            rng = begin_table!(u, tid, st, c, length(rvec); height = 220.0f0)
            for r in rng
                table_row!(u, tid, st, r, rvec[r], c; editable = true)
            end
            end_table!(u, length(rvec), rng)
            if !input_first
                ui_text_input!(u, oid, otb; width = 200.0f0, height = 30.0f0)
            end
            end_container!(u)
            end_frame!(u, l)
            return rng
        end

        reset_frame_input!(inp)
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb)
        scroll_r = widget_rect(ui, tid_s8)
        other_r = widget_rect(ui, other_id)
        @test scroll_r.w > 200.0f0 && other_r.w > 100.0f0

        # Double-click row 5 col 1 to start editing
        reset_frame_input!(inp)
        inp.mouse_x = scroll_r.x + 4.0f0 + 4.0f0 + 50.0f0
        inp.mouse_y = scroll_r.y + 4.0f0 + 28.0f0 * 4.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb)
        @test st_s8.editing_row == Int32(5)
        @test st_s8.editing_col == Int32(1)

        # Idle frame so table editor acquires focus
        reset_frame_input!(inp)
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb)
        ed_focus = ui.focus.focused_id
        @test ed_focus != WIDGET_ID_NONE
        @test ed_focus != other_id
        ed_node_idx = findfirst(n -> n.kind == NODE_TEXT_INPUT && n.id == ed_focus, ui.layout.nodes[1:ui.layout.count])
        @test ed_node_idx !== nothing
        ed_rect = ui.layout.nodes[ed_node_idx].rect

        # Click other ui_text_input! to move focus away
        reset_frame_input!(inp)
        inp.mouse_x = other_r.x + 20.0f0
        inp.mouse_y = other_r.y + 15.0f0
        inp.mouse_clicked = true
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb)
        @test ui.focus.focused_id == other_id
        @test ui.focus.focused_id != ed_focus
        @test st_s8.editing_row == Int32(5)

        # Press Return while other_id is focused -> must NOT commit table edit
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb)
        @test st_s8.edit_committed == false
        @test st_s8.editing_row == Int32(5)
        @test st_s8.editing_col == Int32(1)
        @test ui.focus.focused_id == other_id

        # Press Escape while other_id is focused -> must NOT cancel table edit
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb)
        @test st_s8.editing_row == Int32(5)
        @test st_s8.edit_committed == false

        # Reverse layout order (other_id emitted BEFORE table):
        # focus other_id, Return does not commit, Escape blurs other_id to WIDGET_ID_NONE before table runs and still must NOT cancel table edit
        reset_frame_input!(inp)
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb; input_first = true)
        other_r2 = widget_rect(ui, other_id)
        reset_frame_input!(inp)
        inp.mouse_x = other_r2.x + 20.0f0
        inp.mouse_y = other_r2.y + 15.0f0
        inp.mouse_clicked = true
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb; input_first = true)
        @test ui.focus.focused_id == other_id
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb; input_first = true)
        @test st_s8.edit_committed == false
        @test st_s8.editing_row == Int32(5)
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb; input_first = true)
        @test ui.focus.focused_id == WIDGET_ID_NONE
        @test st_s8.editing_row == Int32(5)
        @test st_s8.edit_committed == false

        # Click back on table's inline editor rect -> focus returns to ed_focus -> Return commits
        reset_frame_input!(inp)
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb)
        reset_frame_input!(inp)
        inp.mouse_x = ed_rect.x + 10.0f0
        inp.mouse_y = ed_rect.y + 10.0f0
        inp.mouse_clicked = true
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb)
        @test ui.focus.focused_id == ed_focus
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step_s8!(ui, list, vp, tid_s8, st_s8, cols, rows10, other_id, other_tb)
        @test st_s8.edit_committed == true
        @test st_s8.edit_commit_row == Int32(5)
        @test st_s8.edit_commit_col == Int32(1)
        @test st_s8.editing_row == Int32(0)

        # S7: Two tables each with a pending edit — one Return commits only the focused one
        tid_a = widget_id("tbl_52_a")
        tid_b = widget_id("tbl_52_b")
        rows_a = [["A$(r)_1", "A$(r)_2"] for r in 1:6]
        rows_b = [["B$(r)_1", "B$(r)_2"] for r in 1:6]
        st_a = TableState()
        st_b = TableState()

        function _step_s7!(u, l, v, ida, idb, sa, sb, c, ra, rb)
            reset!(l)
            begin_frame!(u, v, 0.016f0)
            begin_hstack!(u; gap = 16.0f0)
            va = begin_table!(u, ida, sa, c, length(ra); height = 220.0f0)
            for r in va
                table_row!(u, ida, sa, r, ra[r], c; editable = true)
            end
            end_table!(u, length(ra), va)
            vb = begin_table!(u, idb, sb, c, length(rb); height = 220.0f0)
            for r in vb
                table_row!(u, idb, sb, r, rb[r], c; editable = true)
            end
            end_table!(u, length(rb), vb)
            end_container!(u)
            end_frame!(u, l)
            return nothing
        end

        reset_frame_input!(inp)
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b)
        ra_rect = widget_rect(ui, tid_a)
        rb_rect = widget_rect(ui, tid_b)
        @test ra_rect.w > 100.0f0 && rb_rect.w > 100.0f0

        # S7a: Table B focused (drawn second)
        reset_frame_input!(inp)
        inp.mouse_x = ra_rect.x + 30.0f0
        inp.mouse_y = ra_rect.y + 4.0f0 + 28.0f0 * 1.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b)
        reset_frame_input!(inp)
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b)

        reset_frame_input!(inp)
        inp.mouse_x = rb_rect.x + 30.0f0
        inp.mouse_y = rb_rect.y + 4.0f0 + 28.0f0 * 1.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b)
        reset_frame_input!(inp)
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b)
        @test st_a.editing_row == Int32(2)
        @test st_b.editing_row == Int32(2)

        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a, st_b, cols, rows_a, rows_b)
        @test st_b.edit_committed == true
        @test st_b.edit_commit_row == Int32(2)
        @test st_b.editing_row == Int32(0)
        @test st_a.edit_committed == false
        @test st_a.editing_row == Int32(2)

        # S7b: Table A focused (drawn first) — Table B must NOT commit in the same frame!
        st_a2 = TableState()
        st_b2 = TableState()
        reset_frame_input!(inp)
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a2, st_b2, cols, rows_a, rows_b)

        reset_frame_input!(inp)
        inp.mouse_x = rb_rect.x + 30.0f0
        inp.mouse_y = rb_rect.y + 4.0f0 + 28.0f0 * 2.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a2, st_b2, cols, rows_a, rows_b)
        reset_frame_input!(inp)
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a2, st_b2, cols, rows_a, rows_b)

        reset_frame_input!(inp)
        inp.mouse_x = ra_rect.x + 30.0f0
        inp.mouse_y = ra_rect.y + 4.0f0 + 28.0f0 * 1.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a2, st_b2, cols, rows_a, rows_b)
        reset_frame_input!(inp)
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a2, st_b2, cols, rows_a, rows_b)
        @test st_a2.editing_row == Int32(2)
        @test st_b2.editing_row == Int32(3)

        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a2, st_b2, cols, rows_a, rows_b)
        @test st_a2.edit_committed == true
        @test st_a2.edit_commit_row == Int32(2)
        @test st_a2.editing_row == Int32(0)
        @test st_b2.edit_committed == false
        @test st_b2.editing_row == Int32(3)

        # S7c: Neither focused (ui.focus.focused_id == WIDGET_ID_NONE) -> Return does NOT commit st_b2
        @test ui.focus.focused_id == WIDGET_ID_NONE
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step_s7!(ui, list, vp, tid_a, tid_b, st_a2, st_b2, cols, rows_a, rows_b)
        @test st_b2.edit_committed == false
        @test st_b2.editing_row == Int32(3)

        # Unfocused Escape swallowing: clicking blank space blurs editor, Escape must clear quit instead of quitting app
        st_esc = TableState()
        tid_esc = widget_id("tbl_52_esc")
        function _step_esc!(u, l, v, tid, st, c, rvec)
            reset!(l)
            begin_frame!(u, v, 0.016f0)
            rng = begin_table!(u, tid, st, c, length(rvec); height = 180.0f0)
            for r in rng
                table_row!(u, tid, st, r, rvec[r], c; editable = true)
            end
            end_table!(u, length(rvec), rng)
            end_frame!(u, l)
            return rng
        end
        reset_frame_input!(inp)
        _step_esc!(ui, list, vp, tid_esc, st_esc, cols, rows_a)
        esc_rect = widget_rect(ui, tid_esc)
        reset_frame_input!(inp)
        inp.mouse_x = esc_rect.x + 30.0f0
        inp.mouse_y = esc_rect.y + 4.0f0 + 28.0f0 * 1.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step_esc!(ui, list, vp, tid_esc, st_esc, cols, rows_a)
        @test st_esc.editing_row == Int32(2)
        reset_frame_input!(inp)
        _step_esc!(ui, list, vp, tid_esc, st_esc, cols, rows_a)
        # Click blank space below the table (non-focusable) -> focused_id becomes WIDGET_ID_NONE
        reset_frame_input!(inp)
        inp.mouse_x = 700.0f0
        inp.mouse_y = 340.0f0
        inp.mouse_clicked = true
        _step_esc!(ui, list, vp, tid_esc, st_esc, cols, rows_a)
        @test ui.focus.focused_id == WIDGET_ID_NONE
        @test st_esc.editing_row == Int32(2)
        # Plain window close without KEY_ESCAPE preserves quit = true
        reset_frame_input!(inp)
        inp.quit = true
        _step_esc!(ui, list, vp, tid_esc, st_esc, cols, rows_a)
        @test inp.quit == true
        # KEY_ESCAPE while edit is pending (even unfocused) must swallow Escape (quit = false)
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        _step_esc!(ui, list, vp, tid_esc, st_esc, cols, rows_a)
        @test inp.quit == false
        @test st_esc.edit_committed == false
    end

    @testset "Issue #74: Inline edit cancels on row shift, sort, or filter mid-edit" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp; node_cap = 512)
        list = DrawList(4096)
        vp = Rect(0.0f0, 0.0f0, 700.0f0, 300.0f0)
        cols = [
            TableColumn("Name"; width = 120.0f0),
            TableColumn("Val"; width = 100.0f0),
        ]

        function _step74!(u, l, v, tid, st, c, rvec)
            reset!(l)
            begin_frame!(u, v, 0.016f0)
            rng = begin_table!(u, tid, st, c, length(rvec); height = 220.0f0)
            for r in rng
                table_row!(u, tid, st, r, rvec[r], c; editable = true)
            end
            end_table!(u, length(rvec), rng)
            end_frame!(u, l)
            return rng
        end

        # 1. Delete above mid-edit: deleting row 2 while editing row 6 must cancel, not commit onto R7
        tid_del = widget_id("tbl_74_del")
        rows_del = [["R$(r)_1", "R$(r)_2"] for r in 1:10]
        st_del = TableState()
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_del, st_del, cols, rows_del)
        r_del = widget_rect(ui, tid_del)

        reset_frame_input!(inp)
        inp.mouse_x = r_del.x + 40.0f0
        inp.mouse_y = r_del.y + 4.0f0 + 28.0f0 * 5.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step74!(ui, list, vp, tid_del, st_del, cols, rows_del)
        @test st_del.editing_row == Int32(6)
        @test st_del.editing_col == Int32(1)
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_del, st_del, cols, rows_del)
        reset_frame_input!(inp)
        for (i, b) in enumerate(codeunits("_edit"))
            inp.text_buf[i] = b
        end
        inp.text_len = Int32(5)
        _step74!(ui, list, vp, tid_del, st_del, cols, rows_del)
        @test text_buffer_string(st_del.edit_buf) == "_edit"

        # Delete row 2 above row 6 (rows[6] is now "R7_1"), then press Return
        deleteat!(rows_del, 2)
        @test rows_del[6][1] == "R7_1"
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step74!(ui, list, vp, tid_del, st_del, cols, rows_del)
        @test st_del.edit_committed == false
        @test st_del.edit_commit_row == Int32(0)
        @test st_del.editing_row == Int32(0)
        @test st_del.editing_col == Int32(0)
        @test ui.focus.focused_id == WIDGET_ID_NONE
        @test rows_del[6][1] == "R7_1"

        # 2. Sort mid-edit: clicking a sortable column header cancels pending edit immediately
        tid_srt = widget_id("tbl_74_srt")
        rows_srt = [["Delta", "4"], ["Beta", "2"], ["Alpha", "1"], ["Echo", "5"], ["Charlie", "3"], ["Foxtrot", "6"]]
        st_srt = TableState()
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_srt, st_srt, cols, rows_srt)
        r_srt = widget_rect(ui, tid_srt)
        hdr1_idx = findfirst(n -> n.kind == NODE_BUTTON, ui.layout.nodes[1:ui.layout.count])
        @test hdr1_idx !== nothing
        hdr1_rect = ui.layout.nodes[hdr1_idx].rect

        # Double-click row 3 col 1 ("Alpha")
        reset_frame_input!(inp)
        inp.mouse_x = r_srt.x + 40.0f0
        inp.mouse_y = r_srt.y + 4.0f0 + 28.0f0 * 2.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step74!(ui, list, vp, tid_srt, st_srt, cols, rows_srt)
        @test st_srt.editing_row == Int32(3)
        @test st_srt.editing_col == Int32(1)
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_srt, st_srt, cols, rows_srt)
        reset_frame_input!(inp)
        for (i, b) in enumerate(codeunits("_edit"))
            inp.text_buf[i] = b
        end
        inp.text_len = Int32(5)
        _step74!(ui, list, vp, tid_srt, st_srt, cols, rows_srt)
        @test text_buffer_string(st_srt.edit_buf) == "_edit"

        # Click sortable header 1 -> sort_changed == true, sort rows in-place, edit must cancel
        reset_frame_input!(inp)
        inp.mouse_x = hdr1_rect.x + hdr1_rect.w * 0.5f0
        inp.mouse_y = hdr1_rect.y + hdr1_rect.h * 0.5f0
        inp.mouse_clicked = true
        _step74!(ui, list, vp, tid_srt, st_srt, cols, rows_srt)
        @test st_srt.sort_changed == true
        sort!(rows_srt; by = r -> r[1], rev = !st_srt.sort_asc)
        @test st_srt.editing_row == Int32(0)
        @test st_srt.editing_col == Int32(0)
        @test st_srt.edit_committed == false
        @test !any(n -> n.kind == NODE_TEXT_INPUT, ui.layout.nodes[1:ui.layout.count])

        # Next frame Return must NOT commit onto new row 3
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step74!(ui, list, vp, tid_srt, st_srt, cols, rows_srt)
        @test st_srt.edit_committed == false
        @test st_srt.editing_row == Int32(0)

        # 3a. Filter mid-edit (count-changing 8 -> 4 rows, where editing_row == 4 <= 4)
        tid_flt = widget_id("tbl_74_flt")
        rows_flt_all = [
            ["Alpha_1", "1"], ["Beta_1", "2"],
            ["Alpha_2", "3"], ["Beta_2", "4"],
            ["Alpha_3", "5"], ["Beta_3", "6"],
            ["Alpha_4", "7"], ["Beta_4", "8"],
        ]
        st_flt = TableState()
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_flt, st_flt, cols, rows_flt_all)
        r_flt = widget_rect(ui, tid_flt)

        # Double-click row 4 col 1 ("Beta_2")
        reset_frame_input!(inp)
        inp.mouse_x = r_flt.x + 40.0f0
        inp.mouse_y = r_flt.y + 4.0f0 + 28.0f0 * 3.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step74!(ui, list, vp, tid_flt, st_flt, cols, rows_flt_all)
        @test st_flt.editing_row == Int32(4)
        @test st_flt.editing_col == Int32(1)
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_flt, st_flt, cols, rows_flt_all)
        reset_frame_input!(inp)
        for (i, b) in enumerate(codeunits("_edit"))
            inp.text_buf[i] = b
        end
        inp.text_len = Int32(5)
        _step74!(ui, list, vp, tid_flt, st_flt, cols, rows_flt_all)
        @test text_buffer_string(st_flt.edit_buf) == "_edit"

        # Filter to Alpha rows (4 rows; row 4 is now "Alpha_4") and press Return
        rows_flt_alpha = [r for r in rows_flt_all if startswith(r[1], "Alpha")]
        @test length(rows_flt_alpha) == 4
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step74!(ui, list, vp, tid_flt, st_flt, cols, rows_flt_alpha)
        @test st_flt.edit_committed == false
        @test st_flt.editing_row == Int32(0)
        @test st_flt.editing_col == Int32(0)
        @test ui.focus.focused_id == WIDGET_ID_NONE

        # 3b. Filter mid-edit (same-count 3 -> 3 rows: Alpha_1..3 -> Beta_1..3)
        rows_a3 = [["Alpha_1", "1"], ["Alpha_2", "2"], ["Alpha_3", "3"]]
        rows_b3 = [["Beta_1", "1"], ["Beta_2", "2"], ["Beta_3", "3"]]
        st_flt2 = TableState()
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_flt, st_flt2, cols, rows_a3)
        reset_frame_input!(inp)
        inp.mouse_x = r_flt.x + 40.0f0
        inp.mouse_y = r_flt.y + 4.0f0 + 28.0f0 * 1.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step74!(ui, list, vp, tid_flt, st_flt2, cols, rows_a3)
        @test st_flt2.editing_row == Int32(2)
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_flt, st_flt2, cols, rows_a3)
        reset_frame_input!(inp)
        for (i, b) in enumerate(codeunits("_edit"))
            inp.text_buf[i] = b
        end
        inp.text_len = Int32(5)
        _step74!(ui, list, vp, tid_flt, st_flt2, cols, rows_a3)
        @test text_buffer_string(st_flt2.edit_buf) == "_edit"

        # Switch to Beta_1..3 (same count = 3) -> edit must cancel cleanly
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_flt, st_flt2, cols, rows_b3)
        @test st_flt2.editing_row == Int32(0)
        @test st_flt2.editing_col == Int32(0)
        @test ui.focus.focused_id == WIDGET_ID_NONE
        @test !any(n -> n.kind == NODE_TEXT_INPUT, ui.layout.nodes[1:ui.layout.count])
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step74!(ui, list, vp, tid_flt, st_flt2, cols, rows_b3)
        @test st_flt2.edit_committed == false

        # 3c. Explicit filter::String kwarg on begin_table! cancels same-frame even with identical cell text and 0 B/frame
        function _step74_kw!(u, l, v, tid, st, c, rvec, flt)
            reset!(l)
            begin_frame!(u, v, 0.016f0)
            rng = begin_table!(u, tid, st, c, length(rvec); height = 220.0f0, filter = flt)
            for r in rng
                table_row!(u, tid, st, r, rvec[r], c; editable = true)
            end
            end_table!(u, length(rvec), rng)
            end_frame!(u, l)
            return rng
        end
        rows_dup = [["Same", "1"], ["Same", "2"], ["Same", "3"]]
        st_kw = TableState()
        reset_frame_input!(inp)
        _step74_kw!(ui, list, vp, tid_flt, st_kw, cols, rows_dup, "a")
        reset_frame_input!(inp)
        inp.mouse_x = r_flt.x + 40.0f0
        inp.mouse_y = r_flt.y + 4.0f0 + 28.0f0 * 1.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step74_kw!(ui, list, vp, tid_flt, st_kw, cols, rows_dup, "a")
        @test st_kw.editing_row == Int32(2)
        reset_frame_input!(inp)
        _step74_kw!(ui, list, vp, tid_flt, st_kw, cols, rows_dup, "a")
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step74_kw!(ui, list, vp, tid_flt, st_kw, cols, rows_dup, "b")
        @test st_kw.edit_committed == false
        @test st_kw.editing_row == Int32(0)
        @test st_kw.editing_col == Int32(0)
        @test ui.focus.focused_id == WIDGET_ID_NONE
        reset_frame_input!(inp)
        _step74_kw!(ui, list, vp, tid_flt, st_kw, cols, rows_dup, "b")
        @test (@allocated _step74_kw!(ui, list, vp, tid_flt, st_kw, cols, rows_dup, "b")) == 0

        # 3d. Edit survives a stable, non-empty filter (deleting st.last_filter_hash = fh must fail this)
        st_stable = TableState()
        reset_frame_input!(inp)
        _step74_kw!(ui, list, vp, tid_flt, st_stable, cols, rows_dup, "alpha")
        reset_frame_input!(inp)
        inp.mouse_x = r_flt.x + 40.0f0
        inp.mouse_y = r_flt.y + 4.0f0 + 28.0f0 * 1.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step74_kw!(ui, list, vp, tid_flt, st_stable, cols, rows_dup, "alpha")
        @test st_stable.editing_row == Int32(2)
        @test st_stable.editing_col == Int32(1)
        reset_frame_input!(inp)
        _step74_kw!(ui, list, vp, tid_flt, st_stable, cols, rows_dup, "alpha")
        @test st_stable.editing_row == Int32(2)
        reset_frame_input!(inp)
        inp.text_buf[1] = UInt8('!')
        inp.text_len = Int32(1)
        _step74_kw!(ui, list, vp, tid_flt, st_stable, cols, rows_dup, "alpha")
        @test st_stable.editing_row == Int32(2)
        @test endswith(text_buffer_string(st_stable.edit_buf), "!")
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step74_kw!(ui, list, vp, tid_flt, st_stable, cols, rows_dup, "alpha")
        @test st_stable.edit_committed == true
        @test st_stable.edit_commit_row == Int32(2)
        @test st_stable.edit_commit_col == Int32(1)
        @test st_stable.editing_row == Int32(0)

        # 3e. Escape is swallowed on the frame a stale edit is cancelled (repro_esc_on_stale_frame.jl)
        rows_esc = [["R$(r)_1", "R$(r)_2"] for r in 1:8]
        st_74_esc = TableState()
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_del, st_74_esc, cols, rows_esc)
        reset_frame_input!(inp)
        inp.mouse_x = r_del.x + 40.0f0
        inp.mouse_y = r_del.y + 4.0f0 + 28.0f0 * 2.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step74!(ui, list, vp, tid_del, st_74_esc, cols, rows_esc)
        @test st_74_esc.editing_row == Int32(3)
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_del, st_74_esc, cols, rows_esc)
        @test ui.focus.focused_id != WIDGET_ID_NONE
        # Row appended in the same frame as Escape -> stale edit cancels AND Escape is swallowed
        push!(rows_esc, ["R9_1", "R9_2"])
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        _step74!(ui, list, vp, tid_del, st_74_esc, cols, rows_esc)
        @test st_74_esc.editing_row == Int32(0)
        @test st_74_esc.editing_col == Int32(0)
        @test st_74_esc.edit_committed == false
        @test inp.quit == false

        # Control (no data change): Escape cancels edit and clears quit
        reset_frame_input!(inp)
        inp.mouse_x = r_del.x + 40.0f0
        inp.mouse_y = r_del.y + 4.0f0 + 28.0f0 * 2.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step74!(ui, list, vp, tid_del, st_74_esc, cols, rows_esc)
        @test st_74_esc.editing_row == Int32(3)
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_del, st_74_esc, cols, rows_esc)
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        _step74!(ui, list, vp, tid_del, st_74_esc, cols, rows_esc)
        @test st_74_esc.editing_row == Int32(0)
        @test inp.quit == false

        # Next Escape (no edit pending) preserves quit = true
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        _step74!(ui, list, vp, tid_del, st_74_esc, cols, rows_esc)
        @test inp.quit == true

        # Plain window close (last_key == 0) on stale-edit cancel frame still preserves quit = true
        rows_esc2 = [["R$(r)_1", "R$(r)_2"] for r in 1:10]
        st_74_q = TableState()
        reset_frame_input!(inp)
        _step74!(ui, list, vp, tid_del, st_74_q, cols, rows_esc2)
        reset_frame_input!(inp)
        inp.mouse_x = r_del.x + 40.0f0
        inp.mouse_y = r_del.y + 4.0f0 + 28.0f0 * 5.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        _step74!(ui, list, vp, tid_del, st_74_q, cols, rows_esc2)
        @test st_74_q.editing_row == Int32(6)
        deleteat!(rows_esc2, 2)
        reset_frame_input!(inp)
        inp.quit = true
        _step74!(ui, list, vp, tid_del, st_74_q, cols, rows_esc2)
        @test st_74_q.editing_row == Int32(0)
        @test inp.quit == true
    end

    @testset "PR70 gaps: programmatic arm / programmatic sort" begin
        cols = [TableColumn("C1"; width = 100.0f0), TableColumn("C2"; width = 100.0f0)]
        vp = Rect(0.0f0, 0.0f0, 700.0f0, 300.0f0)
        function mk()
            inp = InputState(); ui = UIContext(empty_sdf_atlas(), inp; node_cap = 512); (inp, ui, DrawList(4096))
        end
        function step!(ui, l, id, st, rows)
            reset!(l); begin_frame!(ui, vp, 0.016f0)
            rng = begin_table!(ui, id, st, cols, length(rows); height = 220.0f0)
            for r in rng; table_row!(ui, id, st, r, rows[r], cols; editable = true); end
            end_table!(ui, length(rows), rng); end_frame!(ui, l); return rng
        end
        id = widget_id("gap_tbl")
        rows40() = [["R$(r)_1", "R$(r)_2"] for r in 1:40]

        # (a) #51 with a programmatically armed edit (e.g. an app-level "press F2 to edit selected cell").
        inp, ui, l = mk(); st = TableState(); rows = rows40()
        reset_frame_input!(inp); step!(ui, l, id, st, rows)
        st.editing_row = Int32(6); st.editing_col = Int32(1)
        request_focus!(ui, widget_id("tbl_edit", widget_id(Int32(1))))
        reset_frame_input!(inp); step!(ui, l, id, st, rows)         # focus acquired (editor row 6 visible)
        small = rows[1:4]
        reset_frame_input!(inp); inp.last_key = KEY_RETURN
        step!(ui, l, id, st, small)
        @test st.edit_committed == false
        @test st.editing_row == Int32(0)

        # (b) sort header click cancels a programmatically armed edit
        inp, ui, l = mk(); st = TableState(); rows = [["R$(r)_1", "R$(r)_2"] for r in 1:10]
        reset_frame_input!(inp); step!(ui, l, id, st, rows); rect = widget_rect(ui, id)
        st.editing_row = Int32(3); st.editing_col = Int32(1)
        request_focus!(ui, widget_id("tbl_edit", widget_id(Int32(1))))
        reset_frame_input!(inp); step!(ui, l, id, st, rows)
        reset_frame_input!(inp); inp.mouse_x = rect.x + 8.0f0 + 104.0f0 + 50.0f0; inp.mouse_y = rect.y - 20.0f0; inp.mouse_clicked = true
        step!(ui, l, id, st, rows)
        @test st.sort_changed
        @test st.editing_row == Int32(0)

        # (c) an app that changes TableState.sort_col / sort_asc itself (no header click) while a dbl-click edit is pending
        inp, ui, l = mk(); st = TableState(); rows = [["R$(r)_1", "R$(r)_2"] for r in 1:10]
        reset_frame_input!(inp); step!(ui, l, id, st, rows); rect = widget_rect(ui, id)
        reset_frame_input!(inp)
        inp.mouse_x = rect.x + 8.0f0 + 50.0f0; inp.mouse_y = rect.y + 4.0f0 + 28.0f0 * 5.5f0
        inp.mouse_clicked = true; inp.mouse_double_clicked = true
        step!(ui, l, id, st, rows)
        @test st.editing_row == Int32(6)
        reset_frame_input!(inp); step!(ui, l, id, st, rows)
        st.sort_col = Int32(2); st.sort_asc = false
        reverse!(rows)                                              # the app applies its own sort
        reset_frame_input!(inp); inp.last_key = KEY_RETURN
        step!(ui, l, id, st, rows)
        @test st.edit_committed == false
        @test st.editing_row == Int32(0)

        # (d) programmatic change to only sort_col or only sort_asc (kills || -> && and single-field snapshot mutants)
        inp, ui, l = mk(); st = TableState(); rows = [["R$(r)_1", "R$(r)_2"] for r in 1:10]
        reset_frame_input!(inp); step!(ui, l, id, st, rows); rect = widget_rect(ui, id)
        reset_frame_input!(inp)
        inp.mouse_x = rect.x + 8.0f0 + 50.0f0; inp.mouse_y = rect.y + 4.0f0 + 28.0f0 * 5.5f0
        inp.mouse_clicked = true; inp.mouse_double_clicked = true
        step!(ui, l, id, st, rows)
        @test st.editing_row == Int32(6)
        reset_frame_input!(inp); step!(ui, l, id, st, rows)
        st.sort_col = Int32(1)
        reset_frame_input!(inp); inp.last_key = KEY_RETURN
        step!(ui, l, id, st, rows)
        @test st.edit_committed == false
        @test st.editing_row == Int32(0)

        st2 = TableState(; sort_col = Int32(1), sort_asc = false)
        reset_frame_input!(inp); step!(ui, l, id, st2, rows)
        reset_frame_input!(inp)
        inp.mouse_x = rect.x + 8.0f0 + 50.0f0; inp.mouse_y = rect.y + 4.0f0 + 28.0f0 * 5.5f0
        inp.mouse_clicked = true; inp.mouse_double_clicked = true
        step!(ui, l, id, st2, rows)
        @test st2.editing_row == Int32(6)
        reset_frame_input!(inp); step!(ui, l, id, st2, rows)
        @test st2.editing_row == Int32(6)
        st2.sort_asc = true
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        step!(ui, l, id, st2, rows)
        @test st2.edit_committed == false
        @test st2.editing_row == Int32(0)
    end

    @testset "Issue #79: Re-seeding the cell editor clears undo/redo history" begin
        # Direct re-seed after prior edits (+ one undo so redo is also populated)
        tb = TextBuffer("hello")
        @test text_buffer_insert_bytes!(tb, collect(codeunits(" world")), Int32(6))
        @test text_buffer_insert_bytes!(tb, collect(codeunits("!")), Int32(12))
        @test text_buffer_undo!(tb)
        @test Strata.edit_history_can_undo(tb.history)
        @test Strata.edit_history_can_redo(tb.history)
        Strata._tb_seed_text!(tb, "cell 2 text")
        @test !Strata.edit_history_can_undo(tb.history)
        @test !Strata.edit_history_can_redo(tb.history)
        @test tb.history.count == Int32(0)
        @test tb.history.cursor == Int32(0)
        @test tb.history.slab_used == Int32(0)
        @test !text_buffer_undo!(tb)
        @test !text_buffer_redo!(tb)
        @test text_buffer_string(tb) == "cell 2 text"
        tb.cursor = tb.len; tb.sel_anchor = Int32(-1)
        @test text_buffer_insert_bytes!(tb, collect(codeunits("!")), tb.len)
        @test text_buffer_string(tb) == "cell 2 text!"
        @test text_buffer_undo!(tb)
        @test text_buffer_string(tb) == "cell 2 text"

        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(Strata._tb_seed_text!, (TextBuffer, String))
        end

        # End to end: edit one cell, open another cell, Ctrl+Z must not touch the new cell's text
        cols = [TableColumn("C1"; width = 100.0f0), TableColumn("C2"; width = 100.0f0)]
        vp = Rect(0.0f0, 0.0f0, 700.0f0, 300.0f0)
        inp = InputState()
        ui = UIContext(empty_sdf_atlas(), inp; node_cap = 512)
        l = DrawList(4096)
        st = TableState()
        id = widget_id("tbl_79")
        rows = [["hello", "a"], ["cell 2 text", "b"]]
        function step79!()
            reset!(l); begin_frame!(ui, vp, 0.016f0)
            rng = begin_table!(ui, id, st, cols, length(rows); height = 220.0f0)
            for r in rng; table_row!(ui, id, st, r, rows[r], cols; editable = true); end
            end_table!(ui, length(rows), rng); end_frame!(ui, l); return rng
        end
        reset_frame_input!(inp); step79!()
        rect = widget_rect(ui, id)

        # open row 1 / col 1 and type into it
        reset_frame_input!(inp)
        inp.mouse_x = rect.x + 8.0f0 + 50.0f0; inp.mouse_y = rect.y + 4.0f0 + 28.0f0 * 0.5f0
        inp.mouse_clicked = true; inp.mouse_double_clicked = true
        step79!()
        @test st.editing_row == Int32(1) && st.editing_col == Int32(1)
        reset_frame_input!(inp); inp.last_key = KEY_RIGHT
        step79!()
        reset_frame_input!(inp); input_push_text!(inp, " world")
        step79!()
        @test text_buffer_string(st.edit_buf) == "hello world"
        @test Strata.edit_history_can_undo(st.edit_buf.history)

        # open row 2 / col 1: the shared editor is re-seeded
        reset_frame_input!(inp)
        inp.mouse_x = rect.x + 8.0f0 + 50.0f0; inp.mouse_y = rect.y + 4.0f0 + 28.0f0 * 1.5f0
        inp.mouse_clicked = true; inp.mouse_double_clicked = true
        step79!()
        @test st.editing_row == Int32(2) && st.editing_col == Int32(1)
        @test text_buffer_string(st.edit_buf) == "cell 2 text"
        @test !Strata.edit_history_can_undo(st.edit_buf.history)
        reset_frame_input!(inp); inp.last_key = KEY_Z; inp.key_mod = MOD_CTRL
        step79!()
        @test text_buffer_string(st.edit_buf) == "cell 2 text"
    end

    @testset "Issue #81: Row-identity keyed inline edits" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp; node_cap = 512)
        list = DrawList(4096)
        vp = Rect(0.0f0, 0.0f0, 700.0f0, 300.0f0)
        cols = [
            TableColumn("Name"; width = 120.0f0),
            TableColumn("Val"; width = 100.0f0),
        ]

        function _step81!(u, l, v, tid, st, c, rvec; filter::String = "")
            reset!(l)
            begin_frame!(u, v, 0.016f0)
            rng = begin_table!(u, tid, st, c, length(rvec); height = 220.0f0, filter = filter)
            for r in rng
                table_row!(u, tid, st, r, rvec[r], c; editable = true)
            end
            end_table!(u, length(rvec), rng)
            end_frame!(u, l)
            return rng
        end

        function _dblclick_cell!(u, l, v, tid, st, c, rvec, row_vis_idx, col_idx; filter::String = "")
            rect = widget_rect(u, tid)
            reset_frame_input!(inp)
            inp.mouse_x = rect.x + 8.0f0 + Float32(col_idx - 1) * 124.0f0 + 40.0f0
            inp.mouse_y = rect.y + 4.0f0 + 28.0f0 * (Float32(row_vis_idx) - 0.5f0)
            inp.mouse_clicked = true
            inp.mouse_double_clicked = true
            _step81!(u, l, v, tid, st, c, rvec; filter = filter)
        end

        function _type_str!(u, l, v, tid, st, c, rvec, s; filter::String = "")
            reset_frame_input!(inp)
            for (i, b) in enumerate(codeunits(s))
                inp.text_buf[i] = b
            end
            inp.text_len = Int32(ncodeunits(s))
            _step81!(u, l, v, tid, st, c, rvec; filter = filter)
        end

        # 1a. Same-frame row shift (swap rows 6 and 7 in the same frame as KEY_RETURN)
        tid1 = widget_id("tbl_81_sameframe")
        rows1 = [["R$(r)_1", "R$(r)_2"] for r in 1:10]
        st1 = TableState()
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid1, st1, cols, rows1)
        _dblclick_cell!(ui, list, vp, tid1, st1, cols, rows1, 6, 1)
        @test st1.editing_row == Int32(6)
        @test st1.editing_col == Int32(1)
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid1, st1, cols, rows1) # acquire focus
        _type_str!(ui, list, vp, tid1, st1, cols, rows1, "_edited")
        @test endswith(text_buffer_string(st1.edit_buf), "_edited")

        # Swap rows 6 and 7 in the exact same frame as KEY_RETURN
        rows1[6], rows1[7] = rows1[7], rows1[6]
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81!(ui, list, vp, tid1, st1, cols, rows1)
        @test st1.edit_committed == false
        @test st1.edit_commit_row == Int32(0)
        @test st1.editing_row == Int32(0)
        @test st1.editing_col == Int32(0)
        @test ui.focus.focused_id == WIDGET_ID_NONE

        # 1b. Same-edited-cell-text swap (rows share "OK" in col 2, differ in col 1)
        tid1b = widget_id("tbl_81_samecell")
        rows1b = [["Alpha", "OK"], ["Beta", "OK"], ["Gamma", "OK"]]
        st1b = TableState()
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid1b, st1b, cols, rows1b)
        _dblclick_cell!(ui, list, vp, tid1b, st1b, cols, rows1b, 1, 2)
        @test st1b.editing_row == Int32(1)
        @test st1b.editing_col == Int32(2)
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid1b, st1b, cols, rows1b) # focus
        # Idle frame after swap -> must cancel because row 1's other cell changed
        rows1b[1], rows1b[2] = rows1b[2], rows1b[1]
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid1b, st1b, cols, rows1b)
        @test st1b.editing_row == Int32(0)
        @test st1b.edit_committed == false

        # Same-frame Return after same-edited-cell-text swap
        rows1b2 = [["Alpha", "OK"], ["Beta", "OK"], ["Gamma", "OK"]]
        st1b2 = TableState()
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid1b, st1b2, cols, rows1b2)
        _dblclick_cell!(ui, list, vp, tid1b, st1b2, cols, rows1b2, 1, 2)
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid1b, st1b2, cols, rows1b2)
        rows1b2[1], rows1b2[2] = rows1b2[2], rows1b2[1]
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81!(ui, list, vp, tid1b, st1b2, cols, rows1b2)
        @test st1b2.edit_committed == false
        @test st1b2.editing_row == Int32(0)

        # 2a. Scrolled-out shift: swap rows 3 and 4 while row 3 is scrolled out, then scroll back + Return
        tid2 = widget_id("tbl_81_scrollshift")
        rows2 = [["R$(r)_1", "R$(r)_2"] for r in 1:40]
        st2 = TableState()
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid2, st2, cols, rows2)
        r2 = widget_rect(ui, tid2)
        _dblclick_cell!(ui, list, vp, tid2, st2, cols, rows2, 3, 1)
        @test st2.editing_row == Int32(3)
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid2, st2, cols, rows2) # focus
        _type_str!(ui, list, vp, tid2, st2, cols, rows2, "_scrolled")

        vis2 = 1:1
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = r2.x + 50.0f0
            inp.mouse_y = r2.y + 50.0f0
            inp.wheel_y = -20.0f0
            vis2 = _step81!(ui, list, vp, tid2, st2, cols, rows2)
            !(3 in vis2) && break
        end
        @test !(3 in vis2)

        # Swap rows 3 and 4 while scrolled out
        rows2[3], rows2[4] = rows2[4], rows2[3]

        # Scroll back to row 3 in the same frame as KEY_RETURN
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = r2.x + 50.0f0
            inp.mouse_y = r2.y + 50.0f0
            inp.wheel_y = 20.0f0
            inp.last_key = KEY_RETURN
            vis2 = _step81!(ui, list, vp, tid2, st2, cols, rows2)
            (3 in vis2) && break
        end
        @test 3 in vis2
        @test st2.edit_committed == false
        @test st2.editing_row == Int32(0)

        # 2b. Scrolled-out shift with shared edited-cell text ("OK" in col 2), scroll back idle then Return
        tid2b = widget_id("tbl_81_scrollsame")
        rows2b = [["R$(r)_1", "OK"] for r in 1:40]
        st2b = TableState()
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid2b, st2b, cols, rows2b)
        r2b = widget_rect(ui, tid2b)
        _dblclick_cell!(ui, list, vp, tid2b, st2b, cols, rows2b, 3, 2)
        @test st2b.editing_row == Int32(3) && st2b.editing_col == Int32(2)
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid2b, st2b, cols, rows2b)

        vis2b = 1:1
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = r2b.x + 50.0f0
            inp.mouse_y = r2b.y + 50.0f0
            inp.wheel_y = -20.0f0
            vis2b = _step81!(ui, list, vp, tid2b, st2b, cols, rows2b)
            !(3 in vis2b) && break
        end
        @test !(3 in vis2b)

        rows2b[3], rows2b[4] = rows2b[4], rows2b[3]
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = r2b.x + 50.0f0
            inp.mouse_y = r2b.y + 50.0f0
            inp.wheel_y = 20.0f0
            vis2b = _step81!(ui, list, vp, tid2b, st2b, cols, rows2b)
            (3 in vis2b) && break
        end
        @test 3 in vis2b
        @test st2b.editing_row == Int32(0)
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81!(ui, list, vp, tid2b, st2b, cols, rows2b)
        @test st2b.edit_committed == false

        # 2c. Scrolled-out swap (no row_key) + Return WITHOUT scrolling back first
        tid2c = widget_id("tbl_81_scroll_oob_return")
        rows2c = [["R$(r)_1", "R$(r)_2"] for r in 1:40]
        st2c = TableState()
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid2c, st2c, cols, rows2c)
        r2c = widget_rect(ui, tid2c)
        _dblclick_cell!(ui, list, vp, tid2c, st2c, cols, rows2c, 3, 1)
        @test st2c.editing_row == Int32(3)
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid2c, st2c, cols, rows2c) # focus
        _type_str!(ui, list, vp, tid2c, st2c, cols, rows2c, "_oob")

        vis2c = 1:1
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = r2c.x + 50.0f0; inp.mouse_y = r2c.y + 50.0f0; inp.wheel_y = -20.0f0
            vis2c = _step81!(ui, list, vp, tid2c, st2c, cols, rows2c)
            !(3 in vis2c) && break
        end
        @test !(3 in vis2c)

        # Swap rows 3 and 4 while scrolled out, then press Return WITHOUT scrolling back
        rows2c[3], rows2c[4] = rows2c[4], rows2c[3]
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81!(ui, list, vp, tid2c, st2c, cols, rows2c)
        @test st2c.edit_committed == false
        @test st2c.edit_commit_row == Int32(0)
        @test st2c.edit_pending_commit == true

        # Idle frame while still scrolled out keeps commit pending
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid2c, st2c, cols, rows2c)
        @test st2c.edit_committed == false
        @test st2c.edit_pending_commit == true

        # Scroll back to row 3: _table_verify_editing_row! detects hash mismatch and cancels
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = r2c.x + 50.0f0; inp.mouse_y = r2c.y + 50.0f0; inp.wheel_y = 20.0f0
            vis2c = _step81!(ui, list, vp, tid2c, st2c, cols, rows2c)
            (3 in vis2c) && break
        end
        @test 3 in vis2c
        @test st2c.edit_committed == false
        @test st2c.edit_commit_row == Int32(0)
        @test st2c.edit_pending_commit == false
        @test st2c.editing_row == Int32(0)
        @test st2c.editing_col == Int32(0)

        # 2d. Insert-above, delete-of-edited-row, and mutate-other-cell (default hash path) cancel
        tid2d = widget_id("tbl_81_hash_cancels")
        rows_ins = [["R$(r)_1", "R$(r)_2"] for r in 1:10]
        st_ins = TableState()
        reset_frame_input!(inp); _step81!(ui, list, vp, tid2d, st_ins, cols, rows_ins)
        _dblclick_cell!(ui, list, vp, tid2d, st_ins, cols, rows_ins, 3, 1)
        reset_frame_input!(inp); _step81!(ui, list, vp, tid2d, st_ins, cols, rows_ins)
        insert!(rows_ins, 1, ["R0_1", "R0_2"])
        reset_frame_input!(inp); inp.last_key = KEY_RETURN
        _step81!(ui, list, vp, tid2d, st_ins, cols, rows_ins)
        @test st_ins.edit_committed == false && st_ins.editing_row == Int32(0)

        rows_del_self = [["R$(r)_1", "R$(r)_2"] for r in 1:10]
        st_del_self = TableState()
        reset_frame_input!(inp); _step81!(ui, list, vp, tid2d, st_del_self, cols, rows_del_self)
        _dblclick_cell!(ui, list, vp, tid2d, st_del_self, cols, rows_del_self, 3, 1)
        reset_frame_input!(inp); _step81!(ui, list, vp, tid2d, st_del_self, cols, rows_del_self)
        deleteat!(rows_del_self, 3) # total_rows = 9 >= 3, row 3 now holds R4
        reset_frame_input!(inp); inp.last_key = KEY_RETURN
        _step81!(ui, list, vp, tid2d, st_del_self, cols, rows_del_self)
        @test st_del_self.edit_committed == false && st_del_self.editing_row == Int32(0)

        rows_mut_other = [["R$(r)_1", "R$(r)_2"] for r in 1:10]
        st_mut_other = TableState()
        reset_frame_input!(inp); _step81!(ui, list, vp, tid2d, st_mut_other, cols, rows_mut_other)
        _dblclick_cell!(ui, list, vp, tid2d, st_mut_other, cols, rows_mut_other, 3, 1)
        reset_frame_input!(inp); _step81!(ui, list, vp, tid2d, st_mut_other, cols, rows_mut_other)
        rows_mut_other[3][2] = "CHANGED"
        reset_frame_input!(inp); inp.last_key = KEY_RETURN
        _step81!(ui, list, vp, tid2d, st_mut_other, cols, rows_mut_other)
        @test st_mut_other.edit_committed == false && st_mut_other.editing_row == Int32(0)

        # 3a. Growing table that's editable (closes #77): append a row every frame during edit
        tid3 = widget_id("tbl_81_growing")
        rows3 = [["R$(r)_1", "R$(r)_2"] for r in 1:10]
        st3 = TableState()
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid3, st3, cols, rows3)
        _dblclick_cell!(ui, list, vp, tid3, st3, cols, rows3, 3, 1)
        @test st3.editing_row == Int32(3) && st3.editing_col == Int32(1)

        # Append on focus frame
        push!(rows3, ["R11_1", "R11_2"])
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid3, st3, cols, rows3)
        @test st3.editing_row == Int32(3)

        # Append on typing frames
        push!(rows3, ["R12_1", "R12_2"])
        _type_str!(ui, list, vp, tid3, st3, cols, rows3, "X")
        @test st3.editing_row == Int32(3)

        push!(rows3, ["R13_1", "R13_2"])
        _type_str!(ui, list, vp, tid3, st3, cols, rows3, "Y")
        @test st3.editing_row == Int32(3)
        @test endswith(text_buffer_string(st3.edit_buf), "XY")

        # Append on commit frame
        push!(rows3, ["R14_1", "R14_2"])
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81!(ui, list, vp, tid3, st3, cols, rows3)
        @test st3.edit_committed == true
        @test st3.edit_commit_row == Int32(3)
        @test st3.edit_commit_col == Int32(1)
        @test rows3[3][1] == "R3_1"
        @test st3.editing_row == Int32(0)

        # 3b. Deleting a row below the edited row does not cancel the edit
        tid3b = widget_id("tbl_81_popbelow")
        rows3b = [["R$(r)_1", "R$(r)_2"] for r in 1:10]
        st3b = TableState()
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid3b, st3b, cols, rows3b)
        _dblclick_cell!(ui, list, vp, tid3b, st3b, cols, rows3b, 3, 1)
        @test st3b.editing_row == Int32(3)
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid3b, st3b, cols, rows3b)
        pop!(rows3b)
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81!(ui, list, vp, tid3b, st3b, cols, rows3b)
        @test st3b.edit_committed == true
        @test st3b.edit_commit_row == Int32(3)

        # 4. Sort / filter while editing
        # 4a. Same-frame external in-place sort (reverse! without touching st.sort_col) + KEY_RETURN
        tid4 = widget_id("tbl_81_sortflt")
        rows4 = [["R$(r)_1", "R$(r)_2"] for r in 1:6]
        st4 = TableState()
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid4, st4, cols, rows4)
        _dblclick_cell!(ui, list, vp, tid4, st4, cols, rows4, 2, 1)
        @test st4.editing_row == Int32(2)
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid4, st4, cols, rows4)
        reverse!(rows4)
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81!(ui, list, vp, tid4, st4, cols, rows4)
        @test st4.edit_committed == false
        @test st4.editing_row == Int32(0)

        # 4b. Same-frame same-count filter switch + KEY_RETURN
        rows_a3 = [["Alpha_1", "1"], ["Alpha_2", "2"], ["Alpha_3", "3"]]
        rows_b3 = [["Beta_1", "1"], ["Beta_2", "2"], ["Beta_3", "3"]]
        st4b = TableState()
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid4, st4b, cols, rows_a3)
        _dblclick_cell!(ui, list, vp, tid4, st4b, cols, rows_a3, 2, 1)
        @test st4b.editing_row == Int32(2)
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid4, st4b, cols, rows_a3)
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81!(ui, list, vp, tid4, st4b, cols, rows_b3)
        @test st4b.edit_committed == false
        @test st4b.editing_row == Int32(0)

        # 4c. Same-count filter switch where edited column has identical text ("OK")
        rows_a3_ok = [["Alpha_1", "OK"], ["Alpha_2", "OK"], ["Alpha_3", "OK"]]
        rows_b3_ok = [["Beta_1", "OK"], ["Beta_2", "OK"], ["Beta_3", "OK"]]
        st4c = TableState()
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid4, st4c, cols, rows_a3_ok)
        _dblclick_cell!(ui, list, vp, tid4, st4c, cols, rows_a3_ok, 2, 2)
        @test st4c.editing_row == Int32(2) && st4c.editing_col == Int32(2)
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid4, st4c, cols, rows_a3_ok)
        reset_frame_input!(inp)
        _step81!(ui, list, vp, tid4, st4c, cols, rows_b3_ok)
        @test st4c.editing_row == Int32(0)
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81!(ui, list, vp, tid4, st4c, cols, rows_b3_ok)
        @test st4c.edit_committed == false

        # 5. Explicit row_key support (closure & Vector{UInt64}, zero-alloc, edge cases)
        function _step81_keyed!(u, l, v, tid, st, c, rvec, rkey::F; filter::String = "", editable::Bool = true, skip_row::Int = 0) where {F}
            reset!(l)
            begin_frame!(u, v, 0.016f0)
            rng = begin_table!(u, tid, st, c, length(rvec); height = 220.0f0, filter = filter, row_key = rkey)
            for r in rng
                r == skip_row && continue
                table_row!(u, tid, st, r, rvec[r], c; editable = editable)
            end
            end_table!(u, length(rvec), rng)
            end_frame!(u, l)
            return rng
        end

        function _dblclick_keyed!(u, l, v, tid, st, c, rvec, rkey, row_vis_idx, col_idx)
            rect = widget_rect(u, tid)
            reset_frame_input!(inp)
            inp.mouse_x = rect.x + 8.0f0 + Float32(col_idx - 1) * 124.0f0 + 40.0f0
            inp.mouse_y = rect.y + 4.0f0 + 28.0f0 * (Float32(row_vis_idx) - 0.5f0)
            inp.mouse_clicked = true
            inp.mouse_double_clicked = true
            _step81_keyed!(u, l, v, tid, st, c, rvec, rkey)
        end

        # 5a. Same-frame swap with row_key closure follows the original record even with identical cell text
        tid5a = widget_id("tbl_81_keyed_swap")
        rows5a = [["Same", "Same"] for _ in 1:10]
        ids5a = [UInt64(100 + i) for i in 1:10]
        keyfn5a = i -> ids5a[i]
        st5a = TableState()
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st5a, cols, rows5a, keyfn5a)
        _dblclick_keyed!(ui, list, vp, tid5a, st5a, cols, rows5a, keyfn5a, 6, 1)
        @test st5a.editing_row == Int32(6)
        @test st5a.edit_has_row_key == true
        @test st5a.edit_row_key == UInt64(106)
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st5a, cols, rows5a, keyfn5a) # focus

        rows5a[6], rows5a[7] = rows5a[7], rows5a[6]
        ids5a[6], ids5a[7] = ids5a[7], ids5a[6]
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81_keyed!(ui, list, vp, tid5a, st5a, cols, rows5a, keyfn5a)
        @test st5a.edit_committed == true
        @test st5a.edit_commit_row == Int32(7)
        @test st5a.edit_commit_col == Int32(1)
        @test st5a.edit_commit_key == UInt64(106)
        @test st5a.editing_row == Int32(0)

        # 5b. Prepending at row 1 & updating another cell in the edited row while editing with row_key
        tid5b = widget_id("tbl_81_prepend")
        rows5b = [["R$(r)_1", "0"] for r in 1:8]
        ids5b = UInt64[1000 + r for r in 1:8]
        st5b = TableState()
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5b, st5b, cols, rows5b, ids5b)
        _dblclick_keyed!(ui, list, vp, tid5b, st5b, cols, rows5b, ids5b, 3, 1)
        @test st5b.editing_row == Int32(3)
        @test st5b.edit_row_key == UInt64(1003)
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5b, st5b, cols, rows5b, ids5b) # focus
        pushfirst!(rows5b, ["R0_1", "0"])
        pushfirst!(ids5b, UInt64(999))
        rows5b[4][2] = "42" # live update to non-edited column of keyed row
        reset_frame_input!(inp)
        inp.text_buf[1] = UInt8('Z')
        inp.text_len = Int32(1)
        _step81_keyed!(ui, list, vp, tid5b, st5b, cols, rows5b, ids5b)
        @test st5b.editing_row == Int32(4)
        @test endswith(text_buffer_string(st5b.edit_buf), "Z")
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81_keyed!(ui, list, vp, tid5b, st5b, cols, rows5b, ids5b)
        @test st5b.edit_committed == true
        @test st5b.edit_commit_row == Int32(4)
        @test st5b.edit_commit_key == UInt64(1003)

        # 5c. Scrolled-out shift with row_key + Return while STILL scrolled out cancels; append below commits
        tid5c = widget_id("tbl_81_scroll_keyed")
        rows5c = [["R$(r)_1", "R$(r)_2"] for r in 1:40]
        ids5c = UInt64[r for r in 1:40]
        st5c = TableState()
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5c, st5c, cols, rows5c, ids5c)
        r5c = widget_rect(ui, tid5c)
        _dblclick_keyed!(ui, list, vp, tid5c, st5c, cols, rows5c, ids5c, 3, 1)
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5c, st5c, cols, rows5c, ids5c)
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = r5c.x + 50.0f0; inp.mouse_y = r5c.y + 50.0f0; inp.wheel_y = -20.0f0
            vis5c = _step81_keyed!(ui, list, vp, tid5c, st5c, cols, rows5c, ids5c)
            !(3 in vis5c) && break
        end
        # Append below while scrolled out + Return -> stays pending until scrolled back, then commits to row 3
        push!(rows5c, ["R41_1", "R41_2"])
        push!(ids5c, UInt64(41))
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81_keyed!(ui, list, vp, tid5c, st5c, cols, rows5c, ids5c)
        @test st5c.edit_committed == false
        @test st5c.edit_pending_commit == true
        vis5c = 1:1
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = r5c.x + 50.0f0; inp.mouse_y = r5c.y + 50.0f0; inp.wheel_y = 20.0f0
            vis5c = _step81_keyed!(ui, list, vp, tid5c, st5c, cols, rows5c, ids5c)
            st5c.edit_committed && break
        end
        @test 3 in vis5c
        @test st5c.edit_committed == true
        @test st5c.edit_commit_row == Int32(3)
        @test st5c.edit_commit_key == UInt64(3)

        # Repeat scrolled-out + shift while still scrolled out -> Return must cancel
        st5c2 = TableState()
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = r5c.x + 50.0f0; inp.mouse_y = r5c.y + 50.0f0; inp.wheel_y = 20.0f0
            vis5c2 = _step81_keyed!(ui, list, vp, tid5c, st5c2, cols, rows5c, ids5c)
            (3 in vis5c2) && break
        end
        _dblclick_keyed!(ui, list, vp, tid5c, st5c2, cols, rows5c, ids5c, 3, 1)
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5c, st5c2, cols, rows5c, ids5c)
        for _ in 1:10
            reset_frame_input!(inp)
            inp.mouse_x = r5c.x + 50.0f0; inp.mouse_y = r5c.y + 50.0f0; inp.wheel_y = -20.0f0
            vis5c2 = _step81_keyed!(ui, list, vp, tid5c, st5c2, cols, rows5c, ids5c)
            !(3 in vis5c2) && break
        end
        rows5c[3], rows5c[4] = rows5c[4], rows5c[3]
        ids5c[3], ids5c[4] = ids5c[4], ids5c[3]
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81_keyed!(ui, list, vp, tid5c, st5c2, cols, rows5c, ids5c)
        @test st5c2.edit_committed == false
        @test st5c2.editing_row == Int32(0)

        # 5d. Key types (UInt64(0), negative Int, UInt32, WidgetID) and sort/filter cancellation with row_key
        @test Strata._table_to_u64(UInt32(7)) == UInt64(7)
        @test Strata._table_to_u64(-5) == reinterpret(UInt64, Int64(-5))
        @test Strata._table_to_u64(widget_id("row_k")) == widget_id("row_k").raw
        rows_k0 = [["Zero", "0"], ["Neg", "-1"], ["Two", "2"]]
        ids_k0 = UInt64[UInt64(0), UInt64(1), UInt64(2)]
        st_k0 = TableState()
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st_k0, cols, rows_k0, ids_k0)
        _dblclick_keyed!(ui, list, vp, tid5a, st_k0, cols, rows_k0, ids_k0, 1, 1)
        @test st_k0.edit_has_row_key == true && st_k0.edit_row_key == UInt64(0)
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st_k0, cols, rows_k0, ids_k0)
        # Filter change cancels keyed edit
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81_keyed!(ui, list, vp, tid5a, st_k0, cols, rows_k0, ids_k0; filter = "z")
        @test st_k0.edit_committed == false && st_k0.editing_row == Int32(0)

        # 5e. Edge cases: programmatic arm with row_key, switching row_key -> nothing, skipped row, !editable, empty table
        st_edge = TableState()
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st_edge, cols, rows_k0, ids_k0)
        st_edge.editing_row = Int32(1); st_edge.editing_col = Int32(1)
        request_focus!(ui, widget_id("tbl_edit", widget_id(Int32(1))))
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st_edge, cols, rows_k0, ids_k0)
        @test st_edge.edit_has_row_key == true && st_edge.edit_row_key == UInt64(0)
        # Switching to row_key = nothing cancels
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st_edge, cols, rows_k0, nothing)
        @test st_edge.editing_row == Int32(0)

        # Skipped table_row! on deferred-commit frame stays pending across frames and finalizes when drawn
        st_skip = TableState()
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st_skip, cols, rows_k0, ids_k0)
        _dblclick_keyed!(ui, list, vp, tid5a, st_skip, cols, rows_k0, ids_k0, 1, 1)
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st_skip, cols, rows_k0, ids_k0)
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        _step81_keyed!(ui, list, vp, tid5a, st_skip, cols, rows_k0, ids_k0; skip_row = 1)
        @test st_skip.edit_pending_commit == true && st_skip.edit_committed == false
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st_skip, cols, rows_k0, ids_k0; skip_row = 1)
        @test st_skip.edit_pending_commit == true && st_skip.edit_committed == false
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st_skip, cols, rows_k0, ids_k0)
        @test st_skip.edit_committed == true && st_skip.edit_commit_row == Int32(1)
        @test st_skip.edit_pending_commit == false && st_skip.editing_row == Int32(0)

        # !editable cancels active edit; short key vector & empty table are safe
        _dblclick_keyed!(ui, list, vp, tid5a, st_skip, cols, rows_k0, ids_k0, 1, 1)
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st_skip, cols, rows_k0, ids_k0; editable = false)
        @test st_skip.editing_row == Int32(0)
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st_skip, cols, rows_k0, UInt64[1])
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st_skip, cols, Vector{String}[], UInt64[])

        # 5f. Steady-state 0 B/frame with row_key
        reset_frame_input!(inp)
        _step81_keyed!(ui, list, vp, tid5a, st5a, cols, rows5a, ids5a)
        @test (@allocated _step81_keyed!(ui, list, vp, tid5a, st5a, cols, rows5a, ids5a)) == 0
        _step81_keyed!(ui, list, vp, tid5a, st5a, cols, rows5a, keyfn5a)
        @test (@allocated _step81_keyed!(ui, list, vp, tid5a, st5a, cols, rows5a, keyfn5a)) == 0
    end

    @testset "Issue #115: Escape cancels a pending commit while the edited row is off-screen" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp; node_cap = 512)
        list = DrawList(4096)
        vp = Rect(0.0f0, 0.0f0, 700.0f0, 300.0f0)
        cols = [
            TableColumn("Name"; width = 120.0f0),
            TableColumn("Val"; width = 100.0f0),
        ]

        function _step115!(u, l, v, tid, st, c, rvec, rkey; with_modal::Bool = false)
            reset!(l)
            begin_frame!(u, v, 0.016f0)
            rng = begin_table!(u, tid, st, c, length(rvec); height = 220.0f0, row_key = rkey)
            for r in rng
                table_row!(u, tid, st, r, rvec[r], c; editable = true)
            end
            end_table!(u, length(rvec), rng)
            if with_modal
                begin_modal!(u, widget_id("m115_modal"), "Block")
                end_modal!(u)
            end
            end_frame!(u, l)
            return rng
        end

        function _dbl115!(u, l, v, tid, st, c, rvec, rkey, row_vis_idx)
            rect = widget_rect(u, tid)
            reset_frame_input!(inp)
            inp.mouse_x = rect.x + 8.0f0 + 40.0f0
            inp.mouse_y = rect.y + 4.0f0 + 28.0f0 * (Float32(row_vis_idx) - 0.5f0)
            inp.mouse_clicked = true
            inp.mouse_double_clicked = true
            _step115!(u, l, v, tid, st, c, rvec, rkey)
            return nothing
        end

        function _wheel115!(u, l, v, tid, st, c, rvec, rkey, dy)
            rect = widget_rect(u, tid)
            reset_frame_input!(inp)
            inp.mouse_x = rect.x + 50.0f0
            inp.mouse_y = rect.y + 50.0f0
            inp.wheel_y = dy
            return _step115!(u, l, v, tid, st, c, rvec, rkey)
        end

        function _arm_pending115!(u, l, v, tid, st, c, rvec, rkey)
            reset_frame_input!(inp)
            _step115!(u, l, v, tid, st, c, rvec, rkey)
            _dbl115!(u, l, v, tid, st, c, rvec, rkey, 3)
            @test st.editing_row == Int32(3) && st.editing_col == Int32(1)
            reset_frame_input!(inp)
            _step115!(u, l, v, tid, st, c, rvec, rkey) # acquire focus
            reset_frame_input!(inp)
            input_push_text!(inp, "Q")
            _step115!(u, l, v, tid, st, c, rvec, rkey)
            @test endswith(text_buffer_string(st.edit_buf), "Q")
            @test Strata.edit_history_can_undo(st.edit_buf.history)
            vis = _wheel115!(u, l, v, tid, st, c, rvec, rkey, -20.0f0)
            @test !(3 in vis)
            @test st.editing_row == Int32(3)
            @test Strata.edit_history_can_undo(st.edit_buf.history)
            reset_frame_input!(inp)
            inp.last_key = KEY_RETURN
            vis = _step115!(u, l, v, tid, st, c, rvec, rkey)
            @test !(3 in vis)
            @test st.edit_committed == false
            @test st.edit_pending_commit == true
            @test st.editing_row == Int32(3)
            @test st.edit_commit_row == Int32(0)
            @test Strata.edit_history_can_undo(st.edit_buf.history)
            return vis
        end

        function _assert_escape_cancelled!(st, input)
            @test st.edit_pending_commit == false
            @test st.editing_row == Int32(0)
            @test st.editing_col == Int32(0)
            @test st.edit_committed == false
            @test st.edit_commit_row == Int32(0)
            @test st.edit_commit_col == Int32(0)
            @test st.edit_commit_key == UInt64(0)
            @test input.quit == false
            @test endswith(text_buffer_string(st.edit_buf), "Q")
            @test !Strata.edit_history_can_undo(st.edit_buf.history)
            @test !Strata.edit_history_can_redo(st.edit_buf.history)
            @test st.edit_buf.history.count == Int32(0)
            @test st.edit_buf.history.cursor == Int32(0)
            @test st.edit_buf.history.slab_used == Int32(0)
            return nothing
        end

        # Hash path: Return while scrolled out, Escape, idle, then scroll back must not commit.
        tid = widget_id("tbl_115")
        rows = [["R$(r)_1", "R$(r)_2"] for r in 1:40]
        st = TableState()
        _arm_pending115!(ui, list, vp, tid, st, cols, rows, nothing)

        # A non-Escape key must not cancel the pending commit.
        reset_frame_input!(inp)
        inp.last_key = KEY_TAB
        vis = _step115!(ui, list, vp, tid, st, cols, rows, nothing)
        @test !(3 in vis)
        @test st.edit_pending_commit == true
        @test st.editing_row == Int32(3)
        @test st.edit_committed == false
        @test Strata.edit_history_can_undo(st.edit_buf.history)

        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        vis = _step115!(ui, list, vp, tid, st, cols, rows, nothing)
        @test !(3 in vis)
        _assert_escape_cancelled!(st, inp)

        for _ in 1:15
            reset_frame_input!(inp)
            vis = _step115!(ui, list, vp, tid, st, cols, rows, nothing)
            @test !(3 in vis)
            @test st.edit_pending_commit == false
            @test st.editing_row == Int32(0)
            @test st.editing_col == Int32(0)
            @test st.edit_committed == false
            @test st.edit_commit_row == Int32(0)
        end

        # A later Escape is no longer swallowed: the edit is already gone.
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        _step115!(ui, list, vp, tid, st, cols, rows, nothing)
        @test inp.quit == true
        @test st.edit_pending_commit == false
        @test st.editing_row == Int32(0)
        @test st.edit_committed == false

        for _ in 1:4
            vis = _wheel115!(ui, list, vp, tid, st, cols, rows, nothing, 20.0f0)
            (3 in vis) && break
        end
        @test 3 in vis
        @test st.edit_committed == false
        @test st.edit_pending_commit == false
        @test st.editing_row == Int32(0)
        @test st.editing_col == Int32(0)
        @test st.edit_commit_row == Int32(0)
        @test !any(n -> n.kind == NODE_TEXT_INPUT, ui.layout.nodes[1:ui.layout.count])

        # row_key path: same cancel, and scrolling the keyed row back does not commit.
        tidk = widget_id("tbl_115_key")
        rowsk = [["R$(r)_1", "R$(r)_2"] for r in 1:40]
        idsk = UInt64[r for r in 1:40]
        stk = TableState()
        _arm_pending115!(ui, list, vp, tidk, stk, cols, rowsk, idsk)
        @test stk.edit_has_row_key == true
        @test stk.edit_row_key == UInt64(3)
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        visk = _step115!(ui, list, vp, tidk, stk, cols, rowsk, idsk)
        @test !(3 in visk)
        _assert_escape_cancelled!(stk, inp)
        @test stk.edit_has_row_key == false
        @test stk.edit_row_key == UInt64(0)
        for _ in 1:15
            reset_frame_input!(inp)
            visk = _step115!(ui, list, vp, tidk, stk, cols, rowsk, idsk)
            @test stk.edit_pending_commit == false && stk.editing_row == Int32(0)
            @test stk.edit_committed == false
        end
        for _ in 1:4
            visk = _wheel115!(ui, list, vp, tidk, stk, cols, rowsk, idsk, 20.0f0)
            (3 in visk) && break
        end
        @test 3 in visk
        @test stk.edit_committed == false
        @test stk.edit_commit_key == UInt64(0)
        @test stk.editing_row == Int32(0)
        @test !any(n -> n.kind == NODE_TEXT_INPUT, ui.layout.nodes[1:ui.layout.count])

        # Same frame the row scrolls back into view, Escape still cancels (no late commit).
        tids = widget_id("tbl_115_same")
        rowss = [["R$(r)_1", "R$(r)_2"] for r in 1:40]
        sts = TableState()
        _arm_pending115!(ui, list, vp, tids, sts, cols, rowss, nothing)
        rects = widget_rect(ui, tids)
        reset_frame_input!(inp)
        inp.mouse_x = rects.x + 50.0f0
        inp.mouse_y = rects.y + 50.0f0
        inp.wheel_y = 20.0f0
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        viss = _step115!(ui, list, vp, tids, sts, cols, rowss, nothing)
        @test 3 in viss
        _assert_escape_cancelled!(sts, inp)
        @test !any(n -> n.kind == NODE_TEXT_INPUT, ui.layout.nodes[1:ui.layout.count])

        # A modal that already owns the keyboard must keep the pending commit.
        tidm = widget_id("tbl_115_modal")
        rowsm = [["R$(r)_1", "R$(r)_2"] for r in 1:40]
        stm = TableState()
        _arm_pending115!(ui, list, vp, tidm, stm, cols, rowsm, nothing)
        reset_frame_input!(inp)
        _step115!(ui, list, vp, tidm, stm, cols, rowsm, nothing; with_modal = true)
        @test stm.edit_pending_commit == true && stm.editing_row == Int32(3)
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        _step115!(ui, list, vp, tidm, stm, cols, rowsm, nothing; with_modal = true)
        @test ui.overlays.modal_active == true
        @test stm.edit_pending_commit == true
        @test stm.editing_row == Int32(3)
        @test stm.editing_col == Int32(1)
        @test stm.edit_committed == false
        @test stm.edit_commit_row == Int32(0)
        @test Strata.edit_history_can_undo(stm.edit_buf.history)

        # 0 B on the Escape frame and on the idle frames after the cancel.
        tidz = widget_id("tbl_115_z")
        rowsz = [["R$(r)_1", "R$(r)_2"] for r in 1:40]
        stz = TableState()
        _arm_pending115!(ui, list, vp, tidz, stz, cols, rowsz, nothing)
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        _step115!(ui, list, vp, tidz, stz, cols, rowsz, nothing) # compile
        tidz2 = widget_id("tbl_115_z2")
        stz2 = TableState()
        _arm_pending115!(ui, list, vp, tidz2, stz2, cols, rowsz, nothing)
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        inp.quit = true
        @test (@allocated _step115!(ui, list, vp, tidz2, stz2, cols, rowsz, nothing)) == 0
        _assert_escape_cancelled!(stz2, inp)
        reset_frame_input!(inp)
        _step115!(ui, list, vp, tidz2, stz2, cols, rowsz, nothing)
        reset_frame_input!(inp)
        @test (@allocated _step115!(ui, list, vp, tidz2, stz2, cols, rowsz, nothing)) == 0
        @test stz2.edit_pending_commit == false && stz2.editing_row == Int32(0)
        @test stz2.edit_committed == false
    end
end
