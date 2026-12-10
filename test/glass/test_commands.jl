# Glassmorphism command encoding tests (ADR-0015, tracking issue #54, PR 02).
#
# The glass primitives are unexported until PR 08, so everything here goes through the Strata module.

const _G = Strata

function _glass_last(list::DrawList)::DrawCommand
    return list.commands[Int(list.count)]
end

function _glass_emit_unimplemented!(list::DrawList)::Nothing
    draw!(list, _G.BackdropBlur(10.0f0, 12.0f0, 40.0f0, 24.0f0, 6.0f0, 16.0f0, 0.02f0, 1.0f0, 0xb0, 0x00, false), Fill(rgba(18, 22, 58, 90)))
    _G.set_rounded_clip!(list, 10.0f0, 12.0f0, 40.0f0, 24.0f0, 6.0f0)
    return nothing
end

function _glass_emit_all!(list::DrawList)::Nothing
    rr = RoundedRect(10.0f0, 12.0f0, 40.0f0, 24.0f0, 6.0f0)
    draw!(list, rr, _G.GradientFill(rgba(255, 0, 0, 200), rgba(0, 0, 255, 100), 1.5707964f0, true))
    draw!(list, rr, _G.GradientStroke(rgba(255, 255, 255, 120), rgba(255, 255, 255, 10), 1.0f0, 0.7853982f0))
    draw!(list, _G.DropShadow(10.0f0, 12.0f0, 40.0f0, 24.0f0, 6.0f0, 12.0f0, 2.0f0, 0.0f0, 4.0f0, true), Fill(rgba(0, 0, 0, 90)))
    draw!(list, _G.GlowRect(10.0f0, 12.0f0, 40.0f0, 24.0f0, 6.0f0, 8.0f0, 0.0f0, true), Fill(rgba(0, 188, 212, 120)))
    _glass_emit_unimplemented!(list)
    return nothing
end

function _glass_emit_base!(list::DrawList)::Nothing
    draw!(list, Rect(2.0f0, 2.0f0, 20.0f0, 20.0f0), Fill(rgba(220, 60, 60)))
    draw!(list, RoundedRect(30.0f0, 4.0f0, 28.0f0, 18.0f0, 5.0f0), Fill(rgba(40, 180, 110, 200)))
    set_clip!(list, 4.0f0, 24.0f0, 50.0f0, 20.0f0)
    draw!(list, Circle(30.0f0, 34.0f0, 14.0f0), Fill(rgba(56, 189, 248)))
    draw!(list, RoundedRect(8.0f0, 26.0f0, 44.0f0, 16.0f0, 4.0f0), Stroke(rgba(250, 204, 21), 2.0f0))
    reset_clip!(list)
    return nothing
end

# Same scene as _glass_emit_base!, with unimplemented glass commands (0x14-0x15) inserted
# between the real commands (including while a scissor clip is active).
function _glass_emit_mixed!(list::DrawList)::Nothing
    _glass_emit_unimplemented!(list)
    draw!(list, Rect(2.0f0, 2.0f0, 20.0f0, 20.0f0), Fill(rgba(220, 60, 60)))
    _glass_emit_unimplemented!(list)
    draw!(list, RoundedRect(30.0f0, 4.0f0, 28.0f0, 18.0f0, 5.0f0), Fill(rgba(40, 180, 110, 200)))
    set_clip!(list, 4.0f0, 24.0f0, 50.0f0, 20.0f0)
    _glass_emit_unimplemented!(list)
    draw!(list, Circle(30.0f0, 34.0f0, 14.0f0), Fill(rgba(56, 189, 248)))
    draw!(list, RoundedRect(8.0f0, 26.0f0, 44.0f0, 16.0f0, 4.0f0), Stroke(rgba(250, 204, 21), 2.0f0))
    reset_clip!(list)
    _glass_emit_unimplemented!(list)
    return nothing
end

