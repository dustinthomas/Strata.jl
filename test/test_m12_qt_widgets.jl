using Test
using Strata

@testset "M12-S4: Everyday Qt Widgets & Standard Dialogs" begin
    @testset "begin_wrap! / end_wrap! Flow Layout (0 B/frame)" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(1024)
        ids = [widget_id("chip_$i") for i in 1:6]

        begin_frame!(ui, Rect(0.0f0, 0.0f0, 260.0f0, 200.0f0), 0.016f0)
        begin_wrap!(ui; gap = 8.0f0, row_gap = 10.0f0)
        for i in 1:6
            ui_button!(ui, ids[i], "A"; min_w = 80.0f0, height = 28.0f0)
        end
        end_wrap!(ui)
        end_frame!(ui, list)

        r1 = widget_rect(ui, ids[1])
        r2 = widget_rect(ui, ids[2])
        r3 = widget_rect(ui, ids[3])
        r4 = widget_rect(ui, ids[4])
        @test r1.y == r2.y && r2.y == r3.y
        @test r4.y > r1.y # wrapped onto second row
        @test r4.x == r1.x

        function _step_wrap!(u, l, wids)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 260.0f0, 200.0f0), 0.016f0)
            begin_wrap!(u; gap = 8.0f0, row_gap = 10.0f0)
            for i in 1:6
                ui_button!(u, wids[i], "Chip"; min_w = 80.0f0, height = 28.0f0)
            end
            end_wrap!(u)
            end_frame!(u, l)
            return nothing
        end
        _step_wrap!(ui, list, ids)
        @test (@allocated _step_wrap!(ui, list, ids)) == 0
    end

    @testset "Closable & Reorderable ui_tab_bar!" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(1024)
        tid = widget_id("m12_tabs")
        tabs = ["Tab A", "Tab B", "Tab C"]

        begin_frame!(ui, Rect(0.0f0, 0.0f0, 420.0f0, 100.0f0), 0.016f0)
        act = ui_tab_bar!(ui, tid, Int32(1), tabs; closable = true, reorderable = true)
        end_frame!(ui, list)
        @test act == Int32(1)
        @test ui_tab_closed_index(ui) == Int32(0)

        r = widget_rect(ui, tid)
        t1_w = measure_text_width(atlas, tabs[1], ui.theme.font_sm) + 40.0f0
        t2_w = measure_text_width(atlas, tabs[2], ui.theme.font_sm) + 40.0f0
        # Click close 'x' on Tab 2 (last 22px of tab 2)
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = r.x + t1_w + 6.0f0 + t2_w - 10.0f0
        inp.mouse_y = r.y + r.h * 0.5f0
        inp.mouse_clicked = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 420.0f0, 100.0f0), 0.016f0)
        ui_tab_bar!(ui, tid, Int32(1), tabs; closable = true, reorderable = true)
        end_frame!(ui, list)
        @test ui_tab_closed_index(ui) == Int32(2)
    end

    @testset "ui_spinner!, ui_breadcrumbs!, SplitPane Double-Click Reset" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(1024)
        bc_id = widget_id("m12_bc")
        sp_id = widget_id("m12_sp")
        parts = ["Workspace", "src", "Strata.jl"]

        begin_frame!(ui, Rect(0.0f0, 0.0f0, 500.0f0, 240.0f0), 0.016f0)
        begin_vstack!(ui; gap = 6.0f0)
        ui_spinner!(ui; size = 22.0f0)
        bc_click = ui_breadcrumbs!(ui, bc_id, parts)
        begin_split!(ui, sp_id; default_ratio = 0.40f0)
        ui_label!(ui, "Left")
        split_second!(ui)
        ui_label!(ui, "Right")
        end_split!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        @test bc_click == Int32(0)
        @test ui_needs_redraw(ui) # spinner sets ui.animating = true

        # Click first breadcrumb segment
        bc_r = widget_rect(ui, bc_id)
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = bc_r.x + 12.0f0
        inp.mouse_y = bc_r.y + bc_r.h * 0.5f0
        inp.mouse_clicked = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 500.0f0, 240.0f0), 0.016f0)
        bc_click2 = ui_breadcrumbs!(ui, bc_id, parts)
        end_frame!(ui, list)
        @test bc_click2 == Int32(1)

        # SplitPane double-click resets ratio to default_ratio
        slot = state_find_slot(ui.store, sp_id)
        state_update_split!(ui.store, sp_id, 0.70f0, ui.store.entries[slot].flags, ui.frame_index)
        sp_r = ui.store.entries[slot].last_rect
        avail = sp_r.w - 8.0f0
        bar_x = sp_r.x + avail * 0.70f0 + 2.0f0
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = bar_x
        inp.mouse_y = sp_r.y + sp_r.h * 0.5f0
        inp.mouse_clicked = true
        inp.mouse_double_clicked = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 500.0f0, 240.0f0), 0.016f0)
        begin_split!(ui, sp_id; default_ratio = 0.40f0)
        ui_label!(ui, "Left")
        split_second!(ui)
        ui_label!(ui, "Right")
        end_split!(ui)
        end_frame!(ui, list)
        @test isapprox(ui.store.entries[state_find_slot(ui.store, sp_id)].split_ratio, 0.40f0; atol = 0.01f0)
    end

    @testset "Standard Modal Dialogs & DatePicker" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(1024)
        cid = widget_id("m12_confirm")
        iid = widget_id("m12_input_dlg")
        did = widget_id("m12_date")
        tb = TextBuffer("default_val")

        # Confirm dialog: Escape cancels (-1)
        reset!(list)
        reset_frame_input!(inp)
        inp.last_key = KEY_ESCAPE
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 600.0f0, 400.0f0), 0.016f0)
        res = ui_confirm_dialog!(ui, cid, true, "Delete?", "Are you sure?"; danger = true)
        end_frame!(ui, list)
        @test res == Int32(-1)

        # Input dialog: Return on opening frame is ignored (0), Return on second frame confirms (1)
        reset!(list)
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 600.0f0, 400.0f0), 0.016f0)
        res2_open = ui_input_dialog!(ui, iid, true, "Rename", "New name:", tb)
        end_frame!(ui, list)
        @test res2_open == Int32(0)

        reset!(list)
        reset_frame_input!(inp)
        inp.last_key = KEY_RETURN
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 600.0f0, 400.0f0), 0.016f0)
        res2 = ui_input_dialog!(ui, iid, true, "Rename", "New name:", tb)
        end_frame!(ui, list)
        @test res2 == Int32(1)
        # Close frame resets modal rect so re-open with Return also ignores opening frame
        reset!(list); reset_frame_input!(inp)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 600.0f0, 400.0f0), 0.016f0)
        @test ui_input_dialog!(ui, iid, false, "Rename", "New name:", tb) == Int32(0)
        end_frame!(ui, list)

        # Regression: opening ui_confirm_dialog!(danger=true/false) or ui_input_dialog! via focused button + Return
        # must NOT confirm on the opening frame; danger=true starts focused on Cancel (PR #16 blocking bug)
        for kind in (:confirm_danger, :confirm_safe, :input)
            u_d = UIContext(atlas, InputState())
            l_d = DrawList(1024)
            bid_d = widget_id("open_btn")
            did_d = widget_id("open_dlg")
            tb_d = TextBuffer("keep")
            d_open = false
            function _dlg_step!(; key = Int32(0))
                reset!(l_d); reset_frame_input!(u_d.input)
                u_d.input.last_key = key
                begin_frame!(u_d, Rect(0.0f0, 0.0f0, 600.0f0, 400.0f0), 0.016f0)
                ui_button!(u_d, bid_d, "Delete") && (d_open = true)
                r_d = if kind == :confirm_danger
                    ui_confirm_dialog!(u_d, did_d, d_open, "Delete?", "Really?"; danger = true)
                elseif kind == :confirm_safe
                    ui_confirm_dialog!(u_d, did_d, d_open, "Proceed?", "Continue?"; danger = false)
                else
                    ui_input_dialog!(u_d, did_d, d_open, "Rename", "Name:", tb_d)
                end
                end_frame!(u_d, l_d)
                r_d != Int32(0) && (d_open = false)
                return r_d
            end
            _dlg_step!(); _dlg_step!()
            u_d.focus.focused_id = Strata._scoped_id(u_d, bid_d)
            @test _dlg_step!(; key = KEY_RETURN) == Int32(0)
            @test d_open == true
            if kind == :confirm_danger
                cancel_sid = Strata._scoped_id(u_d, widget_id("dlg_cancel", did_d))
                @test u_d.focus.requested_focus == cancel_sid
                @test _dlg_step!() == Int32(0)
                @test u_d.focus.focused_id == cancel_sid
                @test _dlg_step!(; key = KEY_RETURN) == Int32(-1)
                @test d_open == false
            else
                @test _dlg_step!(; key = KEY_RETURN) == Int32(1)
                @test d_open == false
            end
            # Re-open via Return after closing also ignores opening frame
            _dlg_step!()
            u_d.focus.focused_id = Strata._scoped_id(u_d, bid_d)
            @test _dlg_step!(; key = KEY_RETURN) == Int32(0)
            @test d_open == true
        end

        # DatePicker: leap year Feb 2024 has 29 days, 0 B/frame
        @test isbitstype(DateValue)
        d0 = DateValue(Int32(2024), Int32(2), Int32(15))
        function _step_dp!(u, l, dpid, dv)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 600.0f0, 400.0f0), 0.016f0)
            out_d, chg = ui_date_picker!(u, dpid, dv)
            end_frame!(u, l)
            return out_d
        end
        reset_frame_input!(inp)
        d1 = _step_dp!(ui, list, did, d0)
        @test d1 == d0
        @test (@allocated _step_dp!(ui, list, did, d0)) == 0
    end

    @testset "#58: Tab Reorder Active Tracking, Move Semantics & Per-Bar Isolation" begin
        atlas = empty_sdf_atlas()
        vp = Rect(0.0f0, 0.0f0, 800.0f0, 200.0f0)
        inp = InputState()
        ui = UIContext(atlas, inp)
        dl = DrawList(2048)
        tid = widget_id("repro_tabs")
        labs = ["Alpha", "Beta", "Gamma", "Delta"]
        active = Int32(1)

        function _step_tabs!(; mx = -1.0f0, my = -1.0f0, down = false, clicked = false)
            reset!(dl); reset_frame_input!(inp)
            if mx >= 0.0f0
                inp.mouse_x = mx; inp.mouse_y = my
            end
            inp.mouse_down = down; inp.mouse_clicked = clicked
            begin_frame!(ui, vp, 0.016f0)
            active = ui_tab_bar!(ui, tid, active, labs; reorderable = true)
            end_frame!(ui, dl)
            f, t = ui_tab_reorder_swap(ui)
            ui_tab_reorder_apply!(labs, f, t)
            return (f, t)
        end

        _step_tabs!(); _step_tabs!()
        r = widget_rect(ui, tid)
        cy = r.y + r.h * 0.5f0
        tw(l) = measure_text_width(atlas, l, ui.theme.font_sm) + 24.0f0
        cx(ls, i) = r.x + sum(tw(ls[j]) + 6.0f0 for j in 1:(i - 1); init = 0.0f0) + tw(ls[i]) * 0.5f0

        # Press Beta (2) -> drag onto Gamma (3): active automatically follows Beta to slot 3
        orig = copy(labs)
        _step_tabs!(; mx = cx(orig, 2), my = cy, down = true, clicked = true)
        @test active == Int32(2) && labs[active] == "Beta"
        f, t = _step_tabs!(; mx = cx(orig, 3) + 10.0f0, my = cy, down = true)
        @test (f, t) == (Int32(2), Int32(3))
        @test active == Int32(3) && labs[active] == "Beta"
        _step_tabs!(; mx = cx(orig, 3) + 10.0f0, my = cy, down = false)
        @test active == Int32(3) && labs[active] == "Beta"

        # Non-adjacent fast drag: drag Alpha (1) directly onto Delta (4) -> move semantics [Gamma, Beta, Delta, Alpha]
        orig2 = copy(labs)
        _step_tabs!(; mx = cx(orig2, 1), my = cy, down = true, clicked = true)
        @test active == Int32(1) && labs[active] == "Alpha"
        f2, t2 = _step_tabs!(; mx = cx(orig2, 4), my = cy, down = true)
        @test (f2, t2) == (Int32(1), Int32(4))
        @test labs == ["Gamma", "Beta", "Delta", "Alpha"]
        @test active == Int32(4) && labs[active] == "Alpha"
        _step_tabs!(; mx = cx(orig2, 4), my = cy, down = false)

        # Move helper allocates 0 B
        tmp_v = ["A", "B", "C", "D"]
        @test (@allocated ui_tab_reorder_apply!(tmp_v, Int32(1), Int32(4))) == 0

        # Per-bar isolation: bar A close/swap must NOT bleed into bar B
        u_ab = UIContext(atlas, InputState())
        l_ab = DrawList(2048)
        ta = widget_id("bar_a"); tb_id = widget_id("bar_b")
        la = ["One", "Two", "Three"]; lb = ["X", "Y", "Z"]
        begin_frame!(u_ab, Rect(0.0f0, 0.0f0, 600.0f0, 200.0f0), 0.016f0)
        begin_vstack!(u_ab; gap = 10.0f0)
        ui_tab_bar!(u_ab, ta, Int32(1), la; closable = true, reorderable = true)
        ui_tab_bar!(u_ab, tb_id, Int32(1), lb; closable = true, reorderable = true)
        end_container!(u_ab)
        end_frame!(u_ab, l_ab)

        ra = widget_rect(u_ab, ta)
        t1w = measure_text_width(atlas, la[1], u_ab.theme.font_sm) + 40.0f0
        t2w = measure_text_width(atlas, la[2], u_ab.theme.font_sm) + 40.0f0
        reset!(l_ab); reset_frame_input!(u_ab.input)
        u_ab.input.mouse_x = ra.x + t1w + 6.0f0 + t2w - 10.0f0
        u_ab.input.mouse_y = ra.y + ra.h * 0.5f0
        u_ab.input.mouse_clicked = true
        begin_frame!(u_ab, Rect(0.0f0, 0.0f0, 600.0f0, 200.0f0), 0.016f0)
        begin_vstack!(u_ab; gap = 10.0f0)
        ui_tab_bar!(u_ab, ta, Int32(1), la; closable = true, reorderable = true)
        closed_after_a = ui_tab_closed_index(u_ab)
        ui_tab_bar!(u_ab, tb_id, Int32(1), lb; closable = true, reorderable = true)
        closed_after_b = ui_tab_closed_index(u_ab)
        end_container!(u_ab)
        end_frame!(u_ab, l_ab)
        @test closed_after_a == Int32(2)
        @test closed_after_b == Int32(0)
    end

    @testset "#58: Tab Reorder Hardening (stale drag, right-to-left move, per-bar swap isolation)" begin
        atlas = empty_sdf_atlas()
        vp = Rect(0.0f0, 0.0f0, 800.0f0, 200.0f0)

        function _tab_frame!(ui, inp, dl, tid, labels, active; mx = -1.0f0, my = -1.0f0, down = false, clicked = false)
            reset!(dl); reset_frame_input!(inp)
            if mx >= 0.0f0
                inp.mouse_x = mx; inp.mouse_y = my
            end
            inp.mouse_down = down; inp.mouse_clicked = clicked
            begin_frame!(ui, vp, 0.016f0)
            act = ui_tab_bar!(ui, tid, active, labels; reorderable = true)
            end_frame!(ui, dl)
            return act
        end
        function _tab_node(ui)
            nodes = ui.layout.nodes
            ki = findfirst(k -> nodes[k].kind == Strata.NODE_TAB_BAR, 1:Int(ui.layout.count))
            nd = nodes[ki]
            s0 = Int(nd.text_idx)
            strs = String[ui.layout.strings[s0 + i] for i in 0:(Int(nd.tb_idx) - 1)]
            return (strs, nd)
        end
        tabw(ui, l) = measure_text_width(atlas, l, ui.theme.font_sm) + 24.0f0
        tabx(ui, r, ls, i) = r.x + sum(tabw(ui, ls[j]) + 6.0f0 for j in 1:(i - 1); init = 0.0f0) + tabw(ui, ls[i]) * 0.5f0

        function _fresh(labels)
            inp = InputState()
            ui = UIContext(atlas, inp)
            dl = DrawList(2048)
            tid = widget_id("hard_tabs")
            _tab_frame!(ui, inp, dl, tid, labels, Int32(1))
            _tab_frame!(ui, inp, dl, tid, labels, Int32(1))
            return (ui, inp, dl, tid, widget_rect(ui, tid))
        end

        # 1) Stale drag index after the label list shrinks mid-drag must not swap out of range
        let labs4 = ["Alpha", "Beta", "Gamma", "Delta"], labs2 = ["Alpha", "Beta"]
            ui, inp, dl, tid, r = _fresh(labs4)
            cy = r.y + r.h * 0.5f0
            act = _tab_frame!(ui, inp, dl, tid, labs4, Int32(1); mx = tabx(ui, r, labs4, 4), my = cy, down = true, clicked = true)
            @test act == Int32(4)
            act = _tab_frame!(ui, inp, dl, tid, labs2, act; mx = tabx(ui, r, labs2, 2), my = cy, down = true)
            @test ui_tab_reorder_swap(ui) == (Int32(0), Int32(0))
            @test act >= Int32(1) && act <= Int32(length(labs2))
            strs, _ = _tab_node(ui)
            @test strs == labs2
        end

        # 1b) Stale drag index when pointer is OFF the bar on shrink must clear drag state
        let labs4 = ["Alpha", "Beta", "Gamma", "Delta"], labs2 = ["Alpha", "Beta"]
            ui, inp, dl, tid, r = _fresh(labs4)
            cy = r.y + r.h * 0.5f0
            act = _tab_frame!(ui, inp, dl, tid, labs4, Int32(1); mx = tabx(ui, r, labs4, 4), my = cy, down = true, clicked = true)
            slot = state_find_slot(ui.store, tid)
            @test slot > Int32(0)
            ent0 = ui.store.entries[slot]
            @test (ent0.flags & Strata.ENTRY_FLAG_DRAGGING) != UInt32(0)
            @test ent0.drag_offset == 4.0f0
            act = _tab_frame!(ui, inp, dl, tid, labs2, act; mx = r.x + r.w + 25.0f0, my = 100.0f0, down = true)
            ent1 = ui.store.entries[state_find_slot(ui.store, tid)]
            @test (ent1.flags & Strata.ENTRY_FLAG_DRAGGING) == UInt32(0)
            @test ent1.drag_offset == 0.0f0
            @test ui_tab_reorder_swap(ui) == (Int32(0), Int32(0))
            @test act >= Int32(1) && act <= Int32(length(labs2))
        end

        # 2a) Prior tab closes mid-drag ([A,B,C,D] -> [B,C,D]) while holding onto slot 1: must cancel, not swap(3,1)
        let labs4 = ["A", "B", "C", "D"], labs3 = ["B", "C", "D"]
            ui, inp, dl, tid, r = _fresh(labs4)
            cy = r.y + r.h * 0.5f0
            act = _tab_frame!(ui, inp, dl, tid, labs4, Int32(1); mx = tabx(ui, r, labs4, 3), my = cy, down = true, clicked = true)
            @test act == Int32(3)
            act = _tab_frame!(ui, inp, dl, tid, labs3, act; mx = tabx(ui, r, labs3, 1), my = cy, down = true)
            @test ui_tab_reorder_swap(ui) == (Int32(0), Int32(0))
            ent = ui.store.entries[state_find_slot(ui.store, tid)]
            @test (ent.flags & Strata.ENTRY_FLAG_DRAGGING) == UInt32(0)
            @test ent.drag_offset == 0.0f0
            strs, _ = _tab_node(ui)
            @test strs == labs3
        end

        # 2b) Prior tab closes and another appends in the same frame ([A,B,C,D] -> [B,C,D,E]): same length, must cancel
        let labs4 = ["A", "B", "C", "D"], labs4b = ["B", "C", "D", "E"]
            ui, inp, dl, tid, r = _fresh(labs4)
            cy = r.y + r.h * 0.5f0
            act = _tab_frame!(ui, inp, dl, tid, labs4, Int32(1); mx = tabx(ui, r, labs4, 3), my = cy, down = true, clicked = true)
            @test act == Int32(3)
            act = _tab_frame!(ui, inp, dl, tid, labs4b, act; mx = tabx(ui, r, labs4b, 1), my = cy, down = true)
            @test ui_tab_reorder_swap(ui) == (Int32(0), Int32(0))
            ent = ui.store.entries[state_find_slot(ui.store, tid)]
            @test (ent.flags & Strata.ENTRY_FLAG_DRAGGING) == UInt32(0)
            @test ent.drag_offset == 0.0f0
        end

        # 2c) Tab count changes mid-drag while dragged slot label is unchanged ([A,B,C,D] -> [A,B,C]): must cancel
        let labs4 = ["A", "B", "C", "D"], labs3 = ["A", "B", "C"]
            ui, inp, dl, tid, r = _fresh(labs4)
            cy = r.y + r.h * 0.5f0
            act = _tab_frame!(ui, inp, dl, tid, labs4, Int32(1); mx = tabx(ui, r, labs4, 2), my = cy, down = true, clicked = true)
            @test act == Int32(2)
            act = _tab_frame!(ui, inp, dl, tid, labs3, act; mx = tabx(ui, r, labs3, 1), my = cy, down = true)
            @test ui_tab_reorder_swap(ui) == (Int32(0), Int32(0))
            ent = ui.store.entries[state_find_slot(ui.store, tid)]
            @test (ent.flags & Strata.ENTRY_FLAG_DRAGGING) == UInt32(0)
            @test ent.drag_offset == 0.0f0
        end

        # 2d) Dragged slot label changes to a low-half hash collision (same hlo, different hhi): must cancel via high bits
        function _find_sig_collision(match_idx::Int, diff_idx::Int)
            seen = Dict{Float32, Tuple{String, Float32}}()
            for i in 1:1_000_000
                lbl = "T$i"
                sig = Strata._tab_label_sig(lbl)
                k = sig[match_idx]
                v = sig[diff_idx]
                if haskey(seen, k)
                    prev_lbl, prev_v = seen[k]
                    prev_v != v && return (true, prev_lbl, lbl)
                else
                    seen[k] = (lbl, v)
                end
            end
            return (false, "", "")
        end
        let (found, l1, l2) = _find_sig_collision(1, 2)
            @test found
            s1 = Strata._tab_label_sig(l1)
            s2 = Strata._tab_label_sig(l2)
            @test s1[1] == s2[1] && s1[2] != s2[2]
            labs4a = ["A", l1, "C", "D"]
            labs4b = ["A", l2, "C", "D"]
            ui, inp, dl, tid, r = _fresh(labs4a)
            cy = r.y + r.h * 0.5f0
            act = _tab_frame!(ui, inp, dl, tid, labs4a, Int32(1); mx = tabx(ui, r, labs4a, 2), my = cy, down = true, clicked = true)
            @test act == Int32(2)
            act = _tab_frame!(ui, inp, dl, tid, labs4b, act; mx = tabx(ui, r, labs4b, 1), my = cy, down = true)
            @test ui_tab_reorder_swap(ui) == (Int32(0), Int32(0))
            ent = ui.store.entries[state_find_slot(ui.store, tid)]
            @test (ent.flags & Strata.ENTRY_FLAG_DRAGGING) == UInt32(0)
            @test ent.drag_offset == 0.0f0
        end

        # 2d2) Dragged slot label changes to a high-half hash collision (same hhi, different hlo): must cancel via low bits
        let (found, l1, l2) = _find_sig_collision(2, 1)
            @test found
            s1 = Strata._tab_label_sig(l1)
            s2 = Strata._tab_label_sig(l2)
            @test s1[2] == s2[2] && s1[1] != s2[1]
            labs4a = ["A", l1, "C", "D"]
            labs4b = ["A", l2, "C", "D"]
            ui, inp, dl, tid, r = _fresh(labs4a)
            cy = r.y + r.h * 0.5f0
            act = _tab_frame!(ui, inp, dl, tid, labs4a, Int32(1); mx = tabx(ui, r, labs4a, 2), my = cy, down = true, clicked = true)
            @test act == Int32(2)
            act = _tab_frame!(ui, inp, dl, tid, labs4b, act; mx = tabx(ui, r, labs4b, 1), my = cy, down = true)
            @test ui_tab_reorder_swap(ui) == (Int32(0), Int32(0))
            ent = ui.store.entries[state_find_slot(ui.store, tid)]
            @test (ent.flags & Strata.ENTRY_FLAG_DRAGGING) == UInt32(0)
            @test ent.drag_offset == 0.0f0
        end

        # 2e) Continuous multi-step drag without closing (3 -> 2 -> 1) still works across frames
        let labs = ["A", "B", "C", "D"]
            ui, inp, dl, tid, r = _fresh(labs)
            cy = r.y + r.h * 0.5f0
            orig = copy(labs)
            act = _tab_frame!(ui, inp, dl, tid, labs, Int32(1); mx = tabx(ui, r, orig, 3), my = cy, down = true, clicked = true)
            @test act == Int32(3)
            act = _tab_frame!(ui, inp, dl, tid, labs, act; mx = tabx(ui, r, orig, 2), my = cy, down = true)
            @test ui_tab_reorder_swap(ui) == (Int32(3), Int32(2))
            @test act == Int32(2)
            @test ui_tab_reorder_apply!(labs, Int32(3), Int32(2))
            @test labs == ["A", "C", "B", "D"]
            act = _tab_frame!(ui, inp, dl, tid, labs, act; mx = tabx(ui, r, labs, 1), my = cy, down = true)
            @test ui_tab_reorder_swap(ui) == (Int32(2), Int32(1))
            @test act == Int32(1)
            @test ui_tab_reorder_apply!(labs, Int32(2), Int32(1))
            @test labs == ["C", "A", "B", "D"]
            @test labs[act] == "C"
        end

        # 3) Closing all tabs mid-drag (n <= 0) clears drag state so restoring [A,B,C,D] while holding does not swap(4,1)
        let labs4 = ["A", "B", "C", "D"]
            ui, inp, dl, tid, r = _fresh(labs4)
            cy = r.y + r.h * 0.5f0
            act = _tab_frame!(ui, inp, dl, tid, labs4, Int32(1); mx = tabx(ui, r, labs4, 4), my = cy, down = true, clicked = true)
            ent0 = ui.store.entries[state_find_slot(ui.store, tid)]
            @test (ent0.flags & Strata.ENTRY_FLAG_DRAGGING) != UInt32(0)
            @test ent0.drag_offset == 4.0f0
            act = _tab_frame!(ui, inp, dl, tid, String[], act; mx = tabx(ui, r, labs4, 1), my = cy, down = true)
            @test act == Int32(0)
            @test ui_tab_reorder_swap(ui) == (Int32(0), Int32(0))
            ent1 = ui.store.entries[state_find_slot(ui.store, tid)]
            @test (ent1.flags & Strata.ENTRY_FLAG_DRAGGING) == UInt32(0)
            @test ent1.drag_offset == 0.0f0
            act = _tab_frame!(ui, inp, dl, tid, labs4, Int32(1); mx = tabx(ui, r, labs4, 1), my = cy, down = true)
            @test ui_tab_reorder_swap(ui) == (Int32(0), Int32(0))
            ent2 = ui.store.entries[state_find_slot(ui.store, tid)]
            @test (ent2.flags & Strata.ENTRY_FLAG_DRAGGING) == UInt32(0)
            @test ent2.drag_offset == 0.0f0
        end

        # 4) Right-to-left non-adjacent move (4 -> 1): same-frame labels, apply!, and active follow the moved tab
        let labs = ["Alpha", "Beta", "Gamma", "Delta"]
            ui, inp, dl, tid, r = _fresh(labs)
            cy = r.y + r.h * 0.5f0
            orig = copy(labs)
            act = _tab_frame!(ui, inp, dl, tid, labs, Int32(1); mx = tabx(ui, r, orig, 4), my = cy, down = true, clicked = true)
            @test act == Int32(4)
            act = _tab_frame!(ui, inp, dl, tid, labs, act; mx = tabx(ui, r, orig, 1), my = cy, down = true)
            f, t = ui_tab_reorder_swap(ui)
            @test (f, t) == (Int32(4), Int32(1))
            strs, nd = _tab_node(ui)
            @test strs == ["Delta", "Alpha", "Beta", "Gamma"]
            @test Int32(round(nd.value)) == act == Int32(1)
            @test Int32(round(nd.aux)) == Int32(1)
            @test ui_tab_reorder_apply!(labs, f, t)
            @test labs == ["Delta", "Alpha", "Beta", "Gamma"]
            @test labs[act] == "Delta"
            _tab_frame!(ui, inp, dl, tid, labs, act; mx = tabx(ui, r, orig, 1), my = cy, down = false)
        end

        # 5) Left-to-right non-adjacent move (1 -> 4): same-frame labels match the move
        let labs = ["Alpha", "Beta", "Gamma", "Delta"]
            ui, inp, dl, tid, r = _fresh(labs)
            cy = r.y + r.h * 0.5f0
            orig = copy(labs)
            act = _tab_frame!(ui, inp, dl, tid, labs, Int32(1); mx = tabx(ui, r, orig, 1), my = cy, down = true, clicked = true)
            act = _tab_frame!(ui, inp, dl, tid, labs, act; mx = tabx(ui, r, orig, 4), my = cy, down = true)
            @test ui_tab_reorder_swap(ui) == (Int32(1), Int32(4))
            strs, nd = _tab_node(ui)
            @test strs == ["Beta", "Gamma", "Delta", "Alpha"]
            @test Int32(round(nd.value)) == act == Int32(4)
        end

        # 6) A non-dragged active tab shifts by one slot when the dragged tab crosses it
        let labs = ["Alpha", "Beta", "Gamma", "Delta"]
            ui, inp, dl, tid, r = _fresh(labs)
            cy = r.y + r.h * 0.5f0
            orig = copy(labs)
            _tab_frame!(ui, inp, dl, tid, labs, Int32(1); mx = tabx(ui, r, orig, 1), my = cy, down = true, clicked = true)
            act = _tab_frame!(ui, inp, dl, tid, labs, Int32(2); mx = tabx(ui, r, orig, 4), my = cy, down = true)
            f, t = ui_tab_reorder_swap(ui)
            ui_tab_reorder_apply!(labs, f, t)
            @test act == Int32(1) && labs[act] == "Beta"
        end
        let labs = ["Alpha", "Beta", "Gamma", "Delta"]
            ui, inp, dl, tid, r = _fresh(labs)
            cy = r.y + r.h * 0.5f0
            orig = copy(labs)
            _tab_frame!(ui, inp, dl, tid, labs, Int32(1); mx = tabx(ui, r, orig, 4), my = cy, down = true, clicked = true)
            act = _tab_frame!(ui, inp, dl, tid, labs, Int32(2); mx = tabx(ui, r, orig, 1), my = cy, down = true)
            f, t = ui_tab_reorder_swap(ui)
            ui_tab_reorder_apply!(labs, f, t)
            @test act == Int32(3) && labs[act] == "Beta"
        end

        # 7) ui_tab_reorder_apply! bounds / no-op returns and 0-alloc steady-state bar
        let v = ["A", "B", "C", "D"]
            for (a, b) in ((0, 2), (1, 0), (5, 2), (2, 5), (2, 2), (-1, 2))
                @test !ui_tab_reorder_apply!(v, Int32(a), Int32(b))
                @test v == ["A", "B", "C", "D"]
            end
            @test ui_tab_reorder_apply!(v, Int32(4), Int32(1))
            @test v == ["D", "A", "B", "C"]
            @test (@allocated ui_tab_reorder_apply!(v, Int32(4), Int32(1))) == 0
        end
        function _alloc_tab_step!(ui, dl, tid, tabs)
            reset!(dl)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 200.0f0), 0.016f0)
            ui_tab_bar!(ui, tid, Int32(1), tabs; closable = true, reorderable = true)
            end_frame!(ui, dl)
            return nothing
        end
        let ui = UIContext(atlas, InputState()), dl = DrawList(2048), tid = widget_id("alloc_tabs"), tabs = ["A", "B", "C"]
            _alloc_tab_step!(ui, dl, tid, tabs); _alloc_tab_step!(ui, dl, tid, tabs)
            @test (@allocated _alloc_tab_step!(ui, dl, tid, tabs)) == 0
        end

        # 8) Per-bar isolation of ui_tab_reorder_swap / ui_tab_closed_index
        let ui = UIContext(atlas, InputState()), dl = DrawList(4096)
            ta = widget_id("iso_a"); tb = widget_id("iso_b"); te = widget_id("iso_empty")
            la = ["One", "Two", "Three"]; lb = ["X", "Y", "Z"]; le = String[]
            function _two_bars!(ui, dl, mx, my, down, clicked)
                reset!(dl); reset_frame_input!(ui.input)
                if mx >= 0.0f0
                    ui.input.mouse_x = mx; ui.input.mouse_y = my
                end
                ui.input.mouse_down = down; ui.input.mouse_clicked = clicked
                begin_frame!(ui, Rect(0.0f0, 0.0f0, 600.0f0, 300.0f0), 0.016f0)
                begin_vstack!(ui; gap = 10.0f0)
                act_a = ui_tab_bar!(ui, ta, Int32(1), la; closable = true, reorderable = true)
                sw_a = ui_tab_reorder_swap(ui); cl_a = ui_tab_closed_index(ui)
                act_b = ui_tab_bar!(ui, tb, Int32(1), lb; closable = true, reorderable = true)
                sw_b = ui_tab_reorder_swap(ui); cl_b = ui_tab_closed_index(ui)
                act_e = ui_tab_bar!(ui, te, Int32(1), le; closable = true, reorderable = true)
                sw_e = ui_tab_reorder_swap(ui); cl_e = ui_tab_closed_index(ui)
                end_container!(ui)
                end_frame!(ui, dl)
                return (act_a, sw_a, cl_a, act_b, sw_b, cl_b, act_e, sw_e, cl_e)
            end
            _two_bars!(ui, dl, -1.0f0, -1.0f0, false, false)
            _two_bars!(ui, dl, -1.0f0, -1.0f0, false, false)
            ra = widget_rect(ui, ta)
            cy = ra.y + ra.h * 0.5f0
            w(l) = measure_text_width(atlas, l, ui.theme.font_sm) + 40.0f0
            left(i) = ra.x + sum(w(la[j]) + 6.0f0 for j in 1:(i - 1); init = 0.0f0) + 10.0f0
            # press tab 1 of bar A, then drag onto tab 3 of bar A
            _two_bars!(ui, dl, left(1), cy, true, true)
            o = _two_bars!(ui, dl, left(3), cy, true, false)
            @test o[1] == Int32(3)
            @test o[2] == (Int32(1), Int32(3))
            @test o[5] == (Int32(0), Int32(0))
            @test o[4] == Int32(1)
            @test o[8] == (Int32(0), Int32(0))
            @test o[7] == Int32(0)
            _two_bars!(ui, dl, left(3), cy, false, false)
            # click close on tab 2 of bar A: bar B and the empty bar must not report it
            o = _two_bars!(ui, dl, left(2) + w(la[2]) - 20.0f0, cy, false, true)
            @test o[3] == Int32(2)
            @test o[6] == Int32(0)
            @test o[9] == Int32(0)
        end
    end

    @testset "#59: begin_wrap! Measure Respects Container Width (Zero Overlap / Zero Gap)" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        dl = DrawList(2048)
        vp = Rect(0.0f0, 0.0f0, 1000.0f0, 3000.0f0)

        function _wrap_case(pw::Float32; wrapw::Float32 = 0.0f0)
            reset!(dl); reset_frame_input!(inp)
            begin_frame!(ui, vp, 0.016f0)
            begin_hstack!(ui; align = ALIGN_START)
            begin_vstack!(ui; width = pw, gap = 0.0f0)
            begin_wrap!(ui; width = wrapw)
            for _ in 1:8
                ui_rect!(ui, rgba(200, 50, 50); width = 80.0f0, height = 20.0f0)
            end
            end_wrap!(ui)
            ui_rect!(ui, rgba(0, 200, 0); width = 50.0f0, height = 10.0f0)
            end_container!(ui)
            end_container!(ui)
            end_frame!(ui, dl)
            nodes = ui.layout.nodes
            wi = findfirst(k -> nodes[k].kind == Strata.NODE_WRAP, 1:Int(ui.layout.count))
            nw = nodes[wi]
            c = nw.first_child
            bottom = 0.0f0
            while c > Int32(0)
                bottom = max(bottom, nodes[c].rect.y + nodes[c].rect.h)
                c = nodes[c].next_sibling
            end
            sib = nodes[nw.next_sibling].rect
            return (nw.rect, bottom, sib)
        end

        for pw in (100.0f0, 200.0f0, 320.0f0, 500.0f0, 800.0f0)
            wr, bottom, sib = _wrap_case(pw)
            @test bottom == wr.y + wr.h
            @test sib.y == bottom
        end

        # Explicit width inside wider/narrower columns
        wr1, b1, s1 = _wrap_case(1000.0f0; wrapw = 200.0f0)
        @test b1 == wr1.y + wr1.h && s1.y == b1
        wr2, b2, s2 = _wrap_case(150.0f0; wrapw = 320.0f0)
        @test b2 == wr2.y + wr2.h && s2.y == b2

        # Zero steady-state allocations
        _wrap_case(200.0f0)
        @test (@allocated _wrap_case(200.0f0)) == 0
    end

    @testset "#59: begin_wrap! row_gap=0, Floor Parity, Zero-Width Flex & Fuzz" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        dl = DrawList(4096)
        vp = Rect(0.0f0, 0.0f0, 1200.0f0, 4000.0f0)

        function _collect_wrap_children(nodes, nw)
            rects = Rect[]
            c = nw.first_child
            while c > Int32(0)
                cn = nodes[c]
                if !Strata._node_hidden(cn)
                    push!(rects, cn.rect)
                end
                c = cn.next_sibling
            end
            return rects
        end

        function _run_wrap_layout(pw::Float32, child_specs::Vector{Tuple{Float32, Float32}};
                                  gap::Float32 = 6.0f0, row_gap::Float32 = 6.0f0,
                                  padding::Edges = Edges(0.0f0), wrapw::Float32 = 0.0f0,
                                  align::Align = ALIGN_STRETCH, x_offset::Float32 = 0.0f0)
            reset!(dl); reset_frame_input!(inp)
            begin_frame!(ui, vp, 0.016f0)
            begin_hstack!(ui; align = ALIGN_START, gap = 0.0f0)
            if x_offset > 0.0f0
                ui_rect!(ui, rgba(0, 0, 0, 0); width = x_offset, height = 10.0f0)
            end
            begin_vstack!(ui; width = pw, gap = 0.0f0, align = align)
            begin_wrap!(ui; gap = gap, row_gap = row_gap, padding = padding, width = wrapw)
            for (cw, ch) in child_specs
                ui_rect!(ui, rgba(200, 50, 50); width = cw, height = ch)
            end
            end_wrap!(ui)
            ui_rect!(ui, rgba(0, 200, 0); width = 50.0f0, height = 10.0f0)
            end_container!(ui)
            end_container!(ui)
            end_frame!(ui, dl)
            nodes = ui.layout.nodes
            wi = findfirst(k -> nodes[k].kind == Strata.NODE_WRAP, 1:Int(ui.layout.count))
            nw = nodes[wi]
            crects = _collect_wrap_children(nodes, nw)
            bottom = isempty(crects) ? (nw.rect.y + padding.top) : maximum(r -> r.y + r.h, crects)
            sib = nodes[nw.next_sibling].rect
            return (nw.rect, crects, bottom, sib)
        end

        # 1. row_gap = 0.0f0 honoured (must NOT fall back to gap)
        specs6 = [(80.0f0, 20.0f0) for _ in 1:6]
        wr0, cr0, bot0, sib0 = _run_wrap_layout(200.0f0, specs6; gap = 12.0f0, row_gap = 0.0f0)
        @test cr0[3].y == cr0[1].y + 20.0f0
        @test cr0[5].y == cr0[3].y + 20.0f0
        @test wr0.h == 60.0f0
        @test bot0 == wr0.y + wr0.h
        @test sib0.y == wr0.y + wr0.h

        # gap = 0.0f0, row_gap = 0.0f0 tight packing
        wr00, cr00, bot00, sib00 = _run_wrap_layout(200.0f0, specs6; gap = 0.0f0, row_gap = 0.0f0)
        @test cr00[3].y == cr00[1].y + 20.0f0
        @test cr00[5].y == cr00[3].y + 20.0f0
        @test wr00.h == 60.0f0
        @test bot00 == wr00.y + wr00.h
        @test sib00.y == wr00.y + wr00.h

        # Non-finite / negative gap and row_gap clamped to 0.0f0
        for bad_g in (-5.0f0, NaN32, Inf32, -Inf32)
            wr_b, cr_b, bot_b, sib_b = _run_wrap_layout(200.0f0, specs6; gap = bad_g, row_gap = bad_g)
            @test isfinite(wr_b.h) && isfinite(sib_b.y)
            @test all(r -> isfinite(r.x) && isfinite(r.y) && isfinite(r.w) && isfinite(r.h), cr_b)
            @test wr_b.h == 60.0f0
            @test bot_b == wr_b.y + wr_b.h
            @test sib_b.y == wr_b.y + wr_b.h
        end

        # 2. _measure_wrap vs _place_wrap! floor mismatch (inner.w < 1.0f0 and inner.w == 0.0f0)
        wr_sub, cr_sub, bot_sub, sib_sub = _run_wrap_layout(
            20.5f0, [(0.4f0, 20.0f0), (0.4f0, 20.0f0)];
            gap = 0.2f0, row_gap = 6.0f0, padding = Edges(10.0f0)
        )
        @test cr_sub[2].y == cr_sub[1].y + 26.0f0
        @test abs((bot_sub + 10.0f0) - (wr_sub.y + wr_sub.h)) <= 1f-3
        @test abs(sib_sub.y - (wr_sub.y + wr_sub.h)) <= 1f-3

        wr_zero, cr_zero, bot_zero, sib_zero = _run_wrap_layout(
            20.0f0, [(80.0f0, 20.0f0) for _ in 1:4];
            gap = 0.0f0, row_gap = 4.0f0, padding = Edges(12.0f0)
        )
        for idx in 2:4
            @test cr_zero[idx].y == cr_zero[idx - 1].y + 24.0f0
        end
        @test abs((bot_zero + 12.0f0) - (wr_zero.y + wr_zero.h)) <= 1f-3
        @test abs(sib_zero.y - (wr_zero.y + wr_zero.h)) <= 1f-3

        # 3. Zero-width flex wrap in HStack (n.rect.w == 0.0f0 on Pass 2)
        reset!(dl); reset_frame_input!(inp)
        begin_frame!(ui, vp, 0.016f0)
        begin_vstack!(ui; width = 300.0f0, gap = 0.0f0, align = ALIGN_START)
        begin_hstack!(ui; width = 150.0f0, gap = 0.0f0, align = ALIGN_START)
        ui_rect!(ui, rgba(100, 100, 100); width = 200.0f0, height = 20.0f0)
        begin_wrap!(ui; weight = 1.0f0, gap = 4.0f0, row_gap = 4.0f0)
        for _ in 1:4
            ui_rect!(ui, rgba(200, 50, 50); width = 80.0f0, height = 20.0f0)
        end
        end_wrap!(ui)
        end_container!(ui)
        ui_rect!(ui, rgba(0, 200, 0); width = 50.0f0, height = 10.0f0)
        end_container!(ui)
        end_frame!(ui, dl)
        nodes = ui.layout.nodes
        wi = findfirst(k -> nodes[k].kind == Strata.NODE_WRAP, 1:Int(ui.layout.count))
        nw_flex = nodes[wi]
        hi = findfirst(k -> nodes[k].kind == Strata.NODE_HSTACK, 1:Int(ui.layout.count))
        nh_flex = nodes[hi]
        crects_flex = _collect_wrap_children(nodes, nw_flex)
        bot_flex = maximum(r -> r.y + r.h, crects_flex)
        sib_flex = nodes[nh_flex.next_sibling].rect
        @test nw_flex.rect.w == 0.0f0
        @test nw_flex.rect.h == 92.0f0
        @test bot_flex == nw_flex.rect.y + nw_flex.rect.h
        @test sib_flex.y >= bot_flex

        # 4. Large inner.x offset Float32 consistency with fractional widths and gap
        frac_specs = [(33.333332f0, 15.0f0) for _ in 1:7]
        wr_off, cr_off, bot_off, sib_off = _run_wrap_layout(
            102.0f0, frac_specs; gap = 1.1f0, row_gap = 3.0f0, x_offset = 500.0f0
        )
        @test abs(bot_off - (wr_off.y + wr_off.h)) <= 1f-3
        @test abs(sib_off.y - (wr_off.y + wr_off.h)) <= 1f-3

        # 5. Structural edge cases: empty wrap, hidden children, nested wrap, min_w direct
        pad_asym = Edges(5.0f0, 7.0f0, 9.0f0, 3.0f0)
        wr_emp, cr_emp, _, sib_emp = _run_wrap_layout(200.0f0, Tuple{Float32, Float32}[]; padding = pad_asym)
        @test isempty(cr_emp)
        @test wr_emp.h == 14.0f0
        @test sib_emp.y == wr_emp.y + wr_emp.h

        # Hidden children skipped cleanly
        reset!(dl); reset_frame_input!(inp)
        begin_frame!(ui, vp, 0.016f0)
        begin_vstack!(ui; width = 200.0f0, gap = 0.0f0)
        begin_wrap!(ui; gap = 10.0f0, row_gap = 4.0f0)
        ui_rect!(ui, rgba(200, 50, 50); width = 90.0f0, height = 20.0f0)
        idx_hid = Strata.push_node!(ui.layout, Strata._make_node(Strata.NODE_RECT; min_w = 90.0f0, min_h = 20.0f0, fixed_w = 90.0f0, fixed_h = 20.0f0))
        ui.layout.nodes[idx_hid] = Strata._with_pad(ui.layout.nodes[idx_hid], Strata.NODE_PAD_HIDDEN)
        ui_rect!(ui, rgba(200, 50, 50); width = 90.0f0, height = 20.0f0)
        end_wrap!(ui)
        ui_rect!(ui, rgba(0, 200, 0); width = 50.0f0, height = 10.0f0)
        end_container!(ui)
        end_frame!(ui, dl)
        nodes = ui.layout.nodes
        wi_h = findfirst(k -> nodes[k].kind == Strata.NODE_WRAP, 1:Int(ui.layout.count))
        nw_h = nodes[wi_h]
        cr_h = _collect_wrap_children(nodes, nw_h)
        @test length(cr_h) == 2
        @test cr_h[1].y == cr_h[2].y
        @test cr_h[2].x == cr_h[1].x + 100.0f0
        @test nw_h.rect.h == 20.0f0
        @test nodes[nw_h.next_sibling].rect.y == nw_h.rect.y + nw_h.rect.h

        # Nested wrap inside wrap
        reset!(dl); reset_frame_input!(inp)
        begin_frame!(ui, vp, 0.016f0)
        begin_vstack!(ui; width = 220.0f0, gap = 0.0f0)
        begin_wrap!(ui; gap = 6.0f0, row_gap = 6.0f0, padding = Edges(4.0f0))
        ui_rect!(ui, rgba(200, 50, 50); width = 60.0f0, height = 20.0f0)
        begin_wrap!(ui; gap = 4.0f0, row_gap = 0.0f0)
        for _ in 1:4
            ui_rect!(ui, rgba(50, 50, 200); width = 100.0f0, height = 15.0f0)
        end
        end_wrap!(ui)
        end_wrap!(ui)
        ui_rect!(ui, rgba(0, 200, 0); width = 50.0f0, height = 10.0f0)
        end_container!(ui)
        end_frame!(ui, dl)
        nodes = ui.layout.nodes
        outer_wi = findfirst(k -> nodes[k].kind == Strata.NODE_WRAP, 1:Int(ui.layout.count))
        nw_outer = nodes[outer_wi]
        cr_outer = _collect_wrap_children(nodes, nw_outer)
        bot_outer = maximum(r -> r.y + r.h, cr_outer)
        @test abs((bot_outer + 4.0f0) - (nw_outer.rect.y + nw_outer.rect.h)) <= 1f-3
        @test abs(nodes[nw_outer.next_sibling].rect.y - (nw_outer.rect.y + nw_outer.rect.h)) <= 1f-3

        # Direct _measure_wrap with min_w > 0.0f0
        n_minw = Strata._make_node(Strata.NODE_WRAP; min_w = 120.0f0, padding = Edges(0.0f0, 10.0f0, 0.0f0, 10.0f0), gap = 0.0f0, aux = 4.0f0)
        c1_min = Strata._with_meas(Strata._make_node(Strata.NODE_RECT), 60.0f0, 20.0f0)
        c2_min = Strata._with_meas(Strata._make_node(Strata.NODE_RECT), 60.0f0, 20.0f0)
        c1_min = Strata._with_next_sibling(c1_min, Int32(2))
        n_minw = Strata._with_child_added(n_minw, Int32(1))
        mw_res = Strata._measure_wrap(n_minw, [c1_min, c2_min])
        @test mw_res[2] == 44.0f0

        # 6. Deterministic seeded fuzz test (500 cases)
        rng_state = UInt64(0x5959_2026_CAFE_BEEF)
        function _next_u32()
            rng_state = rng_state * UInt64(6364136223846793005) + UInt64(1442695040888963407)
            return UInt32(rng_state >> 32)
        end
        _rand_choice(xs) = xs[Int(_next_u32() % UInt32(length(xs))) + 1]

        fuzz_ws = Float32[0.0f0, 10.0f0, 20.5f0, 50.0f0, 100.0f0, 150.0f0, 200.0f0, 319.0f0, 320.0f0, 500.0f0, 800.0f0]
        fuzz_gaps = Float32[0.0f0, 0.2f0, 4.0f0, 6.0f0, 12.0f0]
        fuzz_rgaps = Float32[0.0f0, 0.0f0, 3.0f0, 8.0f0]
        fuzz_aligns = Align[ALIGN_STRETCH, ALIGN_START, ALIGN_CENTER, ALIGN_END]
        fuzz_cws = Float32[0.0f0, 0.4f0, 17.3f0, 33.333332f0, 50.0f0, 80.0f0, 120.0f0, 150.0f0]
        fuzz_chs = Float32[5.0f0, 12.0f0, 20.0f0, 31.5f0, 40.0f0]

        fuzz_mismatches = 0
        for _ in 1:500
            pw = _rand_choice(fuzz_ws)
            pad_mode = Int(_next_u32() % UInt32(4))
            pad = if pad_mode == 0
                Edges(0.0f0)
            elseif pad_mode == 1
                Edges(8.0f0)
            elseif pad_mode == 2
                Edges(3.0f0, 7.0f0, 5.0f0, 11.0f0)
            else
                Edges(4.0f0, 15.0f0, 6.0f0, 15.0f0) # padding >= narrow W
            end
            g = _rand_choice(fuzz_gaps)
            rg = _rand_choice(fuzz_rgaps)
            al = _rand_choice(fuzz_aligns)
            wrapw = (_next_u32() % UInt32(4) == 0) ? _rand_choice(fuzz_ws) : 0.0f0
            nc = Int(_next_u32() % UInt32(13))
            specs = Tuple{Float32, Float32}[(_rand_choice(fuzz_cws), _rand_choice(fuzz_chs)) for _ in 1:nc]
            wr, crects, bot, sib = _run_wrap_layout(pw, specs; gap = g, row_gap = rg, padding = pad, wrapw = wrapw, align = al)

            inner = Strata._inset_rect(wr, pad)
            cx = 0.0f0
            cy = 0.0f0
            row_h = 0.0f0
            row_has = false
            expected = Rect[]
            for (cw_m, ch_m) in specs
                if row_has && cx + cw_m > inner.w
                    cx = 0.0f0
                    cy += row_h + rg
                    row_h = 0.0f0
                    row_has = false
                end
                cw = min(cw_m, inner.w)
                push!(expected, Rect(inner.x + cx, inner.y + cy, cw, ch_m))
                cx += cw + g
                row_h = max(row_h, ch_m)
                row_has = true
            end

            ok = length(crects) == length(expected)
            if ok
                for i in eachindex(crects)
                    a, b = crects[i], expected[i]
                    if abs(a.x - b.x) > 1f-3 || abs(a.y - b.y) > 1f-3 || abs(a.w - b.w) > 1f-3 || abs(a.h - b.h) > 1f-3
                        ok = false
                        break
                    end
                    if a.y + a.h > wr.y + wr.h - pad.bottom + 1f-3
                        ok = false
                        break
                    end
                end
            end
            if ok && !isempty(crects)
                abs((bot + pad.bottom) - (wr.y + wr.h)) <= 1f-3 || (ok = false)
            end
            abs(sib.y - (wr.y + wr.h)) <= 1f-3 || (ok = false)
            ok || (fuzz_mismatches += 1)
        end
        @test fuzz_mismatches == 0

        # 7. Zero steady-state allocations on row_gap = 0.0f0 with padding and narrow width
        function _alloc_wrap_step!()
            reset!(dl); reset_frame_input!(inp)
            begin_frame!(ui, vp, 0.016f0)
            begin_vstack!(ui; width = 120.0f0, gap = 0.0f0)
            begin_wrap!(ui; gap = 6.0f0, row_gap = 0.0f0, padding = Edges(8.0f0))
            for _ in 1:6
                ui_rect!(ui, rgba(200, 50, 50); width = 80.0f0, height = 20.0f0)
            end
            end_wrap!(ui)
            ui_rect!(ui, rgba(0, 200, 0); width = 50.0f0, height = 10.0f0)
            end_container!(ui)
            end_frame!(ui, dl)
            return nothing
        end
        _alloc_wrap_step!()
        @test (@allocated _alloc_wrap_step!()) == 0
    end

    @testset "Issue #61: Spinner Time Precision & Non-Finite dt Guards" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(256)
        vp = Rect(0.0f0, 0.0f0, 200.0f0, 200.0f0)

        function _run_spinner_frame!(dl::DrawList, u::UIContext, dt::Float32)
            reset!(dl)
            begin_frame!(u, vp, dt)
            ui_spinner!(u; size = 22.0f0)
            end_frame!(u, dl)
            return nothing
        end

        function _spinner_lines(dl::DrawList)
            cmds = DrawCommand[]
            for i in 1:Int(dl.count)
                c = dl.commands[i]
                c.kind == Strata.CMD_STROKE_LINE && push!(cmds, c)
            end
            return cmds
        end

        function _spinner_angle(cmd::DrawCommand, cx::Float32, cy::Float32)::Float64
            return atan(Float64(cmd.p3 - cy), Float64(cmd.p2 - cx))
        end

        # 1. Precision & smooth rotation after 0.76d (2^16), 3d (2^18), 6d (2^19), and ~1 yr (2^25)
        @test ui.time_s isa Float64
        for base_t in (Float64(2^16), Float64(2^18), Float64(2^19), Float64(2^25))
            ui.time_s = base_t
            _run_spinner_frame!(list, ui, 0.0f0)
            cmds0 = _spinner_lines(list)
            @test length(cmds0) == 12
            # Spinner is centered at (13, 13) inside (0,0,26,26)
            cx = (cmds0[1].p0 + cmds0[7].p0) * 0.5f0
            cy = (cmds0[1].p1 + cmds0[7].p1) * 0.5f0
            ang0 = _spinner_angle(cmds0[1], cx, cy)
            expected_ang0 = mod(6.0 * base_t, 2.0 * pi)
            @test abs(atan(sin(ang0 - expected_ang0), cos(ang0 - expected_ang0))) < 1e-3

            prev_p2 = cmds0[1].p2
            prev_p3 = cmds0[1].p3
            moved_all = true
            for _ in 1:10
                _run_spinner_frame!(list, ui, 0.016f0)
                cmds_k = _spinner_lines(list)
                @test length(cmds_k) == 12
                moved_all &= (cmds_k[1].p2 != prev_p2 || cmds_k[1].p3 != prev_p3)
                prev_p2 = cmds_k[1].p2
                prev_p3 = cmds_k[1].p3
            end
            @test moved_all
            @test isapprox(Float64(ui.time_s) - base_t, 10 * Float64(0.016f0); atol = 1e-4)

            cmds_end = _spinner_lines(list)
            ang1 = _spinner_angle(cmds_end[1], cx, cy)
            d_ang = mod(ang1 - ang0, 2.0 * pi)
            expected_dang = mod(6.0 * 10 * Float64(0.016f0), 2.0 * pi)
            @test isapprox(d_ang, expected_dang; atol = 1e-3)
        end

        # 1b. W13: Absolute-phase known-answer test at large uptime (BigFloat reference)
        for abs_t in (Float64(2^16), Float64(2^19), Float64(2^24), 3.15576e7)
            ui.time_s = abs_t
            _run_spinner_frame!(list, ui, 0.0f0)
            cmds_abs = _spinner_lines(list)
            @test length(cmds_abs) == 12
            cx = (cmds_abs[1].p0 + cmds_abs[7].p0) * 0.5f0
            cy = (cmds_abs[1].p1 + cmds_abs[7].p1) * 0.5f0
            ang_obs = _spinner_angle(cmds_abs[1], cx, cy)
            ang_exp = Float64(mod(BigFloat(6) * BigFloat(abs_t), 2 * BigFloat(pi)))
            @test abs(atan(sin(ang_obs - ang_exp), cos(ang_obs - ang_exp))) < 1e-3
        end

        # 1c. W6b: Small positive dt (1000 frames at dt = 1f-4 advances ~0.1 s)
        ui.time_s = 0.0
        for _ in 1:1000
            _run_spinner_frame!(list, ui, 1.0f-4)
        end
        @test isapprox(ui.time_s, 0.1; atol = 1e-4)

        # 1d. Smallest positive Float32 dt advances time_s by exactly that amount
        ui.time_s = 0.0
        _run_spinner_frame!(list, ui, nextfloat(0.0f0))
        @test ui.time_s == Float64(nextfloat(0.0f0))

        # 1e. A zero-dt frame leaves non-finite time_s unchanged
        ui.time_s = NaN
        _run_spinner_frame!(list, ui, 0.0f0)
        @test isnan(ui.time_s)

        # 2. NaN32, +Inf32, -Inf32, and negative dt in begin_frame!
        ui.time_s = 1.0
        _run_spinner_frame!(list, ui, NaN32)
        @test isfinite(ui.time_s) && ui.time_s == 1.0
        cmds_nan = _spinner_lines(list)
        @test length(cmds_nan) == 12
        @test all(c -> isfinite(c.p0) && isfinite(c.p1) && isfinite(c.p2) && isfinite(c.p3), cmds_nan)

        # NaN is NOT sticky on subsequent valid frame
        _run_spinner_frame!(list, ui, 0.016f0)
        @test isfinite(ui.time_s) && isapprox(ui.time_s, 1.0 + Float64(0.016f0); atol = 1e-6)

        for bad_dt in (Inf32, -Inf32, -0.5f0)
            prev_t = ui.time_s
            _run_spinner_frame!(list, ui, bad_dt)
            @test isfinite(ui.time_s) && ui.time_s == prev_t
            cmds_bad = _spinner_lines(list)
            @test length(cmds_bad) == 12
            @test all(c -> isfinite(c.p0) && isfinite(c.p1) && isfinite(c.p2) && isfinite(c.p3), cmds_bad)
        end

        # 3. Direct corruption of ui.time_s to NaN / Inf recovers cleanly
        ui.time_s = NaN
        begin_frame!(ui, vp, 0.016f0)
        @test isfinite(ui.time_s) && isapprox(ui.time_s, Float64(0.016f0); atol = 1e-6)
        end_frame!(ui, list)

        for corrupt_t in (NaN, Inf, -Inf)
            reset!(list)
            begin_frame!(ui, vp, 0.0f0)
            ui.time_s = corrupt_t
            ui_spinner!(ui; size = 22.0f0)
            end_frame!(ui, list)
            sp_idx = findfirst(k -> ui.layout.nodes[k].kind == Strata.NODE_SPINNER, 1:Int(ui.layout.count))
            @test sp_idx !== nothing
            @test isfinite(ui.layout.nodes[sp_idx].value) && ui.layout.nodes[sp_idx].value == 0.0f0
            cmds_cor = _spinner_lines(list)
            @test length(cmds_cor) == 12
            @test all(c -> isfinite(c.p0) && isfinite(c.p1) && isfinite(c.p2) && isfinite(c.p3), cmds_cor)
        end

        # 4. Direct _emit_spinner! guard on NaN32, Inf32, -Inf32, and huge Float32 (1.0f38)
        for bad_val in (NaN32, Inf32, -Inf32, 1.0f38)
            reset!(list)
            nd = Strata.LayoutNode(
                Strata.NODE_SPINNER, Strata.ALIGN_STRETCH, 0x00, 0x00, 0x00, Strata.WIDGET_ID_NONE,
                Int32(0), Int32(0), Int32(0), Int32(0), Int32(0),
                26.0f0, 26.0f0, 26.0f0, 26.0f0, 0.0f0, 0.0f0, Strata.Edges(0.0f0),
                Int32(0), Int32(0), 22.0f0, 0.0f0, bad_val, 0.0f0,
                rgba(80, 160, 255), Strata.ColorRGBA(0x00000000), Strata.ColorRGBA(0xffffffff),
                26.0f0, 26.0f0, Rect(0.0f0, 0.0f0, 26.0f0, 26.0f0)
            )
            Strata._emit_spinner!(list, nd)
            cmds_em = _spinner_lines(list)
            @test length(cmds_em) == 12
            @test all(c -> isfinite(c.p0) && isfinite(c.p1) && isfinite(c.p2) && isfinite(c.p3), cmds_em)
        end

        # 5. Steady-state 0 B/frame allocation & zero dynamic dispatch
        ui.time_s = 0.0
        _run_spinner_frame!(list, ui, 0.016f0)
        @test (@allocated _run_spinner_frame!(list, ui, 0.016f0)) == 0

        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(begin_frame!, (UIContext, Rect, Float32))
            assert_zero_dynamic_dispatch(ui_spinner!, (UIContext,))
            assert_zero_dynamic_dispatch(Strata._emit_spinner!, (DrawList, Strata.LayoutNode))
        end
    end
    @testset "Issue #57: ui_input_dialog! and ui_confirm_dialog! re-open focus after Cancel/OK click" begin
        atlas = empty_sdf_atlas()
        vp = Rect(0.0f0, 0.0f0, 600.0f0, 400.0f0)

        # 1. Cancel click -> closed frame -> re-open with Return -> type -> Return confirms
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(1024)
        did = widget_id("dlg_57_cancel")
        tb = TextBuffer("orig")
        in_sid = Strata._scoped_id(ui, widget_id("dlg_in", did))
        cancel_sid = Strata._scoped_id(ui, widget_id("dlg_icancel", did))
        ok_sid = Strata._scoped_id(ui, widget_id("dlg_iok", did))

        function _step_in!(is_open::Bool; mx::Float32 = 0.0f0, my::Float32 = 0.0f0,
                           click::Bool = false, key::Int32 = Int32(0), txt::String = "")
            reset!(list); reset_frame_input!(inp)
            inp.mouse_x = mx; inp.mouse_y = my; inp.mouse_clicked = click; inp.last_key = key
            !isempty(txt) && input_push_text!(inp, txt)
            begin_frame!(ui, vp, 0.016f0)
            r = ui_input_dialog!(ui, did, is_open, "Rename", "New name:", tb)
            end_frame!(ui, list)
            return r
        end

        @test _step_in!(true) == Int32(0)
        @test _step_in!(true) == Int32(0)
        @test ui.focus.focused_id == in_sid
        cr = widget_rect(ui, cancel_sid)
        @test cr.w > 0.0f0
        @test _step_in!(true; mx = cr.x + cr.w * 0.5f0, my = cr.y + cr.h * 0.5f0, click = true) == Int32(-1)
        @test ui.focus.focused_id != cancel_sid

        # Closed frame then re-open with Return
        @test _step_in!(false) == Int32(0)
        @test _step_in!(true; key = KEY_RETURN) == Int32(0)
        @test ui.focus.requested_focus == in_sid
        @test ui.focus.focused_id != cancel_sid
        @test _step_in!(true; txt = "_new") == Int32(0)
        @test ui.focus.focused_id == in_sid
        @test text_buffer_string(tb) == "orig_new"
        @test _step_in!(true; key = KEY_RETURN) == Int32(1)

        # Cancel click -> immediate re-open WITHOUT an intervening is_open=false frame
        @test _step_in!(true) == Int32(0)
        @test _step_in!(true) == Int32(0)
        @test _step_in!(true; mx = cr.x + cr.w * 0.5f0, my = cr.y + cr.h * 0.5f0, click = true) == Int32(-1)
        @test _step_in!(true; key = KEY_RETURN) == Int32(0)
        @test ui.focus.requested_focus == in_sid
        @test _step_in!(true; txt = "!") == Int32(0)
        @test ui.focus.focused_id == in_sid
        @test text_buffer_string(tb) == "orig_new!"
        @test _step_in!(true; key = KEY_RETURN) == Int32(1)

        # 2. OK click -> re-open with Return -> type -> Return confirms
        @test _step_in!(true) == Int32(0)
        @test _step_in!(true) == Int32(0)
        okr = widget_rect(ui, ok_sid)
        @test okr.w > 0.0f0
        @test _step_in!(true; mx = okr.x + okr.w * 0.5f0, my = okr.y + okr.h * 0.5f0, click = true) == Int32(1)
        @test ui.focus.focused_id != ok_sid
        @test _step_in!(false) == Int32(0)
        @test _step_in!(true; key = KEY_RETURN) == Int32(0)
        @test ui.focus.requested_focus == in_sid
        @test _step_in!(true; txt = "2") == Int32(0)
        @test ui.focus.focused_id == in_sid
        @test text_buffer_string(tb) == "orig_new!2"
        @test _step_in!(true; key = KEY_RETURN) == Int32(1)

        # 3. Gated caller (if dlg_open ... end) closing externally while Cancel has focus -> re-open
        inp_g = InputState()
        ui_g = UIContext(atlas, inp_g)
        list_g = DrawList(1024)
        did_g = widget_id("dlg_57_gated")
        tb_g = TextBuffer("abc")
        in_g = Strata._scoped_id(ui_g, widget_id("dlg_in", did_g))
        cancel_g = Strata._scoped_id(ui_g, widget_id("dlg_icancel", did_g))
        function _step_gated!(call_dlg::Bool; key::Int32 = Int32(0), txt::String = "")
            reset!(list_g); reset_frame_input!(inp_g)
            inp_g.last_key = key
            !isempty(txt) && input_push_text!(inp_g, txt)
            begin_frame!(ui_g, vp, 0.016f0)
            r = call_dlg ? ui_input_dialog!(ui_g, did_g, true, "Rename", "Name:", tb_g) : Int32(0)
            end_frame!(ui_g, list_g)
            return r
        end
        @test _step_gated!(true) == Int32(0)
        @test _step_gated!(true) == Int32(0)
        ui_g.focus.focused_id = cancel_g
        @test _step_gated!(false) == Int32(0)
        @test _step_gated!(false) == Int32(0)
        @test _step_gated!(true) == Int32(0)
        @test ui_g.focus.requested_focus == in_g
        @test ui_g.focus.focused_id != cancel_g
        @test _step_gated!(true; txt = "X") == Int32(0)
        @test ui_g.focus.focused_id == in_g
        @test text_buffer_string(tb_g) == "abcX"
        @test _step_gated!(true; key = KEY_RETURN) == Int32(1)

        # 4. Same-frame click-through at Cancel's previous rect on re-open must not cancel
        @test _step_in!(false) == Int32(0)
        @test _step_in!(true) == Int32(0)
        @test _step_in!(true) == Int32(0)
        cr4 = widget_rect(ui, cancel_sid)
        @test _step_in!(true; mx = cr4.x + cr4.w * 0.5f0, my = cr4.y + cr4.h * 0.5f0, click = true) == Int32(-1)
        @test _step_in!(false) == Int32(0)
        @test _step_in!(true; mx = cr4.x + cr4.w * 0.5f0, my = cr4.y + cr4.h * 0.5f0, click = true) == Int32(0)
        @test ui.focus.requested_focus == in_sid
        @test _step_in!(true) == Int32(0)
        @test ui.focus.focused_id == in_sid
        @test _step_in!(true; key = KEY_RETURN) == Int32(1)

        # 5. ui_confirm_dialog!(danger = true) after clicking OK -> re-open with Return focuses Cancel
        inp_c = InputState()
        ui_c = UIContext(atlas, inp_c)
        list_c = DrawList(1024)
        cid_c = widget_id("dlg_57_confirm")
        cancel_c = Strata._scoped_id(ui_c, widget_id("dlg_cancel", cid_c))
        ok_c = Strata._scoped_id(ui_c, widget_id("dlg_ok", cid_c))
        function _step_conf!(is_open::Bool; mx::Float32 = 0.0f0, my::Float32 = 0.0f0,
                             click::Bool = false, key::Int32 = Int32(0))
            reset!(list_c); reset_frame_input!(inp_c)
            inp_c.mouse_x = mx; inp_c.mouse_y = my; inp_c.mouse_clicked = click; inp_c.last_key = key
            begin_frame!(ui_c, vp, 0.016f0)
            r = ui_confirm_dialog!(ui_c, cid_c, is_open, "Delete?", "Sure?"; danger = true)
            end_frame!(ui_c, list_c)
            return r
        end
        @test _step_conf!(true) == Int32(0)
        @test _step_conf!(true) == Int32(0)
        okr_c = widget_rect(ui_c, ok_c)
        @test _step_conf!(true; mx = okr_c.x + okr_c.w * 0.5f0, my = okr_c.y + okr_c.h * 0.5f0, click = true) == Int32(1)
        @test ui_c.focus.focused_id != ok_c
        @test _step_conf!(false) == Int32(0)
        @test _step_conf!(true; key = KEY_RETURN) == Int32(0)
        @test ui_c.focus.requested_focus == cancel_c
        @test _step_conf!(true) == Int32(0)
        @test ui_c.focus.focused_id == cancel_c
        @test _step_conf!(true; key = KEY_RETURN) == Int32(-1)

        # 6. Zero steady-state allocations & static dispatch
        _step_in!(false)
        @test (@allocated _step_in!(false)) == 0
        _step_in!(true); _step_in!(true)
        @test (@allocated _step_in!(true)) == 0

        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(ui_input_dialog!, (UIContext, WidgetID, Bool, String, String, TextBuffer))
            assert_zero_dynamic_dispatch(ui_confirm_dialog!, (UIContext, WidgetID, Bool, String, String))
            assert_zero_dynamic_dispatch(Strata._dialog_track_open!, (UIContext, WidgetID, Bool))
            assert_zero_dynamic_dispatch(Strata._dialog_clear_widget!, (UIContext, WidgetID))
        end
    end

    @testset "PR129 reviewer killing tests" begin
        atlas = empty_sdf_atlas(); vp = Rect(0f0, 0f0, 600f0, 400f0)
        NONE = Strata.WIDGET_ID_NONE
        # ---- K_track: _dialog_track_open! frame-gap boundaries (diff 0,1,2) and UInt32 wrap ----
        @testset "K_track" begin
            inp = InputState(); ui = UIContext(atlas, inp); list = DrawList(256)
            sid = widget_id("k_track")
            fr!(f) = (reset!(list); reset_frame_input!(inp); begin_frame!(ui, vp, 0.016f0); r = f(); end_frame!(ui, list); r)
            @test fr!(() -> Strata._dialog_track_open!(ui, sid, true))            # first
            @test fr!(() -> !Strata._dialog_track_open!(ui, sid, true))           # diff 1
            @test fr!(() -> (Strata._dialog_track_open!(ui, sid, true); !Strata._dialog_track_open!(ui, sid, true)))  # diff 0 (same frame)
            fr!(() -> nothing)                                                    # one skipped frame
            @test fr!(() -> Strata._dialog_track_open!(ui, sid, true))            # diff 2 -> first again
            @test fr!(() -> !Strata._dialog_track_open!(ui, sid, true))
            # wrap: drive frame_index across typemax(UInt32)
            ui.frame_index = typemax(UInt32) - UInt32(2)
            @test fr!(() -> Strata._dialog_track_open!(ui, sid, true))            # big gap -> first
            @test fr!(() -> !Strata._dialog_track_open!(ui, sid, true))           # frame = typemax
            @test fr!(() -> !Strata._dialog_track_open!(ui, sid, true))           # frame wraps to 0
            @test fr!(() -> !Strata._dialog_track_open!(ui, sid, true))
            # gap of 3 frames straddling the wrap must still count as a re-open
            ui.frame_index = typemax(UInt32) - UInt32(2)
            fr!(() -> Strata._dialog_track_open!(ui, sid, true))                 # seen at typemax-1
            fr!(() -> nothing); fr!(() -> nothing)                               # typemax, 0 skipped
            @test fr!(() -> Strata._dialog_track_open!(ui, sid, true))            # frame 1: diff 3 -> first
        end
        # ---- K_closed / K_first / K_res for both dialogs ----
        for kind in (:input, :confirm)
            @testset "K_$kind" begin
                inp = InputState(); ui = UIContext(atlas, inp); list = DrawList(1024)
                did = widget_id("k_$kind"); tb = TextBuffer("a")
                names = kind === :input ? ("dlg_in", "dlg_icancel", "dlg_iok") : ("dlg_cancel", "dlg_ok")
                sids = [Strata._scoped_id(ui, widget_id(n, did)) for n in names]
                st!(open::Bool; call::Bool = true, mx = 0f0, my = 0f0, click = false, key = Int32(0)) = begin
                    reset!(list); reset_frame_input!(inp)
                    inp.mouse_x = mx; inp.mouse_y = my; inp.mouse_clicked = click; inp.last_key = key
                    begin_frame!(ui, vp, 0.016f0)
                    r = !call ? Int32(0) : kind === :input ? ui_input_dialog!(ui, did, open, "T", "P", tb) :
                        ui_confirm_dialog!(ui, did, open, "T", "M")
                    end_frame!(ui, list); r
                end
                # never-opened dialog: closed frames must not insert store entries (W5)
                n0 = ui.store.count
                st!(false); st!(false)
                @test ui.store.count == n0
                @test all(s -> Strata.state_find_slot(ui.store, s) == Int32(0), sids)
                for s in sids
                    # closed branch: stale focus/request/rect on child s cleared on an is_open=false frame
                    st!(true); st!(true)
                    @test widget_rect(ui, s).w > 0f0
                    ui.focus.focused_id = s; ui.focus.requested_focus = s
                    @test st!(false) == Int32(0)
                    @test ui.focus.focused_id == NONE
                    @test ui.focus.requested_focus == NONE
                    @test widget_rect(ui, s).w == 0f0
                    # first-frame branch (gated caller): stale focus on s cleared on re-open
                    st!(true); st!(true)
                    ui.focus.focused_id = s
                    st!(true; call = false); st!(true; call = false)
                    @test st!(true) == Int32(0)
                    @test ui.focus.focused_id != s
                    st!(false)
                end
                # res branch: Cancel click clears focus on Cancel; Return-confirm clears focus on field (input)
                st!(true); st!(true)
                cr = widget_rect(ui, sids[end-1])
                @test st!(true; mx = cr.x + cr.w / 2, my = cr.y + cr.h / 2, click = true) == Int32(-1)
                @test ui.focus.focused_id != sids[end-1]
                if kind === :input
                    st!(true); st!(true)
                    @test ui.focus.focused_id == sids[1]
                    @test st!(true; key = KEY_RETURN) == Int32(1)
                    @test ui.focus.focused_id != sids[1]
                end
                # res branch clears the OPEN flag: OK click then immediate re-open (no closed frame) is a first frame
                st!(false); st!(true); st!(true)
                okr = widget_rect(ui, sids[end])
                @test st!(true; mx = okr.x + okr.w / 2, my = okr.y + okr.h / 2, click = true) == Int32(1)
                @test st!(true; key = KEY_RETURN) == Int32(0)   # first frame swallows Return
                # both buttons activated in one frame (Cancel focused + Return, mouse click on OK): OK wins (master order)
                st!(true); st!(true)
                ui.focus.focused_id = sids[end-1]
                okr = widget_rect(ui, sids[end])
                @test st!(true; mx = okr.x + okr.w / 2, my = okr.y + okr.h / 2, click = true, key = KEY_RETURN) == Int32(1)
                # Escape on the re-open frame: the field focus requested this frame (input) is released on close
                st!(false)
                @test st!(true; key = KEY_ESCAPE) == Int32(-1)
                @test ui.focus.requested_focus == NONE
                st!(false)
            end
        end
    end
end
