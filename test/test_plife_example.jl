using Test
using Strata

include(joinpath(@__DIR__, "..", "examples", "particle_life", "plife_app.jl"))

@testset "ParticleLife 2D Simulation Example Tests" begin
    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(16384)
    app = PLifeAppState()

    # Warmup step_plife! and verify 0 allocations
    step_plife!(app.bridge, app.ctrl, 0.016)
    @test (@allocated step_plife!(app.bridge, app.ctrl, 0.016)) == 0

    # Steady-state 0 B/frame in particle scatter mode
    build_plife_frame!(list, app, ui, 1360.0f0, 840.0f0)
    build_plife_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test (@allocated build_plife_frame!(list, app, ui, 1360.0f0, 840.0f0)) == 0

    # Steady-state 0 B/frame in spatial density heatmap mode + light theme (including changed == true)
    app.show_density_hm = true
    app.light_mode = true
    build_plife_frame!(list, app, ui, 1360.0f0, 840.0f0)
    step_plife!(app.bridge, app.ctrl, 0.016)
    @test (@allocated build_plife_frame!(list, app, ui, 1360.0f0, 840.0f0)) == 0
    @test list.tex_count >= Int32(1)

    # PNG export of density heatmap Texture2D
    mktempdir() do td
        p_png = joinpath(td, "plife_density.png")
        @test export_png(p_png, app.density_hm.tex)
        @test isfile(p_png) && filesize(p_png) > 100
    end

    # Live motion & bounded physics over 30 steps
    snap0, _, _ = acquire_latest!(app.bridge)
    x0 = copy(snap0.xs)
    y0 = copy(snap0.ys)
    sc0 = snap0.step_count
    for _ in 1:30
        step_plife!(app.bridge, app.ctrl, 0.016)
    end
    snap1, _, _ = acquire_latest!(app.bridge)
    @test snap1.step_count == sc0 + 30
    disp = sum(hypot.(snap1.xs .- x0, snap1.ys .- y0)) / PLIFE_N
    @test disp > 2.0
    @test maximum(hypot.(app.ctrl.vxs, app.ctrl.vys)) <= 12.01
    @test sum(snap1.density) == Float64(PLIFE_N)

    # Scatter preset (5): randomizes positions, zeroes velocities, 0 B alloc
    x_before = copy(app.ctrl.xs)
    app.ctrl.paused[] = true
    app.ctrl.pending_preset[] = Int32(5)
    @test (@allocated step_plife!(app.bridge, app.ctrl, 0.016)) == 0
    @test app.ctrl.xs != x_before
    @test all(==(0.0), app.ctrl.vxs)
    app.ctrl.paused[] = false

    # Dynamic particle count slider (500 and 60) with 0 B alloc
    app.ctrl.active_n[] = Int32(500)
    @test (@allocated step_plife!(app.bridge, app.ctrl, 0.016)) == 0
    @test (@allocated build_plife_frame!(list, app, ui, 1360.0f0, 840.0f0)) == 0
    s_500, _, _ = acquire_latest!(app.bridge)
    @test s_500.n_particles == Int32(500)
    @test sum(s_500.density) == 500.0
    app.ctrl.active_n[] = Int32(60)
    step_plife!(app.bridge, app.ctrl, 0.016)
    s_60, _, _ = acquire_latest!(app.bridge)
    @test s_60.n_particles == Int32(60)
    @test sum(s_60.density) == 60.0
    app.ctrl.active_n[] = Int32(PLIFE_N)
    step_plife!(app.bridge, app.ctrl, 0.016)

    # Interactive clickable force matrix (L-click +0.25, R-click -0.25, Scroll +0.10, 0 B alloc)
    build_plife_frame!(list, app, ui, 1360.0f0, 840.0f0)
    mr = widget_rect(ui, widget_id("pl_rules_mat"))
    @test mr.w > 100.0f0 && mr.h > 100.0f0
    _, _, _, gx, gy, cell, _, _ = _matrix_cell_geometry(mr)
    cx12 = gx + 1.5f0 * cell
    cy12 = gy + 0.5f0 * cell
    v_init = app.ctrl.rules[1, 2]
    input.mouse_x = cx12; input.mouse_y = cy12; input.mouse_clicked = true
    @test (@allocated build_plife_frame!(list, app, ui, 1360.0f0, 840.0f0)) == 0
    @test isapprox(app.ctrl.rules[1, 2], round((v_init + 0.25) * 20.0) / 20.0; atol = 1e-6)
    input.mouse_clicked = false
    input.mouse_right_clicked = true
    build_plife_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test isapprox(app.ctrl.rules[1, 2], v_init; atol = 1e-6)
    input.mouse_right_clicked = false
    input.wheel_y = 1.0f0
    build_plife_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test isapprox(app.ctrl.rules[1, 2], clamp(round((v_init + 0.10) * 20.0) / 20.0, -1.0, 1.0); atol = 1e-6)
    input.wheel_y = 0.0f0
    input.mouse_x = 0.0f0; input.mouse_y = 0.0f0

    # Concurrent SnapshotBridge producer/consumer across threads without yielding on Thread 1
    if Threads.nthreads() > 1
        fb_a = Framebuffer(1360, 840)
        fb_b = Framebuffer(1360, 840)
        snap_before, _, _ = acquire_latest!(app.bridge)
        sc_before = snap_before.step_count
        app.ctrl.running[] = true
        t_prod = Threads.@spawn _plife_producer_loop(app.bridge, app.ctrl)
        build_plife_frame!(list, app, ui, 1360.0f0, 840.0f0)
        clear!(fb_a, ui.theme.bg)
        execute!(fb_a, list, atlas)
        for _ in 1:12
            Strata.platform_sleep_us(UInt32(16_000))
            build_plife_frame!(list, app, ui, 1360.0f0, 840.0f0)
        end
        clear!(fb_b, ui.theme.bg)
        execute!(fb_b, list, atlas)
        app.ctrl.running[] = false
        wait(t_prod)
        snap_end, _, _ = acquire_latest!(app.bridge)
        @test snap_end.step_count >= sc_before + 6
        @test any(i -> fb_a.pixels[i] != fb_b.pixels[i], eachindex(fb_a.pixels))
    end

    # Fixed-seed determinism, toroidal wrap, named presets, single-step & 2000-particle 0 B/step
    c1 = PLifeControl(; seed = UInt32(0x12345678))
    b1 = SnapshotBridge(PLifeSnapshot(), PLifeSnapshot(), PLifeSnapshot())
    c2 = PLifeControl(; seed = UInt32(0x12345678))
    b2 = SnapshotBridge(PLifeSnapshot(), PLifeSnapshot(), PLifeSnapshot())
    for _ in 1:20
        step_plife!(b1, c1, 0.016)
        step_plife!(b2, c2, 0.016)
    end
    @test c1.xs == c2.xs
    @test c1.ys == c2.ys
    @test c1.vxs == c2.vxs
    @test c1.vys == c2.vys

    # Toroidal wrap strictly inside [0, PLIFE_W) x [0, PLIFE_H)
    @test _wrap_coord(-0.5, PLIFE_W) ≈ PLIFE_W - 0.5
    @test _wrap_coord(PLIFE_W + 0.5, PLIFE_W) ≈ 0.5
    @test 0.0 <= _wrap_coord(PLIFE_W, PLIFE_W) < PLIFE_W
    @test 0.0 <= _wrap_coord(-1e-9, PLIFE_H) < PLIFE_H

    # Named presets (1 Symbiosis, 2 Chains, 3 Clusters, 4 Chaos, 6 Snakes)
    mats = Matrix{Float64}[]
    for p in (Int32(1), Int32(2), Int32(3), Int32(4), Int32(6))
        _apply_plife_preset!(c1, p)
        @test all(isfinite, c1.rules)
        @test all(v -> -1.0 <= v <= 1.0, c1.rules)
        push!(mats, copy(c1.rules))
    end
    @test length(unique(mats)) == 5

    # Single-step while paused
    c1.paused[] = true
    sc_p = c1.step_count
    c1.step_once[] = true
    step_plife!(b1, c1, 0.016)
    @test c1.step_count == sc_p + 1
    step_plife!(b1, c1, 0.016)
    @test c1.step_count == sc_p + 1
    c1.paused[] = false

    # 0 B/step allocation at 2000 particles
    c1.active_n[] = Int32(2000)
    step_plife!(b1, c1, 0.016)
    @test (@allocated step_plife!(b1, c1, 0.016)) == 0
end
