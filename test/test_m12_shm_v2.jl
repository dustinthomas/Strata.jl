[... earlier output omitted: 628 lines, 32471 characters dropped from the start ...]
                    Strata._shm_atomic_store32!(p, Strata.SHM_RPC_OFF_RESULT1, reinterpret(UInt32, -1.0f0))
                    Strata._shm_atomic_store32!(p, Strata.SHM_RPC_OFF_RESULT1, reinterpret(UInt32, fk))
                    rseq += UInt32(2)
                    Strata._shm_atomic_store32_sc!(p, Strata.SHM_RPC_OFF_RESP_SEQ, rseq)
                end
                done[] = true
            end
            for _ in 1:20000
                st = shm_rpc_progress(host, 1)
                if st.status == UInt8(RPC_DONE) && st.result0 != st.result1
                    Threads.atomic_add!(torn, 1)
                end
                done[] && break
            end
            wait(writer)
            println("TORN=", torn[])
            return torn[] == 0 ? 0 : 1
        end
        exit(_run_f2_mt())
        """
        jparts_f2 = _shm_test_julia_cmd_parts()
        out = read(`$jparts_f2 -t 2 --startup-file=no --project=$proj_dir -e $mt_script`, String)
        @test occursin("TORN=0", out)

        # Two-thread (-t 2) changing-seq 64-retry exhaustion check (#62/#65):
        # Writer continuously bumps seq even->odd->even (never stuck odd) with a wide mid-write torn window;
        # shm_rpc_progress must hit the 64-retry cap and fail-close rather than returning torn payloads.
        exhaust_script = """
        using Strata
        function _run_f2_exhaust()
            spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8,
                           table_rows = 2, table_cols = 2, table_cell_bytes = 16, rpc_slots = 2)
            host, worker = shm_create_inmemory(spec)

            # Phase A: HOST_SEQ changing even->odd->even on slot 1
            p1 = Strata._shm_rpc_slot_ptr(host, 1)
            rid_h = UInt32(77)
            stop_h = Threads.Atomic{Bool}(false)
            started_h = Threads.Atomic{Bool}(false)
            writer_h = Threads.@spawn begin
                hseq = UInt32(0)
                k = 0
                while !stop_h[]
                    k += 1
                    fk = Float32((k % 10000) + 1)
                    Strata._shm_atomic_store32_sc!(p1, Strata.SHM_RPC_OFF_HOST_SEQ, hseq + UInt32(1))
                    Strata._shm_atomic_store32!(p1, Strata.SHM_RPC_OFF_REQ_ID, rid_h)
                    Strata._shm_atomic_store32!(p1, Strata.SHM_RPC_OFF_CMD_KIND, UInt32(7))
                    Strata._shm_atomic_store32!(p1, Strata.SHM_RPC_OFF_ARG0, reinterpret(UInt32, fk))
                    for _ in 1:8
                        Strata._shm_atomic_store32!(p1, Strata.SHM_RPC_OFF_ARG1, reinterpret(UInt32, -1.0f0))
                    end
                    Strata._shm_atomic_store32!(p1, Strata.SHM_RPC_OFF_ARG1, reinterpret(UInt32, fk))
                    hseq += UInt32(2)
                    Strata._shm_atomic_store32_sc!(p1, Strata.SHM_RPC_OFF_HOST_SEQ, hseq)
                    k >= 100 && (started_h[] = true)
                end
            end
            while !started_h[]
                yield()
            end
            host_fail_closed = 0
            host_torn = 0
            host_bad = 0
            reads_h = 0
            t0 = time()
            while reads_h < 2_000_000 && (time() - t0) < 5.0
                st = shm_rpc_progress(host, 1)
                reads_h += 1
                if st.status == UInt8(RPC_IDLE)
                    if st.req_id != UInt32(0) || st.arg0 != 0.0f0 || st.arg1 != 0.0f0
                        host_bad += 1
                    end
                    host_fail_closed += 1
                else
                    if st.req_id != rid_h || st.arg0 != st.arg1 || st.arg0 <= 0.0f0
                        host_torn += 1
                    end
                end
                (reads_h >= 250_000 && host_fail_closed >= 20 && (time() - t0) >= 0.4) && break
            end
            stop_h[] = true
            wait(writer_h)
            host_seq_final = Strata._shm_atomic_load32_sc(p1, Strata.SHM_RPC_OFF_HOST_SEQ)

            # Phase B: RESP_SEQ changing even->odd->even on slot 2
            rid_r = shm_send_rpc!(host, 2, UInt16(5); arg0 = 7.0f0, arg1 = 8.0f0)
            p2 = Strata._shm_rpc_slot_ptr(worker, 2)
            stop_r = Threads.Atomic{Bool}(false)
            started_r = Threads.Atomic{Bool}(false)
            writer_r = Threads.@spawn begin
                rseq = UInt32(0)
                k = 0
                while !stop_r[]
                    k += 1
                    fk = Float32((k % 10000) + 1)
                    Strata._shm_atomic_store32_sc!(p2, Strata.SHM_RPC_OFF_RESP_SEQ, rseq + UInt32(1))
                    Strata._shm_atomic_store32!(p2, Strata.SHM_RPC_OFF_RESP_REQ_ID, rid_r)
                    Strata._shm_atomic_store32!(p2, Strata.SHM_RPC_OFF_STATUS, UInt32(RPC_DONE))
                    Strata._shm_atomic_store32!(p2, Strata.SHM_RPC_OFF_PROGRESS, reinterpret(UInt32, 1.0f0))
                    Strata._shm_atomic_store32!(p2, Strata.SHM_RPC_OFF_RESULT0, reinterpret(UInt32, fk))
                    for _ in 1:8
                        Strata._shm_atomic_store32!(p2, Strata.SHM_RPC_OFF_RESULT1, reinterpret(UInt32, -1.0f0))
                    end
                    Strata._shm_atomic_store32!(p2, Strata.SHM_RPC_OFF_RESULT1, reinterpret(UInt32, fk))
                    rseq += UInt32(2)
                    Strata._shm_atomic_store32_sc!(p2, Strata.SHM_RPC_OFF_RESP_SEQ, rseq)
                    k >= 100 && (started_r[] = true)
                end
            end
            while !started_r[]
                yield()
            end
            resp_fail_closed = 0
            resp_torn = 0
            resp_bad = 0
            reads_r = 0
            t1 = time()
            while reads_r < 2_000_000 && (time() - t1) < 5.0
                st = shm_rpc_progress(host, 2)
                reads_r += 1
                if st.status == UInt8(RPC_RUNNING)
                    if st.req_id != rid_r || st.progress != 0.0f0 || st.result0 != 0.0f0 || st.result1 != 0.0f0
                        resp_bad += 1
                    end
                    resp_fail_closed += 1
                elseif st.status == UInt8(RPC_DONE)
                    if st.req_id != rid_r || st.result0 != st.result1 || st.result0 <= 0.0f0
                        resp_torn += 1
                    end
                else
                    resp_bad += 1
                end
                (reads_r >= 20_000 && resp_fail_closed >= 5) && break
            end
            stop_r[] = true
            wait(writer_r)
            resp_seq_final = Strata._shm_atomic_load32_sc(p2, Strata.SHM_RPC_OFF_RESP_SEQ)

            shm_close!(worker)
            shm_close!(host)
            println("HOST_SEQ=", host_seq_final, " HOST_FAIL_CLOSED=", host_fail_closed,
                    " HOST_TORN=", host_torn, " HOST_BAD=", host_bad)
            println("RESP_SEQ=", resp_seq_final, " RESP_FAIL_CLOSED=", resp_fail_closed,
                    " RESP_TORN=", resp_torn, " RESP_BAD=", resp_bad)
            ok = host_seq_final > 200 && host_fail_closed > 0 && host_torn == 0 && host_bad == 0 &&
                 resp_seq_final > 200 && resp_fail_closed > 0 && resp_torn == 0 && resp_bad == 0
            return ok ? 0 : 1
        end
        exit(_run_f2_exhaust())
        """
        exhaust_buf = IOBuffer()
        exhaust_proc = run(pipeline(ignorestatus(`$jparts_f2 -t 2 --startup-file=no --project=$proj_dir -e $exhaust_script`); stdout = exhaust_buf, stderr = stderr))
        exhaust_out = String(take!(exhaust_buf))
        @test exhaust_proc.exitcode == 0
        @test occursin(r"HOST_FAIL_CLOSED=[1-9]\d*", exhaust_out)
        @test occursin("HOST_TORN=0", exhaust_out)
        @test occursin("HOST_BAD=0", exhaust_out)
        @test occursin(r"RESP_FAIL_CLOSED=[1-9]\d*", exhaust_out)
        @test occursin("RESP_TORN=0", exhaust_out)
        @test occursin("RESP_BAD=0", exhaust_out)
    end

    @testset "F3 (#100): Concurrent RPC Callers, Serialization, Timeout & Worker Death" begin
        proj_dir = normpath(joinpath(@__DIR__, ".."))
        jparts = _shm_test_julia_cmd_parts()

        # 1. Multi-threaded (-t 4) concurrent shm_send_rpc! across 4 slots + same-slot seqlock race
        send_race_script = """
        using Strata
        @assert Threads.nthreads() >= 4
        function _run_f3_send_race()
            # Part A: 4 threads x 15,000 sends across 4 slots -> all 60,000 req_ids must be unique & non-zero
            spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8, rpc_slots = 4)
            host, worker = shm_create_inmemory(spec)
            N = 15_000
            ready = Threads.Atomic{Int}(0)
            per_thread = [Vector{UInt32}(undef, N) for _ in 1:4]
            tasks = [Threads.@spawn begin
                ids = per_thread[t]
                Threads.atomic_add!(ready, 1)
                while ready[] < 4
                    yield()
                end
                for k in 1:N
                    ids[k] = shm_send_rpc!(host, t, UInt16(t); arg0 = Float32(t), arg1 = Float32(k), supersede = true)
                end
            end for t in 1:4]
            for tk in tasks
                wait(tk)
            end
            all_ids = UInt32[]
            for t in 1:4
                append!(all_ids, per_thread[t])
            end
            uniq_4 = length(Set(all_ids))
            nonzero_4 = count(>(UInt32(0)), all_ids)
            shm_close!(worker)
            shm_close!(host)

            # Part B: 2 host callers + 1 worker polling on a SINGLE slot (rpc_slots = 1)
            spec1 = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8, rpc_slots = 1)
            host1, worker1 = shm_create_inmemory(spec1)
            M = 20_000
            ready1 = Threads.Atomic{Int}(0)
            done1 = Threads.Atomic{Int}(0)
            ids1 = [Vector{UInt32}(undef, M) for _ in 1:2]
            torn_count = Threads.Atomic{Int}(0)
            seen_valid = Threads.Atomic{Int}(0)
            wt = Threads.@spawn begin
                Threads.atomic_add!(ready1, 1)
                while ready1[] < 3
                    yield()
                end
                while done1[] < 2 || (seen_valid[] == 0 && torn_count[] == 0)
                    st = shm_rpc_progress(worker1, 1)
                    if st.req_id != UInt32(0)
                        if st.arg0 != st.arg1 || Int(trunc(st.arg0)) ÷ 100_000 != Int(st.cmd_kind)
                            Threads.atomic_add!(torn_count, 1)
                        else
                            Threads.atomic_add!(seen_valid, 1)
                        end
                    end
                end
            end
            ht = [Threads.@spawn begin
                vec = ids1[cid]
                Threads.atomic_add!(ready1, 1)
                while ready1[] < 3
                    yield()
                end
                for k in 1:M
                    val = Float32(cid * 100_000 + k)
                    vec[k] = shm_send_rpc!(host1, 1, UInt16(cid); arg0 = val, arg1 = val, supersede = true)
                end
                Threads.atomic_add!(done1, 1)
            end for cid in 1:2]
            for tk in ht
                wait(tk)
            end
            wait(wt)
            all_ids1 = vcat(ids1[1], ids1[2])
            uniq_1 = length(Set(all_ids1))
            nonzero_1 = count(>(UInt32(0)), all_ids1)
            shm_close!(worker1)
            shm_close!(host1)

            println("UNIQ4=", uniq_4, " NONZERO4=", nonzero_4,
                    " UNIQ1=", uniq_1, " NONZERO1=", nonzero_1,
                    " TORN1=", torn_count[], " SEEN1=", seen_valid[])
            ok = (uniq_4 == 4 * N && nonzero_4 == 4 * N &&
                  uniq_1 == 2 * M && nonzero_1 == 2 * M &&
                  torn_count[] == 0 && seen_valid[] > 0)
            return ok ? 0 : 1
        end
        exit(_run_f3_send_race())
        """
        race_buf = IOBuffer()
        race_proc = run(pipeline(ignorestatus(`$jparts -t 4 --startup-file=no --project=$proj_dir -e $send_race_script`); stdout = race_buf, stderr = stderr))
        race_out = String(take!(race_buf))
        @test race_proc.exitcode == 0
        @test occursin("UNIQ4=60000", race_out)
        @test occursin("NONZERO4=60000", race_out)
        @test occursin("UNIQ1=40000", race_out)
        @test occursin("NONZERO1=40000", race_out)
        @test occursin("TORN1=0", race_out)

        # 2. Multi-threaded (-t 4) concurrent shm_rpc_call! on a SINGLE slot (rpc_slots = 1)
        call_race_script = """
        using Strata
        @assert Threads.nthreads() >= 4
        function _run_f3_call_race()
            spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8, rpc_slots = 1)
            host, worker = shm_create_inmemory(spec)
            stop_w = Threads.Atomic{Bool}(false)
            ready = Threads.Atomic{Int}(0)
            wt = Threads.@spawn begin
                last_seen = UInt32(0)
                Threads.atomic_add!(ready, 1)
                while ready[] < 4
                    yield()
                end
                while !stop_w[]
                    st = shm_rpc_progress(worker, 1)
                    if st.req_id != UInt32(0) && st.req_id != last_seen && st.status == UInt8(RPC_RUNNING)
                        last_seen = st.req_id
                        shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0;
                                               req_id = st.req_id,
                                               result0 = st.arg0 * 3.0f0 + st.arg1,
                                               result1 = Float32(st.cmd_kind))
                    end
                end
            end

            N = 200
            per_rids = [Vector{UInt32}(undef, N) for _ in 1:3]
            timeouts = Threads.Atomic{Int}(0)
            mismatches = Threads.Atomic{Int}(0)
            bad_ids = Threads.Atomic{Int}(0)

            callers = [Threads.@spawn begin
                rids = per_rids[cid]
                Threads.atomic_add!(ready, 1)
                while ready[] < 4
                    yield()
                end
                for k in 1:N
                    a0 = Float32(cid * 1000 + k)
                    a1 = Float32(k)
                    st = shm_rpc_call!(host, 1, UInt16(cid); arg0 = a0, arg1 = a1, timeout_ms = 5000.0)
                    rids[k] = st.req_id
                    if st.req_id == UInt32(0)
                        Threads.atomic_add!(bad_ids, 1)
                    end
                    if st.status != UInt8(RPC_DONE)
                        Threads.atomic_add!(timeouts, 1)
                    elseif st.result0 != (a0 * 3.0f0 + a1) || st.result1 != Float32(cid)
                        Threads.atomic_add!(mismatches, 1)
                    end
                end
            end for cid in 1:3]
            for tk in callers
                wait(tk)
            end
            stop_w[] = true
            wait(wt)

            all_rids = vcat(per_rids[1], per_rids[2], per_rids[3])
            uniq = length(Set(all_rids))
            unlocked = !islocked(host.rpc_lock)
            shm_close!(worker)
            shm_close!(host)
            println("TIMEOUTS=", timeouts[], " MISMATCHES=", mismatches[], " BAD_IDS=", bad_ids[],
                    " UNIQ=", uniq, " UNLOCKED=", unlocked)
            ok = (timeouts[] == 0 && mismatches[] == 0 && bad_ids[] == 0 && uniq == 3 * N && unlocked)
            return ok ? 0 : 1
        end
        exit(_run_f3_call_race())
        """
        call_buf = IOBuffer()
        call_proc = run(pipeline(ignorestatus(`$jparts -t 4 --startup-file=no --project=$proj_dir -e $call_race_script`); stdout = call_buf, stderr = stderr))
        call_out = String(take!(call_buf))
        @test call_proc.exitcode == 0
        @test occursin("TIMEOUTS=0", call_out)
        @test occursin("MISMATCHES=0", call_out)
        @test occursin("BAD_IDS=0", call_out)
        @test occursin("UNIQ=600", call_out)
        @test occursin("UNLOCKED=true", call_out)

        # 3. Cooperative multi-task (@async on current thread) concurrent shm_rpc_call! on a SINGLE slot
        spec1 = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8, rpc_slots = 1)
        host, worker = shm_create_inmemory(spec1)
        try
            stop_coop = Ref(false)
            w_coop = @async begin
                last_seen = UInt32(0)
                while !stop_coop[]
                    st = shm_rpc_progress(worker, 1)
                    if st.req_id != UInt32(0) && st.req_id != last_seen && st.status == UInt8(RPC_RUNNING)
                        last_seen = st.req_id
                        shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0;
                                               req_id = st.req_id,
                                               result0 = st.arg0 + st.arg1 * 10.0f0,
                                               result1 = Float32(st.cmd_kind))
                    else
                        yield()
                    end
                end
            end
            coop_rids = UInt32[]
            coop_tasks = [@async begin
                local_rids = UInt32[]
                for k in 1:50
                    a0 = Float32(cid * 100 + k)
                    a1 = Float32(k)
                    st = shm_rpc_call!(host, 1, UInt16(cid); arg0 = a0, arg1 = a1, timeout_ms = 5000.0)
                    @test st.req_id != UInt32(0)
                    @test st.status == UInt8(RPC_DONE)
                    @test st.result0 == (a0 + a1 * 10.0f0)
                    @test st.result1 == Float32(cid)
                    push!(local_rids, st.req_id)
                end
                local_rids
            end for cid in 1:4]
            for tk in coop_tasks
                append!(coop_rids, fetch(tk))
            end
            stop_coop[] = true
            wait(w_coop)
            @test length(coop_rids) == 200
            @test length(Set(coop_rids)) == 200
            @test !islocked(host.rpc_lock)

            # 4. Timeout non-deadlock & edge cases (timeout_ms = 25.0, NaN, -1.0)
            t_c1 = @async shm_rpc_call!(host, 1, UInt16(1); arg0 = 11.0f0, timeout_ms = 25.0)
            while shm_rpc_progress(worker, 1).req_id == UInt32(0)
                yield()
            end
            t_c2 = @async shm_rpc_call!(host, 1, UInt16(2); arg0 = 22.0f0, timeout_ms = 5000.0)
            st_to1 = fetch(t_c1)
            @test st_to1.status == UInt8(RPC_FAILED)
            @test st_to1.req_id != UInt32(0)
            while !istaskdone(t_c2)
                stp = shm_rpc_progress(worker, 1)
                if stp.req_id != UInt32(0) && stp.cmd_kind == UInt16(2)
                    shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0;
                                           req_id = stp.req_id, result0 = 44.0f0)
                    break
                end
                yield()
            end
            st_to2 = fetch(t_c2)
            @test st_to2.status == UInt8(RPC_DONE)
            @test st_to2.result0 == 44.0f0
            @test !islocked(host.rpc_lock)

            st_nan = shm_rpc_call!(host, 1, UInt16(3); timeout_ms = NaN)
            @test st_nan.status == UInt8(RPC_FAILED)
            @test !islocked(host.rpc_lock)
            st_neg = shm_rpc_call!(host, 1, UInt16(3); timeout_ms = -1.0)
            @test st_neg.status == UInt8(RPC_FAILED)
            @test !islocked(host.rpc_lock)

            # 5a. Worker death non-deadlock: SHM_STATUS_STOPPED
            shm_worker_heartbeat!(worker, SHM_STATUS_READY)
            prev_rid = shm_rpc_progress(worker, 1).req_id
            t_dead_status = @async shm_rpc_call!(host, 1, UInt16(5); arg0 = 55.0f0, timeout_ms = 10_000.0)
            while !istaskdone(t_dead_status) && shm_rpc_progress(worker, 1).req_id == prev_rid
                yield()
            end
            t_kill0 = time()
            shm_worker_heartbeat!(worker, SHM_STATUS_STOPPED)
            st_dead = fetch(t_dead_status)
            dt_dead = time() - t_kill0
            @test st_dead.status == UInt8(RPC_FAILED)
            @test dt_dead < 1.0
            @test !islocked(host.rpc_lock)

            st_pre_stopped = shm_rpc_call!(host, 1, UInt16(5); arg0 = 56.0f0, timeout_ms = 10_000.0)
            @test st_pre_stopped.status == UInt8(RPC_FAILED)
            @test st_pre_stopped.req_id == UInt32(0)
            @test !islocked(host.rpc_lock)

            shm_worker_heartbeat!(worker, SHM_STATUS_READY)
            prev_rid2 = shm_rpc_progress(worker, 1).req_id
            t_recover = @async shm_rpc_call!(host, 1, UInt16(6); arg0 = 66.0f0, timeout_ms = 5000.0)
            while !istaskdone(t_recover)
                stp = shm_rpc_progress(worker, 1)
                if stp.req_id != prev_rid2 && stp.cmd_kind == UInt16(6)
                    shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0;
                                           req_id = stp.req_id, result0 = 132.0f0)
                    break
                end
                yield()
            end
            st_rec = fetch(t_recover)
            @test st_rec.status == UInt8(RPC_DONE)
            @test st_rec.result0 == 132.0f0
            @test !islocked(host.rpc_lock)

            # 5b. Worker death non-deadlock: real OS process SIGKILL (explicit worker_pid & header SHM_OFF_WORKER_PID)
            if !Sys.iswindows()
                child_pid1 = Strata._shm_launch_supervised("exec sleep 30", "")
                @test child_pid1 > Int32(0)
                try
                    prev_r = shm_rpc_progress(worker, 1).req_id
                    t_pid1 = @async shm_rpc_call!(host, 1, UInt16(7); arg0 = 77.0f0, timeout_ms = 10_000.0, worker_pid = child_pid1)
                    while !istaskdone(t_pid1) && shm_rpc_progress(worker, 1).req_id == prev_r
                        yield()
                    end
                    t_k1 = time()
                    ccall(:kill, Cint, (Int32, Cint), child_pid1, Cint(9))
                    st_p1 = fetch(t_pid1)
                    @test st_p1.status == UInt8(RPC_FAILED)
                    @test (time() - t_k1) < 1.0
                    @test !islocked(host.rpc_lock)
                finally
                    ccall(:kill, Cint, (Int32, Cint), child_pid1, Cint(9))
                    ccall(:waitpid, Int32, (Int32, Ptr{Cint}, Cint), child_pid1, C_NULL, Cint(0))
                end

                child_pid2 = Strata._shm_launch_supervised("exec sleep 30", "")
                @test child_pid2 > Int32(0)
                try
                    Strata._shm_atomic_store!(worker.base_ptr, Strata.SHM_OFF_WORKER_PID, UInt64(child_pid2))
                    prev_r2 = shm_rpc_progress(worker, 1).req_id
                    t_pid2 = @async shm_rpc_call!(host, 1, UInt16(8); arg0 = 88.0f0, timeout_ms = 10_000.0)
                    while !istaskdone(t_pid2) && shm_rpc_progress(worker, 1).req_id == prev_r2
                        yield()
                    end
                    t_k2 = time()
                    ccall(:kill, Cint, (Int32, Cint), child_pid2, Cint(9))
                    st_p2 = fetch(t_pid2)
                    @test st_p2.status == UInt8(RPC_FAILED)
                    @test (time() - t_k2) < 1.0
                    @test !islocked(host.rpc_lock)
                finally
                    Strata._shm_atomic_store!(worker.base_ptr, Strata.SHM_OFF_WORKER_PID, UInt64(getpid()))
                    ccall(:kill, Cint, (Int32, Cint), child_pid2, Cint(9))
                    ccall(:waitpid, Int32, (Int32, Ptr{Cint}, Cint), child_pid2, C_NULL, Cint(0))
                end
            else
                @info "SIGKILL worker-death RPC checks skipped: real process signals require a non-Windows OS"
                @test_skip child_pid1 > Int32(0)
                @test_skip st_p1.status == UInt8(RPC_FAILED)
                @test_skip (time() - t_k1) < 1.0
                @test_skip !islocked(host.rpc_lock)
                @test_skip child_pid2 > Int32(0)
                @test_skip st_p2.status == UInt8(RPC_FAILED)
                @test_skip (time() - t_k2) < 1.0
                @test_skip !islocked(host.rpc_lock)
            end

            # 6. In-flight cancellation does not deadlock (shm_rpc_cancel! stays lock-free)
            prev_rc = shm_rpc_progress(worker, 1).req_id
            t_cancel = @async shm_rpc_call!(host, 1, UInt16(4); arg0 = 7.0f0, timeout_ms = 5000.0)
            while !istaskdone(t_cancel) && shm_rpc_progress(worker, 1).req_id == prev_rc
                yield()
            end
            @test shm_rpc_cancel!(host, 1)
            st_w_c = shm_rpc_progress(worker, 1)
            @test st_w_c.cancel_flag == UInt8(1)
            @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_CANCELLED), 0.25f0; req_id = st_w_c.req_id)
            st_c = fetch(t_cancel)
            @test st_c.status == UInt8(RPC_CANCELLED)
            @test !islocked(host.rpc_lock)

            # 6b. Two-bridge independence (kills M5: single module-level lock across bridges)
            host_a, worker_a = shm_create_inmemory(spec1)
            host_b, worker_b = shm_create_inmemory(spec1)
            try
                a_returned = Ref(false)
                events = Symbol[]
                task_a = @async begin
                    st = shm_rpc_call!(host_a, 1, UInt16(1); arg0 = 1.0f0, timeout_ms = 500.0)
                    a_returned[] = true
                    push!(events, :a_done)
                    st
                end
                # Wait until bridge A is definitely holding its lock inside shm_rpc_call!
                while shm_rpc_progress(worker_a, 1).req_id == UInt32(0)
                    yield()
                end
                w_b = @async begin
                    while true
                        stp = shm_rpc_progress(worker_b, 1)
                        if stp.req_id != UInt32(0)
                            shm_worker_update_rpc!(worker_b, 1, UInt8(RPC_DONE), 1.0f0;
                                                   req_id = stp.req_id, result0 = 42.0f0)
                            break
                        end
                        yield()
                    end
                end
                st_b = shm_rpc_call!(host_b, 1, UInt16(2); arg0 = 21.0f0, timeout_ms = 5000.0)
                b_finished_before_a = !a_returned[]
                push!(events, :b_done)
                # Now unblock bridge A so the passing case completes immediately without waiting for timeout
                stp_a = shm_rpc_progress(worker_a, 1)
                if stp_a.req_id != UInt32(0)
                    shm_worker_update_rpc!(worker_a, 1, UInt8(RPC_DONE), 1.0f0;
                                           req_id = stp_a.req_id, result0 = 2.0f0)
                end
                st_a = fetch(task_a)
                wait(w_b)
                @test st_b.status == UInt8(RPC_DONE)
                @test st_b.result0 == 42.0f0
                @test b_finished_before_a
                @test events == [:b_done, :a_done]
                @test st_a.status == UInt8(RPC_DONE)
                @test st_a.result0 == 2.0f0
                @test !islocked(host_a.rpc_lock)
                @test !islocked(host_b.rpc_lock)
            finally
                shm_close!(worker_b)
                shm_close!(host_b)
                shm_close!(worker_a)
                shm_close!(host_a)
            end

            # 7. Zero-allocation & zero-dynamic-dispatch checks
            shm_rpc_call!(host, 1, UInt16(1); arg0 = 1.0f0, timeout_ms = 0.0)
            @test (@allocated shm_rpc_call!(host, 1, UInt16(1); arg0 = 1.0f0, timeout_ms = 0.0)) == 0

            # A1 Required Test (a): deterministic refuse-while-busy (red on 617453fb)
            rid_a = shm_send_rpc!(host, 1, UInt16(1); arg0 = 11.0f0)
            @test rid_a != UInt32(0)
            rid_b = shm_send_rpc!(host, 1, UInt16(2); arg0 = 22.0f0)
            @test rid_b == UInt32(0)
            st_w_a = shm_rpc_progress(worker, 1)
            @test st_w_a.req_id == rid_a
            @test st_w_a.arg0 == 11.0f0
            @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = rid_a, result0 = 110.0f0)
            st_h_a = shm_rpc_progress(host, 1)
            @test st_h_a.req_id == rid_a
            @test st_h_a.status == UInt8(RPC_DONE)
            @test st_h_a.result0 == 110.0f0

            # A1 Condition 1 killer: free means consumed, NOT just terminal
            rid_c1_a = shm_send_rpc!(host, 1, UInt16(1); arg0 = 15.0f0)
            @test rid_c1_a != UInt32(0)
            @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = rid_c1_a, result0 = 150.0f0)
            # A has NOT called shm_rpc_progress yet -> B must be refused (0), A reads its own reply, then B succeeds
            @test shm_send_rpc!(host, 1, UInt16(2); arg0 = 25.0f0) == UInt32(0)
            st_c1_a = shm_rpc_progress(host, 1)
            @test st_c1_a.req_id == rid_c1_a
            @test st_c1_a.status == UInt8(RPC_DONE)
            @test st_c1_a.result0 == 150.0f0
            rid_c1_b = shm_send_rpc!(host, 1, UInt16(2); arg0 = 25.0f0)
            @test rid_c1_b != UInt32(0) && rid_c1_b != rid_c1_a
            @test shm_rpc_cancel!(host, 1)

            # A1 Condition 3 killer: forced wrap skips 0 without supersede
            saved_seq = host.rpc_seq
            host.rpc_seq = UInt64(0xfffffffe)
            w1 = shm_send_rpc!(host, 1, UInt16(1); arg0 = 1.0f0)
            @test w1 == UInt32(0xffffffff)
            @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = w1, result0 = 1.0f0)
            @test shm_rpc_progress(host, 1).req_id == w1
            w2 = shm_send_rpc!(host, 1, UInt16(1); arg0 = 2.0f0)
            @test w2 == UInt32(0x00000001)
            @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = w2, result0 = 2.0f0)
            @test shm_rpc_progress(host, 1).req_id == w2
            w3 = shm_send_rpc!(host, 1, UInt16(1); arg0 = 3.0f0)
            @test w3 == UInt32(0x00000002)
            @test shm_rpc_cancel!(host, 1)
            host.rpc_seq = saved_seq

            # A1 Condition 4 killer: shm_rpc_cancel! frees slot so next send succeeds without supersede
            rid_c4_a = shm_send_rpc!(host, 1, UInt16(3); arg0 = 31.0f0)
            @test rid_c4_a != UInt32(0)
            @test shm_send_rpc!(host, 1, UInt16(4); arg0 = 41.0f0) == UInt32(0)
            @test shm_rpc_cancel!(host, 1)
            rid_c4_b = shm_send_rpc!(host, 1, UInt16(4); arg0 = 41.0f0)
            @test rid_c4_b != UInt32(0) && rid_c4_b != rid_c4_a
            @test shm_rpc_cancel!(host, 1)

            # A1 Condition 5 killer: shm_rpc_call! retries refused send with yield(), 0 B alloc, busy-slot timeout -> RPC_FAILED
            rid_c5_hold = shm_send_rpc!(host, 1, UInt16(1); arg0 = 5.0f0)
            @test rid_c5_hold != UInt32(0)
            st_c5_busy = shm_rpc_call!(host, 1, UInt16(2); arg0 = 8.0f0, timeout_ms = 0.0, max_retries = 0)
            @test st_c5_busy.status == UInt8(RPC_FAILED)
            @test st_c5_busy.req_id == UInt32(0)
            @test !islocked(host.rpc_lock)
            @test shm_rpc_progress(worker, 1).req_id == rid_c5_hold
            @test shm_rpc_progress(worker, 1).cancel_flag == UInt8(0)
            @test (@allocated shm_rpc_call!(host, 1, UInt16(2); arg0 = 8.0f0, timeout_ms = 0.0, max_retries = 0)) == 0

            # Cooperative retry-with-yield counter test (no wall-clock)
            yield_steps = Ref(0)
            c5_done = Ref(false)
            releaser = @async begin
                for _ in 1:3
                    yield_steps[] += 1
                    yield()
                end
                @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = rid_c5_hold, result0 = 50.0f0)
                @test shm_rpc_progress(host, 1).req_id == rid_c5_hold
                while !c5_done[]
                    stp = shm_rpc_progress(worker, 1)
                    if stp.req_id != rid_c5_hold && stp.req_id != UInt32(0)
                        shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = stp.req_id, result0 = 88.0f0)
                        break
                    end
                    yield()
                end
            end
            st_c5_retry = shm_rpc_call!(host, 1, UInt16(2); arg0 = 8.0f0, timeout_ms = 500.0)
            c5_done[] = true
            wait(releaser)
            @test yield_steps[] == 3
            @test st_c5_retry.status == UInt8(RPC_DONE)
            @test st_c5_retry.result0 == 88.0f0
            @test !islocked(host.rpc_lock)

            function _c5_run_case(h::ShmBridge, w::ShmBridge, max_retries::Int, k::Int)
                hold = shm_send_rpc!(h, 1, UInt16(1); arg0 = 1.0f0)
                @assert hold != 0
                rel = @async begin
                    for _ in 1:k
                        yield()
                    end
                    shm_worker_update_rpc!(w, 1, UInt8(RPC_DONE), 1.0f0; req_id = hold, result0 = 1.0f0)
                    shm_rpc_progress(h, 1)                      # owner reads -> slot free
                    for _ in 1:10_000
                        stp = shm_rpc_progress(w, 1)
                        if stp.req_id != hold && stp.req_id != 0
                            shm_worker_update_rpc!(w, 1, UInt8(RPC_DONE), 1.0f0; req_id = stp.req_id, result0 = 88.0f0)
                            break
                        end
                        yield()
                    end
                end
                st = shm_rpc_call!(h, 1, UInt16(2); arg0 = 8.0f0, timeout_ms = 60_000.0, max_retries = max_retries)
                wait(rel)
                shm_rpc_cancel!(h, 1)
                return st
            end
            @testset "C5 retry counter (no wall clock)" begin
                st0 = _c5_run_case(host, worker, 0, 1)                    # max_retries = 0: one refused attempt, no yield, fail
                @test st0.status == UInt8(RPC_FAILED) && st0.req_id == UInt32(0)
                st_ok = _c5_run_case(host, worker, 4, 3)                  # releaser frees on the caller's 4th yield (1 to start it + 3 steps)
                @test st_ok.status == UInt8(RPC_DONE) && st_ok.result0 == 88.0f0
                st_short = _c5_run_case(host, worker, 3, 3)               # one retry short: deterministic FAILED
                @test st_short.status == UInt8(RPC_FAILED) && st_short.req_id == UInt32(0)
                @test (@allocated shm_rpc_call!(host, 1, UInt16(2); arg0 = 8.0f0, timeout_ms = 0.0, max_retries = 0)) == 0
                @test !islocked(host.rpc_lock)

                # Kills C5k (drop `_shm_rpc_worker_dead` from the busy-retry exit in `_shm_rpc_claim_with_retry!`)
                c5k_host, c5k_worker = shm_create_inmemory(spec1)
                try
                    shm_worker_heartbeat!(c5k_worker, SHM_STATUS_READY)
                    hold_c5k = shm_send_rpc!(c5k_host, 1, UInt16(1); arg0 = 1.0f0)
                    turns = Ref(0)
                    helper = @async begin
                        for t in 1:10
                            turns[] = t
                            t == 3 && shm_worker_heartbeat!(c5k_worker, SHM_STATUS_STOPPED)
                            yield()
                        end
                        shm_worker_update_rpc!(c5k_worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = hold_c5k)
                        shm_rpc_progress(c5k_host, 1)                   # owner reads -> slot free
                    end
                    st_c5k = shm_rpc_call!(c5k_host, 1, UInt16(2); arg0 = 2.0f0, timeout_ms = 60_000.0, max_retries = 1000)
                    turns_at_return = turns[]
                    wait(helper)
                    seen_c5k = shm_rpc_progress(c5k_worker, 1)
                    @testset "C5k busy-retry stops on worker death" begin
                        @test st_c5k.status == UInt8(RPC_FAILED)
                        @test st_c5k.req_id == UInt32(0)                # never claimed
                        @test seen_c5k.req_id == hold_c5k               # no request published after death
                        @test turns_at_return <= 4
                        @test !islocked(c5k_host.rpc_lock)
                    end
                finally
                    shm_close!(c5k_worker)
                    shm_close!(c5k_host)
                end
            end

            # A1 Condition 6 killer: timeout & InterruptException cancel+free own req_id only if slot still holds it
            # 6a: timeout_ms = 0.0 cancels & frees own req_id so next shm_rpc_call! succeeds without supersede
            st_c6_to = shm_rpc_call!(host, 1, UInt16(7); arg0 = 70.0f0, timeout_ms = 0.0)
            @test st_c6_to.status == UInt8(RPC_FAILED)
            @test st_c6_to.req_id != UInt32(0)
            @test shm_rpc_progress(worker, 1).cancel_flag == UInt8(1)
            @test !islocked(host.rpc_lock)
            c6_done = Ref(false)
            w_c6 = @async begin
                while !c6_done[]
                    stp = shm_rpc_progress(worker, 1)
                    if stp.req_id != st_c6_to.req_id && stp.req_id != UInt32(0)
                        shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = stp.req_id, result0 = 77.0f0)
                        break
                    end
                    yield()
                end
            end
            st_c6_next = shm_rpc_call!(host, 1, UInt16(8); arg0 = 77.0f0, timeout_ms = 500.0)
            c6_done[] = true
            wait(w_c6)
            @test st_c6_next.status == UInt8(RPC_DONE)
            @test st_c6_next.result0 == 77.0f0
            @test !islocked(host.rpc_lock)

            # 6b: InterruptException cancels & frees own req_id before rethrowing
            t_int = @async shm_rpc_call!(host, 1, UInt16(9); arg0 = 90.0f0, timeout_ms = 5000.0)
            while !istaskdone(t_int)
                stp = shm_rpc_progress(worker, 1)
                if stp.req_id != st_c6_next.req_id && stp.req_id != UInt32(0) && stp.cmd_kind == UInt16(9)
                    break
                end
                yield()
            end
            rid_int = shm_rpc_progress(worker, 1).req_id
            schedule(t_int, InterruptException(); error = true)
            threw_int = false
            try
                wait(t_int)
            catch e
                threw_int = (e isa TaskFailedException && e.task.exception isa InterruptException) || (e isa InterruptException)
            end
            @test threw_int
            @test !islocked(host.rpc_lock)
            @test shm_rpc_progress(worker, 1).cancel_flag == UInt8(1)
            rid_after_int = shm_send_rpc!(host, 1, UInt16(10); arg0 = 100.0f0)
            @test rid_after_int != UInt32(0) && rid_after_int != rid_int

            # 6c: _shm_rpc_cancel_if_current! does nothing if slot no longer holds that req_id
            Strata._shm_rpc_cancel_if_current!(host, 1, rid_after_int - UInt32(1))
            @test shm_rpc_progress(worker, 1).cancel_flag == UInt8(0)
            @test shm_send_rpc!(host, 1, UInt16(11); arg0 = 111.0f0) == UInt32(0)
            @test shm_rpc_cancel!(host, 1)

            @testset "PR121 review killers" begin
                # K1 (kills C1e: progress marks consumed on a non-terminal reply)
                # A RUNNING progress report read by the host must NOT free the slot.
                k1 = shm_send_rpc!(host, 1, UInt16(1); arg0 = 1.0f0)
                @test k1 != UInt32(0)
                @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_RUNNING), 0.5f0; req_id = k1)
                st_k1 = shm_rpc_progress(host, 1)
                @test st_k1.req_id == k1 && st_k1.status == UInt8(RPC_RUNNING) && st_k1.progress == 0.5f0
                @test shm_send_rpc!(host, 1, UInt16(2); arg0 = 2.0f0) == UInt32(0)
                @test shm_rpc_progress(worker, 1).req_id == k1
                @test shm_rpc_cancel!(host, 1)

                # K2 (kills C1c: boolean consumed flag instead of per-req_id)
                # A stale consumer (a progress/cancel that read the OLD req_id) storing it after a new claim
                # must not free the new request. Simulated deterministically via the internal store.
                k2a = shm_send_rpc!(host, 1, UInt16(1); arg0 = 3.0f0)
                @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = k2a, result0 = 30.0f0)
                @test shm_rpc_progress(host, 1).status == UInt8(RPC_DONE)
                k2b = shm_send_rpc!(host, 1, UInt16(2); arg0 = 4.0f0)
                @test k2b != UInt32(0) && k2b != k2a
                Strata._shm_rpc_consumed_store!(host, 1, k2a)          # late store from a stale reader of k2a
                @test shm_send_rpc!(host, 1, UInt16(3); arg0 = 5.0f0) == UInt32(0)
                @test shm_rpc_progress(worker, 1).req_id == k2b
                @test shm_rpc_cancel!(host, 1)

                # K3 (kills C1d: claim does not reset the consumed flag) — req_id reuse after wrap
                k3a = shm_send_rpc!(host, 1, UInt16(1); arg0 = 6.0f0)
                @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = k3a, result0 = 60.0f0)
                @test shm_rpc_progress(host, 1).req_id == k3a          # consumed = k3a
                saved = host.rpc_seq
                host.rpc_seq = UInt64(k3a) - UInt64(1)                 # next id == k3a again (as after a 2^32 wrap)
                k3b = shm_send_rpc!(host, 1, UInt16(2); arg0 = 7.0f0)
                @test k3b == k3a
                @test shm_send_rpc!(host, 1, UInt16(3); arg0 = 8.0f0) == UInt32(0)
                @test shm_rpc_progress(worker, 1).arg0 == 7.0f0
                host.rpc_seq = saved
                @test shm_rpc_cancel!(host, 1)

                # K3b (kills S2: supersede claim skips the consumed reset) — same reuse, via supersede
                k3c = shm_send_rpc!(host, 1, UInt16(1); arg0 = 6.5f0)
                @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = k3c, result0 = 65.0f0)
                @test shm_rpc_progress(host, 1).req_id == k3c
                saved = host.rpc_seq
                host.rpc_seq = UInt64(k3c) - UInt64(1)
                @test shm_send_rpc!(host, 1, UInt16(2); arg0 = 7.5f0, supersede = true) == k3c
                @test shm_send_rpc!(host, 1, UInt16(3); arg0 = 8.5f0) == UInt32(0)
                @test shm_rpc_progress(worker, 1).arg0 == 7.5f0
                host.rpc_seq = saved
                @test shm_rpc_cancel!(host, 1)

                # K4 (kills C2c: shm_rpc_call! does not hold rpc_lock across the exchange)
                # A supersede send issued while a call is in flight must wait for the call; the call gets ITS reply.
                t_call = @async shm_rpc_call!(host, 1, UInt16(4); arg0 = 9.0f0, timeout_ms = 5000.0)
                rc = UInt32(0)
                while (rc = shm_rpc_progress(worker, 1).req_id; rc == UInt32(0) || shm_rpc_progress(worker, 1).cmd_kind != UInt16(4))
                    yield()
                end
                t_sup = @async shm_send_rpc!(host, 1, UInt16(5); arg0 = 10.0f0, supersede = true)
                for _ in 1:20
                    yield()
                end
                @test !istaskdone(t_sup)                                  # blocked on rpc_lock
                @test shm_rpc_progress(worker, 1).req_id == rc            # call's request not clobbered
                @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = rc, result0 = 90.0f0)
                st_call = fetch(t_call)
                @test st_call.status == UInt8(RPC_DONE) && st_call.req_id == rc && st_call.result0 == 90.0f0
                rs = fetch(t_sup)
                @test rs != UInt32(0) && rs != rc
                @test shm_rpc_cancel!(host, 1)
                @test !islocked(host.rpc_lock)
            end

            # A1 Required Test (b) + Condition 2 killer (-t 4 subprocess):
            # -t 4 concurrent shm_send_rpc! on one slot (each non-zero rid gets its own reply tagged via arg0)
            # + 1000-round simultaneous 4-thread busy-check/claim atomicity check
            a1_mt_script = """
            using Strata
            @assert Threads.nthreads() >= 4
            function _run_a1_mt()
                # Part 1: Condition 2 killer (1000 rounds x 4 threads simultaneously claiming free slot 1)
                spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8, rpc_slots = 1)
                host, worker = shm_create_inmemory(spec)
                multi_winners = 0
                zero_winners = 0
                field_mismatch = 0
                round_rids = zeros(UInt32, 4)
                for r in 1:1000
                    fill!(round_rids, UInt32(0))
                    ready = Threads.Atomic{Int}(0)
                    ts = [Threads.@spawn begin
                        Threads.atomic_add!(ready, 1)
                        while ready[] < 4
                            yield()
                        end
                        round_rids[tid] = shm_send_rpc!(host, 1, UInt16(tid); arg0 = Float32(r * 10 + tid))
                    end for tid in 1:4]
                    for tk in ts
                        wait(tk)
                    end
                    winners = count(>(UInt32(0)), round_rids)
                    winners > 1 && (multi_winners += 1)
                    winners == 0 && (zero_winners += 1)
                    win_tid = findfirst(>(UInt32(0)), round_rids)
                    if win_tid !== nothing
                        st = shm_rpc_progress(worker, 1)
                        if st.req_id != round_rids[win_tid] || st.arg0 != Float32(r * 10 + win_tid)
                            field_mismatch += 1
                        end
                    end
                    shm_rpc_cancel!(host, 1)
                end

                # Part 2: Required Test (b) - 3 concurrent senders + 1 worker on single slot 1 (non-superseding)
                M_PER_T = 50
                stop_w = Threads.Atomic{Bool}(false)
                wt = Threads.@spawn begin
                    last_seen = UInt32(0)
                    while !stop_w[]
                        st = shm_rpc_progress(worker, 1)
                        if st.req_id != UInt32(0) && st.req_id != last_seen && st.status == UInt8(RPC_RUNNING)
                            last_seen = st.req_id
                            shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0;
                                                   req_id = st.req_id,
                                                   result0 = st.arg0 * 3.0f0,
                                                   result1 = Float32(st.cmd_kind))
                        end
                    end
                end
                per_rids = [Vector{UInt32}(undef, M_PER_T) for _ in 1:3]
                refused_count = Threads.Atomic{Int}(0)
                mismatches = Threads.Atomic{Int}(0)
                ready2 = Threads.Atomic{Int}(0)
                senders = [Threads.@spawn begin
                    rids = per_rids[cid]
                    Threads.atomic_add!(ready2, 1)
                    while ready2[] < 3
                        yield()
                    end
                    for k in 1:M_PER_T
                        tag = Float32(cid * 1000 + k)
                        rid = UInt32(0)
                        while rid == UInt32(0)
                            rid = shm_send_rpc!(host, 1, UInt16(cid); arg0 = tag)
                            if rid == UInt32(0)
                                Threads.atomic_add!(refused_count, 1)
                                yield()
                            end
                        end
                        rids[k] = rid
                        while true
                            st = shm_rpc_progress(host, 1)
                            if st.req_id == rid && st.status == UInt8(RPC_DONE)
                                if st.result0 != tag * 3.0f0 || st.result1 != Float32(cid)
                                    Threads.atomic_add!(mismatches, 1)
                                end
                                break
                            elseif st.req_id != UInt32(0) && st.req_id != rid
                                Threads.atomic_add!(mismatches, 1)
                                break
                            end
                            yield()
                        end
                    end
                end for cid in 1:3]
                for tk in senders
                    wait(tk)
                end
                stop_w[] = true
                wait(wt)
                all_rids = vcat(per_rids[1], per_rids[2], per_rids[3])
                uniq = length(Set(all_rids))
                shm_close!(worker)
                shm_close!(host)
                println("MULTI_WIN=", multi_winners, " ZERO_WIN=", zero_winners,
                        " FIELD_MIS=", field_mismatch, " UNIQ=", uniq,
                        " MISMATCH=", mismatches[], " REFUSED=", refused_count[])
                ok = (multi_winners == 0 && zero_winners == 0 && field_mismatch == 0 &&
                      uniq == 3 * M_PER_T && mismatches[] == 0 && refused_count[] > 0)
                return ok ? 0 : 1
            end
            exit(_run_a1_mt())
            """
            a1_buf = IOBuffer()
            a1_proc = run(pipeline(ignorestatus(`$jparts -t 4 --startup-file=no --project=$proj_dir -e $a1_mt_script`); stdout = a1_buf, stderr = stderr))
            a1_out = String(take!(a1_buf))
            @test a1_proc.exitcode == 0
            @test occursin("MULTI_WIN=0", a1_out)
            @test occursin("ZERO_WIN=0", a1_out)
            @test occursin("FIELD_MIS=0", a1_out)
            @test occursin("UNIQ=150", a1_out)
            @test occursin("MISMATCH=0", a1_out)
            if @isdefined(assert_zero_dynamic_dispatch)
                _worker_update_dispatch(b, s, st, p, id) = shm_worker_update_rpc!(b, s, st, p; req_id = id)
                assert_zero_dynamic_dispatch(shm_send_rpc!, (ShmBridge, Int, UInt16))
                assert_zero_dynamic_dispatch(shm_rpc_progress, (ShmBridge, Int))
                assert_zero_dynamic_dispatch(shm_rpc_cancel!, (ShmBridge, Int))
                assert_zero_dynamic_dispatch(_worker_update_dispatch, (ShmBridge, Int, UInt8, Float32, UInt32))
                assert_zero_dynamic_dispatch(shm_rpc_call!, (ShmBridge, Int, UInt16))
            end
        finally
            shm_close!(worker)
            shm_close!(host)
        end
    end
end
