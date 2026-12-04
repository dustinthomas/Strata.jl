using Test
using TOML
using Pkg.Types: semver_spec
using Strata

# Mutation runs point these at a scratch copy. Unset, they are the real sources.
include(get(ENV, "STRATA_SHM_WORKBENCH_SRC", joinpath(@__DIR__, "..", "examples", "shm_workbench", "workbench_app.jl")))
include(get(ENV, "STRATA_SHM_WORKER_SRC", joinpath(@__DIR__, "..", "examples", "shm_worker.jl")))

# Pkg.test sets JULIA_LOAD_PATH to the test env and drops stdlib. The stock
# worker imports LinearAlgebra, which stays out of the root project.
_wb_stdlib_env(body::Function) = withenv("JULIA_LOAD_PATH" => nothing) do
    return body()
end

@testset "Strata ShmWorkbench Example Tests" begin
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 64, tex_w = 32, tex_h = 32, log_cap_bytes = 2048, cmd_ring_cap = 32)
    host, worker = shm_create_inmemory(spec; series_labels = ["Source 1", "Source 2"])
    app = ShmWorkbenchAppState(host; owns_host = false)
    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(16384)

    # Publish a worker frame + log line
    shm_worker_heartbeat!(worker, SHM_STATUS_READY)
    xs = shm_writer_xs(worker); y1 = shm_writer_ys(worker, 1); y2 = shm_writer_ys(worker, 2)
    for i in 1:64
        xs[i] = Float64(i) * 0.1
        y1[i] = sin(xs[i])
        y2[i] = cos(xs[i])
    end
    shm_writer_texture(worker).pixels[1] = rgba(56, 189, 248).argb
    shm_writer_scalars(worker)[4] = 0.42
    shm_writer_scalars(worker)[5] = 60.0
    shm_writer_scalars(worker)[7] = 185.5
    shm_writer_set_meta!(worker, 1.25, Int64(10), Int32(64), Int32(1))
    shm_publish!(worker)
    shm_push_log!(worker, "Worker frame 10 published")

    # Step & render steady state at 0 B/frame
    step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
    @test app.frames_received == Int64(1)
    @test app.worker_status == SHM_STATUS_READY
    @test app.worker_alive

    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test (@allocated step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)) == 0
    @test (@allocated build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)) == 0

    # Clicking "Trigger Worker GC Stall (500ms)" pushes SHM_CMD_TRIGGER_GC
    r_gc = widget_rect(ui, widget_id("wb_gc"))
    input.mouse_x = r_gc.x + 12.0f0; input.mouse_y = r_gc.y + 10.0f0; input.mouse_clicked = true
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    input.mouse_clicked = false
    ok, cmd = shm_poll_cmd!(worker)
    @test ok && cmd.kind == SHM_CMD_TRIGGER_GC

    # Slider drag emits SHM_CMD_SET_PARAM
    r_f = widget_rect(ui, widget_id("wb_freq"))
    input.mouse_x = r_f.x + r_f.w * 0.8f0; input.mouse_y = r_f.y + r_f.h * 0.5f0
    input.mouse_clicked = true; input.mouse_down = false
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    input.mouse_clicked = false
    ok2, cmd2 = shm_poll_cmd!(worker)
    @test ok2 && cmd2.kind == SHM_CMD_SET_PARAM && cmd2.param_id == Int32(1)

    # Dropdown selects Lorenz through the existing SET_PARAM command (param_id 4).
    input.mouse_clicked = false
    input.mouse_down = false
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    r_sim = widget_rect(ui, widget_id("wb_sim"))
    @test r_sim.w > 20.0f0
    input.mouse_x = r_sim.x + 12.0f0
    input.mouse_y = r_sim.y + r_sim.h * 0.5f0
    input.mouse_clicked = true
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test ui.overlays.prev_count >= Int32(1)
    pop_r = ui.overlays.prev_items[1].rect
    input.mouse_x = pop_r.x + 16.0f0
    input.mouse_y = pop_r.y + 4.0f0 + 1.5f0 * 30.0f0
    input.mouse_clicked = true
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    input.mouse_clicked = false
    @test app.sim == Int32(1)
    saw_sim = false
    saw_sigma = false
    for _ in 1:8
        ok3, cmd3 = shm_poll_cmd!(worker)
        ok3 || break
        if cmd3.kind == SHM_CMD_SET_PARAM && cmd3.param_id == Int32(4) && cmd3.arg_f64 == 1.0
            saw_sim = true
        end
        if cmd3.kind == SHM_CMD_SET_PARAM && cmd3.param_id == Int32(1) && abs(cmd3.arg_f64 - 10.0) < 1.0e-4
            saw_sigma = true
        end
    end
    @test saw_sim
    @test saw_sigma

    # Steady state after the switch still allocates nothing.
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test (@allocated build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)) == 0
    @test (@allocated step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)) == 0

    # Gray-Scott and Spectrum use the same dropdown path and the same alloc gate.
    for (item, sim_id) in ((3, Int32(2)), (4, Int32(3)))
        input.mouse_clicked = false
        input.mouse_down = false
        build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
        r_sim = widget_rect(ui, widget_id("wb_sim"))
        input.mouse_x = r_sim.x + 12.0f0
        input.mouse_y = r_sim.y + r_sim.h * 0.5f0
        input.mouse_clicked = true
        build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
        pop_r = ui.overlays.prev_items[1].rect
        input.mouse_x = pop_r.x + 16.0f0
        input.mouse_y = pop_r.y + 4.0f0 + (Float32(item) - 0.5f0) * 30.0f0
        input.mouse_clicked = true
        build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
        input.mouse_clicked = false
        @test app.sim == sim_id
        build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
        @test (@allocated build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)) == 0
        @test (@allocated step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)) == 0
    end

    shm_close!(worker)
    shm_close!(host)
end

