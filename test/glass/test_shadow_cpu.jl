# Glassmorphism CPU/Tiled analytic SDF shadow & glow tests (ADR-0015 D3/D7, #54, PR 05).
#
# Everything stays unexported until PR 08, accessed via Strata.X.

const _GS = Strata

@inline _gs_px(fb::Framebuffer, x::Int, y::Int)::UInt32 = fb.pixels[y * Int(fb.width) + x + 1]
@inline _gs_r(p::UInt32)::Int = Int((p >> 16) & 0xff)
@inline _gs_g(p::UInt32)::Int = Int((p >> 8) & 0xff)
@inline _gs_b(p::UInt32)::Int = Int(p & 0xff)
@inline _gs_a(p::UInt32)::Int = Int((p >> 24) & 0xff)

@testset "Glass shadow/glow: visibility, isbits and struct sizes" begin
    @test sizeof(DrawCommand) == 36
    @test sizeof(Vertex) == 24
    @test isbitstype(_GS.DropShadow)
    @test isbitstype(_GS.GlowRect)

    exported = Set(names(Strata))
    for s in (:_GLASS_SQRT2, :_glass_erf_approx, :_glass_erfc_approx,
              :_glass_rounded_box_sdf, :_shadow_coverage, :_shadow_knockout,
              :_clamp_i32_floor_inf, :_clamp_i32_ceil_inf, :_rasterize_shadow!)
        @test !(s in exported)
        @test isdefined(Strata, s)
    end
end

@testset "Glass shadow/glow: erf approximation and coverage math" begin
    # Reference values for Abramowitz & Stegun 7.1.27 rational erf approximation (Float64 exact)
    # and true mathematical erf values (A&S 7.1.27 bound <= 5e-4).
    as_ref = (
        ( 0.0f0,  0.0),
        ( 0.5f0,  0.5206248273172134),
        (-0.5f0, -0.5206248273172134),
        ( 1.0f0,  0.8426926633921895),
        (-1.0f0, -0.8426926633921895),
        ( 2.0f0,  0.9948661386125753),
        (-2.0f0, -0.9948661386125753),
        ( 4.0f0,  0.9999977631150125),
        (-4.0f0, -0.9999977631150125),
    )
    true_erf_ref = (
        ( 0.0f0,  0.0),
        ( 0.5f0,  0.5204998778130465),
        (-0.5f0, -0.5204998778130465),
        ( 1.0f0,  0.8427007929497149),
        (-1.0f0, -0.8427007929497149),
        ( 2.0f0,  0.9953222650189527),
        (-2.0f0, -0.9953222650189527),
        ( 4.0f0,  0.9999999845827421),
        (-4.0f0, -0.9999999845827421),
    )
    for (x, ref) in as_ref
        v = _GS._glass_erf_approx(x)
        @test v isa Float32
        @test abs(Float64(v) - ref) <= 2.0e-7
        @test _GS._glass_erfc_approx(x) == 1.0f0 - v
    end
    for (x, ref) in true_erf_ref
        @test abs(Float64(_GS._glass_erf_approx(x)) - ref) <= 5.0e-4
    end

    @test _GS._glass_erf_approx(0.0f0) === 0.0f0
    @test _GS._glass_erfc_approx(0.0f0) === 1.0f0
    @test _GS._glass_erf_approx(Inf32) === 1.0f0
    @test _GS._glass_erf_approx(-Inf32) === -1.0f0
    for x in (0.25f0, 0.75f0, 1.5f0, 3.0f0)
        @test _GS._glass_erf_approx(-x) == -_GS._glass_erf_approx(x)
    end
    xs = Float32[-4.0 + 0.1 * i for i in 0:80]
    @test all(i -> _GS._glass_erf_approx(xs[i]) <= _GS._glass_erf_approx(xs[i + 1]), 1:length(xs)-1)

    # Coverage = 0.5 exactly at d = 0 for all sigma
    for sig in (0.0f0, 1.0f-3, 0.5f0, 4.0f0, 25.0f0, Inf32)
        @test _GS._shadow_coverage(0.0f0, sig) === 0.5f0
    end
    # Strict monotonicity across the transition band
    for d in -12:11
        @test _GS._shadow_coverage(Float32(d), 4.0f0) > _GS._shadow_coverage(Float32(d + 1), 4.0f0)
    end
    @test _GS._shadow_coverage(NaN32, 4.0f0) === 0.0f0
    @test _GS._shadow_coverage(-1.0f6, 4.0f0) === 1.0f0
    @test _GS._shadow_coverage(1.0f6, 4.0f0) === 0.0f0

    # Rounded-box SDF spot checks
    @test _GS._glass_rounded_box_sdf(20.0f0, 20.0f0, 20.0f0, 20.0f0, 10.0f0, 10.0f0, 0.0f0) === -10.0f0
    @test _GS._glass_rounded_box_sdf(30.0f0, 20.0f0, 20.0f0, 20.0f0, 10.0f0, 10.0f0, 0.0f0) === 0.0f0
    @test _GS._glass_rounded_box_sdf(33.0f0, 34.0f0, 20.0f0, 20.0f0, 10.0f0, 10.0f0, 0.0f0) ≈ 5.0f0
    @test _GS._glass_rounded_box_sdf(30.0f0, 30.0f0, 20.0f0, 20.0f0, 10.0f0, 10.0f0, 4.0f0) > 0.0f0
