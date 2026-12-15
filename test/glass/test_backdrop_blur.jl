# Glassmorphism backdrop blur tests: GL Dual Kawase + CPU/Tiled tint fallback (ADR-0015 D6 + D7, PR 07).
#
# Everything here stays unexported until PR 08, accessed via Strata.X.

const _GB = Strata

@inline _gb_px_at(pix::Vector{UInt32}, w::Int, x::Int, y::Int)::UInt32 = pix[y * w + x + 1]
@inline _gb_ch_a(p::UInt32)::Int = Int((p >> 24) & 0xff)
@inline _gb_ch_r(p::UInt32)::Int = Int((p >> 16) & 0xff)
@inline _gb_ch_g(p::UInt32)::Int = Int((p >> 8) & 0xff)
@inline _gb_ch_b(p::UInt32)::Int = Int(p & 0xff)

function _gb_frame_metrics(pixels::Vector{UInt32}, w::Int, h::Int, bg_argb::UInt32)
    hash = UInt64(0xcbf29ce484222325)
    prime = UInt64(0x100000001b3)
    non_bg = 0
    sum_r = Int64(0)
    sum_g = Int64(0)
    sum_b = Int64(0)
    @inbounds for px in pixels
        hash = (hash ⊻ UInt64(px)) * prime
        if px != bg_argb
            non_bg += 1
        end
        sum_r += Int64((px >> 16) & 0xff)
        sum_g += Int64((px >> 8) & 0xff)
        sum_b += Int64(px & 0xff)
    end
    return (width = w, height = h, fnv1a64 = "0x" * string(hash, base = 16, pad = 16),
            non_bg = non_bg, sum_r = sum_r, sum_g = sum_g, sum_b = sum_b)
end

function _gb_build_golden_scene!(list::DrawList)::Nothing
    reset!(list)
    draw!(list, Rect(8.0f0, 8.0f0, 52.0f0, 80.0f0), Fill(rgba(210, 55, 65)))
    draw!(list, Rect(68.0f0, 8.0f0, 52.0f0, 80.0f0), Fill(rgba(45, 130, 225)))
    # Rounded backdrop fallback card (uses fallback_alpha=0xb0, NOT tint alpha=40)
    draw!(list, _GB.BackdropBlur(16.0f0, 14.0f0, 64.0f0, 44.0f0, 10.0f0, 18.0f0, 0.03f0, 1.2f0, 0xb0, 0x00, false),
          Fill(rgba(20, 28, 56, 40)))
    # Sharp-cornered backdrop fallback clipped by rounded-clip bbox + rect scissor
    set_clip!(list, 40.0f0, 46.0f0, 76.0f0, 44.0f0)
    _GB.set_rounded_clip!(list, 48.0f0, 50.0f0, 64.0f0, 36.0f0, 8.0f0)
    draw!(list, _GB.BackdropBlur(36.0f0, 44.0f0, 84.0f0, 48.0f0, 0.0f0, 24.0f0, 0.02f0, 1.0f0, 0x90, 0x02, true),
          Fill(rgba(235, 190, 70, 20)))
    reset_clip!(list)
    return nothing
end