@testset "ShmWorkbench simulation selector" begin
    @test wb_parse_sim_token("wave") == Int32(0)
    @test wb_parse_sim_token("lorenz") == Int32(1)
    @test wb_parse_sim_token("gray-scott") == Int32(2)
    @test wb_parse_sim_token("spectrum") == Int32(3)
    @test wb_parse_sim_token("0") == Int32(0)
    @test wb_parse_sim_token("3") == Int32(3)
    @test wb_parse_sim_token("4") == Int32(-1)
    @test wb_parse_sim_token("-1") == Int32(-1)
    @test wb_parse_sim_token("nope") == Int32(-1)
    @test wb_parse_sim_token("") == Int32(-1)

    shm_name, no_spawn, with_worker, sim_tok, dump_path, sim_timeout_s, min_steps =
        _wb_parse_flags(["--with-worker", "--sim=gray-scott", "--dump=/tmp/gs.png",
                         "--sim-timeout-s=40", "--min-steps=12", "--shm=/strata_x"])
    @test shm_name == "/strata_x"
    @test with_worker
    @test !no_spawn
    @test sim_tok == "gray-scott"
    @test dump_path == "/tmp/gs.png"
    @test sim_timeout_s == 40.0
    @test min_steps == Int64(12)

    @test wb_safe_dump_path("/tmp/lorenz.png") == "/tmp/lorenz.png"
    @test wb_safe_dump_path("/tmp/gray-scott_1.png") == "/tmp/gray-scott_1.png"
    @test wb_safe_dump_path("tmp/lorenz.png") == ""
    @test wb_safe_dump_path("/tmp/a b.png") == ""
    @test wb_safe_dump_path("/tmp/a;rm.png") == ""
    @test wb_safe_dump_path("") == ""
    @test wb_worker_project(true) == "examples/shm_worker_env"
    @test wb_worker_project(false) == "."

    @test wb_resolve_sim(Int32(0), false) == Int32(0)
    @test wb_resolve_sim(Int32(0), true) == Int32(0)
    @test wb_resolve_sim(Int32(1), false) == Int32(-1)
    @test wb_resolve_sim(Int32(1), true) == Int32(1)
    @test wb_resolve_sim(Int32(2), true) == Int32(2)
    @test wb_resolve_sim(Int32(3), true) == Int32(3)
    @test wb_resolve_sim(Int32(3), false) == Int32(-1)
    @test wb_resolve_sim(Int32(-1), true) == Int32(-1)
    @test wb_resolve_sim(Int32(4), true) == Int32(-1)
    @test wb_resolve_sim(Int32(9), false) == Int32(-1)

    @test wb_sim_from_f64(0.0) == Int32(0)
    @test wb_sim_from_f64(1.0) == Int32(1)
    @test wb_sim_from_f64(2.4) == Int32(2)
    @test wb_sim_from_f64(3.5) == Int32(4)
    @test wb_sim_from_f64(NaN) == Int32(-1)
    @test wb_sim_from_f64(Inf) == Int32(-1)
    @test wb_sim_from_f64(1.0e9) == Int32(-1)
    # Outside Int, `round` throws if the hi/lo guards are gone. A caught
    # exception must fail the assert, not the testset.
    r_hi = try wb_sim_from_f64(1.0e20) catch e; e end
    @test r_hi == Int32(-1)
    r_lo = try wb_sim_from_f64(-1.0e20) catch e; e end
    @test r_lo == Int32(-1)
    @test wb_sim_from_f64(typemax(Float64)) == Int32(-1)
    @test wb_sim_from_f64(typemin(Float64)) == Int32(-1)
    @test wb_sim_from_f64(128.5) == Int32(128)
    @test wb_sim_from_f64(-128.5) == Int32(-128)
    @test wb_sim_from_f64(128.6) == Int32(-1)

    for sim in Int32(0):Int32(3), slot in Int32(1):Int32(3)
        lo, hi, def = wb_ui_knob(sim, slot)
        idx = wb_param_index(sim, slot)
        @test idx != 0
        @test abs(Float64(lo) - WB_LO[idx]) < 1.0e-5
        @test abs(Float64(hi) - WB_HI[idx]) < 1.0e-5
        @test abs(Float64(def) - WB_DEF[idx]) < 1.0e-5
        @test wb_clamp_param(sim, slot, WB_HI[idx] + 10.0) == WB_HI[idx]
        @test wb_clamp_param(sim, slot, WB_LO[idx] - 10.0) == WB_LO[idx]
        mid = (WB_LO[idx] + WB_HI[idx]) * 0.5
        @test wb_clamp_param(sim, slot, mid) == mid
    end
    @test wb_clamp_param(Int32(-1), Int32(1), 100.0) == 100.0
    @test wb_clamp_param(Int32(0), Int32(0), 100.0) == 100.0
    @test wb_clamp_param(Int32(0), Int32(4), 42.0) == 42.0
    @test wb_clamp_param(Int32(4), Int32(1), 7.0) == 7.0
    @test wb_clamp_param(Int32(9), Int32(2), -4.0) == -4.0
    @test wb_param_index(WB_SIM_WAVE, Int32(1)) == 1
    @test wb_param_index(WB_SIM_LORENZ, Int32(2)) == 5
    @test wb_param_index(WB_SIM_GS, Int32(3)) == 9
    @test wb_param_index(WB_SIM_SPECTRUM, Int32(1)) == 10
    @test wb_param_index(Int32(2), Int32(0)) == 0
    @test wb_dump_after(WB_SIM_WAVE) == Int64(8)
    @test wb_dump_after(WB_SIM_LORENZ) == Int64(300)
    @test wb_dump_after(WB_SIM_GS) == Int64(200)
    @test wb_dump_after(WB_SIM_SPECTRUM) == Int64(128)
    @test WB_LORENZ_BURN == 12000
    @test WB_GS_BURN == 32000

    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 64, tex_w = 32, tex_h = 32, log_cap_bytes = 2048, cmd_ring_cap = 32)
    host, bridge = shm_create_inmemory(spec)
    st = wb_new_state()
    @test st.sim == WB_SIM_WAVE
    @test !st.lz_burned
    @test !st.gs_burned
    st.lz_burned = true
    st.gs_burned = true
    wb_clear_visual!(st)
    @test !st.lz_burned
    @test !st.gs_burned
    @test wb_handle_cmd!(st, bridge, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(4), arg_f64 = 1.0); allow_load = false) == :sim_same
    @test st.sim == WB_SIM_WAVE
    @test st.warned_heavy
    @test wb_handle_cmd!(st, bridge, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(4), arg_f64 = 0.0); allow_load = false) == :sim_same
    @test wb_handle_cmd!(st, bridge, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(1), arg_f64 = 7.25); allow_load = false) == :param
    @test st.freq == 7.25
    @test wb_handle_cmd!(st, bridge, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(1), arg_f64 = 100.0); allow_load = false) == :param
    @test st.freq == 12.0
    @test wb_handle_cmd!(st, bridge, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(2), arg_f64 = -1.0); allow_load = false) == :param
    @test st.damping == 0.0
    @test wb_handle_cmd!(st, bridge, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(9), arg_f64 = 1.0); allow_load = false) == :ignore

    # Heavy package is pretended present. The real selector must apply defaults,
    # clear the previous picture, reset the step counter, and log the switch.
    st2 = wb_new_state()
    st2.de_mod = Main
    st2.step_i = Int64(40)
    st2.sim_t = 3.5
    st2.lz_burned = true
    st2.dens = Float64[1.0, 2.0]
    st2.freq = 1.0
    st2.dumped = true
    got = wb_select_sim!(st2, bridge, WB_SIM_LORENZ; allow_load = true)
    @test got == WB_SIM_LORENZ
    @test st2.sim == WB_SIM_LORENZ
    @test st2.step_i == Int64(0)
    @test st2.sim_t == 0.0
    @test !st2.dumped
    @test !st2.lz_burned
    @test isempty(st2.dens)
    @test st2.freq == 10.0
    @test st2.damping == 28.0
    @test abs(st2.amp - 2.667) < 1.0e-9
    switched = false
    lb_sel = LogBuffer(32)
    shm_drain_logs!(host, lb_sel)
    for i in 1:log_line_count(lb_sel)
        occursin("Switched to Lorenz", log_get_line(lb_sel, i)) && (switched = true)
    end
    @test switched
    st2.step_i = Int64(7)
    @test wb_select_sim!(st2, bridge, WB_SIM_LORENZ; allow_load = true) == WB_SIM_LORENZ
    @test st2.step_i == Int64(7)
    @test wb_assign_knob!(st2, Int32(2), 100.0)
    @test st2.damping == 48.0
    @test st2.freq == 10.0

    energy = wb_step_wave!(st, bridge)
    shm_writer_set_meta!(bridge, st.sim_t, Int64(1), Int32(64), Int32(1))
    wb_write_scalars!(bridge, st, energy, 60.0, 1.0)
    shm_publish!(bridge)
    @test shm_acquire!(host)
    @test any(p -> (p & 0x00ffffff) != 0x00000000, shm_reader_texture(host).pixels)
    y1 = shm_reader_ys(host, 1)
    y2 = shm_reader_ys(host, 2)
    @test maximum(y1) - minimum(y1) > 0.05
    @test maximum(y2) - minimum(y2) > 0.05
    @test energy > 0.0
    @test shm_reader_scalars(host)[1] == 12.0
    @test shm_reader_scalars(host)[8] == 0.0

    # Without the worker env loaded, Lorenz and the spectrum refuse to step.
    st.de_mod = nothing
    st.fftw_mod = nothing
    st.sim = WB_SIM_LORENZ
    @test isnan(wb_step_lorenz!(st, bridge))
    st.sim = WB_SIM_SPECTRUM
    @test isnan(wb_step_spectrum!(st, bridge))
    st.sim = WB_SIM_GS
    @test isnan(wb_step_gs!(st, bridge))

    # A failed heavy step returns to the wave, restores wave knobs, and says so.
    st.sim = WB_SIM_LORENZ
    st.de_mod = Main
    st.freq = 10.0
    st.damping = 28.0
    st.amp = 2.667
    energy_fb = wb_step_active!(st, bridge)
    @test st.sim == WB_SIM_WAVE
    @test st.freq == 2.5
    @test st.damping == 0.08
    @test st.amp == 1.0
    @test isfinite(energy_fb)
    fell_back = false
    saw_lz_err = false
    lb_fb = LogBuffer(32)
    shm_drain_logs!(host, lb_fb)
    for i in 1:log_line_count(lb_fb)
        line = log_get_line(lb_fb, i)
        occursin("failed a step. Returning to the wave.", line) && (fell_back = true)
        occursin("Lorenz error:", line) && (saw_lz_err = true)
    end
    @test fell_back
    @test saw_lz_err

    st.sim = WB_SIM_GS
    st.de_mod = Main
    wb_step_active!(st, bridge)
    saw_gs_err = false
    lb_gs = LogBuffer(32)
    shm_drain_logs!(host, lb_gs)
    for i in 1:log_line_count(lb_gs)
        occursin("Gray-Scott error:", log_get_line(lb_gs, i)) && (saw_gs_err = true)
    end
    @test saw_gs_err

    st.sim = WB_SIM_SPECTRUM
    st.fftw_mod = Main
    wb_step_active!(st, bridge)
    saw_sp_err = false
    lb_sp = LogBuffer(32)
    shm_drain_logs!(host, lb_sp)
    for i in 1:log_line_count(lb_sp)
        occursin("Spectrum error:", log_get_line(lb_sp, i)) && (saw_sp_err = true)
    end
    @test saw_sp_err

    shm_close!(bridge)
    shm_close!(host)
