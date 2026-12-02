using Test
using Strata

include(joinpath(@__DIR__, "..", "examples", "shm_workbench", "workbench_app.jl"))
include(joinpath(@__DIR__, "..", "examples", "shm_worker.jl"))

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

    # Pretend the heavy package is available and check the knob lands on Lorenz, not the wave.
    st2 = wb_new_state()
    chosen = wb_resolve_sim(Int32(1), true)
    @test chosen == WB_SIM_LORENZ
    st2.sim = chosen
    wb_apply_sim_defaults!(st2, chosen)
    @test st2.freq == 10.0
    @test st2.damping == 28.0
    @test abs(st2.amp - 2.667) < 1.0e-9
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

    shm_close!(bridge)
    shm_close!(host)
end