end

@testset "Glass shadow/glow: spread sign, offset sign, radius clamp" begin
    bg = rgba(240, 240, 240)
    list = DrawList(8)

    # Spread sign: positive spread expands, negative spread shrinks
    fb_neg = Framebuffer(64, 64); clear!(fb_neg, bg)
    fb_zero = Framebuffer(64, 64); clear!(fb_zero, bg)
    fb_pos = Framebuffer(64, 64); clear!(fb_pos, bg)
    for (fb, sp) in ((fb_neg, -4.0f0), (fb_zero, 0.0f0), (fb_pos, 4.0f0))
        reset!(list)
        draw!(list, _GS.DropShadow(16.0f0, 16.0f0, 32.0f0, 32.0f0, 6.0f0, 8.0f0, sp, 0.0f0, 0.0f0, false),
              Fill(rgba(0, 0, 0, 200)))
        execute!(fb, list)
    end
    # Sample outside caster edge (x=51, y=32): pos darker than zero, zero darker than neg
    @test _gs_r(_gs_px(fb_pos, 51, 32)) < _gs_r(_gs_px(fb_zero, 51, 32))
    @test _gs_r(_gs_px(fb_zero, 51, 32)) < _gs_r(_gs_px(fb_neg, 51, 32))

    # Over-negative spread collapses safely without writing any pixels
    fb_collapse = Framebuffer(64, 64); clear!(fb_collapse, bg)
    reset!(list)
    draw!(list, _GS.DropShadow(16.0f0, 16.0f0, 20.0f0, 20.0f0, 4.0f0, 8.0f0, -10.0f0, 0.0f0, 0.0f0, false),
          Fill(rgba(0, 0, 0, 200)))
    draw!(list, _GS.DropShadow(16.0f0, 16.0f0, 20.0f0, 20.0f0, 4.0f0, 8.0f0, -15.0f0, 0.0f0, 0.0f0, false),
          Fill(rgba(0, 0, 0, 200)))
    execute!(fb_collapse, list)
    @test all(==(bg.argb), fb_collapse.pixels)

    # Offset sign: negative dx/dy shifts top-left, positive shifts bottom-right
    fb_tl = Framebuffer(64, 64); clear!(fb_tl, bg)
    fb_br = Framebuffer(64, 64); clear!(fb_br, bg)
    reset!(list)
    draw!(list, _GS.DropShadow(20.0f0, 20.0f0, 24.0f0, 24.0f0, 4.0f0, 6.0f0, 0.0f0, -6.0f0, -8.0f0, false),
          Fill(rgba(0, 0, 0, 200)))
    execute!(fb_tl, list)
    reset!(list)
    draw!(list, _GS.DropShadow(20.0f0, 20.0f0, 24.0f0, 24.0f0, 4.0f0, 6.0f0, 0.0f0, 6.0f0, 8.0f0, false),
          Fill(rgba(0, 0, 0, 200)))
    execute!(fb_br, list)
    @test _gs_r(_gs_px(fb_tl, 15, 13)) < _gs_r(_gs_px(fb_tl, 48, 50))
    @test _gs_r(_gs_px(fb_br, 48, 50)) < _gs_r(_gs_px(fb_br, 15, 13))
    @test _gs_r(_gs_px(fb_tl, 18, 16)) < 120 && _gs_r(_gs_px(fb_br, 45, 47)) < 120

    # Radius clamp: r > min(h.x, h.y) clamps identically to r = min(h.x, h.y); r + s < 0 clamps to 0
    fb_r_max = Framebuffer(64, 64); clear!(fb_r_max, bg)
    fb_r_over = Framebuffer(64, 64); clear!(fb_r_over, bg)
    reset!(list)
    draw!(list, _GS.DropShadow(16.0f0, 16.0f0, 32.0f0, 24.0f0, 12.0f0, 6.0f0, 0.0f0, 0.0f0, 0.0f0, false),
          Fill(rgba(0, 0, 0, 180)))
    execute!(fb_r_max, list)
    reset!(list)
    draw!(list, _GS.DropShadow(16.0f0, 16.0f0, 32.0f0, 24.0f0, 500.0f0, 6.0f0, 0.0f0, 0.0f0, 0.0f0, false),
          Fill(rgba(0, 0, 0, 180)))
    execute!(fb_r_over, list)
    @test fb_r_max.pixels == fb_r_over.pixels

    fb_rs_zero = Framebuffer(64, 64); clear!(fb_rs_zero, bg)
    fb_rs_neg = Framebuffer(64, 64); clear!(fb_rs_neg, bg)
    reset!(list)
    draw!(list, _GS.DropShadow(16.0f0, 16.0f0, 32.0f0, 32.0f0, 0.0f0, 6.0f0, -4.0f0, 0.0f0, 0.0f0, false),
          Fill(rgba(0, 0, 0, 180)))
    execute!(fb_rs_zero, list)
    reset!(list)
    draw!(list, _GS.DropShadow(16.0f0, 16.0f0, 32.0f0, 32.0f0, 2.0f0, 6.0f0, -4.0f0, 0.0f0, 0.0f0, false),
          Fill(rgba(0, 0, 0, 180)))
    execute!(fb_rs_neg, list)
    @test fb_rs_zero.pixels == fb_rs_neg.pixels
