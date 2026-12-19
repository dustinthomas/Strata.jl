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

    # macOS mach_task_basic_info layout (48 B / 12 words, resident_size @ 8) is
    # platform-independent; verify it against an equivalent tuple layout and decode.
    TBI = Tuple{UInt64, UInt64, UInt64, Tuple{Int32, Int32}, Tuple{Int32, Int32}, Int32, Int32}
    @test sizeof(TBI) == 48
    @test sizeof(TBI) == 4 * Int(Strata._MACH_TASK_BASIC_INFO_COUNT)
    @test fieldoffset(TBI, 2) == Strata._MACH_TBI_RESIDENT_OFFSET == 8
    @test length(Strata._MACH_TBI_BUF) * 4 >= sizeof(TBI)
    @test Strata._MACH_TASK_BASIC_INFO == 20
    mbuf = zeros(UInt32, 16)
    GC.@preserve mbuf unsafe_store!(Ptr{UInt64}(pointer(mbuf)) + 8, UInt64(64) * UInt64(1048576))
    @test Strata._app_mach_rss_mib(mbuf) == 64.0f0
    @test (@allocated Strata._app_mach_rss_mib(mbuf)) == 0
    # RSS >= 4 GiB must not be truncated to the low 32-bit word
    GC.@preserve mbuf unsafe_store!(Ptr{UInt64}(pointer(mbuf)) + 8, UInt64(5) << 30)
    @test Strata._app_mach_rss_mib(mbuf) == 5120.0f0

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

function _synth_win_event(win_id::UInt32, wev::UInt8)::Vector{UInt8}
    eb = zeros(UInt8, 64)
    GC.@preserve eb begin
        p = pointer(eb)
        unsafe_store!(Ptr{UInt32}(p), Strata.SDL_WINDOWEVENT)
        unsafe_store!(Ptr{UInt32}(p + 8), win_id)
        unsafe_store!(Ptr{UInt8}(p + 12), wev)
    end
    return eb
end

mutable struct _Loop22State
    step_count::Int
    render_count::Int
    live_plot::Bool
end

function _loop22_step!(st::_Loop22State, input::InputState, dt::Float32, w::Float32, h::Float32)::Nothing
    st.step_count += 1
    return nothing
end

