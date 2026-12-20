# Glassmorphism public API tests (ADR-0015 D8, tracking issue #54, PR 08).

const _GA = Strata

function _ga_draw_glass_probe!(list::DrawList, r::Rect, st::GlassStyle)::Nothing
    reset!(list)
    draw_glass!(list, r, st)
    return nothing
end

function _ga_panel_frame_probe!(ui::UIContext, list::DrawList, vp::Rect, st::GlassStyle)::Nothing
    reset!(list)
    begin_frame!(ui, vp, 0.016f0)
    begin_zstack!(ui; weight = 1.0f0)
        ui_glass_panel!(ui, st)
        begin_glass_panel!(ui, st; padding = Edges(10.0f0), gap = 6.0f0, weight = 1.0f0)
            ui_label!(ui, "Glass")
        end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    return nothing
end

function _ga_overflow_frame_probe!(ui::UIContext, list::DrawList, vp::Rect, st::GlassStyle, n::Int)::Nothing
    reset!(list)
    begin_frame!(ui, vp, 0.016f0)
    begin_vstack!(ui; weight = 1.0f0)
        for _ in 1:n
            ui_glass_panel!(ui, st; width = 40.0f0, height = 20.0f0)
        end
    end_container!(ui)
    end_frame!(ui, list)
    return nothing
end

function _ga_scene_build!(ui::UIContext, list::DrawList, vp::Rect, st_bg::GlassStyle, st_card::GlassStyle)::Nothing
    reset!(list)
    begin_frame!(ui, vp, 0.016f0)
    begin_zstack!(ui; weight = 1.0f0)
        ui_rect!(ui, rgba(18, 28, 48); radius = 0.0f0)
        begin_vstack!(ui; padding = Edges(12.0f0), gap = 8.0f0, weight = 1.0f0)
            begin_zstack!(ui; height = 44.0f0)
                ui_glass_panel!(ui, st_bg)
                begin_hstack!(ui; padding = Edges(8.0f0))
                    ui_label!(ui, "Header")
                end_container!(ui)
            end_container!(ui)
            begin_glass_panel!(ui, st_card; padding = Edges(10.0f0), gap = 6.0f0, weight = 1.0f0)
                ui_label!(ui, "Body")
                ui_progress!(ui, 0.65f0; height = 10.0f0)
            end_container!(ui)
        end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    return nothing
end

@testset "Glass API: exports and internal visibility" begin
    exported = Set(names(Strata))
    expected_public = (
        :GlassStyle, :glass_style, :draw_glass!, :begin_glass_panel!, :ui_glass_panel!,
        :GradientFill, :GradientStroke, :DropShadow, :GlowRect, :BackdropBlur, :RoundedClip,
        :set_rounded_clip!,
    )
    for s in expected_public
        @test s in exported
        @test isdefined(Strata, s)
    end
    # Layout tags are unqualified-internal. The glass call is begin_glass_panel!.
    @test !(:NODE_GLASS_PANEL in exported)
    @test !Base.isexported(Strata, :NODE_GLASS_PANEL)
    @test isdefined(Strata, :NODE_GLASS_PANEL)

    must_stay_internal = (
        :_glass_tint_gradient, :_glass_has_shadow, :_glass_has_glow, :_push_glass_style!,
        :_emit_glass_panel!, :_glass_mag, :GLASS_STYLE_CAPACITY,
        :CMD_FILL_GRADIENT_RECT, :CMD_STROKE_GRADIENT_ROUNDED_RECT,
        :CMD_DROP_SHADOW, :CMD_GLOW_RECT, :CMD_BLUR_BACKDROP, :CMD_SET_ROUNDED_CLIP,
        :GLASS_FLAG_DITHER, :GLASS_FLAG_KNOCKOUT, :GLASS_FLAG_REUSE, :GLASS_BLUR_QUALITY_SHIFT,
        :SdfParams, :GLGlassPool, :BlurOp, :GLBlurState, :MAX_BACKDROP_BLURS, :SDF_PARAM_CAPACITY,
    )
    for s in must_stay_internal
        @test !(s in exported)
        @test isdefined(Strata, s)
    end
