# Glassmorphism gradient fill and specular stroke tests (ADR-0015, tracking issue #54, PR 03).
#
# Everything here stays unexported until PR 08, accessed via Strata.X.

const _GG = Strata

@inline _px_at(fb::Framebuffer, x::Int, y::Int)::UInt32 = fb.pixels[y * Int(fb.width) + x + 1]
@inline _ch_r(p::UInt32)::Int = Int((p >> 16) & 0xff)
@inline _ch_g(p::UInt32)::Int = Int((p >> 8) & 0xff)
@inline _ch_b(p::UInt32)::Int = Int(p & 0xff)
@inline _ch_a(p::UInt32)::Int = Int((p >> 24) & 0xff)

@testset "Glass gradients: visibility, isbits and struct sizes" begin
    @test sizeof(DrawCommand) == 36
    @test sizeof(Vertex) == 24
    @test isbitstype(_GG._GradientParams)

    exported = Set(names(Strata))
    for s in (:_GradientParams, :_gradient_params, :_gradient_t, :_pcg_hash, :_glass_dither,
              :_gradient_eval_argb, :_clamp_i32_floor, :_clamp_i32_ceil,
              :_rasterize_gradient_fill!, :_rasterize_gradient_stroke!,
              :_tess_fill_gradient_rect!, :_tess_stroke_gradient_rounded_rect!)
        @test !(s in exported)
        @test isdefined(Strata, s)
    end
end

@testset "Glass gradients: CPU fill angles 0/64/128/192/32 and stops" begin
    w, h = 40, 40
    fb = Framebuffer(w, h)
    list = DrawList(8)
    c0 = rgba(240, 20, 40, 255)
    c1 = rgba(20, 220, 240, 255)

    # 0 = top -> bottom
    clear!(fb, rgba(0, 0, 0))
    reset!(list)
    draw!(list, RoundedRect(0.0f0, 0.0f0, 40.0f0, 40.0f0, 0.0f0), _GG.GradientFill(c0, c1, 0.0f0, false))
    execute!(fb, list)
    @test _ch_r(_px_at(fb, 10, 0)) > 230 && _ch_g(_px_at(fb, 10, 0)) < 35
    @test _ch_r(_px_at(fb, 10, 39)) < 35 && _ch_g(_px_at(fb, 10, 39)) > 210
    @test _ch_r(_px_at(fb, 20, 19)) in 120:145
    @test all(x -> _px_at(fb, x, 12) == _px_at(fb, 0, 12), 1:39)
    @test all(y -> _ch_r(_px_at(fb, 5, y)) >= _ch_r(_px_at(fb, 5, y + 1)), 0:38)

    # 64 = left -> right
    clear!(fb, rgba(0, 0, 0))
    reset!(list)
    draw!(list, RoundedRect(0.0f0, 0.0f0, 40.0f0, 40.0f0, 0.0f0), _GG.GradientFill(c0, c1, Float32(pi / 2), false))
    execute!(fb, list)
    @test _ch_r(_px_at(fb, 0, 15)) > 230 && _ch_g(_px_at(fb, 0, 15)) < 35
    @test _ch_r(_px_at(fb, 39, 15)) < 35 && _ch_g(_px_at(fb, 39, 15)) > 210
    @test all(y -> _px_at(fb, 17, y) == _px_at(fb, 17, 0), 1:39)
    @test all(x -> _ch_g(_px_at(fb, x, 10)) <= _ch_g(_px_at(fb, x + 1, 10)), 0:38)

    # 128 = bottom -> top
    clear!(fb, rgba(0, 0, 0))
    reset!(list)
    draw!(list, RoundedRect(0.0f0, 0.0f0, 40.0f0, 40.0f0, 0.0f0), _GG.GradientFill(c0, c1, Float32(pi), false))
    execute!(fb, list)
    @test _ch_r(_px_at(fb, 10, 39)) > 230 && _ch_g(_px_at(fb, 10, 0)) > 210
    @test all(x -> _px_at(fb, x, 8) == _px_at(fb, 0, 8), 1:39)

    # 192 = right -> left
    clear!(fb, rgba(0, 0, 0))
    reset!(list)
    draw!(list, RoundedRect(0.0f0, 0.0f0, 40.0f0, 40.0f0, 0.0f0), _GG.GradientFill(c0, c1, Float32(1.5 * pi), false))
    execute!(fb, list)
    @test _ch_r(_px_at(fb, 39, 20)) > 230 && _ch_g(_px_at(fb, 0, 20)) > 210
    @test all(y -> _px_at(fb, 9, y) == _px_at(fb, 9, 0), 1:39)

    # 32 = diagonal TL -> BR
    clear!(fb, rgba(0, 0, 0))
    reset!(list)
    draw!(list, RoundedRect(0.0f0, 0.0f0, 40.0f0, 40.0f0, 0.0f0), _GG.GradientFill(c0, c1, Float32(pi / 4), false))
    execute!(fb, list)
    @test _ch_r(_px_at(fb, 0, 0)) > 230 && _ch_g(_px_at(fb, 39, 39)) > 210
    # Along the anti-diagonal (x + y == 39), projection is constant so colors match.
    @test _px_at(fb, 5, 34) == _px_at(fb, 34, 5)
    @test _ch_r(_px_at(fb, 20, 19)) in 120:145