function _loop22_render!(list::DrawList, st::_Loop22State, ui::UIContext,
                         w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    st.render_count += 1
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    st.live_plot && Strata.ui_request_frame!(ui)
    ui_label!(ui, "Issue 22")
    end_frame!(ui, list)
    return nothing
end

@testset "Issue #22: Frame Requests, Window Visibility & _frame_wait_ms" begin
    @testset "1. _frame_wait_ms table & focus-independence" begin
        # Structural guarantee: focus is NOT an input/kwarg to _frame_wait_ms
        m = first(methods(Strata._frame_wait_ms))
        kw_names = Base.kwarg_decl(m)
        @test !(:window_focused in kw_names)
        @test !(:focused in kw_names)

        for idle_wait in (false, true),
            vsync in (false, true),
            hidden in (false, true),
            req_now in (false, true),
            req_after_ms in Int32.((-1, 0, 5, 16, 50, 100, 200)),
            dev_cap_ms in Int32.((-1, 16, 8))

            got = Strata._frame_wait_ms(;
                idle_wait = idle_wait,
                vsync = vsync,
                hidden = hidden,
                req_now = req_now,
                req_after_ms = req_after_ms,
                dev_cap_ms = dev_cap_ms,
            )
            base_expected = if hidden
                Int32(100)
            elseif !idle_wait
                Int32(0)
            elseif req_now || req_after_ms == Int32(0)
                vsync ? Int32(0) : Int32(16)
            elseif req_after_ms > Int32(0)
                b = min(Int32(100), req_after_ms)
                vsync ? b : max(b, Int32(16))
            else
                Int32(100)
            end
            expected = dev_cap_ms >= Int32(0) ? min(base_expected, dev_cap_ms) : base_expected
            @test got == expected
        end
        # Explicit key cases: vsync+request -> 0, idle+request -> 0, hidden+dev_cap -> cap
        @test Strata._frame_wait_ms(; idle_wait = true, vsync = true, hidden = false, req_now = true) == Int32(0)
        @test Strata._frame_wait_ms(; idle_wait = true, vsync = false, hidden = false, req_now = true) == Int32(16)
        @test Strata._frame_wait_ms(; idle_wait = true, vsync = true, hidden = true, req_now = true, dev_cap_ms = Int32(-1)) == Int32(100)
        @test Strata._frame_wait_ms(; idle_wait = true, vsync = true, hidden = true, req_now = true, dev_cap_ms = Int32(16)) == Int32(16)
        @test Strata._frame_wait_ms(; idle_wait = true, vsync = true, hidden = true, req_now = true, dev_cap_ms = Int32(8)) == Int32(8)
    end

    @testset "0. Exported struct fields unchanged from origin/master" begin
        @test !(:window_hidden in fieldnames(InputState))
        @test !(:window_minimized in fieldnames(InputState))
        @test !(:frame_req_now in fieldnames(UIContext))
        @test !(:frame_req_after_ms in fieldnames(UIContext))
        @test !(:skipped_frames in fieldnames(AppMetrics))
    end

    @testset "2. UIContext frame request helpers & begin_frame! reset" begin
        ui = UIContext(empty_sdf_atlas(), InputState())
        @test !ui_needs_redraw(ui)
        @test Strata._ui_frame_req_after_ms(ui) == Int32(-1)

        Strata.ui_request_frame!(ui)
        @test Strata._ui_frame_req_now(ui)
        @test ui_needs_redraw(ui)

        begin_frame!(ui, Rect(0f0, 0f0, 320f0, 240f0), 0.016f0)
        @test !Strata._ui_frame_req_now(ui)
        @test Strata._ui_frame_req_after_ms(ui) == Int32(-1)
        @test !ui_needs_redraw(ui)

        # Min-reduction and clamping on ui_request_frame_after!
        Strata.ui_request_frame_after!(ui, 50)
        @test Strata._ui_frame_req_after_ms(ui) == Int32(50)
        @test !ui_needs_redraw(ui)
        Strata.ui_request_frame_after!(ui, 12)
        @test Strata._ui_frame_req_after_ms(ui) == Int32(12) # min-reduced, not max
        Strata.ui_request_frame_after!(ui, 80)
        @test Strata._ui_frame_req_after_ms(ui) == Int32(12)
        Strata.ui_request_frame_after!(ui, 0)
        @test Strata._ui_frame_req_after_ms(ui) == Int32(0)
        @test ui_needs_redraw(ui)

        begin_frame!(ui, Rect(0f0, 0f0, 320f0, 240f0), 0.016f0)
        Strata.ui_request_frame_after!(ui, -5)
        @test Strata._ui_frame_req_after_ms(ui) == Int32(0)
        @test ui_needs_redraw(ui)

        begin_frame!(ui, Rect(0f0, 0f0, 320f0, 240f0), 0.016f0)
        Strata.ui_request_frame_after!(ui, Int64(typemax(Int32)) + 100)
        @test Strata._ui_frame_req_after_ms(ui) == typemax(Int32)
    end

    @testset "3. Synthetic SDL window visibility decode, persistence & two-window routing" begin
        inp = InputState()
        @test !Strata._input_window_hidden(inp)
        @test !Strata._input_window_minimized(inp)
        @test !Strata._input_window_obscured(inp)

        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_MINIMIZED), inp)
        @test Strata._input_window_minimized(inp)
        @test Strata._input_window_obscured(inp)

        # reset_frame_input! must NOT clear visibility flags (M10)
        reset_frame_input!(inp)
        @test Strata._input_window_minimized(inp)
        @test Strata._input_window_obscured(inp)

        # FOCUS_LOST only clears window_focused, never throttles visibility (M4)
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_RESTORED), inp)
        @test !Strata._input_window_minimized(inp)
        @test !Strata._input_window_obscured(inp)
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_FOCUS_LOST), inp)
        @test !inp.window_focused
        @test !Strata._input_window_hidden(inp) && !Strata._input_window_minimized(inp)
        @test !Strata._input_window_obscured(inp)

        # HIDDEN / SHOWN
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_HIDDEN), inp)
        @test Strata._input_window_hidden(inp) && Strata._input_window_obscured(inp)
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_SHOWN), inp)
        @test !Strata._input_window_hidden(inp) && !Strata._input_window_obscured(inp)

        # X11 HIDDEN + MINIMIZED pair, then EXPOSED clears both
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_HIDDEN), inp)
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_MINIMIZED), inp)
        @test Strata._input_window_hidden(inp) && Strata._input_window_minimized(inp)
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_EXPOSED), inp)
        @test !Strata._input_window_hidden(inp) && !Strata._input_window_minimized(inp) && !Strata._input_window_obscured(inp)

        # X11 RESTORED + SHOWN pair
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_HIDDEN), inp)
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_MINIMIZED), inp)
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_RESTORED), inp)
        @test Strata._input_window_hidden(inp) && !Strata._input_window_minimized(inp)
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_SHOWN), inp)
        @test !Strata._input_window_hidden(inp) && !Strata._input_window_minimized(inp)

        # Two-window isolation via wm_route_event!
        wm = WindowManager(empty_sdf_atlas(); backend = BACKEND_CPU, vsync = true, headless = true)
        i1 = wm_open_window!(wm, "Win1", 320, 240; tag = widget_id("w1"), primary = true)
        i2 = wm_open_window!(wm, "Win2", 320, 240; tag = widget_id("w2"), primary = false)
        w1 = wm.windows[i1]
        w2 = wm.windows[i2]
        wm_route_event!(wm, _synth_win_event(w1.win_id, Strata.SDL_WINDOWEVENT_MINIMIZED))
        @test Strata._input_window_minimized(w1.input)
        @test !Strata._input_window_minimized(w2.input)
        wm_destroy!(wm)
    end

    @testset "4. Deterministic counter-based loop tests" begin
        atlas = empty_sdf_atlas()
        insp_tag = widget_id("app_dev_insp")

        # 4a: Live plot under --idle-wait has wait_ms == 0 every iteration and renders every iteration (M1, M8)
        wm_live = WindowManager(atlas; backend = BACKEND_CPU, vsync = true, headless = true)
        p_live = wm_open_window!(wm_live, "Live", 320, 240; tag = widget_id("app_main"), primary = true)
        st_live = _Loop22State(0, 0, true)
        m_live = AppMetrics()
        waits_live = Int32[]
        Strata._run_app_wm_loop!(
            wm_live, p_live, st_live, _loop22_render!, _loop22_step!,
            AppConfig(; headless = true, vsync = true, idle_wait = true),
            m_live, wm_live.windows[p_live].ui.theme, UIContext(atlas, wm_live.windows[p_live].input),
            false, Strata.DevServer(), UInt32[], Strata.SDLCursorCache(), insp_tag;
            max_iters = Int64(5),
            on_iter = (iter, wms, wm_cur) -> push!(waits_live, wms),
        )
        @test waits_live == Int32[0, 0, 0, 0, 0]
        @test st_live.step_count == 5
        @test st_live.render_count == 5
        @test m_live.frame_count == Int64(5)
        @test Strata._metrics_skipped_frames(m_live) == Int64(0)
        wm_destroy!(wm_live)

        # 4b: Static UI under --idle-wait waits 100 ms after frame 1 (M5)
        wm_stat = WindowManager(atlas; backend = BACKEND_CPU, vsync = true, headless = true)
        p_stat = wm_open_window!(wm_stat, "Static", 320, 240; tag = widget_id("app_main"), primary = true)
        st_stat = _Loop22State(0, 0, false)
        m_stat = AppMetrics()
        waits_stat = Int32[]
        Strata._run_app_wm_loop!(
            wm_stat, p_stat, st_stat, _loop22_render!, _loop22_step!,
            AppConfig(; headless = true, vsync = true, idle_wait = true),
            m_stat, wm_stat.windows[p_stat].ui.theme, UIContext(atlas, wm_stat.windows[p_stat].input),
            false, Strata.DevServer(), UInt32[], Strata.SDLCursorCache(), insp_tag;
            max_iters = Int64(4),
            on_iter = (iter, wms, wm_cur) -> push!(waits_stat, wms),
        )
        @test waits_stat == Int32[0, 100, 100, 100]
        @test m_stat.frame_count == Int64(4)
        wm_destroy!(wm_stat)

        # 4c: Minimize mid-run advances step_count & skipped_frames while render_count/frame_count freeze, then RESTORED resumes (M2, M3, M6, M7)
        wm_min = WindowManager(atlas; backend = BACKEND_CPU, vsync = true, headless = true)
        p_min = wm_open_window!(wm_min, "Min", 320, 240; tag = widget_id("app_main"), primary = true)
        st_min = _Loop22State(0, 0, true)
        m_min = AppMetrics()
        waits_min = Int32[]
        Strata._run_app_wm_loop!(
            wm_min, p_min, st_min, _loop22_render!, _loop22_step!,
            AppConfig(; headless = true, vsync = true, idle_wait = true),
            m_min, wm_min.windows[p_min].ui.theme, UIContext(atlas, wm_min.windows[p_min].input),
            false, Strata.DevServer(), UInt32[], Strata.SDLCursorCache(), insp_tag;
            max_iters = Int64(6),
            on_iter = (iter, wms, wm_cur) -> begin
                push!(waits_min, wms)
                wid = wm_cur.windows[p_min].win_id
                if iter == Int64(3)
                    wm_route_event!(wm_cur, _synth_win_event(wid, Strata.SDL_WINDOWEVENT_MINIMIZED))
                elseif iter == Int64(5)
                    wm_route_event!(wm_cur, _synth_win_event(wid, Strata.SDL_WINDOWEVENT_RESTORED))
                end
            end,
        )
        @test waits_min == Int32[0, 0, 0, 100, 100, 0]
        @test st_min.step_count == 6
        @test st_min.render_count == 4 # iters 1, 2, 5, 6 (3 & 4 skipped)
        @test m_min.frame_count == Int64(4)
        @test Strata._metrics_skipped_frames(m_min) == Int64(2)
        wm_destroy!(wm_min)

        # 4d: Multi-window: primary minimized, inspector visible with frame request -> wait_ms == 0, only inspector renders
        wm_mw = WindowManager(atlas; backend = BACKEND_CPU, vsync = true, headless = true)
        p_mw = wm_open_window!(wm_mw, "Main", 320, 240; tag = widget_id("app_main"), primary = true)
        i_mw = wm_open_window!(wm_mw, "Insp", 360, 480; tag = insp_tag, primary = false)
        Strata._input_set_window_minimized!(wm_mw.windows[p_mw].input, true)
        Strata.ui_request_frame!(wm_mw.windows[i_mw].ui)
        @test Strata._wm_frame_wait_ms(wm_mw, true) == Int32(0)

        st_mw = _Loop22State(0, 0, false)
        m_mw = AppMetrics()
        Strata._run_app_wm_loop!(
            wm_mw, p_mw, st_mw, _loop22_render!, _loop22_step!,
            AppConfig(; headless = true, vsync = true, idle_wait = true),
            m_mw, wm_mw.windows[p_mw].ui.theme, UIContext(atlas, wm_mw.windows[p_mw].input),
            false, Strata.DevServer(), UInt32[], Strata.SDLCursorCache(), insp_tag;
            max_iters = Int64(2),
            on_iter = (iter, wms, wm_cur) -> Strata.ui_request_frame!(wm_cur.windows[i_mw].ui),
        )
        @test st_mw.step_count == 2
        @test st_mw.render_count == 0
        @test Strata._metrics_skipped_frames(m_mw) == Int64(2)
        @test length(wm_mw.windows[i_mw].list) > 0
        wm_destroy!(wm_mw)

        # 4e: Hidden + dev server cap -> 16 ms listening, 8 ms with client; hidden capture replies ERR(503) (M9)
        wm_dev = WindowManager(atlas; backend = BACKEND_CPU, vsync = true, headless = true)
        p_dev = wm_open_window!(wm_dev, "DevHidden", 320, 240; tag = widget_id("app_main"), primary = true)
        Strata._input_set_window_hidden!(wm_dev.windows[p_dev].input, true)
        srv = Strata.DevServer()
        srv.active = true
        @test Strata._wm_frame_wait_ms(wm_dev, true; dev_cap_ms = Strata._dev_server_cap_ms(srv)) == Int32(16)
        srv.client.kind = IO_TCP
        srv.client.fd = Int32(99)
        srv.client.wsock_handle = UInt64(99)
        @test Strata._wm_frame_wait_ms(wm_dev, true; dev_cap_ms = Strata._dev_server_cap_ms(srv)) == Int32(8)
        srv.client.fd = Int32(-1)
        srv.client.wsock_handle = Strata._INVALID_WSOCK
        srv.client.kind = IO_NONE
        srv.capture_requested = true
        srv.capture_req_id = UInt16(7)
        Strata._run_app_wm_loop!(
            wm_dev, p_dev, _Loop22State(0, 0, false), _loop22_render!, _loop22_step!,
            AppConfig(; headless = true, vsync = true, idle_wait = true),
            AppMetrics(), wm_dev.windows[p_dev].ui.theme, UIContext(atlas, wm_dev.windows[p_dev].input),
            true, srv, UInt32[], Strata.SDLCursorCache(), insp_tag;
            max_iters = Int64(1),
        )
        @test !srv.capture_requested
        @test srv.codec.tx_tail > srv.codec.tx_head
        wm_destroy!(wm_dev)
    end

    @testset "5. Zero-allocation checks (idle_wait true & false)" begin
        atlas = empty_sdf_atlas()
        ui = UIContext(atlas, InputState())
        wm = WindowManager(atlas; backend = BACKEND_CPU, vsync = true, headless = true)
        wm_open_window!(wm, "Alloc", 320, 240; tag = widget_id("app_main"), primary = true)

        Strata._frame_wait_ms(; idle_wait = true, vsync = true, hidden = false, req_now = true)
        @test (@allocated Strata._frame_wait_ms(; idle_wait = true, vsync = true, hidden = false, req_now = true)) == 0
        Strata._wm_frame_wait_ms(wm, true)
        @test (@allocated Strata._wm_frame_wait_ms(wm, true)) == 0
        Strata.ui_request_frame!(ui)
        @test (@allocated Strata.ui_request_frame!(ui)) == 0
        Strata.ui_request_frame_after!(ui, 16)
        @test (@allocated Strata.ui_request_frame_after!(ui, 16)) == 0
        ui_needs_redraw(ui)
        @test (@allocated ui_needs_redraw(ui)) == 0
        Strata._input_set_window_hidden!(ui.input, true)
        @test (@allocated Strata._input_set_window_hidden!(ui.input, true)) == 0
        @test (@allocated Strata._input_window_obscured(ui.input)) == 0
        m_alloc = AppMetrics()
        Strata._metrics_inc_skipped!(m_alloc)
        @test (@allocated Strata._metrics_inc_skipped!(m_alloc)) == 0
        @test (@allocated Strata._metrics_skipped_frames(m_alloc)) == 0
        assert_zero_dynamic_dispatch(Strata._input_window_obscured, (InputState,))
        assert_zero_dynamic_dispatch(Strata._input_set_window_hidden!, (InputState, Bool))
        assert_zero_dynamic_dispatch(Strata.ui_request_frame!, (UIContext,))
        assert_zero_dynamic_dispatch(Strata.ui_request_frame_after!, (UIContext, Int))
        assert_zero_dynamic_dispatch(Strata._metrics_inc_skipped!, (AppMetrics,))
        wm_destroy!(wm)

        for iw in (false, true)
            st_z = _Loop22State(0, 0, true)
            m_z = AppMetrics()
            rc_z = run_app!(
                st_z, _loop22_render!;
                config = AppConfig(; title = "Zero22", width = 128, height = 96,
                                   backend = BACKEND_CPU, headless = true, idle_wait = iw, frames = 4),
                step_fn = _loop22_step!,
                print_stats = false,
                metrics = m_z,
            )
            @test rc_z == Cint(0)
            @test m_z.alloc_bytes == Int32(0)
        end
    end

    @testset "6. Named mutants M1-M11" begin
        # M1: req_now ignored under idle_wait
        @test Strata._frame_wait_ms(; idle_wait = true, vsync = true, hidden = false, req_now = true) == Int32(0)
        # M2: MINIMIZED not decoded
        inp_m = InputState()
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_MINIMIZED), inp_m)
        @test Strata._input_window_minimized(inp_m)
        # M3: RESTORED doesn't clear minimized
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_RESTORED), inp_m)
        @test !Strata._input_window_minimized(inp_m)
        # M4: FOCUS_LOST treated as hidden
        decode_sdl_event!(_synth_win_event(UInt32(1), Strata.SDL_WINDOWEVENT_FOCUS_LOST), inp_m)
        @test !Strata._input_window_obscured(inp_m)
        # M5: begin_frame! doesn't reset frame_req_*
        ui_m = UIContext(empty_sdf_atlas(), inp_m)
        Strata.ui_request_frame!(ui_m)
        Strata.ui_request_frame_after!(ui_m, 10)
        begin_frame!(ui_m, Rect(0f0, 0f0, 100f0, 100f0), 0.016f0)
        @test !Strata._ui_frame_req_now(ui_m) && Strata._ui_frame_req_after_ms(ui_m) == Int32(-1)
        # M8: 16 ms vsync clamp kept
        @test Strata._frame_wait_ms(; idle_wait = true, vsync = true, hidden = false, req_now = false, req_after_ms = Int32(0)) == Int32(0)
        @test Strata._frame_wait_ms(; idle_wait = true, vsync = true, hidden = false, req_now = false, req_after_ms = Int32(5)) == Int32(5)
        # M9: dev cap applied before hidden wait
        @test Strata._frame_wait_ms(; idle_wait = true, vsync = true, hidden = true, req_now = false, dev_cap_ms = Int32(16)) == Int32(16)
        # M10: reset_frame_input! clears visibility
        Strata._input_set_window_hidden!(inp_m, true)
        Strata._input_set_window_minimized!(inp_m, true)
        reset_frame_input!(inp_m)
        @test Strata._input_window_hidden(inp_m) && Strata._input_window_minimized(inp_m)
        # M11: req_after_ms max-reduced instead of min-reduced
        Strata.ui_request_frame_after!(ui_m, 40)
        Strata.ui_request_frame_after!(ui_m, 10)
        @test Strata._ui_frame_req_after_ms(ui_m) == Int32(10)
    end

    @testset "7. Side-table scaling (>150 live objects) & wm_close_window! slot release" begin
        atlas = empty_sdf_atlas()

        # 300 simultaneously live minimized InputState objects (no eviction / lost flags)
        inputs = [InputState() for _ in 1:300]
        vis_base = Strata._INPUT_VIS_TABLE.count
        for inp in inputs
            Strata._input_set_window_minimized!(inp, true)
        end
        @test all(Strata._input_window_minimized, inputs)
        @test all(Strata._input_window_obscured, inputs)
        @test Strata._INPUT_VIS_TABLE.count == vis_base + 300
        for inp in inputs
            Strata._input_set_window_minimized!(inp, false)
        end
        @test !any(Strata._input_window_minimized, inputs)
        @test Strata._INPUT_VIS_TABLE.count == vis_base

        # 300 simultaneously live UIContext objects with frame requests
        uis = [UIContext(atlas, inputs[1]) for _ in 1:300]
        req_base = Strata._UI_FRAME_REQ_TABLE.count
        for (i, u) in enumerate(uis)
            Strata.ui_request_frame_after!(u, i)
        end
        @test all(i -> Strata._ui_frame_req_after_ms(uis[i]) == Int32(i), 1:300)
        @test Strata._UI_FRAME_REQ_TABLE.count == req_base + 300
        for u in uis
            begin_frame!(u, Rect(0f0, 0f0, 100f0, 100f0), 0.016f0)
        end
        @test Strata._UI_FRAME_REQ_TABLE.count == req_base

        # 300 simultaneously live AppMetrics objects
        mets = [AppMetrics() for _ in 1:300]
        met_base = Strata._APP_METRICS_EXT.count
        for m in mets
            Strata._metrics_inc_skipped!(m)
        end
        @test all(m -> Strata._metrics_skipped_frames(m) == Int64(1), mets)
        @test Strata._APP_METRICS_EXT.count == met_base + 300
        for m in mets
            Strata._metrics_ext_reset!(m)
        end
        @test Strata._APP_METRICS_EXT.count == met_base

        # 250 successively created/minimized/frame-requested/closed windows release slots
        wm = WindowManager(atlas; backend = BACKEND_CPU, vsync = true, headless = true)
        vis_seq_base = Strata._INPUT_VIS_TABLE.count
        req_seq_base = Strata._UI_FRAME_REQ_TABLE.count
        for i in 1:250
            idx = wm_open_window!(wm, "Win$i", 160, 120; tag = widget_id("seq_$i"), primary = (i == 1))
            w = wm.windows[idx]
            Strata._input_set_window_minimized!(w.input, true)
            Strata.ui_request_frame!(w.ui)
            @test Strata._input_window_minimized(w.input)
            @test ui_needs_redraw(w.ui)
            wm_close_window!(wm, idx)
        end
        @test Strata._INPUT_VIS_TABLE.count <= vis_seq_base
        @test Strata._UI_FRAME_REQ_TABLE.count <= req_seq_base
        wm_destroy!(wm)
    end
