using Test
using Strata

@testset "M12-S3: 64+ Vector Icons & ui_markdown!" begin
    @testset "64+ Vector Icons" begin
        all_icons = instances(IconKind)
        @test length(all_icons) >= 64
        list = DrawList(2048)
        function _draw_all_icons!(l, icons)
            reset!(l)
            for (k, ic) in enumerate(icons)
                draw_icon!(l, ic, Float32(k * 20), 10.0f0, 18.0f0, rgba(240, 240, 255))
            end
            return Int(l.count)
        end
        n1 = _draw_all_icons!(list, all_icons)
        @test n1 >= 64
        @test (@allocated _draw_all_icons!(list, all_icons)) == 0
    end

    @testset "ui_markdown! Rich Text & Clickable Links (0 B/frame)" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(2048)
        md = "# Heading 1\n## Subheading\n- Bullet **bold** and `inline_code`\nSee [Strata Docs](https://example.org/docs) for details."
        id = widget_id("m12_md")

        begin_frame!(ui, Rect(0.0f0, 0.0f0, 520.0f0, 300.0f0), 0.016f0)
        clicked_url = ui_markdown!(ui, id, md; width = 480.0f0)
        end_frame!(ui, list)
        @test clicked_url == ""
        @test length(list) > 5

        r = widget_rect(ui, id)
        @test r.w > 100.0f0 && r.h > 60.0f0

        # Click on the link line (4th line)
        reset!(list)
        reset_frame_input!(inp)
        # Line 1: # Heading (~34px), Line 2: ## Sub (~28px), Line 3: - Bullet (~24px), Line 4: See [Strata Docs]...
        # Click around x = r.x + 110, y = r.y + 92
        inp.mouse_x = r.x + 110.0f0
        inp.mouse_y = r.y + 105.0f0
        inp.mouse_clicked = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 520.0f0, 300.0f0), 0.016f0)
        clicked_url = ui_markdown!(ui, id, md; width = 480.0f0)
        end_frame!(ui, list)
        @test clicked_url == "https://example.org/docs"

        # Steady-state 0 B/frame allocation check
        function _step_md!(u, l, mid, txt)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 520.0f0, 300.0f0), 0.016f0)
            ui_markdown!(u, mid, txt; width = 480.0f0)
            end_frame!(u, l)
            return nothing
        end
        reset_frame_input!(inp)
        _step_md!(ui, list, id, md)
        @test (@allocated _step_md!(ui, list, id, md)) == 0
    end

    @testset "ui_markdown! linear-time scaling on unclosed brackets (#25)" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(8192)
        id = widget_id("m12_md_perf")

        function _step_md_perf!(u, l, mid, txt)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
            res = ui_markdown!(u, mid, txt; width = 480.0f0)
            end_frame!(u, l)
            return res
        end

        function _min_frame_time(u, l, mid, txt)
            reset_frame_input!(u.input)
            _step_md_perf!(u, l, mid, txt)
            r = widget_rect(u, mid)
            u.input.mouse_x = r.x + 10.0f0
            u.input.mouse_y = r.y + 6.0f0
            _step_md_perf!(u, l, mid, txt)
            best = Inf
            for _ in 1:3
                t = @elapsed _step_md_perf!(u, l, mid, txt)
                t < best && (best = t)
            end
            return best
        end

        budget_s = Base.JLOptions().code_coverage != 0 ? 0.50 : 0.016
        t_20k = _min_frame_time(ui, list, id, repeat("[", 20_000))
        for pat in (
            repeat("[", 80_000),
            repeat("[a", 40_000),
            repeat("[a](", 20_000),
            repeat("[", 40_000) * "](x",
        )
            t = _min_frame_time(ui, list, id, pat)
            @test t < budget_s
        end
        s_80k = repeat("[", 80_000)
        t_80k = _min_frame_time(ui, list, id, s_80k)
        @test t_80k < budget_s
        @test t_80k <= max(8.0 * t_20k, 0.005)
        @test (@allocated _step_md_perf!(ui, list, id, s_80k)) == 0

        # 2 KB caps on link label and URL length
        reset_frame_input!(inp)
        big_label = "[" * repeat("a", 2049) * "](https://bad.org)\n[ok](https://ok.org)"
        _step_md_perf!(ui, list, id, big_label)
        r = widget_rect(ui, id)
        lh = ui.theme.font_sm * 1.45f0
        inp.mouse_x = r.x + 10.0f0
        inp.mouse_y = r.y + 6.0f0
        inp.mouse_clicked = true
        @test _step_md_perf!(ui, list, id, big_label) == ""
        inp.mouse_y = r.y + lh + 6.0f0
        @test _step_md_perf!(ui, list, id, big_label) == "https://ok.org"

        reset_frame_input!(inp)
        big_url = "[bad](https://example.org/" * repeat("a", 2049) * ")\n[ok](https://ok.org)"
        _step_md_perf!(ui, list, id, big_url)
        r = widget_rect(ui, id)
        inp.mouse_x = r.x + 6.0f0
        inp.mouse_y = r.y + 6.0f0
        inp.mouse_clicked = true
        @test _step_md_perf!(ui, list, id, big_url) == ""
        inp.mouse_y = r.y + lh + 6.0f0
        @test _step_md_perf!(ui, list, id, big_url) == "https://ok.org"
    end

    @testset "ui_markdown! balanced parentheses in link URLs (#26)" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(8192)
        id = widget_id("m12_md_parens")

        function _click_md!(u, l, mid, txt, dx::Float32)
            reset_frame_input!(u.input)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
            ui_markdown!(u, mid, txt; width = 480.0f0)
            end_frame!(u, l)
            r = widget_rect(u, mid)
            u.input.mouse_x = r.x + dx
            u.input.mouse_y = r.y + 6.0f0
            u.input.mouse_clicked = true
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
            res = ui_markdown!(u, mid, txt; width = 480.0f0)
            end_frame!(u, l)
            return res
        end

        @test _click_md!(ui, list, id, "[Wiki](https://en.wikipedia.org/wiki/Foo_(bar))", 10.0f0) == "https://en.wikipedia.org/wiki/Foo_(bar)"
        @test _click_md!(ui, list, id, "[a](http://x/(y))", 6.0f0) == "http://x/(y)"
        @test _click_md!(ui, list, id, "[Deep](https://example.org/a_(b_(c)))", 10.0f0) == "https://example.org/a_(b_(c))"
        @test _click_md!(ui, list, id, "[Multi](https://example.org/(a)/(b))", 10.0f0) == "https://example.org/(a)/(b)"

        two_links = "[First](http://x/(y)) and [Second](http://z/(w))"
        @test _click_md!(ui, list, id, two_links, 10.0f0) == "http://x/(y)"
        dx_second = Strata.measure_text_width(atlas, "First and ", ui.theme.font_sm) + 10.0f0
        @test _click_md!(ui, list, id, two_links, dx_second) == "http://z/(w)"

        unbalanced_then_valid = "[Bad](http://x/(y) [Good](https://ok.org/page_(1))"
        @test _click_md!(ui, list, id, unbalanced_then_valid, 8.0f0) == ""
        dx_good = Strata.measure_text_width(atlas, "[Bad](http://x/(y) ", ui.theme.font_sm) + 10.0f0
        @test _click_md!(ui, list, id, unbalanced_then_valid, dx_good) == "https://ok.org/page_(1)"

        too_deep = "[Deep](http://x/" * repeat("(", 40) * "y" * repeat(")", 40) * ")"
        @test _click_md!(ui, list, id, too_deep, 10.0f0) == ""

        # Adversarial balanced-paren inputs stay linear time
        budget_s_26 = Base.JLOptions().code_coverage != 0 ? 0.50 : 0.016
        for pat in (
            repeat("[a]((", 16_000),
            repeat("[", 20_000) * "](" * repeat("()", 20_000),
        )
            reset_frame_input!(inp)
            reset!(list)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
            ui_markdown!(ui, id, pat; width = 480.0f0)
            end_frame!(ui, list)
            r = widget_rect(ui, id)
            inp.mouse_x = r.x + 10.0f0
            inp.mouse_y = r.y + 6.0f0
            best = Inf
            for _ in 1:3
                t = @elapsed begin
                    reset!(list)
                    begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
                    ui_markdown!(ui, id, pat; width = 480.0f0)
                    end_frame!(ui, list)
                end
                t < best && (best = t)
            end
            @test best < budget_s_26
        end

        wiki_md = "[Wiki](https://en.wikipedia.org/wiki/Foo_(bar))"
        function _step_wiki!(u, l, mid, txt)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
            ui_markdown!(u, mid, txt; width = 480.0f0)
            end_frame!(u, l)
            return nothing
        end
        reset_frame_input!(inp)
        _step_wiki!(ui, list, id, wiki_md)
        @test (@allocated _step_wiki!(ui, list, id, wiki_md)) == 0
    end
