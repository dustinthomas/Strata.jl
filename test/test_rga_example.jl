using Test
using Strata

include(joinpath(@__DIR__, "..", "examples", "rga", "rga_app.jl"))

@testset "RGA Spectrum Analyzer Example Tests" begin
    @testset "Synthetic multi-scan .asc parser & leak-check physics" begin
        sample = """
        Sourcefile\tsynthetic.qmp
        Start Time\t1/1/2026 12:00:00 PM
        Mass [amu]\tIon Current [A]
        1.00\t1e-12
        2.00\t2e-12

        Start Time\t1/1/2026 12:01:00 PM
        Mass [amu]\tIon Current [A]
        1.00\t1.0e-12
        2.00\t5.0e-11
        12.00\t1.0e-11
        14.00\t7.8e-11
        16.00\t1.4e-10
        17.00\t9.0e-10
        18.00\t3.5e-09
        28.00\t1.29e-09
        32.00\t3.44e-10
        40.00\t2.81e-11
        44.00\t1.66e-10
        """
        scans = parse_rga_scans_text(sample)
        @test length(scans) == 2
        @test scans[1].sourcefile == "synthetic.qmp"
        @test length(scans[2].masses) == 11

        m = compute_rga_metrics(scans[2].masses, scans[2].currents)
        @test m.I28 ≈ 1.29e-9
        @test m.I32 ≈ 3.44e-10
        @test m.I40 ≈ 2.81e-11
        @test isapprox(m.r_28_32, 1.29e-9 / 3.44e-10; rtol = 1e-6)
        @test m.P_est > 0.0
        @test m.regime == "medium-high"
        @test occursin("air-like", m.summary)
    end

    @testset "Real engineering-tool-suite RGA .asc files (when present)" begin
        rga_dir = normpath(joinpath(@__DIR__, "..", "..", "engineering-tool-suite", "data", "examples", "rga"))
        if isdir(rga_dir)
            files = discover_asc_files(rga_dir)
            @test length(files) == 7
            s1 = make_series_from_file(joinpath(rga_dir, "Test1.asc"))
            @test length(s1) == 1
            @test length(s1[1].masses) == 50
            @test isapprox(s1[1].metrics.r_28_32, 1.294845e-9 / 3.438109e-10; rtol = 1e-6)

            # Test2.asc has a partial scan + full scan -> tiny partial scan filtered out
            s2 = make_series_from_file(joinpath(rga_dir, "Test2.asc"); color_start = 2)
            @test length(s2) == 1
            @test length(s2[1].masses) >= 50
        else
            @test true
        end
    end

    @testset "RGA Frame Rendering 0 B/frame steady-state allocations" begin
        atlas = empty_sdf_atlas()
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(16384)
        app = RGAAppState()

        # Warmup
        build_rga_frame!(list, app, ui, 1400.0f0, 860.0f0)
        build_rga_frame!(list, app, ui, 1400.0f0, 860.0f0)
        @test (@allocated build_rga_frame!(list, app, ui, 1400.0f0, 860.0f0)) == 0

        # Toggle leak_only & linear Y and verify 0 allocations
        app.leak_only = true
        app.log_y = false
        _rga_recompute_all_display!(app)
        build_rga_frame!(list, app, ui, 1400.0f0, 860.0f0)
        @test (@allocated build_rga_frame!(list, app, ui, 1400.0f0, 860.0f0)) == 0

        # Help modal + LogBuffer activity log + 0 allocs
        @test log_line_count(app.log_buf) >= 1
        app.show_help_modal = true
        build_rga_frame!(list, app, ui, 1400.0f0, 860.0f0)
        build_rga_frame!(list, app, ui, 1400.0f0, 860.0f0)
        @test (@allocated build_rga_frame!(list, app, ui, 1400.0f0, 860.0f0)) == 0
        app.show_help_modal = false

        # SDL_DROPFILE path handling (drops into folder scan)
        input_set_dropped_path!(input, pwd())
        build_rga_frame!(list, app, ui, 1400.0f0, 860.0f0)
        @test !input_has_dropped_file(input)

        # Verify native picker keyword signatures exist
        @test hasmethod(native_open_file, Tuple{})
        @test hasmethod(native_open_folder, Tuple{})

        @test length(app.plot_markers) == 3
        @test app.plot_config.show_legend
        if !isempty(app.series_views)
            sv1 = app.series_views[1]
            @test length(sv1.colors) == length(sv1.xs)
            i28 = findfirst(x -> abs(x - 28.0) <= 0.01, sv1.xs)
            i32 = findfirst(x -> abs(x - 32.0) <= 0.01, sv1.xs)
            i40 = findfirst(x -> abs(x - 40.0) <= 0.01, sv1.xs)
            @test i28 !== nothing && sv1.colors[i28] == with_alpha(leak_color(28.0), 0xe8)
            @test i32 !== nothing && sv1.colors[i32] == with_alpha(leak_color(32.0), 0xe8)
            @test i40 !== nothing && sv1.colors[i40] == with_alpha(leak_color(40.0), 0xe8)
        end
        for col in Int32(1):Int32(3)
            app.peaks_table_state.sort_col = col
            app.peaks_table_state.sort_asc = (col != Int32(2))
            app.peaks_table_state.sort_changed = true
            app.ratios_table_state.sort_col = col
            app.ratios_table_state.sort_asc = (col == Int32(1))
            app.ratios_table_state.sort_changed = true
            build_rga_frame!(list, app, ui, 1400.0f0, 860.0f0)
            @test !isempty(app.peaks_rows[1][1])
            @test !isempty(app.ratios_rows[1][1])
        end
        app.light_mode = true
        build_rga_frame!(list, app, ui, 1400.0f0, 860.0f0)
        @test (@allocated build_rga_frame!(list, app, ui, 1400.0f0, 860.0f0)) == 0
        app.light_mode = false

        @test app_sample_rss_mib!(app.default_metrics.statm_buf) > 0.0f0
        @test (@allocated app_sample_rss_mib!(app.default_metrics.statm_buf)) == 0
    end
end
