# Glassmorphism GL SDF param table and analytic shadow/glow tests (ADR-0015 D3 + D4, PR 04).
#
# Everything here stays unexported until PR 08, accessed via Strata.X.

const _GS = Strata

@inline _gs_px_at(pix::Vector{UInt32}, w::Int, x::Int, y::Int)::UInt32 = pix[y * w + x + 1]
@inline _gs_ch_a(p::UInt32)::Int = Int((p >> 24) & 0xff)
@inline _gs_ch_r(p::UInt32)::Int = Int((p >> 16) & 0xff)
@inline _gs_ch_g(p::UInt32)::Int = Int((p >> 8) & 0xff)
@inline _gs_ch_b(p::UInt32)::Int = Int(p & 0xff)

# Local Julia reference of the shared ADR-0015 shadow/glow math (kept in test file only).
@inline function _ref_erf_approx(x::Float32)::Float32
    t = min(abs(x), 64.0f0)
    p = 1.0f0 + t * (0.278393f0 + t * (0.230389f0 + t * (0.000972f0 + t * 0.078108f0)))
    p2 = p * p
    inv_p4 = 1.0f0 / (p2 * p2)
    return x >= 0.0f0 ? (1.0f0 - inv_p4) : -(1.0f0 - inv_p4)
end

@inline _ref_erfc_approx(x::Float32)::Float32 = 1.0f0 - _ref_erf_approx(x)

@inline function _ref_rbox_sdf(px::Float32, py::Float32, cx::Float32, cy::Float32,
                                hx::Float32, hy::Float32, r::Float32)::Float32
    qx = abs(px - cx) - hx + r
    qy = abs(py - cy) - hy + r
    ox = max(qx, 0.0f0)
    oy = max(qy, 0.0f0)
    return sqrt(ox * ox + oy * oy) + min(max(qx, qy), 0.0f0) - r
end

@inline function _ref_shadow_sample(px::Float32, py::Float32, dither_x::Int, dither_y::Int,
                                    cx::Float32, cy::Float32, hx::Float32, hy::Float32, rad::Float32,
                                    scx::Float32, scy::Float32, shx::Float32, shy::Float32, rs::Float32,
                                    inv_s2::Float32, knockout::Bool,
                                    sr::Float32, sg::Float32, sb::Float32, sa::Float32,
                                    dr::Float32, dg::Float32, db::Float32)::NTuple{3, Float32}
    d = _ref_rbox_sdf(px, py, scx, scy, shx, shy, rs)
    cov = 0.5f0 * _ref_erfc_approx(d * inv_s2)
    knock = 1.0f0
    if knockout
        dc = _ref_rbox_sdf(px, py, cx, cy, hx, hy, rad)
        knock = 1.0f0 - clamp(0.5f0 - dc, 0.0f0, 1.0f0)
    end
    base_a = sa * cov * knock
    base_a <= 0.0f0 && return (dr, dg, db)
    alpha = clamp(base_a + _GS._glass_dither(dither_x, dither_y) * (1.0f0 / 255.0f0), 0.0f0, 1.0f0)
    inv_a = 1.0f0 - alpha
    return (sr * alpha + dr * inv_a, sg * alpha + dg * inv_a, sb * alpha + db * inv_a)
end

