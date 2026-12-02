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
end
