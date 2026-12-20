using Test
using Strata

include(joinpath(@__DIR__, "..", "examples", "showcase", "showcase_app.jl"))

@testset "Complete Platform Showcase (M1–M13)" begin
    atlas = empty_sdf_atlas()
    inp = InputState()
    ui = UIContext(atlas, inp)
    list = DrawList(16384)
    app = ShowcaseAppState()
    metrics = AppMetrics()

    # Step simulation advances live state
    s0 = app.sim_steps
    step_showcase!(app, inp, 0.016f0, 1280.0f0, 800.0f0)
    @test app.sim_steps == s0 + Int64(1)
    @test app.sim_time > 0.0f0

    # Render every tab and verify 0 B/frame steady-state allocation
    function _step_tab!(l, a, u, m, ti)
        a.active_tab = Int32(ti)
        step_showcase!(a, u.input, 0.016f0, 1280.0f0, 800.0f0)
        build_showcase_frame!(l, a, u, 1280.0f0, 800.0f0, m)
        return Int(l.count)
    end

    for ti in 1:7
        for _ in 1:4
            _step_tab!(list, app, ui, metrics, ti)
        end
    end
    for ti in 1:7
        for _ in 1:2
            _step_tab!(list, app, ui, metrics, ti)
        end
        cnt = _step_tab!(list, app, ui, metrics, ti)
        @test cnt > 10
        allocs = @allocated _step_tab!(list, app, ui, metrics, ti)
        @test allocs == 0
    end

    # Tab 1 D&D drop targets and drag sources have live non-zero rects (D-03)
    _step_tab!(list, app, ui, metrics, 1)
    @test widget_rect(ui, widget_id("sc_drop_a")).w > 0.0f0
    @test widget_rect(ui, widget_id("sc_drop_b")).w > 0.0f0
    @test widget_rect(ui, widget_id("sc_dnd_a", widget_id(Int32(1)))).w > 0.0f0

    # Multi-theme (dark/light/compact/high_contrast) & 1.25x UI scale modal/popover zero-clipping
    real_atlas = Strata._load_app_atlas()
    ui_real = UIContext(real_atlas, InputState())
    list_real = DrawList(16384)
    app_ov = ShowcaseAppState()
    app_ov.active_tab = Int32(1)
    for ti in Int32(1):Int32(4), sc in (1.0f0, 1.25f0)
        app_ov.theme_idx = ti
        app_ov.ui_scale = sc
        for field in (:show_about, :show_confirm, :show_input_dlg, :pop_open)
            app_ov.show_about = (field === :show_about)
            app_ov.show_confirm = (field === :show_confirm)
            app_ov.show_input_dlg = (field === :show_input_dlg)
            app_ov.pop_open = (field === :pop_open)
            for _ in 1:2
                build_showcase_frame!(list_real, app_ov, ui_real, 1280.0f0, 800.0f0, metrics)
            end
            nodes = ui_real.layout.nodes
            cnt = Int(ui_real.layout.count)
            ov_idx = findfirst(k -> nodes[k].kind == NODE_MODAL || nodes[k].kind == Strata.NODE_POPOVER, 1:cnt)
            @test ov_idx !== nothing
            ov_r = nodes[ov_idx].rect
            for k in 1:cnt
                if nodes[k].parent == Int32(ov_idx)
                    cr = nodes[k].rect
                    @test cr.y + cr.h <= ov_r.y + ov_r.h + 0.5f0
                end
            end
        end
    end

    # PNG round-trip texture populated cleanly
    @test app.png_tex.width == Int32(48) && app.png_tex.height == Int32(48)
    @test app.png_tex.pixels == app.sprite_tex.pixels
    @test length(app.all_icons) >= 64

    # Tab reorder dispatches content by tab identity, not positional slot
    app_rt = ShowcaseAppState()
    ui_rt = UIContext(empty_sdf_atlas(), InputState())
    list_rt = DrawList(16384)
    build_showcase_frame!(list_rt, app_rt, ui_rt, 1280.0f0, 800.0f0, metrics)
    tbar = widget_rect(ui_rt, widget_id("sc_tabs"))
    @test tbar.w > 0.0f0
    # Compute centers of tab 1 and tab 2 using the same font/padding metrics as ui_tab_bar!
    w1 = measure_text_width(ui_rt.atlas, app_rt.tab_labels[1], ui_rt.theme.font_sm) + 24.0f0
    w2 = measure_text_width(ui_rt.atlas, app_rt.tab_labels[2], ui_rt.theme.font_sm) + 24.0f0
    tab1_cx = tbar.x + 2.0f0 + w1 * 0.5f0
    tab2_cx = tbar.x + 2.0f0 + w1 + 2.0f0 + w2 * 0.5f0
    tab_cy = tbar.y + tbar.h * 0.5f0

    # Frame 1: click down on tab 1
    ui_rt.input.mouse_x = tab1_cx
    ui_rt.input.mouse_y = tab_cy
    ui_rt.input.mouse_down = true
    ui_rt.input.mouse_clicked = true
    build_showcase_frame!(list_rt, app_rt, ui_rt, 1280.0f0, 800.0f0, metrics)
    ui_rt.input.mouse_clicked = false

    # Frame 2: drag over tab 2 -> swap fires, labels + tab_order + active_tab follow identity
    ui_rt.input.mouse_x = tab2_cx
    build_showcase_frame!(list_rt, app_rt, ui_rt, 1280.0f0, 800.0f0, metrics)
    ui_rt.input.mouse_down = false
    @test app_rt.tab_labels[1] == "2 Plots & Field"
    @test app_rt.tab_labels[2] == "1 Controls & D&D"
    @test app_rt.tab_order[1] == Int32(2)
    @test app_rt.tab_order[2] == Int32(1)
    @test app_rt.active_tab == Int32(2)

    # Slot 2 ("1 Controls & D&D") must render Controls content
    build_showcase_frame!(list_rt, app_rt, ui_rt, 1280.0f0, 800.0f0, metrics)
    @test widget_rect(ui_rt, widget_id("sc_drop_a")).w > 0.0f0

    # Switching to slot 1 ("2 Plots & Field") must render Plots content
    app_rt.active_tab = Int32(1)
    build_showcase_frame!(list_rt, app_rt, ui_rt, 1280.0f0, 800.0f0, metrics)
    @test widget_rect(ui_rt, widget_id("sc_plot")).w > 0.0f0
    @test (@allocated build_showcase_frame!(list_rt, app_rt, ui_rt, 1280.0f0, 800.0f0, metrics)) == 0

    # Tab 7: Theme Playground presets, elevation levels, pop balance, chrome isolation & 0 B/frame
    app_pg = ShowcaseAppState()
    ui_pg = UIContext(empty_sdf_atlas(), InputState())
    list_pg = DrawList(16384)
    app_pg.active_tab = Int32(7)
    for pidx in Int32(1):Int32(5)
        _pg_sync_preset!(app_pg.playground, pidx)
        app_pg.playground.shadow_idx = Int32(clamp(Int(pidx), 1, 4))
        for _ in 1:3
            build_showcase_frame!(list_pg, app_pg, ui_pg, 1280.0f0, 800.0f0, metrics)
        end
        @test Int(ui_pg.style_depth) == 0
        @test ui_pg.theme == dark_theme()
        @test widget_rect(ui_pg, widget_id("sc_pg_elev_card")).w > 0.0f0
        @test widget_rect(ui_pg, widget_id("sc_pg_chip", widget_id(Int32(1)))).w > 0.0f0
        @test widget_rect(ui_pg, widget_id("sc_pg_bgrp_h")).w > 0.0f0
        @test widget_rect(ui_pg, widget_id("sc_pg_bgrp_v")).w > 0.0f0
        @test widget_rect(ui_pg, widget_id("sc_pg_card_elev")).w > 0.0f0
        @test widget_rect(ui_pg, widget_id("sc_pg_card_out")).w > 0.0f0
        @test widget_rect(ui_pg, widget_id("sc_pg_card_glass")).w > 0.0f0
        @test (@allocated build_showcase_frame!(list_pg, app_pg, ui_pg, 1280.0f0, 800.0f0, metrics)) == 0
    end

    # Headless menu smoke exercises open File + Recent submenu, Theme checkable menu, and close at 0 B/frame
    app_sm = ShowcaseAppState()
    app_sm.headless_menu_smoke = true
    ui_sm = UIContext(empty_sdf_atlas(), InputState())
    list_sm = DrawList(16384)
    metrics_sm = AppMetrics()
    _sc_dd_count(u) = count(i -> u.overlays.items[i].kind == OVERLAY_DROPDOWN, 1:Int(u.overlays.count))
    for _ in 1:3
        build_showcase_frame!(list_sm, app_sm, ui_sm, 1280.0f0, 800.0f0, metrics_sm)
    end
    @test _sc_dd_count(ui_sm) == 2
    @test (@allocated build_showcase_frame!(list_sm, app_sm, ui_sm, 1280.0f0, 800.0f0, metrics_sm)) == 0
    metrics_sm.frame_count = Int64(6)
    for _ in 1:3
        build_showcase_frame!(list_sm, app_sm, ui_sm, 1280.0f0, 800.0f0, metrics_sm)
    end
    @test _sc_dd_count(ui_sm) == 1
    @test (@allocated build_showcase_frame!(list_sm, app_sm, ui_sm, 1280.0f0, 800.0f0, metrics_sm)) == 0
    metrics_sm.frame_count = Int64(12)
    build_showcase_frame!(list_sm, app_sm, ui_sm, 1280.0f0, 800.0f0, metrics_sm)
    @test _sc_dd_count(ui_sm) == 0
