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
