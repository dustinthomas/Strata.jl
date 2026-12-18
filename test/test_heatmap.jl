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
