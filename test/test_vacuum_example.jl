using Test
using Strata

include(joinpath(@__DIR__, "..", "examples", "vacuum", "vacuum_app.jl"))

@testset "Live Vacuum Telemetry Monitor Example Tests" begin
    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(16384)
    app = VacuumAppState()

    @test snapshot_seq(app.bridge) >= 30
    @test log_line_count(app.log_buf) >= 2

    # Warmup step_vacuum_sample! & verify 0 B allocation
    step_vacuum_sample!(app.bridge, app.ctrl, 0.05)
    @test (@allocated step_vacuum_sample!(app.bridge, app.ctrl, 0.05)) == 0

    # Warmup build_vacuum_frame! & verify 0 B/frame steady-state allocation
    build_vacuum_frame!(list, app, ui, 1400.0f0, 860.0f0)
    build_vacuum_frame!(list, app, ui, 1400.0f0, 860.0f0)
    @test (@allocated build_vacuum_frame!(list, app, ui, 1400.0f0, 860.0f0)) == 0

    # Alarm modal active: 0 B/frame steady-state allocation
    app.show_alarm_modal = true
    build_vacuum_frame!(list, app, ui, 1400.0f0, 860.0f0)
    build_vacuum_frame!(list, app, ui, 1400.0f0, 860.0f0)
    @test (@allocated build_vacuum_frame!(list, app, ui, 1400.0f0, 860.0f0)) == 0
    app.show_alarm_modal = false

    # Alarm transition logs into LogBuffer
    app.ctrl.alarm_log10_thresh[] = -12.0
    step_vacuum_sample!(app.bridge, app.ctrl, 0.05)
    prev_logs = log_line_count(app.log_buf)
    build_vacuum_frame!(list, app, ui, 1400.0f0, 860.0f0)
    @test log_line_count(app.log_buf) >= prev_logs

    @test length(app.plot_markers) == 1
    @test app.plot_config.show_legend
    app.light_mode = true
    build_vacuum_frame!(list, app, ui, 1400.0f0, 860.0f0)
    @test (@allocated build_vacuum_frame!(list, app, ui, 1400.0f0, 860.0f0)) == 0
    app.light_mode = false

    @test app_sample_rss_mib!(app.default_metrics.statm_buf) > 0.0f0
    @test (@allocated app_sample_rss_mib!(app.default_metrics.statm_buf)) == 0

    # Interactive 20 Hz accumulator step_vacuum_interactive! (0 B alloc)
    s_acc0, _, _ = acquire_latest!(app.bridge)
    seq_acc0 = s_acc0.sample_seq
    app.step_acc = 0.0f0
    step_vacuum_interactive!(app, 0.016f0)
    @test (@allocated step_vacuum_interactive!(app, 0.016f0)) == 0
    for _ in 1:8
        step_vacuum_interactive!(app, 0.016f0)
    end
    s_acc1, _, _ = acquire_latest!(app.bridge)
    @test s_acc1.sample_seq == seq_acc0 + 3

    # Concurrent SPSC producer/consumer test across threads without yielding on Thread 1
    if Threads.nthreads() > 1
        snap_before, _, _ = acquire_latest!(app.bridge)
        seq_before = snap_before.sample_seq
        app.ctrl.running[] = true
        t_prod = Threads.@spawn _vacuum_producer_loop(app.bridge, app.ctrl)
        for _ in 1:6
            Strata.platform_sleep_us(UInt32(50_000))
            build_vacuum_frame!(list, app, ui, 1400.0f0, 860.0f0)
        end
        app.ctrl.running[] = false
        wait(t_prod)
        snap_final, _, _ = acquire_latest!(app.bridge)
        @test snap_final.sample_seq >= seq_before + 4
    end
end