end

@testset "AppConfig shares one custom atlas across layout and rendering" begin
    @test AppConfig().atlas === nothing
    fallback = empty_sdf_atlas()
    @test Strata._load_app_atlas(AppConfig(; atlas = fallback)) === fallback
    supplied = load_sdf_font(default_system_font_path(); base_px = 48, atlas_size = 2048)
    @test supplied.loaded
    cfg = parse_app_args(AppConfig(; atlas = supplied, width = 320, height = 96),
                         ["--font=missing.ttf", "--mono-font=missing.ttf", "--bold-font=missing.ttf", "--dev"])
    @test cfg.atlas === supplied
    atlas = Strata._load_app_atlas(cfg)
    @test atlas === supplied
    @test atlas.base_px == 48f0
    @test (@allocated Strata._load_app_atlas(cfg)) == 0

    function render_shared!(list, expected, ui, w, h, metrics)
        ui.atlas === expected || error("The app shell replaced the supplied atlas")
        reset!(list)
        draw_sdf_text!(list, ui.atlas, 8f0, 8f0, "Equipment", 19f0, rgba(255, 255, 255))
        return nothing
    end
    for backend in (BACKEND_CPU, BACKEND_TILED, BACKEND_GL)
        config = AppConfig(; atlas, backend, width = 320, height = 96, headless = true, frames = 2)
        metrics = AppMetrics()
        @test run_app!(supplied, render_shared!; config, metrics, print_stats = false) == 0
        @test metrics.alloc_bytes == 0
    end
    wm = WindowManager(atlas; backend = BACKEND_CPU, headless = true)
    try
        for name in ("Main", "Inspector")
            idx = wm_open_window!(wm, name, 320, 96; tag = widget_id(name))
            win = wm.windows[idx]
            @test win.ui.atlas === supplied
            render_shared!(win.list, supplied, win.ui, 320f0, 96f0, AppMetrics())
            bg = rgba(0, 0, 0)
            wm_present_window!(wm, idx, bg)
            expected = Framebuffer(320, 96)
            clear!(expected, bg)
            execute!(expected, win.list, supplied)
            @test any(!=(expected.pixels[1]), expected.pixels)
            @test win.fb.pixels == expected.pixels
        end
    finally
        wm_destroy!(wm)
    end
    gl = gl_create_backend("Shared atlas", 320, 96, atlas; vsync = false, hidden = true)
    try
        @test gl.atlas === supplied
    finally
        gl_destroy!(gl)
    end
end
