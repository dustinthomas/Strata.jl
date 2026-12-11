# Glassmorphism rounded clip tests (ADR-0015 D5, tracking issue #54, PR 06).
#
# Everything here stays unexported until PR 08, accessed via Strata.X.

const _GR = Strata

@inline _gr_px_at(pix::Vector{UInt32}, w::Int, x::Int, y::Int)::UInt32 = pix[y * w + x + 1]
@inline _gr_ch_r(p::UInt32)::Int = Int((p >> 16) & 0xff)
@inline _gr_ch_g(p::UInt32)::Int = Int((p >> 8) & 0xff)
@inline _gr_ch_b(p::UInt32)::Int = Int(p & 0xff)

function _gr_frame_metrics(pixels::Vector{UInt32}, w::Int, h::Int, bg_argb::UInt32)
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

function _gr_build_golden_scene!(list::DrawList)::Nothing
    reset!(list)
    draw!(list, Rect(4.0f0, 4.0f0, 20.0f0, 12.0f0), Fill(rgba(180, 60, 60)))
    set_clip!(list, 10.0f0, 10.0f0, 100.0f0, 70.0f0)
    _GR.set_rounded_clip!(list, 20.0f0, 16.0f0, 80.0f0, 60.0f0, 14.0f0)
    draw!(list, Rect(0.0f0, 0.0f0, 128.0f0, 96.0f0), Fill(rgba(40, 140, 220, 200)))
    # Innermost rounded clip wins, intersected with active rect scissor
    _GR.set_rounded_clip!(list, 80.0f0, 40.0f0, 40.0f0, 40.0f0, 10.0f0)
    draw!(list, RoundedRect(70.0f0, 30.0f0, 60.0f0, 60.0f0, 6.0f0),
          _GR.GradientFill(rgba(255, 200, 40, 220), rgba(220, 60, 180, 220), Float32(pi / 4), true))
    reset_clip!(list)
    draw!(list, Rect(112.0f0, 78.0f0, 12.0f0, 12.0f0), Fill(rgba(80, 220, 120)))
    return nothing
end

@testset "Glass rounded clip: visibility, isbits and struct sizes" begin
    @test sizeof(DrawCommand) == 36
    @test sizeof(Vertex) == 24
    @test sizeof(_GR.SdfParams) == 48
    @test isbitstype(BatchCmd)
    @test isbitstype(_GR.SdfParams)

    exported = Set(names(Strata))
    for s in (:set_rounded_clip!, :RoundedClip)
        @test s in exported
        @test isdefined(Strata, s)
    end
    for s in (:_pack_rclip_sdf_params, :_rounded_clip_bbox, :_set_rounded_clip_gl!,
              :_intersect_clip, :CMD_SET_ROUNDED_CLIP)
        @test !(s in exported)
        @test isdefined(Strata, s)
    end
end

