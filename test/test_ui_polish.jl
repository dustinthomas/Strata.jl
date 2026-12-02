using Test
using Strata

@testset "UI Polish: Numeric Measurement, Gauge/Plot/Tooltip Geometry & Zero-Alloc" begin
    fpath = default_system_font_path()
    atlas = load_sdf_font(fpath; base_px = 40, atlas_size = 1024)
    list = DrawList(2048)

    @testset "Zero-Alloc Numeric Width Parity" begin
        for fs in (12.0f0, 14.0f0, 16.0f0)
            for iv in (Int32(0), Int32(-15), Int32(1024))
                reset!(list)
                cx = draw_sdf_int!(list, atlas, 10.0f0, 20.0f0, iv, fs, rgba(255, 255, 255))
                @test measure_int_width(atlas, iv, fs) ≈ (cx - 10.0f0) atol = 1.0f-3
            end
            for fv in (0.0f0, -12.34f0, 100.00f0)
                reset!(list)
                cx = draw_sdf_fixed2!(list, atlas, 10.0f0, 20.0f0, fv, fs, rgba(255, 255, 255))
                @test measure_fixed2_width(atlas, fv, fs) ≈ (cx - 10.0f0) atol = 1.0f-3
            end
            for sv in (0.0, 1.25e-6, -3.45e12, 760.0)
                reset!(list)
                cx = draw_sdf_sci!(list, atlas, 10.0f0, 20.0f0, sv, fs, rgba(255, 255, 255))
                @test measure_sci_width(atlas, sv, fs) ≈ (cx - 10.0f0) atol = 1.0f-3
            end
            for ev in (Int32(-16), Int32(-5), Int32(0), Int32(3))
                reset!(list)
                cx = draw_sdf_log10_tick!(list, atlas, 10.0f0, 20.0f0, ev, fs, rgba(255, 255, 255))
                @test measure_log10_tick_width(atlas, ev, fs) ≈ (cx - 10.0f0) atol = 1.0f-3
            end
        end

        # Warmup then verify 0 B allocations
        measure_int_width(atlas, Int32(-42), 14.0f0)
        measure_fixed2_width(atlas, 104.90f0, 14.0f0)
        measure_sci_width(atlas, 1.25e-6, 14.0f0)
        measure_log10_tick_width(atlas, Int32(-8), 12.0f0)
        @test (@allocated measure_int_width(atlas, Int32(-42), 14.0f0)) == 0
        @test (@allocated measure_fixed2_width(atlas, 104.90f0, 14.0f0)) == 0
        @test (@allocated measure_sci_width(atlas, 1.25e-6, 14.0f0)) == 0
        @test (@allocated measure_log10_tick_width(atlas, Int32(-8), 12.0f0)) == 0

        # Bitmap fallback (!atlas.loaded) parity
        eb = empty_sdf_atlas()
        reset!(list)
        @test measure_int_width(eb, Int32(-15), 14.0f0) ≈ (draw_sdf_int!(list, eb, 0.0f0, 0.0f0, Int32(-15), 14.0f0, rgba(255, 255, 255))) atol = 1.0f-3
        reset!(list)
        @test measure_fixed2_width(eb, -12.34f0, 14.0f0) ≈ (draw_sdf_fixed2!(list, eb, 0.0f0, 0.0f0, -12.34f0, 14.0f0, rgba(255, 255, 255))) atol = 1.0f-3
        reset!(list)
        @test measure_sci_width(eb, 1.25e-6, 14.0f0) ≈ (draw_sdf_sci!(list, eb, 0.0f0, 0.0f0, 1.25e-6, 14.0f0, rgba(255, 255, 255))) atol = 1.0f-3
        reset!(list)
        @test measure_log10_tick_width(eb, Int32(-8), 12.0f0) ≈ (draw_sdf_log10_tick!(list, eb, 0.0f0, 0.0f0, Int32(-8), 12.0f0, rgba(255, 255, 255))) atol = 1.0f-3
    end

    @testset "Gauge Non-Overlapping Band Geometry" begin
        th = default_theme()
        cfgs = (
            GaugeConfig(; min_val = 0.0, max_val = 500.0, units = "°C", label = "Chamber Temp"),
            GaugeConfig(; min_val = 0.0, max_val = 100.0, units = "%", label = "Heater Power"),
            GaugeConfig(; min_val = 1e-8, max_val = 100.0, units = "Torr", label = "Pressure", scientific = true),
        )
        rects = (Rect(0.0f0, 0.0f0, 180.0f0, 140.0f0),
                 Rect(0.0f0, 0.0f0, 140.0f0, 112.0f0),
                 Rect(0.0f0, 0.0f0, 120.0f0, 96.0f0))
        for cfg in cfgs, r in rects
            gl = Strata._gauge_layout(r, cfg, th)
            arc_top = gl.cy - gl.rad - gl.thick * 0.5f0
            arc_bot = gl.cy + gl.rad * 0.5f0 + gl.thick * 0.5f0
            lbl_bot = gl.label_y + gl.label_fs * 1.15f0
            val_bot = gl.val_y + gl.val_fs * 1.15f0
            @test arc_top >= lbl_bot + 1.0f0
            @test gl.val_y >= arc_bot + 1.0f0
            @test val_bot <= r.y + r.h - 2.0f0
            reset!(list)
            Strata._emit_gauge!(list, atlas, th, r, GaugeRenderReq(100.0, cfg))
            @test list.count > Int32(10)
        end
    end

    @testset "Plot Header, Markers, Cursors & Hover Tip Geometry" begin
        th = default_theme()
        cfg = PlotConfig(
            title = "Thermal & Heater Response",
            x_label = "Time [s]",
            y_label = "Temp [°C]",
            y2_label = "Heater [%]",
            markers = PlotMarker[
                PlotMarker(0x01, 50.0; label = "HV/Med"),
                PlotMarker(0x01, 51.0; label = "Current"),
            ]
        )
        r = Rect(0.0f0, 0.0f0, 620.0f0, 240.0f0)
        hl = Strata._plot_header_layout(r, cfg, th, true)
        @test hl.axis_y >= hl.title_y + hl.title_fs * 1.25f0 + 2.0f0
        @test r.y + hl.pad_t >= hl.axis_y + hl.axis_fs * 1.25f0 + 4.0f0

        # Co-located horizontal markers must separate horizontally
        pr = Rect(r.x + hl.pad_l, r.y + hl.pad_t, r.w - hl.pad_l - hl.pad_r, r.h - hl.pad_t - hl.pad_b)
        dom = PlotDomain(0.0, 10.0, 0.0, 100.0)
        y2_dom = PlotDomain(0.0, 10.0, 0.0, 100.0)
        py1 = pr.y + Strata.plot_data_to_px_y(50.0, dom, pr.h, false)
        py2 = pr.y + Strata.plot_data_to_px_y(51.0, dom, pr.h, false)
        lx1 = Strata._marker_horiz_x(atlas, pr, dom, y2_dom, cfg, 1, py1, false, hl.badge_fs)
        lx2 = Strata._marker_horiz_x(atlas, pr, dom, y2_dom, cfg, 2, py2, false, hl.badge_fs)
        @test lx2 >= lx1 + measure_text_width(atlas, "HV/Med", hl.badge_fs) + 8.0f0

        # Dynamic hover tip & cursors 0-alloc
        xs = collect(0.0:0.5:10.0)
        ys = sin.(xs) .* 1.0e-5
        sv = PlotSeriesView[PlotSeriesView(xs, ys, rgba(56, 189, 248); label = "Signal")]
        ps = PlotState(dom)
        ps.hover_valid = true
        ps.hover_x = -12.34
        ps.hover_y = -4.56e-7
        ps.hover_px = pr.w - 4.0f0
        ps.hover_py = 4.0f0
        lg = PlotLinkGroup(; cursors_enabled = true, c1_x = 1.0, c2_x = 5.0)
        req = PlotRenderReq(ps, sv, cfg, lg, true)
        buf = LayoutBuffer()

        reset!(list)
        Strata._emit_plot!(list, buf, atlas, th, r, req)
        @test (@allocated Strata._emit_plot!(list, buf, atlas, th, r, req)) == 0
    end

    @testset "Tooltip Edge Flip & Menu Auto-Widen" begin
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(4096)

        # Frame 1: establish button rect near bottom-right corner
        function draw_tip_frame!(u::UIContext, l::DrawList, lst_r::Bool)::Nothing
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
            begin_vstack!(u; padding = Edges(280.0f0, 10.0f0, 10.0f0, 280.0f0), weight = 1.0f0)
            bid = widget_id("corner_btn")
            ui_button!(u, bid, "Tip"; min_w = 90.0f0, height = 30.0f0)
            lst_r && ui_tooltip!(u, bid, "Very long helpful corner tooltip"; delay_s = 0.0f0)
            end_container!(u)
            end_frame!(u, l)
            return nothing
        end

        draw_tip_frame!(ui, list, false)
        br = widget_rect(ui, widget_id("corner_btn"))
        inp.mouse_x = br.x + br.w * 0.5f0
        inp.mouse_y = br.y + br.h * 0.5f0
        draw_tip_frame!(ui, list, true)
        @test Int(ui.overlays.count) >= 1
        tip_item = ui.overlays.items[1]
        @test tip_item.kind == OVERLAY_TOOLTIP
        @test tip_item.rect.x >= 4.0f0
        @test tip_item.rect.x + tip_item.rect.w <= 396.0f0
        @test tip_item.rect.y >= 4.0f0
        @test tip_item.rect.y + tip_item.rect.h <= 196.0f0

        # Menu auto-widen when label + shortcut exceed requested width
        ui2 = UIContext(atlas, InputState())
        begin_frame!(ui2, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
        begin_menu_bar!(ui2)
        ui2.overlays.menu_bar_open_id = widget_id("m_wide")
        if begin_menu!(ui2, widget_id("m_wide"), "File"; width = 120.0f0)
            ui_menu_item!(ui2, widget_id("mi_long"), "Export Telemetry Snapshot CSV"; shortcut = "Ctrl+Shift+E")
            end_menu!(ui2)
        end
        end_menu_bar!(ui2)
        end_frame!(ui2, list)
        @test Int(ui2.overlays.count) == 1
        @test ui2.overlays.items[1].rect.w > 200.0f0
    end

    @testset "Fixed2 Non-Finite & Huge Value Safety (Issue #2)" begin
        eb = empty_sdf_atlas()
        fb = Framebuffer(320, 240)
        gcfg = GaugeConfig()

        function _fixed2_widget_frame!(u::UIContext, l::DrawList, v32::Float32, v64::Float64,
                                       min_v::Float32, max_v::Float32, cfg::GaugeConfig)::Nothing
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 640.0f0, 400.0f0), 0.016f0)
            begin_vstack!(u; padding = Edges(8.0f0), gap = 6.0f0)
            ui_gauge!(u, widget_id("i2_gauge"), v64, cfg; width = 140.0f0, height = 120.0f0)
            ui_slider!(u, widget_id("i2_slider"), "Val", v32, min_v, max_v; width = 180.0f0)
            ui_knob!(u, widget_id("i2_knob"), v32, min_v, max_v; label = "Knob")
            end_container!(u)
            end_frame!(u, l)
            return nothing
        end

        function _fixed2_alloc_measure(a::SDFFontAtlas, v::Float32, fs::Float32)::Float32
            return measure_fixed2_width(a, v, fs)
        end
        function _fixed2_alloc_draw_sdf(l::DrawList, a::SDFFontAtlas, v::Float32, fs::Float32)::Float32
            reset!(l)
            return draw_sdf_fixed2!(l, a, 10.0f0, 20.0f0, v, fs, rgba(255, 255, 255))
        end
        function _fixed2_alloc_draw_bitmap(l::DrawList, v::Float32, sc::Float32)::Float32
            reset!(l)
            return draw_fixed2!(l, 10.0f0, 20.0f0, v, sc, rgba(255, 255, 255))
        end

        stress_vals = (NaN32, Inf32, -Inf32, 2.15f7, -2.15f7, 1.0f20, -1.0f20, Float32(2.147e7), floatmax(Float32))
        for a in (atlas, eb)
            for v in stress_vals
                w = measure_fixed2_width(a, v, 14.0f0)
                @test isfinite(w) && w > 0.0f0
                reset!(list)
                cx = draw_sdf_fixed2!(list, a, 10.0f0, 20.0f0, v, 14.0f0, rgba(255, 255, 255))
                @test isfinite(cx) && cx > 10.0f0
                @test w ≈ (cx - 10.0f0) atol = 1.0f-3

                codes = [list.commands[i].extra for i in 1:Int(list.count)]
                if isnan(v)
                    @test codes == UInt8['N', 'a', 'N']
                elseif isinf(v) && v > 0.0f0
                    @test codes == UInt8['I', 'n', 'f']
                elseif isinf(v) && v < 0.0f0
                    @test codes == UInt8['-', 'I', 'n', 'f']
                elseif abs(v) >= 2.1f7
                    @test UInt8('e') in codes
                end
            end
        end

        for v in (NaN32, Inf32, -Inf32, 2.15f7, 1.0f20, -1.0f20, 9.999f7)
            reset!(list)
            cx = draw_fixed2!(list, 10.0f0, 20.0f0, v, 2.0f0, rgba(255, 255, 255))
            @test isfinite(cx) && cx > 10.0f0
            @test list.count >= Int32(3)
        end

        core_vals = (NaN32, Inf32, -Inf32, 2.15f7, 1.0f20)
        for a in (atlas, eb)
            u = UIContext(a, InputState())
            dl = DrawList(4096)
            for v in core_vals
                _fixed2_widget_frame!(u, dl, v, Float64(v), 0.0f0, 1.0f0, gcfg)
                @test dl.count > Int32(0)
                clear!(fb, rgba(0, 0, 0))
                execute!(fb, dl, a)

                _fixed2_widget_frame!(u, dl, v, Float64(v), -1.0f20, 1.0f20, gcfg)
                @test dl.count > Int32(0)
                clear!(fb, rgba(0, 0, 0))
                execute!(fb, dl, a)
            end

            # Zero-allocation checks (warmup then measure)
            for v in core_vals
                _fixed2_alloc_measure(a, v, 14.0f0)
                _fixed2_alloc_draw_sdf(dl, a, v, 14.0f0)
                _fixed2_alloc_draw_bitmap(dl, v, 2.0f0)
                _fixed2_widget_frame!(u, dl, v, Float64(v), -1.0f20, 1.0f20, gcfg)
                @test (@allocated _fixed2_alloc_measure(a, v, 14.0f0)) == 0
                @test (@allocated _fixed2_alloc_draw_sdf(dl, a, v, 14.0f0)) == 0
                @test (@allocated _fixed2_alloc_draw_bitmap(dl, v, 2.0f0)) == 0
                @test (@allocated _fixed2_widget_frame!(u, dl, v, Float64(v), -1.0f20, 1.0f20, gcfg)) == 0
            end
        end

        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(measure_fixed2_width, (SDFFontAtlas, Float32, Float32))
            assert_zero_dynamic_dispatch(draw_sdf_fixed2!, (DrawList, SDFFontAtlas, Float32, Float32, Float32, Float32, ColorRGBA))
            assert_zero_dynamic_dispatch(draw_fixed2!, (DrawList, Float32, Float32, Float32, Float32, ColorRGBA))
        end
    end

    @testset "Bitmap Sci Fallback Width Parity & Log10 Rounding Edge (Issue #9)" begin
        _emitted_bytes(dl::DrawList)::Vector{UInt8} = [dl.commands[i].extra for i in 1:Int(dl.count)]

        function _assert_valid_sci_bytes(codes::Vector{UInt8}, v::Float64)
            idx = 1
            if v < 0.0
                @test !isempty(codes) && codes[1] == UInt8('-')
                idx = 2
            else
                @test !isempty(codes) && codes[1] != UInt8('-')
            end
            n_rem = length(codes) - idx + 1
            @test n_rem == 8 || n_rem == 9
            @test UInt8('1') <= codes[idx] <= UInt8('9')
            @test codes[idx + 1] == UInt8('.')
            @test UInt8('0') <= codes[idx + 2] <= UInt8('9')
            @test UInt8('0') <= codes[idx + 3] <= UInt8('9')
            @test codes[idx + 4] == UInt8('e')
            @test codes[idx + 5] == UInt8('+') || codes[idx + 5] == UInt8('-')
            for j in (idx + 6):length(codes)
                @test UInt8('0') <= codes[j] <= UInt8('9')
            end
            parsed = parse(Float64, String(codes))
            @test abs(parsed - v) / abs(v) <= 6.0e-3
        end

        eb = empty_sdf_atlas()
        white = rgba(255, 255, 255)
        pos_vals = (2.1f7, 2.15f7, 9.994f7, 9.996f7, 9.999f7,
                    prevfloat(1.0f8), 1.0f8, nextfloat(1.0f8),
                    1.23f10, 1.0f20, floatmax(Float32))

        for size_px in (8.0f0, 12.0f0, 14.0f0, 16.0f0, 24.0f0)
            sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
            for pv in pos_vals, v in (pv, -pv)
                w_meas = measure_sci_width(eb, Float64(v), size_px)
                @test measure_fixed2_width(eb, v, size_px) ≈ w_meas atol = 1.0f-3

                reset!(list)
                cx_fixed2 = draw_fixed2!(list, 10.0f0, 20.0f0, v, sc, white)
                fixed2_codes = _emitted_bytes(list)
                @test (cx_fixed2 - 10.0f0) ≈ w_meas atol = 1.0f-3

                reset!(list)
                cx_bm = Strata._draw_bitmap_sci!(list, 10.0f0, 20.0f0, v, sc, white)
                bm_codes = _emitted_bytes(list)
                @test (cx_bm - 10.0f0) ≈ w_meas atol = 1.0f-3
                @test bm_codes == fixed2_codes

                reset!(list)
                cx_sdf = draw_sdf_sci!(list, eb, 10.0f0, 20.0f0, Float64(v), size_px, white)
                sdf_codes = _emitted_bytes(list)
                @test (cx_sdf - 10.0f0) ≈ w_meas atol = 1.0f-3
                @test bm_codes == sdf_codes

                _assert_valid_sci_bytes(bm_codes, Float64(v))
            end
        end

        # Exact rounding-boundary string checks
        boundary_cases = (
            (9.994f7, "9.99e+07"),
            (9.996f7, "1.00e+08"),
            (prevfloat(1.0f8), "1.00e+08"),
            (1.0f8, "1.00e+08"),
            (nextfloat(1.0f8), "1.00e+08"),
            (-1.0f8, "-1.00e+08"),
            (floatmax(Float32), "3.40e+38"),
        )
        for (v, expected) in boundary_cases
            reset!(list)
            Strata._draw_bitmap_sci!(list, 10.0f0, 20.0f0, v, 2.0f0, white)
            @test String(_emitted_bytes(list)) == expected
        end

        # Exhaustive Float32 powers-of-ten & ULP-neighbor sweep (1e7..1e38)
        for k in 7:38
            base = Float32(10.0^k)
            neighbors = (prevfloat(prevfloat(base)), prevfloat(base), base,
                         nextfloat(base), nextfloat(nextfloat(base)))
            for nv in neighbors, v in (nv, -nv)
                (!isfinite(v) || abs(v) < Strata._FIXED2_MAX_ABS) && continue
                w_meas = measure_sci_width(eb, Float64(v), 14.0f0)

                reset!(list)
                cx_bm = Strata._draw_bitmap_sci!(list, 10.0f0, 20.0f0, v, 2.0f0, white)
                bm_codes = _emitted_bytes(list)
                @test (cx_bm - 10.0f0) ≈ w_meas atol = 1.0f-3

                reset!(list)
                draw_sdf_sci!(list, eb, 10.0f0, 20.0f0, Float64(v), 14.0f0, white)
                @test bm_codes == _emitted_bytes(list)
                _assert_valid_sci_bytes(bm_codes, Float64(v))
            end
        end

        # Float64 draw_sdf_sci! powers-of-ten & ULP-neighbor sweep (-307..308)
        for a in (eb, atlas)
            for k in -307:308
                base = 10.0^k
                for nv in (prevfloat(base), base, nextfloat(base)), v in (nv, -nv)
                    (!isfinite(v) || v == 0.0) && continue
                    w_meas = measure_sci_width(a, v, 14.0f0)
                    reset!(list)
                    cx = draw_sdf_sci!(list, a, 10.0f0, 20.0f0, v, 14.0f0, white)
                    @test (cx - 10.0f0) ≈ w_meas atol = 1.0f-3
                    _assert_valid_sci_bytes(_emitted_bytes(list), v)
                end
            end
        end

        # Zero-allocation & static-dispatch check for _draw_bitmap_sci!
        function _sci_alloc_draw_bitmap(l::DrawList, v::Float32, sc::Float32)::Float32
            reset!(l)
            return Strata._draw_bitmap_sci!(l, 10.0f0, 20.0f0, v, sc, rgba(255, 255, 255))
        end
        _sci_alloc_draw_bitmap(list, 1.0f8, 2.0f0)
        @test (@allocated _sci_alloc_draw_bitmap(list, 1.0f8, 2.0f0)) == 0
        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(Strata._draw_bitmap_sci!, (DrawList, Float32, Float32, Float32, Float32, ColorRGBA))
        end
    end
end