end

@testset "Glass API: GlassStyle isbits, defaults and sanitization" begin
    @test isbitstype(GlassStyle)
    gs = GlassStyle()
    @test gs.blur_radius == 16.0f0
    @test gs.saturation == 1.25f0
    @test gs.grain == 0.015f0
    @test gs.radius == 12.0f0
    @test gs.border_width == 1.0f0
    @test gs.shadow_blur == 18.0f0
    @test gs.shadow_dx == 0.0f0
    @test gs.shadow_dy == 6.0f0
    @test gs.shadow_spread == 0.0f0
    @test color_a(gs.glow_color) == 0x00
    @test gs.glow_blur == 0.0f0
    @test gs.glow_spread == 0.0f0
    @test gs.fallback_alpha == 0xd8
    @test gs.blur_quality == 0x00
    @test !gs.reuse_backdrop

    for bad in (NaN32, Inf32, -Inf32, -5.0f0)
        s = GlassStyle(
            blur_radius = bad,
            saturation = bad,
            grain = bad,
            radius = bad,
            border_width = bad,
            shadow_blur = bad,
            shadow_dx = bad,
            shadow_dy = bad,
            shadow_spread = bad,
            glow_blur = bad,
            glow_spread = bad,
            blur_quality = 0x7f,
        )
        @test s.blur_radius == 0.0f0
        @test s.grain == 0.0f0
        @test s.radius == 0.0f0
        @test s.border_width == 0.0f0
        @test s.shadow_blur == 0.0f0
        @test s.glow_blur == 0.0f0
        @test s.blur_quality == 0x03
        if isfinite(bad)
            @test s.saturation == 0.0f0
            @test s.shadow_dx == -5.0f0
            @test s.shadow_dy == -5.0f0
            @test s.shadow_spread == -5.0f0
            @test s.glow_spread == -5.0f0
        else
            @test s.saturation == 1.0f0
            @test s.shadow_dx == 0.0f0
            @test s.shadow_dy == 0.0f0
            @test s.shadow_spread == 0.0f0
            @test s.glow_spread == 0.0f0
        end
    end

    clamped = GlassStyle(
        saturation = 9.0f0,
        grain = 0.75f0,
        shadow_dx = -300.0f0,
        shadow_dy = 300.0f0,
        shadow_spread = -3.0f0,
        glow_spread = 4.5f0,
    )
    @test clamped.saturation == 2.0f0
    @test clamped.grain == 0.1f0
    @test clamped.shadow_dx == -128.0f0
    @test clamped.shadow_dy == 127.0f0
    @test clamped.shadow_spread == -3.0f0
    @test clamped.glow_spread == 4.5f0
end

@testset "Glass API: glass_style(theme) and Theme invariance" begin
    @test sizeof(Theme) == 92
    @test fieldnames(Theme) == (
        :bg, :surface, :surface_alt, :border, :border_focus,
        :accent, :accent_hover, :accent_active,
        :accent_alt, :accent_alt_hover, :accent_alt_active,
        :text, :text_muted, :success, :warning, :danger,
        :radius_sm, :radius_md, :border_width,
        :font_sm, :font_md, :font_lg, :panel_header_h,
    )

    th_d = dark_theme()
    th_l = light_theme()
    th_c = compact_theme()
    th_h = high_contrast_theme()

    gs_d1 = glass_style(th_d)
    gs_d2 = glass_style(th_d)
    gs_l1 = glass_style(th_l)
    gs_l2 = glass_style(th_l)
    @test gs_d1 === gs_d2
    @test gs_l1 === gs_l2
    @test gs_d1 != gs_l1
    @test gs_d1.radius == th_d.radius_md
    @test gs_l1.radius == th_l.radius_md
    @test glass_style(th_c).radius == th_c.radius_md
    @test glass_style(th_h).border_width == 2.0f0
    @test glass_style(th_d; reuse_backdrop = true, blur_quality = 0x02).reuse_backdrop
    @test glass_style(th_d; reuse_backdrop = true, blur_quality = 0x02).blur_quality == 0x02