end

module MeridianExample
using Strata
include(joinpath(@__DIR__, "..", "examples", "meridian", "dashboard.jl"))
end

@testset "Meridian production UI" begin
    app = MeridianExample.Meridian()
    atlas = load_sdf_font(default_system_font_path())
    ui = UIContext(atlas, InputState())
    metrics = AppMetrics()
    list = DrawList(16384)
    render!(list, app, ui, w, metrics) = MeridianExample.build_meridian!(list, app, ui, w, 900f0, metrics)
    for day in 1:7
        fleet = app.data[1, day]
        @test fleet.power ≈ sum(app.data[s, day].power for s in 2:4)
        @test fleet.values[1] == round(Int, sum(fleet.power) / 12)
        @test fleet.values[2] == round(Int, maximum(fleet.power))
        @test all(0 .<= fleet.power .<= 1200)
    end
    for w in (390f0, 480f0, 960f0, 1024f0, 1240f0, 1440f0, 2560f0)
        for d in (DENSITY_COMPACT, DENSITY_STANDARD, DENSITY_COMFORTABLE, DENSITY_TOUCH)
            app.density = d
            render!(list, app, ui, w, metrics)
            render!(list, app, ui, w, metrics)
            @test (@allocated render!(list, app, ui, w, metrics)) == 0
            for id in (widget_id("theme"), widget_id("power"), widget_id(7, widget_id("date")),
                       widget_id(4, widget_id("site")), widget_id(4, widget_id("metric")))
                r = widget_rect(ui, id)
                @test 0 <= r.x < r.x + r.w <= w
                @test r.h > 0
            end
            first = widget_rect(ui, widget_id(1, widget_id("date")))
            last = widget_rect(ui, widget_id(7, widget_id("date")))
            @test first.x + first.w < last.x && first.y == last.y
            chart = widget_rect(ui, widget_id("power"))
            site = widget_rect(ui, widget_id(1, widget_id("site")))
            @test w >= 980f0 ? site.x >= chart.x + chart.w : site.y >= chart.y + chart.h
        end
    end
    app.density = DENSITY_STANDARD
    function click!(id)
        render!(list, app, ui, 1440f0, metrics)
        r = widget_rect(ui, id)
        ui.input.mouse_x = r.x + r.w / 2
        ui.input.mouse_y = r.y + r.h / 2
        ui.input.mouse_clicked = true
        render!(list, app, ui, 1440f0, metrics)
        ui.input.mouse_clicked = false
        render!(list, app, ui, 1440f0, metrics)
    end
    click!(widget_id(2, widget_id("date")))
    @test app.day == 2
    click!(widget_id(3, widget_id("site")))
    @test app.site == 3
    click!(widget_id("forecast"))
    @test !app.forecast
    click!(widget_id("theme"))
    @test app.dark
    chart = widget_rect(ui, widget_id("power"))
    n = length(list)
    ui.input.mouse_x = chart.x + chart.w / 2
    ui.input.mouse_y = chart.y + chart.h / 2
    render!(list, app, ui, 1440f0, metrics)
    @test length(list) > n
    @test (@allocated render!(list, app, ui, 1440f0, metrics)) == 0
    render!(list, app, ui, 480f0, metrics)
    @test app.site == 3 && app.day == 2 && app.dark && !app.forecast
