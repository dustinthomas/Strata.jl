@testset "Panel paint ordering, clipping and bounded strokes" begin
    list = DrawList(32)
    th = dark_theme()
    r = RoundedRect(4, 4, 32, 24, 4)
    paint = PanelPaint(th)
    @test isbitstype(PanelPaint)
    draw!(list, r, paint)
    @test list.count == 4
    @test list.commands[1].kind == Strata.CMD_DROP_SHADOW
    @test list.commands[2].kind == Strata.CMD_FILL_GRADIENT_RECT
    @test list.commands[3].kind == list.commands[4].kind == Strata.CMD_STROKE_GRADIENT_ROUNDED_RECT
    @test list.commands[4].p0 == r.x + th.border_width
    @test list.commands[4].p2 == r.w - 2th.border_width
    @test (@allocated draw!(list, r, paint)) == 0
    reset!(list)
    no_edge = GradientStroke(th.text, th.text, 0f0, 0f0)
    flat = PanelPaint(th; elevation = ELEV_NONE, border = no_edge, inset = no_edge)
    draw!(list, r, flat)
    @test list.count == 1
    draw!(list, RoundedRect(0,0,0,10,4), paint)
    @test list.count == 1
    draw!(list, RoundedRect(0,0,1,10,4), paint)
    @test list.count == 4
    @test list.commands[4].aux == .5f0
    reset!(list)
    set_clip!(list, 0f0, 0f0, 20f0, 32f0)
    wash = GradientFill(rgba(255,0,0,128), rgba(255,0,0,128))
    draw!(list, r, PanelPaint(th; body = wash))
    fb = Framebuffer(48,32)
    atlas = empty_sdf_atlas()
    clear!(fb, rgba(0,0,0))
    execute!(fb, list, atlas)
    @test 125 <= (fb.pixels[16*48+14] >> 16) & 0xff <= 131
    @test fb.pixels[16*48+26] == 0xff000000
    mesh = MeshBuffer()
    tessellate!(mesh, list, atlas, Int32(48), Int32(32))
    @test mesh.vcount > 0
    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(draw!, (DrawList, RoundedRect, PanelPaint))
    end
end

function _paint_selected_frame!(list, r, th)
    reset!(list)
    draw!(list, r, PanelPaint(th; selected = true); fill_body = false)
end

@testset "Selected panels and framing existing content" begin
    list = DrawList(24)
    r = RoundedRect(8, 8, 48, 32, 6)
    atlas = empty_sdf_atlas()
    fb = Framebuffer(64, 48)
    for th in (dark_theme(), light_theme(), starship_theme())
        tk = theme_tokens(th)
        normal = PanelPaint(th)
        picked = PanelPaint(th; selected = true)
        @test normal == PanelPaint(th; selected = false)
        @test normal.body == GradientFill(tk.surface_elevated, th.surface)
        @test normal.border == GradientStroke(th.border, th.border, th.border_width, 0f0)
        @test picked.body != normal.body && picked.border != normal.border
        @test picked.inset == normal.inset
        @test wcag_contrast_ratio(picked.border.start, picked.body.start) >= 3f0
        @test wcag_contrast_ratio(picked.border.stop, picked.body.stop) >= 3f0
        @test color_a(picked.body.start) == color_a(normal.body.start)
        @test color_a(picked.body.stop) == color_a(normal.body.stop)
        @test PanelPaint(th; selected = true, body = normal.body).border == picked.border
        @test PanelPaint(th; selected = true, border = normal.border).body == picked.body
        @test PanelPaint(th; selected = true, tokens = with_tokens(tk; accent_subtle = rgba(0,0,0,0))).body == normal.body
        reset!(list)
        draw!(list, r, picked)
        clear!(fb, th.bg)
        execute!(fb, list, atlas)
        for y in (13, 24, 35)
            @test wcag_contrast_ratio(th.text, ColorRGBA(fb.pixels[y*64+33])) >= 4.5f0
        end
        _paint_selected_frame!(list, r, th)
        @test (@allocated _paint_selected_frame!(list, r, th)) == 0
        @test list.count == 3
        @test list.commands[1].kind == Strata.CMD_DROP_SHADOW
        @test list.commands[2].kind == list.commands[3].kind == Strata.CMD_STROKE_GRADIENT_ROUNDED_RECT
        reset!(list)
        set_clip!(list, 0f0, 0f0, 32f0, 48f0)
        draw!(list, r, picked; fill_body = false)
        marker = rgba(10, 20, 30)
        clear!(fb, marker)
        execute!(fb, list, atlas)
        @test fb.pixels[24*64+17] == marker.argb
        @test fb.pixels[24*64+9] != marker.argb
        @test fb.pixels[24*64+56] == marker.argb
        mesh = MeshBuffer()
        tessellate!(mesh, list, atlas, Int32(64), Int32(48))
        @test mesh.vcount > 0
    end
    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(_paint_selected_frame!, (DrawList, RoundedRect, Theme))
    end
end
