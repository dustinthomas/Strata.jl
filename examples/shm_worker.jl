# Stock-Julia Background Scientific Worker for Milestone 9 (`ShmBridge`).
# Runs in a standard Julia process (full ecosystem capable) and streams live
# 2D wave-interference Texture2D heatmaps, multi-series Float64 plots, scalars,
# and logs zero-copy into the trimmed Strata UI's shared-memory slabs.
#
# Usage:
#   julia --startup-file=no --project=. examples/shm_worker.jl --shm=/strata_wb [--max-steps=0]

using Strata

function _parse_worker_args(args::Vector{String})
    shm_name = ""
    max_steps = Int64(0)
    for a in args
        if startswith(a, "--shm=")
            shm_name = String(SubString(a, 7))
        elseif startswith(a, "--max-steps=")
            v = tryparse(Int64, SubString(a, 13))
            v !== nothing && (max_steps = max(v, Int64(0)))
        end
    end
    return (shm_name, max_steps)
end

function run_shm_worker!(shm_name::String; max_steps::Int64 = Int64(0))::Cint
    isempty(shm_name) && error("--shm=<name> is required")
    b = shm_attach(shm_name)
    try
        shm_worker_heartbeat!(b, SHM_STATUS_READY)
        shm_push_log!(b, "Worker attached (pid=$(getpid()), grid=$(b.spec.tex_w)x$(b.spec.tex_h))")

        freq = 2.5
        damping = 0.08
        amp = 1.0
        paused = false
        sim_t = 0.0
        step_i = Int64(0)
        gc_count = Int64(0)
        running = true
        t_last = time_ns()
        hz_est = 60.0
        statm_buf = zeros(UInt8, 64)
        worker_rss_mib = Float64(app_sample_rss_mib!(statm_buf))
        rss_acc = 0.0

        tw = Int(b.spec.tex_w)
        th = Int(b.spec.tex_h)
        slen = Int(b.spec.series_len)
        mid_row = div(th, 2) + 1

        while running
            # Poll all queued UI commands
            while true
                ok, cmd = shm_poll_cmd!(b)
                ok || break
                if cmd.kind == SHM_CMD_SET_PARAM
                    if cmd.param_id == Int32(1)
                        freq = clamp(cmd.arg_f64, 0.2, 12.0)
                    elseif cmd.param_id == Int32(2)
                        damping = clamp(cmd.arg_f64, 0.0, 0.5)
                    elseif cmd.param_id == Int32(3)
                        amp = clamp(cmd.arg_f64, 0.1, 3.0)
                    end
                    shm_push_log!(b, "Param $(cmd.param_id) -> $(round(cmd.arg_f64; digits=3))")
                elseif cmd.kind == SHM_CMD_ACTION
                    paused = !paused
                    shm_push_log!(b, paused ? "Worker simulation paused" : "Worker simulation resumed")
                elseif cmd.kind == SHM_CMD_RESET
                    sim_t = 0.0
                    shm_push_log!(b, "Field reset to t=0.0")
                elseif cmd.kind == SHM_CMD_TRIGGER_GC
                    gc_count += Int64(1)
                    shm_worker_heartbeat!(b, SHM_STATUS_BUSY_GC)
                    shm_push_log!(b, "Worker GC/heavy compute stall (500ms) — UI stays 60+ FPS!")
                    GC.gc(true)
                    Strata._shm_sleep_us(UInt32(500_000))
                    shm_worker_heartbeat!(b, SHM_STATUS_READY)
                    shm_push_log!(b, "Worker recovered from GC stall (#$(gc_count))")
                elseif cmd.kind == SHM_CMD_SHUTDOWN
                    shm_push_log!(b, "Worker received SHM_CMD_SHUTDOWN")
                    running = false
                    break
                end
            end
            running || break

            if !paused
                step_i += Int64(1)
                sim_t += 0.03
                xs = shm_writer_xs(b)
                y1 = shm_writer_ys(b, 1)
                y2 = shm_writer_ys(b, 2)
                tex = shm_writer_texture(b)
                pix = tex.pixels
                sc = shm_writer_scalars(b)

                energy = 0.0
                @inbounds for iy in 1:th
                    ny = (Float64(iy - 1) / Float64(max(th - 1, 1))) * 2.0 - 1.0
                    for ix in 1:tw
                        nx = (Float64(ix - 1) / Float64(max(tw - 1, 1))) * 2.0 - 1.0
                        r1 = sqrt((nx + 0.35)^2 + ny^2)
                        r2 = sqrt((nx - 0.35)^2 + ny^2)
                        v1 = sin(r1 * freq * 6.0 - sim_t * 3.0) * exp(-damping * r1 * 4.0)
                        v2 = cos(r2 * freq * 5.0 - sim_t * 2.4) * exp(-damping * r2 * 4.0)
                        val = amp * 0.5 * (v1 + v2)
                        energy += val * val
                        u = Float32(clamp(0.5 + 0.5 * val, 0.0, 1.0))
                        pix[(iy - 1) * tw + ix] = colormap_sample(CMAP_VIRIDIS, u).argb
                    end
                end

                @inbounds for i in 1:slen
                    xnorm = Float64(i - 1) / Float64(max(slen - 1, 1))
                    xs[i] = xnorm * 2.0 - 1.0
                    ix = clamp(round(Int, xnorm * (tw - 1)) + 1, 1, tw)
                    r1 = sqrt((xs[i] + 0.35)^2)
                    r2 = sqrt((xs[i] - 0.35)^2)
                    y1[i] = amp * sin(r1 * freq * 6.0 - sim_t * 3.0) * exp(-damping * r1 * 4.0)
                    y2[i] = amp * cos(r2 * freq * 5.0 - sim_t * 2.4) * exp(-damping * r2 * 4.0)
                end

                t_now = time_ns()
                dt_s = max(Float64(t_now - t_last) * 1e-9, 1e-4)
                t_last = t_now
                hz_est = hz_est * 0.9 + (1.0 / dt_s) * 0.1
                rss_acc += dt_s
                if rss_acc >= 0.5
                    worker_rss_mib = Float64(app_sample_rss_mib!(statm_buf))
                    rss_acc = 0.0
                end

                @inbounds begin
                    sc[1] = freq
                    sc[2] = damping
                    sc[3] = amp
                    sc[4] = energy / Float64(tw * th)
                    sc[5] = hz_est
                    sc[6] = Float64(gc_count)
                end
                if length(sc) >= 7
                    @inbounds sc[7] = worker_rss_mib
                end

                shm_writer_set_meta!(b, sim_t, step_i, Int32(slen), Int32(1))
                shm_publish!(b)
            end

            shm_worker_heartbeat!(b, SHM_STATUS_READY)
            if max_steps > Int64(0) && step_i >= max_steps
                running = false
                break
            end
            Strata._shm_sleep_us(UInt32(16_000)) # ~60 Hz
        end
        shm_worker_heartbeat!(b, SHM_STATUS_STOPPED)
    finally
        shm_close!(b)
    end
    return Cint(0)
end

if abspath(PROGRAM_FILE) == @__FILE__
    name, msteps = _parse_worker_args(ARGS)
    run_shm_worker!(name; max_steps = msteps)
end
