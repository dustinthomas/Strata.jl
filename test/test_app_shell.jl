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
end