end

@testset "Shm worker env Strata compat" begin
    root = TOML.parsefile(joinpath(@__DIR__, "..", "Project.toml"))
    env = TOML.parsefile(joinpath(@__DIR__, "..", "examples", "shm_worker_env", "Project.toml"))
    ver = VersionNumber(root["version"])
    spec = semver_spec(env["compat"]["Strata"])
    @test ver in spec
    @test env["compat"]["DifferentialEquations"] == "7, 8"
    de_spec = semver_spec(env["compat"]["DifferentialEquations"])
    @test VersionNumber("7.0.0") in de_spec
    @test VersionNumber("8.0.0") in de_spec
    @test !(VersionNumber("6.9.0") in de_spec)
    @test !(VersionNumber("9.0.0") in de_spec)
    @test env["deps"]["OrdinaryDiffEqLowOrderRK"] == "1344f307-1e59-4825-a18e-ace9aa3fa4c6"
    @test env["compat"]["OrdinaryDiffEqLowOrderRK"] == "1.11, 2"
    rk_spec = semver_spec(env["compat"]["OrdinaryDiffEqLowOrderRK"])
    @test VersionNumber("1.13.0") in rk_spec
    @test VersionNumber("2.2.6") in rk_spec
    @test !(VersionNumber("1.10.0") in rk_spec)
    @test !(VersionNumber("3.0.0") in rk_spec)
end

@testset "Shm worker env FFTW license note" begin
    root = normpath(joinpath(@__DIR__, ".."))
    guide = read(joinpath(root, "docs", "src", "guides", "aot_and_shm_bridge.md"), String)
    readme = read(joinpath(root, "examples", "shm_worker_env", "README.md"), String)
    @test occursin("libfftw", guide)
    @test occursin("GPL", guide)
    @test occursin("Apache-2.0", guide)
    @test occursin("examples/shm_worker_env", guide)
    @test occursin("libfftw", readme)
    @test occursin("GPL", readme)
    @test occursin("Apache-2.0", readme)
    @test occursin("optional example environment", readme)
end

@testset "Shm workbench sim command delivery" begin
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 8, tex_h = 8, log_cap_bytes = 1024, cmd_ring_cap = 8)
    host, worker = shm_create_inmemory(spec)
    app = ShmWorkbenchAppState(host; owns_host = false)
    for _ in 1:8
        @test shm_send_cmd!(host, ShmCommand(SHM_CMD_ACTION))
    end
    @test !shm_send_cmd!(host, ShmCommand(SHM_CMD_ACTION))
    wb_apply_ui_sim!(app, Int32(1))
    @test app.sim_pending
    wb_flush_sim_cmds!(app)
    @test app.sim_pending
    @test app.sim == Int32(1)
    @test !app.sim_await
    while shm_poll_cmd!(worker)[1]
    end
    wb_flush_sim_cmds!(app)
    @test !app.sim_pending
    @test app.sim_await
    @test app.sim_sent_frame == app.frames_received
    saw = false
    while true
        ok, cmd = shm_poll_cmd!(worker)
        ok || break
        cmd.kind == SHM_CMD_SET_PARAM && cmd.param_id == Int32(4) && cmd.arg_f64 == 1.0 && (saw = true)
    end
    @test saw

    shm_close!(host)
    wb_apply_ui_sim!(app, Int32(3))
    @test app.sim_pending
    wb_flush_sim_cmds!(app)
    @test app.sim_pending
    @test app.sim == Int32(3)
    shm_close!(worker)
end

@testset "Shm workbench follows the worker sim" begin
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 8, tex_h = 8, log_cap_bytes = 1024, cmd_ring_cap = 16)
    host, worker = shm_create_inmemory(spec)
    app = ShmWorkbenchAppState(host; owns_host = false)
    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(4096)
    shm_worker_heartbeat!(worker, SHM_STATUS_READY)
    shm_writer_scalars(worker)[8] = 0.0
    shm_writer_set_meta!(worker, 0.0, Int64(1), Int32(32), Int32(1))
    shm_publish!(worker)
    step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
    @test app.frames_received == Int64(1)

    wb_apply_ui_sim!(app, Int32(1))
    wb_flush_sim_cmds!(app)
    @test !app.sim_pending
    @test app.sim_await
    # No newer worker frame yet: keep the optimistic dropdown.
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test app.sim == Int32(1)

    sent0 = app.sim_sent_frame
    # The first acquired frame after the send can still carry the old sim.
    shm_writer_scalars(worker)[8] = 0.0
    shm_publish!(worker)
    step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test app.frames_received == sent0 + Int64(1)
    @test app.sim == Int32(1)
    @test app.freq == 10.0f0
    @test app.damping == 28.0f0
    @test app.sim_await
    @test !occursin("examples/shm_worker_env", app.status_msg)

    # The second acquired frame is the worker's answer: still the wave.
    shm_writer_scalars(worker)[8] = 0.0
    shm_publish!(worker)
    step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test app.frames_received == sent0 + Int64(2)
    @test app.sim == Int32(0)
    @test app.freq == 2.5f0
    @test app.damping == 0.08f0
    @test app.amplitude == 1.0f0
    @test !app.sim_pending
    @test app.sim_await
    # A wave answer with no missing-env log is not the instantiate hint.
    # An empty fallback status must not clear the message that was already there.
    @test app.status_msg == "Waiting for stock-Julia worker..."
    @test !occursin("examples/shm_worker_env", app.status_msg)
    # The refused switch's Lorenz knobs must be replaced by the wave defaults.
    saw_sim = false
    saw_freq = false
    saw_damp = false
    saw_amp = false
    while true
        ok_k, cmd_k = shm_poll_cmd!(worker)
        ok_k || break
        cmd_k.kind == SHM_CMD_SET_PARAM || continue
        if cmd_k.param_id == Int32(4)
            saw_sim = cmd_k.arg_f64 == 0.0
        elseif cmd_k.param_id == Int32(1)
            saw_freq = cmd_k.arg_f64 == Float64(2.5f0)
        elseif cmd_k.param_id == Int32(2)
            saw_damp = cmd_k.arg_f64 == Float64(0.08f0)
        elseif cmd_k.param_id == Int32(3)
            saw_amp = cmd_k.arg_f64 == Float64(1.0f0)
        end
    end
    @test saw_sim && saw_freq && saw_damp && saw_amp

    # Two frames of the requested sim clear the wait and keep the dropdown.
    wb_apply_ui_sim!(app, Int32(1))
    wb_flush_sim_cmds!(app)
    @test app.sim_await
    sent1 = app.sim_sent_frame
    shm_writer_scalars(worker)[8] = 1.0
    shm_publish!(worker)
    step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test app.sim == Int32(1)
    @test app.freq == 10.0f0
    @test app.frames_received == sent1 + Int64(1)
    shm_writer_scalars(worker)[8] = 1.0
    shm_publish!(worker)
    step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test app.sim == Int32(1)
    @test app.freq == 10.0f0
    @test !app.sim_await
    @test app.frames_received == sent1 + Int64(2)

    # A later worker-side fallback to the wave updates the dropdown.
    shm_writer_scalars(worker)[8] = 0.0
    shm_publish!(worker)
    step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test app.sim == Int32(0)
    @test app.freq == 2.5f0
    @test app.damping == 0.08f0
    @test app.amplitude == 1.0f0
    @test !app.sim_pending
    @test app.sim_await
    @test !occursin("examples/shm_worker_env", app.status_msg)

    # A command still sitting in a full ring must not be snapped away.
    for _ in 1:16
        shm_send_cmd!(host, ShmCommand(SHM_CMD_ACTION))
    end
    wb_apply_ui_sim!(app, Int32(2))
    wb_flush_sim_cmds!(app)
    @test app.sim_pending
    shm_writer_scalars(worker)[8] = 0.0
    shm_publish!(worker)
    step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
    build_shm_workbench_frame!(list, app, ui, 1360.0f0, 840.0f0)
    @test app.sim == Int32(2)
    @test app.sim_pending

    shm_close!(worker)
    shm_close!(host)