end

@testset "Glass API: draw_glass! command sequence and skipping" begin
    list = DrawList(16)
    r = Rect(10.0f0, 20.0f0, 120.0f0, 80.0f0)
    st = GlassStyle(
        tint = rgba(30, 45, 70, 120),
        blur_radius = 16.0f0,
        saturation = 1.25f0,
        grain = 0.02f0,
        radius = 10.0f0,
        border_hi = rgba(255, 255, 255, 130),
        border_lo = rgba(255, 255, 255, 12),
        border_width = 1.5f0,
        shadow_color = rgba(0, 0, 0, 96),
        shadow_blur = 14.0f0,
        shadow_dx = 2.0f0,
        shadow_dy = 5.0f0,
        shadow_spread = 1.0f0,
        glow_color = rgba(56, 189, 248, 80),
        glow_blur = 8.0f0,
        glow_spread = 2.0f0,
        fallback_alpha = 0xb4,
        blur_quality = 0x02,
        reuse_backdrop = true,
    )

    draw_glass!(list, r, st)
    @test list.count == Int32(5)

    c1 = list.commands[1]
    c2 = list.commands[2]
    c3 = list.commands[3]
    c4 = list.commands[4]
    c5 = list.commands[5]

    @test c1.kind == _GA.CMD_DROP_SHADOW
    @test (c1.p0, c1.p1, c1.p2, c1.p3) == (10.0f0, 20.0f0, 120.0f0, 80.0f0)
    @test c1.aux == 10.0f0 && c1.p4 == 14.0f0 && c1.p5 == 1.0f0
    @test c1.color == st.shadow_color
    @test c1.extra == _GA.GLASS_FLAG_KNOCKOUT
    @test _GA._unpack_i8_px(c1._pad1) == 2.0f0
    @test _GA._unpack_i8_px(c1._pad2) == 5.0f0

    @test c2.kind == _GA.CMD_GLOW_RECT
    @test (c2.p0, c2.p1, c2.p2, c2.p3) == (10.0f0, 20.0f0, 120.0f0, 80.0f0)
    @test c2.aux == 10.0f0 && c2.p4 == 8.0f0 && c2.p5 == 2.0f0
    @test c2.color == st.glow_color
    @test c2.extra == _GA.GLASS_FLAG_KNOCKOUT

    @test c3.kind == _GA.CMD_BLUR_BACKDROP
    @test (c3.p0, c3.p1, c3.p2, c3.p3) == (10.0f0, 20.0f0, 120.0f0, 80.0f0)
    @test c3.aux == 10.0f0 && c3.p4 == 16.0f0 && c3.p5 == 0.02f0
    @test c3.color == st.tint
    @test c3._pad1 == _GA._pack_saturation(1.25f0)
    @test c3._pad2 == 0xb4
    @test c3.extra == (_GA.GLASS_FLAG_REUSE | (0x02 << _GA.GLASS_BLUR_QUALITY_SHIFT))

    @test c4.kind == _GA.CMD_FILL_GRADIENT_RECT
    @test (c4.p0, c4.p1, c4.p2, c4.p3, c4.p4) == (10.0f0, 20.0f0, 120.0f0, 80.0f0, 10.0f0)
    @test c4.extra == 0x00 && c4._pad1 == _GA.GLASS_FLAG_DITHER

    @test c5.kind == _GA.CMD_STROKE_GRADIENT_ROUNDED_RECT
    @test (c5.p0, c5.p1, c5.p2, c5.p3, c5.p4) == (10.0f0, 20.0f0, 120.0f0, 80.0f0, 10.0f0)
    @test c5.aux == 1.5f0
    @test c5.color == st.border_hi
    @test _GA._f32_to_color(c5.p5) == st.border_lo
    @test c5.extra == 0x20

    # Zero-size / non-finite rects emit nothing.
    for bad_r in (
        Rect(0.0f0, 0.0f0, 0.0f0, 20.0f0),
        Rect(0.0f0, 0.0f0, 20.0f0, -1.0f0),
        Rect(NaN32, 0.0f0, 20.0f0, 20.0f0),
        Rect(0.0f0, 0.0f0, Inf32, 20.0f0),
    )
        reset!(list)
        draw_glass!(list, bad_r, st)
        @test list.count == Int32(0)
    end

    # Zero-alpha / zero-size parts are skipped deterministically.
    reset!(list)
    draw_glass!(list, r, GlassStyle(
        tint = rgba(0, 0, 0, 0),
        blur_radius = 0.0f0,
        border_width = 0.0f0,
        shadow_color = rgba(0, 0, 0, 0),
        glow_color = rgba(0, 0, 0, 0),
    ))
    @test list.count == Int32(0)

    # Disabling blur still emits gradient tint with full tint alpha at stop.
    reset!(list)
    no_blur = GlassStyle(
        tint = rgba(20, 30, 40, 180),
        blur_radius = 0.0f0,
        shadow_color = rgba(0, 0, 0, 0),
        border_width = 0.0f0,
    )
    draw_glass!(list, r, no_blur)
    @test list.count == Int32(1)
    @test list.commands[1].kind == _GA.CMD_FILL_GRADIENT_RECT
    @test _GA._f32_to_color(list.commands[1].p5) == rgba(20, 30, 40, 180)