end

@testset "Glass gradients: rounded corners, straight ARGB and dither" begin
    bg = rgba(10, 20, 30)
    fb = Framebuffer(64, 48)
    list = DrawList(8)

    # Rounded corners: cutout untouched, interior filled, AA corner edge blended
    clear!(fb, bg)
    draw!(list, RoundedRect(8.0f0, 6.0f0, 48.0f0, 36.0f0, 8.0f0),
          _GG.GradientFill(rgba(255, 40, 40), rgba(40, 40, 255), 0.0f0, false))
    execute!(fb, list)
    @test _px_at(fb, 8, 6) == bg.argb
    @test _px_at(fb, 55, 6) == bg.argb
    @test _px_at(fb, 8, 41) == bg.argb
    @test _px_at(fb, 55, 41) == bg.argb
    @test _ch_r(_px_at(fb, 32, 10)) > 200
    @test _ch_b(_px_at(fb, 32, 37)) > 200
    # Corner boundary pixel at (10, 8) is partially covered (AA blended between bg and gradient)
    aa_px = _px_at(fb, 10, 8)
    @test aa_px != bg.argb && _ch_r(aa_px) < _ch_r(_px_at(fb, 32, 8))

    # Straight (non-premultiplied) ARGB interpolation:
    # 1) c0 opaque red-ish (alpha 200) -> c1 green with alpha 0: midpoint blends green!
    clear!(fb, rgba(0, 0, 0))
    reset!(list)
    draw!(list, RoundedRect(0.0f0, 0.0f0, 32.0f0, 16.0f0, 0.0f0),
          _GG.GradientFill(rgba(255, 0, 0, 200), rgba(0, 255, 0, 0), Float32(pi / 2), false))
    execute!(fb, list)
    mid = _px_at(fb, 16, 8)
    @test _ch_g(mid) > 35 && _ch_r(mid) > 35
    @test _ch_r(_px_at(fb, 31, 8)) < 5 && _ch_g(_px_at(fb, 31, 8)) < 5

    # 2) c0 has alpha 0, c1 has alpha 255: must NOT early-out!
    clear!(fb, rgba(0, 0, 0))
    reset!(list)
    draw!(list, RoundedRect(0.0f0, 0.0f0, 32.0f0, 16.0f0, 0.0f0),
          _GG.GradientFill(rgba(255, 0, 0, 0), rgba(0, 0, 255, 255), Float32(pi / 2), false))
    execute!(fb, list)
    @test _ch_b(_px_at(fb, 31, 8)) > 240
    @test _ch_b(_px_at(fb, 16, 8)) > 50

    # Dither determinism, amplitude bound (<= 1/255), and noise-free when off
    for py in 0:15, px in 0:15
        d = _GG._glass_dither(px, py)
        @test -0.5f0 < d < 0.5f0
    end
    @test _GG._pcg_hash(UInt32(0)) == _GG._pcg_hash(UInt32(0))
    @test _GG._pcg_hash(UInt32(1)) != _GG._pcg_hash(UInt32(2))

    fb_off = Framebuffer(128, 32); clear!(fb_off, rgba(0, 0, 0))
    fb_on1 = Framebuffer(128, 32); clear!(fb_on1, rgba(0, 0, 0))
    fb_on2 = Framebuffer(128, 32); clear!(fb_on2, rgba(0, 0, 0))
    l_off = DrawList(4); l_on = DrawList(4)
    draw!(l_off, RoundedRect(0.0f0, 0.0f0, 128.0f0, 32.0f0, 0.0f0),
          _GG.GradientFill(rgba(10, 10, 10), rgba(20, 20, 20), Float32(pi / 2), false))
    draw!(l_on, RoundedRect(0.0f0, 0.0f0, 128.0f0, 32.0f0, 0.0f0),
          _GG.GradientFill(rgba(10, 10, 10), rgba(20, 20, 20), Float32(pi / 2), true))
    execute!(fb_off, l_off)
    execute!(fb_on1, l_on)
    execute!(fb_on2, l_on)
    @test fb_on1.pixels == fb_on2.pixels
    # Dither off -> constant along vertical iso-lines
    @test all(x -> all(y -> _px_at(fb_off, x, y) == _px_at(fb_off, x, 0), 1:31), 0:127)
    # Dither on -> bounded within +-1 LSB (<= 1/255 per channel) and actually varies on dark ramp
    diffs = 0
    max_delta = 0
    for i in eachindex(fb_off.pixels)
        po = fb_off.pixels[i]; pd = fb_on1.pixels[i]
        if po != pd
            diffs += 1
        end
        max_delta = max(max_delta, abs(_ch_r(po) - _ch_r(pd)),
                        abs(_ch_g(po) - _ch_g(pd)), abs(_ch_b(po) - _ch_b(pd)))
    end
    @test max_delta <= 1
    @test diffs > 50

    # Exact constant color with dither ON: +-0.5 rounds back to the exact integer channel
    fb_const = Framebuffer(32, 32); clear!(fb_const, rgba(0, 0, 0))
    l_const = DrawList(4)
    draw!(l_const, RoundedRect(0.0f0, 0.0f0, 32.0f0, 32.0f0, 0.0f0),
          _GG.GradientFill(rgba(80, 120, 160), rgba(80, 120, 160), Float32(pi / 4), true))
    execute!(fb_const, l_const)
    @test all(==(rgba(80, 120, 160).argb), fb_const.pixels)
