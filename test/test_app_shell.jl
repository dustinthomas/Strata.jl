@testset "M3-S1: AppConfig, run_app! Shell Harness & HiDPI dpi_scale" begin
    # InputState dpi_scale defaults to 1.0f0 and survives reset_frame_input!
    inp = InputState()
    @test inp.dpi_scale == 1.0f0
    inp.dpi_scale = 2.0f0
    reset_frame_input!(inp)
    @test inp.dpi_scale == 2.0f0

    # parse_app_args CLI decoding
    base = AppConfig(; title = "TestApp", width = 1024, height = 768)
    cfg = parse_app_args(base, [
        "--headless", "--backend=tiled", "--no-vsync", "--idle-wait",
        "--frames=15", "--width=900", "--height=600"
    ])
    @test cfg.title == "TestApp"
    @test cfg.headless
    @test cfg.backend == BACKEND_TILED
    @test !cfg.vsync
    @test cfg.idle_wait
    @test cfg.frames == 15
    @test cfg.width == 900
    @test cfg.height == 600
    @test !cfg.show_help

    cfg_help = parse_app_args(base, ["--help"])
    @test cfg_help.show_help

    cfg_dev = parse_app_args(base, ["--dev", "--dev-port=auto", "--dev-token=0x1234", "--dev-no-auth", "--dev-read-only"])
    @test cfg_dev.dev_enabled && cfg_dev.dev_port == 0 && cfg_dev.dev_token == UInt64(0x1234)
    @test cfg_dev.dev_no_auth && cfg_dev.dev_caps == DEV_CAP_INSPECT

    cfg_full = parse_app_args(base, [
        "--backend=cpu", "--backend=gl", "--frames=0", "--width=10", "--height=10",
        "--dev", "--dev-port=9555", "--dev-port=-5", "--font=/f.ttf", "--mono-font=/m.ttf",
        "--bold-font=/b.ttf", "--ui-scale=0.2", "--ui-scale=4.0", "--ui-scale=1.5", "-h",
        "--frames=bad", "--width=bad", "--height=bad", "--dev-port=bad", "--dev-token=bad", "--ui-scale=bad", "--unknown"
    ])
    @test cfg_full.backend == BACKEND_GL
    @test cfg_full.frames == 1 && cfg_full.width == 64 && cfg_full.height == 64
    @test cfg_full.dev_enabled && cfg_full.dev_port == 0
    @test cfg_full.font_path == "/f.ttf" && cfg_full.mono_font_path == "/m.ttf" && cfg_full.bold_font_path == "/b.ttf"
    @test cfg_full.ui_scale == 1.5f0 && cfg_full.show_help
    @test parse_app_args(base, ["--dev"]).dev_port == 9449
    @test parse_app_args(base, ["--ui-scale=0.2"]).ui_scale == 0.75f0
    @test parse_app_args(base, ["--ui-scale=4.0"]).ui_scale == 2.0f0
    # NB-3: --backend=cpu standalone (not masked by --backend=gl), --dev preserves >= 0 port, bad --dev-token ignored
    cfg_cpu = parse_app_args(AppConfig(; backend = BACKEND_GL), ["--backend=cpu"])
    @test cfg_cpu.backend == BACKEND_CPU
    cfg_keep_port = parse_app_args(AppConfig(; dev_port = 8080), ["--dev"])
    @test cfg_keep_port.dev_enabled && cfg_keep_port.dev_port == 8080
    cfg_keep_zero_port = parse_app_args(AppConfig(; dev_port = 0), ["--dev"])
    @test cfg_keep_zero_port.dev_enabled && cfg_keep_zero_port.dev_port == 0
    @test parse_app_args(base, ["--dev-port=auto", "--dev"]).dev_port == 0
    cfg_bad_tok = parse_app_args(AppConfig(; dev_token = UInt64(0xbeef)), ["--dev-token=bad"])
    @test cfg_bad_tok.dev_token == UInt64(0xbeef)
    cfg_bad_nums = parse_app_args(
        base,
        [
            "--frames=7", "--frames=bad",
            "--width=777", "--width=bad",
            "--height=555", "--height=bad",
            "--dev-port=9123", "--dev-port=bad",
            "--ui-scale=1.25", "--ui-scale=bad",
        ]
    )
    @test cfg_bad_nums.frames == 7
    @test cfg_bad_nums.width == 777
    @test cfg_bad_nums.height == 555
    @test cfg_bad_nums.dev_port == 9123
    @test cfg_bad_nums.ui_scale == 1.25f0

    # Safe PNG capture & Dev Inspector window rendering at 0 B/frame
    cap_fb = Framebuffer(64, 64)
    clear!(cap_fb, rgba(10, 20, 30))
    mktempdir() do td
        cap_p = joinpath(td, "app_cap.png")
        @test dev_capture_frame_png!(cap_fb, cap_p) && isfile(cap_p)
    end

    atlas_i = empty_sdf_atlas()
    app_ui_i = UIContext(atlas_i, InputState())
    insp_ui_i = UIContext(atlas_i, InputState())
    list_i = DrawList(2048)
    dev_enable!(app_ui_i, true)
    dev_render_inspector_window!(list_i, app_ui_i, insp_ui_i, 360.0f0, 480.0f0)
    dev_render_inspector_window!(list_i, app_ui_i, insp_ui_i, 360.0f0, 480.0f0)
    @test (@allocated dev_render_inspector_window!(list_i, app_ui_i, insp_ui_i, 360.0f0, 480.0f0)) == 0

    # Zero-alloc RSS sampler
    sbuf = zeros(UInt8, 64)
    @test app_sample_rss_mib!(sbuf) > 0.0f0
    @test (@allocated app_sample_rss_mib!(sbuf)) == 0

    # End-to-end headless CPU & Tiled run_app! at 0 B/frame steady state
    mutable struct SampleShellState
        counter::Int32
    end
    function sample_shell_step!(st::SampleShellState, input::InputState, dt::Float32, w::Float32, h::Float32)::Nothing
        st.counter += Int32(1)
        return nothing
    end
    function sample_shell_render!(list::DrawList, st::SampleShellState, ui::UIContext,
                                  w::Float32, h::Float32, metrics::AppMetrics)::Nothing
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
        begin_vstack!(ui; padding = Edges(12.0f0))
        ui_label!(ui, "Shell Test")
        ui_app_metrics!(ui, metrics; size_px = 12.0f0)
        ui_metric!(ui, "Steps:", Float32(st.counter); is_int = true)
        end_container!(ui)
        end_frame!(ui, list)
        return nothing
    end

    st_cpu = SampleShellState(Int32(0))
    m_cpu = AppMetrics()
    rc_cpu = run_app!(
        st_cpu, sample_shell_render!;
        config = AppConfig(; title = "ShellCPU", width = 320, height = 240,
                           backend = BACKEND_CPU, headless = true, frames = 5),
        step_fn = sample_shell_step!,
        print_stats = false,
        metrics = m_cpu
    )
    @test rc_cpu == Cint(0)
    @test st_cpu.counter == Int32(7) # 2 warmup + 5 measured frames
    @test m_cpu.frame_count == Int64(5)
    @test m_cpu.alloc_bytes == Int32(0)

    st_tiled = SampleShellState(Int32(0))
    m_tiled = AppMetrics()
    rc_tiled = run_app!(
        st_tiled, sample_shell_render!;
        config = AppConfig(; title = "ShellTiled", width = 320, height = 240,
                           backend = BACKEND_TILED, headless = true, frames = 4),
        step_fn = sample_shell_step!,
        print_stats = false,
        metrics = m_tiled
    )
    @test rc_tiled == Cint(0)
    @test st_tiled.counter == Int32(6)
    @test m_tiled.alloc_bytes == Int32(0)

    # Headless GL run_app! + HiDPI dpi_scale check
    st_gl = SampleShellState(Int32(0))
    m_gl = AppMetrics()
    rc_gl = run_app!(
        st_gl, sample_shell_render!;
        config = AppConfig(; title = "ShellGL", width = 320, height = 240,
                           backend = BACKEND_GL, headless = true, frames = 4),
        step_fn = sample_shell_step!,
        print_stats = false,
        metrics = m_gl
    )
    @test rc_gl == Cint(0)
    @test st_gl.counter == Int32(6)
    @test m_gl.alloc_bytes == Int32(0)
    @test m_gl.dpi_scale >= 1.0f0

    # Help flag returns 0 immediately without launching a window
    @test run_app!(st_cpu, sample_shell_render!; args = ["--help"]) == Cint(0)

    # Static dispatch audit
    assert_zero_dynamic_dispatch(parse_app_args, (AppConfig, Vector{String}))
    assert_zero_dynamic_dispatch(app_sample_rss_mib!, (Vector{UInt8},))
    assert_zero_dynamic_dispatch(ui_app_metrics!, (UIContext, AppMetrics))
    assert_zero_dynamic_dispatch(Strata._gl_sync_drawable_size!, (Ptr{Cvoid}, Int32, Int32))
    assert_zero_dynamic_dispatch(Strata._sdl_query_dpi_scale, (Ptr{Cvoid}, Int32))
    assert_zero_dynamic_dispatch(
        Strata._run_app_headless_cpu!,
        (SampleShellState, typeof(sample_shell_render!), typeof(sample_shell_step!), AppConfig, AppMetrics, Bool)
    )
    assert_zero_dynamic_dispatch(
        Strata._run_app_headless_gl!,
        (SampleShellState, typeof(sample_shell_render!), typeof(sample_shell_step!), AppConfig, AppMetrics, Bool)
    )

    @testset "Scene 4 tabs (telemetry, vlist, typography, heatmap), modal & theme" begin
        st = Strata.DemoState(640, 360; scene = 4)
        atlas_s4 = empty_sdf_atlas()
        ui_s4 = UIContext(atlas_s4, InputState())
        list_s4 = DrawList(8192)

        # Tab 2: _render_scene4_telemetry! with check_grid toggled false -> true (reset! before every render)
        reset!(list_s4)
        st.active_tab = Int32(2)
        st.check_grid = false
        Strata._render_scene_layout!(list_s4, st, ui_s4, 640.0f0, 360.0f0)
        n_no_grid = Int(list_s4.count)
        cols_no_grid = Set(UInt32[c.color.argb for c in list_s4.commands[1:n_no_grid]])
        @test !(rgba(56, 189, 248, 190).argb in cols_no_grid)
        @test isempty([i for i in 1:ui_s4.layout.count if ui_s4.layout.nodes[i].kind == Strata.NODE_RECT && ui_s4.layout.nodes[i].fixed_h == 14.0f0 && ui_s4.layout.nodes[i].radius == 6.0f0])

        reset!(list_s4)
        st.check_grid = true
        Strata._render_scene_layout!(list_s4, st, ui_s4, 640.0f0, 360.0f0)
        n_with_grid = Int(list_s4.count)
        @test n_with_grid > n_no_grid
        grid_expected = ColorRGBA[
            rgba(56, 189, 248, 190),
            rgba(167, 139, 250, 190),
            rgba(52, 211, 153, 190),
            rgba(251, 146, 60, 190),
        ]
        grid_idxs = [i for i in 1:ui_s4.layout.count if ui_s4.layout.nodes[i].kind == Strata.NODE_RECT && ui_s4.layout.nodes[i].fixed_h == 14.0f0 && ui_s4.layout.nodes[i].radius == 6.0f0]
        @test length(grid_idxs) == 4
        @test [ui_s4.layout.nodes[i].color_bg for i in grid_idxs] == grid_expected
        @test issorted([ui_s4.layout.nodes[i].rect.x for i in grid_idxs]; lt = <)
        grid_cmds = [c for c in list_s4.commands[1:n_with_grid] if c.kind == Strata.CMD_FILL_ROUNDED_RECT && c.aux == 6.0f0 && abs(c.p3 - 14.0f0) < 0.01f0]
        @test length(grid_cmds) == 4
        @test [c.color for c in sort(grid_cmds; by = c -> c.p0)] == grid_expected

        # Tab 3: virtual list
        reset!(list_s4)
        st.active_tab = Int32(3)
        Strata._render_scene_layout!(list_s4, st, ui_s4, 640.0f0, 360.0f0)
        @test list_s4.count > Int32(0)
        @test any(ui_s4.layout.nodes[i].id == widget_id("vlist_full") for i in 1:ui_s4.layout.count)

        # Tab 4: _render_scene4_typography! exact 4 swatch colors in positional order
        reset!(list_s4)
        st.active_tab = Int32(4)
        Strata._render_scene_layout!(list_s4, st, ui_s4, 640.0f0, 360.0f0)
        typo_expected = ColorRGBA[
            rgba(56, 189, 248, 200),
            rgba(167, 139, 250, 200),
            rgba(52, 211, 153, 200),
            rgba(251, 146, 60, 200),
        ]
        typo_borders = ColorRGBA[
            rgba(186, 230, 253, 220),
            rgba(221, 214, 254, 220),
            rgba(167, 243, 208, 220),
            rgba(254, 215, 170, 220),
        ]
        typo_idxs = [i for i in 1:ui_s4.layout.count if ui_s4.layout.nodes[i].kind == Strata.NODE_RECT && ui_s4.layout.nodes[i].fixed_h == 42.0f0 && ui_s4.layout.nodes[i].radius == 8.0f0]
        @test length(typo_idxs) == 4
        @test [ui_s4.layout.nodes[i].color_bg for i in typo_idxs] == typo_expected
        @test [ui_s4.layout.nodes[i].color_border for i in typo_idxs] == typo_borders
        @test issorted([ui_s4.layout.nodes[i].rect.x for i in typo_idxs]; lt = <)
        @test ui_s4.layout.nodes[typo_idxs[2]].rect.w > ui_s4.layout.nodes[typo_idxs[1]].rect.w
        typo_cmds = [c for c in list_s4.commands[1:Int(list_s4.count)] if c.kind == Strata.CMD_FILL_ROUNDED_RECT && c.aux == 8.0f0 && abs(c.p3 - 42.0f0) < 0.01f0]
        @test length(typo_cmds) == 4
        @test [c.color for c in sort(typo_cmds; by = c -> c.p0)] == typo_expected

        # Tab 5: heatmap + light_mode + show_modal branches
        reset!(list_s4)
        st.active_tab = Int32(5)
        st.light_mode = true
        st.show_modal = false
        Strata._render_scene_layout!(list_s4, st, ui_s4, 640.0f0, 360.0f0)
        @test ui_s4.theme.bg == light_theme().bg
        @test any(ui_s4.layout.nodes[i].id == widget_id("scene4_hm") for i in 1:ui_s4.layout.count)
        n_no_modal = Int(list_s4.count)

        reset!(list_s4)
        st.show_modal = true
        Strata._render_scene_layout!(list_s4, st, ui_s4, 640.0f0, 360.0f0)
        @test Int(list_s4.count) > n_no_modal
        @test any(ui_s4.layout.nodes[i].id == widget_id("btn_modal_close") for i in 1:ui_s4.layout.count)
    end
end