end

@testset "Shm workbench heavy sim answer keeps status clear" begin
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 8, tex_h = 8, log_cap_bytes = 1024, cmd_ring_cap = 16)
    host, worker = shm_create_inmemory(spec)
    app = ShmWorkbenchAppState(host; owns_host = false)
    input = InputState()
    # Lorenz request, Gray-Scott answer, then the swap. Neither is a wave fallback.
    for (requested, answered) in ((Int32(1), Int32(2)), (Int32(2), Int32(1)))
        wb_apply_ui_sim!(app, requested)
        wb_flush_sim_cmds!(app)
        @test app.sim == requested
        @test !occursin("examples/shm_worker_env", app.status_msg)
        shm_writer_scalars(worker)[8] = Float64(answered)
        shm_writer_set_meta!(worker, 0.0, Int64(1), Int32(32), Int32(1))
        shm_publish!(worker)
        step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
        wb_reconcile_worker_sim!(app)
        @test app.sim == requested
        @test !occursin("examples/shm_worker_env", app.status_msg)
        shm_writer_scalars(worker)[8] = Float64(answered)
        shm_publish!(worker)
        step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
        wb_reconcile_worker_sim!(app)
        @test app.sim == answered
        @test !occursin("examples/shm_worker_env", app.status_msg)
    end

    # Failure and install lines are in the log. A heavy answer is not a wave fallback.
    while shm_poll_cmd!(worker)[1]
    end
    wb_apply_ui_sim!(app, Int32(1))
    wb_flush_sim_cmds!(app)
    @test !app.sim_pending
    app.status_msg = "held-heavy"
    @test shm_push_log!(worker, "Lorenz error: UndefVarError: RK4 not defined")
    @test shm_push_log!(worker, WB_UI_NEED_ENV)
    @test shm_push_log!(worker, "Sim Lorenz failed a step. Returning to the wave.")
    for _ in 1:2
        while shm_poll_cmd!(worker)[1]
        end
        shm_writer_scalars(worker)[8] = 2.0
        shm_writer_set_meta!(worker, 0.0, Int64(1), Int32(32), Int32(1))
        shm_publish!(worker)
        step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
        wb_reconcile_worker_sim!(app)
    end
    @test app.sim == Int32(2)
    @test app.status_msg == "held-heavy"
    @test !occursin("failed a step:", app.status_msg)
    @test app.status_msg != WB_UI_NEED_ENV
    shm_close!(worker)
    shm_close!(host)
end

# DifferentialEquations 8 keeps Tsit5 and does not define RK4 or Euler.
module WBDE8Call
    struct Prob end
    mutable struct Integ
        alg::Any
        u::Vector{Float64}
        t::Float64
    end
    function ODEProblem(rhs, u0, tspan, p)
        return Prob()
    end
    function init(prob, alg; dt, adaptive, save_everystep, save_on)
        return Integ(alg, Float64[1.0, 1.0, 1.0], 0.0)
    end
    function step!(integ)
        integ.t += 0.01
        return nothing
    end
end

module WBLowRK
    struct RK4 end
    struct Euler end
end

# Both packages define the names, with different objects: the low-order package must win.
module WBDEBoth
    struct RK4 end
    struct Euler end
end
module WBRKBoth
    struct RK4 end
    struct Euler end
end

@testset "Shm worker loads RK4 and Euler from the low-order package" begin
    @test !isdefined(WBDE8Call, :RK4)
    @test !isdefined(WBDE8Call, :Euler)
    @test isdefined(WBLowRK, :RK4)
    @test isdefined(WBLowRK, :Euler)
    st = wb_new_state()
    st.de_mod = WBDE8Call
    st.rk_mod = WBLowRK
    @test (try wb_de_solver(st.de_mod, st.rk_mod, :RK4) === WBLowRK.RK4 catch; false end)
    @test (try wb_de_solver(st.de_mod, st.rk_mod, :Euler) === WBLowRK.Euler catch; false end)
    @test (try wb_ensure_lorenz!(st) catch; false end)
    @test (try st.lz_integ.alg isa WBLowRK.RK4 catch; false end)
    @test (try wb_ensure_gs!(st, 8) catch; false end)
    @test (try st.gs_integ.alg isa WBLowRK.Euler catch; false end)
    bare = wb_new_state()
    bare.de_mod = WBDE8Call
    @test_throws UndefVarError wb_de_solver(bare.de_mod, bare.rk_mod, :RK4)
    @test_throws UndefVarError wb_de_solver(bare.de_mod, bare.rk_mod, :Euler)
    # Precedence: the low-order package wins when both define the name. DE alone still works.
    @test wb_de_solver(WBDEBoth, WBRKBoth, :RK4) === WBRKBoth.RK4
    @test wb_de_solver(WBDEBoth, WBRKBoth, :Euler) === WBRKBoth.Euler
    @test wb_de_solver(WBDEBoth, nothing, :RK4) === WBDEBoth.RK4
    @test wb_de_solver(WBDEBoth, WBLowRK, :RK4) === WBLowRK.RK4
end