function _ref_render_shadow!(fb::Framebuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                              r::Float32, blur::Float32, spread::Float32,
                              dx::Float32, dy::Float32, knockout::Bool, col::ColorRGBA,
                              clip_rect::Union{Nothing, NTuple{4, Int}} = nothing;
                              ssaa2x2::Bool = false)::Nothing
    hx = w * 0.5f0
    hy = h * 0.5f0
    cx = x + hx
    cy = y + hy
    rad = clamp(r, 0.0f0, min(hx, hy))
    sigma = max(blur * 0.5f0, 1.0f-3)
    shx = hx + spread
    shy = hy + spread
    (shx <= 0.0f0 || shy <= 0.0f0) && return nothing
    scx = cx + dx
    scy = cy + dy
    rs = clamp(rad + spread, 0.0f0, min(shx, shy))
    pad = 3.0f0 * sigma + 1.0f0

    fb_w = Int(fb.width)
    fb_h = Int(fb.height)
    x0 = max(0, floor(Int, scx - shx - pad))
    y0 = max(0, floor(Int, scy - shy - pad))
    x1 = min(fb_w, ceil(Int, scx + shx + pad))
    y1 = min(fb_h, ceil(Int, scy + shy + pad))
    if clip_rect !== nothing
        cx0, cy0, cw, ch = clip_rect
        x0 = max(x0, cx0)
        y0 = max(y0, cy0)
        x1 = min(x1, cx0 + cw)
        y1 = min(y1, cy0 + ch)
    end

    sr = Float32(color_r(col))
    sg = Float32(color_g(col))
    sb = Float32(color_b(col))
    sa = Float32(color_a(col)) / 255.0f0
    inv_s2 = 1.0f0 / (sigma * 1.41421356f0)

    @inbounds for py_i in y0:(y1 - 1)
        row_off = py_i * fb_w
        for px_i in x0:(x1 - 1)
            dst = fb.pixels[row_off + px_i + 1]
            dr = Float32((dst >> 16) & 0xff)
            dg = Float32((dst >> 8) & 0xff)
            db = Float32(dst & 0xff)
            if ssaa2x2
                r0, g0, b0 = _ref_shadow_sample(Float32(px_i) + 0.25f0, Float32(py_i) + 0.25f0, px_i, py_i, cx, cy, hx, hy, rad, scx, scy, shx, shy, rs, inv_s2, knockout, sr, sg, sb, sa, dr, dg, db)
                r1, g1, b1 = _ref_shadow_sample(Float32(px_i) + 0.75f0, Float32(py_i) + 0.25f0, px_i, py_i, cx, cy, hx, hy, rad, scx, scy, shx, shy, rs, inv_s2, knockout, sr, sg, sb, sa, dr, dg, db)
                r2, g2, b2 = _ref_shadow_sample(Float32(px_i) + 0.25f0, Float32(py_i) + 0.75f0, px_i, py_i, cx, cy, hx, hy, rad, scx, scy, shx, shy, rs, inv_s2, knockout, sr, sg, sb, sa, dr, dg, db)
                r3, g3, b3 = _ref_shadow_sample(Float32(px_i) + 0.75f0, Float32(py_i) + 0.75f0, px_i, py_i, cx, cy, hx, hy, rad, scx, scy, shx, shy, rs, inv_s2, knockout, sr, sg, sb, sa, dr, dg, db)
                rf = (r0 + r1 + r2 + r3) * 0.25f0
                gf = (g0 + g1 + g2 + g3) * 0.25f0
                bf = (b0 + b1 + b2 + b3) * 0.25f0
            else
                rf, gf, bf = _ref_shadow_sample(Float32(px_i) + 0.5f0, Float32(py_i) + 0.5f0, px_i, py_i, cx, cy, hx, hy, rad, scx, scy, shx, shy, rs, inv_s2, knockout, sr, sg, sb, sa, dr, dg, db)
                (rf == dr && gf == dg && bf == db) && continue
            end
            rr = round(UInt32, clamp(rf, 0.0f0, 255.0f0))
            gg = round(UInt32, clamp(gf, 0.0f0, 255.0f0))
            bb = round(UInt32, clamp(bf, 0.0f0, 255.0f0))
            fb.pixels[row_off + px_i + 1] = UInt32(0xff000000) | (rr << 16) | (gg << 8) | bb
        end
    end
    return nothing
end

_ref_render_shadow_ssaa2x2!(fb::Framebuffer, x::Float32, y::Float32, w::Float32, h::Float32,
                            r::Float32, blur::Float32, spread::Float32,
                            dx::Float32, dy::Float32, knockout::Bool, col::ColorRGBA,
                            clip_rect::Union{Nothing, NTuple{4, Int}} = nothing)::Nothing =
    _ref_render_shadow!(fb, x, y, w, h, r, blur, spread, dx, dy, knockout, col, clip_rect; ssaa2x2 = true)

