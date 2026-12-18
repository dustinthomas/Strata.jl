@testset "M4-S2: Pure Core Colormaps, ui_image! & ui_heatmap!" begin
    for cm in (CMAP_VIRIDIS, CMAP_INFERNO, CMAP_PLASMA, CMAP_GRAYSCALE)
        c0 = colormap_sample(cm, 0.0f0)
        c1 = colormap_sample(cm, 1.0f0)
        @test color_a(c0) == 0xff && color_a(c1) == 0xff
        @test c0 != c1
    end

    mat = Float64[Float64(r * 8 + c) for r in 0:7, c in 0:7]
    hs = HeatmapState(8, 8; cmap = CMAP_VIRIDIS)
    update_heatmap!(hs, mat)
    @test (@allocated update_heatmap!(hs, mat)) == 0
    @test hs.vmin == 0.0 && hs.vmax == 63.0

    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(1024)
    vp = Rect(0.0f0, 0.0f0, 640.0f0, 480.0f0)
    hid = widget_id("hm_test")
    iid = widget_id("img_test")

    function run_hm_frame(u, l, h_id, i_id, h_st, m, v)
        reset!(l)
        begin_frame!(u, v, 0.016f0)
        begin_hstack!(u; padding = Edges(12.0f0), gap = 12.0f0, weight = 1.0f0)
        ui_heatmap!(u, h_id, h_st, m; title = "Field", show_colorbar = true, width = 260.0f0, height = 200.0f0)
        ui_image!(u, i_id, h_st.tex; width = 120.0f0, height = 120.0f0)
        end_container!(u)
        end_frame!(u, l)
        return nothing
    end

    run_hm_frame(ui, list, hid, iid, hs, mat, vp)
    run_hm_frame(ui, list, hid, iid, hs, mat, vp)
    @test (@allocated run_hm_frame(ui, list, hid, iid, hs, mat, vp)) == 0
    @test list.tex_count == Int32(1) # both heatmap and ui_image share hs.tex slot!

    # Hover updates row/col/value with 0 allocs
    hr = widget_rect(ui, hid)
    ir = Strata._heatmap_img_rect(hr, "Field", true)
    input.mouse_x = ir.x + ir.w * 0.5f0
    input.mouse_y = ir.y + ir.h * 0.5f0
    run_hm_frame(ui, list, hid, iid, hs, mat, vp)
    @test hs.hover_valid
    @test 1 <= hs.hover_row <= 8 && 1 <= hs.hover_col <= 8
    @test (@allocated run_hm_frame(ui, list, hid, iid, hs, mat, vp)) == 0

    # Zero dynamic dispatch audit
    assert_zero_dynamic_dispatch(update_heatmap!, (HeatmapState, Matrix{Float64}))
    assert_zero_dynamic_dispatch(ui_heatmap!, (UIContext, WidgetID, HeatmapState, Matrix{Float64}))
    assert_zero_dynamic_dispatch(ui_image!, (UIContext, WidgetID, Texture2D))
    assert_zero_dynamic_dispatch(Strata._emit_heatmap!, (DrawList, SDFFontAtlas, Theme, Rect, HeatmapRenderReq))
end

include(joinpath(@__DIR__, "..", "examples", "gpu_fields", "grid.jl"))

