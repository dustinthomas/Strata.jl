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