function _glass_alloc_probe!(list::DrawList)::Nothing
    reset!(list)
    _glass_emit_all!(list)
    return nothing
end

@testset "Glass commands: layout, kinds and visibility" begin
    @test sizeof(DrawCommand) == 36
    @test sizeof(Vertex) == 24
    @test isbitstype(DrawCommand)
    for T in (_G.GradientFill, _G.GradientStroke, _G.DropShadow, _G.GlowRect, _G.BackdropBlur, _G.RoundedClip)
        @test isbitstype(T)
    end

    new_kinds = (_G.CMD_FILL_GRADIENT_RECT, _G.CMD_STROKE_GRADIENT_ROUNDED_RECT, _G.CMD_DROP_SHADOW,
                 _G.CMD_GLOW_RECT, _G.CMD_BLUR_BACKDROP, _G.CMD_SET_ROUNDED_CLIP)
    @test UInt8[Integer(k) for k in new_kinds] == UInt8[0x10, 0x11, 0x12, 0x13, 0x14, 0x15]
    @test Integer(CMD_SPRITE_QUAD) == 0x0f
    @test length(unique(Integer.(instances(CmdKind)))) == length(instances(CmdKind))

    # Unexported until the public API lands (PR 08).
    exported = Set(names(Strata))
    for s in (:GradientFill, :GradientStroke, :DropShadow, :GlowRect, :BackdropBlur, :RoundedClip,
              :set_rounded_clip!, :CMD_FILL_GRADIENT_RECT, :CMD_STROKE_GRADIENT_ROUNDED_RECT,
              :CMD_DROP_SHADOW, :CMD_GLOW_RECT, :CMD_BLUR_BACKDROP, :CMD_SET_ROUNDED_CLIP)
        @test !(s in exported)
        @test isdefined(Strata, s)
    end
end

@testset "Glass commands: gradient fill and stroke encoding" begin
    list = DrawList(8)
    rr = RoundedRect(1.0f0, 2.0f0, 30.0f0, 40.0f0, 6.0f0)
    c0 = rgba(255, 0, 0, 200)
    c1 = rgba(0, 0, 255, 100)

    draw!(list, rr, _G.GradientFill(c0, c1, 1.5707964f0, true))
    c = _glass_last(list)
    @test c.kind == _G.CMD_FILL_GRADIENT_RECT
    @test (c.p0, c.p1, c.p2, c.p3) == (1.0f0, 2.0f0, 30.0f0, 40.0f0)
    @test c.p4 == 6.0f0
    @test c.color == c0
    @test _G._f32_to_color(c.p5) == c1
    @test c.extra == 0x40
    @test c._pad1 == _G.GLASS_FLAG_DITHER
    @test c._pad2 == 0x00
    @test c.aux == 0.0f0

    draw!(list, rr, _G.GradientFill(c0, c1, 0.0f0, false))
    c = _glass_last(list)
    @test c.extra == 0x00 && c._pad1 == 0x00

    draw!(list, rr, _G.GradientFill(c0, c1))
    c = _glass_last(list)
    @test c.extra == 0x00 && c._pad1 == _G.GLASS_FLAG_DITHER

    draw!(list, rr, _G.GradientStroke(c0, c1, 1.5f0, 0.7853982f0))
    c = _glass_last(list)
    @test c.kind == _G.CMD_STROKE_GRADIENT_ROUNDED_RECT
    @test c.p4 == 6.0f0
    @test c.aux == 1.5f0
    @test c.color == c0
    @test _G._f32_to_color(c.p5) == c1
    @test c.extra == 0x20

    # Hostile magnitudes never reach a backend loop bound.
    draw!(list, RoundedRect(0.0f0, 0.0f0, 10.0f0, 10.0f0, NaN32), _G.GradientStroke(c0, c1, -3.0f0, NaN32))
    c = _glass_last(list)
    @test c.p4 == 0.0f0 && c.aux == 0.0f0 && c.extra == 0x00
    draw!(list, RoundedRect(0.0f0, 0.0f0, 10.0f0, 10.0f0, Inf32), _G.GradientFill(c0, c1, Inf32, true))
    c = _glass_last(list)
    @test c.p4 == 0.0f0 && c.extra == 0x00
