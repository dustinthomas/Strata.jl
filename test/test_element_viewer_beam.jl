using Test
using Strata
using Strata.Shm

module _TestElementViewerBeam
    using Strata
    using Strata.Shm
    include(joinpath(@__DIR__, "..", "examples", "element_viewer_beam", "beam_app.jl"))
end

@testset "ElementViewerBeam (Data, ShmBridge Protocol, Fallback, 0 B/frame)" begin
    @testset "118-element mass, density & Kanaya-Okayama invariants" begin
        data = _TestElementViewerBeam.BEAM_ELEMENT_DATA
        @test length(data) == 118
        @test [d.number for d in data] == Int32.(1:118)

        for d in data
            @test isfinite(d.atomic_mass) && d.atomic_mass > 0.0
            @test isfinite(d.density_g_cm3) && d.density_g_cm3 > 0.0
            if d.number >= Int32(104)
                @test d.mass_estimated == true
                @test d.density_estimated == true
            end
        end

        # Allotrope & gas-phase conventions
        @test data[6].density_g_cm3 ≈ 2.267   # Carbon graphite
        @test data[2].density_g_cm3 < 0.001   # He gas at 298 K, 1 atm
        @test data[7].density_g_cm3 < 0.002   # N2 gas at 298 K, 1 atm
        @test data[8].density_g_cm3 < 0.002   # O2 gas at 298 K, 1 atm
        @test data[85].density_estimated == true
        @test data[87].density_estimated == true

        # Kanaya-Okayama range checks at 20 keV
        r_c  = _TestElementViewerBeam.beam_kanaya_okayama_um(data[6], 20.0)
        r_al = _TestElementViewerBeam.beam_kanaya_okayama_um(data[13], 20.0)
        r_cu = _TestElementViewerBeam.beam_kanaya_okayama_um(data[29], 20.0)
        r_au = _TestElementViewerBeam.beam_kanaya_okayama_um(data[79], 20.0)
        @test isapprox(r_c,  4.43; rtol = 0.03)
        @test isapprox(r_al, 4.20; rtol = 0.03)
        @test isapprox(r_cu, 1.46; rtol = 0.03)
        @test isapprox(r_au, 0.86; rtol = 0.03)
        @test isnan(_TestElementViewerBeam.beam_kanaya_okayama_um(Int32(0), 12.0, 2.0, 20.0))
        @test isnan(_TestElementViewerBeam.beam_kanaya_okayama_um(Int32(6), 12.0, 2.0, -5.0))
    end

    @testset "ShmBridge protocol & slot/ring round-trip" begin
        for (z, gen) in ((Int32(1), Int32(1)), (Int32(29), Int32(7)), (Int32(118), Int32(42)))
            p = _TestElementViewerBeam.beam_pack_target(z, gen)
            z2, g2 = _TestElementViewerBeam.beam_unpack_target(p)
            @test z2 == z && g2 == gen
        end

        spec = _TestElementViewerBeam.beam_shm_spec()
        host, worker = shm_create_inmemory(spec)
        try
            # Command ring round-trip
            cmd1 = _TestElementViewerBeam.beam_cmd_set_target(Int32(29), Int32(3), 20.0, 8.96)
            cmd2 = _TestElementViewerBeam.beam_cmd_set_pause(true)
            @test shm_send_cmd!(host, cmd1)
            @test shm_send_cmd!(host, cmd2)
            ok1, r1 = shm_poll_cmd!(worker)
            ok2, r2 = shm_poll_cmd!(worker)
            ok3, _  = shm_poll_cmd!(worker)
            @test ok1 && r1.kind == SHM_CMD_SET_PARAM && r1.param_id == _TestElementViewerBeam.BEAM_PARAM_TARGET
            @test _TestElementViewerBeam.beam_unpack_target(r1.arg_i64) == (Int32(29), Int32(3))
            @test r1.arg_f64 == 20.0 && r1.arg_f64_2 == 8.96
            @test ok2 && r2.kind == SHM_CMD_SET_PARAM && r2.param_id == _TestElementViewerBeam.BEAM_PARAM_PAUSE
            @test r2.arg_i64 == Int64(1)
            @test !ok3

            # Triple-buffered stats + trajectory points round-trip
            xs = shm_writer_xs(worker)
            zs = shm_writer_ys(worker, 1)
            es = shm_writer_ys(worker, 2)
            tids = shm_writer_ys(worker, 3)
            xs[1] = 0.0;  zs[1] = 0.0;   es[1] = 1.0;  tids[1] = 1.0
            xs[2] = 0.12; zs[2] = 0.45;  es[2] = 0.72; tids[2] = 1.0
            xs[3] = 0.0;  zs[3] = 0.0;   es[3] = 1.0;  tids[3] = -2.0
            xs[4] = -0.2; zs[4] = -0.01; es[4] = 0.55; tids[4] = -2.0

            snap = _TestElementViewerBeam.BeamSnapshotStats(
                Int32(29), 20.0, Int32(3), Int32(100), Int32(31), 0.31,
                1.18, 0.46, 1.46, Int32(2), Int32(4),
                12.5, 48.2, 125_000.0, 210.0, false,
            )
            _TestElementViewerBeam.beam_write_stats!(worker, snap)
            shm_writer_set_meta!(worker, 100.0, Int64(4), Int32(4), Int32(0))
            shm_publish!(worker)

            @test shm_acquire!(host)
            got = _TestElementViewerBeam.beam_read_stats(host)
            @test got.z == Int32(29)
            @test got.energy_kev == 20.0
            @test got.gen == Int32(3)
            @test got.n_sim == Int32(100)
            @test got.n_bse == Int32(31)
            @test got.eta ≈ 0.31
            @test got.max_depth_um ≈ 1.18
            @test got.n_points == Int32(4)
            @test shm_reader_xs(host)[2] ≈ 0.12
            @test shm_reader_ys(host, 1)[4] ≈ -0.01
            @test shm_reader_ys(host, 3)[4] ≈ -2.0
        finally
            shm_close!(worker)
            shm_close!(host)
        end
    end

    @testset "Fallback with no worker, UI interaction & 0 B/frame (including live ingestion)" begin
        host, worker = shm_create_inmemory(_TestElementViewerBeam.beam_shm_spec())
        try
            st = _TestElementViewerBeam.ElementViewerBeamState(host; owns_host = false)
            inp = InputState()
            ui = UIContext(empty_sdf_atlas(), inp)
            list = DrawList(16384)
            wf, hf = 1440.0f0, 900.0f0

            # No worker attached: non-blocking, Periodic Table & Beam fallback both work
            _TestElementViewerBeam.step_element_viewer_beam!(st, inp, 0.016f0, wf, hf)
            @test !st.worker_alive
            @test !st.has_matching_data
            @test occursin("um", st.r_ko_str)

            # Switch to Electron Beam tab via Tab key
            inp.last_key = KEY_TAB
            _TestElementViewerBeam.step_element_viewer_beam!(st, inp, 0.016f0, wf, hf)
            inp.last_key = Int32(0)
            @test st.active_tab == _TestElementViewerBeam.BEAM_TAB_BEAM

            # Adjust energy via KEY_RIGHT and select Og (Z=118) via quick pill
            e0 = st.energy_kev
            inp.last_key = KEY_RIGHT
            _TestElementViewerBeam.step_element_viewer_beam!(st, inp, 0.016f0, wf, hf)
            inp.last_key = Int32(0)
            @test st.energy_kev ≈ e0 + 0.5

            _TestElementViewerBeam.beam_set_selected!(st, Int32(118))
            @test st.ev.selected == Int32(118)
            @test occursin("(est.)", st.density_str)
            _TestElementViewerBeam.build_element_viewer_beam_frame!(list, st, ui, wf, hf)
            @test Int(list.count) > 200

            # Reset to Cu 20 keV and check 0 B/frame in Periodic Table mode
            _TestElementViewerBeam.beam_set_selected!(st, Int32(29))
            _TestElementViewerBeam.beam_set_energy!(st, 20.0)
            _TestElementViewerBeam.beam_set_tab!(st, _TestElementViewerBeam.BEAM_TAB_TABLE)
            function _step_build_beam!(l, s, u, w, h)
                _TestElementViewerBeam.step_element_viewer_beam!(s, u.input, 0.016f0, w, h)
                _TestElementViewerBeam.build_element_viewer_beam_frame!(l, s, u, w, h)
                return Int(l.count)
            end
            for _ in 1:3
                _step_build_beam!(list, st, ui, wf, hf)
            end
            @test (@allocated _step_build_beam!(list, st, ui, wf, hf)) == 0

            # 0 B/frame on Electron Beam tab with NO worker
            _TestElementViewerBeam.beam_set_tab!(st, _TestElementViewerBeam.BEAM_TAB_BEAM)
            for _ in 1:3
                _step_build_beam!(list, st, ui, wf, hf)
            end
            @test (@allocated _step_build_beam!(list, st, ui, wf, hf)) == 0

            # 0 B/frame on Electron Beam tab WHILE ingesting changing worker frames
            function _publish_mock_worker_frame!(b::ShmBridge, step::Int, gen::Int32)
                xs = shm_writer_xs(b)
                zs = shm_writer_ys(b, 1)
                es = shm_writer_ys(b, 2)
                tids = shm_writer_ys(b, 3)
                @inbounds for k in 1:20
                    idx = (k - 1) * 3
                    tid = (k % 3 == 0) ? -Float64(k) : Float64(k)
                    xs[idx + 1] = 0.0;             zs[idx + 1] = 0.0;                es[idx + 1] = 1.0; tids[idx + 1] = tid
                    xs[idx + 2] = 0.05 * k;        zs[idx + 2] = 0.35 + 0.01 * step; es[idx + 2] = 0.6; tids[idx + 2] = tid
                    xs[idx + 3] = 0.08 * k;        zs[idx + 3] = (tid < 0 ? -0.02 : 0.70); es[idx + 3] = 0.2; tids[idx + 3] = tid
                end
                n_sim = Int32(step * 25)
                n_bse = Int32(step * 7)
                snap = _TestElementViewerBeam.BeamSnapshotStats(
                    Int32(29), 20.0, gen, n_sim, n_bse, Float64(n_bse) / Float64(n_sim),
                    1.15, 0.45, 1.46, Int32(20), Int32(60),
                    14.2 + 0.1 * step, 55.0 + step, 140_000.0 + step * 100.0, 215.0, false,
                )
                _TestElementViewerBeam.beam_write_stats!(b, snap)
                shm_writer_set_meta!(b, Float64(n_sim), Int64(step), Int32(60), Int32(0))
                shm_publish!(b)
                shm_worker_heartbeat!(b, SHM_STATUS_READY)
            end

            _publish_mock_worker_frame!(worker, 1, st.cmd_gen)
            _step_build_beam!(list, st, ui, wf, hf)
            @test st.has_matching_data
            @test st.worker_alive

            function _ingest_and_build!(b, l, s, u, w, h, step)
                _publish_mock_worker_frame!(b, step, s.cmd_gen)
                return _step_build_beam!(l, s, u, w, h)
            end
            for k in 2:5
                _ingest_and_build!(worker, list, st, ui, wf, hf, k)
            end
            alloc_ingest = @allocated _ingest_and_build!(worker, list, st, ui, wf, hf, 6)
            @test alloc_ingest == 0

            # Full-series 150x50 (7,500 points, 7,350 line cmds) 0 B/frame ingest test
            function _publish_full_mock_frame!(b::ShmBridge, step::Int, gen::Int32)
                xs = shm_writer_xs(b)
                zs = shm_writer_ys(b, 1)
                es = shm_writer_ys(b, 2)
                tids = shm_writer_ys(b, 3)
                @inbounds for tr in 1:150
                    tid = (tr % 3 == 0) ? -Float64(tr) : Float64(tr)
                    base = (tr - 1) * 50
                    for p in 1:50
                        frac = Float64(p - 1) / 49.0
                        xs[base + p]   = (tr % 2 == 0 ? 1.0 : -1.0) * 0.4 * frac
                        zs[base + p]   = 1.1 * frac
                        es[base + p]   = max(0.05, 1.0 - 0.9 * frac)
                        tids[base + p] = tid
                    end
                end
                snap = _TestElementViewerBeam.BeamSnapshotStats(
                    Int32(29), 20.0, gen, Int32(1000), Int32(310), 0.31,
                    1.20, 0.46, 1.46, Int32(150), Int32(7500),
                    15.0 + 0.1 * step, 700.0 + step, 420_000.0, 800.0, true,
                )
                _TestElementViewerBeam.beam_write_stats!(b, snap)
                shm_writer_set_meta!(b, 1000.0, Int64(step), Int32(7500), Int32(0))
                shm_publish!(b)
                shm_worker_heartbeat!(b, SHM_STATUS_READY)
            end
            _publish_full_mock_frame!(worker, 7, st.cmd_gen)
            _step_build_beam!(list, st, ui, wf, hf)
            @test Int(list.count) > 7500
            function _ingest_full_and_build!(b, l, s, u, w, h, step)
                _publish_full_mock_frame!(b, step, s.cmd_gen)
                return _step_build_beam!(l, s, u, w, h)
            end
            _ingest_full_and_build!(worker, list, st, ui, wf, hf, 8)
            @test (@allocated _ingest_full_and_build!(worker, list, st, ui, wf, hf, 9)) == 0
        finally
            shm_close!(worker)
            shm_close!(host)
        end
    end

    @testset "B1/B2/B3 state machine: pause sync, estimate banners, stale heartbeat" begin
        data = _TestElementViewerBeam.BEAM_ELEMENT_DATA

        # B2: Banner wording per element category
        k_cu, t_cu = _TestElementViewerBeam.beam_estimate_banner(data[29]) # Cu: measured
        @test k_cu == UInt8(0) && isempty(t_cu)
        for z_iso in (43, 61, 84, 86, 88, 89, 93, 94) # Tc, Pm, Po, Rn, Ra, Ac, Np, Pu: mass-only estimated
            k_i, t_i = _TestElementViewerBeam.beam_estimate_banner(data[z_iso])
            @test k_i == UInt8(1)
            @test occursin("longest-lived isotope", t_i)
            @test !occursin("unmeasured", lowercase(t_i))
        end
        for z_dest in (85, 87, 100, 103) # At, Fr, Fm, Lr: density estimated
            k_d, t_d = _TestElementViewerBeam.beam_estimate_banner(data[z_dest])
            @test k_d == UInt8(2)
            @test occursin("ESTIMATED DENSITY", t_d)
        end
        k_og, t_og = _TestElementViewerBeam.beam_estimate_banner(data[118]) # Og: superheavy
        @test k_og == UInt8(2)
        @test occursin("SUPERHEAVY", t_og)

        # B1 & B3: Pause sync across tabs/re-run and stale heartbeat handling
        host, worker = shm_create_inmemory(_TestElementViewerBeam.beam_shm_spec())
        try
            st = _TestElementViewerBeam.ElementViewerBeamState(host; owns_host = false)
            inp = InputState()
            wf, hf = 1440.0f0, 900.0f0

            # Unseen worker: WORKER STARTING
            _TestElementViewerBeam.step_element_viewer_beam!(st, inp, 0.016f0, wf, hf)
            b_txt0, _ = _TestElementViewerBeam.beam_worker_badge(st)
            @test b_txt0 == "WORKER STARTING"
            @test occursin("Starting NeXLCore worker", _TestElementViewerBeam.beam_overlay_message(st))

            # Drain initial target cmd, then toggle pause on TABLE tab -> must send BEAM_PARAM_PAUSE=1
            while shm_poll_cmd!(worker)[1]; end
            inp.last_key = KEY_SPACE
            _TestElementViewerBeam.step_element_viewer_beam!(st, inp, 0.016f0, wf, hf)
            inp.last_key = Int32(0)
            @test st.ev.paused == true
            ok_p, cmd_p = shm_poll_cmd!(worker)
            @test ok_p && cmd_p.kind == SHM_CMD_SET_PARAM &&
                  cmd_p.param_id == _TestElementViewerBeam.BEAM_PARAM_PAUSE &&
                  cmd_p.arg_i64 == Int64(1)

            # Switch to Beam tab: worker alive + paused + no matching data -> overlay says Paused, never Simulating
            shm_worker_heartbeat!(worker, SHM_STATUS_READY)
            _TestElementViewerBeam.beam_set_tab!(st, _TestElementViewerBeam.BEAM_TAB_BEAM)
            _TestElementViewerBeam.step_element_viewer_beam!(st, inp, 0.016f0, wf, hf)
            @test st.worker_alive
            @test st.worker_seen
            @test occursin("paused", lowercase(_TestElementViewerBeam.beam_overlay_message(st)))
            @test !occursin("Simulating", _TestElementViewerBeam.beam_overlay_message(st))
            b_txt_p, _ = _TestElementViewerBeam.beam_worker_badge(st)
            @test b_txt_p == "WORKER PAUSED"

            # Click Re-run button while paused -> clears paused, sends pause=0 and new target
            while shm_poll_cmd!(worker)[1]; end
            sc, lx, ty = _TestElementViewerBeam.ev_viewport(wf, hf)
            rb = _TestElementViewerBeam.BEAM_RUN_BTN
            inp.mouse_x = lx + (rb.x + rb.w * 0.5f0) * sc
            inp.mouse_y = ty + (rb.y + rb.h * 0.5f0) * sc
            inp.mouse_clicked = true
            _TestElementViewerBeam.step_element_viewer_beam!(st, inp, 0.016f0, wf, hf)
            inp.mouse_clicked = false
            @test st.ev.paused == false
            saw_target = false
            saw_unpause = false
            while true
                okc, cc = shm_poll_cmd!(worker)
                okc || break
                if cc.param_id == _TestElementViewerBeam.BEAM_PARAM_TARGET
                    saw_target = true
                elseif cc.param_id == _TestElementViewerBeam.BEAM_PARAM_PAUSE && cc.arg_i64 == Int64(0)
                    saw_unpause = true
                end
            end
            @test saw_target && saw_unpause
            @test occursin("Simulating", _TestElementViewerBeam.beam_overlay_message(st))

            # B3: Stale heartbeat after worker was seen -> drops has_matching_data & shows WORKER STALLED / GONE
            snap_live = _TestElementViewerBeam.BeamSnapshotStats(
                Int32(29), 20.0, st.cmd_gen, Int32(100), Int32(30), 0.30,
                1.10, 0.45, 1.46, Int32(2), Int32(2), 5.0, 100.0, 50_000.0, 300.0, false,
            )
            _TestElementViewerBeam.beam_write_stats!(worker, snap_live)
            shm_writer_set_meta!(worker, 100.0, Int64(1), Int32(2), Int32(0))
            shm_publish!(worker)
            shm_worker_heartbeat!(worker, SHM_STATUS_READY)
            _TestElementViewerBeam.beam_poll_worker!(st)
            @test st.has_matching_data == true
            @test _TestElementViewerBeam.beam_worker_badge(st)[1] == "WORKER LIVE"

            # 0 B/frame while paused on Beam tab
            ui_b = UIContext(empty_sdf_atlas(), inp)
            list_b = DrawList(16384)
            function _step_build_b!(l, s, u, w, h)
                _TestElementViewerBeam.step_element_viewer_beam!(s, u.input, 0.016f0, w, h)
                _TestElementViewerBeam.build_element_viewer_beam_frame!(l, s, u, w, h)
                return Int(l.count)
            end
            _TestElementViewerBeam.beam_set_paused!(st, true)
            for _ in 1:3; _step_build_b!(list_b, st, ui_b, wf, hf); end
            @test (@allocated _step_build_b!(list_b, st, ui_b, wf, hf)) == 0

            # 0 B/frame on Re-run steady-state frames
            _TestElementViewerBeam.beam_set_paused!(st, false)
            st.cmd_gen += Int32(1); st.cmd_dirty = true; st.has_matching_data = false
            for _ in 1:3; _step_build_b!(list_b, st, ui_b, wf, hf); end
            @test (@allocated _step_build_b!(list_b, st, ui_b, wf, hf)) == 0

            # Backdate worker heartbeat by 5 seconds to simulate stall/death + check 0 B/frame
            Strata._shm_atomic_store!(host.base_ptr, Strata.SHM_OFF_WORKER_HB_NS,
                                      UInt64(max(Int64(1), Int64(time_ns()) - Int64(5_000_000_000))))
            _TestElementViewerBeam.beam_poll_worker!(st)
            @test !st.worker_alive
            @test !st.has_matching_data
            @test _TestElementViewerBeam.beam_worker_badge(st)[1] == "WORKER STALLED / GONE"
            @test occursin("stalled or offline", lowercase(_TestElementViewerBeam.beam_overlay_message(st)))
            for _ in 1:3; _step_build_b!(list_b, st, ui_b, wf, hf); end
            @test (@allocated _step_build_b!(list_b, st, ui_b, wf, hf)) == 0

            # NB4/NB7: Density sig-fig formatting and consistent plot unit span
            @test _TestElementViewerBeam._beam_fmt_density(0.0000824) == "8.24e-5"
            @test _TestElementViewerBeam._beam_fmt_density(0.001145)  == "1.14e-3"
            @test _TestElementViewerBeam._beam_fmt_density(0.009074)  == "9.07e-3"
            @test _TestElementViewerBeam._beam_fmt_density(8.96)      == "8.960"
            @test _TestElementViewerBeam._beam_fmt_density(19.32)     == "19.32"

            _TestElementViewerBeam.beam_set_selected!(st, Int32(7)) # N2 gas -> mm scale
            @test _TestElementViewerBeam._beam_plot_span_um(st) >= 1000.0f0
            _TestElementViewerBeam.beam_set_selected!(st, Int32(29)) # Cu solid -> um scale
            @test _TestElementViewerBeam._beam_plot_span_um(st) < 1000.0f0
        finally
            shm_close!(worker)
            shm_close!(host)
        end
    end

    @testset "CR2 Blocking 1: Supervised PID binding & restart state reset" begin
        host, worker = shm_create_inmemory(_TestElementViewerBeam.beam_shm_spec())
        try
            self_pid = Int32(getpid())
            wp = ShmWorkerProcess(""; pid = self_pid)
            st = _TestElementViewerBeam.ElementViewerBeamState(host; owns_host = false)
            st.worker_proc = wp

            # Live slot published for gen = st.cmd_gen by PID = self_pid
            snap = _TestElementViewerBeam.BeamSnapshotStats(
                Int32(29), 20.0, st.cmd_gen, Int32(100), Int32(30), 0.30,
                1.10, 0.45, 1.46, Int32(2), Int32(2), 5.0, 100.0, 50_000.0, 300.0, false,
            )
            _TestElementViewerBeam.beam_write_stats!(worker, snap)
            shm_writer_set_meta!(worker, 100.0, Int64(1), Int32(2), Int32(0))
            shm_publish!(worker)
            shm_worker_heartbeat!(worker, SHM_STATUS_READY)
            _TestElementViewerBeam.beam_poll_worker!(st)
            @test st.worker_alive == true
            @test st.has_matching_data == true
            @test _TestElementViewerBeam.beam_worker_badge(st)[1] == "WORKER LIVE"

            # 0 B/frame steady-state with live supervised worker_proc
            inp = InputState()
            ui = UIContext(empty_sdf_atlas(), inp)
            list = DrawList(16384)
            _TestElementViewerBeam.beam_set_tab!(st, _TestElementViewerBeam.BEAM_TAB_BEAM)
            function _sb_sup!(l, s, u)
                _TestElementViewerBeam.step_element_viewer_beam!(s, u.input, 0.016f0, 1440.0f0, 900.0f0)
                _TestElementViewerBeam.build_element_viewer_beam_frame!(l, s, u, 1440.0f0, 900.0f0)
                return Int(l.count)
            end
            for _ in 1:3; _sb_sup!(list, st, ui); end
            @test (@allocated _sb_sup!(list, st, ui)) == 0

            # Simulate worker PID change/death while heartbeat timestamp is still fresh
            wp.pid = Int32(999_999) # dead/mismatched supervised PID, fresh SHM heartbeat from old PID
            _TestElementViewerBeam.beam_poll_worker!(st)
            @test !st.worker_alive
            @test !st.has_matching_data
            @test _TestElementViewerBeam.beam_worker_badge(st)[1] == "WORKER STALLED / GONE"

            # Simulate restart reset + successor PID heartbeating BEFORE publishing a new slot
            st.frames_received = Int64(0)
            st.last_stats = _TestElementViewerBeam.BeamSnapshotStats()
            st.cmd_gen += Int32(1)
            wp.pid = self_pid
            shm_worker_heartbeat!(worker, SHM_STATUS_READY)
            _TestElementViewerBeam.beam_poll_worker!(st)
            @test st.worker_alive == true
            @test !st.has_matching_data
            @test _TestElementViewerBeam.beam_worker_badge(st)[1] == "WORKER SYNC"
        finally
            shm_close!(worker)
            shm_close!(host)
        end
    end

    @testset "CR2 Blocking 2: Stale SHM PID parsing, /proc & EPERM-safe liveness, mock cleanup" begin
        @test _TestElementViewerBeam._beam_parse_stale_shm_pid("strata_evb_12345") == Int32(12345)
        @test _TestElementViewerBeam._beam_parse_stale_shm_pid("strata_wb_123") == Int32(0)
        @test _TestElementViewerBeam._beam_parse_stale_shm_pid("strata_evb_custom") == Int32(0)
        @test _TestElementViewerBeam._beam_parse_stale_shm_pid("strata_evb_12abc") == Int32(0)
        @test _TestElementViewerBeam._beam_parse_stale_shm_pid("strata_evb_") == Int32(0)
        @test _TestElementViewerBeam._beam_parse_stale_shm_pid("strata_evb_0") == Int32(0)
        @test _TestElementViewerBeam._beam_parse_stale_shm_pid("../strata_evb_12") == Int32(0)

        self_pid = Int32(getpid())
        @test _TestElementViewerBeam._beam_pid_is_alive(self_pid) == true
        if Sys.isunix()
            @test _TestElementViewerBeam._beam_pid_is_alive(Int32(1)) == true # init / EPERM foreign-user PID
        end
        @test _TestElementViewerBeam._beam_pid_is_alive(Int32(0)) == false
        @test _TestElementViewerBeam._beam_pid_is_alive(Int32(-1)) == false

        # Definitely-dead reaped child process
        if Sys.isunix()
            proc = run(`sh -c "exit 0"`; wait = false)
            dead_pid = Int32(getpid(proc))
            wait(proc)
            @test _TestElementViewerBeam._beam_pid_is_alive(dead_pid) == false
        end

        # Mock cleanup in mktempdir (never touches real /dev/shm)
        mktempdir() do td
            touch(joinpath(td, "strata_evb_" * string(self_pid)))
            touch(joinpath(td, "strata_evb_1"))
            touch(joinpath(td, "strata_evb_99999"))
            touch(joinpath(td, "strata_evb_custom"))
            touch(joinpath(td, "strata_wb_99999"))
            unlinked = String[]
            alive_fn = pid -> (pid == Int32(1) || pid == self_pid)
            unlink_fn = name -> (push!(unlinked, name); Cint(0))
            n = _TestElementViewerBeam._beam_cleanup_stale_shm_in!(td, alive_fn, unlink_fn, self_pid)
            @test n == 1
            @test unlinked == ["/strata_evb_99999"]
        end
    end
end
