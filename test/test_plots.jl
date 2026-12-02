@testset "M2-S3: Pure Core 2D Plot Engine" begin
    @test isbits(PlotDomain(0.0, 10.0, 0.0, 1.0))
    @test isbits(PlotKind(0x01))

    # Nice tick helpers
    ticks = Float64[]
    fill_nice_linear_ticks!(ticks, 0.0, 10.0, 5)
    @test length(ticks) >= 3
    @test first(ticks) >= 0.0 && last(ticks) <= 10.0

    fill_nice_log_ticks!(ticks, 1e-12, 1e-6, 5)
    @test length(ticks) >= 3
    @test ticks[1] == -12.0 && ticks[end] == -6.0

    # Sci & log10 SDF renderers (fallback and loaded atlas)
    list = DrawList(512)
    fallback_atlas = empty_sdf_atlas()
    reset!(list)
    draw_sdf_sci!(list, fallback_atlas, 10.0f0, 10.0f0, 1.23e-9, 12.0f0, rgba(255, 255, 255))
    @test list.count > 1
    reset!(list)
    draw_sdf_sci!(list, fallback_atlas, 10.0f0, 10.0f0, 2.5e120, 12.0f0, rgba(255, 255, 255))
    @test list.count > 1

    atlas = fallback_atlas
    sys_font = default_system_font_path()
    if sys_font !== nothing
        atlas = load_sdf_font(sys_font)
    end
    function run_sci_pass(l, a)
        reset!(l)
        draw_sdf_sci!(l, a, 10.0f0, 10.0f0, 1.23e-9, 12.0f0, rgba(255, 255, 255))
        draw_sdf_sci!(l, a, 10.0f0, 30.0f0, -4.56e12, 12.0f0, rgba(255, 255, 255))
        draw_sdf_log10_tick!(l, a, 10.0f0, 50.0f0, Int32(-9), 12.0f0, rgba(200, 200, 200))
    end
    run_sci_pass(list, atlas)
    @test (@allocated run_sci_pass(list, atlas)) == 0

    # Bounds & coordinate mapping
    xs = Float64[0.0, 1.0, 2.0, 3.0, 4.0]
    ys = Float64[1e-12, 1e-10, 5e-9, 2e-11, 1e-12]
    sv = [PlotSeriesView(xs, ys, rgba(90, 200, 250); fillto = 1e-14)]
    cfg_log = PlotConfig(; title = "RGA", x_label = "Mass", y_label = "Torr",
                         kind = PLOT_BAR, log_y = true)
    dom_log = compute_plot_bounds(sv, cfg_log)
    @test dom_log.y_min > 0.0 && dom_log.y_max > dom_log.y_min

    cfg_lin = PlotConfig(; title = "Lin", kind = PLOT_LINE, log_y = false)
    dom_lin = compute_plot_bounds(sv, cfg_lin)
    @test dom_lin.x_min < 0.0 && dom_lin.x_max > 4.0
    @test Strata.plot_px_to_data_y(50.0f0, dom_log, 100.0f0, true) > 0.0
    @test isfinite(Strata.plot_px_to_data_y(50.0f0, dom_lin, 100.0f0, false))

    # Plot widget layout, interaction & 0-alloc steady state
    input = InputState()
    ui = UIContext(atlas, input)
    ps = PlotState()
    pid = widget_id("test_plot")
    vp = Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0)

    function plot_frame(u, l, s, p, svv, cf, v)
        reset!(l)
        begin_frame!(u, v, 0.016f0)
        begin_vstack!(u; padding = Edges(10.0f0))
        ui_plot!(u, s, p, svv, cf; width = 600.0f0, height = 300.0f0)
        end_container!(u)
        end_frame!(u, l)
    end

    # Frame 1 establishes rect
    plot_frame(ui, list, pid, ps, sv, cfg_log, vp)
    pr_outer = widget_rect(ui, pid)
    @test pr_outer.w >= 600.0f0 && pr_outer.h == 300.0f0

    # Wheel zoom in
    reset_frame_input!(input)
    input.mouse_x = pr_outer.x + 200.0f0
    input.mouse_y = pr_outer.y + 150.0f0
    input.wheel_y = 1.0f0
    plot_frame(ui, list, pid, ps, sv, cfg_log, vp)
    @test ps.is_zoomed
    @test ps.zoom_domain.x_max - ps.zoom_domain.x_min < dom_log.x_max - dom_log.x_min

    # Right-drag pan
    z_before = ps.zoom_domain
    reset_frame_input!(input)
    input.mouse_x = pr_outer.x + 200.0f0
    input.mouse_y = pr_outer.y + 150.0f0
    input.mouse_right_clicked = true
    input.mouse_right_down = true
    plot_frame(ui, list, pid, ps, sv, cfg_log, vp)
    reset_frame_input!(input)
    input.mouse_x = pr_outer.x + 260.0f0
    input.mouse_y = pr_outer.y + 150.0f0
    input.mouse_right_down = true
    plot_frame(ui, list, pid, ps, sv, cfg_log, vp)
    @test ps.zoom_domain.x_min < z_before.x_min

    # Double-click resets zoom
    reset_frame_input!(input)
    input.mouse_x = pr_outer.x + 200.0f0
    input.mouse_y = pr_outer.y + 150.0f0
    input.mouse_double_clicked = true
    plot_frame(ui, list, pid, ps, sv, cfg_log, vp)
    @test !ps.is_zoomed

    # Box zoom drag & release + hover tooltip + line plot
    reset_frame_input!(input)
    input.mouse_x = pr_outer.x + 120.0f0
    input.mouse_y = pr_outer.y + 80.0f0
    input.mouse_clicked = true
    input.mouse_down = true
    plot_frame(ui, list, pid, ps, sv, cfg_lin, vp)
    reset_frame_input!(input)
    input.mouse_x = pr_outer.x + 260.0f0
    input.mouse_y = pr_outer.y + 180.0f0
    input.mouse_down = true
    plot_frame(ui, list, pid, ps, sv, cfg_lin, vp)
    @test ps.box_dragging
    reset!(list)
    input.mouse_x = pr_outer.x + 260.0f0
    input.mouse_y = pr_outer.y + 180.0f0
    input.mouse_down = false
    plot_frame(ui, list, pid, ps, sv, cfg_lin, vp)
    @test ps.is_zoomed

    # Shift+Drag pan
    z_shift = ps.zoom_domain
    reset_frame_input!(input)
    input.mouse_x = pr_outer.x + 200.0f0
    input.mouse_y = pr_outer.y + 150.0f0
    input.key_mod = MOD_SHIFT
    input.mouse_clicked = true
    input.mouse_down = true
    plot_frame(ui, list, pid, ps, sv, cfg_lin, vp)
    reset_frame_input!(input)
    input.mouse_x = pr_outer.x + 240.0f0
    input.mouse_y = pr_outer.y + 150.0f0
    input.key_mod = MOD_SHIFT
    input.mouse_down = true
    plot_frame(ui, list, pid, ps, sv, cfg_lin, vp)
    @test ps.zoom_domain.x_min < z_shift.x_min
    reset_frame_input!(input)
    input.mouse_down = false
    plot_frame(ui, list, pid, ps, sv, cfg_lin, vp)
    reset_plot_zoom!(ps)

    # Scatter mode + steady-state 0 allocs
    cfg_scat = PlotConfig(; title = "Scatter", kind = PLOT_SCATTER, log_y = false)
    reset_frame_input!(input)
    plot_frame(ui, list, pid, ps, sv, cfg_scat, vp)
    plot_frame(ui, list, pid, ps, sv, cfg_scat, vp)
    @test (@allocated plot_frame(ui, list, pid, ps, sv, cfg_scat, vp)) == 0

    # Bar mode axis anchoring (log & linear) + per-bar colors + 0 allocs
    bcols = ColorRGBA[rgba(56, 145, 245), rgba(235, 82, 72), rgba(52, 195, 115), rgba(115, 140, 179), rgba(250, 204, 21)]
    sv_bar = [PlotSeriesView(xs, ys, rgba(90, 200, 250); fillto = 1e-14, colors = bcols)]
    for is_log in (true, false)
        cfg_bar = PlotConfig(; title = "Bar", kind = PLOT_BAR, log_y = is_log)
        sv_b = is_log ? sv_bar : [PlotSeriesView(xs, ys, rgba(90, 200, 250); fillto = 0.0, colors = bcols)]
        plot_frame(ui, list, pid, ps, sv_b, cfg_bar, vp)
        plot_frame(ui, list, pid, ps, sv_b, cfg_bar, vp)
        @test (@allocated plot_frame(ui, list, pid, ps, sv_b, cfg_bar, vp)) == 0
        pr_bar = Strata._plot_area_rect(widget_rect(ui, pid), cfg_bar)
        pr_bottom = pr_bar.y + pr_bar.h
        bar_cmds = [list.commands[i] for i in 1:Int(list.count)
                    if list.commands[i].kind == Strata.CMD_FILL_RECT &&
                       (list.commands[i].color in bcols)]
        @test length(bar_cmds) == 5
        @test all(c -> abs((c.p1 + c.p3) - pr_bottom) < 0.01f0, bar_cmds)
    end

    # Zero dynamic dispatch audit
    assert_zero_dynamic_dispatch(
        update_plot_interaction!,
        (PlotState, Rect, PlotDomain, Vector{PlotSeriesView}, PlotConfig, InputState, Bool)
    )
    assert_zero_dynamic_dispatch(
        Strata._emit_plot!,
        (DrawList, LayoutBuffer, SDFFontAtlas, Theme, Rect, PlotRenderReq)
    )
    assert_zero_dynamic_dispatch(
        Strata._emit_plot_bars!,
        (DrawList, Rect, PlotDomain, PlotSeriesView, Int, Bool, Theme, Int, Int)
    )
end