end

@testset "Glass commands: shadow, glow, blur and rounded clip encoding" begin
    list = DrawList(8)
    col = rgba(0, 0, 0, 90)

    draw!(list, _G.DropShadow(5.0f0, 6.0f0, 70.0f0, 30.0f0, 8.0f0, 12.0f0, -2.0f0, -5.4f0, 300.0f0, true), Fill(col))
    c = _glass_last(list)
    @test c.kind == _G.CMD_DROP_SHADOW
    @test (c.p0, c.p1, c.p2, c.p3) == (5.0f0, 6.0f0, 70.0f0, 30.0f0)
    @test c.p4 == 12.0f0 && c.p5 == -2.0f0 && c.aux == 8.0f0
    @test c.color == col
    @test c.extra == _G.GLASS_FLAG_KNOCKOUT
    @test _G._unpack_i8_px(c._pad1) == -5.0f0
    @test _G._unpack_i8_px(c._pad2) == 127.0f0

    draw!(list, _G.DropShadow(0.0f0, 0.0f0, 1.0f0, 1.0f0, NaN32, -4.0f0, NaN32, NaN32, -1000.0f0, false), Fill(col))
    c = _glass_last(list)
    @test c.aux == 0.0f0 && c.p4 == 0.0f0 && c.p5 == 0.0f0
    @test c.extra == 0x00 && c._pad1 == 0x00
    @test _G._unpack_i8_px(c._pad2) == -128.0f0

    draw!(list, _G.GlowRect(1.0f0, 2.0f0, 3.0f0, 4.0f0, 2.0f0, 9.0f0, 1.0f0, false), Fill(col))
    c = _glass_last(list)
    @test c.kind == _G.CMD_GLOW_RECT
    @test c.p4 == 9.0f0 && c.p5 == 1.0f0 && c.aux == 2.0f0
    @test c.extra == 0x00 && c._pad1 == 0x00 && c._pad2 == 0x00

    draw!(list, _G.BackdropBlur(1.0f0, 2.0f0, 3.0f0, 4.0f0, 5.0f0, 16.0f0, 0.02f0, 1.0f0, 0xb0, 0x02, true), Fill(col))
    c = _glass_last(list)
    @test c.kind == _G.CMD_BLUR_BACKDROP
    @test c.aux == 5.0f0 && c.p4 == 16.0f0 && c.p5 == 0.02f0
    @test c.color == col
    @test c.extra == (_G.GLASS_FLAG_REUSE | (0x02 << _G.GLASS_BLUR_QUALITY_SHIFT))
    @test c._pad1 == 0x80
    @test c._pad2 == 0xb0

    # Saturation packing, quality cap, grain cap and non-finite inputs.
    for (s, q) in ((0.0f0, 0x00), (0.5f0, 0x40), (1.0f0, 0x80), (2.0f0, 0xff), (9.0f0, 0xff), (-1.0f0, 0x00), (NaN32, 0x80))
        draw!(list, _G.BackdropBlur(0.0f0, 0.0f0, 1.0f0, 1.0f0, 0.0f0, 1.0f0, 0.0f0, s, 0x00, 0x00, false), Fill(col))
        @test _glass_last(list)._pad1 == q
    end
    @test _G._unpack_saturation(0x80) == 1.0f0
    draw!(list, _G.BackdropBlur(0.0f0, 0.0f0, 1.0f0, 1.0f0, 0.0f0, NaN32, 5.0f0, 1.0f0, 0x00, 0xff, false), Fill(col))
    c = _glass_last(list)
    @test c.p4 == 0.0f0 && c.p5 == 1.0f0
    @test c.extra == (0x03 << _G.GLASS_BLUR_QUALITY_SHIFT)

    _G.set_rounded_clip!(list, 1.0f0, 2.0f0, 30.0f0, 40.0f0, 7.0f0)
    c = _glass_last(list)
    @test c.kind == _G.CMD_SET_ROUNDED_CLIP
    @test (c.p0, c.p1, c.p2, c.p3) == (1.0f0, 2.0f0, 30.0f0, 40.0f0)
    @test c.aux == 7.0f0 && c.color == ColorRGBA(0x00000000)
    _G.set_rounded_clip!(list, _G.RoundedClip(1.0f0, 2.0f0, 30.0f0, 40.0f0, -1.0f0))
    @test _glass_last(list).aux == 0.0f0