@testset "Glass backdrop blur: CPU/Tiled fallback semantics, clipping, parity & golden" begin
    atlas = empty_sdf_atlas()
    w, h = 128, 96
    bg = rgba(12, 18, 32)
    bg_argb = bg.argb | 0xff000000

    # 1. Uses tint RGB at fallback_alpha (_pad2), NOT tint.a
    list = DrawList(16)
    draw!(list, _GB.BackdropBlur(20.0f0, 16.0f0, 40.0f0, 28.0f0, 0.0f0, 16.0f0, 0.02f0, 1.0f0, 0x80, 0x00, false),
          Fill(rgba(200, 100, 40, 10)))
    fb_cpu = Framebuffer(w, h); clear!(fb_cpu, bg)
    execute!(fb_cpu, list, atlas)

    fb_ref = Framebuffer(w, h); clear!(fb_ref, bg)
    rasterize!(fb_ref, Rect(20.0f0, 16.0f0, 40.0f0, 28.0f0), Fill(rgba(200, 100, 40, 128)))
    @test fb_cpu.pixels == fb_ref.pixels
    @test _gb_px_at(fb_cpu.pixels, w, 40, 30) != bg_argb

    # Direct rasterize!(fb, BackdropBlur, Fill) matches execute!
    fb_dir = Framebuffer(w, h); clear!(fb_dir, bg)
    rasterize!(fb_dir, _GB.BackdropBlur(20.0f0, 16.0f0, 40.0f0, 28.0f0, 0.0f0, 16.0f0, 0.02f0, 1.0f0, 0x80, 0x00, false),
               Fill(rgba(200, 100, 40, 10)))
    @test fb_dir.pixels == fb_cpu.pixels

    # 2. Corner radius masking + clamped pill radius
    reset!(list)
    draw!(list, _GB.BackdropBlur(20.0f0, 16.0f0, 40.0f0, 28.0f0, 12.0f0, 16.0f0, 0.0f0, 1.0f0, 0xc0, 0x00, false),
          Fill(rgba(220, 80, 90, 255)))
    clear!(fb_cpu, bg); execute!(fb_cpu, list, atlas)
    clear!(fb_ref, bg); rasterize!(fb_ref, RoundedRect(20.0f0, 16.0f0, 40.0f0, 28.0f0, 12.0f0), Fill(rgba(220, 80, 90, 192)))
    @test fb_cpu.pixels == fb_ref.pixels
    @test _gb_px_at(fb_cpu.pixels, w, 20, 16) == bg_argb   # corner outside rounded mask
    @test _gb_px_at(fb_cpu.pixels, w, 40, 30) != bg_argb   # interior painted

    # Pill clamp (radius > min(w,h)/2)
    reset!(list)
    draw!(list, _GB.BackdropBlur(20.0f0, 16.0f0, 40.0f0, 20.0f0, 99.0f0, 16.0f0, 0.0f0, 1.0f0, 0xff, 0x00, false),
          Fill(rgba(90, 200, 120, 0)))
    clear!(fb_cpu, bg); execute!(fb_cpu, list, atlas)
    clear!(fb_ref, bg); rasterize!(fb_ref, RoundedRect(20.0f0, 16.0f0, 40.0f0, 20.0f0, 10.0f0), Fill(rgba(90, 200, 120, 255)))
    @test fb_cpu.pixels == fb_ref.pixels

    # 3. fallback_alpha = 0 (no-op) and fallback_alpha = 255 (opaque RGB replacement even if tint.a == 0)
    reset!(list)
    draw!(list, _GB.BackdropBlur(10.0f0, 10.0f0, 30.0f0, 20.0f0, 6.0f0, 12.0f0, 0.0f0, 1.0f0, 0x00, 0x00, false),
          Fill(rgba(255, 255, 255, 255)))
    clear!(fb_cpu, bg); execute!(fb_cpu, list, atlas)
    @test all(==(bg_argb), fb_cpu.pixels)

    reset!(list)
    draw!(list, _GB.BackdropBlur(10.0f0, 10.0f0, 30.0f0, 20.0f0, 0.0f0, 12.0f0, 0.0f0, 1.0f0, 0xff, 0x00, false),
          Fill(rgba(180, 90, 30, 0)))
    clear!(fb_cpu, bg); execute!(fb_cpu, list, atlas)
    @test _gb_px_at(fb_cpu.pixels, w, 20, 20) == rgba(180, 90, 30, 255).argb

    # 4. Scissor + rounded-clip bbox interaction + reset_clip!
    reset!(list)
    set_clip!(list, 20.0f0, 16.0f0, 60.0f0, 50.0f0)
    _GB.set_rounded_clip!(list, 40.0f0, 30.0f0, 60.0f0, 50.0f0, 12.0f0)
    draw!(list, _GB.BackdropBlur(10.0f0, 10.0f0, 100.0f0, 80.0f0, 0.0f0, 16.0f0, 0.0f0, 1.0f0, 0xff, 0x00, false),
          Fill(rgba(240, 70, 50)))
    reset_clip!(list)
    draw!(list, _GB.BackdropBlur(4.0f0, 4.0f0, 8.0f0, 8.0f0, 0.0f0, 8.0f0, 0.0f0, 1.0f0, 0xff, 0x00, false),
          Fill(rgba(50, 210, 90)))
    clear!(fb_cpu, bg); execute!(fb_cpu, list, atlas)
    @test _gb_px_at(fb_cpu.pixels, w, 50, 40) == rgba(240, 70, 50).argb
    @test _gb_px_at(fb_cpu.pixels, w, 30, 40) == bg_argb # clipped by rclip x0=40
    @test _gb_px_at(fb_cpu.pixels, w, 85, 40) == bg_argb # clipped by rect x1=80
    @test _gb_px_at(fb_cpu.pixels, w, 6, 6) == rgba(50, 210, 90).argb # reset_clip! restored

    # 5. Degenerate / zero / negative / NaN / Inf / huge inputs (no crash, sanitized)
    reset!(list)
    col_ok = rgba(200, 120, 80, 180)
    draw!(list, _GB.BackdropBlur(10.0f0, 10.0f0, 0.0f0, 20.0f0, 4.0f0, 8.0f0, 0.0f0, 1.0f0, 0xff, 0x00, false), Fill(col_ok))
    draw!(list, _GB.BackdropBlur(10.0f0, 10.0f0, 20.0f0, -5.0f0, 4.0f0, 8.0f0, 0.0f0, 1.0f0, 0xff, 0x00, false), Fill(col_ok))
    draw!(list, _GB.BackdropBlur(NaN32, 10.0f0, 20.0f0, 20.0f0, NaN32, Inf32, Inf32, NaN32, 0xff, 0xff, false), Fill(col_ok))
    draw!(list, _GB.BackdropBlur(10.0f0, Inf32, 20.0f0, 20.0f0, -3.0f0, -8.0f0, -1.0f0, -Inf32, 0xff, 0x00, false), Fill(col_ok))
    push_cmd!(list, DrawCommand(2.0f38, 2.0f38, 2.0f38, 2.0f38, 8.0f0, 0.05f0, 4.0f0, col_ok, _GB.CMD_BLUR_BACKDROP, 0x00, 0x80, 0xff))
    clear!(fb_cpu, bg); execute!(fb_cpu, list, atlas)
    @test all(==(bg_argb), fb_cpu.pixels)

    # Extreme finite rect covering viewport (-1f20, -1f20, 2f20, 2f20) with large radius
    reset!(list)
    push_cmd!(list, DrawCommand(-1.0f20, -1.0f20, 2.0f20, 2.0f20, 12.0f0, 0.02f0, 16.0f0,
                                rgba(60, 150, 220, 50), _GB.CMD_BLUR_BACKDROP, 0x00, 0x80, 0xff))
    clear!(fb_cpu, bg); execute!(fb_cpu, list, atlas)
    @test _gb_px_at(fb_cpu.pixels, w, 0, 0) == rgba(60, 150, 220, 255).argb
    @test _gb_px_at(fb_cpu.pixels, w, w - 1, h - 1) == rgba(60, 150, 220, 255).argb

    # 6. _cmd_y_bounds for 0x14
    c_norm = DrawCommand(10.0f0, 12.0f0, 30.0f0, 20.0f0, 8.0f0, 0.0f0, 4.0f0, col_ok, _GB.CMD_BLUR_BACKDROP, 0x00, 0x80, 0x80)
    @test _GB._cmd_y_bounds(c_norm, atlas, Int32(h)) == (Int32(11), Int32(33))
    c_zero = DrawCommand(10.0f0, 12.0f0, 30.0f0, 20.0f0, 8.0f0, 0.0f0, 4.0f0, col_ok, _GB.CMD_BLUR_BACKDROP, 0x00, 0x80, 0x00)
    @test _GB._cmd_y_bounds(c_zero, atlas, Int32(h)) == (Int32(0), Int32(0))
    c_nan = DrawCommand(10.0f0, NaN32, 30.0f0, 20.0f0, 8.0f0, 0.0f0, 4.0f0, col_ok, _GB.CMD_BLUR_BACKDROP, 0x00, 0x80, 0x80)
    @test _GB._cmd_y_bounds(c_nan, atlas, Int32(h)) == (Int32(0), Int32(0))

    # 7. Tiled parity across ntiles 1..48 + golden checksum
    glist = DrawList(32)
    _gb_build_golden_scene!(glist)
    fb_g_cpu = Framebuffer(w, h); clear!(fb_g_cpu, bg)
    execute!(fb_g_cpu, glist, atlas)
    for nt in (1, 2, 3, 4, 7, 8, 16, 32, 48)
        fb_t = Framebuffer(w, h); clear!(fb_t, bg)
        work = TileWork(fb_t; ntiles = nt)
        execute_tiled!(fb_t, glist, atlas, work)
        @test fb_t.pixels == fb_g_cpu.pixels
    end

    golden_path = joinpath(@__DIR__, "..", "golden", "glass_backdrop_fallback_v1.txt")
    @test isfile(golden_path)
    m = _gb_frame_metrics(fb_g_cpu.pixels, w, h, bg_argb)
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

    # 8. Multi-threaded parity across 1, 2, 4 threads
    proj_dir = dirname(dirname(@__DIR__))
    for nt_threads in (2, 4)
        mt_code = """
        using Strata
        const _GB = Strata
        atlas = empty_sdf_atlas()
        w, h = 128, 96
        bg = rgba(12, 18, 32)
        list = DrawList(32)
        draw!(list, Rect(8.0f0, 8.0f0, 52.0f0, 80.0f0), Fill(rgba(210, 55, 65)))
        draw!(list, Rect(68.0f0, 8.0f0, 52.0f0, 80.0f0), Fill(rgba(45, 130, 225)))
        draw!(list, _GB.BackdropBlur(16.0f0, 14.0f0, 64.0f0, 44.0f0, 10.0f0, 18.0f0, 0.03f0, 1.2f0, 0xb0, 0x00, false),
              Fill(rgba(20, 28, 56, 40)))
        set_clip!(list, 40.0f0, 46.0f0, 76.0f0, 44.0f0)
        _GB.set_rounded_clip!(list, 48.0f0, 50.0f0, 64.0f0, 36.0f0, 8.0f0)
        draw!(list, _GB.BackdropBlur(36.0f0, 44.0f0, 84.0f0, 48.0f0, 0.0f0, 24.0f0, 0.02f0, 1.0f0, 0x90, 0x02, true),
              Fill(rgba(235, 190, 70, 20)))
        reset_clip!(list)
        fb_c = Framebuffer(w, h); clear!(fb_c, bg); execute!(fb_c, list, atlas)
        for nt in (1, 4, 16, 48)
            fb_t = Framebuffer(w, h); clear!(fb_t, bg)
            execute_tiled!(fb_t, list, atlas, TileWork(fb_t; ntiles = nt))
            fb_t.pixels == fb_c.pixels || error("parity mismatch for ntiles=\$nt")
        end
        println("PARITY_OK")
        """
        out = read(`$(Base.julia_cmd()) -t $nt_threads --startup-file=no --project=$proj_dir -e $mt_code`, String)
        @test occursin("PARITY_OK", out)
    end