end

module InspectionExample
include(joinpath(@__DIR__, "..", "examples", "meridian_inspection.jl"))
end

@testset "Meridian solar site inspection" begin
    app = InspectionExample.Inspection()
    ui = UIContext(empty_sdf_atlas(), InputState())
    list = DrawList(4096)
    metrics = AppMetrics()
    frame!(list, app, ui, metrics) = InspectionExample.draw_inspection!(list, app, ui, 680f0, 680f0, metrics)
    function submit_inspection!()
        r = widget_rect(ui, widget_id("submit"))
        ui.input.mouse_x = r.x + r.w / 2
        ui.input.mouse_y = r.y + r.h / 2
        ui.input.mouse_clicked = true
        frame!(list, app, ui, metrics)
        reset_frame_input!(ui.input)
        frame!(list, app, ui, metrics)
    end
    frame!(list, app, ui, metrics)
    @test app.sites[app.site] == "Mesa East"
    @test !app.checked
    submit_inspection!()
    @test app.checked && is_focused(ui, widget_id("name"))
    @test (@allocated frame!(list, app, ui, metrics)) == 0
    ui.input.text_buf[1] = UInt8('A')
    ui.input.text_len = Int32(1)
    frame!(list, app, ui, metrics)
    reset_frame_input!(ui.input)
    @test app.name.len == 1
    submit_inspection!()
    @test is_focused(ui, widget_id("notes"))
    notes = widget_rect(ui, widget_id("notes"))
    @test 0f0 < notes.y < notes.y + notes.h <= 680f0
    code_buffer_set!(app.notes, "Below forecast at noon.")
    submit_inspection!()
    @test ui.layout.first_invalid == 0
    @test (@allocated frame!(list, app, ui, metrics)) == 0