end

@testset "Glass commands: angle quantization" begin
    q = _G._pack_angle_q8
    @test q(0.0f0) == 0x00
    @test q(1.5707964f0) == 0x40
    @test q(3.1415927f0) == 0x80
    @test q(4.712389f0) == 0xc0
    @test q(6.2831855f0) == 0x00
    @test q(-1.5707964f0) == 0xc0
    @test q(NaN32) == 0x00 && q(Inf32) == 0x00 && q(-Inf32) == 0x00
    @test q(1.0f30) isa UInt8 && q(-1.0f30) isa UInt8
    @test _G._unpack_angle_q8(0x40) ≈ 1.5707964f0
    @test all(i -> q(_G._unpack_angle_q8(UInt8(i))) == UInt8(i), 0:255)
end

@testset "Glass commands: bits-in-Float32 transport is lossless" begin
    special = UInt32[0x00000000, 0x80000000, 0x7fa00000, 0xffa00000, 0x7fc00000, 0xffc00000,
                     0x7f800000, 0xff800000, 0x7f800001, 0xff800001, 0x00000001, 0x3f800000, 0xffffffff]
    # Deterministic xorshift32 stream (no Random dependency in the test environment).
    rnd = Vector{UInt32}(undef, 4096)
    x = UInt32(0x6c617373)
    for i in eachindex(rnd)
        x ⊻= x << 13; x ⊻= x >> 17; x ⊻= x << 5
        rnd[i] = x
    end
    bits = vcat(special, rnd)
    list = DrawList(4)
    rr = RoundedRect(0.0f0, 0.0f0, 8.0f0, 8.0f0, 2.0f0)
    ok_helpers = true
    ok_list = true
    ok_color = true
    for b in bits
        end_c = ColorRGBA(b)
        ok_helpers &= (_G._f32_to_color(_G._color_to_f32(end_c)) == end_c)
        reset!(list)
        start_c = ColorRGBA(~b)
        draw!(list, rr, _G.GradientFill(start_c, end_c, 0.0f0, true))
        draw!(list, rr, _G.GradientStroke(start_c, end_c, 1.0f0, 0.0f0))
        for i in 1:2
            cmd = list.commands[i]
            ok_list &= (reinterpret(UInt32, cmd.p5) == b)
            ok_color &= (cmd.color.argb == ~b)
        end
    end
    @test ok_helpers
    @test ok_list
    @test ok_color
end