end

@testset "Glass shadow/glow: knockout, glow==shadow(0,0), bbox and scissor" begin
    bg = rgba(220, 230, 240)
    list = DrawList(16)

    # Knockout leaves caster interior untouched even under a translucent card
    fb_ko = Framebuffer(80, 80); clear!(fb_ko, bg)
    fb_noko = Framebuffer(80, 80); clear!(fb_noko, bg)
    reset!(list)
    draw!(list, _GS.DropShadow(20.0f0, 20.0f0, 40.0f0, 40.0f0, 8.0f0, 12.0f0, 2.0f0, 4.0f0, 6.0f0, true),
          Fill(rgba(0, 0, 0, 200)))
    execute!(fb_ko, list)
    reset!(list)
    draw!(list, _GS.DropShadow(20.0f0, 20.0f0, 40.0f0, 40.0f0, 8.0f0, 12.0f0, 2.0f0, 4.0f0, 6.0f0, false),
          Fill(rgba(0, 0, 0, 200)))
    execute!(fb_noko, list)

    # Every interior pixel (away from 1px AA edge) is untouched with knockout=true, darkened with false
    for py in 24:55, px in 24:55
        @test _gs_px(fb_ko, px, py) == bg.argb
        @test _gs_r(_gs_px(fb_noko, px, py)) < _gs_r(bg.argb) - 40
    end
    # Outside the caster (e.g. bottom-right shadow), knockout=true still draws the shadow
    @test _gs_r(_gs_px(fb_ko, 64, 65)) < _gs_r(bg.argb) - 20

    # Under a translucent card, knockout prevents darkening the card interior
    fb_card_ko = Framebuffer(80, 80); clear!(fb_card_ko, bg)
    fb_card_only = Framebuffer(80, 80); clear!(fb_card_only, bg)
    reset!(list)
    draw!(list, _GS.DropShadow(20.0f0, 20.0f0, 40.0f0, 40.0f0, 8.0f0, 10.0f0, 0.0f0, 0.0f0, 4.0f0, true),
          Fill(rgba(0, 0, 0, 180)))
    draw!(list, RoundedRect(20.0f0, 20.0f0, 40.0f0, 40.0f0, 8.0f0), Fill(rgba(255, 255, 255, 90)))
    execute!(fb_card_ko, list)
    reset!(list)
    draw!(list, RoundedRect(20.0f0, 20.0f0, 40.0f0, 40.0f0, 8.0f0), Fill(rgba(255, 255, 255, 90)))
    execute!(fb_card_only, list)
    for py in 25:54, px in 25:54
        @test _gs_px(fb_card_ko, px, py) == _gs_px(fb_card_only, px, py)
    end

    # GlowRect == DropShadow with zero offset (both knockout=true and false)
    for ko in (false, true)
        fb_g = Framebuffer(64, 64); clear!(fb_g, bg)
        fb_s = Framebuffer(64, 64); clear!(fb_s, bg)
        reset!(list)
        draw!(list, _GS.GlowRect(16.0f0, 16.0f0, 32.0f0, 32.0f0, 6.0f0, 10.0f0, 2.0f0, ko),
              Fill(rgba(30, 180, 255, 190)))
        execute!(fb_g, list)
        reset!(list)
        draw!(list, _GS.DropShadow(16.0f0, 16.0f0, 32.0f0, 32.0f0, 6.0f0, 10.0f0, 2.0f0, 0.0f0, 0.0f0, ko),
              Fill(rgba(30, 180, 255, 190)))
        execute!(fb_s, list)
        @test fb_g.pixels == fb_s.pixels
    end
    # Raw CMD_GLOW_RECT ignores non-zero _pad1/_pad2
    fb_g_pad = Framebuffer(64, 64); clear!(fb_g_pad, bg)
    fb_g_ref = Framebuffer(64, 64); clear!(fb_g_ref, bg)
    reset!(list)
    push_cmd!(list, DrawCommand(16.0f0, 16.0f0, 32.0f0, 32.0f0, 10.0f0, 2.0f0, 6.0f0,
                                rgba(30, 180, 255, 190), _GS.CMD_GLOW_RECT, 0x01, 0x10, 0xf0))
    execute!(fb_g_pad, list)
    reset!(list)
    draw!(list, _GS.GlowRect(16.0f0, 16.0f0, 32.0f0, 32.0f0, 6.0f0, 10.0f0, 2.0f0, true),
          Fill(rgba(30, 180, 255, 190)))
    execute!(fb_g_ref, list)
    @test fb_g_pad.pixels == fb_g_ref.pixels

    # Bbox check: no pixels written outside (shadow box + 3*sigma + 1)
    # x=30, y=30, w=20, h=20, blur=8 -> sigma=4, pad=13, dx=2, dy=-3 => x in [19, 65), y in [14, 60)
    fb_bb = Framebuffer(96, 96); clear!(fb_bb, bg)
    reset!(list)
    draw!(list, _GS.DropShadow(30.0f0, 30.0f0, 20.0f0, 20.0f0, 4.0f0, 8.0f0, 0.0f0, 2.0f0, -3.0f0, false),
          Fill(rgba(0, 0, 0, 255)))
    execute!(fb_bb, list)
    outside_ok = true
    for py in 0:95, px in 0:95
        if px < 19 || px >= 65 || py < 14 || py >= 60
            outside_ok &= (_gs_px(fb_bb, px, py) == bg.argb)
        end
    end
    @test outside_ok

    # Active scissor clip: outside clip untouched, inside clip matches unclipped output
    fb_unclipped = Framebuffer(80, 80); clear!(fb_unclipped, bg)
    fb_clipped = Framebuffer(80, 80); clear!(fb_clipped, bg)
    reset!(list)
    draw!(list, _GS.DropShadow(16.0f0, 16.0f0, 40.0f0, 40.0f0, 6.0f0, 12.0f0, 2.0f0, 4.0f0, 4.0f0, true),
          Fill(rgba(0, 0, 0, 200)))
    execute!(fb_unclipped, list)
    reset!(list)
    set_clip!(list, 20.0f0, 24.0f0, 36.0f0, 32.0f0)
    draw!(list, _GS.DropShadow(16.0f0, 16.0f0, 40.0f0, 40.0f0, 6.0f0, 12.0f0, 2.0f0, 4.0f0, 4.0f0, true),
          Fill(rgba(0, 0, 0, 200)))
    reset_clip!(list)
    execute!(fb_clipped, list)
    clip_ok = true
    for py in 0:79, px in 0:79
        if 20 <= px < 56 && 24 <= py < 56
            clip_ok &= (_gs_px(fb_clipped, px, py) == _gs_px(fb_unclipped, px, py))
        else
            clip_ok &= (_gs_px(fb_clipped, px, py) == bg.argb)
        end
    end
    @test clip_ok