end

@testset "Glass gradients: CPU specular stroke and scissor clipping" begin
    bg = rgba(12, 18, 32)
    fb = Framebuffer(64, 64)
    list = DrawList(8)

    # Diagonal specular hairline (extra=32, pi/4): TL white ~46%, BR white ~4%
    clear!(fb, bg)
    draw!(list, RoundedRect(8.0f0, 8.0f0, 48.0f0, 48.0f0, 8.0f0),
          _GG.GradientStroke(rgba(255, 255, 255, 118), rgba(255, 255, 255, 10), 2.0f0, Float32(pi / 4)))
    execute!(fb, list)
    # Hollow interior and exterior stay untouched
    @test _px_at(fb, 32, 32) == bg.argb
    @test _px_at(fb, 2, 2) == bg.argb
    @test _px_at(fb, 60, 60) == bg.argb
    # Top edge (x=24, y=8) and left edge (x=8, y=24) are brighter than bottom edge (x=40, y=55)
    @test _ch_r(_px_at(fb, 24, 8)) > _ch_r(bg.argb) + 40
    @test _ch_r(_px_at(fb, 24, 8)) > _ch_r(_px_at(fb, 40, 55)) + 30

    # Zero-radius gradient stroke
    clear!(fb, bg)
    reset!(list)
    draw!(list, RoundedRect(10.0f0, 10.0f0, 30.0f0, 30.0f0, 0.0f0),
          _GG.GradientStroke(rgba(255, 0, 0, 255), rgba(0, 0, 255, 255), 2.0f0, Float32(pi / 2)))
    execute!(fb, list)
    @test _px_at(fb, 25, 25) == bg.argb
    @test _ch_r(_px_at(fb, 10, 25)) > 200
    @test _ch_b(_px_at(fb, 40, 25)) > 200

    # Scissor clipping clips both fill and stroke
    clear!(fb, bg)
    reset!(list)
    set_clip!(list, 16.0f0, 16.0f0, 24.0f0, 24.0f0)
    draw!(list, RoundedRect(8.0f0, 8.0f0, 48.0f0, 48.0f0, 6.0f0),
          _GG.GradientFill(rgba(255, 100, 50), rgba(50, 100, 255), 0.0f0, true))
    draw!(list, RoundedRect(8.0f0, 8.0f0, 48.0f0, 48.0f0, 6.0f0),
          _GG.GradientStroke(rgba(255, 255, 255, 200), rgba(255, 255, 255, 40), 2.0f0, Float32(pi / 4)))
    reset_clip!(list)
    execute!(fb, list)
    @test _px_at(fb, 10, 10) == bg.argb
    @test _px_at(fb, 45, 45) == bg.argb
    @test _px_at(fb, 25, 25) != bg.argb