end

@testset "Glass backdrop blur: GL CPU-side logic, budget, reuse & batching" begin
    # 1. isbits, sizes, no new exports
    @test sizeof(DrawCommand) == 36
    @test sizeof(Vertex) == 24
    @test sizeof(_GB.SdfParams) == 48
    for T in (_GB.GLGlassPool, _GB.BlurOp, _GB.GLBlurState, BatchCmd, _GB.SdfParams)
        @test isbitstype(T)
    end
    exported = Set(names(Strata))
    for s in (:GLGlassPool, :BlurOp, :GLBlurState, :MAX_BACKDROP_BLURS,
              :_blur_select_levels, :_blur_kawase_offset, :_blur_clamp_grain,
              :_pack_backdrop_sdf_params, :_tess_backdrop_blur!,
              :_gl_restore_blur_state!, :_gl_run_backdrop_blur!)
        @test !(s in exported)
        @test isdefined(Strata, s)
    end

    # 2. Level selection (radius 0..huge, quality-cap bits, hard cap 4)
    @test _GB._blur_select_levels(0.0f0, 0x00) == Int32(0)
    @test _GB._blur_select_levels(-5.0f0, 0x03) == Int32(0)
    @test _GB._blur_select_levels(NaN32, 0x03) == Int32(0)
    @test _GB._blur_select_levels(Inf32, 0x03) == Int32(0)
    @test _GB._blur_select_levels(1.0f0, 0x00) == Int32(2)
    @test _GB._blur_select_levels(16.0f0, 0x00) == Int32(2)
    @test _GB._blur_select_levels(16.01f0, 0x00) == Int32(3)
    @test _GB._blur_select_levels(40.0f0, 0x00) == Int32(3)
    @test _GB._blur_select_levels(40.01f0, 0x00) == Int32(3) # auto caps at 3
    @test _GB._blur_select_levels(1000.0f0, 0x00) == Int32(3)
    @test _GB._blur_select_levels(40.01f0, 0x03) == Int32(4) # forced 4 via quality bits
    @test _GB._blur_select_levels(1000.0f0, 0x03) == Int32(4)
    @test _GB._blur_select_levels(40.0f0, 0x01) == Int32(1)
    @test _GB._blur_select_levels(40.0f0, 0x02) == Int32(2)
    @test _GB._blur_select_levels(1000.0f0, 0xff) == Int32(4) # masked to 2 bits, hard cap 4

    # 3. Kawase kernel offsets
    @test _GB._blur_kawase_offset(0.0f0, Int32(2)) == 0.0f0
    @test _GB._blur_kawase_offset(16.0f0, Int32(0)) == 0.0f0
    @test _GB._blur_kawase_offset(16.0f0, Int32(2)) ≈ 2.0f0
    @test _GB._blur_kawase_offset(16.01f0, Int32(3)) < _GB._blur_kawase_offset(16.0f0, Int32(2))
    @test _GB._blur_kawase_offset(40.0f0, Int32(3)) ≈ 2.5f0
    @test _GB._blur_kawase_offset(40.01f0, Int32(4)) < _GB._blur_kawase_offset(40.0f0, Int32(3))
    @test _GB._blur_kawase_offset(0.5f0, Int32(2)) == 0.25f0
    @test _GB._blur_kawase_offset(500.0f0, Int32(4)) == 3.0f0
    @test _GB._blur_kawase_offset(4.0f0, Int32(2)) < _GB._blur_kawase_offset(8.0f0, Int32(2))

    # 4. Saturation decode & grain clamp
    @test _GB._unpack_saturation(0x80) == 1.0f0
    @test _GB._unpack_saturation(0x00) == 0.0f0
    @test isapprox(_GB._unpack_saturation(0xff), 255.0f0 / 128.0f0; atol = 1.0f-6)
    @test _GB._blur_clamp_grain(-0.5f0) == 0.0f0
    @test _GB._blur_clamp_grain(NaN32) == 0.0f0
    @test _GB._blur_clamp_grain(Inf32) == 0.0f0
    @test _GB._blur_clamp_grain(0.05f0) == 0.05f0
    @test _GB._blur_clamp_grain(0.1f0) == 0.1f0
    @test _GB._blur_clamp_grain(0.5f0) == 0.1f0
    @test _GB._blur_clamp_grain(1.0f0) == 0.1f0

    p_bd = _GB._pack_backdrop_sdf_params(10.0f0, 20.0f0, 60.0f0, 40.0f0, 8.0f0, 0x80, 0.75f0, 0xa0)
    @test (p_bd.cx, p_bd.cy, p_bd.hx, p_bd.hy) == (40.0f0, 40.0f0, 30.0f0, 20.0f0)
    @test p_bd.radius == 8.0f0 && p_bd.sigma == 1.0f0 && p_bd.spread == 0.1f0
    @test isapprox(p_bd.dx, Float32(0xa0) / 255.0f0; atol = 1.0f-6)

    # 5. MAX_BACKDROP_BLURS budget (8th blurs, 9th falls back)
    atlas = empty_sdf_atlas()
    mesh = MeshBuffer(4096, 16384, 64)
    list = DrawList(32)
    W = Int32(320); H = Int32(240)
    draw!(list, Rect(0.0f0, 0.0f0, 320.0f0, 240.0f0), Fill(rgba(20, 30, 50)))
    for i in 1:8
        draw!(list, _GB.BackdropBlur(Float32(i * 10), 20.0f0, 40.0f0, 40.0f0, 6.0f0, 16.0f0, 0.02f0, 1.0f0, 0x90, 0x00, false),
              Fill(rgba(255, 255, 255, 40)))
    end
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.blur_count == Int32(8)
    @test mesh.blur_fallback_count == Int32(0)
    bcount_8 = mesh.bcount

    # Add 9th blur: falls back without incrementing blur_count or splitting batch
    draw!(list, _GB.BackdropBlur(120.0f0, 80.0f0, 50.0f0, 40.0f0, 6.0f0, 16.0f0, 0.02f0, 1.0f0, 0x90, 0x00, false),
          Fill(rgba(255, 255, 255, 40)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.blur_count == Int32(8)
    @test mesh.blur_fallback_count == Int32(1)
    @test mesh.bcount == bcount_8

    # 6. Reuse bit: 1 capture + 9 siblings -> blur_count == 1, blur_reuse_count == 9, union bbox
    reset!(list)
    draw!(list, Rect(0.0f0, 0.0f0, 320.0f0, 240.0f0), Fill(rgba(20, 30, 50)))
    draw!(list, _GB.BackdropBlur(10.0f0, 20.0f0, 30.0f0, 40.0f0, 4.0f0, 12.0f0, 0.01f0, 1.0f0, 0x80, 0x00, false),
          Fill(rgba(255, 255, 255, 40)))
    for k in 1:9
        draw!(list, _GB.BackdropBlur(Float32(10 + k * 20), 20.0f0, 30.0f0, 40.0f0, 4.0f0, 12.0f0, 0.01f0, 1.0f0, 0x80, 0x00, true),
              Fill(rgba(255, 255, 255, 40)))
    end
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.blur_count == Int32(1)
    @test mesh.blur_reuse_count == Int32(9)
    @test mesh.blur_fallback_count == Int32(0)
    @test mesh.bcount == Int32(2) # batch 1 = background rect, batch 2 = capturing blur + 9 reusing quads
    op1 = mesh.blur_ops[1]
    @test (op1.x0, op1.y0, op1.x1, op1.y1) == (10.0f0, 20.0f0, 220.0f0, 60.0f0)
    @test op1.reuse_count == Int32(9)

    # Reuse as very first blur promotes to a capture
    reset!(list)
    draw!(list, _GB.BackdropBlur(10.0f0, 20.0f0, 30.0f0, 40.0f0, 4.0f0, 12.0f0, 0.01f0, 1.0f0, 0x80, 0x00, true),
          Fill(rgba(255, 255, 255, 40)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.blur_count == Int32(1)
    @test mesh.blur_reuse_count == Int32(0)

    # 7. Pool sizing & realloc only on resize
    ws, hs = _GB._glass_pool_dims(Int32(301), Int32(199))
    @test ws == (Int32(301), Int32(151), Int32(76), Int32(38), Int32(19))
    @test hs == (Int32(199), Int32(100), Int32(50), Int32(25), Int32(13))
    ws1, hs1 = _GB._glass_pool_dims(Int32(1), Int32(1))
    @test ws1 == (Int32(1), Int32(1), Int32(1), Int32(1), Int32(1))
    @test hs1 == (Int32(1), Int32(1), Int32(1), Int32(1), Int32(1))

    @test _GB._glass_pool_needs_realloc(_GB._EMPTY_GLASS_POOL, Int32(320), Int32(240))
    ready_pool = _GB.GLGlassPool(
        (UInt32(1), UInt32(2), UInt32(3), UInt32(4), UInt32(5)),
        (UInt32(1), UInt32(2), UInt32(3), UInt32(4), UInt32(5)),
        ws, hs, UInt32(1), UInt32(1), Cint(0), Cint(1), Cint(2), Cint(3),
        Int32(301), Int32(199), true, false
    )
    @test !_GB._glass_pool_needs_realloc(ready_pool, Int32(301), Int32(199))
    @test _GB._glass_pool_needs_realloc(ready_pool, Int32(302), Int32(199))

    # 8. Per-level scissor region & shrinking margin containment
    off = _GB._blur_kawase_offset(24.0f0, Int32(3))
    m0 = _GB._blur_total_margin(off, Int32(3))
    @test m0 > Int32(4)
    m_cur = m0
    for k in 1:3
        m_next = max(m_cur - _GB._blur_reach_down(off, Int32(k - 1)), Int32(2))
        @test m_next < m_cur
        m_cur = m_next
    end
    for k in 3:-1:1
        m_next = max(m_cur - _GB._blur_reach_up(off, Int32(k - 1)), Int32(2))
        @test m_next < m_cur
        m_cur = m_next
    end
    @test m_cur == Int32(4)
    bx0, by0, bx1, by1 = _GB._blur_level_box(Int32(100), Int32(100), Int32(200), Int32(180),
                                              m0, Int32(640), Int32(480), Int32(320), Int32(240))
    @test 0 <= bx0 < bx1 <= 320 && 0 <= by0 < by1 <= 240

    # 9. SdfParams overflow fallback
    list_ov = DrawList(4120)
    sh = _GB.DropShadow(10.0f0, 10.0f0, 20.0f0, 20.0f0, 2.0f0, 4.0f0, 0.0f0, 0.0f0, 0.0f0, false)
    for _ in 1:4096
        draw!(list_ov, sh, Fill(rgba(0, 0, 0, 1)))
    end
    draw!(list_ov, _GB.BackdropBlur(20.0f0, 20.0f0, 40.0f0, 30.0f0, 6.0f0, 12.0f0, 0.0f0, 1.0f0, 0x80, 0x00, false),
          Fill(rgba(40, 80, 160, 40)))
    tessellate!(mesh, list_ov, atlas, W, H)
    @test mesh.sdf_overflow_count == Int32(1)
    @test mesh.blur_fallback_count == Int32(1)
    @test mesh.blur_count == Int32(0)

    # 10. No-blur scenes produce identical MeshBuffer
    list_plain = DrawList(16)
    draw!(list_plain, Rect(10.0f0, 10.0f0, 80.0f0, 60.0f0), Fill(rgba(200, 60, 80)))
    draw!(list_plain, RoundedRect(20.0f0, 20.0f0, 40.0f0, 30.0f0, 6.0f0), Stroke(rgba(255, 255, 255), 2.0f0))
    tessellate!(mesh, list_plain, atlas, W, H)
    @test mesh.blur_count == Int32(0)
    @test mesh.blur_reuse_count == Int32(0)
    @test mesh.blur_fallback_count == Int32(0)
    @test all(i -> mesh.batches[i].blur_op == 0x00, 1:Int(mesh.bcount))
end

@testset "Glass backdrop blur: GLSL source checks" begin
    kvert = _GB._GL_KAWASE_VERT_SRC
    kfrag = _GB._GL_KAWASE_FRAG_SRC
    fsrc = _GB._GL_FRAG_SRC

    @test occursin("#version 330 core", kvert)
    @test occursin("gl_VertexID", kvert)

    @test occursin("#version 330 core", kfrag)
    @test occursin("uPassDir == 0", kfrag)
    @test occursin("* 4.0", kfrag)
    @test occursin("1.0 / 8.0", kfrag)
    @test occursin("* 2.0", kfrag)
    @test occursin("1.0 / 12.0", kfrag)

    @test occursin("uniform sampler2D uBackdrop;", fsrc)
    @test occursin("uniform int uBackdropReady;", fsrc)
    @test occursin("vMode > 4103.5", fsrc)
    @test occursin("0.2126, 0.7152, 0.0722", fsrc)
    @test occursin("uBackdropReady == 0", fsrc)
    @test occursin("pcgHash(gpx.x + pcgHash(gpx.y))", fsrc)
    @test occursin("1.0 - smoothstep(-bw, bw, bd)", fsrc)

    clip_pos = findfirst("if (uRClipParam >= 0)", fsrc)
    blur_pos = findfirst("vMode > 4103.5", fsrc)
    @test clip_pos !== nothing && blur_pos !== nothing
    @test first(blur_pos) < first(clip_pos)
    @test length(findall("FragColor = outColor;", fsrc)) == 1
end

@testset "Glass backdrop blur: hidden GL readback, state restore & 0 B/frame" begin
    atlas = empty_sdf_atlas()
    W = 160; H = 120
    gl = try
        gl_create_backend("Glass backdrop blur", W, H, atlas; vsync = false, hidden = true)
    catch
        nothing
    end
    if gl !== nothing
        try
            bg = rgba(16, 24, 40)
            p = gl.procs
            pix_gl = Vector{UInt32}(undef, Int(gl.drawable_width) * Int(gl.drawable_height))
            dw = Int(gl.drawable_width)
            dh = Int(gl.drawable_height)
            sx = Float32(dw) / Float32(W)
            sy = Float32(dh) / Float32(H)
            px_gl(x, y) = _gb_px_at(pix_gl, dw,
                                    clamp(floor(Int, (Float32(x) + 0.5f0) * sx), 0, dw - 1),
                                    clamp(floor(Int, (Float32(y) + 0.5f0) * sy), 0, dh - 1))

            # 0. Fresh GLBackend with no-blur scene never creates glass_pool
            list_noblur = DrawList(8)
            draw!(list_noblur, Rect(10.0f0, 10.0f0, 40.0f0, 30.0f0), Fill(rgba(200, 60, 80)))
            execute!(gl, list_noblur, bg)
            gl_finish!(gl)
            @test !gl.glass_pool.ready && !gl.glass_pool.failed
            @test gl.glass_pool.kawase_prog == UInt32(0)

            # 1. Sharp vertical red/blue edge blurred smoothly, outside untouched, corner masked
            list1 = DrawList(16)
            draw!(list1, Rect(0.0f0, 0.0f0, 80.0f0, Float32(H)), Fill(rgba(220, 30, 30)))
            draw!(list1, Rect(80.0f0, 0.0f0, 80.0f0, Float32(H)), Fill(rgba(30, 60, 220)))
            draw!(list1, _GB.BackdropBlur(40.0f0, 24.0f0, 80.0f0, 72.0f0, 14.0f0, 20.0f0, 0.0f0, 1.0f0, 0x80, 0x00, false),
                  Fill(rgba(255, 255, 255, 0)))
            execute!(gl, list1, bg)
            gl_finish!(gl)
            @test gl.glass_pool.ready
            @test gl_read_framebuffer!(gl, pix_gl)

            # Outside blur rect retains sharp red/blue edge
            @test _gb_ch_r(px_gl(20, 60)) > 200 && _gb_ch_b(px_gl(20, 60)) < 50
            @test _gb_ch_b(px_gl(140, 60)) > 200 && _gb_ch_r(px_gl(140, 60)) < 50
            # Rounded corner at (41, 25) stays red (outside SDF)
            @test _gb_ch_r(px_gl(41, 25)) > 200 && _gb_ch_b(px_gl(41, 25)) < 50
            # Across the seam at x=79..80 inside blur rect, red and blue bleed together smoothly
            seam_l = px_gl(79, 60)
            seam_r = px_gl(80, 60)
            @test _gb_ch_r(seam_l) > 60 && _gb_ch_b(seam_l) > 60
            @test _gb_ch_r(seam_r) > 60 && _gb_ch_b(seam_r) > 60

            # 2. GL state restored after blur batch
            prog_ref = Ref{Cint}(0); vao_ref = Ref{Cint}(0)
            rfbo_ref = Ref{Cint}(0); dfbo_ref = Ref{Cint}(0)
            act_ref = Ref{Cint}(0); tex0_ref = Ref{Cint}(0); tex3_ref = Ref{Cint}(0)
            vp_buf = zeros(Cint, 4)
            ccall(p.glGetIntegerv, Cvoid, (UInt32, Ref{Cint}), _GB.GL_CURRENT_PROGRAM, prog_ref)
            ccall(p.glGetIntegerv, Cvoid, (UInt32, Ref{Cint}), _GB.GL_VERTEX_ARRAY_BINDING, vao_ref)
            ccall(p.glGetIntegerv, Cvoid, (UInt32, Ref{Cint}), _GB.GL_READ_FRAMEBUFFER_BINDING, rfbo_ref)
            ccall(p.glGetIntegerv, Cvoid, (UInt32, Ref{Cint}), _GB.GL_DRAW_FRAMEBUFFER_BINDING, dfbo_ref)
            ccall(p.glGetIntegerv, Cvoid, (UInt32, Ref{Cint}), _GB.GL_ACTIVE_TEXTURE, act_ref)
            ccall(p.glGetIntegerv, Cvoid, (UInt32, Ptr{Cint}), _GB.GL_VIEWPORT, vp_buf)
            ccall(p.glGetIntegerv, Cvoid, (UInt32, Ref{Cint}), _GB.GL_TEXTURE_BINDING_2D, tex0_ref)
            ccall(p.glActiveTexture, Cvoid, (UInt32,), _GB.GL_TEXTURE3)
            ccall(p.glGetIntegerv, Cvoid, (UInt32, Ref{Cint}), _GB.GL_TEXTURE_BINDING_2D, tex3_ref)
            ccall(p.glActiveTexture, Cvoid, (UInt32,), _GB.GL_TEXTURE0)
            @test UInt32(prog_ref[]) == gl.program
            @test UInt32(vao_ref[]) == gl.vao
            @test rfbo_ref[] == Cint(0) && dfbo_ref[] == Cint(0)
            @test UInt32(act_ref[]) == _GB.GL_TEXTURE0
            @test UInt32(tex0_ref[]) == gl.atlas_tex
            @test tex3_ref[] == Cint(0)
            @test vp_buf == Cint[0, 0, dw, dh]
            @test ccall(p.glIsEnabled, UInt8, (UInt32,), _GB.GL_SCISSOR_TEST) == _GB.GL_FALSE
            @test ccall(p.glIsEnabled, UInt8, (UInt32,), _GB.GL_BLEND) == _GB.GL_TRUE

            # 3. Tint composited over blurred backdrop
            list_tint = DrawList(16)
            draw!(list_tint, Rect(0.0f0, 0.0f0, Float32(W), Float32(H)), Fill(rgba(20, 40, 80)))
            draw!(list_tint, _GB.BackdropBlur(30.0f0, 20.0f0, 100.0f0, 80.0f0, 8.0f0, 16.0f0, 0.0f0, 1.0f0, 0x80, 0x00, false),
                  Fill(rgba(240, 200, 40, 128)))
            execute!(gl, list_tint, bg); gl_finish!(gl)
            @test gl_read_framebuffer!(gl, pix_gl)
            pt = px_gl(80, 60)
            @test _gb_ch_r(pt) > 100 && _gb_ch_g(pt) > 100

            # 4. Saturation = 0.0 produces grayscale
            list_sat = DrawList(16)
            draw!(list_sat, Rect(0.0f0, 0.0f0, Float32(W), Float32(H)), Fill(rgba(220, 40, 20)))
            draw!(list_sat, _GB.BackdropBlur(30.0f0, 20.0f0, 100.0f0, 80.0f0, 0.0f0, 12.0f0, 0.0f0, 0.0f0, 0x80, 0x00, false),
                  Fill(rgba(0, 0, 0, 0)))
            execute!(gl, list_sat, bg); gl_finish!(gl)
            @test gl_read_framebuffer!(gl, pix_gl)
            ps = px_gl(80, 60)
            @test abs(_gb_ch_r(ps) - _gb_ch_g(ps)) <= 2 && abs(_gb_ch_g(ps) - _gb_ch_b(ps)) <= 2

            # 5. Frost grain introduces deterministic spatial variation
            list_g0 = DrawList(8); list_g1 = DrawList(8)
            for (l, gr) in ((list_g0, 0.0f0), (list_g1, 0.1f0))
                draw!(l, Rect(0.0f0, 0.0f0, Float32(W), Float32(H)), Fill(rgba(120, 120, 120)))
                draw!(l, _GB.BackdropBlur(30.0f0, 20.0f0, 100.0f0, 80.0f0, 0.0f0, 10.0f0, gr, 1.0f0, 0x80, 0x00, false),
                      Fill(rgba(0, 0, 0, 0)))
            end
            execute!(gl, list_g0, bg); gl_finish!(gl); gl_read_framebuffer!(gl, pix_gl)
            vals_g0 = Set(_gb_ch_r(px_gl(x, y)) for y in 40:55, x in 50:70)
            execute!(gl, list_g1, bg); gl_finish!(gl); gl_read_framebuffer!(gl, pix_gl)
            vals_g1 = Set(_gb_ch_r(px_gl(x, y)) for y in 40:55, x in 50:70)
            @test length(vals_g0) == 1
            @test length(vals_g1) > 3

            # 6. Reuse bit blurs sibling cards with 1 capture
            list_reuse = DrawList(16)
            draw!(list_reuse, Rect(0.0f0, 0.0f0, 80.0f0, Float32(H)), Fill(rgba(220, 30, 30)))
            draw!(list_reuse, Rect(80.0f0, 0.0f0, 80.0f0, Float32(H)), Fill(rgba(30, 60, 220)))
            draw!(list_reuse, _GB.BackdropBlur(20.0f0, 20.0f0, 50.0f0, 40.0f0, 6.0f0, 16.0f0, 0.0f0, 1.0f0, 0x80, 0x00, false),
                  Fill(rgba(255, 255, 255, 0)))
            draw!(list_reuse, _GB.BackdropBlur(60.0f0, 60.0f0, 60.0f0, 40.0f0, 6.0f0, 16.0f0, 0.0f0, 1.0f0, 0x80, 0x00, true),
                  Fill(rgba(255, 255, 255, 0)))
            execute!(gl, list_reuse, bg); gl_finish!(gl)
            @test gl.mesh.blur_count == Int32(1) && gl.mesh.blur_reuse_count == Int32(1)
            @test gl_read_framebuffer!(gl, pix_gl)
            @test _gb_ch_r(px_gl(79, 80)) > 50 && _gb_ch_b(px_gl(79, 80)) > 50

            # 7. Scissor + PR 06 rounded clip respected
            list_clip = DrawList(16)
            draw!(list_clip, Rect(0.0f0, 0.0f0, Float32(W), Float32(H)), Fill(rgba(20, 30, 50)))
            _GB.set_rounded_clip!(list_clip, 40.0f0, 30.0f0, 80.0f0, 60.0f0, 16.0f0)
            draw!(list_clip, _GB.BackdropBlur(20.0f0, 15.0f0, 120.0f0, 90.0f0, 0.0f0, 12.0f0, 0.0f0, 1.0f0, 0x80, 0x00, false),
                  Fill(rgba(240, 200, 40, 255)))
            reset_clip!(list_clip)
            execute!(gl, list_clip, bg); gl_finish!(gl)
            @test gl_read_framebuffer!(gl, pix_gl)
            @test _gb_ch_r(px_gl(80, 60)) > 200
            @test _gb_ch_r(px_gl(41, 31)) < 40  # rounded-clip corner cutout
            @test _gb_ch_r(px_gl(25, 20)) < 40  # outside rounded clip

            # 8. Over-budget 9th blur falls back deterministically
            list_budget = DrawList(32)
            draw!(list_budget, Rect(0.0f0, 0.0f0, Float32(W), Float32(H)), Fill(rgba(10, 20, 40)))
            for i in 1:8
                draw!(list_budget, _GB.BackdropBlur(Float32(i * 6), 10.0f0, 12.0f0, 12.0f0, 0.0f0, 8.0f0, 0.0f0, 1.0f0, 0x00, 0x00, false),
                      Fill(rgba(0, 0, 0, 0)))
            end
            draw!(list_budget, _GB.BackdropBlur(60.0f0, 40.0f0, 60.0f0, 50.0f0, 0.0f0, 12.0f0, 0.0f0, 1.0f0, 0xff, 0x00, false),
                  Fill(rgba(200, 90, 40, 0)))
            execute!(gl, list_budget, bg); gl_finish!(gl)
            @test gl.mesh.blur_count == Int32(8) && gl.mesh.blur_fallback_count == Int32(1)
            @test gl_read_framebuffer!(gl, pix_gl)
            @test px_gl(90, 65) == rgba(200, 90, 40, 255).argb

            # 9. Simulated pool failure falls back deterministically via uBackdropReady == 0
            saved_pool = gl.glass_pool
            gl.glass_pool = _GB.GLGlassPool(
                saved_pool.fbos, saved_pool.texs, saved_pool.widths, saved_pool.heights,
                saved_pool.kawase_prog, saved_pool.empty_vao,
                saved_pool.u_src, saved_pool.u_halfpixel, saved_pool.u_offset, saved_pool.u_pass_dir,
                gl.drawable_width, gl.drawable_height, false, true
            )
            list_fail = DrawList(8)
            draw!(list_fail, Rect(0.0f0, 0.0f0, Float32(W), Float32(H)), Fill(rgba(10, 20, 40)))
            draw!(list_fail, _GB.BackdropBlur(40.0f0, 30.0f0, 80.0f0, 60.0f0, 0.0f0, 16.0f0, 0.0f0, 1.0f0, 0xff, 0x00, false),
                  Fill(rgba(70, 210, 130, 0)))
            execute!(gl, list_fail, bg); gl_finish!(gl)
            @test gl.mesh.blur_fallback_count == Int32(1)
            @test gl_read_framebuffer!(gl, pix_gl)
            @test px_gl(80, 60) == rgba(70, 210, 130, 255).argb
            gl.glass_pool = saved_pool

            # 10. Steady-state 0 B/frame execute! + gl_resize! pool update
            execute!(gl, list1, bg)
            @test (@allocated execute!(gl, list1, bg)) == 0
            gl_resize!(gl, Int32(192), Int32(144))
            @test gl.glass_pool.ready && gl.glass_pool.base_w == gl.drawable_width && gl.glass_pool.base_h == gl.drawable_height
            execute!(gl, list1, bg)
            @test (@allocated execute!(gl, list1, bg)) == 0
        finally
            gl_destroy!(gl)
        end
    end
end

@testset "Glass backdrop blur: 0 B/frame & static dispatch" begin
    atlas = empty_sdf_atlas()
    w, h = 128, 96
    list = DrawList(32)
    _gb_build_golden_scene!(list)

    fb = Framebuffer(w, h)
    execute!(fb, list, atlas)
    @test (@allocated execute!(fb, list, atlas)) == 0

    work = TileWork(fb; ntiles = 4)
    execute_tiled!(fb, list, atlas, work)
    if Threads.nthreads() == 1
        @test (@allocated execute_tiled!(fb, list, atlas, work)) == 0
    end

    mesh = MeshBuffer(1024, 4096, 32)
    tessellate!(mesh, list, atlas, Int32(w), Int32(h))
    @test (@allocated tessellate!(mesh, list, atlas, Int32(w), Int32(h))) == 0
    tessellate!(mesh, list, atlas, Int32(w), Int32(h), 1.5f0, 1.5f0)
    @test (@allocated tessellate!(mesh, list, atlas, Int32(w), Int32(h), 1.5f0, 1.5f0)) == 0

    if isdefined(Main, :assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(_GB._rasterize_backdrop_fallback!,
            (Framebuffer, Float32, Float32, Float32, Float32, Float32, ColorRGBA, UInt8))
        assert_zero_dynamic_dispatch(_GB._tess_backdrop_blur!,
            (MeshBuffer, Float32, Float32, Float32, Float32, Float32, Float32, Float32, UInt32, UInt8, UInt8, UInt8, Int32, Int32))
        assert_zero_dynamic_dispatch(_GB._blur_select_levels, (Float32, UInt8))
        assert_zero_dynamic_dispatch(_GB._blur_kawase_offset, (Float32, Int32))
        assert_zero_dynamic_dispatch(_GB._pack_backdrop_sdf_params,
            (Float32, Float32, Float32, Float32, Float32, UInt8, Float32, UInt8))
        assert_zero_dynamic_dispatch(_GB._gl_restore_blur_state!, (_GB.GLProcs, _GB.GLBlurState))
        assert_zero_dynamic_dispatch(_GB._gl_run_backdrop_blur!, (GLBackend, _GB.BlurOp, Float32, Float32, _GB.GLBlurState))
        assert_zero_dynamic_dispatch(execute!, (GLBackend, DrawList, ColorRGBA))
        assert_zero_dynamic_dispatch(tessellate!, (MeshBuffer, DrawList, SDFFontAtlas, Int32, Int32))
        assert_zero_dynamic_dispatch(execute!, (Framebuffer, DrawList, SDFFontAtlas))
        assert_zero_dynamic_dispatch(execute_tiled!, (Framebuffer, DrawList, SDFFontAtlas, TileWork))
    end
end
