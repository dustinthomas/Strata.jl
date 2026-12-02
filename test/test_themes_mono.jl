@testset "M3-S2: Light/Dark Themes & Dual-Slot Monospace SDF" begin
    dth = dark_theme()
    lth = light_theme()
    @test color_r(dth.bg) < 40
    @test color_r(lth.bg) > 200
    @test dth.text != lth.text

    # Dual-slot monospace atlas packing & fixed advance
    fpath = default_system_font_path()
    mpath = default_system_mono_font_path()
    atlas = load_sdf_font(fpath; base_px = 40, atlas_size = 1536, mono_path = mpath)
    @test atlas.loaded
    @test length(atlas.metrics) == Strata.GLYPH_TOTAL_METRICS
    if ncodeunits(mpath) > 0
        @test atlas.mono_loaded
        wi = measure_text_width(atlas, "iiii", 16.0f0; mono = true)
        ww = measure_text_width(atlas, "WWWW", 16.0f0; mono = true)
        @test isapprox(wi, ww; atol = 0.05f0)
        wpi = measure_text_width(atlas, "iiii", 16.0f0; mono = false)
        wpw = measure_text_width(atlas, "WWWW", 16.0f0; mono = false)
        @test wpw > wpi
    end

    # Runtime theme switching + mono label & text_area + CPU/GL rendering at 0 B/frame
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(1024)
    lb = LogBuffer(16)
    push_log_line!(lb, "0001  1.23e-9  OK")
    push_log_line!(lb, "0002  4.56e-8  OK")
    vp = Rect(0.0f0, 0.0f0, 640.0f0, 480.0f0)

    function theme_mono_frame(u, l, logb, v, use_light)
        reset!(l)
        set_theme!(u, use_light ? light_theme() : dark_theme())
        begin_frame!(u, v, 0.016f0)
        begin_vstack!(u; padding = Edges(12.0f0))
        ui_label!(u, "1234.56"; mono = true)
        ui_text_area!(u, widget_id("mono_log"), logb; height = 100.0f0, mono = true)
        end_container!(u)
        end_frame!(u, l)
    end

    theme_mono_frame(ui, list, lb, vp, true)
    @test ui.theme.bg == lth.bg
    theme_mono_frame(ui, list, lb, vp, false)
    @test ui.theme.bg == dth.bg
    @test (@allocated theme_mono_frame(ui, list, lb, vp, true)) == 0

    # CPU & GL tessellation of mono SDFGlyphs (code | 0x80)
    fb = Framebuffer(256, 80)
    clear!(fb, rgba(0, 0, 0))
    reset!(list)
    draw_sdf_text!(list, atlas, 10.0f0, 16.0f0, "0123", 24.0f0, rgba(255, 255, 255); mono = true)
    execute!(fb, list, atlas)
    @test count(p -> (p & 0x00ffffff) != 0x00000000, fb.pixels) > 50

    mesh = MeshBuffer(512, 1024, 8)
    tessellate!(mesh, list, atlas, Int32(256), Int32(80))
    @test mesh.vcount >= Int32(16)

    # UTF-8 non-ASCII safety: supported engineering symbols decode to 0x80..0xaf with Regular slot,
    # while unsupported multi-byte UTF-8 falls back cleanly to '?'
    reset!(list)
    draw_sdf_text!(list, atlas, 10.0f0, 16.0f0, "—°μ", 16.0f0, rgba(255, 255, 255); mono = false)
    @test list.count == Int32(3)
    @inbounds for ci in 1:Int(list.count)
        @test list.commands[ci].extra >= UInt8(0x80)
        @test list.commands[ci]._pad1 == UInt8(FONT_REGULAR)
    end
    reset!(list)
    draw_sdf_text!(list, atlas, 10.0f0, 16.0f0, "€🎉", 16.0f0, rgba(255, 255, 255); mono = false)
    @test list.count == Int32(2)
    @inbounds for ci in 1:Int(list.count)
        cmd = list.commands[ci]
        @test (cmd._pad1 & 0x80) != 0x00 || cmd.extra == UInt8('?')
    end
    @test measure_text_width(atlas, "€🎉", 16.0f0; mono = false) > 0.0f0

    # Static dispatch audit
    assert_zero_dynamic_dispatch(measure_text_width, (SDFFontAtlas, String, Float32))
    assert_zero_dynamic_dispatch(draw_sdf_text!, (DrawList, SDFFontAtlas, Float32, Float32, String, Float32, ColorRGBA))
    assert_zero_dynamic_dispatch(set_theme!, (UIContext, Theme))
    assert_zero_dynamic_dispatch(light_theme, ())
    assert_zero_dynamic_dispatch(ui_label!, (UIContext, String))
    assert_zero_dynamic_dispatch(ui_text_area!, (UIContext, WidgetID, LogBuffer))
end