end

@testset "Glass API: NODE_GLASS_PANEL, ZStack leaf and capacity guard" begin
    atlas = empty_sdf_atlas()
    inp = InputState()
    ui = UIContext(atlas, inp; node_cap = 128)
    list = DrawList(128)
    vp = Rect(0.0f0, 0.0f0, 320.0f0, 200.0f0)
    st = glass_style(dark_theme())

    begin_frame!(ui, vp, 0.016f0)
    begin_glass_panel!(ui, st; padding = Edges(16.0f0), gap = 8.0f0, weight = 1.0f0, clip = true)
        ui_label!(ui, "Inside")
    end_container!(ui)
    end_frame!(ui, list)

    @test ui.layout.nodes[1].kind == NODE_ZSTACK
    @test ui.layout.nodes[2].kind == NODE_GLASS_PANEL
    @test ui.layout.nodes[2].rect == vp
    @test ui.layout.nodes[3].rect.x == 16.0f0
    @test ui.layout.nodes[3].rect.y == 16.0f0
    @test ui.layout.glass_count == Int32(1)
    @test ui.layout.glass_overflow_count == Int32(0)

    kinds = [list.commands[i].kind for i in 1:Int(list.count)]
    @test kinds[1:4] == [_GA.CMD_DROP_SHADOW, _GA.CMD_BLUR_BACKDROP, _GA.CMD_FILL_GRADIENT_RECT, _GA.CMD_STROKE_GRADIENT_ROUNDED_RECT]
    @test kinds[5] == _GA.CMD_SET_CLIP
    @test (_GA.CMD_GLYPH in kinds[6:end-1] || _GA.CMD_SDF_GLYPH in kinds[6:end-1])
    @test kinds[end] == _GA.CMD_RESET_CLIP

    # Leaf ui_glass_panel! as a ZStack background + standalone leaf sizing
    reset!(list)
    begin_frame!(ui, vp, 0.016f0)
    begin_zstack!(ui; weight = 1.0f0)
        ui_glass_panel!(ui, st)
        begin_vstack!(ui; padding = Edges(12.0f0))
            ui_label!(ui, "Fore")
        end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    @test ui.layout.nodes[2].kind == NODE_ZSTACK
    @test ui.layout.nodes[3].kind == NODE_GLASS_PANEL
    @test ui.layout.nodes[3].rect == vp
    kinds_z = [list.commands[i].kind for i in 1:Int(list.count)]
    @test kinds_z[1:4] == [_GA.CMD_DROP_SHADOW, _GA.CMD_BLUR_BACKDROP, _GA.CMD_FILL_GRADIENT_RECT, _GA.CMD_STROKE_GRADIENT_ROUNDED_RECT]
    @test (_GA.CMD_GLYPH in kinds_z[5:end] || _GA.CMD_SDF_GLYPH in kinds_z[5:end])

    # Capacity guard: excess panels beyond table capacity fall back deterministically without growing
    cap_ui = UIContext(atlas, inp; node_cap = 128)
    cap_ui.layout = LayoutBuffer(128, 128, 32; glass_cap = 2)
    custom = GlassStyle(tint = rgba(255, 0, 0, 120), blur_radius = 24.0f0)
    _ga_overflow_frame_probe!(cap_ui, list, vp, custom, 5)
    @test cap_ui.layout.glass_count == Int32(2)
    @test cap_ui.layout.glass_overflow_count == Int32(3)
    @test length(cap_ui.layout.glass_styles) == 2
    @test cap_ui.layout.nodes[3].tb_idx == Int32(1)
    @test cap_ui.layout.nodes[4].tb_idx == Int32(2)
    @test cap_ui.layout.nodes[5].tb_idx == Int32(0)
    # Overflow nodes still emit glass using theme default (blur_radius == 16.0f0, not custom 24.0f0)
    blur_cmds = [list.commands[i] for i in 1:Int(list.count) if list.commands[i].kind == _GA.CMD_BLUR_BACKDROP]
    @test length(blur_cmds) == 5
    @test blur_cmds[1].p4 == 24.0f0
    @test blur_cmds[2].p4 == 24.0f0
    @test blur_cmds[3].p4 == 16.0f0
    @test blur_cmds[4].p4 == 16.0f0
    @test blur_cmds[5].p4 == 16.0f0

    # Reset clears counts and overflow counter on the next frame
    _ga_overflow_frame_probe!(cap_ui, list, vp, custom, 1)
    @test cap_ui.layout.glass_count == Int32(1)
    @test cap_ui.layout.glass_overflow_count == Int32(0)