end

@testset "Glass gradients: degenerate inputs and signaling NaN transport" begin
    bg = rgba(15, 25, 35)
    fb = Framebuffer(48, 48)
    clear!(fb, bg)
    list = DrawList(16)
    mesh = MeshBuffer()
    atlas = empty_sdf_atlas()

    c0 = rgba(255, 0, 0, 200)
    c1 = rgba(0, 255, 0, 200)
    # Via draw!
    draw!(list, RoundedRect(4.0f0, 4.0f0, 0.0f0, 10.0f0, 4.0f0), _GG.GradientFill(c0, c1))
    draw!(list, RoundedRect(4.0f0, 4.0f0, 10.0f0, -2.0f0, 4.0f0), _GG.GradientFill(c0, c1))
    draw!(list, RoundedRect(NaN32, 4.0f0, 10.0f0, 10.0f0, Inf32), _GG.GradientFill(c0, c1, NaN32, true))
    draw!(list, RoundedRect(4.0f0, Inf32, 10.0f0, 10.0f0, -3.0f0), _GG.GradientStroke(c0, c1, 0.0f0, Inf32))
    draw!(list, RoundedRect(4.0f0, 4.0f0, 10.0f0, 10.0f0, 2.0f0), _GG.GradientStroke(c0, c1, -2.0f0, 0.0f0))
    draw!(list, RoundedRect(4.0f0, 4.0f0, 10.0f0, 10.0f0, 2.0f0), _GG.GradientFill(rgba(0, 0, 0, 0), rgba(0, 0, 0, 0)))
    # Raw DrawCommand with overflowing / non-finite coordinates
    push_cmd!(list, DrawCommand(2.0f38, 2.0f38, 2.0f38, 2.0f38, NaN32, _GG._color_to_f32(c1), 0.0f0,
                                c0, _GG.CMD_FILL_GRADIENT_RECT, 0x00, 0x01, 0x00))
    push_cmd!(list, DrawCommand(Inf32, -Inf32, 10.0f0, 10.0f0, -1.0f0, _GG._color_to_f32(c1), Inf32,
                                c0, _GG.CMD_STROKE_GRADIENT_ROUNDED_RECT, 0x20, 0x00, 0x00))
    execute!(fb, list, atlas)
    @test all(==(bg.argb), fb.pixels)

    work = TileWork(fb; ntiles = 4)
    execute_tiled!(fb, list, atlas, work)
    @test all(==(bg.argb), fb.pixels)

    tessellate!(mesh, list, atlas, Int32(48), Int32(48))
    @test mesh.vcount == Int32(0) && mesh.icount == Int32(0)

    # Signaling NaN pattern 0x7fa00000 as stop color renders cleanly via reinterpret only
    snan_c = ColorRGBA(0x7fa00000)
    reset!(list); clear!(fb, bg)
    draw!(list, RoundedRect(4.0f0, 4.0f0, 20.0f0, 20.0f0, 4.0f0), _GG.GradientFill(c0, snan_c, 0.0f0, false))
    execute!(fb, list, atlas)
    @test _px_at(fb, 14, 22) != bg.argb
    tessellate!(mesh, list, atlas, Int32(48), Int32(48))
    @test mesh.vcount > 0
end

