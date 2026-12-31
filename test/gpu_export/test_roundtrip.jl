# Round-trip DrawList -> SGCB -> decode vs MeshBuffer & GL golden-stability tests (ADR-0016, PR 04).

const _GR = Strata

function _gr_assert_roundtrip_parity(list::DrawList, atlas::SDFFontAtlas,
                                     vw::Int32, vh::Int32, dw::Int32, dh::Int32,
                                     snap_pixels::Bool = true)
    buf = _GR.GpuExportBuffer(; vcap = 32768, icap = 98304, bcap = 128, byte_cap = 262144)
    _GR.gpu_export_frame!(buf, list, atlas, vw, vh;
                          drawable_w = dw, drawable_h = dh, snap_pixels = snap_pixels)
    raw = _GR.gpu_export_bytes(buf)
    @test _GR.gpu_validate_buffer(raw)
    hdr = _GR.gpu_decode_header(raw)

    ref = MeshBuffer(32768, 98304, 128)
    sx = Float32(dw) / Float32(vw)
    sy = Float32(dh) / Float32(vh)
    _GR._tessellate_impl!(ref, list, atlas, vw, vh, snap_pixels ? sx : 0.0f0, snap_pixels ? sy : 0.0f0, false)

    @test hdr.vertex_count == UInt32(ref.vcount)
    @test hdr.index_count == UInt32(ref.icount)
    @test hdr.batch_count == UInt32(ref.bcount)
    @test hdr.sdf_param_count == UInt32(ref.sdf_count)
    @test hdr.blur_op_count == UInt32(ref.blur_count)
    @test hdr.texture_count == UInt32(list.tex_count)
    @test hdr.source_cmd_count == UInt32(length(list))
    @test hdr.sdf_overflow_count == UInt32(ref.sdf_overflow_count)
    @test hdr.blur_fallback_count == UInt32(ref.blur_fallback_count)
    @test hdr.blur_reuse_count == UInt32(ref.blur_reuse_count)

    for i in 1:Int(hdr.vertex_count)
        @test _GR.gpu_decode_vertex(raw, hdr, i) == ref.vertices[i]
    end
    for i in 1:Int(hdr.index_count)
        @test _GR.gpu_decode_index(raw, hdr, i) == ref.indices[i]
    end
    for i in 1:Int(hdr.batch_count)
        b = _GR.gpu_decode_batch(raw, hdr, i)
        rb = ref.batches[i]
        @test b.index_offset == rb.index_offset
        @test b.index_count == rb.index_count
        @test b.clip_x == rb.clip_x
        @test b.clip_y == rb.clip_y
        @test b.clip_w == rb.clip_w
        @test b.clip_h == rb.clip_h
        @test b.rclip_param == rb.rclip_param
        @test b.tex_slot == rb.tex_slot
        @test b.blur_op == rb.blur_op
        @test ((b.batch_flags & _GR.GPU_BATCH_FLAG_HAS_CLIP) != 0) == rb.has_clip
        @test ((b.batch_flags & _GR.GPU_BATCH_FLAG_HAS_RCLIP) != 0) == (rb.rclip_param >= Int32(0))
        @test ((b.batch_flags & _GR.GPU_BATCH_FLAG_HAS_BLUR_OP) != 0) == (rb.blur_op != 0x00)
        @test ((b.batch_flags & _GR.GPU_BATCH_FLAG_HAS_TEXTURE) != 0) == (rb.tex_slot != UInt16(0))
    end
    for i in 1:Int(hdr.sdf_param_count)
        @test _GR.gpu_decode_sdf_param(raw, hdr, i) == ref.sdf_params[i]
    end
    smax = max(sx, sy)
    for i in 1:Int(hdr.blur_op_count)
        bo = _GR.gpu_decode_blur_op(raw, hdr, i)
        rop = ref.blur_ops[i]
        @test bo.x0 == rop.x0 && bo.y0 == rop.y0 && bo.x1 == rop.x1 && bo.y1 == rop.y1
        @test bo.blur_radius == rop.blur_radius
        @test bo.levels == rop.levels
        @test bo.pass_count == Int32(2) * rop.levels
        @test bo.reuse_count == rop.reuse_count
        expected_off = _GR._blur_kawase_offset(rop.blur_radius * smax, rop.levels)
        expected_margin = _GR._blur_total_margin(expected_off, rop.levels)
        @test bo.offset == expected_off
        @test bo.margin_px == expected_margin
        @test 0 <= bo.blit_x0 <= bo.phys_x0 <= bo.phys_x1 <= bo.blit_x1 <= dw
        @test 0 <= bo.blit_y0 <= bo.phys_y0 <= bo.phys_y1 <= bo.blit_y1 <= dh
    end
    return buf
