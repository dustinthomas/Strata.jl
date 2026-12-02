using Test
using Strata

include(joinpath(@__DIR__, "..", "examples", "vacuum_tools", "vtools_app.jl"))

@testset "Vacuum Units & Gauge Range Utility Example Tests" begin
    @testset "Pressure Unit Conversion & Regime Classification" begin
        @test isapprox(convert_pressure(760.0, 1, 4), 1.0; rtol = 1e-4)
        @test isapprox(convert_pressure(1.0, 1, 2), 1.33322368421; rtol = 1e-6)
        @test isapprox(convert_pressure(1.0, 1, 3), 133.322368421; rtol = 1e-6)
        @test isapprox(convert_pressure(14.695948775, 5, 4), 1.0; rtol = 1e-4)
        @test isapprox(convert_pressure(1.0, 1, 6), 1000.0; rtol = 1e-9)
        @test isnan(convert_pressure(-1.0, 1, 2))
        @test length(VTOOLS_UNIT_NAMES) == 6

        @test classify_vacuum_regime(1.0e-10) == ("UHV", 0x04)
        @test classify_vacuum_regime(1.0e-7)  == ("HV", 0x03)
        @test classify_vacuum_regime(1.0e-4)  == ("Medium", 0x02)
        @test classify_vacuum_regime(1.0e-2)  == ("Rough", 0x01)
        @test classify_vacuum_regime(0.0)     == ("Invalid", 0x00)
    end

    @testset "Zero-Allocation Steady-State Rendering Across Tabs & Themes" begin
        atlas = empty_sdf_atlas()
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(16384)
        app = VToolsAppState()

        # Tab 1 (Unit Converter) + sorting
        build_vtools_frame!(list, app, ui, 1280.0f0, 800.0f0)
        build_vtools_frame!(list, app, ui, 1280.0f0, 800.0f0)
        @test (@allocated build_vtools_frame!(list, app, ui, 1280.0f0, 800.0f0)) == 0
        @test length(app.unit_rows) == 6
        @test app.unit_rows[1][1] == "Torr"
        for col in Int32(1):Int32(3)
            app.unit_table_state.sort_col = col
            app.unit_table_state.sort_asc = (col == Int32(1))
            app.unit_table_state.sort_changed = true
            build_vtools_frame!(list, app, ui, 1280.0f0, 800.0f0)
        end

        # Tab 2 (Gauge Ranges) + sorting
        app.tab_idx = Int32(2)
        for col in Int32(1):Int32(5)
            app.gauge_table_state.sort_col = col
            app.gauge_table_state.sort_asc = (col != Int32(5))
            app.gauge_table_state.sort_changed = true
            build_vtools_frame!(list, app, ui, 1280.0f0, 800.0f0)
        end
        build_vtools_frame!(list, app, ui, 1280.0f0, 800.0f0)
        @test (@allocated build_vtools_frame!(list, app, ui, 1280.0f0, 800.0f0)) == 0
        @test any(r -> r[5] == "IN RANGE", app.gauge_rows)

        # Light theme toggle still 0 B/frame
        app.light_mode = true
        build_vtools_frame!(list, app, ui, 1280.0f0, 800.0f0)
        @test (@allocated build_vtools_frame!(list, app, ui, 1280.0f0, 800.0f0)) == 0
    end
end