@testset "Glass rounded clip: rclip_param encoding, capacity and overflow fallback" begin
    W = Int32(200); H = Int32(160)
    atlas = empty_sdf_atlas()
    mesh = MeshBuffer(32768, 65536, 128)
    list = DrawList(16)

    # Unused rounded clip -> rclip_param == -1, sdf_count == 0
    draw!(list, Rect(10.0f0, 10.0f0, 40.0f0, 30.0f0), Fill(rgba(255, 0, 0)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.bcount == Int32(1)
    @test mesh.batches[1].rclip_param == Int32(-1)
    @test mesh.batches[1].has_clip == false
    @test mesh.sdf_count == Int32(0)
    @test mesh.sdf_overflow_count == Int32(0)

    # First rounded clip -> rclip_param == 0, radius clamped to min(hx, hy)
    reset!(list)
    _GR.set_rounded_clip!(list, 20.0f0, 30.0f0, 80.0f0, 40.0f0, 99.0f0)
    draw!(list, Rect(0.0f0, 0.0f0, 150.0f0, 100.0f0), Fill(rgba(0, 255, 0)))
    reset_clip!(list)
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.bcount == Int32(1)
    @test mesh.sdf_count == Int32(1)
    @test mesh.sdf_overflow_count == Int32(0)
    @test mesh.batches[1].rclip_param == Int32(0)
    @test mesh.batches[1].has_clip == true
    sp = mesh.sdf_params[1]
    @test (sp.cx, sp.cy, sp.hx, sp.hy, sp.radius) == (60.0f0, 50.0f0, 40.0f0, 20.0f0, 20.0f0)

    # Last valid index (4095) and overflow fallback -> rclip_param == -1 + counted
    list_cap = DrawList(8250)
    for i in 1:4096
        _GR.set_rounded_clip!(list_cap, Float32(10 + (i & 31)), 10.0f0, 40.0f0, 30.0f0, Float32(2 + (i & 7)))
        draw!(list_cap, Rect(12.0f0, 12.0f0, 10.0f0, 10.0f0), Fill(rgba(20, 40, 60)))
    end
    tessellate!(mesh, list_cap, atlas, W, H)
    @test mesh.sdf_count == Int32(4096)
    @test mesh.sdf_overflow_count == Int32(0)
    @test mesh.batches[Int(mesh.bcount)].rclip_param == Int32(4095)

    # 3 overflowing rounded clips after 4096
    for i in 1:3
        _GR.set_rounded_clip!(list_cap, Float32(50 + i), 20.0f0, 40.0f0, 30.0f0, 8.0f0)
        draw!(list_cap, Rect(52.0f0, 22.0f0, 10.0f0, 10.0f0), Fill(rgba(80, 90, 100)))
    end
    tessellate!(mesh, list_cap, atlas, W, H)
    @test mesh.sdf_count == Int32(4096)
    @test mesh.sdf_overflow_count == Int32(3)
    @test mesh.batches[Int(mesh.bcount)].rclip_param == Int32(-1)
    @test mesh.batches[Int(mesh.bcount)].has_clip == true
    @test mesh.batches[Int(mesh.bcount)].clip_x == Int32(53)
    @test mesh.batches[Int(mesh.bcount)].clip_w == Int32(40)

    # 4096 shadows + 1 rounded clip -> rounded clip overflows to rect scissor fallback
    list_mix = DrawList(8200)
    sh = _GR.DropShadow(20.0f0, 20.0f0, 40.0f0, 30.0f0, 4.0f0, 8.0f0, 0.0f0, 0.0f0, 0.0f0, true)
    for _ in 1:4096
        draw!(list_mix, sh, Fill(rgba(0, 0, 0, 100)))
    end
    _GR.set_rounded_clip!(list_mix, 15.0f0, 25.0f0, 50.0f0, 40.0f0, 10.0f0)
    draw!(list_mix, Rect(0.0f0, 0.0f0, 100.0f0, 100.0f0), Fill(rgba(200, 50, 50)))
    tessellate!(mesh, list_mix, atlas, W, H)
    @test mesh.sdf_count == Int32(4096)
    @test mesh.sdf_overflow_count == Int32(1)
    bc_last = mesh.batches[Int(mesh.bcount)]
    @test bc_last.rclip_param == Int32(-1)
    @test bc_last.has_clip == true
    @test (bc_last.clip_x, bc_last.clip_y, bc_last.clip_w, bc_last.clip_h) ==
          (Int32(15), Int32(H - 65), Int32(50), Int32(40))

    reset_mesh!(mesh)
    @test mesh.sdf_count == Int32(0)
    @test mesh.sdf_overflow_count == Int32(0)
    @test mesh.cur_rclip_param == Int32(-1)
    @test mesh.cur_has_rclip == false
end

@testset "Glass rounded clip: batch splitting, scissor bbox, RESET_CLIP and nesting" begin
    W = Int32(200); H = Int32(160)
    atlas = empty_sdf_atlas()
    mesh = MeshBuffer(4096, 8192, 64)

    # 1. Multiple draws inside same rounded clip + redundant identical set_rounded_clip! stay 1 batch
    list = DrawList(16)
    _GR.set_rounded_clip!(list, 10.0f0, 20.0f0, 80.0f0, 60.0f0, 12.0f0)
    draw!(list, Rect(12.0f0, 22.0f0, 30.0f0, 20.0f0), Fill(rgba(255, 0, 0)))
    _GR.set_rounded_clip!(list, 10.0f0, 20.0f0, 80.0f0, 60.0f0, 12.0f0)
    draw!(list, RoundedRect(20.0f0, 30.0f0, 40.0f0, 30.0f0, 6.0f0), Fill(rgba(0, 255, 0)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.bcount == Int32(1)
    @test mesh.sdf_count == Int32(1)
    @test mesh.batches[1].rclip_param == Int32(0)

    # 2. Changing only radius or fractional position splits the batch
    reset!(list)
    _GR.set_rounded_clip!(list, 10.0f0, 20.0f0, 80.0f0, 60.0f0, 12.0f0)
    draw!(list, Rect(12.0f0, 22.0f0, 20.0f0, 20.0f0), Fill(rgba(255, 0, 0)))
    _GR.set_rounded_clip!(list, 10.0f0, 20.0f0, 80.0f0, 60.0f0, 18.0f0)
    draw!(list, Rect(12.0f0, 22.0f0, 20.0f0, 20.0f0), Fill(rgba(0, 255, 0)))
    _GR.set_rounded_clip!(list, 10.25f0, 20.0f0, 80.0f0, 60.0f0, 18.0f0)
    draw!(list, Rect(12.0f0, 22.0f0, 20.0f0, 20.0f0), Fill(rgba(0, 0, 255)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.bcount == Int32(3)
    @test mesh.sdf_count == Int32(3)
    @test [mesh.batches[i].rclip_param for i in 1:3] == Int32[0, 1, 2]

    # 3. Image quad before + inside rounded clip keeps tex_slot intact
    tex = Texture2D(4, 4); fill!(tex.pixels, rgba(255, 255, 255).argb); texture_mark_dirty!(tex)
    reset!(list)
    draw!(list, Rect(5.0f0, 5.0f0, 10.0f0, 10.0f0), tex)
    _GR.set_rounded_clip!(list, 20.0f0, 20.0f0, 40.0f0, 40.0f0, 8.0f0)
    draw!(list, Rect(20.0f0, 20.0f0, 40.0f0, 40.0f0), tex)
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.bcount == Int32(2)
    @test mesh.batches[1].tex_slot == UInt16(1) && mesh.batches[1].rclip_param == Int32(-1)
    @test mesh.batches[2].tex_slot == UInt16(1) && mesh.batches[2].rclip_param == Int32(0)

    # 4. Scissor bbox = intersect(rect_scissor, rounded_clip_bbox) in both orders
    reset!(list)
    set_clip!(list, 20.0f0, 30.0f0, 100.0f0, 80.0f0)           # [20, 120] x [30, 110]
    _GR.set_rounded_clip!(list, 50.0f0, 40.0f0, 100.0f0, 90.0f0, 10.0f0) # [50, 150] x [40, 130]
    draw!(list, Rect(0.0f0, 0.0f0, 200.0f0, 160.0f0), Fill(rgba(255, 0, 0)))
    reset_clip!(list)
    draw!(list, Rect(0.0f0, 0.0f0, 10.0f0, 10.0f0), Fill(rgba(0, 255, 0)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.bcount == Int32(2)
    bc1 = mesh.batches[1]
    @test bc1.has_clip == true && bc1.rclip_param == Int32(0)
    @test (bc1.clip_x, bc1.clip_y, bc1.clip_w, bc1.clip_h) == (Int32(50), Int32(H - 110), Int32(70), Int32(70))
    bc2 = mesh.batches[2]
    @test bc2.has_clip == false && bc2.rclip_param == Int32(-1)

    # Reverse order: set_rounded_clip! then set_clip! keeps rclip_param active and intersects bbox
    reset!(list)
    _GR.set_rounded_clip!(list, 50.0f0, 40.0f0, 100.0f0, 90.0f0, 10.0f0)
    set_clip!(list, 20.0f0, 30.0f0, 100.0f0, 80.0f0)
    draw!(list, Rect(0.0f0, 0.0f0, 200.0f0, 160.0f0), Fill(rgba(255, 0, 0)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.bcount == Int32(1)
    @test mesh.batches[1].rclip_param == Int32(0)
    @test (mesh.batches[1].clip_x, mesh.batches[1].clip_y, mesh.batches[1].clip_w, mesh.batches[1].clip_h) ==
          (Int32(50), Int32(H - 110), Int32(70), Int32(70))

    # Disjoint rect scissor and rounded clip -> empty scissor
    reset!(list)
    set_clip!(list, 10.0f0, 10.0f0, 20.0f0, 20.0f0)
    _GR.set_rounded_clip!(list, 80.0f0, 80.0f0, 30.0f0, 30.0f0, 6.0f0)
    draw!(list, Rect(0.0f0, 0.0f0, 200.0f0, 160.0f0), Fill(rgba(255, 0, 0)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.batches[1].clip_w == Int32(0) || mesh.batches[1].clip_h == Int32(0)

    # 5. Nested rounded clips: innermost wins and intersects with rect scissor (NOT outer rounded clip)
    reset!(list)
    set_clip!(list, 10.0f0, 10.0f0, 140.0f0, 120.0f0) # [10, 150] x [10, 130]
    _GR.set_rounded_clip!(list, 20.0f0, 20.0f0, 40.0f0, 40.0f0, 8.0f0)  # C1: [20, 60] x [20, 60]
    _GR.set_rounded_clip!(list, 90.0f0, 50.0f0, 80.0f0, 60.0f0, 10.0f0) # C2: [90, 170] x [50, 110] -> cap x to 150
    draw!(list, Rect(0.0f0, 0.0f0, 200.0f0, 160.0f0), Fill(rgba(255, 0, 0)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.bcount == Int32(1)
    bc_n = mesh.batches[1]
    @test bc_n.rclip_param == Int32(1) # C2 (index 1), not C1
    @test (bc_n.clip_x, bc_n.clip_y, bc_n.clip_w, bc_n.clip_h) == (Int32(90), Int32(H - 110), Int32(60), Int32(60))

    # 6. Hostile / degenerate inputs never crash or produce NaN in SdfParams
    reset!(list)
    _GR.set_rounded_clip!(list, 10.0f0, 10.0f0, 0.0f0, 20.0f0, 4.0f0)
    draw!(list, Rect(0.0f0, 0.0f0, 50.0f0, 50.0f0), Fill(rgba(255, 0, 0)))
    reset_clip!(list)
    _GR.set_rounded_clip!(list, NaN32, Inf32, -Inf32, 20.0f0, NaN32)
    draw!(list, Rect(0.0f0, 0.0f0, 50.0f0, 50.0f0), Fill(rgba(0, 255, 0)))
    reset_clip!(list)
    _GR.set_rounded_clip!(list, 20.0f0, 20.0f0, 3.0f38, 3.0f38, Inf32)
    draw!(list, Rect(0.0f0, 0.0f0, 50.0f0, 50.0f0), Fill(rgba(0, 0, 255)))
    reset_clip!(list)
    _GR.set_rounded_clip!(list, -100.0f0, -100.0f0, 40.0f0, 40.0f0, 8.0f0)
    draw!(list, Rect(0.0f0, 0.0f0, 50.0f0, 50.0f0), Fill(rgba(255, 255, 0)))
    tessellate!(mesh, list, atlas, W, H)
    @test mesh.bcount == Int32(4)
    @test mesh.batches[1].rclip_param == Int32(-1) && mesh.batches[1].clip_w == Int32(0)
    @test mesh.batches[2].rclip_param == Int32(-1) && mesh.batches[2].clip_w == Int32(0)
    @test mesh.batches[3].rclip_param == Int32(0)
    sp3 = mesh.sdf_params[1]
    @test isfinite(sp3.cx) && isfinite(sp3.cy) && isfinite(sp3.hx) && isfinite(sp3.hy) && isfinite(sp3.radius)
    @test mesh.batches[4].rclip_param == Int32(1) && (mesh.batches[4].clip_w == Int32(0) || mesh.batches[4].clip_h == Int32(0))
end

@testset "Glass rounded clip: GLSL fragment shader coverage in every mode" begin
    fsrc = _GR._GL_FRAG_SRC
    @test occursin("uniform int uRClipParam;", fsrc)
    @test occursin("if (uRClipParam >= 0)", fsrc)
    @test occursin("texelFetch(uSdfParams, ivec2(rtx, rty), 0)", fsrc)
    @test occursin("fwidth(rd)", fsrc)
    @test occursin("1.0 - smoothstep(-rw, rw, rd)", fsrc)
    @test occursin("outColor.a *= rcov;", fsrc)
    @test length(findall("FragColor = outColor;", fsrc)) == 1
    @test length(findall("FragColor =", fsrc)) == 1

    # Every mode path writes outColor before the shared rounded-clip coverage multiply
    clip_pos = findfirst("if (uRClipParam >= 0)", fsrc)
    @test clip_pos !== nothing
    pre_clip = fsrc[1:first(clip_pos)]
    for marker in ("vMode > 7.5", "vMode > 1.5", "vMode > 0.5", "outColor = vec4(vColor.rgb, alpha);",
                   "outColor = texture(uImage, vUV) * vColor;", "outColor = vColor;")
        @test occursin(marker, pre_clip)
    end
end

@testset "Glass rounded clip: hidden GL render across all draw modes" begin
    atlas = empty_sdf_atlas()
    W = 128; H = 96
    gl = gl_create_backend("Glass rounded clip", W, H, atlas; vsync = false, hidden = true)
    try
        bg = rgba(16, 24, 40)
        bg_argb = bg.argb | 0xff000000
        pix_gl = Vector{UInt32}(undef, Int(gl.drawable_width) * Int(gl.drawable_height))
        dw = Int(gl.drawable_width)
        dh = Int(gl.drawable_height)
        sx = Float32(dw) / Float32(W)
        sy = Float32(dh) / Float32(H)
        px_gl(x, y) = _gr_px_at(pix_gl, dw,
                                clamp(floor(Int, (Float32(x) + 0.5f0) * sx), 0, dw - 1),
                                clamp(floor(Int, (Float32(y) + 0.5f0) * sy), 0, dh - 1))

        # 1. Solid rect clipped by rounded rect: corner cutouts == bg, interior painted, corner edge AA
        list1 = DrawList(8)
        _GR.set_rounded_clip!(list1, 20.0f0, 16.0f0, 80.0f0, 60.0f0, 16.0f0)
        draw!(list1, Rect(0.0f0, 0.0f0, Float32(W), Float32(H)), Fill(rgba(220, 60, 80)))
        reset_clip!(list1)
        execute!(gl, list1, bg)
        gl_finish!(gl)
        @test gl_read_framebuffer!(gl, pix_gl)
        @test px_gl(60, 46) == rgba(220, 60, 80).argb
        @test px_gl(21, 17) == bg_argb
        @test px_gl(98, 17) == bg_argb
        @test px_gl(21, 74) == bg_argb
        @test px_gl(98, 74) == bg_argb
        @test px_gl(10, 46) == bg_argb
        @test px_gl(110, 46) == bg_argb

        # 2. Gradient fill + gradient stroke clipped by rounded clip
        list2 = DrawList(8)
        _GR.set_rounded_clip!(list2, 20.0f0, 16.0f0, 80.0f0, 60.0f0, 16.0f0)
        draw!(list2, RoundedRect(10.0f0, 10.0f0, 100.0f0, 76.0f0, 0.0f0),
              _GR.GradientFill(rgba(40, 220, 100), rgba(40, 100, 240), Float32(pi / 2), false))
        draw!(list2, RoundedRect(18.0f0, 14.0f0, 84.0f0, 64.0f0, 0.0f0),
              _GR.GradientStroke(rgba(255, 255, 255, 220), rgba(255, 255, 255, 180), 4.0f0, 0.0f0))
        reset_clip!(list2)
        execute!(gl, list2, bg)
        gl_finish!(gl)
        @test gl_read_framebuffer!(gl, pix_gl)
        @test px_gl(21, 17) == bg_argb
        @test px_gl(98, 74) == bg_argb
        @test _gr_ch_g(px_gl(30, 46)) > 150
        @test _gr_ch_b(px_gl(90, 46)) > 150

        # 3. Image quad clipped by rounded clip
        tex = Texture2D(8, 8); fill!(tex.pixels, rgba(240, 200, 40).argb); texture_mark_dirty!(tex)
        list3 = DrawList(8)
        _GR.set_rounded_clip!(list3, 20.0f0, 16.0f0, 80.0f0, 60.0f0, 16.0f0)
        draw!(list3, Rect(10.0f0, 10.0f0, 100.0f0, 76.0f0), tex)
        reset_clip!(list3)
        execute!(gl, list3, bg)
        gl_finish!(gl)
        @test gl_read_framebuffer!(gl, pix_gl)
        @test px_gl(60, 46) == rgba(240, 200, 40).argb
        @test px_gl(21, 17) == bg_argb
        @test px_gl(98, 74) == bg_argb

        # 4. DropShadow / Glow clipped by rounded clip
        list4 = DrawList(8)
        _GR.set_rounded_clip!(list4, 20.0f0, 16.0f0, 80.0f0, 60.0f0, 16.0f0)
        draw!(list4, _GR.GlowRect(20.0f0, 16.0f0, 80.0f0, 60.0f0, 0.0f0, 12.0f0, 8.0f0, false),
              Fill(rgba(0, 220, 255, 220)))
        reset_clip!(list4)
        execute!(gl, list4, bg)
        gl_finish!(gl)
        @test gl_read_framebuffer!(gl, pix_gl)
        @test px_gl(21, 17) == bg_argb
        @test px_gl(98, 74) == bg_argb
        @test _gr_ch_b(px_gl(60, 46)) > _gr_ch_b(bg_argb) + 80

        # 5. RESET_CLIP clears both clips & nested innermost wins on GL
        list5 = DrawList(16)
        set_clip!(list5, 10.0f0, 10.0f0, 100.0f0, 70.0f0)
        _GR.set_rounded_clip!(list5, 16.0f0, 16.0f0, 30.0f0, 30.0f0, 6.0f0)
        _GR.set_rounded_clip!(list5, 60.0f0, 20.0f0, 60.0f0, 50.0f0, 10.0f0) # innermost: [60,110]x[20,70]
        draw!(list5, Rect(0.0f0, 0.0f0, Float32(W), Float32(H)), Fill(rgba(40, 200, 120)))
        reset_clip!(list5)
        draw!(list5, Rect(4.0f0, 4.0f0, 10.0f0, 10.0f0), Fill(rgba(255, 180, 0)))
        execute!(gl, list5, bg)
        gl_finish!(gl)
        @test gl_read_framebuffer!(gl, pix_gl)
        @test px_gl(80, 45) == rgba(40, 200, 120).argb   # inside C2 \ C1 and inside R
        @test px_gl(114, 45) == bg_argb                  # outside R (x=114 > 110)
        @test px_gl(61, 21) == bg_argb                   # C2 corner cutout
        @test px_gl(8, 8) == rgba(255, 180, 0).argb      # unclipped after reset_clip!

        # 6. Overflow fallback on GL: draws inside bbox (including corners), clips outside bbox
        list_ov = DrawList(8200)
        sh = _GR.DropShadow(20.0f0, 20.0f0, 10.0f0, 10.0f0, 0.0f0, 2.0f0, 0.0f0, 0.0f0, 0.0f0, false)
        for _ in 1:4096
            draw!(list_ov, sh, Fill(rgba(0, 0, 0, 1)))
        end
        _GR.set_rounded_clip!(list_ov, 20.0f0, 16.0f0, 80.0f0, 60.0f0, 16.0f0)
        draw!(list_ov, Rect(0.0f0, 0.0f0, Float32(W), Float32(H)), Fill(rgba(210, 90, 40)))
        reset_clip!(list_ov)
        execute!(gl, list_ov, bg)
        gl_finish!(gl)
        @test gl.mesh.sdf_overflow_count == Int32(1)
        @test gl_read_framebuffer!(gl, pix_gl)
        @test px_gl(21, 17) == rgba(210, 90, 40).argb # fallback rect scissor keeps corners!
        @test px_gl(10, 46) == bg_argb               # outside bbox still clipped

        # 7. Zero-allocation steady-state execute! with rounded clip + subsequent unclipped frame
        @test (@allocated execute!(gl, list1, bg)) == 0
        list_plain = DrawList(4)
        draw!(list_plain, Rect(10.0f0, 10.0f0, 40.0f0, 30.0f0), Fill(rgba(190, 60, 90)))
        execute!(gl, list_plain, bg)
        gl_finish!(gl)
        @test gl_read_framebuffer!(gl, pix_gl)
        @test px_gl(20, 20) == rgba(190, 60, 90).argb
        @test (@allocated execute!(gl, list_plain, bg)) == 0
    finally
        gl_destroy!(gl)
    end

    # 8. SDF glyph mode clipped by rounded clip (separate backend lifecycle)
    font_path = default_system_font_path()
    if !isempty(font_path) && isfile(font_path)
        font_atlas = load_sdf_font(font_path; base_px = 40, atlas_size = 1024)
        gl_font = gl_create_backend("Glass rclip font", W, H, font_atlas; vsync = false, hidden = true)
        try
            bg = rgba(16, 24, 40)
            bg_argb = bg.argb | 0xff000000
            pix_f = Vector{UInt32}(undef, Int(gl_font.drawable_width) * Int(gl_font.drawable_height))
            dwf = Int(gl_font.drawable_width)
            dhf = Int(gl_font.drawable_height)
            sxf = Float32(dwf) / Float32(W)
            syf = Float32(dhf) / Float32(H)
            px_f(x, y) = _gr_px_at(pix_f, dwf,
                                   clamp(floor(Int, (Float32(x) + 0.5f0) * sxf), 0, dwf - 1),
                                   clamp(floor(Int, (Float32(y) + 0.5f0) * syf), 0, dhf - 1))
            list_g = DrawList(16)
            _GR.set_rounded_clip!(list_g, 20.0f0, 16.0f0, 80.0f0, 60.0f0, 16.0f0)
            draw_sdf_text!(list_g, font_atlas, 14.0f0, 48.0f0, "MMMM", 44.0f0, rgba(255, 255, 255))
            reset_clip!(list_g)
            execute!(gl_font, list_g, bg)
            gl_finish!(gl_font)
            @test gl_read_framebuffer!(gl_font, pix_f)
            @test px_f(21, 17) == bg_argb
            @test px_f(16, 40) == bg_argb
            @test any(y -> any(x -> _gr_ch_r(px_f(x, y)) > 150, 28:92), 20:52)
        finally
            gl_destroy!(gl_font)
        end
    end
end

@testset "Glass rounded clip: CPU/Tiled bbox semantics, parity, 0 B/frame and golden" begin
    atlas = empty_sdf_atlas()
    w, h = 128, 96
    bg = rgba(12, 18, 32)
    bg_argb = bg.argb | 0xff000000

    # CPU/Tiled uses bbox scissor only (corners NOT masked)
    list = DrawList(16)
    _GR.set_rounded_clip!(list, 20.0f0, 16.0f0, 80.0f0, 60.0f0, 16.0f0)
    draw!(list, Rect(0.0f0, 0.0f0, Float32(w), Float32(h)), Fill(rgba(220, 60, 80)))
    reset_clip!(list)
    fb_cpu = Framebuffer(w, h); clear!(fb_cpu, bg)
    execute!(fb_cpu, list, atlas)
    @test _gr_px_at(fb_cpu.pixels, w, 20, 16) == rgba(220, 60, 80).argb
    @test _gr_px_at(fb_cpu.pixels, w, 99, 75) == rgba(220, 60, 80).argb
    @test _gr_px_at(fb_cpu.pixels, w, 19, 46) == bg_argb
    @test _gr_px_at(fb_cpu.pixels, w, 100, 46) == bg_argb
    @test _gr_px_at(fb_cpu.pixels, w, 60, 15) == bg_argb
    @test _gr_px_at(fb_cpu.pixels, w, 60, 76) == bg_argb

    # Golden scene + Tiled parity across thread/tile counts
    glist = DrawList(32)
    _gr_build_golden_scene!(glist)
    fb_g_cpu = Framebuffer(w, h); clear!(fb_g_cpu, bg)
    execute!(fb_g_cpu, glist, atlas)
    for nt in (1, 2, 3, 4, 7, 8, 16, 48)
        fb_t = Framebuffer(w, h); clear!(fb_t, bg)
        work = TileWork(fb_t; ntiles = nt)
        execute_tiled!(fb_t, glist, atlas, work)
        @test fb_t.pixels == fb_g_cpu.pixels
    end

    # Golden checksum regression
    golden_path = joinpath(@__DIR__, "..", "golden", "glass_rounded_clip_v1.txt")
    @test isfile(golden_path)
    m = _gr_frame_metrics(fb_g_cpu.pixels, w, h, bg_argb)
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

    # 0 B/frame and static dispatch
    mesh = MeshBuffer(1024, 4096, 32)
    tessellate!(mesh, glist, atlas, Int32(w), Int32(h))
    @test (@allocated tessellate!(mesh, glist, atlas, Int32(w), Int32(h))) == 0
    tessellate!(mesh, glist, atlas, Int32(w), Int32(h), 1.5f0, 1.5f0)
    @test (@allocated tessellate!(mesh, glist, atlas, Int32(w), Int32(h), 1.5f0, 1.5f0)) == 0
    @test (@allocated execute!(fb_g_cpu, glist, atlas)) == 0
    work_alloc = TileWork(fb_g_cpu; ntiles = 4)
    execute_tiled!(fb_g_cpu, glist, atlas, work_alloc)
    if Threads.nthreads() == 1
        @test (@allocated execute_tiled!(fb_g_cpu, glist, atlas, work_alloc)) == 0
    end

    if isdefined(Main, :assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(_GR._intersect_clip, (ClipRect, ClipRect))
        assert_zero_dynamic_dispatch(_GR._rounded_clip_bbox, (Float32, Float32, Float32, Float32, Int32, Int32))
        assert_zero_dynamic_dispatch(_GR._pack_rclip_sdf_params, (Float32, Float32, Float32, Float32, Float32))
        assert_zero_dynamic_dispatch(_GR._set_rounded_clip_gl!,
            (MeshBuffer, Float32, Float32, Float32, Float32, Float32, Int32, Int32))
        assert_zero_dynamic_dispatch(tessellate!, (MeshBuffer, DrawList, SDFFontAtlas, Int32, Int32))
        assert_zero_dynamic_dispatch(execute!, (Framebuffer, DrawList, SDFFontAtlas))
        assert_zero_dynamic_dispatch(execute_tiled!, (Framebuffer, DrawList, SDFFontAtlas, TileWork))
    end
end
