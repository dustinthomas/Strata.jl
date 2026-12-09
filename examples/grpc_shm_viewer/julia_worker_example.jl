# Self-contained Julia-only ShmBridge worker example (no Rust or gRPC required).
# Referenced by docs/src/guides/grpc_shm_trim.md and tested in test/test_grpc_shm_example.jl.

using Strata

function publish_julia_worker_frame!(worker::ShmBridge, frame_seq::Int64, sim_time::Float64)::UInt64
    sc = shm_writer_scalars(worker)
    xs = shm_writer_xs(worker)
    ys = shm_writer_ys(worker, 1)
    tex = shm_writer_texture(worker)

    n_pts = min(length(xs), length(ys))
    phase = 2.4 * sim_time
    @inbounds for i in 1:n_pts
        x = 10.0 * Float64(i - 1) / Float64(max(n_pts - 1, 1))
        xs[i] = x
        ys[i] = sin(1.3 * x + phase) * 0.7 + cos(3.1 * x - 1.5 * phase) * 0.3
    end
    length(sc) >= 1 && (@inbounds sc[1] = Float64(frame_seq))
    length(sc) >= 2 && (@inbounds sc[2] = sim_time)
    length(sc) >= 3 && (@inbounds sc[3] = Float64(n_pts))
    length(sc) >= 4 && (@inbounds sc[4] = n_pts > 0 ? @inbounds(ys[1]) : 0.0)

    w = Int(tex.width)
    h = Int(tex.height)
    @inbounds for py in 0:(h - 1), px in 0:(w - 1)
        t = clamp(0.5 + 0.25 * sin(9.0 * px / w + phase) + 0.25 * cos(9.0 * py / h - 0.8 * phase), 0.0, 1.0)
        r = UInt32(round(30.0 + 200.0 * t))
        g = UInt32(round(80.0 + 140.0 * max(1.0 - abs(t - 0.5) * 2.0, 0.0)))
        b = UInt32(round(220.0 - 150.0 * t))
        tex.pixels[py * w + px + 1] = (UInt32(0xff) << 24) | (r << 16) | (g << 8) | b
    end

    shm_writer_set_meta!(worker, sim_time, frame_seq, Int32(n_pts), Int32(1))
    seq = shm_publish!(worker)
    shm_worker_heartbeat!(worker, SHM_STATUS_READY)
    return seq
end

function run_julia_worker(shm_name::String = "/strata_grpc_example"; n_frames::Int = 180)
    worker = shm_attach(shm_name)
    try
        shm_worker_heartbeat!(worker, SHM_STATUS_READY)
        for k in 1:n_frames
            publish_julia_worker_frame!(worker, Int64(k), Float64(k) / 60.0)
            sleep(1.0 / 60.0)
        end
        shm_worker_heartbeat!(worker, SHM_STATUS_STOPPED)
    finally
        shm_close!(worker)
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    shm_name = isempty(ARGS) ? "/strata_grpc_example" : ARGS[1]
    run_julia_worker(shm_name)
end
