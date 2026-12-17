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