@testset "Experimental scalar field snapshots" begin
    F = ScalarFields
    x = F.GridAxis(-1, 0.5, 3, "m")
    y = F.GridAxis(10, 2, 2, "mm")
    @test F.center(x, 3) == 0.25f0
    @test F.center(y, 1) == 11f0
    @test_throws BoundsError F.center(x, 0)
    @test_throws BoundsError F.center(y, 3)
    @test F.cell_at.(Ref(x), Float32[-Inf, -1, -0.5, 0, prevfloat(0.5f0), 0.5, Inf, NaN]) ==
          [0, 1, 2, 3, 3, 0, 0, 0]
    a = F.GridAxis(-0.3, 0.1, 8, "s")
    for i in 1:a.count
        edge = fma(Float32(i), a.step, a.lower)
        @test F.cell_at(a, F.center(a, i)) == i
        @test F.cell_at(a, prevfloat(edge)) == i
        @test F.cell_at(a, edge) == (i == a.count ? 0 : i + 1)
    end
    for args in ((1, 1, 0), (NaN, 1, 1), (1, Inf, 2), (1, -1, 1), (1, 0, 2),
                 (1f20, 1, 1), (floatmax(Float32), floatmax(Float32), 1))
        @test_throws ArgumentError F.GridAxis(args..., "")
    end

    data = Float32[1 4; 2 5; 3 6]
    @test_throws DimensionMismatch F.GridSnapshot(x, y, "K", zeros(Float32, 0, 0))
    grid = F.GridSnapshot(x, y, "K", data)
    fill!(data, 0)
    rows = zeros(Float32, 2, 3)
    F.copy_rows!(rows, grid)
    @test rows == Float32[4 5 6; 1 2 3]
    @test (grid.x.unit, grid.y.unit, grid.unit) == ("m", "mm", "K")
    @test grid.generation == 1
    @test_throws DimensionMismatch F.publish_grid!(grid, rows)
    @test_throws DimensionMismatch F.copy_rows!(data, grid)
    @test_throws ArgumentError F.publish_grid!(grid, grid.samples)
    @test grid.generation == 1 && grid.samples[3, 2] == 6
    old = grid.samples
    data[:, 2] .= (NaN32, Inf32, -Inf32)
    @test F.publish_grid!(grid, data) == 2
    @test grid.samples === old
    fill!(data, 42)
    F.copy_rows!(rows, grid)
    @test isequal(rows[1, :], Float32[NaN, Inf, -Inf])
    @test (@allocated ScalarFields.publish_grid!(grid, data)) == 0
    @test (@allocated ScalarFields.copy_rows!(rows, grid)) == 0
    @test grid.generation == 3 && all(==(42), grid.samples)
    z = F.GridAxis(0, 1, 1, "")
    @test F.publish_grid!(grid, Float32[7;;], z, z, "Pa") == 4
    @test grid.unit == "Pa" && grid.x == z && grid.y == z
    @test grid.samples == Float32[7;;] && grid.samples !== old
    @test_throws ArgumentError F.copy_rows!(grid.samples, grid)
    # Both dimensions end in a partial transpose tile.
    source = Float32[100x + y for x in 1:37, y in 1:19]
    wide = F.GridAxis(0, 1, 37, "cm")
    tall = F.GridAxis(0, 1, 19, "cm")
    @test F.publish_grid!(grid, source, wide, tall) == 5
    screen = zeros(Float32, 19, 37)
    F.copy_rows!(screen, grid)
    @test screen == permutedims(reverse(source; dims = 2))
    @test F.publish_grid!(grid, Float32[7;;], z, z) == 6
    grid.generation = typemax(UInt64)
    @test_throws OverflowError F.publish_grid!(grid, Float32[8;;])
    @test grid.samples[1] == 7
end

include(joinpath(@__DIR__, "..", "examples", "gpu_fields", "palette.jl"))