@testset "Glass gradients: CPU vs Tiled bit-exact parity" begin
    w, h = 96, 80
    atlas = empty_sdf_atlas()
    list = DrawList(64)
    draw!(list, RoundedRect(4.0f0, 4.0f0, 40.0f0, 32.0f0, 0.0f0),
          _GG.GradientFill(rgba(200, 40, 80, 220), rgba(30, 180, 240, 140), 0.0f0, true))
    draw!(list, RoundedRect(48.0f0, 6.0f0, 42.0f0, 34.0f0, 9.0f0),
          _GG.GradientFill(rgba(40, 220, 120, 180), rgba(120, 40, 220, 240), Float32(pi / 4), true))
    draw!(list, RoundedRect(48.0f0, 6.0f0, 42.0f0, 34.0f0, 9.0f0),
          _GG.GradientStroke(rgba(255, 255, 255, 130), rgba(255, 255, 255, 12), 1.5f0, Float32(pi / 4)))
    set_clip!(list, 12.0f0, 20.0f0, 72.0f0, 48.0f0)
    draw!(list, RoundedRect(8.0f0, 28.0f0, 80.0f0, 44.0f0, 10.0f0),
          _GG.GradientFill(rgba(255, 200, 40, 200), rgba(40, 80, 255, 200), Float32(pi), false))
    draw!(list, RoundedRect(8.0f0, 28.0f0, 80.0f0, 44.0f0, 10.0f0),
          _GG.GradientStroke(rgba(255, 255, 255, 200), rgba(0, 255, 255, 60), 2.0f0, Float32(1.5 * pi)))
    reset_clip!(list)

    fb_cpu = Framebuffer(w, h); clear!(fb_cpu, rgba(11, 17, 32))
    execute!(fb_cpu, list, atlas)

    for nt in (1, 2, 3, 4, 7, 8, 16, 48)
        fb_t = Framebuffer(w, h); clear!(fb_t, rgba(11, 17, 32))
        work = TileWork(fb_t; ntiles = nt)
        execute_tiled!(fb_t, list, atlas, work)
        @test fb_t.pixels == fb_cpu.pixels
    end
end