end

@testset "Glass shadow/glow: zero/huge blur, degenerate/NaN/Inf, direct reference parity" begin
    bg = rgba(30, 40, 50)
    list = DrawList(16)
    atlas = empty_sdf_atlas()

    # Zero blur renders crisp box edge
    fb_z = Framebuffer(48, 48); clear!(fb_z, bg)
    draw!(list, _GS.DropShadow(12.0f0, 12.0f0, 24.0f0, 24.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, false),
          Fill(rgba(255, 255, 255, 255)))
    execute!(fb_z, list, atlas)
    @test _gs_px(fb_z, 24, 24) == 0xffffffff
    @test _gs_px(fb_z, 10, 24) == bg.argb

    # Huge blur (including 1.0f38 where 3*sigma+1 -> +Inf32) renders smoothly and matches Tiled
    for b in (500.0f0, 1.0f38)
        fb_h_cpu = Framebuffer(64, 64); clear!(fb_h_cpu, bg)
        fb_h_til = Framebuffer(64, 64); clear!(fb_h_til, bg)
        reset!(list)
        draw!(list, _GS.DropShadow(20.0f0, 20.0f0, 24.0f0, 24.0f0, 4.0f0, b, 0.0f0, 0.0f0, 0.0f0, false),
              Fill(rgba(0, 0, 0, 200)))
        execute!(fb_h_cpu, list, atlas)
        work = TileWork(fb_h_til; ntiles = 4)
        execute_tiled!(fb_h_til, list, atlas, work)
        @test fb_h_cpu.pixels == fb_h_til.pixels
        @test _gs_px(fb_h_cpu, 0, 0) != bg.argb
    end

    # Degenerate / NaN / Inf / overflowing inputs write 0 pixels without error on CPU and Tiled
    fb_bad_cpu = Framebuffer(48, 48); clear!(fb_bad_cpu, bg)
    fb_bad_til = Framebuffer(48, 48); clear!(fb_bad_til, bg)
    reset!(list)
    draw!(list, _GS.DropShadow(4.0f0, 4.0f0, 0.0f0, 10.0f0, 2.0f0, 8.0f0, 0.0f0, 0.0f0, 0.0f0, false), Fill(rgba(0, 0, 0, 200)))
    draw!(list, _GS.DropShadow(4.0f0, 4.0f0, 10.0f0, -1.0f0, 2.0f0, 8.0f0, 0.0f0, 0.0f0, 0.0f0, false), Fill(rgba(0, 0, 0, 200)))
    draw!(list, _GS.DropShadow(4.0f0, 4.0f0, 10.0f0, 10.0f0, 2.0f0, 8.0f0, 0.0f0, 0.0f0, 0.0f0, false), Fill(rgba(0, 0, 0, 0)))
    draw!(list, _GS.DropShadow(NaN32, 4.0f0, 10.0f0, 10.0f0, NaN32, Inf32, NaN32, Inf32, -Inf32, true), Fill(rgba(0, 0, 0, 200)))
    draw!(list, _GS.GlowRect(Inf32, 4.0f0, 10.0f0, 10.0f0, -3.0f0, -5.0f0, Inf32, false), Fill(rgba(0, 0, 0, 200)))
    push_cmd!(list, DrawCommand(2.0f38, 2.0f38, 2.0f38, 2.0f38, 8.0f0, 0.0f0, 2.0f0,
                                rgba(0, 0, 0, 200), _GS.CMD_DROP_SHADOW, 0x01, 0x00, 0x00))
    push_cmd!(list, DrawCommand(10.0f0, Inf32, 10.0f0, 10.0f0, 8.0f0, NaN32, Inf32,
                                rgba(0, 0, 0, 200), _GS.CMD_GLOW_RECT, 0x00, 0x00, 0x00))
    execute!(fb_bad_cpu, list, atlas)
    execute_tiled!(fb_bad_til, list, atlas, TileWork(fb_bad_til; ntiles = 4))
    @test all(==(bg.argb), fb_bad_cpu.pixels)
    @test fb_bad_cpu.pixels == fb_bad_til.pixels

    # Direct reference formula parity (pixel-for-pixel match)
    fb_ref = Framebuffer(48, 48); clear!(fb_ref, bg)
    reset!(list)
    sh_col = rgba(15, 25, 45, 190)
    draw!(list, _GS.DropShadow(12.0f0, 10.0f0, 20.0f0, 18.0f0, 5.0f0, 10.0f0, 1.5f0, 3.0f0, -2.0f0, true), Fill(sh_col))
    execute!(fb_ref, list, atlas)
    ref_ok = true
    for py_i in 0:47, px_i in 0:47
        px = Float32(px_i) + 0.5f0
        py = Float32(py_i) + 0.5f0
        knock = _GS._shadow_knockout(px, py, 22.0f0, 19.0f0, 10.0f0, 9.0f0, 5.0f0)
        d = _GS._glass_rounded_box_sdf(px, py, 25.0f0, 17.0f0, 11.5f0, 10.5f0, 6.5f0)
        cov = _GS._shadow_coverage(d, 5.0f0)
        eff_a = _GS._quant_u8(Float32(color_a(sh_col)) * cov * knock + _GS._glass_dither(px_i, py_i))
        expected = eff_a > 0x00000000 ? _GS.blend_argb(bg.argb | 0xff000000, sh_col.argb, eff_a) : (bg.argb | 0xff000000)
        ref_ok &= (_gs_px(fb_ref, px_i, py_i) == expected)
    end
    @test ref_ok