@testset "Glass commands: backends ignore unimplemented kinds (0x14-0x15)" begin
    atlas = empty_sdf_atlas()
    w, h = 64, 48
    base = DrawList(64)
    mixed = DrawList(8)   # deliberately small: exercises growth too
    _glass_emit_base!(base)
    _glass_emit_mixed!(mixed)
    @test mixed.count > base.count

    # CPU
    fb_a = Framebuffer(w, h); clear!(fb_a, rgba(12, 18, 32))
    fb_b = Framebuffer(w, h); clear!(fb_b, rgba(12, 18, 32))
    execute!(fb_a, base, atlas)
    execute!(fb_b, mixed, atlas)
    @test fb_a.pixels == fb_b.pixels

    # Tiled CPU (and parity with the single-thread rasterizer)
    fb_t = Framebuffer(w, h); clear!(fb_t, rgba(12, 18, 32))
    work = TileWork(fb_t; ntiles = 4)
    execute_tiled!(fb_t, mixed, atlas, work)
    @test fb_t.pixels == fb_a.pixels

    # OpenGL tessellation: identical mesh and batches for still-unimplemented kinds (0x14-0x15),
    # with no scissor side effects from the rounded clip.
    mixed_gl = DrawList(8)
    _glass_emit_gl_unimplemented!(list) = begin
        draw!(list, _G.BackdropBlur(10.0f0, 12.0f0, 40.0f0, 24.0f0, 6.0f0, 16.0f0, 0.02f0, 1.0f0, 0xb0, 0x00, false), Fill(rgba(18, 22, 58, 90)))
        _G.set_rounded_clip!(list, 10.0f0, 12.0f0, 40.0f0, 24.0f0, 6.0f0)
    end
    _glass_emit_gl_unimplemented!(mixed_gl)
    draw!(mixed_gl, Rect(2.0f0, 2.0f0, 20.0f0, 20.0f0), Fill(rgba(220, 60, 60)))
    _glass_emit_gl_unimplemented!(mixed_gl)
    draw!(mixed_gl, RoundedRect(30.0f0, 4.0f0, 28.0f0, 18.0f0, 5.0f0), Fill(rgba(40, 180, 110, 200)))
    set_clip!(mixed_gl, 4.0f0, 24.0f0, 50.0f0, 20.0f0)
    _glass_emit_gl_unimplemented!(mixed_gl)
    draw!(mixed_gl, Circle(30.0f0, 34.0f0, 14.0f0), Fill(rgba(56, 189, 248)))
    draw!(mixed_gl, RoundedRect(8.0f0, 26.0f0, 44.0f0, 16.0f0, 4.0f0), Stroke(rgba(250, 204, 21), 2.0f0))
    reset_clip!(mixed_gl)
    _glass_emit_gl_unimplemented!(mixed_gl)

    mesh_a = MeshBuffer(); mesh_b = MeshBuffer()
    tessellate!(mesh_a, base, atlas, Int32(w), Int32(h))
    tessellate!(mesh_b, mixed_gl, atlas, Int32(w), Int32(h))
    @test mesh_a.vcount == mesh_b.vcount
    @test mesh_a.icount == mesh_b.icount
    @test mesh_a.bcount == mesh_b.bcount
    n = Int(mesh_a.vcount)
    @test mesh_a.vertices[1:n] == mesh_b.vertices[1:n]
    @test mesh_a.indices[1:Int(mesh_a.icount)] == mesh_b.indices[1:Int(mesh_b.icount)]
    @test mesh_a.batches[1:Int(mesh_a.bcount)] == mesh_b.batches[1:Int(mesh_b.bcount)]
end

@testset "Glass commands: 0 B/frame and static dispatch" begin
    list = DrawList(64)
    _glass_alloc_probe!(list)
    _glass_alloc_probe!(list)
    @test list.count == 6
    @test (@allocated _glass_alloc_probe!(list)) == 0

    fb = Framebuffer(64, 48)
    atlas = empty_sdf_atlas()
    execute!(fb, list, atlas)
    @test (@allocated execute!(fb, list, atlas)) == 0
    mesh = MeshBuffer()
    tessellate!(mesh, list, atlas, Int32(64), Int32(48))
    @test (@allocated tessellate!(mesh, list, atlas, Int32(64), Int32(48))) == 0

    if isdefined(Main, :assert_zero_dynamic_dispatch)
        rr = RoundedRect
        assert_zero_dynamic_dispatch(draw!, (DrawList, rr, _G.GradientFill))
        assert_zero_dynamic_dispatch(draw!, (DrawList, rr, _G.GradientStroke))
        assert_zero_dynamic_dispatch(draw!, (DrawList, _G.DropShadow, Fill))
        assert_zero_dynamic_dispatch(draw!, (DrawList, _G.GlowRect, Fill))
        assert_zero_dynamic_dispatch(draw!, (DrawList, _G.BackdropBlur, Fill))
        assert_zero_dynamic_dispatch(_G.set_rounded_clip!, (DrawList, _G.RoundedClip))
    end