end

@testset "Glass API: CPU vs Tiled parity, tessellate! and 0 B/frame" begin
    atlas = empty_sdf_atlas()
    inp = InputState()
    ui = UIContext(atlas, inp; node_cap = 256)
    list = DrawList(256)
    vp = Rect(0.0f0, 0.0f0, 192.0f0, 144.0f0)
    st_bg = glass_style(dark_theme())
    st_card = GlassStyle(
        tint = rgba(30, 50, 80, 140),
        blur_radius = 12.0f0,
        radius = 10.0f0,
        glow_color = rgba(56, 189, 248, 90),
        glow_blur = 6.0f0,
        reuse_backdrop = true,
    )

    _ga_scene_build!(ui, list, vp, st_bg, st_card)
    fb_cpu = Framebuffer(192, 144)
    fb_tiled = Framebuffer(192, 144)
    clear!(fb_cpu, rgba(8, 12, 22))
    clear!(fb_tiled, rgba(8, 12, 22))
    work = TileWork(fb_tiled; ntiles = 4)

    execute!(fb_cpu, list, atlas)
    execute_tiled!(fb_tiled, list, atlas, work)
    @test fb_cpu.pixels == fb_tiled.pixels
    @test any(p -> p != rgba(8, 12, 22).argb, fb_cpu.pixels)

    mesh = MeshBuffer()
    tessellate!(mesh, list, atlas, Int32(192), Int32(144))
    @test mesh.blur_count == Int32(1)
    @test mesh.blur_reuse_count == Int32(1)
    @test mesh.sdf_count >= Int32(5)

    # 0 B/frame steady state across draw_glass!, panels, execute!, execute_tiled!, tessellate!
    th = dark_theme()
    @test (@allocated glass_style(th)) == 0
    r = Rect(10.0f0, 10.0f0, 80.0f0, 40.0f0)
    _ga_draw_glass_probe!(list, r, st_bg)
    @test (@allocated _ga_draw_glass_probe!(list, r, st_bg)) == 0

    _ga_panel_frame_probe!(ui, list, vp, st_bg)
    @test (@allocated _ga_panel_frame_probe!(ui, list, vp, st_bg)) == 0

    _ga_scene_build!(ui, list, vp, st_bg, st_card)
    @test (@allocated _ga_scene_build!(ui, list, vp, st_bg, st_card)) == 0
    @test (@allocated execute!(fb_cpu, list, atlas)) == 0
    @test (@allocated execute_tiled!(fb_tiled, list, atlas, work)) == 0
    @test (@allocated tessellate!(mesh, list, atlas, Int32(192), Int32(144))) == 0

    # Overflow path also allocates 0 bytes
    full_ui = UIContext(atlas, inp; node_cap = 512)
    _ga_overflow_frame_probe!(full_ui, list, vp, st_bg, Int(_GA.GLASS_STYLE_CAPACITY) + 8)
    @test full_ui.layout.glass_overflow_count == Int32(8)
    @test (@allocated _ga_overflow_frame_probe!(full_ui, list, vp, st_bg, Int(_GA.GLASS_STYLE_CAPACITY) + 8)) == 0

    if isdefined(Main, :assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(glass_style, (Theme,))
        assert_zero_dynamic_dispatch(draw_glass!, (DrawList, Rect, GlassStyle))
        assert_zero_dynamic_dispatch(begin_glass_panel!, (UIContext, GlassStyle))
        assert_zero_dynamic_dispatch(ui_glass_panel!, (UIContext, GlassStyle))
        assert_zero_dynamic_dispatch(_GA._push_glass_style!, (LayoutBuffer, GlassStyle))
        assert_zero_dynamic_dispatch(_GA._emit_glass_panel!, (DrawList, LayoutBuffer, LayoutNode, Theme))
    end
end

function _surface_frame!(ui, list)
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, 320f0, 640f0), 0.016f0)
    begin_vstack!(ui)
    for role in instances(SurfaceRole)
        ui_glass_panel!(ui, surface_style(ui, role); height = 48f0)
    end
    end_container!(ui)
    end_frame!(ui, list)