@testset "Field color scale and cached CPU pixels" begin
    F, C = ScalarFields, FieldColors
    x, y = F.GridAxis(0, 1, 3, "m"), F.GridAxis(0, 1, 2, "m")
    data = Float32[-1 NaN; 0.5 Inf; 2 -Inf]
    g = F.GridSnapshot(x, y, "K", data)
    @test C.finite_range(g) == (-1f0, 2f0)
    scale = C.Scale(CMAP_PLASMA, 0, 1)
    image = C.FieldImage(g, scale)
    @test image.texture.pixels[1:3] == fill(scale.missing_color.argb, 3)
    @test image.texture.pixels[4:6] == [colormap_sample(CMAP_PLASMA, t).argb for t in (0f0, 0.5f0, 1f0)]
    version = image.texture.version
    @test !C.refresh!(image, g)
    @test image.texture.version == version
    @test C.refresh!(image, g, C.Scale(CMAP_INFERNO, 0, 1))
    @test image.texture.version == version + 1
    @test image.texture.pixels[5] == colormap_sample(CMAP_INFERNO, 0.5f0).argb
    @test isequal(g.samples, data) && g.generation == 1
    @test_throws ArgumentError C.Scale(CMAP_PLASMA, 2, 1)
    @test_throws ArgumentError C.Scale(CMAP_PLASMA, NaN, 0)
    @test_throws ArgumentError C.Scale(CMAP_PLASMA, 0, Inf)
    fill!(data, 42)
    other = F.GridSnapshot(x, y, "K", data)
    @test C.refresh!(image, other)
    @test C.refresh!(image, other, C.Scale(CMAP_VIRIDIS, C.finite_range(other)...))
    @test all(==(colormap_sample(CMAP_VIRIDIS, 0.5f0).argb), image.texture.pixels)
    F.publish_grid!(other, fill!(data, NaN32))
    @test C.finite_range(other) == (0f0, 1f0)
    @test C.refresh!(image, other)
    @test all(==(scale.missing_color.argb), image.texture.pixels)
    m = floatmax(Float32)
    F.publish_grid!(other, Float32[-m; 0; m;;], x, F.GridAxis(0, 1, 1, "m"))
    @test C.refresh!(image, other, C.Scale(CMAP_GRAYSCALE, -m, m))
    @test image.texture.pixels == [colormap_sample(CMAP_GRAYSCALE, t).argb for t in (0f0, 0.5f0, 1f0)]
    @test C.refresh!(image, g, C.Scale(CMAP_INFERNO, 0, 1))
    @test (image.texture.width, image.texture.height) == (3, 2)
    @test (@allocated FieldColors.refresh!(image, g, scale)) == 0
    assert_zero_dynamic_dispatch(C.refresh!, (C.FieldImage, F.GridSnapshot, C.Scale))
    for i in (0, 1, 233, 512, 803, 1023, 1024)
        @test image.colors[i + 1] == colormap_sample(CMAP_PLASMA, Float32(i) / 1024f0).argb
    end

    atlas = empty_sdf_atlas()
    ui = UIContext(atlas, InputState())
    list = DrawList(2048)
    function palette_frame!(ui, atlas, list, image, grid)
        reset!(list)
        begin_frame!(ui, Rect(0f0, 0f0, 640f0, 480f0), 0.016f0)
        FieldColors.palette_controls!(ui, image, grid)
        end_frame!(ui, list)
        FieldColors.legend!(list, atlas, image, Rect(10f0, 64f0, 600f0, 64f0), rgba(255,255,255))
    end
    for _ in 1:2
        palette_frame!(ui, atlas, list, image, g)
    end
    @test (@allocated palette_frame!(ui, atlas, list, image, g)) == 0
    for name in ("field.palette", "field.fit")
        r = widget_rect(ui, widget_id(name))
        ui.input.mouse_x, ui.input.mouse_y = r.x + r.w / 2, r.y + r.h / 2
        ui.input.mouse_clicked = true
        palette_frame!(ui, atlas, list, image, g)
        ui.input.mouse_clicked = false
    end
    @test image.scale.palette == CMAP_GRAYSCALE
    @test (image.scale.low, image.scale.high) == (-1f0, 2f0)
    @test g.samples[1] == -1f0 && g.generation == 1
end

include(joinpath(@__DIR__, "..", "examples", "gpu_fields", "inspection.jl"))

