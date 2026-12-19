using Test
using Strata

@testset "M11-S3: Theme Presets, scale_theme, Ctrl+- Zoom, INI Themes & Custom Fonts" begin
    d = dark_theme()
    l = light_theme()
    c = compact_theme()
    hc = high_contrast_theme()

    @test c.font_sm < d.font_sm
    @test c.panel_header_h < d.panel_header_h
    @test c.radius_sm < d.radius_sm

    @test hc.bg == rgba(0, 0, 0)
    @test hc.border == rgba(255, 255, 255, 255)
    @test hc.border_width >= 2.0f0
    @test hc.text == rgba(255, 255, 255)

    # with_theme immutability and zero allocations
    custom = with_theme(d; accent = rgba(255, 0, 128), font_sm = 18.0f0)
    @test custom.accent == rgba(255, 0, 128)
    @test custom.font_sm == 18.0f0
    @test custom.bg == d.bg
    @test (@allocated with_theme(d; accent = rgba(10, 20, 30), font_md = 21.0f0)) == 0

    # scale_theme clamping and zero allocations
    s_up = scale_theme(d, 1.5f0)
    @test isapprox(s_up.font_sm, d.font_sm * 1.5f0; atol = 1e-4)
    @test isapprox(s_up.panel_header_h, d.panel_header_h * 1.5f0; atol = 1e-4)
    @test s_up.bg == d.bg
    @test scale_theme(d, 5.0f0).font_sm == d.font_sm * 2.0f0
    @test scale_theme(d, 0.1f0).font_sm == d.font_sm * 0.75f0
    @test (@allocated scale_theme(d, 1.25f0)) == 0

    # INI theme round-trip
    mktempdir() do td
        tmp = joinpath(td, "strata_test_theme.ini")
        @test save_theme_ini(tmp, custom) == true
        loaded = load_theme_ini(tmp; base = l)
        @test loaded.accent == custom.accent
        @test loaded.bg == custom.bg
        @test loaded.font_sm == custom.font_sm
        @test loaded.panel_header_h == custom.panel_header_h
        @test loaded.border_width == custom.border_width

        # Fallback when missing file
        @test load_theme_ini(joinpath(td, "nonexistent_theme_xyz.ini"); base = l) == l
    end

    # AppConfig custom font paths & ui_scale + CLI parsing
    cfg0 = AppConfig(; font_path = "/tmp/a.ttf", mono_font_path = "/tmp/m.ttf", bold_font_path = "/tmp/b.ttf", ui_scale = 1.25f0)
    @test cfg0.font_path == "/tmp/a.ttf"
    @test cfg0.mono_font_path == "/tmp/m.ttf"
    @test cfg0.bold_font_path == "/tmp/b.ttf"
    @test cfg0.ui_scale == 1.25f0

    cfg1 = parse_app_args(AppConfig(), ["--font=/x/reg.ttf", "--mono-font=/x/mono.ttf", "--bold-font=/x/bold.ttf", "--ui-scale=1.4"])
    @test cfg1.font_path == "/x/reg.ttf"
    @test cfg1.mono_font_path == "/x/mono.ttf"
    @test cfg1.bold_font_path == "/x/bold.ttf"
    @test isapprox(cfg1.ui_scale, 1.4f0; atol = 1e-4)

    # Ctrl+ / Ctrl- / Ctrl+0 zoom helper
    atlas = empty_sdf_atlas()
    inp = InputState()
    ui = UIContext(atlas, inp)
    base_th = ui.theme
    inp.key_mod = MOD_CTRL
    inp.last_key = KEY_PLUS
    @test Strata._apply_ui_zoom!(ui, base_th, inp) == true
    @test isapprox(ui.ui_scale, 1.1f0; atol = 1e-4)
    @test isapprox(ui.theme.font_sm, base_th.font_sm * 1.1f0; atol = 1e-3)

    inp.last_key = KEY_MINUS
    @test Strata._apply_ui_zoom!(ui, base_th, inp) == true
    @test isapprox(ui.ui_scale, 1.0f0; atol = 1e-4)

    inp.last_key = KEY_PLUS
    Strata._apply_ui_zoom!(ui, base_th, inp)
    inp.last_key = KEY_0
    @test Strata._apply_ui_zoom!(ui, base_th, inp) == true
    @test ui.ui_scale == 1.0f0
    @test ui.theme.font_sm == base_th.font_sm

    @testset "P1-A: ControlVariant, ControlSize, starship_theme, theme_from_seed, ThemeTokens, push_theme!, with_style!" begin
        @test isbitstype(ControlVariant) && sizeof(ControlVariant) == 1
        @test isbitstype(ControlSize) && sizeof(ControlSize) == 1
        @test isbitstype(ThemeTokens)
        @test UInt8(VARIANT_PRIMARY) == 0x00
        @test UInt8(VARIANT_GLASS) == 0x06
        @test UInt8(SIZE_XS) == 0x00
        @test UInt8(SIZE_LG) == 0x03

        st = starship_theme()
        @test st isa Theme
        @test st.bg == rgba(6, 13, 26)
        @test (@allocated starship_theme()) == 0
        lum(c) = Strata._srgb_relative_luminance(c)
        @test Strata._wcag_contrast_ratio(lum(st.text), lum(st.bg)) >= 4.5f0
        @test Strata._wcag_contrast_ratio(lum(st.text), lum(st.surface)) >= 4.5f0

        seed_dark = theme_from_seed(rgba(236, 72, 153); dark = true)
        seed_light = theme_from_seed(rgba(37, 99, 235); dark = false)
        seed_cmp_dark = theme_from_seed(rgba(16, 185, 129); dark = true, compact = true)
        seed_cmp_light = theme_from_seed(rgba(37, 99, 235); dark = false, compact = true)
        @test seed_dark.accent == rgba(236, 72, 153)
        @test seed_light.bg == light_theme().bg
        @test seed_cmp_dark.bg == dark_theme().bg
        @test seed_cmp_dark.panel_header_h == compact_theme().panel_header_h
        @test seed_cmp_light.bg == light_theme().bg
        @test seed_cmp_light.panel_header_h == compact_theme().panel_header_h
        @test seed_cmp_light.text == light_theme().text
        # Light hover darkens vs dark hover lightens
        @test Strata.color_r(seed_cmp_light.accent_hover) <= Strata.color_r(seed_cmp_light.accent)
        @test Strata.color_b(seed_cmp_dark.accent_hover) >= Strata.color_b(seed_cmp_dark.accent)
        for sth in (seed_dark, seed_light, seed_cmp_dark, seed_cmp_light)
            @test wcag_contrast_ratio(sth.text, sth.bg) >= 4.5f0
            @test wcag_contrast_ratio(sth.text, sth.surface) >= 4.5f0
            stk = theme_tokens(sth)
            @test wcag_contrast_ratio(stk.on_accent, sth.accent) >= 4.5f0
        end
        @test (@allocated theme_from_seed(rgba(236, 72, 153))) == 0
        @test (@allocated wcag_contrast_ratio(st.text, st.surface)) == 0

        @test isbitstype(ElevationLevel) && sizeof(ElevationLevel) == 1
        @test UInt8(ELEV_NONE) == 0x00
        @test UInt8(ELEV_SM) == 0x01
        @test UInt8(ELEV_MD) == 0x02
        @test UInt8(ELEV_LG) == 0x03

        tk = theme_tokens(st)
        @test tk isa ThemeTokens
        @test tk.space_xs == 4.0f0
        @test tk.space_sm == 6.0f0
        @test tk.space_md == 8.0f0
        @test tk.space_lg == 14.0f0
        @test tk.surface_elevated == st.surface
        @test tk.surface_overlay == with_alpha(st.surface, 0xff)
        @test tk.accent_subtle == with_alpha(st.accent, 0x2c)
        @test tk.on_accent == Strata._contrast_on(st.accent, st.text)
        @test tk.on_danger == Strata._contrast_on(st.danger, st.text)
        @test tk.shadow_blur_sm == 4.0f0
        @test tk.shadow_blur_md == 8.0f0
        @test tk.shadow_blur_lg == 14.0f0
        @test tk.anim_speed == 10.0f0
        @test tk.focus_ring_width == 2.4f0
        for th_i in (dark_theme(), light_theme(), compact_theme(), high_contrast_theme(), starship_theme())
            @test theme_tokens(th_i).focus_ring_width == 2.4f0
        end
        # high-contrast has a thicker border but must keep the Phase 1 focus ring width
        @test high_contrast_theme().border_width > dark_theme().border_width
        @test theme_tokens(high_contrast_theme()).focus_ring_width == 2.4f0
        @test (@allocated theme_tokens(st)) == 0

        tk2 = with_tokens(tk; space_md = 12.0f0, anim_speed = 15.0f0, button_text_align = TEXT_END)
        @test tk2.space_md == 12.0f0
        @test tk2.anim_speed == 15.0f0
        @test tk2.button_text_align == TEXT_END
        @test tk2.space_sm == tk.space_sm
        @test (@allocated with_tokens(tk; space_md = 12.0f0)) == 0

        @test elevation_shadow(tk, ELEV_NONE) == (ColorRGBA(0x00000000), 0.0f0, 0.0f0)
        @test elevation_shadow(tk, ELEV_SM) == (tk.shadow_color, tk.shadow_blur_sm, tk.shadow_blur_sm * 0.25f0)
        @test elevation_shadow(tk, ELEV_MD) == (tk.shadow_color, tk.shadow_blur_md, tk.shadow_blur_md * 0.25f0)
        @test elevation_shadow(tk, ELEV_LG) == (tk.shadow_color, tk.shadow_blur_lg, tk.shadow_blur_lg * 0.25f0)
        @test (@allocated elevation_shadow(tk, ELEV_MD)) == 0
        @test (@inferred elevation_shadow(tk, ELEV_MD)) isa Tuple{ColorRGBA, Float32, Float32}

        ui2 = UIContext(atlas, InputState())
        set_theme!(ui2, st)
        @test ui2.theme == st
        @test ui2.tokens == theme_tokens(st)
        custom_tk = with_tokens(tk; space_xs = 2.0f0, space_sm = 4.0f0, space_md = 6.0f0, space_lg = 10.0f0, radius_lg = 16.0f0, focus_ring_width = 3.0f0)
        set_tokens!(ui2, custom_tk)
        @test ui2.tokens == custom_tk
        @test (@allocated set_tokens!(ui2, custom_tk)) == 0

        # push_theme! / pop_style! nesting keeps theme & tokens consistent
        push_theme!(ui2, l)
        @test ui2.theme == l
        @test ui2.tokens == theme_tokens(l)
        @test Int(ui2.style_depth) == 1
        pop_style!(ui2)
        @test ui2.theme == st
        @test ui2.tokens == custom_tk
        @test Int(ui2.style_depth) == 0

        # Warmup push_theme! / pop_style! then check 0 B
        function _test_push_pop!(u::UIContext, th::Theme)
            push_theme!(u, th)
            pop_style!(u)
            return nothing
        end
        _test_push_pop!(ui2, l)
        @test (@allocated _test_push_pop!(ui2, l)) == 0

        # with_style! zero-alloc (no capture, captured mutable local, nested, early return)
        function _ws_nocap!(u::UIContext)
            return with_style!(u; accent = rgba(255, 100, 0), radius_sm = 10.0f0) do
                u.theme.accent
            end
        end
        @test _ws_nocap!(ui2) == rgba(255, 100, 0)
        @test ui2.theme == st
        @test Int(ui2.style_depth) == 0
        @test (@allocated _ws_nocap!(ui2)) == 0

        function _ws_kw_nested!(u::UIContext)
            return with_style!(u; accent = rgba(10, 200, 100)) do
                with_style!(u; radius_sm = 4.0f0) do
                    u.theme.accent == rgba(10, 200, 100) && u.theme.radius_sm == 4.0f0
                end
            end
        end
        @test _ws_kw_nested!(ui2) == true
        @test ui2.theme == st
        @test Int(ui2.style_depth) == 0
        @test (@allocated _ws_kw_nested!(ui2)) == 0

        function _ws_nt_nested!(u::UIContext)
            return with_style!(u, (accent = rgba(10, 200, 100),)) do
                with_style!(u, (radius_sm = 4.0f0,)) do
                    u.theme.accent == rgba(10, 200, 100) && u.theme.radius_sm == 4.0f0
                end
            end
        end
        @test _ws_nt_nested!(ui2) == true
        @test ui2.theme == st
        @test Int(ui2.style_depth) == 0
        @test (@allocated _ws_nt_nested!(ui2)) == 0

        # Mutated captured local boxes identically to a hand-written try/finally closure (Core.Box = 16 B)
        @noinline function _hand_try(f::F) where {F}
            try
                return f()
            finally
            end
        end
        function _mutcap_hand()
            hits = 0
            _hand_try() do
                hits += 1
                nothing
            end
            return hits
        end
        function _mutcap_ws(u::UIContext)
            hits = 0
            with_style!(u; accent = rgba(10, 200, 100)) do
                hits += 1
                nothing
            end
            return hits
        end
        _mutcap_hand(); _mutcap_ws(ui2)
        @test (@allocated _mutcap_ws(ui2)) == (@allocated _mutcap_hand())

        function _ws_macro_mutcap!(u::UIContext)
            hits = 0
            @with_style u accent = rgba(10, 200, 100) begin
                @with_style u radius_sm = 4.0f0 begin
                    hits += 1
                    u.theme.accent == rgba(10, 200, 100) && u.theme.radius_sm == 4.0f0 || return -1
                end
            end
            return hits
        end
        @test _ws_macro_mutcap!(ui2) == 1
        @test ui2.theme == st
        @test Int(ui2.style_depth) == 0
        @test (@allocated _ws_macro_mutcap!(ui2)) == 0

        # Exception-path restoration for both with_style! (kwargs) and @with_style
        @test_throws ErrorException with_style!(ui2; accent = rgba(255, 0, 0)) do
            error("boom_kw")
        end
        @test ui2.theme == st
        @test ui2.tokens == custom_tk
        @test Int(ui2.style_depth) == 0

        @test_throws ErrorException @with_style ui2 accent = rgba(255, 0, 0) begin
            error("boom_macro")
        end
        @test ui2.theme == st
        @test ui2.tokens == custom_tk
        @test Int(ui2.style_depth) == 0

        function _ws_early!(u::UIContext)
            with_style!(u; accent = rgba(1, 2, 3)) do
                return 42
            end
        end
        @test _ws_early!(ui2) == 42
        @test ui2.theme == st
        @test Int(ui2.style_depth) == 0
        @test (@allocated _ws_early!(ui2)) == 0
    end

    @testset "P2-A: Token Consumption, Style Refresh, and 3-arg push_theme! (0 B)" begin
        u = UIContext(atlas, InputState())
        l = DrawList(2048)
        set_theme!(u, dark_theme())
        tk0 = u.tokens

        # 1. push_style! refreshes theme-derived tokens while preserving custom spacing/align
        set_tokens!(u, with_tokens(tk0; space_md = 20.0f0, button_text_align = TEXT_END))
        with_style!(u; radius_md = 20.0f0, accent = rgba(255, 128, 0)) do
            @test u.tokens.radius_lg == 25.0f0
            @test u.tokens.accent_subtle == with_alpha(rgba(255, 128, 0), 0x2c)
            @test u.tokens.space_md == 20.0f0
            @test u.tokens.button_text_align == TEXT_END
        end
        @test u.tokens.radius_lg == tk0.radius_lg
        @test u.tokens.space_md == 20.0f0

        # 2. 3-arg push_theme!(u, th, tk)
        custom_tk = with_tokens(theme_tokens(light_theme()); space_md = 16.0f0)
        push_theme!(u, light_theme(), custom_tk)
        @test u.theme == light_theme()
        @test u.tokens == custom_tk
        pop_style!(u)
        @test u.theme == dark_theme()

        # 3. Widget token wiring: spacing, focus_ring_width, button_text_align, form_label_align, semantic colors
        set_theme!(u, dark_theme())
        function _render_tok!(ui_ctx::UIContext, dl::DrawList)
            reset!(dl)
            begin_frame!(ui_ctx, Rect(0.0f0, 0.0f0, 400.0f0, 300.0f0), 0.016f0)
            begin_vstack!(ui_ctx)
            ui_button!(ui_ctx, widget_id("tk_btn"), "Go"; min_w = 180.0f0)
            begin_form!(ui_ctx; label_width = 120.0f0)
            begin_form_row!(ui_ctx, "Name:")
            ui_label!(ui_ctx, "Alice")
            end_form_row!(ui_ctx)
            end_form!(ui_ctx)
            end_container!(ui_ctx)
            end_frame!(ui_ctx, dl)
            return Int(dl.count)
        end

        request_focus!(u, widget_id("tk_btn"))
        _render_tok!(u, l)
        # Default focus ring width = 2.4f0
        btn_stroke_idx = findfirst(i -> l.commands[i].kind == Strata.CMD_STROKE_ROUNDED_RECT && l.commands[i].aux > 0.0f0, 1:Int(l.count))
        @test btn_stroke_idx !== nothing
        @test l.commands[btn_stroke_idx].aux == 2.4f0
        # High-contrast (thicker border) must draw the same 2.4f0 focus ring as every other built-in theme
        set_theme!(u, high_contrast_theme())
        _render_tok!(u, l)
        hc_stroke_idx = findfirst(i -> l.commands[i].kind == Strata.CMD_STROKE_ROUNDED_RECT && l.commands[i].aux > 0.0f0, 1:Int(l.count))
        @test hc_stroke_idx !== nothing
        @test l.commands[hc_stroke_idx].aux == 2.4f0
        set_theme!(u, dark_theme())
        _render_tok!(u, l)
        glyphs_def = [l.commands[i].p0 for i in 1:Int(l.count) if l.commands[i].kind == Strata.CMD_GLYPH]
        btn_glyph_x_center = glyphs_def[1]
        # "Go" has 2 glyphs -> form label "Name:" starts at glyph index 3
        form_glyph_x_start = glyphs_def[3]

        # Override focus_ring_width, button_text_align, form_label_align, space_md
        set_tokens!(u, with_tokens(theme_tokens(dark_theme());
            focus_ring_width = 4.0f0, button_text_align = TEXT_START, form_label_align = TEXT_END, space_md = 18.0f0
        ))
        _render_tok!(u, l)
        btn_stroke_idx2 = findfirst(i -> l.commands[i].kind == Strata.CMD_STROKE_ROUNDED_RECT && l.commands[i].aux > 0.0f0, 1:Int(l.count))
        @test l.commands[btn_stroke_idx2].aux == 4.0f0
        glyphs_ovr = [l.commands[i].p0 for i in 1:Int(l.count) if l.commands[i].kind == Strata.CMD_GLYPH]
        @test glyphs_ovr[1] < btn_glyph_x_center
        @test glyphs_ovr[3] > form_glyph_x_start
        @test (@allocated _render_tok!(u, l)) == 0
    end