@testset "Shm workbench wave fallback status matches the worker log" begin
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 8, tex_h = 8, log_cap_bytes = 4096, cmd_ring_cap = 16)
    host, worker = shm_create_inmemory(spec)
    app = ShmWorkbenchAppState(host; owns_host = false)
    input = InputState()

    function answer_wave!(app, worker, input)
        while shm_poll_cmd!(worker)[1]
        end
        shm_writer_scalars(worker)[8] = 0.0
        shm_writer_set_meta!(worker, 0.0, Int64(1), Int32(32), Int32(1))
        shm_publish!(worker)
        step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
        wb_reconcile_worker_sim!(app)
        return nothing
    end

    # An empty log has no failure and no install line, so there is nothing to say.
    @test wb_wave_fallback_status(LogBuffer(16), app.sim_opts, Int32(1)) == ""
    @test wb_wave_fallback_status(LogBuffer(16), app.sim_opts, Int32(3)) == ""

    # Empty log: nothing to quote, so the status stays empty.
    clear_log!(app.log_buf)
    wb_apply_ui_sim!(app, Int32(1))
    wb_flush_sim_cmds!(app)
    app.status_msg = ""
    answer_wave!(app, worker, input)
    answer_wave!(app, worker, input)
    @test app.sim == Int32(0)
    @test app.status_msg == ""

    wb_apply_ui_sim!(app, Int32(1))
    wb_flush_sim_cmds!(app)
    @test shm_push_log!(worker, WB_UI_NEED_ENV)
    answer_wave!(app, worker, input)
    @test app.sim == Int32(1)
    @test !occursin("examples/shm_worker_env", app.status_msg)
    answer_wave!(app, worker, input)
    @test app.sim == Int32(0)
    @test app.status_msg == WB_UI_NEED_ENV

    # The instantiate line is still in the log. A later step failure must replace it.
    for (sim, err_line, fail_line, snippet) in (
        (Int32(1), "Lorenz error: UndefVarError: RK4 not defined", "Sim Lorenz failed a step. Returning to the wave.", "RK4 not defined"),
        (Int32(2), "Gray-Scott error: UndefVarError: Euler not defined", "Sim Gray-Scott failed a step. Returning to the wave.", "Euler not defined"),
        (Int32(3), "Spectrum error: plan_rfft missing", "Sim Spectrum failed a step. Returning to the wave.", "plan_rfft missing"),
    )
        wb_apply_ui_sim!(app, sim)
        wb_flush_sim_cmds!(app)
        @test shm_push_log!(worker, err_line)
        @test shm_push_log!(worker, fail_line)
        answer_wave!(app, worker, input)
        @test app.sim == sim
        answer_wave!(app, worker, input)
        @test app.sim == Int32(0)
        @test occursin("failed a step:", app.status_msg)
        @test occursin(snippet, app.status_msg)
        @test occursin("Returning to the wave.", app.status_msg)
        @test !occursin("examples/shm_worker_env", app.status_msg)
        @test !occursin("Instantiate", app.status_msg)
    end

    # The install line sits between the error and the failure. The status keeps the error.
    wb_apply_ui_sim!(app, Int32(1))
    wb_flush_sim_cmds!(app)
    @test shm_push_log!(worker, "Lorenz error: UndefVarError: RK4 not defined")
    @test shm_push_log!(worker, WB_UI_NEED_ENV)
    @test shm_push_log!(worker, "Sim Lorenz failed a step. Returning to the wave.")
    answer_wave!(app, worker, input)
    answer_wave!(app, worker, input)
    @test app.sim == Int32(0)
    @test app.status_msg == "Lorenz failed a step: UndefVarError: RK4 not defined. Returning to the wave."
    @test !occursin("Instantiate", app.status_msg)
    @test !occursin("examples/shm_worker_env", app.status_msg)

    # A failure sentence with no error snip still must not show the install hint.
    wb_apply_ui_sim!(app, Int32(1))
    wb_flush_sim_cmds!(app)
    @test shm_push_log!(worker, "Sim Lorenz failed a step. Returning to the wave.")
    answer_wave!(app, worker, input)
    answer_wave!(app, worker, input)
    @test app.sim == Int32(0)
    @test app.status_msg == "Lorenz failed a step: step failed. Returning to the wave."
    @test !occursin("examples/shm_worker_env", app.status_msg)

    # The failure and the install line are both in the log.
    # Staying on the wave must not repaint the status.
    wb_apply_ui_sim!(app, Int32(0))
    wb_flush_sim_cmds!(app)
    app.status_msg = "held-on-wave"
    @test shm_push_log!(worker, "Lorenz error: UndefVarError: RK4 not defined")
    @test shm_push_log!(worker, WB_UI_NEED_ENV)
    @test shm_push_log!(worker, "Sim Lorenz failed a step. Returning to the wave.")
    answer_wave!(app, worker, input)
    answer_wave!(app, worker, input)
    @test app.sim == Int32(0)
    @test app.status_msg == "held-on-wave"
    @test !occursin("failed a step:", app.status_msg)
    @test app.status_msg != WB_UI_NEED_ENV

    # A different heavy sim is not a wave fallback either.
    wb_apply_ui_sim!(app, Int32(1))
    wb_flush_sim_cmds!(app)
    app.status_msg = "held-heavy"
    function answer_sim!(app, worker, input, sim::Int32)
        while shm_poll_cmd!(worker)[1]
        end
        shm_writer_scalars(worker)[8] = Float64(sim)
        shm_writer_set_meta!(worker, 0.0, Int64(1), Int32(32), Int32(1))
        shm_publish!(worker)
        step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
        wb_reconcile_worker_sim!(app)
        return nothing
    end
    answer_sim!(app, worker, input, Int32(2))
    answer_sim!(app, worker, input, Int32(2))
    @test app.sim == Int32(2)
    @test app.status_msg == "held-heavy"
    @test !occursin("failed a step:", app.status_msg)
    @test app.status_msg != WB_UI_NEED_ENV

    # The real wave fallback still names the failure.
    wb_apply_ui_sim!(app, Int32(1))
    wb_flush_sim_cmds!(app)
    @test shm_push_log!(worker, "Lorenz error: UndefVarError: RK4 not defined")
    @test shm_push_log!(worker, "Sim Lorenz failed a step. Returning to the wave.")
    answer_wave!(app, worker, input)
    answer_wave!(app, worker, input)
    @test app.sim == Int32(0)
    @test app.status_msg == "Lorenz failed a step: UndefVarError: RK4 not defined. Returning to the wave."
    @test !occursin("Instantiate", app.status_msg)

    shm_close!(worker)
    shm_close!(host)
end

@testset "Shm workbench status window ignores an old failure" begin
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 8, tex_h = 8, log_cap_bytes = 4096, cmd_ring_cap = 16)
    host, worker = shm_create_inmemory(spec)
    app = ShmWorkbenchAppState(host; owns_host = false)
    input = InputState()
    @test shm_push_log!(worker, "Lorenz error: UndefVarError: RK4 not defined")
    @test shm_push_log!(worker, "Sim Lorenz failed a step. Returning to the wave.")
    for i in 1:12
        @test shm_push_log!(worker, "worker tick $i")
    end
    wb_apply_ui_sim!(app, Int32(1))
    wb_flush_sim_cmds!(app)
    for _ in 1:2
        while shm_poll_cmd!(worker)[1]
        end
        shm_writer_scalars(worker)[8] = 0.0
        shm_writer_set_meta!(worker, 0.0, Int64(1), Int32(32), Int32(1))
        shm_publish!(worker)
        step_shm_workbench!(app, input, 0.016f0, 1360.0f0, 840.0f0)
        wb_reconcile_worker_sim!(app)
    end
    @test app.sim == Int32(0)
    @test app.status_msg == "Waiting for stock-Julia worker..."
    @test !occursin("failed a step:", app.status_msg)
    shm_close!(worker)
    shm_close!(host)
end