@testset "Field view transforms and probe history" begin
    F, I = ScalarFields, Inspection
    x, y = F.GridAxis(0, 1, 7, "m"), F.GridAxis(0, 2, 3, "cm")
    data = Float32[i + 10j for i in 1:7, j in 1:3]
    grid = F.GridSnapshot(x, y, "K", data)
    @test_throws ArgumentError I.Probe(grid, 0)
    p = I.Probe(grid, 3)
    r = Rect(7.25f0, 15.5f0, 371.25f0, 191.5f0)
    for i in 1:7, j in 1:3
        I.select!(p, i, j)
        @test I.cell_under(p, r, I.cell_pixel(p, r)...) == (i, j)
    end
    @test I.cell_under(p, r, r.x, r.y) == (1, 3)
    @test I.cell_under(p, r, prevfloat(r.x + r.w), prevfloat(r.y + r.h)) == (7, 1)
    @test I.cell_under(p, r, r.x + r.w, r.y) == (0, 0)
    @test I.cell_under(p, r, r.x, r.y + r.h) == (0, 0)
    input = InputState()
    input.mouse_x = 80f0
    input.mouse_y = 88f0
    input.mouse_clicked = true
    input.wheel_y = 8f0
    I.interact!(p, r, input, true)
    @test I.cell_under(p, r, input.mouse_x, input.mouse_y) == (p.i, p.j)
    @test p.zoom > 1f0
    input.mouse_clicked = false
    input.wheel_y = 0f0
    input.mouse_right_down = input.mouse_right_clicked = true
    I.interact!(p, r, input, true)
    input.mouse_right_clicked = false
    input.mouse_x = -10000f0
    I.interact!(p, r, input, true)
    @test p.left == 1f0 - inv(p.zoom)
    input.mouse_right_down = false
    input.last_key = KEY_HOME
    I.interact!(p, r, input, false)
    @test p.zoom > 1f0
    I.interact!(p, r, input, true)
    @test p.zoom == 1f0 && p.left == p.top == 0f0
    input.last_key = KEY_RIGHT
    for _ in 1:10
        I.interact!(p, r, input, true)
    end
    @test p.i == 7
    for i in 1:8
        F.publish_grid!(grid, fill!(data, Float32(i)))
        @test I.observe!(p, grid)
        @test !I.observe!(p, grid)
    end
    @test [I.history_at(p, i) for i in 1:p.count] == Float32[6, 7, 8]
    @test_throws BoundsError I.history_at(p, 4)
    input.last_key = KEY_LEFT
    @test (@allocated Inspection.interact!(p, r, input, true)) == 0
    @test (@allocated Inspection.observe!(p, grid)) == 0
    @test p.i == 6 && p.count == 1
    z = F.GridAxis(0, 1, 1, "")
    F.publish_grid!(grid, Float32[NaN;;], z, z, "Pa")
    I.observe!(p, grid)
    @test p.i == p.j == p.count == 1 && isnan(I.history_at(p, 1))
end

include(joinpath(@__DIR__, "..", "examples", "gpu_fields", "workbench.jl"))

@testset "Thermal and membrane workbenches" begin
    W = FieldWorkbench
    thermal = W.ThermalPlate()
    wave = W.membrane_image()
    @test thermal.image.source.samples[84, 48] ≈ 369f0
    W.advance!(thermal)
    temperatures = thermal.image.source.samples
    @test 293f0 < temperatures[84, 48] < 369f0
    @test all(==(373f0), temperatures[1, :])
    @test all(==(293f0), temperatures[end, :])
    @test all(t -> 293f0 <= t <= 373f0, temperatures)
    @test temperatures[2, 64] > 293f0
    W.restart!(thermal)
    @test temperatures == thermal.initial
    for _ in 1:15
        W.advance!(wave)
    end
    @test wave.image.source.samples[86, 64] == 0f0
    @test isnan(wave.image.source.samples[380, 84])
    for _ in 1:15
        W.advance!(wave)
    end
    @test wave.image.source.samples[86, 64] == -wave.mode[86, 64]
    W.restart!(wave)
    @test isequal(wave.image.source.samples, wave.mode)

    function exercise_controls(app)
        ui = UIContext(empty_sdf_atlas(), InputState())
        list = DrawList(4096)
        metrics = AppMetrics()
        frame() = FieldWorkbench.explorer_frame!(list, app, ui, 880f0, 702f0, metrics)
        function press(name)
            r = widget_rect(ui, widget_id(name))
            ui.input.mouse_x, ui.input.mouse_y = r.x + r.w/2, r.y + r.h/2
            ui.input.mouse_clicked = true
            frame()
            ui.input.mouse_clicked = false
        end
        frame()
        frame()
        @test app.probe.count == 1
        press("field.step")
        @test app.probe.count == 2
        press("field.play")
        @test app.playing
        frame()
        @test (@allocated frame()) == 0
        press("field.step")
        @test !app.playing
        press("field.play")
        press("field.play")
        @test !app.playing
        generation = app.image.source.generation
        frame()
        @test app.image.source.generation == generation
        press("field.reset")
        @test app.probe.count == 1
        for (w, h) in ((640f0, 420f0), (880f0, 702f0), (1300f0, 480f0))
            FieldWorkbench.explorer_frame!(list, app, ui, w, h, metrics)
            r = widget_rect(ui, widget_id("field.image"))
            @test r.w == 2r.h && r.x + r.w <= w && r.y + r.h + 106 <= h
        end
        @test (@allocated FieldWorkbench.explorer_frame!(list, app, ui, 300f0, 200f0, metrics)) == 0
    end
    exercise_controls(thermal)
    exercise_controls(wave)
end
