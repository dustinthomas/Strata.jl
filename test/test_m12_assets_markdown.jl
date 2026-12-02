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