end

@testset "Logical UI density" begin
    ui = UIContext(empty_sdf_atlas(), InputState())
    other = UIContext(empty_sdf_atlas(), InputState())
    @test isbitstype(DensityMetrics)
    @test ui.tokens.density == DENSITY_STANDARD
    @test ThemeTokens(ntuple(i -> getfield(ui.tokens, i), 22)...) === ui.tokens
    @test density_metrics(ui) === DensityMetrics(19f0, 36f0, 28f0, 16f0, 8f0)
    for (d, font, button, row, icon, gap) in (
        (DENSITY_COMPACT, 16, 28, 22, 14, 4),
        (DENSITY_STANDARD, 19, 36, 28, 16, 8),
        (DENSITY_COMFORTABLE, 21, 40, 36, 20, 12),
        (DENSITY_TOUCH, 22, 48, 48, 24, 16))
        begin_frame!(ui, Rect(0f0, 0f0, 320f0, 240f0), 0.016f0)
        set_density!(ui, d)
        @test ui_needs_redraw(ui)
        m = density_metrics(ui)
        @test m.body_font ≈ font
        @test (m.button_h, m.row_h, m.icon_size, m.spacing) == (button, row, icon, gap)
        @test (@allocated density_metrics(ui)) == 0
        @test other.tokens.density == DENSITY_STANDARD
        end_frame!(ui, DrawList(64))
    end
    begin_frame!(ui, Rect(0f0, 0f0, 320f0, 240f0), 0.016f0)
    set_density!(ui, DENSITY_TOUCH)
    @test !ui_needs_redraw(ui)
    push_theme!(ui, light_theme())
    @test ui.tokens.density == DENSITY_TOUCH
    pop_style!(ui)
    set_theme!(ui, scale_theme(default_theme(), 1.5f0))
    @test density_metrics(ui).body_font ≈ 33f0
    set_tokens!(ui, with_tokens(ui.tokens; space_md = 9f0))
    @test density_metrics(ui).spacing == 18f0
    @test (@allocated set_density!(ui, DENSITY_STANDARD)) == 0
    @test ui.tokens.space_md == 9f0
    end_frame!(ui, DrawList(64))