end

function _gs_build_parity_scene!(list::DrawList)::Nothing
    reset!(list)
    draw!(list, _GS.DropShadow(10.0f0, 10.0f0, 44.0f0, 30.0f0, 8.0f0, 14.0f0, 2.0f0, 4.0f0, 6.0f0, true),
          Fill(rgba(0, 0, 0, 160)))
    draw!(list, RoundedRect(10.0f0, 10.0f0, 44.0f0, 30.0f0, 8.0f0),
          _GS.GradientFill(rgba(255, 255, 255, 70), rgba(255, 255, 255, 25), Float32(pi / 4), true))
    draw!(list, _GS.DropShadow(72.0f0, 14.0f0, 36.0f0, 26.0f0, 6.0f0, 10.0f0, -2.0f0, -5.0f0, -4.0f0, false),
          Fill(rgba(10, 15, 30, 180)))
    draw!(list, _GS.GlowRect(18.0f0, 56.0f0, 48.0f0, 24.0f0, 6.0f0, 12.0f0, 1.0f0, true),
          Fill(rgba(56, 189, 248, 170)))
    set_clip!(list, 80.0f0, 48.0f0, 64.0f0, 42.0f0)
    draw!(list, _GS.DropShadow(76.0f0, 52.0f0, 56.0f0, 34.0f0, 8.0f0, 16.0f0, 2.0f0, 3.0f0, 4.0f0, true),
          Fill(rgba(0, 0, 0, 190)))
    reset_clip!(list)
    return nothing