@testset "Shm worker stays on the wave when low-order RK is missing" begin
    # No worker-env Manifest. A stub loads DifferentialEquations and refuses
    # OrdinaryDiffEqLowOrderRK, which is the only path that hits the rk guard.
    # STRATA_SHM_WORKER_SRC is set only for mutation runs.
    worker_src = get(ENV, "STRATA_SHM_WORKER_SRC", abspath(joinpath(@__DIR__, "..", "examples", "shm_worker.jl")))
    code = """
    include($(repr(worker_src)))
    module StubDE end
    # Same signatures as the worker so these replace the included methods.
    # An untyped method would not override `_wb_require_pkg!(::ShmBridge, ::String)`.
    function _wb_env_on_path!()::Bool
        return true
    end
    function _wb_require_pkg!(::ShmBridge, name::String)::Any
        return name == "DifferentialEquations" ? StubDE : nothing
    end
    function _wb_probe_missing_rk()
        load_false = false
        de_unset = false
        rk_unset = false
        select_wave = false
        log_has_hint = false
        script_error = ""
        try
            st = wb_new_state()
            spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 8, tex_h = 8, log_cap_bytes = 8192, cmd_ring_cap = 8)
            host, bridge = shm_create_inmemory(spec)
            loaded = wb_load_de!(st, bridge)
            load_false = loaded == false
            # The package handle lives in de_mod. There is no st.de field.
            de_unset = st.de_mod === nothing
            rk_unset = st.rk_mod === nothing
            chosen = wb_select_sim!(st, bridge, WB_SIM_LORENZ)
            select_wave = chosen == WB_SIM_WAVE
            lb = LogBuffer(128)
            shm_drain_logs!(host, lb)
            hint = false
            for i in 1:log_line_count(lb)
                if occursin("examples/shm_worker_env", log_get_line(lb, i))
                    hint = true
                end
            end
            log_has_hint = hint
        catch e
            buf = IOBuffer()
            showerror(buf, e)
            script_error = String(take!(buf))
        end
        println("load_false=", load_false)
        println("de_unset=", de_unset)
        println("rk_unset=", rk_unset)
        println("select_wave=", select_wave)
        println("log_has_hint=", log_has_hint)
        isempty(script_error) || println("script_error=", script_error)
        return nothing
    end
    _wb_probe_missing_rk()
    """
    # Repo root, absolute. Pkg.test runs this file with cwd test/, so `--project=.`
    # would be the Test-only project and `using Strata` would fail in the child.
    cmd = `$(Base.julia_cmd()) --startup-file=no --project=$(abspath(joinpath(@__DIR__, ".."))) -e $code`
    out = IOBuffer()
    err = IOBuffer()
    # Child includes the stock worker, which imports LinearAlgebra from stdlib.
    p = _wb_stdlib_env() do
        run(pipeline(ignorestatus(cmd); stdout=out, stderr=err))
    end
    s = String(take!(out))
    se = String(take!(err))
    @info "shm worker missing low-order RK" stdout=s stderr=se
    @test success(p)
    @test occursin("load_false=true", s)
    @test occursin("de_unset=true", s)
    @test occursin("rk_unset=true", s)
    @test occursin("select_wave=true", s)
    @test occursin("log_has_hint=true", s)
    @test !occursin("script_error=", s)
end

