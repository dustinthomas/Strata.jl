using Test
using Strata

function _shm_test_julia_cmd_parts()::Vector{String}
    jcmd = Base.julia_cmd()
    parts = String[jcmd.exec[1]]
    for a in jcmd.exec[2:end]
        (startswith(a, "--startup-file") || startswith(a, "--project")) && continue
        push!(parts, a)
    end
    if Base.JLOptions().warn_overwrite == 1 && !any(a -> startswith(a, "--warn-overwrite"), parts)
        push!(parts, "--warn-overwrite=yes")
    end
    return parts
end

@testset "M12-S6: ShmBridge v2 (Tables, Async RPC, Auto-Restart, shm-sysimage)" begin
    @testset "Backward-Compatible M9 Layout & Additive v2 Geometry" begin
        s1 = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 64, tex_w = 16, tex_h = 16)
        l1 = compute_shm_layout(s1)
        @test l1.table_off == Int64(0)
        @test l1.rpc_off == Int64(0)

        s2 = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 64, tex_w = 16, tex_h = 16,
                     table_rows = 4, table_cols = 3, table_cell_bytes = 24, rpc_slots = 4)
        l2 = compute_shm_layout(s2)
        @test l2.total_bytes > l1.total_bytes
        @test l2.table_off > Int64(0)
        @test l2.rpc_off > Int64(0)
        @test isbitstype(ShmRpcState)
    end

    @testset "Table Channel Publish/Read (0 B/frame) & Stride Alignment" begin
        spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8,
                       table_rows = 3, table_cols = 2, table_cell_bytes = 13, rpc_slots = 4)
        host, worker = shm_create_inmemory(spec)

        # Publish string table from worker, read from host (non-multiple-of-4 table_cell_bytes)
        cells = ["Name" "Val"; "Temp" "312.5K"; "Press" "1.0e-7"]
        @test shm_publish_table!(worker, cells)
        @test shm_reader_table_cell(host, 2, 1) == "Temp"
        @test shm_reader_table_cell(host, 2, 2) == "312.5K"
        @test shm_reader_table_cell(host, 3, 2) == "1.0e-7"

        # Zero-alloc byte buffer read
        scratch = zeros(UInt8, 32)
        function _read_tbl_0b!(dst, h)
            return shm_reader_table_cell!(dst, h, 2, 2)
        end
        n0 = _read_tbl_0b!(scratch, host)
        @test n0 == Int32(6)
        @test (@allocated _read_tbl_0b!(scratch, host)) == 0

        shm_close!(worker)
        shm_close!(host)
    end

    @testset "B1: Unique Non-Zero RPC req_id & Wraparound" begin
        spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8, rpc_slots = 4)
        host, worker = shm_create_inmemory(spec)

        ids = Set{UInt32}()
        for i in 1:1000
            rid = shm_send_rpc!(host, 1, UInt16(i & 0xff); arg0 = Float32(i), supersede = true)
            @test rid > UInt32(0)
            push!(ids, rid)
        end
        @test length(ids) == 1000

        # Verify wraparound skips 0
        @atomic host.rpc_seq = UInt64(0xfffffffe)
        @test shm_send_rpc!(host, 1, UInt16(1); supersede = true) == UInt32(0xffffffff)
        @test shm_send_rpc!(host, 1, UInt16(1); supersede = true) == UInt32(0x00000001)
        @test shm_send_rpc!(host, 1, UInt16(1); supersede = true) == UInt32(0x00000002)

        shm_close!(worker)
        shm_close!(host)
    end

    @testset "B2: Single-Writer Atomic RPC, Races & Zero Allocations" begin
        spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8, rpc_slots = 4)
        host, worker = shm_create_inmemory(spec)

        # Normal lifecycle
        req_id = shm_send_rpc!(host, 1, UInt16(7); arg0 = 1.5f0, arg1 = 2.5f0)
        @test req_id > UInt32(0)
        r0 = shm_rpc_progress(host, 1)
        @test r0.req_id == req_id
        @test r0.status == UInt8(RPC_RUNNING)

        @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_RUNNING), 0.5f0; result0 = 3.0f0, req_id = req_id)
        r1 = shm_rpc_progress(host, 1)
        @test isapprox(r1.progress, 0.5f0)
        @test isapprox(r1.result0, 3.0f0)

        # Host cancel after worker update does not clobber progress; worker update after cancel does not clear cancel_flag
        @test shm_rpc_cancel!(host, 1)
        r2 = shm_rpc_progress(host, 1)
        @test r2.cancel_flag == UInt8(1)
        @test isapprox(r2.progress, 0.5f0)

        @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_RUNNING), 0.75f0; result0 = 3.5f0, req_id = req_id)
        r2b = shm_rpc_progress(host, 1)
        @test r2b.cancel_flag == UInt8(1)
        @test isapprox(r2b.progress, 0.75f0)

        # Explicit req_id enforcement: req_id == 0 rejected, omitted req_id throws UndefKeywordError
        @test !shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = UInt32(0))
        @test_throws UndefKeywordError shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0)

        # Race 1: cancel AFTER DONE must NOT overwrite RPC_DONE or results
        req2 = shm_send_rpc!(host, 2, UInt16(9); arg0 = 10.0f0)
        @test shm_worker_update_rpc!(worker, 2, UInt8(RPC_DONE), 1.0f0; result0 = 42.0f0, req_id = req2)
        @test shm_rpc_cancel!(host, 2)
        r_done = shm_rpc_progress(host, 2)
        @test r_done.req_id == req2
        @test r_done.status == UInt8(RPC_DONE)
        @test isapprox(r_done.result0, 42.0f0)
        @test r_done.cancel_flag == UInt8(1)

        # Race 2: stale worker update vs new request must NOT clobber new request or leak old results
        req3 = shm_send_rpc!(host, 3, UInt16(11); arg0 = 1.0f0)
        req4 = shm_send_rpc!(host, 3, UInt16(12); arg0 = 9.0f0, supersede = true)
        @test !shm_worker_update_rpc!(worker, 3, UInt8(RPC_DONE), 1.0f0; result0 = 99.0f0, req_id = req3)
        r_new = shm_rpc_progress(host, 3)
        @test r_new.req_id == req4
        @test r_new.cmd_kind == UInt16(12)
        @test isapprox(r_new.arg0, 9.0f0)
        @test r_new.status == UInt8(RPC_RUNNING)
        @test isapprox(r_new.result0, 0.0f0)

        # Zero-alloc checks for RPC operations
        function _rpc_0b_probe!(h, w)
            id = shm_send_rpc!(h, 4, UInt16(5); arg0 = 1.0f0, arg1 = 2.0f0)
            shm_worker_update_rpc!(w, 4, UInt8(RPC_DONE), 1.0f0; result0 = 3.0f0, req_id = id)
            shm_rpc_cancel!(h, 4)
            return shm_rpc_progress(h, 4)
        end
        _rpc_0b_probe!(host, worker)
        @test (@allocated _rpc_0b_probe!(host, worker)) == 0

        # Real 2-thread concurrent stress test (-t 2 subprocess): fails on timeout, checks done_count & superseding races
        proj_dir = joinpath(@__DIR__, "..")
        mt_script = """
        using Test, Strata
        @assert Threads.nthreads() >= 2
        function _run_mt_stress()
            spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8, rpc_slots = 2)
            host, worker = shm_create_inmemory(spec)

            # 1. Strict 100-request sequential handshake across two OS threads
            stop1 = Threads.Atomic{Bool}(false)
            wt1 = Threads.@spawn begin
                last_seen = UInt32(0)
                cnt = 0
                while !stop1[]
                    st = shm_rpc_progress(worker, 1)
                    if st.req_id != UInt32(0) && st.req_id != last_seen && st.status == UInt8(RPC_RUNNING)
                        last_seen = st.req_id
                        if shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0;
                                                  result0 = st.arg0 * 2.0f0, req_id = st.req_id)
                            cnt += 1
                        end
                    end
                end
                cnt
            end
            done_count = 0
            timeouts1 = 0
            bad1 = 0
            for k in 1:100
                rid = shm_send_rpc!(host, 1, UInt16(1); arg0 = Float32(k))
                t0 = time_ns()
                got = false
                while time_ns() - t0 < 2_000_000_000
                    st = shm_rpc_progress(host, 1)
                    if st.req_id == rid && st.status == UInt8(RPC_DONE)
                        isapprox(st.result0, Float32(k) * 2.0f0) || (bad1 += 1)
                        got = true
                        done_count += 1
                        break
                    end
                end
                got || (timeouts1 += 1; break)
            end
            stop1[] = true
            w_cnt = fetch(wt1)
            @test timeouts1 == 0
            @test bad1 == 0
            @test done_count == 100
            @test w_cnt == 100

            # 2. High-contention superseding stress (50k requests, superseding every 7th)
            stop2 = Threads.Atomic{Bool}(false)
            wt2 = Threads.@spawn begin
                last_seen = UInt32(0)
                n = 0
                while !stop2[]
                    st = shm_rpc_progress(worker, 2)
                    if st.req_id != UInt32(0) && st.req_id != last_seen
                        last_seen = st.req_id
                        shm_worker_update_rpc!(worker, 2, UInt8(RPC_DONE), 1.0f0;
                                               result0 = st.arg0 * 2.0f0, req_id = st.req_id)
                        n += 1
                    end
                end
                n
            end
            bad2 = 0
            timeouts2 = 0
            superseded = 0
            for k in 1:50_000
                a = Float32(k % 100000)
                rid = shm_send_rpc!(host, 2, UInt16(1); arg0 = a)
                if k % 7 == 0
                    rid = shm_send_rpc!(host, 2, UInt16(1); arg0 = a + 1.0f0, supersede = true)
                    a += 1.0f0
                    superseded += 1
                end
                t0 = time_ns()
                got = false
                while time_ns() - t0 < 2_000_000_000
                    st = shm_rpc_progress(host, 2)
                    if st.req_id == rid && st.status == UInt8(RPC_DONE)
                        st.result0 == a * 2.0f0 || (bad2 += 1)
                        got = true
                        break
                    end
                end
                got || (timeouts2 += 1; break)
            end
            stop2[] = true
            replies2 = fetch(wt2)
            @test timeouts2 == 0
            @test bad2 == 0
            @test superseded > 0
            @test replies2 > 0
            shm_close!(worker)
            shm_close!(host)
        end
        _run_mt_stress()
        """
        jparts = _shm_test_julia_cmd_parts()
        @test success(`$jparts -t 2 --startup-file=no --project=$proj_dir -e $mt_script`)

        shm_close!(worker)
        shm_close!(host)
    end

    @testset "B3: Hostile / Corrupt Header Bounds & Truncated POSIX Backing" begin
        good = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8,
                       table_rows = 2, table_cols = 2, table_cell_bytes = 24, rpc_slots = 2)
        good_lay = compute_shm_layout(good)
        @test shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(good_lay.total_bytes), good)

        # Negative / out-of-range table_cell_bytes
        neg_tcb = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                          Int32(2), Int32(2), Int32(-16), Int32(0))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(10_000_000), neg_tcb)

        neg_tcb_inactive = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                                   Int32(0), Int32(0), Int32(-4), Int32(0))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(10_000_000), neg_tcb_inactive)

        small_tcb = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                            Int32(2), Int32(2), Int32(4), Int32(0))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(10_000_000), small_tcb)

        # v1 compat: table_rows == 0, table_cols == 0, table_cell_bytes == 0
        v1_zero_trail = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                                Int32(0), Int32(0), Int32(0), Int32(0))
        v1_lay = compute_shm_layout(v1_zero_trail)
        @test shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(v1_lay.total_bytes), v1_zero_trail)

        # Oversized / negative v2 fields & Int64 overflow attempts
        over_rows = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                            Int32(4097), Int32(2), Int32(16), Int32(0))
        over_cols = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                            Int32(2), Int32(65), Int32(16), Int32(0))
        over_rpc  = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                            Int32(0), Int32(0), Int32(32), Int32(257))
        neg_rpc   = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                            Int32(0), Int32(0), Int32(32), Int32(-1))
        huge_ovf  = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                            typemax(Int32), typemax(Int32), typemax(Int32), typemax(Int32))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(10_000_000), over_rows)
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(10_000_000), over_cols)
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(10_000_000), over_rpc)
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(10_000_000), neg_rpc)
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), typemax(UInt64), huge_ovf)
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(good_lay.total_bytes - 1), good)

        # c17/hdr.jl exact repros: negative cell_bytes & 2^64 Int64 wrap must return false (no InexactError, no true)
        c17_a = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(1024), Int32(64), Int32(0),
                        Int32(4), Int32(4), Int32(-100), Int32(0))
        c17_a2 = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(1024), Int32(64), Int32(0),
                         Int32(1000), Int32(1000), Int32(-100), Int32(0))
        c17_a3 = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(1024), Int32(64), Int32(0),
                         Int32(1000), Int32(1000), Int32(-1000), Int32(0))
        c17_b = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(1024), Int32(64), Int32(0),
                        Int32(1 << 30), Int32(1 << 30), Int32(12), Int32(4))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(1 << 20), c17_a)
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(1 << 20), c17_a2)
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(1 << 20), c17_a3)
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(1 << 20), c17_b)

        if !Sys.iswindows()
            # Truncated POSIX shm backing: header declares trunc_lay.total_bytes (> 196 KiB,
            # exceeding even macOS ARM64's 16 KiB page-rounded ftruncate), backing is only 320 B
            trunc_spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 128, tex_h = 128,
                                 table_rows = 2, table_cols = 2, table_cell_bytes = 24, rpc_slots = 2)
            trunc_lay = compute_shm_layout(trunc_spec)
            @test trunc_lay.total_bytes > Int64(ccall(:getpagesize, Cint, ()))
            name = Strata._shm_unique_name("v2trunc")
            fd = ccall(:shm_open, Cint, (Cstring, Cint, Cuint...), name, Strata._SHM_O_CREAT | Strata._SHM_O_EXCL | Strata._SHM_O_RDWR, UInt32(0o600))
            @test fd >= Cint(0)
            try
                @test ccall(:ftruncate, Cint, (Cint, Int64), fd, Strata.SHM_HEADER_BYTES) == Cint(0)
                @test Strata._shm_posix_fd_size(fd) < trunc_lay.total_bytes
                p = ccall(:mmap, Ptr{Cvoid}, (Ptr{Cvoid}, Csize_t, Cint, Cint, Cint, Int64),
                          C_NULL, Csize_t(Strata.SHM_HEADER_BYTES), Cint(3), Cint(1), fd, Int64(0))
                @test p != Ptr{Cvoid}(-1)
                if p != Ptr{Cvoid}(-1)  # never memset/store through MAP_FAILED
                    bp = Ptr{UInt8}(p)
                    ccall(:memset, Ptr{Cvoid}, (Ptr{Cvoid}, Cint, Csize_t), p, Cint(0), Csize_t(Strata.SHM_HEADER_BYTES))
                    unsafe_store!(Ptr{ShmSpec}(bp + Strata.SHM_OFF_SPEC), trunc_spec)
                    unsafe_store!(Ptr{UInt64}(bp + Strata.SHM_OFF_VERSION), UInt64(SHM_VERSION))
                    unsafe_store!(Ptr{UInt64}(bp + Strata.SHM_OFF_TOTAL_BYTES), UInt64(trunc_lay.total_bytes))
                    Core.Intrinsics.atomic_pointerset(Ptr{UInt64}(bp + Strata.SHM_OFF_MAGIC), SHM_MAGIC, :release)
                    ccall(:munmap, Cint, (Ptr{Cvoid}, Csize_t), p, Csize_t(Strata.SHM_HEADER_BYTES))
                    ccall(:close, Cint, (Cint,), fd)
                    @test_throws ErrorException shm_attach(name)
                else
                    ccall(:close, Cint, (Cint,), fd)
                end
            finally
                ccall(:shm_unlink, Cint, (Cstring,), name)
            end
        end
    end

    @testset "B4 & B5: Trim-Safe Worker Supervision, Stderr Capture & Sysimage Script" begin
        tmp_log = joinpath(tempdir(), "strata_m12_worker_err.log")
        long_line = repeat("X", 700)
        write(tmp_log, "worker err: segfault line 1\nworker err: trace line 2\n" * long_line * "\n")
        cmd_str = Sys.iswindows() ? "cmd /c exit 0" : "/bin/sh -c 'sleep 0.1'"
        wp = ShmWorkerProcess(Int32(0), cmd_str, tmp_log, Int64(0), Int32(0))
        lb = LogBuffer(16)
        restarted = shm_check_and_restart!(wp, lb; max_restarts = 2)
        @test restarted == true
        @test wp.restarts == Int32(1)
        @test wp.pid > Int32(0)
        @test !isfile(tmp_log * ".pid")
        if Sys.iswindows()
            @test wp.win_process_handle != C_NULL
            @test wp.win_job_handle != C_NULL
        end
        @test log_line_count(lb) >= 3
        @test log_get_line(lb, 1) == "worker err: segfault line 1"
        @test ncodeunits(log_get_line(lb, 3)) <= 512

        # Clean up child if still running
        if Sys.iswindows()
            if wp.win_process_handle != C_NULL
                ccall((:WaitForSingleObject, "kernel32.dll"), UInt32, (Ptr{Cvoid}, UInt32), wp.win_process_handle, UInt32(5000))
            end
            Strata._shm_worker_close_handles!(wp)
        elseif wp.pid > Int32(0)
            ccall(:kill, Cint, (Int32, Cint), wp.pid, Cint(15))
            ccall(:waitpid, Int32, (Int32, Ptr{Cint}, Cint), wp.pid, C_NULL, Cint(0))
        end
        rm(tmp_log; force = true)
        rm(tmp_log * ".pid"; force = true)

        if !Sys.iswindows()
            # #62: empty log_path must not touch /tmp/strata_shm_worker.pid and concurrent launches get distinct live PIDs
            had_legacy_pid = isfile("/tmp/strata_shm_worker.pid")
            wp1 = ShmWorkerProcess(Int32(0), "exec sleep 5", "", Int64(0), Int32(0))
            wp2 = ShmWorkerProcess(Int32(0), "exec sleep 5", "", Int64(0), Int32(0))
            lb_nil = LogBuffer(8)
            try
                @test shm_check_and_restart!(wp1, lb_nil; max_restarts = 2)
                @test shm_check_and_restart!(wp2, lb_nil; max_restarts = 2)
                @test wp1.pid > Int32(0)
                @test wp2.pid > Int32(0)
                @test wp1.pid != wp2.pid
                @test Strata._shm_pid_alive(wp1.pid)
                @test Strata._shm_pid_alive(wp2.pid)
                @test isfile("/tmp/strata_shm_worker.pid") == had_legacy_pid
            finally
                for p in (wp1.pid, wp2.pid)
                    if p > Int32(0)
                        ccall(:kill, Cint, (Int32, Cint), p, Cint(9))
                        ccall(:waitpid, Int32, (Int32, Ptr{Cint}, Cint), p, C_NULL, Cint(0))
                    end
                end
            end
            @test !Strata._shm_pid_alive(wp1.pid)
            @test !Strata._shm_pid_alive(wp2.pid)
        end

        script_path = joinpath(@__DIR__, "..", "scripts", "build_shm_worker_sysimage.jl")
        @test isfile(script_path)
        src_txt = read(script_path, String)
        @test occursin("invokelatest", src_txt)
        @test !occursin("PackageCompiler.create_sysimage", src_txt)
        @test success(`$(Base.julia_cmd()) --startup-file=no --project=$(joinpath(@__DIR__, "..")) $script_path --check-only`)
    end

    @testset "F1: Odd RPC RESP_SEQ Parity Recovery After Worker Crash/Restart" begin
        spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8,
                       table_rows = 2, table_cols = 2, table_cell_bytes = 16, rpc_slots = 4)
        host, worker = shm_create_inmemory(spec)

        # Deterministic in-memory simulation: worker killed between the two RESP_SEQ stores
        rid1 = shm_send_rpc!(host, 1, UInt16(7); arg0 = 5.0f0)
        @test rid1 != UInt32(0)
        p1 = Strata._shm_rpc_slot_ptr(worker, 1)
        # Leave RESP_SEQ odd (3) with half-written/torn payload fields
        Strata._shm_atomic_store32_sc!(p1, Strata.SHM_RPC_OFF_RESP_SEQ, UInt32(3))
        Strata._shm_atomic_store32!(p1, Strata.SHM_RPC_OFF_RESP_REQ_ID, rid1)
        Strata._shm_atomic_store32!(p1, Strata.SHM_RPC_OFF_STATUS, UInt32(RPC_DONE))
        Strata._shm_atomic_store32!(p1, Strata.SHM_RPC_OFF_RESULT0, reinterpret(UInt32, 999.0f0))

        st_torn = shm_rpc_progress(host, 1)
        @test st_torn.status == UInt8(RPC_RUNNING)
        @test st_torn.result0 == 0.0f0

        # Restarted worker answers on the same slot: seqlock parity must advance monotonically forward (never roll back)
        @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = rid1, result0 = 10.0f0)
        rseq1 = Strata._shm_atomic_load32_sc(p1, Strata.SHM_RPC_OFF_RESP_SEQ)
        @test rseq1 == UInt32(6)
        st1 = shm_rpc_progress(host, 1)
        @test st1.req_id == rid1
        @test st1.status == UInt8(RPC_DONE)
        @test st1.result0 == 10.0f0

        # Subsequent requests on slot 1 keep even RESP_SEQ and deliver exact results
        for (i, val) in enumerate((20.0f0, 30.0f0))
            rid_next = shm_send_rpc!(host, 1, UInt16(7 + i); arg0 = Float32(i))
            @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = rid_next, result0 = val)
            rseq_next = Strata._shm_atomic_load32_sc(p1, Strata.SHM_RPC_OFF_RESP_SEQ)
            @test (rseq_next & UInt32(1)) == UInt32(0)
            st_next = shm_rpc_progress(host, 1)
            @test st_next.req_id == rid_next
            @test st_next.status == UInt8(RPC_DONE)
            @test st_next.result0 == val
        end

        # Odd HOST_SEQ on slot 2 also self-heals on shm_send_rpc!
        p2 = Strata._shm_rpc_slot_ptr(host, 2)
        Strata._shm_atomic_store32_sc!(p2, Strata.SHM_RPC_OFF_HOST_SEQ, UInt32(3))
        rid2 = shm_send_rpc!(host, 2, UInt16(11); arg0 = 3.0f0)
        @test rid2 != UInt32(0)
        hseq2 = Strata._shm_atomic_load32_sc(p2, Strata.SHM_RPC_OFF_HOST_SEQ)
        @test (hseq2 & UInt32(1)) == UInt32(0)
        @test shm_rpc_progress(worker, 2).req_id == rid2

        if !Sys.iswindows()
            name = "/strata_f1_parity_" * string(getpid())
            repo_root = normpath(joinpath(@__DIR__, ".."))
            tmp_dir = mktempdir()
            worker_script = joinpath(tmp_dir, "f1_worker.jl")
            marker_file = joinpath(tmp_dir, "worker_killed.pid")
            log_file = joinpath(tmp_dir, "worker.log")
            phost = shm_create(name, spec)
            wp = ShmWorkerProcess(Int32(0), "", log_file, Int64(0), Int32(0))
            try
                # Sub-case A: shm_attach heals odd RESP_SEQ and discards torn RESP_REQ_ID on slot 2
                rid_a = shm_send_rpc!(phost, 2, UInt16(3); arg0 = 1.0f0)
                @test rid_a != UInt32(0)
                ps2 = Strata._shm_rpc_slot_ptr(phost, 2)
                Strata._shm_atomic_store32_sc!(ps2, Strata.SHM_RPC_OFF_RESP_SEQ, UInt32(5))
                Strata._shm_atomic_store32!(ps2, Strata.SHM_RPC_OFF_RESP_REQ_ID, rid_a)
                Strata._shm_atomic_store32!(ps2, Strata.SHM_RPC_OFF_STATUS, UInt32(RPC_DONE))
                Strata._shm_atomic_store32!(ps2, Strata.SHM_RPC_OFF_RESULT0, reinterpret(UInt32, 999.0f0))

                w_attach = shm_attach(name)
                try
                    rseq_healed = Strata._shm_atomic_load32_sc(ps2, Strata.SHM_RPC_OFF_RESP_SEQ)
                    @test rseq_healed == UInt32(6)
                    st_after_attach = shm_rpc_progress(phost, 2)
                    @test st_after_attach.status == UInt8(RPC_RUNNING)
                    @test st_after_attach.result0 == 0.0f0
                    @test shm_worker_update_rpc!(w_attach, 2, UInt8(RPC_DONE), 1.0f0; req_id = rid_a, result0 = 12.0f0)
                    st_a = shm_rpc_progress(phost, 2)
                    @test st_a.req_id == rid_a
                    @test st_a.status == UInt8(RPC_DONE)
                    @test st_a.result0 == 12.0f0
                finally
                    shm_close!(w_attach)
                end

                # Sub-case B: Real SIGKILL mid-update + supervisor shm_check_and_restart! recovery on slot 1
                rid_b = shm_send_rpc!(phost, 1, UInt16(9); arg0 = 21.0f0)
                @test rid_b != UInt32(0)
                write(worker_script, """
                using Strata
                name = ARGS[1]
                marker = ARGS[2]
                w = shm_attach(name)
                try
                    if !isfile(marker)
                        p = Strata._shm_rpc_slot_ptr(w, 1)
                        st = shm_rpc_progress(w, 1)
                        Strata._shm_atomic_store32_sc!(p, Strata.SHM_RPC_OFF_RESP_SEQ, UInt32(3))
                        Strata._shm_atomic_store32!(p, Strata.SHM_RPC_OFF_RESP_REQ_ID, st.req_id)
                        Strata._shm_atomic_store32!(p, Strata.SHM_RPC_OFF_STATUS, UInt32(RPC_DONE))
                        Strata._shm_atomic_store32!(p, Strata.SHM_RPC_OFF_RESULT0, reinterpret(UInt32, 999.0f0))
                        tmp_m = marker * ".tmp"
                        write(tmp_m, string(getpid()))
                        mv(tmp_m, marker; force = true)
                        while true
                            sleep(0.05)
                        end
                    else
                        st = shm_rpc_progress(w, 1)
                        shm_worker_update_rpc!(w, 1, UInt8(RPC_DONE), 1.0f0;
                                               req_id = st.req_id, result0 = st.arg0 * 2.0f0)
                    end
                finally
                    shm_close!(w)
                end
                """)
                julia_cmd_str = join([Strata._platform_shell_quote(a) for a in _shm_test_julia_cmd_parts()], " ")
                wp.cmd = "exec " * julia_cmd_str *
                         " --startup-file=no --project=" * Strata._platform_shell_quote(repo_root) *
                         " " * Strata._platform_shell_quote(worker_script) *
                         " " * Strata._platform_shell_quote(name) *
                         " " * Strata._platform_shell_quote(marker_file)
                lb = LogBuffer(16)
                @test shm_check_and_restart!(wp, lb; max_restarts = 3, bridge = phost)
                @test wp.pid > Int32(0)

                t0 = time()
                while !isfile(marker_file) && (time() - t0) < 30.0
                    Strata._shm_pid_alive(wp.pid) || break
                    sleep(0.05)
                end
                if !isfile(marker_file) && isfile(log_file)
                    @warn "F1 worker exited or timed out before writing marker_file" log = read(log_file, String)
                end
                @test isfile(marker_file)
                kill_pid = parse(Int32, strip(read(marker_file, String)))
                ccall(:kill, Cint, (Int32, Cint), kill_pid, Cint(9))
                t_wait = time()
                while Strata._shm_pid_alive(wp.pid) && (time() - t_wait) < 5.0
                    sleep(0.02)
                end
                @test !Strata._shm_pid_alive(wp.pid)

                ps1 = Strata._shm_rpc_slot_ptr(phost, 1)
                @test Strata._shm_atomic_load(phost.base_ptr, Strata.SHM_OFF_HOST_READ_SLOT) == UInt64(phost.read_idx)
                @test Strata._shm_atomic_load32_sc(ps1, Strata.SHM_RPC_OFF_RESP_SEQ) == UInt32(3)
                @test shm_rpc_progress(phost, 1).status == UInt8(RPC_RUNNING)

                @test shm_check_and_restart!(wp, lb; max_restarts = 3, bridge = phost)
                @test Strata._shm_atomic_load32_sc(ps1, Strata.SHM_RPC_OFF_RESP_SEQ) == UInt32(4)

                t1 = time()
                st_b = shm_rpc_progress(phost, 1)
                while st_b.status != UInt8(RPC_DONE) && (time() - t1) < 30.0
                    sleep(0.05)
                    st_b = shm_rpc_progress(phost, 1)
                end
                @test st_b.req_id == rid_b
                @test st_b.status == UInt8(RPC_DONE)
                @test st_b.result0 == 42.0f0
                @test Strata._shm_atomic_load32_sc(ps1, Strata.SHM_RPC_OFF_RESP_SEQ) == UInt32(6)
            finally
                if wp.pid > Int32(0)
                    ccall(:kill, Cint, (Int32, Cint), wp.pid, Cint(9))
                    ccall(:waitpid, Int32, (Int32, Ptr{Cint}, Cint), wp.pid, C_NULL, Cint(0))
                end
                shm_close!(phost)
                ccall(:shm_unlink, Cint, (Cstring,), name)
                rm(log_file * ".pid"; force = true)
                rm(tmp_dir; recursive = true, force = true)
            end
        end
    end

    @testset "F2 (#65): Seqlock Retry Exhaustion Returns Not-Ready" begin
        spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8,
                       table_rows = 2, table_cols = 2, table_cell_bytes = 16, rpc_slots = 4)
        host, worker = shm_create_inmemory(spec)

        # Hold HOST_SEQ odd: reader must exhaust 64 retries and return idle/not-ready
        p1 = Strata._shm_rpc_slot_ptr(host, 1)
        Strata._shm_atomic_store32_sc!(p1, Strata.SHM_RPC_OFF_HOST_SEQ, UInt32(1))
        Strata._shm_atomic_store32!(p1, Strata.SHM_RPC_OFF_REQ_ID, UInt32(99))
        Strata._shm_atomic_store32!(p1, Strata.SHM_RPC_OFF_CMD_KIND, UInt32(7))
        Strata._shm_atomic_store32!(p1, Strata.SHM_RPC_OFF_ARG0, reinterpret(UInt32, 12.5f0))
        Strata._shm_atomic_store32!(p1, Strata.SHM_RPC_OFF_ARG1, reinterpret(UInt32, 34.5f0))
        for _ in 1:10
            st_h = shm_rpc_progress(host, 1)
            @test st_h.req_id == UInt32(0)
            @test st_h.cmd_kind == UInt16(0)
            @test st_h.status == UInt8(RPC_IDLE)
            @test st_h.arg0 == 0.0f0
            @test st_h.arg1 == 0.0f0
        end
        @test (@allocated shm_rpc_progress(host, 1)) == 0

        # Hold RESP_SEQ odd: reader must exhaust 64 retries and return RPC_RUNNING with zeroed response
        rid2 = shm_send_rpc!(host, 2, UInt16(5); arg0 = 7.0f0, arg1 = 8.0f0)
        @test rid2 != UInt32(0)
        p2 = Strata._shm_rpc_slot_ptr(worker, 2)
        Strata._shm_atomic_store32_sc!(p2, Strata.SHM_RPC_OFF_RESP_SEQ, UInt32(1))
        Strata._shm_atomic_store32!(p2, Strata.SHM_RPC_OFF_RESP_REQ_ID, rid2)
        Strata._shm_atomic_store32!(p2, Strata.SHM_RPC_OFF_STATUS, UInt32(RPC_DONE))
        Strata._shm_atomic_store32!(p2, Strata.SHM_RPC_OFF_PROGRESS, reinterpret(UInt32, 1.0f0))
        Strata._shm_atomic_store32!(p2, Strata.SHM_RPC_OFF_RESULT0, reinterpret(UInt32, 123.0f0))
        Strata._shm_atomic_store32!(p2, Strata.SHM_RPC_OFF_RESULT1, reinterpret(UInt32, 456.0f0))
        for _ in 1:10
            st_r = shm_rpc_progress(host, 2)
            @test st_r.req_id == rid2
            @test st_r.status == UInt8(RPC_RUNNING)
            @test st_r.progress == 0.0f0
            @test st_r.result0 == 0.0f0
            @test st_r.result1 == 0.0f0
        end
        @test (@allocated shm_rpc_progress(host, 2)) == 0

        # Two-thread (-t 2) contention check: rapid seqlock toggling never returns torn payloads
        proj_dir = normpath(joinpath(@__DIR__, ".."))
        mt_script = """
        using Strata
        function _run_f2_mt()
            spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8,
                           table_rows = 2, table_cols = 2, table_cell_bytes = 16, rpc_slots = 2)
            host, worker = shm_create_inmemory(spec)
            rid = shm_send_rpc!(host, 1, UInt16(3); arg0 = 1.0f0, arg1 = 1.0f0)
            p = Strata._shm_rpc_slot_ptr(worker, 1)
            done = Threads.Atomic{Bool}(false)
            torn = Threads.Atomic{Int}(0)
            writer = Threads.@spawn begin
                rseq = UInt32(0)
                for k in 1:50000
                    fk = Float32(k)
                    Strata._shm_atomic_store32_sc!(p, Strata.SHM_RPC_OFF_RESP_SEQ, rseq + UInt32(1))
                    Strata._shm_atomic_store32!(p, Strata.SHM_RPC_OFF_RESP_REQ_ID, rid)
                    Strata._shm_atomic_store32!(p, Strata.SHM_RPC_OFF_STATUS, UInt32(RPC_DONE))
                    Strata._shm_atomic_store32!(p, Strata.SHM_RPC_OFF_RESULT0, reinterpret(UInt32, fk))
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
            saved_seq = @atomic host.rpc_seq
            @atomic host.rpc_seq = UInt64(0xfffffffe)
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
            @atomic host.rpc_seq = saved_seq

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
                saved = @atomic host.rpc_seq
                @atomic host.rpc_seq = UInt64(k3a) - UInt64(1)                 # next id == k3a again (as after a 2^32 wrap)
                k3b = shm_send_rpc!(host, 1, UInt16(2); arg0 = 7.0f0)
                @test k3b == k3a
                @test shm_send_rpc!(host, 1, UInt16(3); arg0 = 8.0f0) == UInt32(0)
                @test shm_rpc_progress(worker, 1).arg0 == 7.0f0
                @atomic host.rpc_seq = saved
                @test shm_rpc_cancel!(host, 1)

                # K3b (kills S2: supersede claim skips the consumed reset) — same reuse, via supersede
                k3c = shm_send_rpc!(host, 1, UInt16(1); arg0 = 6.5f0)
                @test shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; req_id = k3c, result0 = 65.0f0)
                @test shm_rpc_progress(host, 1).req_id == k3c
                saved = @atomic host.rpc_seq
                @atomic host.rpc_seq = UInt64(k3c) - UInt64(1)
                @test shm_send_rpc!(host, 1, UInt16(2); arg0 = 7.5f0, supersede = true) == k3c
                @test shm_send_rpc!(host, 1, UInt16(3); arg0 = 8.5f0) == UInt32(0)
                @test shm_rpc_progress(worker, 1).arg0 == 7.5f0
                @atomic host.rpc_seq = saved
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
                assert_zero_dynamic_dispatch(Strata._shm_next_rpc_id!, (ShmBridge,))
                assert_zero_dynamic_dispatch(shm_check_and_restart!, (ShmWorkerProcess, LogBuffer))
                assert_zero_dynamic_dispatch(Strata._drain_worker_log_file!, (ShmWorkerProcess, LogBuffer))
            end
        finally
            shm_close!(worker)
            shm_close!(host)
        end
    end

    @testset "_shm_win_quote exact Windows argv escaping" begin
        @test Strata._shm_win_quote("") == "\"\""
        @test Strata._shm_win_quote("abc") == "\"abc\""
        @test Strata._shm_win_quote("a b") == "\"a b\""
        @test Strata._shm_win_quote("a\\b") == "\"a\\b\""
        @test Strata._shm_win_quote("a\\\\b") == "\"a\\\\b\""
        @test Strata._shm_win_quote("a\"b") == "\"a\\\"b\""
        @test Strata._shm_win_quote("a\\\"b") == "\"a\\\\\\\"b\""
        @test Strata._shm_win_quote("a\\\\\"b") == "\"a\\\\\\\\\\\"b\""
        @test Strata._shm_win_quote("tail\\") == "\"tail\\\\\""
        @test Strata._shm_win_quote("tail\\\\") == "\"tail\\\\\\\\\""
    end

    @testset "Issue #6: ShmBridge v2 Hardening" begin
        @testset "1 & 2: Real PID/Handle Supervision, No pid-0 Respawn Loop & No PID File" begin
            # Already-launched worker with unknown/0 PID must be treated as unsupervisable (never respawn-loop)
            wp_unknown = ShmWorkerProcess(Int32(0), Sys.iswindows() ? "cmd /c exit 0" : "/bin/sh -c 'true'", "", Int64(0), Int32(1))
            lb_u = LogBuffer(8)
            for _ in 1:5
                @test !shm_check_and_restart!(wp_unknown, lb_u; max_restarts = 5)
                @test wp_unknown.restarts == Int32(1)
                @test wp_unknown.pid == Int32(0)
            end

            wp_neg = ShmWorkerProcess(Int32(-1), Sys.iswindows() ? "cmd /c exit 0" : "/bin/sh -c 'true'", "", Int64(0), Int32(0))
            @test !shm_check_and_restart!(wp_neg, lb_u; max_restarts = 5)
            @test wp_neg.restarts == Int32(0)

            # Live supervised worker: launch once, poll 5x while alive (0 respawns), kill, then restart once
            mktempdir() do td
                log_p = joinpath(td, "supervised_worker.log")
                write(log_p, "preexisting-line\n")
                live_cmd = Sys.iswindows() ? "cmd /c \"ping -n 6 127.0.0.1 >NUL\"" : "exec sleep 10"
                wp = ShmWorkerProcess(live_cmd; log_path = log_p)
                lb = LogBuffer(16)
                try
                    @test shm_check_and_restart!(wp, lb; max_restarts = 5)
                    @test wp.restarts == Int32(1)
                    @test wp.pid > Int32(0)
                    first_pid = wp.pid
                    if Sys.iswindows()
                        @test wp.win_process_handle != C_NULL
                        @test wp.win_job_handle != C_NULL
                    end

                    # No .pid file created alongside log_path or in /tmp
                    @test !any(f -> endswith(f, ".pid"), readdir(td))
                    if !Sys.iswindows()
                        @test !islink("/tmp/strata_shm_worker.pid")
                    end

                    for _ in 1:5
                        @test !shm_check_and_restart!(wp, lb; max_restarts = 5)
                        @test wp.restarts == Int32(1)
                        @test wp.pid == first_pid
                        sleep(0.02)
                    end

                    # Kill the supervised worker and verify restart on next poll
                    if Sys.iswindows()
                        ccall((:TerminateProcess, "kernel32.dll"), Cint, (Ptr{Cvoid}, UInt32), wp.win_process_handle, UInt32(1))
                        ccall((:WaitForSingleObject, "kernel32.dll"), UInt32, (Ptr{Cvoid}, UInt32), wp.win_process_handle, UInt32(5000))
                    else
                        ccall(:kill, Cint, (Int32, Cint), first_pid, Cint(9))
                        ccall(:waitpid, Int32, (Int32, Ptr{Cint}, Cint), first_pid, C_NULL, Cint(0))
                    end

                    @test shm_check_and_restart!(wp, lb; max_restarts = 5)
                    @test wp.restarts == Int32(2)
                    @test wp.pid > Int32(0)
                    @test wp.pid != first_pid
                    # Pre-existing log lines must not be truncated on restart
                    @test log_line_count(lb) >= 1
                    @test log_get_line(lb, 1) == "preexisting-line"
                finally
                    if Sys.iswindows()
                        if wp.win_process_handle != C_NULL
                            ccall((:TerminateProcess, "kernel32.dll"), Cint, (Ptr{Cvoid}, UInt32), wp.win_process_handle, UInt32(1))
                            ccall((:WaitForSingleObject, "kernel32.dll"), UInt32, (Ptr{Cvoid}, UInt32), wp.win_process_handle, UInt32(5000))
                        end
                        Strata._shm_worker_close_handles!(wp)
                    elseif wp.pid > Int32(0)
                        ccall(:kill, Cint, (Int32, Cint), wp.pid, Cint(9))
                        ccall(:waitpid, Int32, (Int32, Ptr{Cint}, Cint), wp.pid, C_NULL, Cint(0))
                    end
                end
            end
        end

        @testset "4: Atomic rpc_seq Thread Safety (Lock-Free & Wraparound)" begin
            spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8, rpc_slots = 4)
            host, worker = shm_create_inmemory(spec)
            try
                @test Strata._shm_next_rpc_id!(host) > UInt32(0)
                @test (@allocated Strata._shm_next_rpc_id!(host)) == 0
            finally
                shm_close!(worker)
                shm_close!(host)
            end

            proj_dir = normpath(joinpath(@__DIR__, ".."))
            jparts = _shm_test_julia_cmd_parts()
            seq_mt_script = """
            using Strata
            @assert Threads.nthreads() >= 4
            function _run_seq_mt()
                spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8, rpc_slots = 4)
                host, worker = shm_create_inmemory(spec)
                N = 25_000
                per_t = [Vector{UInt32}(undef, N) for _ in 1:4]
                ready = Threads.Atomic{Int}(0)
                ts = [Threads.@spawn begin
                    v = per_t[t]
                    Threads.atomic_add!(ready, 1)
                    while ready[] < 4
                        yield()
                    end
                    for k in 1:N
                        v[k] = Strata._shm_next_rpc_id!(host)
                    end
                end for t in 1:4]
                for tk in ts
                    wait(tk)
                end
                all1 = reduce(vcat, per_t)
                uniq1 = length(Set(all1))
                nz1 = count(>(UInt32(0)), all1)

                # Concurrent 2^32 wraparound: 4 threads x 2,000 = 8,000 IDs across 0xffffffff -> 0x00000001
                @atomic host.rpc_seq = UInt64(0xfffffffe - 500)
                M = 2_000
                per_w = [Vector{UInt32}(undef, M) for _ in 1:4]
                ready2 = Threads.Atomic{Int}(0)
                tw = [Threads.@spawn begin
                    v = per_w[t]
                    Threads.atomic_add!(ready2, 1)
                    while ready2[] < 4
                        yield()
                    end
                    for k in 1:M
                        v[k] = Strata._shm_next_rpc_id!(host)
                    end
                end for t in 1:4]
                for tk in tw
                    wait(tk)
                end
                all2 = reduce(vcat, per_w)
                uniq2 = length(Set(all2))
                nz2 = count(>(UInt32(0)), all2)

                shm_close!(worker)
                shm_close!(host)
                println("UNIQ1=", uniq1, " NZ1=", nz1, " UNIQ2=", uniq2, " NZ2=", nz2)
                return (uniq1 == 4 * N && nz1 == 4 * N && uniq2 == 4 * M && nz2 == 4 * M) ? 0 : 1
            end
            exit(_run_seq_mt())
            """
            seq_buf = IOBuffer()
            seq_proc = run(pipeline(ignorestatus(`$jparts -t 4 --startup-file=no --project=$proj_dir -e $seq_mt_script`); stdout = seq_buf, stderr = stderr))
            seq_out = String(take!(seq_buf))
            @test seq_proc.exitcode == 0
            @test occursin("UNIQ1=100000", seq_out)
            @test occursin("NZ1=100000", seq_out)
            @test occursin("UNIQ2=8000", seq_out)
            @test occursin("NZ2=8000", seq_out)
        end

        @testset "5: Worker Log Drain Partial-Line Buffering, Bounded Buffer & EOF Flush" begin
            mktempdir() do td
                # A. Chunked line + split CRLF
                lp = joinpath(td, "chunked.log")
                write(lp, "alpha\nbet")
                wp = ShmWorkerProcess(Int32(getpid()), "", lp, Int64(0), Int32(0))
                lb = LogBuffer(16)
                Strata._drain_worker_log_file!(wp, lb)
                @test log_line_count(lb) == Int32(1)
                @test log_get_line(lb, 1) == "alpha"

                open(lp, "a") do io
                    write(io, "a-con")
                end
                Strata._drain_worker_log_file!(wp, lb)
                @test log_line_count(lb) == Int32(1)

                open(lp, "a") do io
                    write(io, "tinued\nwin\r")
                end
                Strata._drain_worker_log_file!(wp, lb)
                @test log_line_count(lb) == Int32(2)
                @test log_get_line(lb, 2) == "beta-continued"

                open(lp, "a") do io
                    write(io, "\nnext\n")
                end
                Strata._drain_worker_log_file!(wp, lb)
                @test log_line_count(lb) == Int32(4)
                @test log_get_line(lb, 3) == "win"
                @test log_get_line(lb, 4) == "next"

                # B. Bounded 512-byte partial buffer (overflow bytes discarded without unbounded growth)
                lp_big = joinpath(td, "bounded.log")
                write(lp_big, repeat("A", 600))
                wp_big = ShmWorkerProcess(Int32(getpid()), "", lp_big, Int64(0), Int32(0))
                lb_big = LogBuffer(16)
                Strata._drain_worker_log_file!(wp_big, lb_big)
                @test log_line_count(lb_big) == Int32(0)
                @test length(wp_big.log_partial) == 512
                @test wp_big.log_partial_overflow == true

                open(lp_big, "a") do io
                    write(io, repeat("B", 600))
                end
                Strata._drain_worker_log_file!(wp_big, lb_big)
                @test log_line_count(lb_big) == Int32(0)
                @test length(wp_big.log_partial) == 512

                open(lp_big, "a") do io
                    write(io, "C\nafter\n")
                end
                Strata._drain_worker_log_file!(wp_big, lb_big)
                @test log_line_count(lb_big) == Int32(2)
                @test log_get_line(lb_big, 1) == repeat("A", 512)
                @test log_get_line(lb_big, 2) == "after"
                @test isempty(wp_big.log_partial)
                @test wp_big.log_partial_overflow == false

                # C. EOF flush when a worker exits with an unterminated trailing line (0 new bytes on exit poll)
                lp_eof = joinpath(td, "eof_tail.log")
                write(lp_eof, "tail-no-newline")
                dead_cmd = Sys.iswindows() ? "cmd /c exit 0" : "/bin/sh -c 'true'"
                wp_eof = ShmWorkerProcess(dead_cmd; log_path = lp_eof)
                lb_eof = LogBuffer(16)
                @test shm_check_and_restart!(wp_eof, lb_eof; max_restarts = 1)
                # Wait for short-lived child to exit
                t_ex = time()
                while Strata._shm_worker_alive(wp_eof) && (time() - t_ex) < 5.0
                    sleep(0.01)
                end
                @test !Strata._shm_worker_alive(wp_eof)
                # First drain while file already has partial tail, then exit poll flushes it with 0 new bytes
                @test !shm_check_and_restart!(wp_eof, lb_eof; max_restarts = 1)
                @test log_line_count(lb_eof) == Int32(1)
                @test log_get_line(lb_eof, 1) == "tail-no-newline"
                Strata._shm_worker_close_handles!(wp_eof)
            end
        end
    end

    @testset "Issues #7, #8, #10: SHM Hardening Regressions" begin
        @testset "Issue #8: Validate ShmSpec in shm_create & shm_create_inmemory" begin
            invalid_specs = [
                # Exact issue #8 repro (negative table_cell_bytes)
                ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(8192), Int32(64), Int32(0),
                        Int32(4), Int32(4), Int32(-100), Int32(0)),
                # c17/hdr.jl cases
                ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(1024), Int32(64), Int32(0),
                        Int32(1000), Int32(1000), Int32(-100), Int32(0)),
                ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(1024), Int32(64), Int32(0),
                        Int32(1 << 30), Int32(1 << 30), Int32(12), Int32(4)),
                # v1 invalid fields
                ShmSpec(Int32(4), Int32(-1), Int32(16), Int32(8), Int32(8), Int32(512), Int32(16), Int32(0)),
                ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(300), Int32(16), Int32(0)),
                ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(512), Int32(12), Int32(0)),
                # v2 invalid fields
                ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                        Int32(4097), Int32(2), Int32(16), Int32(0)),
                ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                        Int32(2), Int32(65), Int32(16), Int32(0)),
                ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                        Int32(2), Int32(2), Int32(4), Int32(0)),
                ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                        Int32(0), Int32(0), Int32(32), Int32(257)),
                ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                        Int32(0), Int32(0), Int32(32), Int32(-1)),
                ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                        typemax(Int32), typemax(Int32), typemax(Int32), typemax(Int32)),
            ]
            for (idx, bad) in enumerate(invalid_specs)
                @test_throws ErrorException shm_create_inmemory(bad)
                nm = Strata._shm_unique_name("invspec$(idx)")
                @test_throws ErrorException shm_create(nm, bad)
                if !Sys.iswindows()
                    @test !isfile("/dev/shm" * nm)
                end
            end
            # Valid v1-compat (0/0/0 trailing) & valid v2 still succeed
            v1_compat = ShmSpec(Int32(4), Int32(1), Int32(16), Int32(8), Int32(8), Int32(256), Int32(8), Int32(0),
                                Int32(0), Int32(0), Int32(0), Int32(0))
            h1, w1 = shm_create_inmemory(v1_compat)
            shm_close!(w1); shm_close!(h1)
        end

        @testset "Issue #7: Table UTF-8 Boundary Truncation & Stale Cell Clearing" begin
            # UTF-8 helper edge cases
            @test Strata._shm_utf8_trunc_len("✓✓✓", 8) == 6
            @test Strata._shm_utf8_trunc_len("😀😀😀", 9) == 8
            @test Strata._shm_utf8_trunc_len("😀", 3) == 0
            @test Strata._shm_utf8_trunc_len("ééééé", 9) == 8
            @test Strata._shm_utf8_trunc_len("abcdefgh", 8) == 8
            @test Strata._shm_utf8_trunc_len("", 8) == 0

            # 8-byte cells: "✓✓✓" (9 B) -> "✓✓" (6 B, valid UTF-8)
            spec8 = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8,
                            table_rows = 4, table_cols = 3, table_cell_bytes = 8, rpc_slots = 1)
            host, worker = shm_create_inmemory(spec8)
            try
                full = [
                    "✓✓✓"   "ééééé" "abcdefgh";
                    "r2c1"  "r2c2"  "r2c3";
                    "r3c1"  "r3c2"  "old-valu";
                    "r4c1"  "r4c2"  "r4c3"
                ]
                @test shm_publish_table!(worker, full)
                c11 = shm_reader_table_cell(host, 1, 1)
                @test c11 == "✓✓"
                @test isvalid(c11)
                @test ncodeunits(c11) == 6

                c12 = shm_reader_table_cell(host, 1, 2)
                @test c12 == "éééé"
                @test isvalid(c12)
                @test ncodeunits(c12) == 8
                @test shm_reader_table_cell(host, 1, 3) == "abcdefgh"
                @test shm_reader_table_cell(host, 3, 3) == "old-valu"

                # Smaller 2x1 publish must clear all uncovered cells
                small = reshape(["new-11", "new-21"], 2, 1)
                @test shm_publish_table!(worker, small)
                @test shm_reader_table_cell(host, 1, 1) == "new-11"
                @test shm_reader_table_cell(host, 2, 1) == "new-21"
                scratch = zeros(UInt8, 16)
                for r in 1:4, c in 1:3
                    (r <= 2 && c == 1) && continue
                    @test shm_reader_table_cell(host, r, c) == ""
                    @test shm_reader_table_cell!(scratch, host, r, c) == Int32(0)
                end

                # Empty 0x0 publish clears every cell
                @test shm_publish_table!(worker, Matrix{String}(undef, 0, 0))
                @test shm_reader_table_cell(host, 1, 1) == ""
                @test shm_reader_table_cell(host, 2, 1) == ""

                # 0-alloc & static dispatch checks
                shm_publish_table!(worker, full)
                @test (@allocated shm_publish_table!(worker, full)) == 0
                @test (@allocated shm_reader_table_cell!(scratch, host, 1, 1)) == 0
                if @isdefined(assert_zero_dynamic_dispatch)
                    assert_zero_dynamic_dispatch(shm_publish_table!, (ShmBridge, Matrix{String}))
                    assert_zero_dynamic_dispatch(shm_reader_table_cell!, (Vector{UInt8}, ShmBridge, Int, Int))
                    assert_zero_dynamic_dispatch(shm_reader_table_cell, (ShmBridge, Int, Int))
                    assert_zero_dynamic_dispatch(Strata._shm_utf8_trunc_len, (String, Int))
                end
            finally
                shm_close!(worker)
                shm_close!(host)
            end

            # 4-byte emoji truncation in 9-byte cell
            spec9 = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8,
                            table_rows = 1, table_cols = 1, table_cell_bytes = 9)
            h9, w9 = shm_create_inmemory(spec9)
            try
                @test shm_publish_table!(w9, fill("😀😀😀", 1, 1))
                c = shm_reader_table_cell(h9, 1, 1)
                @test c == "😀😀"
                @test isvalid(c)
                @test ncodeunits(c) == 8
            finally
                shm_close!(w9)
                shm_close!(h9)
            end
        end

        @testset "Issue #10: Log Truncation/Rotation, Restart Backoff/Reset & Sysimage Workload" begin
            mktempdir() do td
                # 1. Log truncation to 0 bytes resets offset and resumes draining
                lp = joinpath(td, "rot.log")
                write(lp, "line1\nline2\n")
                wp = ShmWorkerProcess(Int32(getpid()), "", lp, Int64(0), Int32(0))
                lb = LogBuffer(16)
                Strata._drain_worker_log_file!(wp, lb)
                @test log_line_count(lb) == Int32(2)
                @test wp.log_offset == Int64(12)

                write(lp, "")
                Strata._drain_worker_log_file!(wp, lb)
                @test wp.log_offset == Int64(0)

                write(lp, "new1\n")
                Strata._drain_worker_log_file!(wp, lb)
                @test log_line_count(lb) == Int32(3)
                @test log_get_line(lb, 3) == "new1"

                # 2. Rotation to shorter non-empty file flushes old partial and drains new lines immediately
                open(lp, "a") do io
                    write(io, "old_part")
                end
                Strata._drain_worker_log_file!(wp, lb)
                @test log_line_count(lb) == Int32(3)
                @test String(copy(wp.log_partial)) == "old_part"
                @test wp.log_offset == Int64(13)

                write(lp, "rotA\n")
                Strata._drain_worker_log_file!(wp, lb)
                @test log_line_count(lb) == Int32(5)
                @test log_get_line(lb, 4) == "old_part"
                @test log_get_line(lb, 5) == "rotA"
                @test wp.log_offset == Int64(5)
            end

            # 3. Deterministic exponential backoff & healthy reset window
            dead_cmd = Sys.iswindows() ? "cmd /c exit 0" : "/bin/sh -c 'true'"
            live_cmd = Sys.iswindows() ? "cmd /c \"ping -n 6 127.0.0.1 >NUL\"" : "exec sleep 10"
            wp_b = ShmWorkerProcess(dead_cmd)
            lb_b = LogBuffer(8)
            t_ns = UInt64(1_000_000_000_000)
            base_s = 0.5
            max_s = 1.5
            win_s = 10.0

            function _wait_dead!(w)
                t0 = time()
                while Strata._shm_worker_alive(w) && (time() - t0) < 5.0
                    sleep(0.01)
                end
                @test !Strata._shm_worker_alive(w)
            end

            try
                # Initial launch: immediate, restarts=1, backoff_step=0
                @test Strata._shm_check_and_restart!(wp_b, lb_b, 5, nothing, base_s, max_s, win_s, t_ns)
                @test wp_b.restarts == Int32(1)
                @test wp_b.backoff_step == Int32(0)
                _wait_dead!(wp_b)

                # First crash recovery: immediate, restarts=2, arms base (0.5s)
                t_ns += UInt64(10_000_000)
                @test Strata._shm_check_and_restart!(wp_b, lb_b, 5, nothing, base_s, max_s, win_s, t_ns)
                @test wp_b.restarts == Int32(2)
                @test wp_b.backoff_step == Int32(1)
                @test wp_b.next_restart_ns == t_ns + UInt64(500_000_000)
                _wait_dead!(wp_b)

                # Second crash before 0.5s elapses: held off
                @test !Strata._shm_check_and_restart!(wp_b, lb_b, 5, nothing, base_s, max_s, win_s, t_ns + UInt64(400_000_000))
                @test wp_b.restarts == Int32(2)

                # Once 0.5s elapses: restarts=3, arms 2*base (1.0s)
                t_ns += UInt64(500_000_000)
                @test Strata._shm_check_and_restart!(wp_b, lb_b, 5, nothing, base_s, max_s, win_s, t_ns)
                @test wp_b.restarts == Int32(3)
                @test wp_b.backoff_step == Int32(2)
                @test wp_b.next_restart_ns == t_ns + UInt64(1_000_000_000)
                _wait_dead!(wp_b)

                # Third crash before 1.0s elapses: held off
                @test !Strata._shm_check_and_restart!(wp_b, lb_b, 5, nothing, base_s, max_s, win_s, t_ns + UInt64(900_000_000))
                @test wp_b.restarts == Int32(3)

                # Once 1.0s elapses: restarts=4, arms 4*base capped at max_s (1.5s)
                t_ns += UInt64(1_000_000_000)
                @test Strata._shm_check_and_restart!(wp_b, lb_b, 5, nothing, base_s, max_s, win_s, t_ns)
                @test wp_b.restarts == Int32(4)
                @test wp_b.backoff_step == Int32(3)
                @test wp_b.next_restart_ns == t_ns + UInt64(1_500_000_000)
                _wait_dead!(wp_b)
            finally
                Strata._shm_worker_close_handles!(wp_b)
            end

            # Healthy reset window: staying alive >= reset_window_s resets restarts & backoff
            wp_r = ShmWorkerProcess(live_cmd)
            try
                @test Strata._shm_check_and_restart!(wp_r, lb_b, 2, nothing, base_s, max_s, win_s, t_ns)
                @test wp_r.restarts == Int32(1)
                # Poll while alive before window: restarts stays 1
                @test !Strata._shm_check_and_restart!(wp_r, lb_b, 2, nothing, base_s, max_s, win_s, t_ns + UInt64(5_000_000_000))
                @test wp_r.restarts == Int32(1)
                # Poll while alive after window (10s): restarts & backoff reset to 0
                @test !Strata._shm_check_and_restart!(wp_r, lb_b, 2, nothing, base_s, max_s, win_s, t_ns + UInt64(10_000_000_000))
                @test wp_r.restarts == Int32(0)
                @test wp_r.backoff_step == Int32(0)
                @test wp_r.next_restart_ns == UInt64(0)
            finally
                if Sys.iswindows()
                    if wp_r.win_process_handle != C_NULL
                        ccall((:TerminateProcess, "kernel32.dll"), Cint, (Ptr{Cvoid}, UInt32), wp_r.win_process_handle, UInt32(1))
                        ccall((:WaitForSingleObject, "kernel32.dll"), UInt32, (Ptr{Cvoid}, UInt32), wp_r.win_process_handle, UInt32(5000))
                    end
                    Strata._shm_worker_close_handles!(wp_r)
                elseif wp_r.pid > Int32(0)
                    ccall(:kill, Cint, (Int32, Cint), wp_r.pid, Cint(9))
                    ccall(:waitpid, Int32, (Int32, Ptr{Cint}, Cint), wp_r.pid, C_NULL, Cint(0))
                end
            end

            # NaN / Inf / negative timing arguments do not throw
            @test Strata._shm_secs_to_ns(NaN) == UInt64(0)
            @test Strata._shm_secs_to_ns(-1.0) == UInt64(0)
            @test Strata._shm_secs_to_ns(Inf) > UInt64(0)
            wp_edge = ShmWorkerProcess(""; pid = Int32(0))
            @test !shm_check_and_restart!(wp_edge, lb_b; max_restarts = 0, backoff_base_s = NaN, backoff_max_s = Inf, reset_window_s = -1.0)

            if @isdefined(assert_zero_dynamic_dispatch)
                assert_zero_dynamic_dispatch(Strata._shm_check_and_restart!, (ShmWorkerProcess, LogBuffer, Int, Nothing, Float64, Float64, Float64, UInt64))
            end

            # 4. Sysimage script covers ShmBridge v2 hot paths & precompile_execution_file
            sys_txt = read(joinpath(@__DIR__, "..", "scripts", "build_shm_worker_sysimage.jl"), String)
            for fn_tok in ("shm_publish_table!", "shm_reader_table_cell!", "shm_send_rpc!", "shm_rpc_progress", "shm_worker_update_rpc!", "precompile_execution_file")
                @test occursin(fn_tok, sys_txt)
            end
        end
    end
end