end

@testset "Glass shadow/glow: CPU vs Tiled byte-identical parity, 0 B/frame, static dispatch" begin
    w, h = 160, 100
    bg = rgba(14, 20, 36)
    atlas = empty_sdf_atlas()
    list = DrawList(32)
    _gs_build_parity_scene!(list)

    fb_cpu = Framebuffer(w, h); clear!(fb_cpu, bg)
    execute!(fb_cpu, list, atlas)

    for nt in (1, 2, 3, 4, 7, 8, 16, 48)
        fb_t = Framebuffer(w, h); clear!(fb_t, bg)
        work = TileWork(fb_t; ntiles = nt)
        execute_tiled!(fb_t, list, atlas, work)
        @test fb_t.pixels == fb_cpu.pixels
    end

    # 0 B/frame steady-state allocation
    @test (@allocated execute!(fb_cpu, list, atlas)) == 0
    work_alloc = TileWork(fb_cpu; ntiles = 4)
    execute_tiled!(fb_cpu, list, atlas, work_alloc)
    if Threads.nthreads() == 1
        @test (@allocated execute_tiled!(fb_cpu, list, atlas, work_alloc)) == 0
    end

    if isdefined(Main, :assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(_GS._glass_erf_approx, (Float32,))
        assert_zero_dynamic_dispatch(_GS._glass_erfc_approx, (Float32,))
        assert_zero_dynamic_dispatch(_GS._glass_rounded_box_sdf,
            (Float32, Float32, Float32, Float32, Float32, Float32, Float32))
        assert_zero_dynamic_dispatch(_GS._shadow_coverage, (Float32, Float32))
        assert_zero_dynamic_dispatch(_GS._shadow_knockout,
            (Float32, Float32, Float32, Float32, Float32, Float32, Float32))
        assert_zero_dynamic_dispatch(_GS._rasterize_shadow!,
            (Framebuffer, Float32, Float32, Float32, Float32, Float32, Float32, Float32, Float32, Float32, ColorRGBA, Bool))
        assert_zero_dynamic_dispatch(rasterize!, (Framebuffer, _GS.DropShadow, Fill))
        assert_zero_dynamic_dispatch(rasterize!, (Framebuffer, _GS.GlowRect, Fill))
        assert_zero_dynamic_dispatch(execute!, (Framebuffer, DrawList, SDFFontAtlas))
        assert_zero_dynamic_dispatch(execute_tiled!, (Framebuffer, DrawList, SDFFontAtlas, TileWork))
    end
end

function _gs_frame_metrics(pixels::Vector{UInt32}, w::Int, h::Int, bg_argb::UInt32)
    hash = UInt64(0xcbf29ce484222325)
    prime = UInt64(0x100000001b3)
    non_bg = Int64(0)
    sum_r = UInt64(0)
    sum_g = UInt64(0)
    sum_b = UInt64(0)
    @inbounds for px in pixels
        if px != bg_argb
            non_bg += 1
        end
        sum_r += UInt64((px >> 16) & 0xff)
        sum_g += UInt64((px >> 8) & 0xff)
        sum_b += UInt64(px & 0xff)
        for shift in (0, 8, 16, 24)
            hash = xor(hash, UInt64((px >> shift) & 0xff)) * prime
        end
    end
    return (
        width = w,
        height = h,
        fnv1a64 = "0x" * string(hash; base = 16, pad = 16),
        non_bg = non_bg,
        sum_r = sum_r,
        sum_g = sum_g,
        sum_b = sum_b,
    )
end

@testset "Glass shadow/glow: golden checksum regression" begin
    golden_path = joinpath(@__DIR__, "..", "golden", "glass_shadow_v1.txt")
    @test isfile(golden_path)
    w, h = 160, 100
    bg = rgba(14, 20, 36)
    bg_argb = bg.argb | 0xff000000
    atlas = empty_sdf_atlas()
    list = DrawList(32)
    _gs_build_parity_scene!(list)

    fb_cpu = Framebuffer(w, h); clear!(fb_cpu, bg)
    execute!(fb_cpu, list, atlas)
    fb_til = Framebuffer(w, h); clear!(fb_til, bg)
    execute_tiled!(fb_til, list, atlas, TileWork(fb_til; ntiles = 4))
    @test fb_cpu.pixels == fb_til.pixels

    m = _gs_frame_metrics(fb_cpu.pixels, w, h, bg_argb)
    expected = Dict{String, String}()
    for line in eachline(golden_path)
        parts = split(strip(line), '='; limit = 2)
        if length(parts) == 2
            expected[String(parts[1])] = String(parts[2])
        end
    end
    @test expected["width"] == string(m.width)
    @test expected["height"] == string(m.height)
    @test expected["fnv1a64"] == m.fnv1a64
    @test expected["non_bg"] == string(m.non_bg)
    @test expected["sum_r"] == string(m.sum_r)
    @test expected["sum_g"] == string(m.sum_g)
    @test expected["sum_b"] == string(m.sum_b)
end
