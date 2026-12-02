using Test
using Strata

include(joinpath(@__DIR__, "..", "examples", "shm_workbench", "workbench_app.jl"))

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

    shm_close!(worker)
    shm_close!(host)
end
