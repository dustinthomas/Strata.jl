using Test
using Strata

function _render_plots_v3_two!(list::DrawList, ui::UIContext,
                               ps1::PlotState, sv1::Vector{PlotSeriesView}, cfg1::PlotConfig,
                               ps2::PlotState, sv2::Vector{PlotSeriesView}, cfg2::PlotConfig,
                               lg::PlotLinkGroup)::Nothing
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
    begin_vstack!(ui; gap = 8.0f0, padding = Edges(8.0f0), weight = 1.0f0)
    ui_plot!(ui, widget_id("pv3_1"), ps1, sv1, cfg1; width = 760.0f0, height = 260.0f0, weight = 1.0f0, link = lg)
    ui_plot!(ui, widget_id("pv3_2"), ps2, sv2, cfg2; width = 760.0f0, height = 260.0f0, weight = 1.0f0, link = lg)
    end_container!(ui)
    end_frame!(ui, list)
    return nothing
end

function _render_plot_v3_single!(list::DrawList, ui::UIContext,
                                 ps::PlotState, sv::Vector{PlotSeriesView}, cfg::PlotConfig)::Nothing
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 400.0f0), 0.016f0)
    ui_plot!(ui, widget_id("pv3_big"), ps, sv, cfg; width = 780.0f0, height = 380.0f0)
    end_frame!(ui, list)
    return nothing
end

