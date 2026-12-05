using Test
using Strata

if !isdefined(@__MODULE__, :wb_new_state)
    include(get(ENV, "STRATA_SHM_WORKER_SRC", joinpath(@__DIR__, "..", "examples", "shm_worker.jl")))
end

# Pkg.test sets JULIA_LOAD_PATH to the test env and drops stdlib. The stock
# worker imports LinearAlgebra, which stays out of the root project.
if !isdefined(@__MODULE__, :_wb_stdlib_env)
    _wb_stdlib_env(body::Function) = withenv("JULIA_LOAD_PATH" => nothing) do
        return body()
    end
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