@testset "Glass GL SDF: visibility, isbits, sizes and param packing" begin
    @test sizeof(DrawCommand) == 36
    @test sizeof(Vertex) == 24
    @test sizeof(_GS.SdfParams) == 48
    @test isbitstype(_GS.SdfParams)
    @test _GS.SDF_PARAM_CAPACITY == Int32(4096)
    @test _GS.SDF_PARAM_TEX_W == Int32(192)
    @test _GS.SDF_PARAM_TEX_H == Int32(64)

    exported = Set(names(Strata))
    for s in (:SdfParams, :SDF_PARAM_CAPACITY, :_pack_shadow_sdf_params,
              :_sdf_mode_encode, :_sdf_mode_decode, :_sdf_texel_coords,
              :_push_sdf_param!, :_tess_sdf_shadow!, :_gl_sync_sdf_params!)
        @test !(s in exported)
        @test isdefined(Strata, s)
    end

    # Packing round trip including 3-RGBA32F-texel raw float layout
    p = _GS._pack_shadow_sdf_params(10.0f0, 20.0f0, 80.0f0, 40.0f0,
                                     12.0f0, 16.0f0, -3.0f0, -5.0f0, 7.0f0, true)
    @test p.cx == 50.0f0 && p.cy == 40.0f0
    @test p.hx == 40.0f0 && p.hy == 20.0f0
    @test p.radius == 12.0f0
    @test p.sigma == 8.0f0
    @test p.spread == -3.0f0
    @test p.flags == 1.0f0
    @test p.dx == -5.0f0 && p.dy == 7.0f0
    @test p.aux0 == 0.0f0 && p.aux1 == 0.0f0

    raw = reinterpret(Float32, [p])
    @test length(raw) == 12
    @test raw[1:4] == Float32[50.0f0, 40.0f0, 40.0f0, 20.0f0]
    @test raw[5:8] == Float32[12.0f0, 8.0f0, -3.0f0, 1.0f0]
    @test raw[9:12] == Float32[-5.0f0, 7.0f0, 0.0f0, 0.0f0]

    # Radius clamp, zero-blur sigma floor, negative blur, non-finite spread/offset
    p2 = _GS._pack_shadow_sdf_params(0.0f0, 0.0f0, 20.0f0, 10.0f0,
                                      99.0f0, 0.0f0, NaN32, Inf32, -Inf32, false)
    @test p2.radius == 5.0f0
    @test p2.sigma == 1.0f-3
    @test p2.spread == 0.0f0
    @test p2.flags == 0.0f0
    @test p2.dx == 0.0f0 && p2.dy == 0.0f0

    # Texel coordinate mapping across rows
    @test _GS._sdf_texel_coords(Int32(0)) == (Int32(0), Int32(0))
    @test _GS._sdf_texel_coords(Int32(63)) == (Int32(189), Int32(0))
    @test _GS._sdf_texel_coords(Int32(64)) == (Int32(0), Int32(1))
    @test _GS._sdf_texel_coords(Int32(4095)) == (Int32(189), Int32(63))
end

@testset "Glass GL SDF: mode index encoding exactness and capacity overflow" begin
    @test _GS._sdf_mode_encode(Int32(0)) === 8.0f0
    @test _GS._sdf_mode_decode(8.0f0) === Int32(0)
    @test _GS._sdf_mode_encode(Int32(4095)) === 4103.0f0
    @test _GS._sdf_mode_decode(4103.0f0) === Int32(4095)
    @test all(i -> _GS._sdf_mode_decode(_GS._sdf_mode_encode(Int32(i))) == Int32(i), 0:4095)

    mesh = MeshBuffer(32768, 65536, 16)
    @test length(mesh.sdf_params) == 4096
    atlas = empty_sdf_atlas()
    W = Int32(400); H = Int32(400)

    # Exactly 4096 primitives fit with 0 overflow
    list_exact = DrawList(4096)
    sh = _GS.DropShadow(20.0f0, 20.0f0, 40.0f0, 30.0f0, 4.0f0, 8.0f0, 0.0f0, 1.0f0, 2.0f0, true)
    for _ in 1:4096
        draw!(list_exact, sh, Fill(rgba(0, 0, 0, 100)))
    end
    tessellate!(mesh, list_exact, atlas, W, H)
    @test mesh.sdf_count == Int32(4096)
    @test mesh.sdf_overflow_count == Int32(0)
    @test mesh.vcount == Int32(4096 * 4)
    @test mesh.icount == Int32(4096 * 6)
    @test mesh.vertices[1].mode == 8.0f0
    @test mesh.vertices[end - (length(mesh.vertices) - Int(mesh.vcount))].mode == 4103.0f0

    # 4096 + 5 primitives -> 4096 drawn, 5 overflowed deterministically
    list_over = DrawList(4105)
    for _ in 1:4101
        draw!(list_over, sh, Fill(rgba(0, 0, 0, 100)))
    end
    tessellate!(mesh, list_over, atlas, W, H)
    @test mesh.sdf_count == Int32(4096)
    @test mesh.sdf_overflow_count == Int32(5)
    @test mesh.vcount == Int32(4096 * 4)
    @test mesh.icount == Int32(4096 * 6)

    reset_mesh!(mesh)
    @test mesh.sdf_count == Int32(0)
    @test mesh.sdf_overflow_count == Int32(0)
end