end

@testset "SGCB round-trip across all CmdKinds, demo scenes, glass/gallery & HiDPI" begin
    atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
    @test atlas.loaded

    # 1. All 21 CmdKinds (0x01..0x15)
    list = DrawList(1024)
    tex = Texture2D(8, 8)
    texture_set_pixel!(tex, 2, 2, rgba(255, 128, 64, 255))

    draw!(list, Rect(10.0f0, 10.0f0, 40.0f0, 20.0f0), Fill(rgba(200, 40, 40)))
    draw!(list, Rect(60.0f0, 10.0f0, 40.0f0, 20.0f0), Stroke(rgba(240, 240, 40), 2.0f0))
    draw!(list, RoundedRect(10.0f0, 40.0f0, 40.0f0, 24.0f0, 6.0f0), Fill(rgba(40, 200, 80)))
    draw!(list, RoundedRect(60.0f0, 40.0f0, 40.0f0, 24.0f0, 6.0f0), Stroke(rgba(40, 180, 220), 2.0f0))
    draw!(list, Circle(130.0f0, 25.0f0, 14.0f0), Fill(rgba(80, 80, 240)))
    draw!(list, Circle(170.0f0, 25.0f0, 14.0f0), Stroke(rgba(220, 80, 220), 2.0f0))
    draw!(list, Line(10.0f0, 75.0f0, 120.0f0, 85.0f0), Stroke(rgba(255, 255, 255), 1.5f0))
    draw!(list, Triangle(Vec2(140.0f0, 60.0f0), Vec2(180.0f0, 60.0f0), Vec2(160.0f0, 90.0f0)), Fill(rgba(255, 160, 0)))
    draw!(list, Triangle(Vec2(190.0f0, 60.0f0), Vec2(230.0f0, 60.0f0), Vec2(210.0f0, 90.0f0)), Stroke(rgba(0, 220, 180), 1.5f0))
    draw_text!(list, 10.0f0, 95.0f0, "BMP", 2.0f0, rgba(255, 255, 255))
    draw_sdf_text!(list, atlas, 60.0f0, 95.0f0, "SDF µm", 20.0f0, rgba(230, 240, 255))

    set_clip!(list, 8.0f0, 8.0f0, 280.0f0, 180.0f0)
    _GR.set_rounded_clip!(list, 12.0f0, 12.0f0, 260.0f0, 170.0f0, 10.0f0)
    draw!(list, Rect(20.0f0, 120.0f0, 24.0f0, 24.0f0), tex)
    draw!(list, Rect(56.0f0, 120.0f0, 24.0f0, 24.0f0), tex, 0.0f0, 0.0f0, 0.5f0, 1.0f0; angle = 0.25f0)
    draw!(list, RoundedRect(96.0f0, 115.0f0, 80.0f0, 40.0f0, 8.0f0),
          GradientFill(rgba(40, 80, 160, 200), rgba(10, 20, 40, 200), 0.5f0, true))
    draw!(list, RoundedRect(96.0f0, 115.0f0, 80.0f0, 40.0f0, 8.0f0),
          GradientStroke(rgba(255, 255, 255, 120), rgba(255, 255, 255, 20), 1.0f0, 0.785f0))
    draw!(list, DropShadow(190.0f0, 115.0f0, 70.0f0, 40.0f0, 8.0f0, 12.0f0, 2.0f0, 0.0f0, 4.0f0, true),
          Fill(rgba(0, 0, 0, 120)))
    draw!(list, GlowRect(190.0f0, 115.0f0, 70.0f0, 40.0f0, 8.0f0, 10.0f0, 0.0f0, false),
          Fill(rgba(80, 180, 255, 90)))
    draw!(list, BackdropBlur(190.0f0, 115.0f0, 70.0f0, 40.0f0, 8.0f0, 16.0f0, 0.02f0, 1.2f0, 0xd0, 0x00, false),
          Fill(rgba(24, 34, 56, 115)))
    draw!(list, BackdropBlur(200.0f0, 120.0f0, 50.0f0, 30.0f0, 6.0f0, 16.0f0, 0.01f0, 1.1f0, 0xd0, 0x00, true),
          Fill(rgba(24, 34, 56, 115)))
    reset_clip!(list)

    _gr_assert_roundtrip_parity(list, atlas, Int32(320), Int32(200), Int32(320), Int32(200), true)
    _gr_assert_roundtrip_parity(list, atlas, Int32(320), Int32(200), Int32(480), Int32(300), true)
    _gr_assert_roundtrip_parity(list, atlas, Int32(320), Int32(200), Int32(640), Int32(400), true)

    # 2. Demo scenes 1..4 round-trip & 0 B/frame steady state
    input = InputState()
    ui = UIContext(atlas, input)
    st = _GR.DemoState(640, 360; scene = 1, stress_count = 300)
    demo_buf = _GR.GpuExportBuffer(; vcap = 65536, icap = 196608, bcap = 128, byte_cap = 524288)
    for sc in (Int32(1), Int32(2), Int32(3), Int32(4))
        st.scene = sc
        reset!(list)
        _GR.step_demo!(st, input, 0.016f0, 640.0f0, 360.0f0)
        _GR.build_demo_list!(list, st, input, ui, 640.0f0, 360.0f0)
        _gr_assert_roundtrip_parity(list, atlas, Int32(640), Int32(360), Int32(640), Int32(360), true)

        _GR.gpu_export_frame!(demo_buf, list, atlas, Int32(640), Int32(360))
        @test (@allocated _GR.gpu_export_frame!(demo_buf, list, atlas, Int32(640), Int32(360))) == 0
    end

    # 3. Representative Glass + Gallery UI scene round-trip
    gs_main = glass_style(dark_theme())
    gs_reuse = glass_style(dark_theme(); reuse_backdrop = true)
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, 480.0f0, 320.0f0), 0.016f0)
    begin_zstack!(ui; weight = 1.0f0)
        ui_rect!(ui, rgba(16, 24, 42))
        begin_vstack!(ui; padding = Edges(12.0f0), gap = 10.0f0, weight = 1.0f0)
            begin_glass_panel!(ui, gs_main; padding = Edges(10.0f0), gap = 6.0f0, height = 110.0f0)
                ui_label!(ui, "Gallery Glass Header"; bold = true)
                ui_progress!(ui, 0.7f0; height = 10.0f0)
            end_container!(ui)
            begin_zstack!(ui; height = 110.0f0)
                ui_glass_panel!(ui, gs_reuse)
                begin_hstack!(ui; padding = Edges(10.0f0), gap = 8.0f0)
                    ui_image!(ui, widget_id("gr_img"), tex; width = 32.0f0, height = 32.0f0)
                    ui_label!(ui, "Sibling Reuse Card")
                end_container!(ui)
            end_container!(ui)
        end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)

    gbuf = _gr_assert_roundtrip_parity(list, atlas, Int32(480), Int32(320), Int32(720), Int32(480), true)
    ghdr = _GR.gpu_decode_header(_GR.gpu_export_bytes(gbuf))
    @test ghdr.blur_op_count == UInt32(1)
    @test ghdr.blur_reuse_count == UInt32(1)
    @test ghdr.texture_count == UInt32(1)
    @test ghdr.sdf_param_count >= UInt32(3)
    @test (@allocated _GR.gpu_export_frame!(gbuf, list, atlas, Int32(480), Int32(320); drawable_w = Int32(720), drawable_h = Int32(480))) == 0

    # 4. CPU determinism + GL backend golden-stability check
    fb1 = Framebuffer(480, 320); clear!(fb1, rgba(11, 17, 32))
    fb2 = Framebuffer(480, 320); clear!(fb2, rgba(11, 17, 32))
    execute!(fb1, list, atlas)
    execute!(fb2, list, atlas)
    @test fb1.pixels == fb2.pixels

    gl = nothing
    try
        gl = gl_create_backend("SGCB GL Golden Stability", 160, 120, atlas; hidden = true, vsync = false)
    catch
        gl = nothing
    end
    if gl !== nothing
        try
            glist = DrawList(128)
            draw!(glist, Rect(0.0f0, 0.0f0, 160.0f0, 120.0f0), Fill(rgba(22, 34, 58)))
            draw_glass!(glist, Rect(20.0f0, 20.0f0, 120.0f0, 80.0f0), glass_style(dark_theme()))
            draw_sdf_text!(glist, atlas, 32.0f0, 48.0f0, "GL OK", 18.0f0, rgba(240, 248, 255))

            px1 = zeros(UInt32, Int(gl.drawable_width) * Int(gl.drawable_height))
            px2 = zeros(UInt32, Int(gl.drawable_width) * Int(gl.drawable_height))
            execute!(gl, glist, rgba(11, 17, 32))
            gl_finish!(gl)
            @test gl_read_framebuffer!(gl, px1)
            execute!(gl, glist, rgba(11, 17, 32))
            gl_finish!(gl)
            @test gl_read_framebuffer!(gl, px2)
            @test px1 == px2
            @test count(!=(rgba(11, 17, 32).argb), px1) > 100
        finally
            gl_destroy!(gl)
        end
    else
        @info "Hidden OpenGL 3.3 Core context unavailable; skipping GL readback stability check"
    end
end
