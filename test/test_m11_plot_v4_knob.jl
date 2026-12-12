using Test
using Strata

@testset "M11-S5: ui_knob! & Plot v4 (PLOT_STEP, PLOT_AREA, y_err, Legend Toggle, export_plot_png!)" begin
    atlas = empty_sdf_atlas()
    inp = InputState()
    ui = UIContext(atlas, inp)
    list = DrawList(8192)

    # 1. ui_knob! vertical drag & Shift fine-tune + 0 B steady state
    kval = Ref(50.0f0)
    function render_knob!()
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 300.0f0), 0.016f0)
        begin_vstack!(ui; padding = Edges(10.0f0), weight = 1.0f0)
        kval[] = ui_knob!(ui, widget_id("m11_knob"), kval[], 0.0f0, 100.0f0; label = "Gain", units = "%")
        end_container!(ui)
        end_frame!(ui, list)
    end
    render_knob!()
    render_knob!()
    kr = widget_rect(ui, widget_id("m11_knob"))
    @test kr.w > 0.0f0 && kr.h > 0.0f0

    inp.mouse_x = kr.x + kr.w * 0.5f0
    inp.mouse_y = kr.y + kr.h * 0.5f0
    inp.mouse_clicked = true
    inp.mouse_down = true
    render_knob!()
    inp.mouse_clicked = false
    inp.mouse_y -= 28.0f0 # drag up -> +20.0
    render_knob!()
    @test kval[] > 65.0f0
    v_before_fine = kval[]
    inp.key_mod = MOD_SHIFT
    inp.mouse_y -= 28.0f0 # 0.2x fine -> +4.0
    render_knob!()
    @test isapprox(kval[] - v_before_fine, 4.0f0; atol = 0.5f0)
    inp.key_mod = UInt16(0)
    inp.mouse_down = false
    render_knob!()
    @test (@allocated render_knob!()) == 0

    # Disabled knob suppression & rendering
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 300.0f0), 0.016f0)
    begin_disabled!(ui, true)
    @test ui_knob!(ui, widget_id("m11_dis_knob"), 30.0f0, 0.0f0, 100.0f0; label = "Lock", units = "%") == 30.0f0
    end_disabled!(ui)
    end_frame!(ui, list)
    @test length(list) > 0

    # 2. Plot v4: PLOT_STEP, PLOT_AREA, y_err bands, clickable legend toggle
    xs = collect(0.0:1.0:5.0)
    ys1 = [1.0, 2.0, 1.5, 3.0, 2.5, 4.0]
    ys2 = [0.5, 1.0, 0.8, 1.6, 1.2, 2.0]
    yerr = fill(0.25, 6)
    s1 = PlotSeriesView(xs, ys1, rgba(56, 189, 248); label = "Primary", y_err = yerr)
    s2 = PlotSeriesView(xs, ys2, rgba(52, 211, 153); label = "Ref")
    series = [s1, s2]
    ps = PlotState()
    cfg_step = PlotConfig(; title = "Step", kind = PLOT_STEP)
    cfg_area = PlotConfig(; title = "Area", kind = PLOT_AREA)

    function render_plot!(cfg::PlotConfig)
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 640.0f0, 420.0f0), 0.016f0)
        ui_plot!(ui, widget_id("m11_plot4"), ps, series, cfg; width = 600.0f0, height = 380.0f0, weight = 1.0f0)
        end_frame!(ui, list)
    end
    render_plot!(cfg_step)
    render_plot!(cfg_step)
    @test length(list) > 20
    @test ps.legend_rect.w > 0.0f0
    @test ps.hidden_mask == UInt64(0)

    # Click first legend row to hide series 1
    inp.mouse_x = ps.legend_rect.x + 12.0f0
    inp.mouse_y = ps.legend_rect.y + 4.0f0 + ps.legend_row_h * 0.5f0
    inp.mouse_clicked = true
    render_plot!(cfg_area)
    inp.mouse_clicked = false
    @test (ps.hidden_mask & UInt64(1)) == UInt64(1)
    @test (@allocated render_plot!(cfg_area)) == 0

    # Click first legend row again to restore series 1
    inp.mouse_clicked = true
    render_plot!(cfg_area)
    inp.mouse_clicked = false
    @test ps.hidden_mask == UInt64(0)

    # 3. export_plot_png offscreen PNG export; the bang name still forwards.
    mktempdir() do td
        tmp_png = joinpath(td, "strata_m11_plot_export.png")
        @test export_plot_png(tmp_png, series, cfg_area, ps, atlas; width = 480, height = 320) == true
        @test isfile(tmp_png)
        hdr = open(io -> read(io, 8), tmp_png)
        @test hdr == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        bang_png = joinpath(td, "strata_m11_plot_export_bang.png")
        warned = redirect_stderr(devnull) do
            export_plot_png!(bang_png, series, cfg_area, ps, atlas; width = 480, height = 320)
        end
        @test warned == true
        @test isfile(bang_png)
    end
end