@testset "Shm worker solvers step on the instantiated env" begin
    env = abspath(joinpath(@__DIR__, "..", "examples", "shm_worker_env"))
    manifest = joinpath(env, "Manifest.toml")
    if !isfile(manifest)
        @test_skip "examples/shm_worker_env is not instantiated"
    elseif !occursin("OrdinaryDiffEqLowOrderRK", read(manifest, String))
        @test_skip "examples/shm_worker_env Manifest has no OrdinaryDiffEqLowOrderRK; instantiate the env"
    else
        # STRATA_SHM_WORKER_SRC is set only for mutation runs.
        # The scratch worker must sit beside shm_worker_env so wb_load_de! finds the Manifest.
        worker_src = get(ENV, "STRATA_SHM_WORKER_SRC", abspath(joinpath(@__DIR__, "..", "examples", "shm_worker.jl")))
        code = """
        include($(repr(worker_src)))
        using OrdinaryDiffEqLowOrderRK
        function _wb_probe_solvers()
            rk_mod_ok = false
            lorenz_steps_ok = false
            gs_steps_ok = false
            lorenz_alg_ok = false
            gs_alg_ok = false
            log_clean = false
            script_error = ""
            try
                st = wb_new_state()
                if st.de_mod !== nothing || st.rk_mod !== nothing
                    script_error = "mods were preset"
                else
                    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 8, tex_h = 8, log_cap_bytes = 8192, cmd_ring_cap = 8)
                    host, bridge = shm_create_inmemory(spec)
                    sel = wb_select_sim!(st, bridge, WB_SIM_LORENZ)
                    rk_mod_ok = sel == WB_SIM_LORENZ && st.rk_mod === OrdinaryDiffEqLowOrderRK
                    if rk_mod_ok
                        lok = true
                        for _ in 1:2
                            energy = Base.invokelatest(wb_step_active!, st, bridge)
                            lok = lok && isfinite(energy) && st.sim == WB_SIM_LORENZ
                        end
                        lok = lok && st.lz_integ !== nothing && all(isfinite, st.lz_integ.u)
                        lorenz_steps_ok = lok
                        lorenz_alg_ok = st.lz_integ !== nothing && st.lz_integ.alg isa OrdinaryDiffEqLowOrderRK.RK4
                        selg = wb_select_sim!(st, bridge, WB_SIM_GS)
                        if selg == WB_SIM_GS
                            gok = true
                            for _ in 1:2
                                energy = Base.invokelatest(wb_step_active!, st, bridge)
                                gok = gok && isfinite(energy) && st.sim == WB_SIM_GS
                            end
                            gok = gok && st.gs_integ !== nothing && all(isfinite, st.gs_integ.u)
                            gs_steps_ok = gok
                            gs_alg_ok = st.gs_integ !== nothing && st.gs_integ.alg isa OrdinaryDiffEqLowOrderRK.Euler
                        end
                        lb = LogBuffer(128)
                        shm_drain_logs!(host, lb)
                        log_clean = true
                        for i in 1:log_line_count(lb)
                            line = log_get_line(lb, i)
                            if occursin("error:", line) || occursin("failed a step", line)
                                log_clean = false
                            end
                        end
                    end
                    if st.de_mod !== nothing
                        println("de-version ", pkgversion(st.de_mod))
                    end
                    if st.rk_mod !== nothing
                        println("low-version ", pkgversion(st.rk_mod))
                    end
                end
            catch e
                buf = IOBuffer()
                showerror(buf, e)
                script_error = String(take!(buf))
            end
            println("rk_mod_ok=", rk_mod_ok)
            println("lorenz_steps_ok=", lorenz_steps_ok)
            println("gs_steps_ok=", gs_steps_ok)
            println("lorenz_alg_ok=", lorenz_alg_ok)
            println("gs_alg_ok=", gs_alg_ok)
            println("log_clean=", log_clean)
            isempty(script_error) || println("script_error=", script_error)
            return nothing
        end
        _wb_probe_solvers()
        """
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=$env -e $code`
        out = IOBuffer()
        err = IOBuffer()
        # Child includes the stock worker, which imports LinearAlgebra from stdlib.
        p = _wb_stdlib_env() do
            run(pipeline(ignorestatus(cmd); stdout=out, stderr=err))
        end
        s = String(take!(out))
        se = String(take!(err))
        @info "shm worker solver subprocess" stdout=s stderr=se
        @test success(p)
        @test occursin("rk_mod_ok=true", s)
        @test occursin("lorenz_steps_ok=true", s)
        @test occursin("gs_steps_ok=true", s)
        @test occursin("lorenz_alg_ok=true", s)
        @test occursin("gs_alg_ok=true", s)
        @test occursin("log_clean=true", s)
        @test !occursin("script_error=", s)
    end
end

function _wb_plot_cfg_same(a::PlotConfig, b::PlotConfig)::Bool
    # Struct == is not fieldwise for PlotConfig. Compare every field the constructor sets.
    for i in 1:fieldcount(PlotConfig)
        getfield(a, i) == getfield(b, i) || return false
    end
    return true
end

@testset "Shm workbench per-sim plot config" begin
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 8, tex_h = 8, log_cap_bytes = 1024, cmd_ring_cap = 8)
    host, _worker = shm_create_inmemory(spec)
    app = ShmWorkbenchAppState(host; owns_host = false)
    expected = PlotConfig[
        PlotConfig(; x_label = "x", y_label = "Amplitude", show_legend = true, show_grid = true),
        PlotConfig(; x_label = "x", y_label = "z / y", show_legend = true, show_grid = true, decimate = false),
        PlotConfig(; x_label = "x", y_label = "u / v", show_legend = true, show_grid = true),
        PlotConfig(; x_label = "frequency", y_label = "dB", show_legend = true, show_grid = true),
    ]
    @test _wb_plot_cfg_same(app.plot_cfg, expected[1])
    for sim in Int32(0):Int32(3)
        wb_apply_ui_sim!(app, sim; queue = false)
        @test app.sim == sim
        @test _wb_plot_cfg_same(app.plot_cfg, expected[Int(sim) + 1])
    end
    shm_close!(host)
end

@testset "Shm worker pure simulation pieces" begin
    st = wb_new_state()
    _wb_ensure_trail!(st, 3)
    _wb_trail_push!(st, 1.0, 2.0, 3.0)
    @test st.trail_n == 1
    @test st.trail_x[1] == 1.0 && st.trail_y[1] == 2.0 && st.trail_z[1] == 3.0
    @test st.trail_x[3] == 1.0
    _wb_trail_push!(st, 4.0, 5.0, 6.0)
    _wb_trail_push!(st, 7.0, 8.0, 9.0)
    _wb_trail_push!(st, 10.0, 11.0, 12.0)
    @test st.trail_n == 3
    @test st.trail_x == [4.0, 7.0, 10.0]
    @test st.trail_y == [5.0, 8.0, 11.0]
    @test st.trail_z == [6.0, 9.0, 12.0]
    empty_trail = wb_new_state()
    _wb_trail_push!(empty_trail, 1.0, 2.0, 3.0)
    @test empty_trail.trail_n == 0

    dens = zeros(Float64, 8 * 8)
    _wb_splat_xz!(dens, 8, 8, -22.0, 2.0)
    @test dens[(8 - 1) * 8 + 1] >= 1.0
    @test dens[(8 - 1) * 8 + 1] > dens[1]
    dens2 = zeros(Float64, 4)
    _wb_splat_xz!(dens2, 2, 2, 1.0e6, -1.0e6)
    @test sum(dens2) > 0.0
    dens_in = zeros(Float64, 8 * 8)
    _wb_splat_xz!(dens_in, 8, 8, 0.0, 20.0)
    @test dens_in[(5 - 1) * 8 + 5] == 1.0
    for dj in -1:1, di in -1:1
        (di == 0 && dj == 0) && continue
        @test dens_in[(5 + dj - 1) * 8 + (5 + di)] == 0.4
    end

    n = 8
    N = n * n
    u0 = fill(NaN, 2 * N)
    _wb_gs_seed!(u0, n)
    c = n ÷ 2
    @test u0[N + (c - 1) * n + c] == 0.25
    @test u0[N + 1] == 0.0
    @test isfinite(u0[1])
    @test u0[1] != 0.5

    u = ones(Float64, 2 * 9)
    u[10:18] .= 0.0
    u[5] = 0.5
    u[9 + 5] = 0.25
    du = zeros(Float64, 2 * 9)
    wb_gs_rhs!(du, u, Float64[3.0, 0.16, 0.08, 0.054, 0.062], 0.0)
    @test abs(du[5] - 0.31575) < 1.0e-12
    @test abs(du[9 + 5] - (-0.07775)) < 1.0e-12
    sentinel = ones(Float64, 4)
    wb_gs_rhs!(sentinel, ones(Float64, 4), Float64[1.0, 0.16, 0.08, 0.054, 0.062], 0.0)
    @test sentinel == ones(Float64, 4)

    du_l = zeros(Float64, 3)
    wb_lorenz_rhs!(du_l, [1.0, 2.0, 3.0], [10.0, 28.0, 8.0 / 3.0], 0.0)
    @test du_l[1] == 10.0
    @test du_l[2] == 23.0
    @test du_l[3] == -6.0

    sig_a = zeros(Float64, 8)
    sig_b = zeros(Float64, 8)
    _wb_fill_tone!(sig_a, 0.0, 12.0, 2.5, 0.0)
    _wb_fill_tone!(sig_b, 0.0, 12.0, 2.5, 2.0)
    @test sig_a[1] == 0.0
    @test sig_a != sig_b
    tt = 1.0 / 256.0
    tone = 12.0
    ratio = 2.5
    chirp = 0.35
    wobble = tone * (1.35 + 0.55 * sin((0.15 + chirp) * tt))
    expect = sin(2π * tone * tt) + 0.70 * sin(2π * tone * ratio * tt) + 0.45 * sin(2π * wobble * tt)
    sig_c = zeros(Float64, 8)
    _wb_fill_tone!(sig_c, 0.0, tone, ratio, chirp)
    @test abs(sig_c[2] - expect) < 1.0e-12
end

@testset "Shm worker exits when its parent pid is dead" begin
    parsed = _parse_worker_args(["--shm=/strata_parent", "--max-steps=0", "--parent-pid=42", "--dump=/tmp/x.png"])
    @test parsed[1] == "/strata_parent"
    @test parsed[2] == Int64(0)
    @test parsed[3] == "/tmp/x.png"
    @test parsed[4] == Int32(42)
    @test _parse_worker_args(["--parent-pid=nope"])[4] == Int32(0)

    dead = Int32(2_147_483_646)
    @test !Strata._shm_pid_alive(dead)
    @test wb_parent_expired(dead, Int64(0))
    @test !wb_parent_expired(dead, Int64(1))
    @test !wb_parent_expired(Int32(getpid()), Int64(0))
    @test !wb_parent_expired(Int32(0), Int64(0))

    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 8, tex_h = 8, log_cap_bytes = 2048, cmd_ring_cap = 8)
    shm_name = "/strata_wb_ppid_$(getpid())_$(time_ns())"
    host = shm_create(shm_name, spec)
    root = normpath(joinpath(@__DIR__, ".."))
    worker_script = joinpath(root, "examples", "shm_worker.jl")
    jcmd = Base.julia_cmd()
    jexe = jcmd.exec[1]
    flag_parts = String[]
    for a in jcmd.exec[2:end]
        (startswith(a, "--startup-file") || startswith(a, "--project")) && continue
        push!(flag_parts, a)
    end
    proc = _wb_stdlib_env() do
        run(`$jexe $flag_parts --startup-file=no --project=$root $worker_script --shm=$shm_name --parent-pid=$dead --max-steps=0`; wait = false)
    end
    try
        # `sleep` runs the libuv loop so the child exit is observed. A raw usleep does not.
        t0 = time()
        while process_running(proc) && (time() - t0) < 120.0
            sleep(0.05)
        end
        @test !process_running(proc)
        if !process_running(proc)
            wait(proc)
            @test success(proc)
        end
        @test shm_worker_status(host) == SHM_STATUS_STOPPED
        @test shm_reader_meta(host).step_count == Int64(0)
        lb = LogBuffer(32)
        shm_drain_logs!(host, lb)
        saw_gone = false
        for i in 1:log_line_count(lb)
            occursin("is gone. Worker exiting.", log_get_line(lb, i)) && (saw_gone = true)
        end
        @test saw_gone
    finally
        if process_running(proc)
            shm_send_cmd!(host, ShmCommand(SHM_CMD_SHUTDOWN))
            kill(proc, Base.SIGKILL)
            wait(proc)
        end
        shm_close!(host)
    end

    # A paused worker does not publish steps, so the parent check must not wait on step_i.
    # Freeze on a step that is not a multiple of the check period. A step-keyed
    # check then never runs, and the exit assert below fails every time.
    sleeper = run(`$jexe --startup-file=no -e "sleep(60)"`; wait = false)
    spid = Int32(getpid(sleeper))
    shm_pause = "/strata_wb_ppause_$(getpid())_$(time_ns())"
    host_pause = shm_create(shm_pause, spec)
    proc_pause = _wb_stdlib_env() do
        run(`$jexe $flag_parts --startup-file=no --project=$root $worker_script --shm=$shm_pause --parent-pid=$spid --max-steps=0`; wait = false)
    end
    try
        t_pause = time()
        stepped = false
        while (time() - t_pause) < 30.0
            shm_acquire!(host_pause)
            if shm_reader_meta(host_pause).step_count >= Int64(1)
                stepped = true
                break
            end
            sleep(0.05)
        end
        @test stepped
        off_boundary = false
        frozen = Int64(0)
        t_seek = time()
        while (time() - t_seek) < 20.0
            shm_send_cmd!(host_pause, ShmCommand(SHM_CMD_ACTION)) || break
            t_log = time()
            saw_pause = false
            while (time() - t_log) < 5.0
                lb_pause = LogBuffer(16)
                shm_drain_logs!(host_pause, lb_pause)
                for i in 1:log_line_count(lb_pause)
                    occursin("simulation paused", log_get_line(lb_pause, i)) && (saw_pause = true)
                end
                saw_pause && break
                sleep(0.05)
            end
            saw_pause || break
            shm_acquire!(host_pause)
            frozen = shm_reader_meta(host_pause).step_count
            if frozen % WB_PARENT_CHECK_EVERY != Int64(0)
                off_boundary = true
                break
            end
            shm_send_cmd!(host_pause, ShmCommand(SHM_CMD_ACTION)) || break
            t_log = time()
            saw_resume = false
            while (time() - t_log) < 5.0
                lb_pause = LogBuffer(16)
                shm_drain_logs!(host_pause, lb_pause)
                for i in 1:log_line_count(lb_pause)
                    occursin("simulation resumed", log_get_line(lb_pause, i)) && (saw_resume = true)
                end
                saw_resume && break
                sleep(0.05)
            end
            saw_resume || break
            t_move = time()
            moved = false
            while (time() - t_move) < 5.0
                shm_acquire!(host_pause)
                if shm_reader_meta(host_pause).step_count % WB_PARENT_CHECK_EVERY != Int64(0)
                    moved = true
                    break
                end
                sleep(0.05)
            end
            moved || break
        end
        @test off_boundary
        @test frozen % WB_PARENT_CHECK_EVERY != Int64(0)
        kill(sleeper, Base.SIGKILL)
        wait(sleeper)
        t_pause = time()
        while process_running(proc_pause) && (time() - t_pause) < 15.0
            sleep(0.05)
        end
        @test !process_running(proc_pause)
        if !process_running(proc_pause)
            wait(proc_pause)
            @test success(proc_pause)
        end
        @test shm_worker_status(host_pause) == SHM_STATUS_STOPPED
    finally
        process_running(sleeper) && (kill(sleeper, Base.SIGKILL); wait(sleeper))
        if process_running(proc_pause)
            shm_send_cmd!(host_pause, ShmCommand(SHM_CMD_SHUTDOWN))
            kill(proc_pause, Base.SIGKILL)
            wait(proc_pause)
        end
        shm_close!(host_pause)
    end

    # A live host pid must be forwarded by shm_spawn_worker and must not stop the worker early.
    shm_live = "/strata_wb_ppid_live_$(getpid())_$(time_ns())"
    host_live = shm_create(shm_live, spec)
    qfn = Sys.iswindows() ? Strata._shm_win_quote : Strata._platform_shell_quote
    jflags = join((qfn(a) for a in flag_parts), " ")
    spawned = false
    try
        spawned = _wb_stdlib_env() do
            shm_spawn_worker(worker_script, shm_live; project_dir = root, julia_exe = jexe,
                             julia_flags = jflags, extra_args = "--max-steps=1", host = host_live)
        end
        @test spawned
        t1 = time()
        finished = false
        while (time() - t1) < 30.0
            shm_acquire!(host_live)
            steps = shm_reader_meta(host_live).step_count
            if shm_worker_status(host_live) == SHM_STATUS_STOPPED && steps >= Int64(1)
                finished = true
                break
            end
            sleep(0.05)
        end
        @test finished
        shm_acquire!(host_live)
        @test shm_reader_meta(host_live).step_count >= Int64(1)
        lb_live = LogBuffer(32)
        shm_drain_logs!(host_live, lb_live)
        saw_parent = false
        saw_gone = false
        needle = "parent=$(getpid())"
        for i in 1:log_line_count(lb_live)
            line = log_get_line(lb_live, i)
            occursin(needle, line) && (saw_parent = true)
            occursin("is gone. Worker exiting.", line) && (saw_gone = true)
        end
        @test saw_parent
        @test !saw_gone
    finally
        if spawned && shm_worker_status(host_live) != SHM_STATUS_STOPPED
            shm_send_cmd!(host_live, ShmCommand(SHM_CMD_SHUTDOWN))
            wpid = shm_worker_pid(host_live)
            t2 = time()
            while Strata._shm_pid_alive(Int32(wpid)) && (time() - t2) < 5.0
                Strata._shm_sleep_us(UInt32(20_000))
            end
            if !Sys.iswindows() && wpid > Int64(0) && Strata._shm_pid_alive(Int32(wpid))
                ccall(:kill, Cint, (Int32, Cint), Int32(wpid), Cint(9))
            end
        end
        shm_close!(host_live)
    end
end

@testset "Shm workbench reported sim rounds and bounds the worker scalar" begin
    sc = zeros(Float64, 8)
    for (raw, want) in ((0.0, 0), (0.4, 0), (0.6, 1), (1.0, 1), (2.6, 3), (3.0, 3), (3.5, 4), (-0.4, 0), (-0.5, 0))
        sc[8] = raw
        @test wb_reported_sim(sc) == Int32(want)
    end
    for raw in (3.5000001, 3.7, 4.0, 4.4, -0.6, -1.0, -1.5, -2.0, -1.0e20, 1.0e20, NaN, Inf, -Inf)
        sc[8] = raw
        @test wb_reported_sim(sc) == Int32(-1)
    end
    @test wb_reported_sim(zeros(Float64, 7)) == Int32(-1)
end

@testset "Shm worker checks the parent pid once per check period" begin
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 8, tex_h = 8, log_cap_bytes = 2048, cmd_ring_cap = 8)
    tick_shm = "/strata_wb_tick_$(getpid())_$(time_ns())"
    tick_host = shm_create(tick_shm, spec)
    tick_root = normpath(joinpath(@__DIR__, ".."))
    tick_worker = joinpath(tick_root, "examples", "shm_worker.jl")
    tick_cmd = Base.julia_cmd()
    tick_exe = tick_cmd.exec[1]
    tick_flags = String[]
    for a in tick_cmd.exec[2:end]
        (startswith(a, "--startup-file") || startswith(a, "--project")) && continue
        push!(tick_flags, a)
    end
    tick_script = tempname() * ".jl"
    tick_out = tempname()
    # The child spies on the liveness probe and runs 40 loop turns with a live parent.
    # Turn ticks 0..39 hold exactly two multiples of WB_PARENT_CHECK_EVERY (0 and 32).
    write(tick_script, """
    using Strata
    include($(repr(tick_worker)))
    const TICK_CALLS = Ref(0)
    Strata._shm_pid_alive(pid::Int32) = (TICK_CALLS[] += 1; true)
    run_shm_worker!($(repr(tick_shm)); max_steps = Int64(40), parent_pid = Int32(4242))
    write($(repr(tick_out)), string(TICK_CALLS[]))
    """)
    tick_proc = _wb_stdlib_env() do
        run(`$tick_exe $tick_flags --startup-file=no --project=$tick_root $tick_script`; wait = false)
    end
    try
        t_tick = time()
        while process_running(tick_proc) && (time() - t_tick) < 90.0
            sleep(0.05)
        end
        @test !process_running(tick_proc)
        if !process_running(tick_proc)
            wait(tick_proc)
            @test success(tick_proc)
        end
        tick_calls = isfile(tick_out) ? parse(Int, read(tick_out, String)) : -1
        @test WB_PARENT_CHECK_EVERY == Int64(32)
        @test tick_calls == 2
    finally
        if process_running(tick_proc)
            kill(tick_proc, Base.SIGKILL)
            wait(tick_proc)
        end
        rm(tick_script; force = true)
        rm(tick_out; force = true)
        shm_close!(tick_host)
    end
end