end

@testset "Glass commands: review killers (guards, bit layout, untested fields)" begin
    q0 = _G._pack_angle_q8
    q(a) = try q0(a) catch; nothing end   # a throw must surface as Test Failed, not Error During Test
    # one-turn wrap: values that round up to step 256 must wrap to 0 (not throw, not clamp to 255)
    @test q(-1.0f-10) === 0x00
    @test q(6.2831845f0) === 0x00
    @test q(6.28f0) === 0x00

    # extreme & non-finite angles: non-finite -> 0x00; large finite angles reduce to one turn
    # before scaling by 256 so +0.5f0 rounding above 2^23 and huge values (1.0f10) stay deterministic
    @test q(Inf32) === 0x00
    @test q(-Inf32) === 0x00
    @test q(NaN32) === 0x00
    @test q(1.0f10) === 0x00
    @test q(-1.0f10) === 0x00
    @test q(262143.7f0) === 0x77   # 41721 + 119/256 turns; without reduction 10680695.0f0 + 0.5f0 rounds to 0x78

    # saturation rounds to nearest step; +-Inf clamp
    @test _G._pack_saturation(0.1f0) == 0x0d
    @test _G._pack_saturation(0.504f0) == 0x41
    @test _G._pack_saturation(Inf32) == 0xff
    @test _G._pack_saturation(-Inf32) == 0x00

    # non-finite pixel offsets (including +-Inf) encode as 0
    @test _G._pack_i8_px(Inf32) == 0x00
    @test _G._pack_i8_px(-Inf32) == 0x00
    @test _G._pack_i8_px(NaN32) == 0x00

    # documented bit layout pinned by literals (ADR-0015 D1), not by the constants themselves
    @test _G.GLASS_FLAG_DITHER == 0x01 && _G.GLASS_FLAG_KNOCKOUT == 0x01 && _G.GLASS_FLAG_REUSE == 0x01
    @test _G.GLASS_BLUR_QUALITY_SHIFT == 0x01

    list = DrawList(16)
    col = rgba(10, 20, 30, 200)
    c0 = rgba(255, 0, 0, 200); c1 = rgba(0, 0, 255, 100)
    rr = RoundedRect(1.0f0, 2.0f0, 30.0f0, 40.0f0, 6.0f0)

    draw!(list, rr, _G.GradientFill(c0, c1, 0.0f0, true));  c = _glass_last(list)
    @test c._pad1 == 0x01 && c._pad2 == 0x00 && c.aux == 0.0f0
    draw!(list, rr, _G.GradientStroke(c0, c1, 1.5f0, 0.0f0)); c = _glass_last(list)
    @test c._pad1 == 0x00 && c._pad2 == 0x00 && (c.p0, c.p1, c.p2, c.p3) == (1.0f0, 2.0f0, 30.0f0, 40.0f0)

    # shadow: non-finite spread (incl. Inf) -> 0, literal flag, rect, color
    for sp in (NaN32, Inf32, -Inf32)
        draw!(list, _G.DropShadow(1.0f0, 2.0f0, 3.0f0, 4.0f0, 2.0f0, 5.0f0, sp, Inf32, -Inf32, true), Fill(col)); c = _glass_last(list)
        @test c.p5 == 0.0f0 && c.extra == 0x01 && c._pad1 == 0x00 && c._pad2 == 0x00
    end

    # glow: every field, hostile values, knockout true
    draw!(list, _G.GlowRect(1.0f0, 2.0f0, 3.0f0, 4.0f0, 2.0f0, 9.0f0, 1.0f0, true), Fill(col)); c = _glass_last(list)
    @test c.kind == _G.CMD_GLOW_RECT && (c.p0, c.p1, c.p2, c.p3) == (1.0f0, 2.0f0, 3.0f0, 4.0f0)
    @test c.color == col && c.extra == 0x01 && c._pad1 == 0x00 && c._pad2 == 0x00
    for bad in (NaN32, Inf32, -Inf32, -1.0f0)
        draw!(list, _G.GlowRect(0.0f0, 0.0f0, 1.0f0, 1.0f0, bad, bad, bad, false), Fill(col)); c = _glass_last(list)
        @test c.aux == 0.0f0 && c.p4 == 0.0f0
        @test c.p5 == (isfinite(bad) ? bad : 0.0f0)   # spread is signed: -1 survives, non-finite -> 0
    end

    # backdrop blur: rect, hostile radius/grain, quality/reuse literal bit layout
    draw!(list, _G.BackdropBlur(1.0f0, 2.0f0, 3.0f0, 4.0f0, -2.0f0, 8.0f0, NaN32, 1.0f0, 0x10, 0x00, false), Fill(col)); c = _glass_last(list)
    @test (c.p0, c.p1, c.p2, c.p3) == (1.0f0, 2.0f0, 3.0f0, 4.0f0)
    @test c.aux == 0.0f0 && c.p5 == 0.0f0 && c.extra == 0x00
    for g in (-1.0f0, Inf32, -Inf32)
        draw!(list, _G.BackdropBlur(0.0f0, 0.0f0, 1.0f0, 1.0f0, Inf32, 1.0f0, g, 1.0f0, 0x00, 0x00, false), Fill(col)); c = _glass_last(list)
        @test c.aux == 0.0f0 && c.p5 == 0.0f0   # negative and non-finite grain -> 0
    end
    draw!(list, _G.BackdropBlur(0.0f0, 0.0f0, 1.0f0, 1.0f0, 0.0f0, 1.0f0, 0.0f0, 1.0f0, 0x00, 0x02, true), Fill(col)); @test _glass_last(list).extra == 0x05
    draw!(list, _G.BackdropBlur(0.0f0, 0.0f0, 1.0f0, 1.0f0, 0.0f0, 1.0f0, 0.0f0, 1.0f0, 0x00, 0x03, false), Fill(col)); @test _glass_last(list).extra == 0x06
    draw!(list, _G.BackdropBlur(0.0f0, 0.0f0, 1.0f0, 1.0f0, 0.0f0, 1.0f0, 0.0f0, 1.0f0, 0x00, 0x00, true), Fill(col)); @test _glass_last(list).extra == 0x01

    # rounded clip: unused fields are zero, struct overload forwards the radius
    _G.set_rounded_clip!(list, 1.0f0, 2.0f0, 30.0f0, 40.0f0, 7.0f0); c = _glass_last(list)
    @test c.p4 == 0.0f0 && c.p5 == 0.0f0 && c.extra == 0x00 && c._pad1 == 0x00 && c._pad2 == 0x00
    _G.set_rounded_clip!(list, _G.RoundedClip(1.0f0, 2.0f0, 30.0f0, 40.0f0, 7.0f0)); c = _glass_last(list)
    @test c.kind == _G.CMD_SET_ROUNDED_CLIP && c.aux == 7.0f0 && (c.p0, c.p1, c.p2, c.p3) == (1.0f0, 2.0f0, 30.0f0, 40.0f0)
    _G.set_rounded_clip!(list, 0.0f0, 0.0f0, 1.0f0, 1.0f0, Inf32); @test _glass_last(list).aux == 0.0f0
end