end

function _density_frame!(ui, list, tb, options)
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, 600f0, 720f0), 0.016f0)
    begin_vstack!(ui)
    ui_button!(ui, widget_id("button"), "Submit")
    ui_checkbox!(ui, widget_id("check"), "Remember", false)
    ui_text_input!(ui, widget_id("text"), tb)
    ui_button!(ui, widget_id("custom"), "Back"; height = 31f0)
    ui_icon_button!(ui, widget_id("icon"), ICON_NONE)
    sel = ui_dropdown!(ui, widget_id("list"), Int32(1), options)
    end_container!(ui)
    end_frame!(ui, list)
    return sel
end

@testset "Control dimensions and popup selection follow density" begin
    ui = UIContext(empty_sdf_atlas(), InputState())
    list = DrawList(2048)
    tb = TextBuffer("a")
    options = ["a", "b", "c"]
    for d in (DENSITY_COMPACT, DENSITY_STANDARD, DENSITY_COMFORTABLE, DENSITY_TOUCH)
        set_density!(ui, d)
        m = density_metrics(ui)
        _density_frame!(ui, list, tb, options)
        @test (@allocated _density_frame!(ui, list, tb, options)) == 0
        b = widget_rect(ui, widget_id("button"))
        c = widget_rect(ui, widget_id("check"))
        @test b.h == m.button_h
        @test c.h == m.row_h
        @test c.y == b.y + b.h + m.spacing
        @test widget_rect(ui, widget_id("text")).h == (d == DENSITY_STANDARD ? 38f0 : m.button_h)
        @test widget_rect(ui, widget_id("icon")).h == (d == DENSITY_STANDARD ? 30f0 : m.button_h)
        @test widget_rect(ui, widget_id("custom")).h == 31f0
        r = widget_rect(ui, widget_id("list"))
        @test r.h == m.button_h
        ui.input.mouse_x = r.x + 5f0
        ui.input.mouse_y = r.y + 5f0
        ui.input.mouse_clicked = true
        _density_frame!(ui, list, tb, options)
        item_h = d == DENSITY_STANDARD ? 30f0 : m.row_h
        ui.input.mouse_y = r.y + r.h + 8f0 + 1.5f0 * item_h
        ui.input.mouse_clicked = true
        @test _density_frame!(ui, list, tb, options) == 2
        ui.input.mouse_clicked = false
    end
end

@testset "Density survives theme files and keyboard zoom" begin
    mktempdir() do dir
        path = joinpath(dir, "density.ini")
        ui = UIContext(empty_sdf_atlas(), InputState())
        base = ui.theme
        ui.input.key_mod = MOD_CTRL
        for d in (DENSITY_STANDARD, DENSITY_COMPACT, DENSITY_COMFORTABLE, DENSITY_TOUCH)
            set_density!(ui, d)
            @test save_theme_ini(path, base, ui.tokens)
            _, tk = load_theme_ini_tokens(path)
            @test tk.density == d
            initial = density_metrics(ui)
            for key in (KEY_PLUS, KEY_MINUS, KEY_0)
                ui.input.last_key = key
                @test Strata._apply_ui_zoom!(ui, base, ui.input)
                @test ui.tokens.density == d
                @test density_metrics(ui).body_font ≈ initial.body_font * ui.ui_scale
                @test density_metrics(ui).button_h == initial.button_h
            end
            @test density_metrics(ui) === initial
        end
        for contents in ("[theme.tokens]\ndensity=unknown\n", "[theme]\n")
            write(path, contents)
            @test last(load_theme_ini_tokens(path)).density == DENSITY_STANDARD
        end
    end
end