end

@testset "Icon dispatch and instrument outlines" begin
    list, reference = DrawList(128), DrawList(128)
    args = (9f0, 9f0, 20f0, rgba(97,220,255))
    draw_icon!(list, ICON_NONE, args...)
    @test list.count == 0
    @test (@allocated draw_icon!(list, ICON_NONE, 9f0, 9f0, 20f0, rgba(97,220,255))) == 0
    groups = (
        (Strata._draw_icon_media!, (ICON_PLAY, ICON_PAUSE, ICON_STOP, ICON_PLUS, ICON_MINUS, ICON_CHECK, ICON_CLOSE, ICON_RESET)),
        (Strata._draw_icon_desktop!, (ICON_SAVE, ICON_FOLDER, ICON_SETTINGS, ICON_ALERT, ICON_LOCK, ICON_UNLOCK, ICON_SUN, ICON_MOON)),
        (Strata._draw_icon_controls!, (ICON_VALVE, ICON_PUMP, ICON_ZOOM_IN, ICON_ZOOM_OUT, ICON_THERM, ICON_GAUGE)),
        (Strata._draw_icon_edit!, (ICON_SEARCH, ICON_FILTER, ICON_UNDO, ICON_REDO, ICON_COPY, ICON_PASTE, ICON_CUT, ICON_TRASH, ICON_EDIT, ICON_REFRESH)),
        (Strata._draw_icon_status_files!, (ICON_INFO, ICON_WARNING, ICON_ERROR, ICON_EYE, ICON_EYE_OFF, ICON_PIN, ICON_HOME, ICON_FILE,
                                         ICON_FILE_PLUS, ICON_DOWNLOAD, ICON_UPLOAD, ICON_EXPORT, ICON_IMPORT)),
        (Strata._draw_icon_dev_views!, (ICON_TERMINAL, ICON_CODE, ICON_BUG, ICON_LAYERS, ICON_GRID, ICON_LIST, ICON_TABLE, ICON_CHART, ICON_SLIDERS)),
        (Strata._draw_icon_nav!, (ICON_CHEVRON_UP, ICON_CHEVRON_DOWN, ICON_CHEVRON_LEFT, ICON_CHEVRON_RIGHT,
                                  ICON_ARROW_UP, ICON_ARROW_DOWN, ICON_ARROW_LEFT, ICON_ARROW_RIGHT, ICON_MENU, ICON_MORE)),
        (Strata._draw_icon_instrument!, (ICON_PACKAGE, ICON_FUEL, ICON_ROUTE, ICON_ROCKET, ICON_EXPAND, ICON_COLLAPSE)),
    )
    seen = IconKind[ICON_NONE]
    for (helper, icons) in groups, icon in icons
        push!(seen, icon)
        reset!(list)
        reset!(reference)
        helper(reference, icon, args...)
        draw_icon!(list, icon, args...)
        @test reference.count == list.count > 0
        @test reference.commands[1:reference.count] == list.commands[1:list.count]
    end
    @test sort!(seen; by=UInt8) == collect(instances(IconKind))
    @test UInt8(ICON_MORE) == 0x40

    atlas = empty_sdf_atlas()
    fb = Framebuffer(48,48)
    bg = rgba(8,14,22)
    for size in (16f0, 17.5f0, 20f0, 24f0), tint in (rgba(97,220,255),rgba(146,172,200,140))
        images = Vector{UInt32}[]
        for icon in last(groups)[2]
            reset!(list)
            draw_icon!(list, icon, 9f0, 9f0, size, tint)
            @test all(i -> list.commands[i].color == tint, 1:list.count)
            clear!(fb, bg)
            execute!(fb, list, atlas)
            push!(images, copy(fb.pixels))
            @test any(!=(bg.argb), fb.pixels)
            @test all(eachindex(fb.pixels)) do idx
                y, x = divrem(idx-1, 48)
                fb.pixels[idx] == bg.argb || (9 <= x < 9+size && 9 <= y < 9+size)
            end
        end
        @test allunique(images)
    end
end