@testset "Glass GL SDF: single-quad tessellation, bbox, glow and scissor clip" begin
    W = Int32(300); H = Int32(200)
    mesh = MeshBuffer(1024, 4096, 16)
    atlas = empty_sdf_atlas()
    list = DrawList(16)

    # DropShadow: rect (50, 60, 80, 40), r=6, blur=12 (sigma=6), spread=4, dx=-5, dy=7
    # Shadow box = [45 - 4, 67 - 4] .. [125 + 4, 107 + 4] = [41, 63] .. [129, 111]
    # Expanded by 3*sigma + 1 = 19 -> [22, 44] .. [148, 130]
    draw!(list, _GS.DropShadow(50.0f0, 60.0f0, 80.0f0, 40.0f0, 6.0f0, 12.0f0, 4.0f0, -5.0f0, 7.0f0, true),
          Fill(rgba(10, 20, 30, 180)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.vcount == Int32(4) && mesh.icount == Int32(6) && mesh.bcount == Int32(1)
    @test mesh.sdf_count == Int32(1) && mesh.sdf_overflow_count == Int32(0)
    @test all(i -> mesh.vertices[i].mode == 8.0f0, 1:4)
    @test (mesh.vertices[1].x, mesh.vertices[1].y) == (22.0f0, 44.0f0)
    @test (mesh.vertices[3].x, mesh.vertices[3].y) == (148.0f0, 130.0f0)
    sp = mesh.sdf_params[1]
    @test (sp.cx, sp.cy, sp.hx, sp.hy) == (90.0f0, 80.0f0, 40.0f0, 20.0f0)
    @test (sp.radius, sp.sigma, sp.spread, sp.flags) == (6.0f0, 6.0f0, 4.0f0, 1.0f0)
    @test (sp.dx, sp.dy) == (-5.0f0, 7.0f0)

    # Negative spread shrinks bbox: spread=-4, blur=0 (sigma=1e-3, pad=1.003)
    reset!(list)
    draw!(list, _GS.DropShadow(50.0f0, 60.0f0, 80.0f0, 40.0f0, 8.0f0, 0.0f0, -4.0f0, 2.0f0, -3.0f0, false),
          Fill(rgba(0, 0, 0, 200)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.vcount == Int32(4)
    pad0 = 3.0f0 * 1.0f-3 + 1.0f0
    @test isapprox(mesh.vertices[1].x, 52.0f0 + 4.0f0 - pad0; atol = 1.0f-4)
    @test isapprox(mesh.vertices[1].y, 57.0f0 + 4.0f0 - pad0; atol = 1.0f-4)
    @test isapprox(mesh.vertices[3].x, 132.0f0 - 4.0f0 + pad0; atol = 1.0f-4)
    @test isapprox(mesh.vertices[3].y, 97.0f0 - 4.0f0 + pad0; atol = 1.0f-4)
    @test mesh.sdf_params[1].flags == 0.0f0

    # GlowRect always forces dx=0, dy=0 even if raw DrawCommand has non-zero pad bytes
    reset!(list)
    push_cmd!(list, DrawCommand(40.0f0, 50.0f0, 60.0f0, 30.0f0, 8.0f0, 2.0f0, 5.0f0,
                                rgba(0, 200, 255, 160), _GS.CMD_GLOW_RECT, _GS.GLASS_FLAG_KNOCKOUT, 0x10, 0xf0))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.vcount == Int32(4) && mesh.sdf_count == Int32(1)
    @test mesh.sdf_params[1].dx == 0.0f0 && mesh.sdf_params[1].dy == 0.0f0
    @test (mesh.vertices[1].x, mesh.vertices[1].y) == (25.0f0, 35.0f0)
    @test (mesh.vertices[3].x, mesh.vertices[3].y) == (115.0f0, 95.0f0)

    # Scissor clip intersects quad bbox and completely culls off-clip shadows
    reset!(list)
    set_clip!(list, 40.0f0, 50.0f0, 60.0f0, 50.0f0)
    draw!(list, _GS.DropShadow(30.0f0, 40.0f0, 80.0f0, 60.0f0, 6.0f0, 16.0f0, 0.0f0, 0.0f0, 0.0f0, true),
          Fill(rgba(0, 0, 0, 150)))
    draw!(list, _GS.DropShadow(200.0f0, 150.0f0, 20.0f0, 20.0f0, 2.0f0, 4.0f0, 0.0f0, 0.0f0, 0.0f0, false),
          Fill(rgba(0, 0, 0, 150)))
    reset_clip!(list)
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.vcount == Int32(4) && mesh.sdf_count == Int32(1)
    @test (mesh.vertices[1].x, mesh.vertices[1].y) == (40.0f0, 50.0f0)
    @test (mesh.vertices[3].x, mesh.vertices[3].y) == (100.0f0, 100.0f0)
end

@testset "Glass GL SDF: degenerate and hostile inputs" begin
    W = Int32(128); H = Int32(128)
    mesh = MeshBuffer(1024, 4096, 16)
    atlas = empty_sdf_atlas()
    list = DrawList(32)

    col = rgba(0, 0, 0, 150)
    draw!(list, _GS.DropShadow(10.0f0, 10.0f0, 0.0f0, 20.0f0, 4.0f0, 8.0f0, 0.0f0, 0.0f0, 0.0f0, true), Fill(col))
    draw!(list, _GS.DropShadow(10.0f0, 10.0f0, 20.0f0, -5.0f0, 4.0f0, 8.0f0, 0.0f0, 0.0f0, 0.0f0, true), Fill(col))
    draw!(list, _GS.DropShadow(10.0f0, 10.0f0, 20.0f0, 20.0f0, 4.0f0, 8.0f0, -10.0f0, 0.0f0, 0.0f0, true), Fill(col))
    draw!(list, _GS.DropShadow(10.0f0, 10.0f0, 20.0f0, 20.0f0, 4.0f0, 8.0f0, 0.0f0, 0.0f0, 0.0f0, true), Fill(rgba(0, 0, 0, 0)))
    draw!(list, _GS.DropShadow(NaN32, 10.0f0, 20.0f0, 20.0f0, NaN32, Inf32, NaN32, Inf32, -Inf32, true), Fill(col))
    draw!(list, _GS.GlowRect(10.0f0, Inf32, 20.0f0, 20.0f0, -2.0f0, -5.0f0, -Inf32, false), Fill(col))
    push_cmd!(list, DrawCommand(2.0f38, 2.0f38, 2.0f38, 2.0f38, 8.0f0, 0.0f0, 0.0f0, col, _GS.CMD_DROP_SHADOW, 0x00, 0x00, 0x00))
    push_cmd!(list, DrawCommand(-200.0f0, -200.0f0, 20.0f0, 20.0f0, 4.0f0, 0.0f0, 0.0f0, col, _GS.CMD_DROP_SHADOW, 0x00, 0x00, 0x00))

    tessellate!(mesh, list, atlas, W, H)
    @test mesh.vcount == Int32(0) && mesh.icount == Int32(0) && mesh.sdf_count == Int32(0)

    # Huge blur clamps cleanly to viewport without non-finite vertices
    reset!(list)
    draw!(list, _GS.DropShadow(20.0f0, 20.0f0, 40.0f0, 40.0f0, 4.0f0, 3.0f38, 0.0f0, 0.0f0, 0.0f0, true), Fill(col))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.vcount == Int32(4) && mesh.sdf_count == Int32(1)
    @test all(i -> isfinite(mesh.vertices[i].x) && isfinite(mesh.vertices[i].y), 1:4)
end

@testset "Glass GL SDF: shader source constants, 0 B/frame and static dispatch" begin
    vsrc = _GS._GL_VERT_SRC
    fsrc = _GS._GL_FRAG_SRC
    @test occursin("out vec2 vPos;", vsrc)
    @test occursin("vPos = aPos;", vsrc)
    @test occursin("uniform sampler2D uSdfParams;", fsrc)
    @test occursin("texelFetch(uSdfParams", fsrc)
    for c in ("0.278393", "0.230389", "0.000972", "0.078108",
              "747796405u", "2891336453u", "277803737u", "8388608.0", "1.41421356")
        @test occursin(c, fsrc)
    end

    mesh = MeshBuffer(1024, 4096, 16)
    atlas = empty_sdf_atlas()
    list = DrawList(16)
    draw!(list, _GS.DropShadow(20.0f0, 20.0f0, 60.0f0, 40.0f0, 8.0f0, 12.0f0, 2.0f0, 3.0f0, 4.0f0, true),
          Fill(rgba(0, 0, 0, 140)))
    draw!(list, _GS.GlowRect(20.0f0, 20.0f0, 60.0f0, 40.0f0, 8.0f0, 10.0f0, 1.0f0, true),
          Fill(rgba(0, 200, 255, 160)))
    tessellate!(mesh, list, atlas, Int32(160), Int32(120))
    @test (@allocated tessellate!(mesh, list, atlas, Int32(160), Int32(120))) == 0
    tessellate!(mesh, list, atlas, Int32(160), Int32(120), 1.5f0, 1.5f0)
    @test (@allocated tessellate!(mesh, list, atlas, Int32(160), Int32(120), 1.5f0, 1.5f0)) == 0

    if isdefined(Main, :assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(_GS._tess_sdf_shadow!,
            (MeshBuffer, Float32, Float32, Float32, Float32, Float32, Float32, Float32, Float32, Float32, Bool, UInt32, Int32, Int32))
        assert_zero_dynamic_dispatch(_GS._gl_sync_sdf_params!, (GLBackend,))
    end

    # Pure-Julia verification of 2x2 SSAA vs 1x center-sampled reference (Apple Paravirtual 4x MSAA model)
    bg_ssaa = rgba(24, 36, 54)
    fb_1x = Framebuffer(128, 96)
    fb_2x = Framebuffer(128, 96)
    ssaa_cases = (
        (5,  (32.0f0, 24.0f0, 56.0f0, 40.0f0,  8.0f0, 12.0f0,  2.0f0,  6.0f0,  8.0f0, true,  rgba(0, 0, 0, 180),     nothing)),
        (1,  (40.0f0, 26.0f0, 48.0f0, 36.0f0,  6.0f0, 10.0f0, -3.0f0, -8.0f0, -6.0f0, false, rgba(10, 20, 40, 200),  nothing)),
        (13, (36.0f0, 24.0f0, 56.0f0, 44.0f0, 10.0f0, 14.0f0,  3.0f0,  0.0f0,  0.0f0, true,  rgba(0, 210, 255, 190), nothing)),
        (31, (24.0f0, 20.0f0, 40.0f0, 30.0f0,  4.0f0,  0.0f0,  0.0f0,  4.0f0,  4.0f0, false, rgba(220, 60, 40, 160), nothing)),
        (3,  (40.0f0, 28.0f0, 48.0f0, 32.0f0,  6.0f0, 80.0f0,  0.0f0,  0.0f0,  4.0f0, true,  rgba(0, 0, 0, 160),     nothing)),
        (1,  (30.0f0, 24.0f0, 64.0f0, 48.0f0,  6.0f0, 12.0f0,  2.0f0,  4.0f0,  4.0f0, false, rgba(255, 180, 40, 180), (20, 20, 60, 50))),
    )
    for (expected_delta, args) in ssaa_cases
        clear!(fb_1x, bg_ssaa)
        clear!(fb_2x, bg_ssaa)
        _ref_render_shadow!(fb_1x, args...)
        _ref_render_shadow_ssaa2x2!(fb_2x, args...)
        md_1v2 = 0
        @inbounds for i in eachindex(fb_1x.pixels)
            p1 = fb_1x.pixels[i]; p2 = fb_2x.pixels[i]
            md_1v2 = max(md_1v2,
                         abs(_gs_ch_r(p1) - _gs_ch_r(p2)),
                         abs(_gs_ch_g(p1) - _gs_ch_g(p2)),
                         abs(_gs_ch_b(p1) - _gs_ch_b(p2)))
        end
        @test md_1v2 == expected_delta
    end
end

@testset "Glass GL SDF: hidden GL render pixel readback vs Julia reference (+-2/255)" begin
    atlas = empty_sdf_atlas()
    W = 128; H = 96
    gl = gl_create_backend("Glass SDF shadow", W, H, atlas; vsync = false, hidden = true)
    try
        bg = rgba(24, 36, 54)
        fb_ref = Framebuffer(W, H)
        fb_ref_ssaa = Framebuffer(W, H)
        pix_gl = Vector{UInt32}(undef, Int(gl.drawable_width) * Int(gl.drawable_height))
        dw = Int(gl.drawable_width)
        dh = Int(gl.drawable_height)
        sx = Float32(dw) / Float32(W)
        sy = Float32(dh) / Float32(H)

        function _max_rgb_diff(pix::Vector{UInt32}, w_p::Int, sx_p::Float32, sy_p::Float32,
                               ref_fb::Framebuffer; avg2x2::Bool = false)
            md = 0
            wx = 0; wy = 0
            wp_gl = UInt32(0); wp_ref = UInt32(0)
            @inbounds for y in 0:(H - 1), x in 0:(W - 1)
                pr = _gs_px_at(ref_fb.pixels, W, x, y)
                if avg2x2
                    x2 = 2 * x; y2 = 2 * y
                    p00 = _gs_px_at(pix, w_p, x2, y2)
                    p10 = _gs_px_at(pix, w_p, x2 + 1, y2)
                    p01 = _gs_px_at(pix, w_p, x2, y2 + 1)
                    p11 = _gs_px_at(pix, w_p, x2 + 1, y2 + 1)
                    gr = (_gs_ch_r(p00) + _gs_ch_r(p10) + _gs_ch_r(p01) + _gs_ch_r(p11) + 2) >> 2
                    gg = (_gs_ch_g(p00) + _gs_ch_g(p10) + _gs_ch_g(p01) + _gs_ch_g(p11) + 2) >> 2
                    gb = (_gs_ch_b(p00) + _gs_ch_b(p10) + _gs_ch_b(p01) + _gs_ch_b(p11) + 2) >> 2
                    pg = p00
                else
                    gx = clamp(floor(Int, (Float32(x) + 0.5f0) * sx_p), 0, w_p - 1)
                    gy = clamp(floor(Int, (Float32(y) + 0.5f0) * sy_p), 0, dh - 1)
                    pg = _gs_px_at(pix, w_p, gx, gy)
                    gr = _gs_ch_r(pg); gg = _gs_ch_g(pg); gb = _gs_ch_b(pg)
                end
                d = max(abs(gr - _gs_ch_r(pr)),
                        abs(gg - _gs_ch_g(pr)),
                        abs(gb - _gs_ch_b(pr)))
                if d > md
                    md = d; wx = x; wy = y; wp_gl = pg; wp_ref = pr
                end
            end
            return (md, wx, wy, wp_gl, wp_ref)
        end

        function check_gl_vs_ref(list::DrawList, render_ref!::Function; tol::Int = 2)
            clear!(fb_ref, bg)
            render_ref!(fb_ref, false)
            execute!(gl, list, bg)
            gl_finish!(gl)
            @test gl_read_framebuffer!(gl, pix_gl)
            md_1x, wx, wy, wp_gl, wp_ref = _max_rgb_diff(pix_gl, dw, sx, sy, fb_ref)
            if !Sys.isapple()
                @test md_1x <= tol
                return
            end
            # gl_create_backend requests 4x MSAA (SDL_GL_MULTISAMPLESAMPLES=4). Apple's
            # Paravirtual/Metal OpenGL 4.1 driver implements 4x MSAA as 2x2 regular-grid
            # supersampling at (x+0.25/0.75, y+0.25/0.75) resolved per pixel, whereas
            # hardware MSAA GPUs shade interior quad fragments once at (x+0.5, y+0.5).
            clear!(fb_ref_ssaa, bg)
            render_ref!(fb_ref_ssaa, true)
            if dw == 2 * W && dh == 2 * H
                md_2x, wx2, wy2, wp_gl2, wp_ref2 = _max_rgb_diff(pix_gl, dw, sx, sy, fb_ref_ssaa; avg2x2 = true)
                if md_2x > tol
                    @info "GL SDF readback mismatch (macOS 2x backing)" dw dh md_2x wx2 wy2 gl=string(wp_gl2; base=16) ref=string(wp_ref2; base=16)
                end
                @test md_2x <= tol
            else
                md_ssaa, wx2, wy2, wp_gl2, wp_ref2 = _max_rgb_diff(pix_gl, dw, sx, sy, fb_ref_ssaa)
                eff_diff = min(md_1x, md_ssaa)
                if eff_diff > tol
                    @info "GL SDF readback mismatch (macOS)" dw dh md_1x md_ssaa wx wx2 wy wy2 gl_1x=string(wp_gl; base=16) ref_1x=string(wp_ref; base=16) gl_2x=string(wp_gl2; base=16) ref_2x=string(wp_ref2; base=16)
                end
                @test eff_diff <= tol
            end
        end

        # 1. DropShadow with knockout ON, rounded corners, positive offset
        list1 = DrawList(8)
        draw!(list1, _GS.DropShadow(32.0f0, 24.0f0, 56.0f0, 40.0f0, 8.0f0, 12.0f0, 2.0f0, 6.0f0, 8.0f0, true),
              Fill(rgba(0, 0, 0, 180)))
        check_gl_vs_ref(list1, (fb, ssaa) -> _ref_render_shadow!(fb, 32.0f0, 24.0f0, 56.0f0, 40.0f0, 8.0f0, 12.0f0, 2.0f0, 6.0f0, 8.0f0, true, rgba(0, 0, 0, 180); ssaa2x2 = ssaa))

        # 2. DropShadow with knockout OFF, negative offset, negative spread
        list2 = DrawList(8)
        draw!(list2, _GS.DropShadow(40.0f0, 26.0f0, 48.0f0, 36.0f0, 6.0f0, 10.0f0, -3.0f0, -8.0f0, -6.0f0, false),
              Fill(rgba(10, 20, 40, 200)))
        check_gl_vs_ref(list2, (fb, ssaa) -> _ref_render_shadow!(fb, 40.0f0, 26.0f0, 48.0f0, 36.0f0, 6.0f0, 10.0f0, -3.0f0, -8.0f0, -6.0f0, false, rgba(10, 20, 40, 200); ssaa2x2 = ssaa))

        # 3. GlowRect with knockout ON, positive spread, bright cyan glow
        list3 = DrawList(8)
        draw!(list3, _GS.GlowRect(36.0f0, 24.0f0, 56.0f0, 44.0f0, 10.0f0, 14.0f0, 3.0f0, true),
              Fill(rgba(0, 210, 255, 190)))
        check_gl_vs_ref(list3, (fb, ssaa) -> _ref_render_shadow!(fb, 36.0f0, 24.0f0, 56.0f0, 44.0f0, 10.0f0, 14.0f0, 3.0f0, 0.0f0, 0.0f0, true, rgba(0, 210, 255, 190); ssaa2x2 = ssaa))

        # 4. Zero blur (hard edge) & huge blur
        list4 = DrawList(8)
        draw!(list4, _GS.DropShadow(24.0f0, 20.0f0, 40.0f0, 30.0f0, 4.0f0, 0.0f0, 0.0f0, 4.0f0, 4.0f0, false),
              Fill(rgba(220, 60, 40, 160)))
        check_gl_vs_ref(list4, (fb, ssaa) -> _ref_render_shadow!(fb, 24.0f0, 20.0f0, 40.0f0, 30.0f0, 4.0f0, 0.0f0, 0.0f0, 4.0f0, 4.0f0, false, rgba(220, 60, 40, 160); ssaa2x2 = ssaa))

        list5 = DrawList(8)
        draw!(list5, _GS.DropShadow(40.0f0, 28.0f0, 48.0f0, 32.0f0, 6.0f0, 80.0f0, 0.0f0, 0.0f0, 4.0f0, true),
              Fill(rgba(0, 0, 0, 160)))
        check_gl_vs_ref(list5, (fb, ssaa) -> _ref_render_shadow!(fb, 40.0f0, 28.0f0, 48.0f0, 32.0f0, 6.0f0, 80.0f0, 0.0f0, 0.0f0, 4.0f0, true, rgba(0, 0, 0, 160); ssaa2x2 = ssaa))

        # 5. Scissor-clipped shadow
        list6 = DrawList(8)
        set_clip!(list6, 20.0f0, 20.0f0, 60.0f0, 50.0f0)
        draw!(list6, _GS.DropShadow(30.0f0, 24.0f0, 64.0f0, 48.0f0, 6.0f0, 12.0f0, 2.0f0, 4.0f0, 4.0f0, false),
              Fill(rgba(255, 180, 40, 180)))
        reset_clip!(list6)
        check_gl_vs_ref(list6, (fb, ssaa) -> _ref_render_shadow!(fb, 30.0f0, 24.0f0, 64.0f0, 48.0f0, 6.0f0, 12.0f0, 2.0f0, 4.0f0, 4.0f0, false, rgba(255, 180, 40, 180), (20, 20, 60, 50); ssaa2x2 = ssaa))

        # 6. Zero-allocation steady-state execute! with shadows AND subsequent non-shadow frame (state restored)
        @test (@allocated execute!(gl, list1, bg)) == 0
        list_plain = DrawList(4)
        draw!(list_plain, Rect(10.0f0, 10.0f0, 40.0f0, 30.0f0), Fill(rgba(200, 50, 80)))
        execute!(gl, list_plain, bg)
        gl_finish!(gl)
        @test gl.mesh.sdf_count == Int32(0)
        @test gl_read_framebuffer!(gl, pix_gl)
        gx = clamp(floor(Int, 25.5f0 * sx), 0, dw - 1)
        gy = clamp(floor(Int, 25.5f0 * sy), 0, dh - 1)
        @test _gs_px_at(pix_gl, dw, gx, gy) == rgba(200, 50, 80).argb
        @test (@allocated execute!(gl, list_plain, bg)) == 0
    finally
        gl_destroy!(gl)
    end
end
