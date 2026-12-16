# Real 2-Process End-to-End Benchmark & Screenshot Capture for Element Viewer (Electron Beam).
# Launches the untrimmed NeXLCore worker over POSIX ShmBridge, captures a Cu 20 keV
# screenshot, and measures viewer frame times + allocations while the worker is GCing.
#
# Usage:
#   julia --startup-file=no --project=. examples/element_viewer_beam/bench_e2e.jl

using Strata
using Strata.Shm
using Printf
using Statistics

include(joinpath(@__DIR__, "beam_app.jl"))

function _pct(sorted_vals::Vector{Float64}, p::Float64)::Float64
    n = length(sorted_vals)
    n == 0 && return 0.0
    idx = clamp(ceil(Int, p * n), 1, n)
    return sorted_vals[idx]
end

function main()
    w, h = 1440, 900
    wf, hf = Float32(w), Float32(h)
    shm_name = "/strata_beam_bench_" * string(getpid())
    host = shm_create(shm_name, beam_shm_spec())
    julia_exe = first(Base.julia_cmd().exec)
    worker_script = joinpath(@__DIR__, "worker", "beam_worker.jl")
    worker_proj = joinpath(@__DIR__, "worker")
    spawned = shm_spawn_worker(worker_script, shm_name; project_dir = worker_proj, julia_exe = julia_exe)
    spawned || error("Failed to spawn beam_worker.jl")

    try
        st = ElementViewerBeamState(host; owns_host = true, active_tab = BEAM_TAB_BEAM,
                                    selected = Int32(29), energy_kev = 20.0)
        atlas = Strata._load_app_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(32768)
        fb = Framebuffer(w, h)

        beam_flush_cmds!(st)
        t0 = time_ns()
        timeout_ns = UInt64(45_000_000_000)
        while (time_ns() - t0) < timeout_ns
            beam_poll_worker!(st)
            if st.has_matching_data && st.last_stats.n_sim >= Int32(1000)
                break
            end
            Strata._shm_sleep_us(UInt32(25_000))
        end
        st.has_matching_data || error("Timed out waiting for NeXLCore worker")

        # Capture headless CPU screenshot of Cu 20 keV Electron Beam mode
        step_element_viewer_beam!(st, inp, 0.016f0, wf, hf)
        build_element_viewer_beam_frame!(list, st, ui, wf, hf)
        clear!(fb, EV_BG)
        execute!(fb, list, ui.atlas)
        shot_dir = joinpath(homedir(), "herdr-prompts", "beam-shots")
        mkpath(shot_dir)
        shot_path = joinpath(shot_dir, "electron_beam_cu_20kev.png")
        ok_png = export_png(shot_path, fb)
        println("screenshot_saved=", ok_png, " path=", shot_path,
                " n_sim=", st.last_stats.n_sim, " n_bse=", st.last_stats.n_bse,
                " eta=", round(st.last_stats.eta; digits = 4),
                " n_points=", st.last_stats.n_points)

        # Warmup 5 frames
        function _run_one!(s, l, u, f, ww, hh)
            step_element_viewer_beam!(s, u.input, 0.016f0, ww, hh)
            build_element_viewer_beam_frame!(l, s, u, ww, hh)
            clear!(f, EV_BG)
            execute!(f, l, u.atlas)
            return Int(l.count)
        end
        for _ in 1:5
            _run_one!(st, list, ui, fb, wf, hf)
        end

        # 300-frame benchmark cycling Cu(29) -> Au(79) -> Al(13) -> C(6) to keep worker GCing
        targets = (Int32(29), Int32(79), Int32(13), Int32(6))
        n_frames = 300
        frame_ms = Vector{Float64}(undef, n_frames)
        steady_allocs = Int64(0)
        max_gc_pct = st.last_stats.gc_pct
        max_alloc_mbs = st.last_stats.alloc_mbs
        max_steps_s = st.last_stats.steps_per_s
        last_rss_mib = st.last_stats.rss_mib

        for fidx in 1:n_frames
            switched = false
            if fidx % 75 == 1 && fidx > 1
                t_idx = div(fidx - 1, 75) % length(targets) + 1
                beam_set_selected!(st, targets[t_idx])
                switched = true
            end
            tf0 = time_ns()
            alloc = @allocated _run_one!(st, list, ui, fb, wf, hf)
            tf1 = time_ns()
            frame_ms[fidx] = Float64(tf1 - tf0) * 1.0e-6
            if !switched && alloc > steady_allocs
                steady_allocs = alloc
            end
            if st.last_stats.gc_pct > max_gc_pct
                max_gc_pct = st.last_stats.gc_pct
            end
            if st.last_stats.alloc_mbs > max_alloc_mbs
                max_alloc_mbs = st.last_stats.alloc_mbs
            end
            if st.last_stats.steps_per_s > max_steps_s
                max_steps_s = st.last_stats.steps_per_s
            end
            if st.last_stats.rss_mib > 0.0
                last_rss_mib = st.last_stats.rss_mib
            end
            Strata._shm_sleep_us(UInt32(2_000))
        end

        sort!(frame_ms)
        mean_ms = mean(frame_ms)
        p50_ms  = _pct(frame_ms, 0.50)
        p99_ms  = _pct(frame_ms, 0.99)
        max_ms  = frame_ms[end]
        @printf("E2E_PERF frames=%d mean_ms=%.3f p50_ms=%.3f p99_ms=%.3f max_ms=%.3f fps_mean=%.1f fps_p50=%.1f max_frame_alloc_bytes=%d\n",
                n_frames, mean_ms, p50_ms, p99_ms, max_ms, 1000.0 / mean_ms, 1000.0 / p50_ms, steady_allocs)
        @printf("WORKER_GC frames_received=%d gc_pct_max=%.2f alloc_mbs_max=%.2f steps_per_s_max=%.0f rss_mib=%.1f\n",
                st.frames_received, max_gc_pct, max_alloc_mbs, max_steps_s, last_rss_mib)
    finally
        shm_send_cmd!(host, ShmCommand(SHM_CMD_SHUTDOWN))
        t1 = time_ns()
        while (time_ns() - t1) < UInt64(1_500_000_000)
            shm_worker_status(host) == SHM_STATUS_STOPPED && break
            Strata._shm_sleep_us(UInt32(15_000))
        end
        shm_close!(host)
    end
end

main()
