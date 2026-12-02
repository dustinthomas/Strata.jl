@testset "M4-S1: Texture2D, ImageQuad & CMD_IMAGE_QUAD" begin
    @test isbits(ImageQuad(0.0f0, 0.0f0, 10.0f0, 10.0f0, UInt16(1)))
    @test isbitstype(DrawCommand)
    @test sizeof(DrawCommand) == 36
    @test isbitstype(BatchCmd)

    tex1 = Texture2D(4, 4)
    for y in 1:4, x in 1:4
        c = ((x + y) % 2 == 0) ? rgba(255, 64, 32, 255) : rgba(32, 180, 255, 200)
        texture_set_pixel!(tex1, x, y, c)
    end
    texture_mark_dirty!(tex1)
    @test tex1.version == UInt64(2)

    tex2 = Texture2D(2, 2)
    texture_set_pixel!(tex2, 1, 1, rgba(50, 220, 100, 255))
    texture_set_pixel!(tex2, 2, 1, rgba(220, 220, 50, 255))
    texture_set_pixel!(tex2, 1, 2, rgba(220, 50, 180, 255))
    texture_set_pixel!(tex2, 2, 2, rgba(255, 255, 255, 255))

    list = DrawList(64)
    atlas = empty_sdf_atlas()

    function render_tex_list!(l::DrawList, t1::Texture2D, t2::Texture2D)::Nothing
        reset!(l)
        draw!(l, Rect(10.0f0, 10.0f0, 40.0f0, 40.0f0), t1)
        draw!(l, Rect(10.0f0, 10.0f0, 40.0f0, 40.0f0), t1; tint = rgba(200, 150, 100, 180))
        set_clip!(l, 20.0f0, 20.0f0, 36.0f0, 36.0f0)
        draw!(l, Rect(15.0f0, 15.0f0, 32.0f0, 32.0f0), t2)
        reset_clip!(l)
        draw!(l, Rect(60.0f0, 20.0f0, 20.0f0, 20.0f0), Fill(rgba(255, 255, 255)))
        return nothing
    end

    render_tex_list!(list, tex1, tex2)
    @test list.tex_count == Int32(2) # tex1 deduped to slot 1, tex2 slot 2
    @test (@allocated render_tex_list!(list, tex1, tex2)) == 0

    fb_cpu = Framebuffer(96, 80)
    fb_tiled = Framebuffer(96, 80)
    work = TileWork(fb_tiled; ntiles = 4)
    clear!(fb_cpu, rgba(11, 17, 32))
    clear!(fb_tiled, rgba(11, 17, 32))
    execute!(fb_cpu, list, atlas)
    execute_tiled!(fb_tiled, list, atlas, work)
    @test fb_cpu.pixels == fb_tiled.pixels
    @test (@allocated execute!(fb_cpu, list, atlas)) == 0
    @test (@allocated execute_tiled!(fb_tiled, list, atlas, work)) == 0

    # GL MeshBuffer tessellation splits batches on tex_slot and allocates 0 B
    mesh = MeshBuffer()
    tessellate!(mesh, list, atlas, Int32(96), Int32(80))
    @test (@allocated tessellate!(mesh, list, atlas, Int32(96), Int32(80))) == 0
    @test mesh.bcount >= Int32(3)
    @test mesh.batches[1].tex_slot == UInt16(1)
    @test mesh.batches[2].tex_slot == UInt16(2)
    @test mesh.batches[3].tex_slot == UInt16(0)

    # hit_test on ImageQuad
    iq = ImageQuad(10.0f0, 10.0f0, 20.0f0, 20.0f0, UInt16(1))
    @test hit_test(iq, Vec2(15.0f0, 15.0f0))
    @test !hit_test(iq, Vec2(35.0f0, 15.0f0))

    # OpenGL 3.3 Core Texture2D execution, dirty glTexSubImage2D, gl_read_framebuffer! & CPU parity
    gl = gl_create_backend("M4-S1 GL Tex Test", 64, 64, atlas; vsync = false, hidden = true)
    t_gl = Texture2D(4, 4)
    for y in 1:4, x in 1:4
        texture_set_pixel!(t_gl, x, y, rgba(50, 50, 120, 255))
    end
    l_gl = DrawList(32)
    function run_gl_tex!(l::DrawList, t::Texture2D)
        reset!(l)
        draw!(l, Rect(8.0f0, 8.0f0, 32.0f0, 32.0f0), t)
        return nothing
    end
    run_gl_tex!(l_gl, t_gl)
    fb_g = Framebuffer(64, 64)
    clear!(fb_g, rgba(11, 17, 32))
    execute!(fb_g, l_gl, atlas)

    execute!(gl, l_gl)
    gl_finish!(gl)
    @test (@allocated execute!(gl, l_gl)) == 0
    gl_pix = Vector{UInt32}(undef, 64 * 64)
    @test gl_read_framebuffer!(gl, gl_pix)
    @test (@allocated gl_read_framebuffer!(gl, gl_pix)) == 0
    @test gl_pix[15 * 64 + 16] == fb_g.pixels[15 * 64 + 16]
    @test gl_pix[1] == fb_g.pixels[1]

    # Mutate + texture_mark_dirty! exercises glTexSubImage2D at 0 B/frame
    texture_set_pixel!(t_gl, 1, 1, rgba(255, 0, 0, 255))
    texture_mark_dirty!(t_gl)
    execute!(gl, l_gl)
    gl_finish!(gl)
    @test (@allocated execute!(gl, l_gl)) == 0
    @test gl_read_framebuffer!(gl, gl_pix)
    @test gl_pix[8 * 64 + 9] == rgba(255, 0, 0, 255).argb
    gl_destroy!(gl)

    # Zero dynamic dispatch audit
    assert_zero_dynamic_dispatch(draw!, (DrawList, ImageQuad, Fill))
    assert_zero_dynamic_dispatch(push_texture!, (DrawList, Texture2D))
    assert_zero_dynamic_dispatch(rasterize!, (Framebuffer, Rect, Texture2D, ColorRGBA))
    assert_zero_dynamic_dispatch(gl_read_framebuffer!, (GLBackend, Vector{UInt32}))
    assert_zero_dynamic_dispatch(Strata._gl_sync_textures!, (GLBackend, DrawList))
end