end

module FabExample
using Strata
include(joinpath(@__DIR__, "..", "examples", "fab", "tables.jl"))
end

@testset "Fab operations inline actions" begin
    function fab_frame!(app, ui, list, metrics)
        FabExample.build_fab!(list, app, ui, 1240f0, 900f0, metrics)
    end
    function fab_click!(app, ui, list, metrics, r)
        ui.input.mouse_x = r.x + r.w/2
        ui.input.mouse_y = r.y + r.h/2
        ui.input.mouse_clicked = true
        fab_frame!(app, ui, list, metrics)
        reset_frame_input!(ui.input)
        fab_frame!(app, ui, list, metrics)
    end
    ui = UIContext(empty_sdf_atlas(), InputState())
    list, metrics = DrawList(16384), AppMetrics()
    app = FabExample.FabApp()
    for _ in 1:3
        fab_frame!(app, ui, list, metrics)
    end
    fab_click!(app, ui, list, metrics, table_cell_rect(app.lots, 2, 6))
    @test app.menu_row == 2 && !app.equipment_menu
    @test app.lots.state.selected_row == 0
    @test (@allocated fab_frame!(app, ui, list, metrics)) == 0
    button = widget_rect(ui, widget_id("select"))
    @test button.w > 0 && button.h > 0
    fab_click!(app, ui, list, metrics, button)
    @test app.menu_row == 0 && app.lots.state.selected_row == 2
    @test app.equipment.state.selected_row == 0
    fab_click!(app, ui, list, metrics, table_cell_rect(app.equipment, 1, 0))
    @test !app.equipment.rows[1].expanded
    @test table_cell_rect(app.equipment, 2, 0).h == 0
    @test (@allocated fab_frame!(app, ui, list, metrics)) == 0
end