@testset "Glass gradients: GL tessellation, pixel snapping and hidden GL render" begin
    W = Int32(160); H = Int32(120)
    mesh = MeshBuffer(1024, 4096, 16)
    atlas = empty_sdf_atlas()
    list = DrawList(16)
    c0 = rgba(255, 0, 0, 200)
    c1 = rgba(0, 0, 255, 100)

    # Plain rect (r=0) -> 4 vertices, 6 indices, mode=0.0f0, vertex colors match corners
    draw!(list, RoundedRect(10.0f0, 20.0f0, 40.0f0, 20.0f0, 0.0f0),
          _GG.GradientFill(c0, c1, Float32(pi / 2), true))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.vcount == Int32(4) && mesh.icount == Int32(6)
    @test all(i -> mesh.vertices[i].mode == 0.0f0, 1:4)
    @test mesh.vertices[1].color == c0.argb && mesh.vertices[4].color == c0.argb
    @test mesh.vertices[2].color == c1.argb && mesh.vertices[3].color == c1.argb

    # Rounded fill + alpha-0 start still tessellates
    reset!(list)
    draw!(list, RoundedRect(10.0f0, 20.0f0, 40.0f0, 30.0f0, 6.0f0),
          _GG.GradientFill(rgba(255, 0, 0, 0), rgba(0, 255, 0, 255), 0.0f0, false))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.vcount > 4 && mesh.icount > 6
    @test all(i -> mesh.vertices[i].mode == 0.0f0, 1:Int(mesh.vcount))

    # Stroke with r=0 keeps full stroke width (2 * hw) between inner and outer rings
    reset!(list)
    draw!(list, RoundedRect(10.0f0, 20.0f0, 40.0f0, 30.0f0, 0.0f0),
          _GG.GradientStroke(rgba(255, 255, 255, 220), rgba(255, 255, 255, 20), 2.0f0, Float32(pi / 4)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.vcount > 0 && mesh.icount > 0
    v_in = mesh.vertices[1]; v_out = mesh.vertices[2]
    @test isapprox(abs(v_out.y - v_in.y), 2.0f0; atol = 1.0f-4)

    # Pixel snapping (#50) compatibility on 7-arg tessellate!
    reset!(list)
    draw!(list, RoundedRect(10.3f0, 20.6f0, 15.4f0, 12.3f0, 0.0f0), _GG.GradientFill(c0, c1, 0.0f0, false))
    tessellate!(mesh, list, atlas, W, H)
    unsnapped = [(mesh.vertices[i].x, mesh.vertices[i].y) for i in 1:4]
    @test unsnapped[1] == (10.3f0, 20.6f0)
    for (sx, sy) in ((0.0f0, 0.0f0), (-1.0f0, -2.0f0), (NaN32, Inf32))
        tessellate!(mesh, list, atlas, W, H, sx, sy)
        @test [(mesh.vertices[i].x, mesh.vertices[i].y) for i in 1:4] == unsnapped
    end
    for s in (1.0f0, 1.25f0, 1.5f0)
        tessellate!(mesh, list, atlas, W, H, s, s)
        for i in 1:4
            @test isapprox(mesh.vertices[i].x * s, round(mesh.vertices[i].x * s); atol = 1.0f-4)
            @test isapprox(mesh.vertices[i].y * s, round(mesh.vertices[i].y * s); atol = 1.0f-4)
        end
    end

    # Scissor batching
    reset!(list)
    draw!(list, RoundedRect(2.0f0, 2.0f0, 20.0f0, 20.0f0, 4.0f0), _GG.GradientFill(c0, c1))
    set_clip!(list, 10.0f0, 10.0f0, 40.0f0, 40.0f0)
    draw!(list, RoundedRect(20.0f0, 20.0f0, 30.0f0, 30.0f0, 4.0f0),
          _GG.GradientStroke(c0, c1, 2.0f0, Float32(pi / 4)))
    reset_clip!(list)
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.bcount == Int32(2)

    # Hidden GL render + readback + 0 B execute!
    gl = gl_create_backend("Glass gradients", 96, 64, atlas; vsync = false, hidden = true)
    try
        glist = DrawList(16)
        bg = rgba(0, 0, 0)
        draw!(glist, RoundedRect(8.0f0, 8.0f0, 80.0f0, 48.0f0, 6.0f0),
              _GG.GradientFill(rgba(240, 20, 20, 255), rgba(20, 20, 240, 255), Float32(pi / 2), false))
        draw!(glist, RoundedRect(8.0f0, 8.0f0, 80.0f0, 48.0f0, 6.0f0),
              _GG.GradientStroke(rgba(255, 255, 255, 200), rgba(255, 255, 255, 20), 2.0f0, Float32(pi / 4)))
        execute!(gl, glist, bg)
        gl_finish!(gl)
        pix = Vector{UInt32}(undef, Int(gl.drawable_width) * Int(gl.drawable_height))
        @test gl_read_framebuffer!(gl, pix)
        sx = Float32(gl.drawable_width) / 96.0f0
        sy = Float32(gl.drawable_height) / 64.0f0
        dw = Int(gl.drawable_width)
        px_gl(x, y) = pix[clamp(round(Int, y * sy), 0, Int(gl.drawable_height) - 1) * dw +
                           clamp(round(Int, x * sx), 0, dw - 1) + 1]
        @test _ch_r(px_gl(14, 32)) > _ch_b(px_gl(14, 32)) + 100
        @test _ch_b(px_gl(82, 32)) > _ch_r(px_gl(82, 32)) + 100
        # Top-left stroke rim brighter in green than bottom-right rim
        @test _ch_g(px_gl(18, 8)) > _ch_g(px_gl(78, 56)) + 30
        @test (@allocated execute!(gl, glist, bg)) == 0
    finally
        gl_destroy!(gl)
    end
end

@testset "Glass gradients: 0 B/frame, static dispatch and 0x12-0x15 still ignored" begin
    atlas = empty_sdf_atlas()
    w, h = 64, 48
    list_live = DrawList(16)
    list_with_unimpl = DrawList(32)
    for l in (list_live, list_with_unimpl)
        draw!(l, RoundedRect(4.0f0, 4.0f0, 48.0f0, 32.0f0, 6.0f0),
              _GG.GradientFill(rgba(200, 60, 80, 220), rgba(40, 120, 220, 180), Float32(pi / 4), true))
        draw!(l, RoundedRect(4.0f0, 4.0f0, 48.0f0, 32.0f0, 6.0f0),
              _GG.GradientStroke(rgba(255, 255, 255, 118), rgba(255, 255, 255, 10), 1.5f0, Float32(pi / 4)))
    end
    draw!(list_with_unimpl, _GG.DropShadow(4.0f0, 4.0f0, 48.0f0, 32.0f0, 6.0f0, 12.0f0, 0.0f0, 0.0f0, 4.0f0, true), Fill(rgba(0, 0, 0, 120)))
    draw!(list_with_unimpl, _GG.GlowRect(4.0f0, 4.0f0, 48.0f0, 32.0f0, 6.0f0, 8.0f0, 0.0f0, true), Fill(rgba(0, 200, 255, 120)))
    draw!(list_with_unimpl, _GG.BackdropBlur(4.0f0, 4.0f0, 48.0f0, 32.0f0, 6.0f0, 16.0f0, 0.02f0, 1.0f0, 0xb0, 0x00, false), Fill(rgba(20, 30, 60, 120)))
    _GG.set_rounded_clip!(list_with_unimpl, 4.0f0, 4.0f0, 20.0f0, 20.0f0, 4.0f0)

    fb_a = Framebuffer(w, h); clear!(fb_a, rgba(10, 15, 25))
    fb_b = Framebuffer(w, h); clear!(fb_b, rgba(10, 15, 25))
    execute!(fb_a, list_live, atlas)
    execute!(fb_b, list_with_unimpl, atlas)
    @test fb_a.pixels == fb_b.pixels

    work = TileWork(fb_a; ntiles = 4)
    execute_tiled!(fb_a, list_live, atlas, work)
    @test (@allocated execute!(fb_a, list_live, atlas)) == 0
    if Threads.nthreads() == 1
        @test (@allocated execute_tiled!(fb_a, list_live, atlas, work)) == 0
    end

    list_with_unimpl_gl = DrawList(32)
    draw!(list_with_unimpl_gl, RoundedRect(4.0f0, 4.0f0, 48.0f0, 32.0f0, 6.0f0),
          _GG.GradientFill(rgba(200, 60, 80, 220), rgba(40, 120, 220, 180), Float32(pi / 4), true))
    draw!(list_with_unimpl_gl, RoundedRect(4.0f0, 4.0f0, 48.0f0, 32.0f0, 6.0f0),
          _GG.GradientStroke(rgba(255, 255, 255, 118), rgba(255, 255, 255, 10), 1.5f0, Float32(pi / 4)))
    draw!(list_with_unimpl_gl, _GG.BackdropBlur(4.0f0, 4.0f0, 48.0f0, 32.0f0, 6.0f0, 16.0f0, 0.02f0, 1.0f0, 0xb0, 0x00, false), Fill(rgba(20, 30, 60, 120)))
    _GG.set_rounded_clip!(list_with_unimpl_gl, 4.0f0, 4.0f0, 20.0f0, 20.0f0, 4.0f0)

    mesh_a = MeshBuffer(); mesh_b = MeshBuffer()
    tessellate!(mesh_a, list_live, atlas, Int32(w), Int32(h))
    tessellate!(mesh_b, list_with_unimpl_gl, atlas, Int32(w), Int32(h))
    @test mesh_a.vcount == mesh_b.vcount && mesh_a.icount == mesh_b.icount && mesh_a.bcount == mesh_b.bcount
    @test mesh_a.vertices[1:Int(mesh_a.vcount)] == mesh_b.vertices[1:Int(mesh_b.vcount)]
    @test (@allocated tessellate!(mesh_a, list_live, atlas, Int32(w), Int32(h))) == 0
    tessellate!(mesh_a, list_live, atlas, Int32(w), Int32(h), 1.5f0, 1.5f0)
    @test (@allocated tessellate!(mesh_a, list_live, atlas, Int32(w), Int32(h), 1.5f0, 1.5f0)) == 0

    if isdefined(Main, :assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(_GG._rasterize_gradient_fill!,
            (Framebuffer, Float32, Float32, Float32, Float32, Float32, ColorRGBA, ColorRGBA, UInt8, Bool))
        assert_zero_dynamic_dispatch(_GG._rasterize_gradient_stroke!,
            (Framebuffer, Float32, Float32, Float32, Float32, Float32, Float32, ColorRGBA, ColorRGBA, UInt8, Bool))
        assert_zero_dynamic_dispatch(_GG._tess_fill_gradient_rect!,
            (MeshBuffer, Float32, Float32, Float32, Float32, Float32, ColorRGBA, ColorRGBA, UInt8, Float32, Float32))
        assert_zero_dynamic_dispatch(_GG._tess_stroke_gradient_rounded_rect!,
            (MeshBuffer, Float32, Float32, Float32, Float32, Float32, Float32, ColorRGBA, ColorRGBA, UInt8, Float32, Float32))
        assert_zero_dynamic_dispatch(execute_tiled!, (Framebuffer, DrawList, SDFFontAtlas, TileWork))
    end
end
