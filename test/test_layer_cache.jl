using Test
using Strata

@testset "CPU Raster Layer Cache (execute_cached!)" begin
    @testset "Public API exports & internal visibility" begin
        exported = Set(names(Strata))
        for sym in (:LayerCache, :LayerCacheStats, :layer_cache_stats, :execute_cached!, :reset!,
                    :begin_scroll_hint!, :end_scroll_hint!,
                    :RetainedLayer, :render_layer!, :resize_layer!, :layer_texture, :composite_layer!)
            @test sym in exported
            @test isdefined(Strata, sym)
        end
        @test isbitstype(LayerCacheStats)

        for sym in (:_LAYER_CACHE_MERGE_GAP, :_LAYER_CACHE_MAX_DIRTY,
                    :_layer_copy_full!, :_layer_copy_rect!, :_layer_fill_rect!,
                    :_layer_scroll_blit!, :_layer_blit_opaque!, :_layer_blit_alpha!,
                    :_cmd_bounds, :_add_dirty_rect!, :_diff_to_dirty_rects!,
                    :_execute_range_clipped!, :_execute_range_with_snapshot!,
                    :_dispatch_tri_fill_clipped!, :_execute_cached_impl!,
                    :CMD_SCROLL_HINT, :SCROLL_HINT_BEGIN, :SCROLL_HINT_END)
            @test !(sym in exported)
            @test isdefined(Strata, sym)
        end

        c1 = LayerCache()
        @test c1.fb_width == Int32(0)
        @test c1.fb_height == Int32(0)
        @test length(c1.dirty_rects) == Int(Strata._LAYER_CACHE_MAX_DIRTY)
        c2 = LayerCache(120, 80; backdrop_cmds = 2)
        @test c2.fb_width == Int32(120)
        @test c2.fb_height == Int32(80)
        @test c2.backdrop_cmds == Int32(2)
        fb0 = Framebuffer(160, 90)
        c3 = LayerCache(fb0)
        @test c3.fb_width == Int32(160)
        @test c3.fb_height == Int32(90)
    end

    @testset "_cmd_bounds across all 21 CmdKinds & edge cases" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        fb_w = Int32(320)
        fb_h = Int32(240)
        tex = Texture2D(16, 16)

        list = DrawList(64)
        draw!(list, Rect(10.0f0, 12.0f0, 40.0f0, 20.0f0), Fill(rgba(255, 0, 0)))
        draw!(list, Rect(15.0f0, 18.0f0, 30.0f0, 22.0f0), Stroke(rgba(0, 255, 0), 2.0f0))
        draw!(list, RoundedRect(20.0f0, 25.0f0, 50.0f0, 30.0f0, 6.0f0), Fill(rgba(0, 0, 255)))
        draw!(list, RoundedRect(24.0f0, 28.0f0, 46.0f0, 28.0f0, 6.0f0), Stroke(rgba(255, 255, 0), 3.0f0))
        draw!(list, Circle(100.0f0, 80.0f0, 18.0f0), Fill(rgba(255, 0, 255)))
        draw!(list, Circle(140.0f0, 80.0f0, 16.0f0), Stroke(rgba(0, 255, 255), 3.0f0))
        draw!(list, Line(Vec2(10.0f0, 120.0f0), Vec2(90.0f0, 150.0f0)), Stroke(rgba(200, 200, 200), 2.5f0))
        draw!(list, Triangle(Vec2(120.0f0, 120.0f0), Vec2(180.0f0, 130.0f0), Vec2(145.0f0, 175.0f0)), Fill(rgba(100, 200, 50)))
        draw!(list, Triangle(Vec2(190.0f0, 120.0f0), Vec2(240.0f0, 125.0f0), Vec2(215.0f0, 170.0f0)), Stroke(rgba(50, 150, 250), 2.0f0))
        draw!(list, Glyph(30.0f0, 190.0f0, 2.0f0, UInt8('A')), Fill(rgba(255, 255, 255)))
        draw!(list, SDFGlyph(60.0f0, 210.0f0, 24.0f0, UInt8('W')), Fill(rgba(255, 255, 255)))
        draw!(list, Rect(200.0f0, 20.0f0, 24.0f0, 24.0f0), tex)
        draw!(list, Rect(235.0f0, 20.0f0, 28.0f0, 20.0f0), tex, 0.0f0, 0.0f0, 1.0f0, 1.0f0; angle = 0.6f0)
        draw!(list, RoundedRect(200.0f0, 60.0f0, 60.0f0, 30.0f0, 8.0f0), GradientFill(rgba(255, 10, 20), rgba(220, 40, 80), 0.4f0, true))
        draw!(list, RoundedRect(200.0f0, 100.0f0, 60.0f0, 30.0f0, 8.0f0), GradientStroke(rgba(255, 255, 255, 180), rgba(160, 180, 255, 40), 2.0f0, 0.7f0))
        draw!(list, DropShadow(10.0f0, 180.0f0, 60.0f0, 30.0f0, 6.0f0, 12.0f0, 2.0f0, 3.0f0, 4.0f0, true), Fill(rgba(0, 0, 0, 120)))
        draw!(list, GlowRect(90.0f0, 180.0f0, 60.0f0, 30.0f0, 6.0f0, 10.0f0, 1.0f0, true), Fill(rgba(80, 180, 255, 140)))
        draw!(list, BackdropBlur(170.0f0, 180.0f0, 60.0f0, 30.0f0, 6.0f0, 8.0f0, 0.01f0, 1.0f0, 0xb0, 0x00, false), Fill(rgba(24, 34, 56, 120)))

        @test Int(list.count) == 18
        for i in 1:Int(list.count)
            has_b, r = Strata._cmd_bounds(list.commands[i], atlas, fb_w, fb_h)
            @test has_b
            @test 0 <= r.x0 <= r.x1 <= fb_w
            @test 0 <= r.y0 <= r.y1 <= fb_h
            @test r.x1 > r.x0 && r.y1 > r.y0
        end

        # Clip commands have no standalone dirty bounds
        for ccmd in (
            DrawCommand(0f0, 0f0, 50f0, 50f0, 0f0, 0f0, 0f0, ColorRGBA(0), Strata.CMD_SET_CLIP, 0x00, 0x00, 0x00),
            DrawCommand(0f0, 0f0, 50f0, 50f0, 0f0, 0f0, 4f0, ColorRGBA(0), Strata.CMD_SET_ROUNDED_CLIP, 0x00, 0x00, 0x00),
            DrawCommand(0f0, 0f0, 0f0, 0f0, 0f0, 0f0, 0f0, ColorRGBA(0), Strata.CMD_RESET_CLIP, 0x00, 0x00, 0x00),
        )
            has_b, _ = Strata._cmd_bounds(ccmd, atlas, fb_w, fb_h)
            @test !has_b
        end

        # Non-finite coordinates fall back to unbounded (false)
        nan_cmd = DrawCommand(NaN32, 0f0, 20f0, 20f0, 0f0, 0f0, 0f0, rgba(255, 0, 0), Strata.CMD_FILL_RECT, 0x00, 0x00, 0x00)
        @test !Strata._cmd_bounds(nan_cmd, atlas, fb_w, fb_h)[1]
        inf_cmd = DrawCommand(0f0, 0f0, Inf32, 20f0, 0f0, 0f0, 0f0, rgba(255, 0, 0), Strata.CMD_FILL_RECT, 0x00, 0x00, 0x00)
        @test !Strata._cmd_bounds(inf_cmd, atlas, fb_w, fb_h)[1]

        # Huge blur on DropShadow clamps cleanly to viewport without Int32 overflow
        huge_sh = DrawCommand(20f0, 20f0, 40f0, 40f0, 1.0f38, 0f0, 4f0, rgba(0, 0, 0, 128), Strata.CMD_DROP_SHADOW, 0x00, 0x00, 0x00)
        hb_huge, r_huge = Strata._cmd_bounds(huge_sh, atlas, fb_w, fb_h)
        @test hb_huge
        @test r_huge == ClipRect(Int32(0), Int32(0), fb_w, fb_h)
    end

    @testset "Dirty-rect 16 px merge & 24-rect union cap" begin
        rects = Vector{ClipRect}(undef, Int(Strata._LAYER_CACHE_MAX_DIRTY))

        # 16 px gap merges
        cnt = Int32(0)
        col = false
        cnt, col = Strata._add_dirty_rect!(rects, cnt, col, ClipRect(10, 10, 20, 20))
        cnt, col = Strata._add_dirty_rect!(rects, cnt, col, ClipRect(36, 10, 46, 20))
        @test cnt == Int32(1)
        @test !col
        @test rects[1] == ClipRect(10, 10, 46, 20)

        # 17 px gap stays separate
        cnt, col = Strata._add_dirty_rect!(rects, cnt, col, ClipRect(63, 10, 73, 20))
        @test cnt == Int32(2)
        @test !col

        # Transitive bridging A -- B -- C merges all three into 1 rect
        cnt = Int32(0)
        col = false
        cnt, col = Strata._add_dirty_rect!(rects, cnt, col, ClipRect(10, 10, 20, 20))
        cnt, col = Strata._add_dirty_rect!(rects, cnt, col, ClipRect(50, 10, 60, 20))
        @test cnt == Int32(2)
        cnt, col = Strata._add_dirty_rect!(rects, cnt, col, ClipRect(25, 10, 45, 20))
        @test cnt == Int32(1)
        @test rects[1] == ClipRect(10, 10, 60, 20)

        # 24 disjoint rects stay 24; 25th collapses to 1 union rect; 26th stays 1 union
        cnt = Int32(0)
        col = false
        for i in 0:23
            x0 = Int32(i * 30)
            cnt, col = Strata._add_dirty_rect!(rects, cnt, col, ClipRect(x0, Int32(0), x0 + Int32(10), Int32(10)))
        end
        @test cnt == Int32(24)
        @test !col

        cnt, col = Strata._add_dirty_rect!(rects, cnt, col, ClipRect(Int32(24 * 30), Int32(0), Int32(24 * 30 + 10), Int32(10)))
        @test cnt == Int32(1)
        @test col
        @test rects[1] == ClipRect(Int32(0), Int32(0), Int32(24 * 30 + 10), Int32(10))

        cnt, col = Strata._add_dirty_rect!(rects, cnt, col, ClipRect(Int32(800), Int32(40), Int32(810), Int32(50)))
        @test cnt == Int32(1)
        @test col
        @test rects[1] == ClipRect(Int32(0), Int32(0), Int32(810), Int32(50))
    end

    @testset "4-mode hierarchy, index pairing, and fallbacks" begin
        atlas = empty_sdf_atlas()
        fb_c = Framebuffer(640, 200)
        fb_r = Framebuffer(640, 200)
        cache = LayerCache(fb_c)
        list = DrawList(128)

        function build_grid!(dl::DrawList, c1::ColorRGBA, c2::ColorRGBA, extra::Int = 0;
                             clip_override::Bool = false, nan_item::Bool = false)
            reset!(dl)
            draw!(dl, Rect(0f0, 0f0, 640f0, 200f0), Fill(rgba(15, 20, 35)))
            for i in 1:20
                x = Float32((i - 1) * 30 + 5)
                col = (i == 3) ? c1 : (i == 18 ? c2 : rgba(60, 80, 120))
                if clip_override && i == 10
                    set_clip!(dl, x, 20f0, 20f0, 40f0)
                end
                if nan_item && i == 10
                    push_cmd!(dl, DrawCommand(NaN32, 20f0, 20f0, 20f0, 0f0, 0f0, 0f0, col, Strata.CMD_FILL_RECT, 0x00, 0x00, 0x00))
                else
                    draw!(dl, Rect(x, 20f0, 20f0, 20f0), Fill(col))
                end
                if clip_override && i == 10
                    reset_clip!(dl)
                end
            end
            for j in 1:extra
                draw!(dl, Circle(Float32(30 + j * 40), 120f0, 12f0), Fill(rgba(220, 180, 60)))
            end
        end

        # Frame 1: FULL
        build_grid!(list, rgba(255, 0, 0), rgba(0, 255, 0))
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels
        st = layer_cache_stats(cache)
        @test st.full_frames == 1 && st.prefix_len == 1

        # Frame 2: UNCHANGED
        execute_cached!(fb_c, list, atlas, cache)
        st = layer_cache_stats(cache)
        @test st.unchanged_frames == 1
        @test fb_c.pixels == fb_r.pixels

        # Frame 3: DIRTY (equal length, 2 distant indices changed -> 2 dirty rects)
        build_grid!(list, rgba(255, 200, 0), rgba(0, 180, 255))
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels
        st = layer_cache_stats(cache)
        @test st.dirty_frames == 1
        @test st.last_dirty_rects == 2

        # Frame 4: DIRTY (grow unequal length)
        build_grid!(list, rgba(255, 200, 0), rgba(0, 180, 255), 2)
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels
        @test layer_cache_stats(cache).dirty_frames == 2

        # Frame 5: DIRTY (shrink unequal length)
        build_grid!(list, rgba(255, 200, 0), rgba(0, 180, 255), 0)
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels
        @test layer_cache_stats(cache).dirty_frames == 3

        # Frame 6: DIRTY when clip command is introduced (clip-aware diff)
        build_grid!(list, rgba(255, 200, 0), rgba(0, 180, 255); clip_override = true)
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels
        @test layer_cache_stats(cache).dirty_frames == 4

        # Frame 7: PREFIX fallback when unbounded (NaN) command is introduced
        build_grid!(list, rgba(255, 200, 0), rgba(0, 180, 255); nan_item = true)
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels
        @test layer_cache_stats(cache).prefix_frames == 1

        # Frame 8: Changing backdrop invalidates prefix -> FULL
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 640f0, 200f0), Fill(rgba(40, 10, 20)))
        draw!(list, Rect(10f0, 20f0, 20f0, 20f0), Fill(rgba(255, 255, 255)))
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels
        @test layer_cache_stats(cache).full_frames == 2
    end

    @testset "Subtle edge cases: Triangle left-clip, Glass NaN bits, Texture, Atlas, Resize" begin
        # 1. CMD_FILL_TRIANGLE partially clipped on the left by a dirty rect
        fb_c = Framebuffer(160, 120)
        fb_r = Framebuffer(160, 120)
        cache = LayerCache(fb_c)
        list = DrawList(32)
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 160f0, 120f0), Fill(rgba(10, 14, 24)))
        draw!(list, Triangle(Vec2(20f0, 20f0), Vec2(120f0, 35f0), Vec2(55f0, 100f0)), Fill(rgba(240, 120, 40, 220)))
        draw!(list, Rect(80f0, 10f0, 30f0, 90f0), Fill(rgba(40, 180, 240, 180)))
        execute_cached!(fb_c, list, cache)

        reset!(list)
        draw!(list, Rect(0f0, 0f0, 160f0, 120f0), Fill(rgba(10, 14, 24)))
        draw!(list, Triangle(Vec2(20f0, 20f0), Vec2(120f0, 35f0), Vec2(55f0, 100f0)), Fill(rgba(240, 120, 40, 220)))
        draw!(list, Rect(80f0, 10f0, 30f0, 90f0), Fill(rgba(120, 240, 80, 180)))
        execute_cached!(fb_c, list, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list)
        @test layer_cache_stats(cache).dirty_frames == 1
        @test fb_c.pixels == fb_r.pixels

        # 2. Gradient stop colors with r >= 128 (IEEE-754 NaN bit patterns in cmd.p5)
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 160f0, 120f0), Fill(rgba(10, 14, 24)))
        draw!(list, RoundedRect(20f0, 20f0, 100f0, 60f0, 8f0), GradientFill(rgba(255, 10, 20), rgba(192, 16, 32), 0.5f0, true))
        execute_cached!(fb_c, list, cache)
        execute_cached!(fb_c, list, cache)
        @test layer_cache_stats(cache).unchanged_frames == 1

        # Change stop color by 1 LSB (0xffc01020 -> 0xffc01021; both are NaN payloads!)
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 160f0, 120f0), Fill(rgba(10, 14, 24)))
        draw!(list, RoundedRect(20f0, 20f0, 100f0, 60f0, 8f0), GradientFill(rgba(255, 10, 20), rgba(192, 16, 33), 0.5f0, true))
        execute_cached!(fb_c, list, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list)
        @test layer_cache_stats(cache).dirty_frames == 3
        @test fb_c.pixels == fb_r.pixels

        # 3. Texture2D pixel mutation + texture_mark_dirty!
        tex = Texture2D(8, 8)
        texture_set_pixel!(tex, 2, 2, rgba(255, 0, 0))
        texture_mark_dirty!(tex)
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 160f0, 120f0), Fill(rgba(10, 14, 24)))
        draw!(list, Rect(30f0, 30f0, 32f0, 32f0), tex)
        execute_cached!(fb_c, list, cache)
        texture_set_pixel!(tex, 4, 4, rgba(0, 255, 0))
        texture_mark_dirty!(tex)
        execute_cached!(fb_c, list, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list)
        @test fb_c.pixels == fb_r.pixels

        # 4. Framebuffer resize invalidates cleanly
        resize_framebuffer!(fb_c, 200, 140)
        resize_framebuffer!(fb_r, 200, 140)
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 200f0, 140f0), Fill(rgba(10, 14, 24)))
        draw!(list, Rect(20f0, 20f0, 50f0, 50f0), Fill(rgba(200, 100, 50)))
        execute_cached!(fb_c, list, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list)
        @test fb_c.pixels == fb_r.pixels

        # 5. Non-self-clearing DrawList without clear_color falls back safely
        reset!(list)
        draw!(list, Rect(10f0, 10f0, 40f0, 40f0), Fill(rgba(255, 255, 255)))
        clear!(fb_c, rgba(5, 5, 5)); clear!(fb_r, rgba(5, 5, 5))
        execute_cached!(fb_c, list, cache)
        execute!(fb_r, list)
        @test fb_c.pixels == fb_r.pixels

        # 6. 5-arg clear_color overload + real Strata build_demo_list!
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        fb_d1 = Framebuffer(320, 200)
        fb_d2 = Framebuffer(320, 200)
        dcache = LayerCache(fb_d1)
        dlist = DrawList(4096)
        inp = InputState()
        ui = UIContext(atlas, inp)
        st = Strata.DemoState(320, 200; scene = 1, stress_count = 64)
        bg = rgba(11, 17, 32)
        for frame in 1:6
            if frame in (1, 4, 5, 6)
                Strata.step_demo!(st, inp, 0.016f0, 320f0, 200f0)
            end
            Strata.build_demo_list!(dlist, st, inp, ui, 320f0, 200f0)
            execute_cached!(fb_d1, dlist, atlas, dcache, bg)
            clear!(fb_d2, bg); execute!(fb_d2, dlist, atlas)
            @test fb_d1.pixels == fb_d2.pixels
        end
        @test layer_cache_stats(dcache).unchanged_frames >= 2
        # Changing clear_color invalidates & matches
        execute_cached!(fb_d1, dlist, atlas, dcache, rgba(25, 30, 45))
        clear!(fb_d2, rgba(25, 30, 45)); execute!(fb_d2, dlist, atlas)
        @test fb_d1.pixels == fb_d2.pixels
    end

    @testset "320-frame multi-mode stress sequence (0-pixel mismatch)" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        fb_c = Framebuffer(320, 240)
        fb_r = Framebuffer(320, 240)
        cache = LayerCache(fb_c)
        list = DrawList(512)
        tex1 = Texture2D(16, 16)
        tex2 = Texture2D(16, 16)
        for y in 1:16, x in 1:16
            texture_set_pixel!(tex1, x, y, rgba(x * 15, y * 15, 180, 220))
            texture_set_pixel!(tex2, x, y, rgba(200, x * 12, y * 12, 240))
        end
        texture_mark_dirty!(tex1)
        texture_mark_dirty!(tex2)

        for frame in 1:320
            if frame == 250
                resize_framebuffer!(fb_c, 360, 260)
                resize_framebuffer!(fb_r, 360, 260)
            end
            w = Float32(fb_c.width)
            h = Float32(fb_c.height)
            use_clear = (frame % 7 == 0)

            # Hold identical commands for 3-frame bursts to exercise UNCHANGED
            eff = div(frame - 1, 3) * 3 + 1
            reset!(list)
            bg_col = (eff % 97 == 1) ? rgba(22, 16, 36) : rgba(12, 18, 32)
            draw!(list, Rect(0f0, 0f0, w, h), Fill(bg_col))
            draw!(list, RoundedRect(8f0, 8f0, w - 16f0, h - 16f0, 10f0), Stroke(rgba(60, 90, 140), 1.5f0))

            # Equal-length & unequal-length dynamic region
            n_boxes = 4 + (eff % 5)
            for k in 1:n_boxes
                bx = Float32(16 + ((k * 37 + eff * 3) % 220))
                by = Float32(20 + (k * 29) % 120)
                col = rgba(50 + ((k * 40 + eff * 7) % 200), 120, 220, 210)
                draw!(list, Rect(bx, by, 26f0, 18f0), Fill(col))
            end

            # Glass, triangle, circle, line, SDF text, bitmap text, textures
            tx = Float32(24 + (eff % 80))
            draw!(list, Triangle(Vec2(tx, 140f0), Vec2(tx + 70f0, 150f0), Vec2(tx + 25f0, 210f0)), Fill(rgba(235, 110, 45, 210)))
            draw!(list, Circle(240f0, 60f0 + Float32(eff % 25), 14f0), Fill(rgba(80, 210, 140, 200)))
            draw!(list, Line(Vec2(20f0, 200f0), Vec2(160f0, 185f0 + Float32(eff % 20))), Stroke(rgba(255, 220, 90), 2.0f0))
            draw!(list, RoundedRect(180f0, 100f0, 90f0, 44f0, 8f0), GradientFill(rgba(255, 60, 80, 200), rgba(195, 25, 140, 220), 0.3f0, true))
            draw!(list, DropShadow(180f0, 100f0, 90f0, 44f0, 8f0, 8f0, 0f0, 2f0, 3f0, true), Fill(rgba(0, 0, 0, 110)))
            draw_sdf_text!(list, atlas, 20f0, 48f0, "Cache", 20f0, rgba(240, 244, 250))
            draw_text!(list, 20f0, 70f0, "F", 2.0f0, rgba(180, 220, 255))

            if eff % 11 == 1
                texture_set_pixel!(tex1, (eff % 16) + 1, (eff % 8) + 1, rgba(255, 255, 0))
                texture_mark_dirty!(tex1)
            end
            draw!(list, Rect(260f0, 160f0, 24f0, 24f0), (eff % 13 == 0) ? tex2 : tex1)

            # Periodic clip command (stays in DIRTY mode via clip-aware diff)
            if eff % 19 == 1
                set_clip!(list, 140f0, 90f0, 100f0, 80f0)
                draw!(list, Circle(190f0, 130f0, 35f0), Fill(rgba(120, 200, 255, 160)))
                reset_clip!(list)
            end

            # Periodic full-viewport translucent tint (triggers PREFIX mode)
            if eff % 37 == 1
                draw!(list, Rect(0f0, 0f0, w, h), Fill(rgba(20, 40, 80, 16)))
            end

            # Periodic >24 disjoint dirty rects (triggers 24-rect union cap)
            if eff % 29 == 1
                for m in 0:27
                    mx = Float32((m % 10) * 30 + 5)
                    my = Float32(div(m, 10) * 30 + 145)
                    draw!(list, Rect(mx, my, 8f0, 8f0), Fill(rgba(250, 90 + eff % 100, 120)))
                end
            end

            if use_clear
                execute_cached!(fb_c, list, atlas, cache, rgba(8, 12, 20))
                clear!(fb_r, rgba(8, 12, 20)); execute!(fb_r, list, atlas)
            else
                execute_cached!(fb_c, list, atlas, cache)
                clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
            end
            @test fb_c.pixels == fb_r.pixels
        end

        st = layer_cache_stats(cache)
        @test st.total_frames == UInt64(320)
        @test st.unchanged_frames > UInt64(0)
        @test st.dirty_frames > UInt64(0)
        @test st.prefix_frames > UInt64(0)
        @test st.full_frames > UInt64(0)
    end

    @testset "0 B/frame steady-state allocations & zero dynamic dispatch" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        fb = Framebuffer(320, 240)
        cache = LayerCache(fb)
        list = DrawList(128)
        list_clip = DrawList(128)
        bg = rgba(12, 18, 32)

        function fill_scene!(dl::DrawList, x::Float32)
            reset!(dl)
            draw!(dl, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(12, 18, 32)))
            draw!(dl, Rect(x, 40f0, 40f0, 30f0), Fill(rgba(255, 100, 50)))
            draw_sdf_text!(dl, atlas, 20f0, 120f0, "ZeroAlloc", 20f0, rgba(240, 240, 240))
        end

        function fill_clip_scene!(dl::DrawList, x::Float32)
            reset!(dl)
            draw!(dl, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(12, 18, 32)))
            set_clip!(dl, x, 30f0, 80f0, 80f0)
            draw!(dl, Circle(x + 40f0, 70f0, 30f0), Fill(rgba(80, 180, 255)))
            reset_clip!(dl)
        end

        # Warmup all 4 modes + reset! + layer_cache_stats
        fill_scene!(list, 20f0)
        execute_cached!(fb, list, atlas, cache)            # FULL
        execute_cached!(fb, list, atlas, cache)            # UNCHANGED
        fill_scene!(list, 30f0)
        execute_cached!(fb, list, atlas, cache)            # DIRTY
        fill_clip_scene!(list_clip, 40f0)
        execute_cached!(fb, list_clip, atlas, cache)       # DIRTY (clipped)
        fill_clip_scene!(list_clip, 50f0)
        execute_cached!(fb, list_clip, atlas, cache)       # DIRTY (clipped)
        reset!(list_clip)
        draw!(list_clip, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(12, 18, 32)))
        draw!(list_clip, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(20, 40, 80, 16)))
        execute_cached!(fb, list_clip, atlas, cache)       # PREFIX
        execute_cached!(fb, list, atlas, cache, bg)        # FULL with clear_color
        execute_cached!(fb, list, atlas, cache, bg)        # UNCHANGED with clear_color
        fill_scene!(list, 50f0)
        execute_cached!(fb, list, atlas, cache, bg)        # DIRTY with clear_color
        _ = layer_cache_stats(cache)
        reset!(cache)

        # Measure UNCHANGED (0 B)
        fill_scene!(list, 20f0)
        execute_cached!(fb, list, atlas, cache)
        @test (@allocated execute_cached!(fb, list, atlas, cache)) == 0
        @test (@allocated layer_cache_stats(cache)) == 0

        # Measure DIRTY (0 B)
        fill_scene!(list, 36f0)
        @test (@allocated execute_cached!(fb, list, atlas, cache)) == 0

        # Measure DIRTY with clip (0 B)
        fill_clip_scene!(list_clip, 50f0)
        @test (@allocated execute_cached!(fb, list_clip, atlas, cache)) == 0

        # Measure PREFIX (0 B)
        reset!(list_clip)
        draw!(list_clip, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(12, 18, 32)))
        draw!(list_clip, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(20, 40, 80, 16)))
        @test (@allocated execute_cached!(fb, list_clip, atlas, cache)) == 0
        @test layer_cache_stats(cache).prefix_frames == UInt64(1)

        # Measure FULL (0 B) via backdrop change
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(30, 20, 40)))
        draw!(list, Rect(20f0, 40f0, 40f0, 30f0), Fill(rgba(255, 100, 50)))
        @test (@allocated execute_cached!(fb, list, atlas, cache)) == 0

        # Measure 5-arg clear_color & reset!(cache) (0 B)
        execute_cached!(fb, list, atlas, cache, bg)
        @test (@allocated execute_cached!(fb, list, atlas, cache, bg)) == 0
        @test (@allocated reset!(cache)) == 0

        # Static dispatch audit (code_typed)
        _check_dispatch = if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch
        else
            function (f, argtypes)
                cts = code_typed(f, argtypes; optimize = true)
                @test length(cts) == 1
                ir, rettype = cts[1]
                @test isconcretetype(rettype) || rettype === Nothing
                has_dyn = any(ir.code) do stmt
                    stmt isa Expr && stmt.head === :call && !(
                        stmt.args[1] isa Core.Builtin ||
                        stmt.args[1] isa Core.IntrinsicFunction ||
                        (stmt.args[1] isa GlobalRef && isdefined(stmt.args[1].mod, stmt.args[1].name) &&
                         (getfield(stmt.args[1].mod, stmt.args[1].name) isa Core.Builtin ||
                          getfield(stmt.args[1].mod, stmt.args[1].name) isa Core.IntrinsicFunction))
                    )
                end
                @test !has_dyn
            end
        end
        _check_dispatch(execute_cached!, (Framebuffer, DrawList, SDFFontAtlas, LayerCache))
        _check_dispatch(execute_cached!, (Framebuffer, DrawList, LayerCache))
        _check_dispatch(execute_cached!, (Framebuffer, DrawList, SDFFontAtlas, LayerCache, ColorRGBA))
        _check_dispatch(execute_cached!, (Framebuffer, DrawList, LayerCache, ColorRGBA))
        _check_dispatch(layer_cache_stats, (LayerCache,))
        _check_dispatch(reset!, (LayerCache,))
    end

    @testset "Clip-aware dirty diff (SET_CLIP, SET_ROUNDED_CLIP, RESET_CLIP)" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        fb_c = Framebuffer(320, 240)
        fb_r = Framebuffer(320, 240)
        cache = LayerCache(fb_c)
        list = DrawList(64)

        # 1. Clip resized on unchanged commands in common suffix (suffix-divergence case)
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(10, 14, 24)))
        set_clip!(list, 40f0, 40f0, 100f0, 100f0)
        draw!(list, Rect(30f0, 30f0, 140f0, 140f0), Fill(rgba(220, 80, 60)))
        draw_sdf_text!(list, atlas, 44f0, 90f0, "Clipped", 18f0, rgba(255, 255, 255))
        reset_clip!(list)
        draw!(list, Rect(260f0, 180f0, 40f0, 40f0), Fill(rgba(60, 180, 120)))
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels

        reset!(list)
        draw!(list, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(10, 14, 24)))
        set_clip!(list, 60f0, 50f0, 90f0, 90f0)
        draw!(list, Rect(30f0, 30f0, 140f0, 140f0), Fill(rgba(220, 80, 60)))
        draw_sdf_text!(list, atlas, 44f0, 90f0, "Clipped", 18f0, rgba(255, 255, 255))
        reset_clip!(list)
        draw!(list, Rect(260f0, 180f0, 40f0, 40f0), Fill(rgba(60, 180, 120)))
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels
        @test layer_cache_stats(cache).dirty_frames == UInt64(1)

        # 2. Adding/removing set_clip! and set_rounded_clip! + reset_clip! (unequal lengths)
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(10, 14, 24)))
        set_clip!(list, 40f0, 40f0, 120f0, 120f0)
        set_rounded_clip!(list, 50f0, 50f0, 100f0, 100f0, 12f0)
        draw!(list, Circle(100f0, 100f0, 70f0), Fill(rgba(80, 180, 255)))
        reset_clip!(list)
        draw!(list, Rect(260f0, 180f0, 40f0, 40f0), Fill(rgba(60, 180, 120)))
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels
        @test layer_cache_stats(cache).dirty_frames == UInt64(2)

        # 3. Editing a command completely outside its active clip -> DIRTY with 0 dirty rects
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(10, 14, 24)))
        set_clip!(list, 20f0, 20f0, 80f0, 80f0)
        draw!(list, Rect(200f0, 20f0, 40f0, 40f0), Fill(rgba(255, 0, 0)))
        reset_clip!(list)
        execute_cached!(fb_c, list, atlas, cache)
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(10, 14, 24)))
        set_clip!(list, 20f0, 20f0, 80f0, 80f0)
        draw!(list, Rect(200f0, 20f0, 40f0, 40f0), Fill(rgba(0, 255, 0)))
        reset_clip!(list)
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels
        @test layer_cache_stats(cache).last_dirty_rects == Int32(0)

        # 4. CMD_FILL_TRIANGLE whose left CMD_SET_CLIP edge changes
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(10, 14, 24)))
        set_clip!(list, 40f0, 20f0, 140f0, 160f0)
        draw!(list, Triangle(Vec2(20f0, 30f0), Vec2(160f0, 50f0), Vec2(70f0, 150f0)), Fill(rgba(240, 140, 50, 220)))
        reset_clip!(list)
        execute_cached!(fb_c, list, atlas, cache)
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(10, 14, 24)))
        set_clip!(list, 55f0, 20f0, 125f0, 160f0)
        draw!(list, Triangle(Vec2(20f0, 30f0), Vec2(160f0, 50f0), Vec2(70f0, 150f0)), Fill(rgba(240, 140, 50, 220)))
        reset_clip!(list)
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels

        # 5. Non-finite CMD_SET_CLIP falls back cleanly to PREFIX
        reset!(list)
        draw!(list, Rect(0f0, 0f0, 320f0, 240f0), Fill(rgba(10, 14, 24)))
        set_clip!(list, NaN32, 20f0, 100f0, 100f0)
        draw!(list, Rect(20f0, 20f0, 40f0, 40f0), Fill(rgba(255, 255, 0)))
        reset_clip!(list)
        prev_pref = layer_cache_stats(cache).prefix_frames
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels
        @test layer_cache_stats(cache).prefix_frames == prev_pref + UInt64(1)
    end

    @testset "Scroll blit (CMD_SCROLL_HINT, SDF Sterbenz exactness, overlays, UI scroll/table)" begin
        @test sizeof(DrawCommand) == 36
        @test Integer(Strata.CMD_SCROLL_HINT) == 0x16

        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        fb_c = Framebuffer(480, 360)
        fb_r = Framebuffer(480, 360)
        cache = LayerCache(fb_c)
        list = DrawList(2048)

        function build_scroll_scene!(dl::DrawList, sy::Float32; with_glass_and_overlay::Bool = true)
            reset!(dl)
            draw!(dl, Rect(0f0, 0f0, 480f0, 360f0), Fill(rgba(12, 18, 32)))
            draw!(dl, RoundedRect(20f0, 20f0, 440f0, 320f0, 8f0), Fill(rgba(22, 30, 48)))
            draw!(dl, RoundedRect(20f0, 20f0, 440f0, 320f0, 8f0), Stroke(rgba(60, 90, 140), 1f0))
            set_clip!(dl, 21f0, 21f0, 438f0, 318f0)
            begin_scroll_hint!(dl, UInt32(101), Rect(21f0, 21f0, 438f0, 318f0), 0f0, sy)
            for row in 0:39
                ry = 24f0 + Float32(row) * 28f0 - sy
                (ry + 28f0 < 20f0 || ry > 345f0) && continue
                bg_r = (row % 2 == 0) ? rgba(28, 38, 60) : rgba(24, 34, 52)
                draw!(dl, Rect(26f0, ry, 428f0, 24f0), Fill(bg_r))
                draw_sdf_text!(dl, atlas, 34f0, ry + 18f0, "Row 0123456789 ABC", 14f0, rgba(235, 240, 250))
                if with_glass_and_overlay && row % 5 == 0
                    draw!(dl, RoundedRect(280f0, ry + 2f0, 120f0, 20f0, 4f0),
                          GradientFill(rgba(60, 100, 180, 200), rgba(30, 50, 100, 200), 0.4f0, true))
                    draw!(dl, DropShadow(280f0, ry + 2f0, 120f0, 20f0, 4f0, 4f0, 0f0, 1f0, 1f0, true),
                          Fill(rgba(0, 0, 0, 100)))
                end
            end
            end_scroll_hint!(dl, UInt32(101))
            reset_clip!(dl)
            if with_glass_and_overlay
                # Overlay badge overlapping scroll region
                draw!(dl, RoundedRect(300f0, 140f0, 120f0, 48f0, 6f0), Fill(rgba(20, 120, 200, 210)))
            end
        end

        # Cold frame -> FULL
        build_scroll_scene!(list, 0f0)
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels

        # Scroll down & up across power-of-2 boundaries -> SCROLL_BLIT, 0-pixel mismatch
        for sy in (12f0, 24f0, 36f0, 60f0, 96f0, 132f0, 168f0, 144f0, 108f0, 72f0, 36f0, 0f0)
            build_scroll_scene!(list, sy)
            execute_cached!(fb_c, list, atlas, cache)
            clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
            @test fb_c.pixels == fb_r.pixels
        end
        @test layer_cache_stats(cache).scroll_blit_frames == UInt64(12)

        # Non-integer dy falls back safely with 0-pixel mismatch
        build_scroll_scene!(list, 12.5f0)
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels

        # Full Strata UI begin_scroll! / end_scroll! and begin_table! / table_row! / end_table!
        fb_ui_c = Framebuffer(640, 400)
        fb_ui_r = Framebuffer(640, 400)
        ui_cache = LayerCache(fb_ui_c)
        ui_list = DrawList(4096)
        inp = InputState()
        ui = UIContext(atlas, inp)
        cols = [TableColumn("ID"; width = 80f0), TableColumn("Name"; width = 180f0), TableColumn("Value"; width = 120f0)]
        tbl_st = TableState()
        tbl_id = widget_id("scroll_tbl")
        row_cells = ["R", "Item", "1.23"]

        function run_ui_table_frame!(dl::DrawList, wy::Float32)
            inp.mouse_x = 200f0; inp.mouse_y = 200f0
            inp.wheel_y = wy
            reset!(dl)
            begin_frame!(ui, Rect(0f0, 0f0, 640f0, 400f0), 0.016f0)
            begin_vstack!(ui; padding = Edges(12f0), gap = 8f0, weight = 1f0)
            ui_label!(ui, "Scrollable Table"; bold = true)
            vis = begin_table!(ui, tbl_id, tbl_st, cols, 200)
            for r in vis
                table_row!(ui, tbl_id, tbl_st, r, row_cells, cols)
            end
            end_table!(ui, 200, vis)
            end_container!(ui)
            end_frame!(ui, dl)
        end

        run_ui_table_frame!(ui_list, 0f0)
        execute_cached!(fb_ui_c, ui_list, atlas, ui_cache, rgba(12, 18, 32))
        clear!(fb_ui_r, rgba(12, 18, 32)); execute!(fb_ui_r, ui_list, atlas)
        @test fb_ui_c.pixels == fb_ui_r.pixels

        for wy in (-1f0, -1f0, -1f0, 1f0, 1f0)
            run_ui_table_frame!(ui_list, wy)
            execute_cached!(fb_ui_c, ui_list, atlas, ui_cache, rgba(12, 18, 32))
            clear!(fb_ui_r, rgba(12, 18, 32)); execute!(fb_ui_r, ui_list, atlas)
            @test fb_ui_c.pixels == fb_ui_r.pixels
        end
        @test layer_cache_stats(ui_cache).scroll_blit_frames >= UInt64(4)

        # 0 B/frame steady-state allocation & zero dynamic dispatch for scroll blit
        build_scroll_scene!(list, 40f0; with_glass_and_overlay = false)
        execute_cached!(fb_c, list, atlas, cache)
        build_scroll_scene!(list, 64f0; with_glass_and_overlay = false)
        @test (@allocated execute_cached!(fb_c, list, atlas, cache)) == 0
        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(begin_scroll_hint!, (DrawList, UInt32, Rect, Float32, Float32))
            assert_zero_dynamic_dispatch(end_scroll_hint!, (DrawList, UInt32))
        end
    end

    @testset "RetainedLayer: offscreen caching, compositing & 240-frame multi-scenario parity" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        layer = RetainedLayer(180, 240)
        @test layer_texture(layer).pixels === layer.fb.pixels
        v0 = layer_texture(layer).version

        llist = DrawList(512)
        reset!(llist)
        draw!(llist, Rect(0f0, 0f0, 180f0, 240f0), Fill(rgba(22, 28, 44)))
        draw!(llist, RoundedRect(10f0, 10f0, 160f0, 44f0, 6f0), Fill(rgba(40, 80, 140, 200)))
        draw_sdf_text!(llist, atlas, 18f0, 38f0, "Drawer", 16f0, rgba(240, 244, 250))

        # Cold render -> true, version bumped
        @test render_layer!(layer, llist, atlas) == true
        v1 = layer_texture(layer).version
        @test v1 > v0
        @test layer.renders == UInt64(1) && layer.hits == UInt64(0)

        # Unchanged hit -> false, version unchanged
        @test render_layer!(layer, llist, atlas) == false
        @test layer_texture(layer).version == v1
        @test layer.hits == UInt64(1)

        # composite_layer! opaque & translucent bit-exact parity vs execute!
        fb_comp = Framebuffer(320, 240)
        fb_ref = Framebuffer(320, 240)
        clear!(fb_comp, rgba(12, 18, 32))
        clear!(fb_ref, rgba(12, 18, 32))
        composite_layer!(fb_comp, layer, Int32(140), Int32(0))
        comp_list = DrawList(16)
        draw!(comp_list, Rect(140f0, 0f0, 180f0, 240f0), layer_texture(layer))
        execute!(fb_ref, comp_list, atlas)
        @test fb_comp.pixels == fb_ref.pixels

        clear!(fb_comp, rgba(12, 18, 32))
        clear!(fb_ref, rgba(12, 18, 32))
        composite_layer!(fb_comp, layer, Int32(140), Int32(10); alpha = 0x80)
        reset!(comp_list)
        draw!(comp_list, Rect(140f0, 10f0, 180f0, 240f0), layer_texture(layer); tint = rgba(255, 255, 255, 128))
        execute!(fb_ref, comp_list, atlas)
        @test fb_comp.pixels == fb_ref.pixels

        # resize_layer! no-op (0 B) and actual resize invalidation
        @test (@allocated resize_layer!(layer, 180, 240)) == 0
        resize_layer!(layer, 200, 240)
        @test layer.fb.width == Int32(200) && layer_texture(layer).width == Int32(200)
        @test layer.dirty == true
        reset!(layer)
        @test layer.hits == UInt64(0) && layer.renders == UInt64(0)

        # 240-frame multi-scenario sequence: table scroll + search re-filter + drawer slide
        W, H = 480, 320
        table_layer = RetainedLayer(W, H)
        drawer_layer = RetainedLayer(160, H)
        main_cache = LayerCache(W, H)
        fb_main = Framebuffer(W, H)
        fb_ref_main = Framebuffer(W, H)
        fb_ref_tbl = Framebuffer(W, H)
        fb_ref_drw = Framebuffer(160, H)
        tbl_ref_tex = Texture2D(W, H)
        drw_ref_tex = Texture2D(160, H)
        tbl_list = DrawList(2048)
        drw_list = DrawList(512)
        main_list = DrawList(32)
        ref_main_list = DrawList(32)

        function build_table_layer!(dl::DrawList, nrows::Int, sy::Float32)
            reset!(dl)
            draw!(dl, Rect(0f0, 0f0, Float32(W), Float32(H)), Fill(rgba(12, 18, 32)))
            draw!(dl, Rect(12f0, 12f0, Float32(W - 24), 28f0), Fill(rgba(22, 32, 54)))
            draw_sdf_text!(dl, atlas, 20f0, 24f0, "Telemetry Table", 14f0, rgba(230, 236, 248))
            set_clip!(dl, 12f0, 44f0, Float32(W - 24), Float32(H - 56))
            begin_scroll_hint!(dl, UInt32(55), Rect(12f0, 44f0, Float32(W - 24), Float32(H - 56)), 0f0, sy)
            for r in 0:(nrows - 1)
                ry = 48f0 + Float32(r) * 24f0 - sy
                (ry + 24f0 < 40f0 || ry > Float32(H)) && continue
                col = (r % 2 == 0) ? rgba(24, 34, 56) : rgba(20, 28, 46)
                draw!(dl, Rect(16f0, ry, Float32(W - 32), 20f0), Fill(col))
                draw_sdf_text!(dl, atlas, 24f0, ry + 15f0, "Signal Row", 13f0, rgba(210, 224, 245))
            end
            end_scroll_hint!(dl, UInt32(55))
            reset_clip!(dl)
        end

        function build_drawer_layer!(dl::DrawList, tag::Int)
            reset!(dl)
            draw!(dl, Rect(0f0, 0f0, 160f0, Float32(H)), Fill(rgba(26, 36, 58)))
            draw!(dl, Rect(0f0, 0f0, 2f0, Float32(H)), Fill(rgba(80, 150, 230)))
            draw_sdf_text!(dl, atlas, 14f0, 30f0, "Inspector", 16f0, rgba(245, 248, 255))
            c = tag % 2 == 0 ? rgba(70, 140, 220) : rgba(220, 130, 60)
            draw!(dl, RoundedRect(14f0, 56f0, 132f0, 40f0, 6f0), Fill(c))
        end

        sy = 0f0
        nrows = 60
        drawer_x = Float32(W)
        for f in 1:240
            if f <= 80
                # Phase 1: Scroll down & up while drawer closed
                sy = f <= 40 ? Float32(f * 8) : Float32((80 - f) * 8)
            elseif f <= 160
                # Phase 2: Drawer slides in (81..110), pauses (111..130), slides out (131..160)
                if f <= 110
                    drawer_x = Float32(W - (f - 80) * 5)
                elseif f <= 130
                    drawer_x = Float32(W - 150)
                else
                    drawer_x = Float32(W - (160 - f) * 5)
                end
            else
                # Phase 3: Re-filter row count while drawer open & scrolling
                drawer_x = Float32(W - 150)
                if f % 20 == 1
                    nrows = (nrows == 60) ? 18 : ((nrows == 18) ? 40 : 60)
                    sy = 0f0
                elseif f % 2 == 0
                    sy = min(sy + 12f0, 180f0)
                end
            end
            drw_tag = div(f - 1, 25)

            build_table_layer!(tbl_list, nrows, sy)
            build_drawer_layer!(drw_list, drw_tag)

            render_layer!(table_layer, tbl_list, atlas)
            render_layer!(drawer_layer, drw_list, atlas)

            reset!(main_list)
            draw!(main_list, Rect(0f0, 0f0, Float32(W), Float32(H)), layer_texture(table_layer))
            if drawer_x < Float32(W)
                draw!(main_list, Rect(drawer_x, 0f0, 160f0, Float32(H)), layer_texture(drawer_layer))
            end
            execute_cached!(fb_main, main_list, atlas, main_cache)

            # Reference uncached render from scratch
            execute!(fb_ref_tbl, tbl_list, atlas)
            copyto!(tbl_ref_tex.pixels, fb_ref_tbl.pixels); texture_mark_dirty!(tbl_ref_tex)
            execute!(fb_ref_drw, drw_list, atlas)
            copyto!(drw_ref_tex.pixels, fb_ref_drw.pixels); texture_mark_dirty!(drw_ref_tex)
            reset!(ref_main_list)
            draw!(ref_main_list, Rect(0f0, 0f0, Float32(W), Float32(H)), tbl_ref_tex)
            if drawer_x < Float32(W)
                draw!(ref_main_list, Rect(drawer_x, 0f0, 160f0, Float32(H)), drw_ref_tex)
            end
            clear!(fb_ref_main, rgba(0, 0, 0))
            execute!(fb_ref_main, ref_main_list, atlas)
            @test fb_main.pixels == fb_ref_main.pixels
        end
        @test table_layer.cache.scroll_blit_frames > UInt64(0)
        @test drawer_layer.hits > UInt64(100)

        # 0 B/frame steady-state allocation & zero dynamic dispatch for RetainedLayer
        build_drawer_layer!(drw_list, 0)
        render_layer!(drawer_layer, drw_list, atlas)
        @test (@allocated render_layer!(drawer_layer, drw_list, atlas)) == 0
        @test (@allocated composite_layer!(fb_main, drawer_layer, Int32(320), Int32(0))) == 0
        @test (@allocated reset!(drawer_layer)) == 0
        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(render_layer!, (RetainedLayer, DrawList, SDFFontAtlas))
            assert_zero_dynamic_dispatch(render_layer!, (RetainedLayer, DrawList))
            assert_zero_dynamic_dispatch(render_layer!, (RetainedLayer, DrawList, SDFFontAtlas, ColorRGBA))
            assert_zero_dynamic_dispatch(render_layer!, (RetainedLayer, DrawList, ColorRGBA))
            assert_zero_dynamic_dispatch(composite_layer!, (Framebuffer, RetainedLayer, Int32, Int32))
            assert_zero_dynamic_dispatch(resize_layer!, (RetainedLayer, Int, Int))
            assert_zero_dynamic_dispatch(layer_texture, (RetainedLayer,))
            assert_zero_dynamic_dispatch(reset!, (RetainedLayer,))
        end
    end

    @testset "Tighter shadow & glow bounds (knockout hole, per-side trim, zero-blur)" begin
        atlas = empty_sdf_atlas()
        fb_w = Int32(400)
        fb_h = Int32(300)

        # 1. Zero-blur shadow/glow bounds strictly tighter than 3*sigma+1
        sh0 = DrawCommand(100f0, 80f0, 80f0, 50f0, 0f0, 0f0, 4f0, rgba(0, 0, 0, 180), Strata.CMD_DROP_SHADOW, 0x00, 0x00, 0x00)
        ok0, r0 = Strata._cmd_bounds(sh0, atlas, fb_w, fb_h)
        @test ok0 && r0 == ClipRect(99, 79, 181, 131)

        # 2. Fully-occluded knockout shadow (negative spread) returns _EMPTY_CLIP
        sh_occ = DrawCommand(100f0, 80f0, 120f0, 80f0, 0f0, -4f0, 4f0, rgba(0, 0, 0, 180),
                             Strata.CMD_DROP_SHADOW, Strata.GLASS_FLAG_KNOCKOUT, 0x00, 0x00)
        ok_occ, r_occ = Strata._cmd_bounds(sh_occ, atlas, fb_w, fb_h)
        @test ok_occ && r_occ == Strata._EMPTY_CLIP

        # 3. Directional knockout DropShadow trims top edge against hole
        sh_dir = DrawCommand(100f0, 80f0, 120f0, 80f0, 4f0, -2f0, 4f0, rgba(0, 0, 0, 160),
                             Strata.CMD_DROP_SHADOW, Strata.GLASS_FLAG_KNOCKOUT,
                             Strata._pack_i8_px(0f0), Strata._pack_i8_px(8f0))
        ok_dir, r_dir = Strata._cmd_bounds(sh_dir, atlas, fb_w, fb_h)
        @test ok_dir
        @test r_dir.y0 >= Int32(82) # trimmed below top of caster!

        # 4. Large GlowRect toggle produces 4 perimeter dirty rects excluding interior pixels
        fb_c = Framebuffer(400, 300)
        fb_r = Framebuffer(400, 300)
        cache = LayerCache(fb_c)
        list = DrawList(64)

        function build_card!(dl::DrawList, focused::Bool, inner_col::ColorRGBA)
            reset!(dl)
            draw!(dl, Rect(0f0, 0f0, 400f0, 300f0), Fill(rgba(12, 18, 32)))
            if focused
                draw!(dl, GlowRect(80f0, 60f0, 200f0, 160f0, 8f0, 10f0, 2f0, true), Fill(rgba(80, 180, 255, 160)))
            end
            draw!(dl, RoundedRect(80f0, 60f0, 200f0, 160f0, 8f0), Fill(rgba(28, 38, 58, 220)))
            draw!(dl, Rect(130f0, 110f0, 100f0, 40f0), Fill(inner_col))
        end

        build_card!(list, false, rgba(200, 80, 60))
        execute_cached!(fb_c, list, atlas, cache)
        build_card!(list, true, rgba(200, 80, 60))
        execute_cached!(fb_c, list, atlas, cache)
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels
        @test layer_cache_stats(cache).last_dirty_rects == Int32(4)

        # Interior widget update inside shadowed/glowing card stays bit-exact and 0 B/frame
        build_card!(list, true, rgba(60, 200, 120))
        @test (@allocated execute_cached!(fb_c, list, atlas, cache)) == 0
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        @test fb_c.pixels == fb_r.pixels

        # 5. Randomized fuzz across DropShadow & GlowRect (0-pixel mismatch vs execute!)
        for seed in 1:40
            ko = (seed % 2 == 0)
            rad = Float32((seed * 7) % 36)
            blur = Float32((seed % 5 == 0) ? 0 : ((seed * 3) % 24))
            spread = Float32(((seed * 5) % 13) - 6)
            dx = Float32(((seed * 3) % 17) - 8)
            dy = Float32(((seed * 7) % 17) - 8)

            reset!(list)
            draw!(list, Rect(0f0, 0f0, 400f0, 300f0), Fill(rgba(10, 14, 24)))
            draw!(list, DropShadow(100f0, 70f0, 160f0, 120f0, rad, blur, spread, dx, dy, ko),
                  Fill(rgba(0, 0, 0, 140)))
            draw!(list, GlowRect(110f0, 80f0, 140f0, 100f0, rad * 0.5f0, blur, spread * 0.5f0, ko),
                  Fill(rgba(90, 190, 255, 110)))
            execute_cached!(fb_c, list, atlas, cache)
            clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
            @test fb_c.pixels == fb_r.pixels
        end
    end
end