end

@testset "Semantic surface hierarchy" begin
    @test isbitstype(SurfaceRole)
    for th in (dark_theme(), light_theme())
        ui = UIContext(empty_sdf_atlas(), InputState(); theme = th)
        list = DrawList(512)
        for role in instances(SurfaceRole)
            style = surface_style(ui, role)
            @test style == surface_style(th, role; tokens = ui.tokens)
            @test (style.blur_radius > 0f0) == (role == SURFACE_FLOATING_NAV)
            @test style.glow_blur == 0f0
        end
        @test surface_style(ui, SURFACE_BACKGROUND).border_width == 0f0
        @test surface_style(ui, SURFACE_INSET).tint == th.bg
        @test surface_style(ui, SURFACE_TOOLBAR).tint == th.surface_alt
        @test surface_style(ui, SURFACE_SELECTED).border_hi == th.accent
        @test surface_style(ui, SURFACE_SELECTED).tint != surface_style(ui, SURFACE_CARD).tint
        @test 0f0 == surface_style(ui, SURFACE_CARD).shadow_blur <
              surface_style(ui, SURFACE_INTERACTIVE).shadow_blur <
              surface_style(ui, SURFACE_POPUP).shadow_blur <
              surface_style(ui, SURFACE_MODAL).shadow_blur
        tk = with_tokens(ui.tokens; surface_overlay = th.success)
        @test surface_style(th, SURFACE_MODAL; tokens = tk).tint == th.success
        st = surface_style(ui, SURFACE_MODAL; tint = th.bg, border = th.warning,
                           border_width = 2f0, elevation = ELEV_NONE, radius = 4f0,
                           blur_radius = 6f0, glow_color = th.accent, glow_blur = 5f0,
                           fallback_alpha = 0xab)
        @test st.tint == th.bg && st.border_hi == st.border_lo == th.warning
        @test (st.border_width, st.shadow_blur, st.radius) == (2f0, 0f0, 4f0)
        @test (st.blur_radius, st.glow_color, st.glow_blur, st.fallback_alpha) == (6f0, th.accent, 5f0, 0xab)
        _surface_frame!(ui, list)
        @test (@allocated _surface_frame!(ui, list)) == 0
    end
    if isdefined(Main, :assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(surface_style, (UIContext, SurfaceRole))
        assert_zero_dynamic_dispatch(surface_style, (Theme, SurfaceRole))
    end
end