@testset "Plot v3 (StripBuffer, 100k Min-Max Decimation, Dual-Y, PlotLinkGroup & Cursors)" begin
    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(32768)

    @testset "StripBuffer circular history & 0 B copy/view" begin
        sb = StripBuffer(16)
        @test strip_length(sb) == 0
        for i in 1:25
            strip_push!(sb, Float64(i), Float64(i * 10))
        end
        @test strip_length(sb) == 16
        @test (@allocated strip_push!(sb, 26.0, 260.0)) == 0
        sb2 = StripBuffer(16)
        strip_copy_into!(sb2, sb)
        @test (@allocated strip_copy_into!(sb2, sb)) == 0
        @test strip_length(sb2) == 16
        v = strip_view(sb2, rgba(255, 180, 0); label = "Strip")
        dom = compute_plot_bounds([v], PlotConfig())
        @test dom.x_min < 11.5
        @test dom.x_max > 26.0
        @test dom.y_min < 115.0
        @test dom.y_max > 260.0
        strip_clear!(sb)
        @test strip_length(sb) == 0
    end

    @testset "100,000-point Min-Max Pixel-Bucket Decimation & Peak Preservation (0 B/frame)" begin
        sb = StripBuffer(100_000)
        for i in 1:100_000
            y = sin(i * 0.01) * 10.0
            i == 25_000 && (y = 500.0)
            i == 75_000 && (y = -250.0)
            strip_push!(sb, Float64(i), y)
        end
        sv = PlotSeriesView[strip_view(sb, rgba(56, 189, 248); label = "100k")]
        cfg = PlotConfig(title = "Decimation Proof", x_label = "Sample", y_label = "Val", decimate = true)
        ps = PlotState()
        _render_plot_v3_single!(list, ui, ps, sv, cfg)
        _render_plot_v3_single!(list, ui, ps, sv, cfg)
        @test (@allocated _render_plot_v3_single!(list, ui, ps, sv, cfg)) == 0

        # Count emitted lines: 100k pts on ~700px plot area must decimate to <= 2*ceil(w)+128 lines
        line_cnt = 0
        min_y_px = 1.0f9
        max_y_px = -1.0f9
        for i in 1:length(list)
            cmd = list.commands[i]
            if cmd.kind == Strata.CMD_STROKE_LINE && cmd.color == rgba(56, 189, 248)
                line_cnt += 1
                min_y_px = min(min_y_px, cmd.p1, cmd.p3)
                max_y_px = max(max_y_px, cmd.p1, cmd.p3)
            end
        end
        @test line_cnt > 100
        @test line_cnt <= 2 * 800 + 128

        # Verify +500.0 peak and -250.0 trough are preserved in pixel space
        pr = Strata._plot_area_rect(widget_rect(ui, widget_id("pv3_big")), cfg, false)
        dom = compute_plot_bounds(sv, cfg)
        exp_top_py = pr.y + Strata.plot_data_to_px_y(500.0, dom, pr.h, false)
        exp_bot_py = pr.y + Strata.plot_data_to_px_y(-250.0, dom, pr.h, false)
        @test abs(min_y_px - exp_top_py) <= 1.5f0
        @test abs(max_y_px - exp_bot_py) <= 1.5f0
    end

    @testset "Dual Y-Axis (Y1 Linear + Y2 Log10) & Marker 0x02" begin
        xs = collect(0.0:1.0:10.0)
        y1 = [20.0 + 15.0 * x for x in xs]
        y2 = [10.0 ^ (-(x * 0.5)) for x in xs]
        sv = PlotSeriesView[
            PlotSeriesView(xs, y1, rgba(251, 146, 60); y_axis = 0x00, label = "Temp °C"),
            PlotSeriesView(xs, y2, rgba(56, 189, 248); y_axis = 0x01, label = "Press Torr")
        ]
        cfg = PlotConfig(
            title = "Dual-Y", y_label = "Temp", y2_label = "Torr", log_y2 = true,
            markers = PlotMarker[PlotMarker(0x02, 1e-3; color = rgba(52, 211, 153), label = "1e-3")]
        )
        ps = PlotState()
        _render_plot_v3_single!(list, ui, ps, sv, cfg)
        _render_plot_v3_single!(list, ui, ps, sv, cfg)
        @test (@allocated _render_plot_v3_single!(list, ui, ps, sv, cfg)) == 0
        @test ps.y2_min < 1e-5
        @test ps.y2_max >= 1.0
        @test !isempty(ps.y2_ticks)
    end

    @testset "PlotLinkGroup (Synced X-Zoom/Hover & Draggable C1/C2 Cursors)" begin
        xs = collect(0.0:0.1:20.0)
        sv1 = PlotSeriesView[PlotSeriesView(xs, [sin(x) for x in xs], rgba(251, 146, 60); label = "S1")]
        sv2 = PlotSeriesView[PlotSeriesView(xs, [cos(x) * 100.0 for x in xs], rgba(56, 189, 248); label = "S2")]
        cfg1 = PlotConfig(title = "Top")
        cfg2 = PlotConfig(title = "Bot")
        ps1 = PlotState(); ps2 = PlotState()
        lg = PlotLinkGroup(; cursors_enabled = true, c1_x = 2.0, c2_x = 10.0)

        _render_plots_v3_two!(list, ui, ps1, sv1, cfg1, ps2, sv2, cfg2, lg)
        _render_plots_v3_two!(list, ui, ps1, sv1, cfg1, ps2, sv2, cfg2, lg)
        @test (@allocated _render_plots_v3_two!(list, ui, ps1, sv1, cfg1, ps2, sv2, cfg2, lg)) == 0

        # Wheel zoom inside Plot 1 syncs Plot 2 X-domain
        r1 = widget_rect(ui, widget_id("pv3_1"))
        pr1 = Strata._plot_area_rect(r1, cfg1, false)
        input.mouse_x = pr1.x + pr1.w * 0.5f0
        input.mouse_y = pr1.y + pr1.h * 0.5f0
        input.wheel_y = 2.0f0
        _render_plots_v3_two!(list, ui, ps1, sv1, cfg1, ps2, sv2, cfg2, lg)
        input.wheel_y = 0.0f0
        _render_plots_v3_two!(list, ui, ps1, sv1, cfg1, ps2, sv2, cfg2, lg)
        @test lg.x_zoomed
        @test ps2.is_zoomed
        @test abs(ps2.zoom_domain.x_min - ps1.zoom_domain.x_min) < 1e-6
        @test abs(ps2.zoom_domain.x_max - ps1.zoom_domain.x_max) < 1e-6
        @test lg.hover_valid

        # Double-click resets both
        input.mouse_double_clicked = true
        _render_plots_v3_two!(list, ui, ps1, sv1, cfg1, ps2, sv2, cfg2, lg)
        input.mouse_double_clicked = false
        _render_plots_v3_two!(list, ui, ps1, sv1, cfg1, ps2, sv2, cfg2, lg)
        @test !lg.x_zoomed

        # Drag C1 cursor on Plot 1
        dom1 = compute_plot_bounds(sv1, cfg1)
        c1_px = pr1.x + Strata.plot_data_to_px_x(lg.c1_x, dom1, pr1.w)
        input.mouse_x = c1_px; input.mouse_y = pr1.y + pr1.h * 0.5f0
        input.mouse_clicked = true; input.mouse_down = true
        _render_plots_v3_two!(list, ui, ps1, sv1, cfg1, ps2, sv2, cfg2, lg)
        input.mouse_clicked = false
        input.mouse_x = c1_px + 40.0f0
        _render_plots_v3_two!(list, ui, ps1, sv1, cfg1, ps2, sv2, cfg2, lg)
        input.mouse_down = false
        _render_plots_v3_two!(list, ui, ps1, sv1, cfg1, ps2, sv2, cfg2, lg)
        @test lg.c1_x > 2.1
        dx, hz = plot_cursor_delta(lg)
        @test abs(dx - (lg.c2_x - lg.c1_x)) < 1e-9
        @test hz > 0.0
    end
end
