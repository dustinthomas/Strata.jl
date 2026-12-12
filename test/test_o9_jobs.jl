using Test

const _O9_ROOT = normpath(joinpath(@__DIR__, ".."))
const _O9_RUNNER_JL = joinpath(_O9_ROOT, "test", "jobs_runner.jl")
const _O9_RUNTESTS_JL = joinpath(_O9_ROOT, "test", "runtests.jl")

function _o9_load_module(path::String, mod_sym::Symbol)
    sb = Module(mod_sym)
    Base.eval(sb, :(using Test))
    Base.include(sb, path)
    return sb
end

# Julia 1.13 replaced Test.push_testset/pop_testset with ScopedValues-based Test.@with_testset.
macro _o9_with_testset(ts, body)
    if isdefined(Test, Symbol("@with_testset"))
        return esc(:(Test.@with_testset $ts $body))
    else
        return esc(quote
            Test.push_testset($ts)
            try
                $body
            finally
                Test.pop_testset()
            end
        end)
    end
end

function _o9_rewrite_runtests_body(ex)
    ex isa Expr || return ex
    if ex.head === :macrocall && length(ex.args) >= 4 && ex.args[1] == Symbol("@testset")
        ts_name = ex.args[3]
        ts_body = ex.args[4]
        if ts_name isa String && (
            ts_name == "Runtime shard include count guard" ||
            ts_name == "Runtime worker include count guard"
        )
            if isdefined(Test, Symbol("@with_testset"))
                return quote
                    push!(_SB_GUARD_TS, $ts_name)
                    let _gts = Test.DefaultTestSet($ts_name)
                        try
                            Test.@with_testset _gts $(ts_body)
                        finally
                            Test.record(_SB_OUTER_TS, _gts)
                        end
                    end
                end
            else
                return quote
                    push!(_SB_GUARD_TS, $ts_name)
                    let _gts = Test.DefaultTestSet($ts_name)
                        Test.push_testset(_gts)
                        try
                            $(ts_body)
                        finally
                            Test.pop_testset()
                            Test.record(_SB_OUTER_TS, _gts)
                        end
                    end
                end
            end
        elseif ts_name isa String
            return :(push!(_SB_INLINE_TS, $ts_name))
        end
    end
    return Expr(ex.head, Any[_o9_rewrite_runtests_body(a) for a in ex.args]...)
end

function _o9_eval_runtests_gating(rt_path::String, env_map::Dict{String, String})
    rt_src = read(rt_path, String)
    m_help = match(
        r"# --- BEGIN STRATA_TEST_SHARD HELPERS ---\r?\n(.*?)\r?\n# --- END STRATA_TEST_SHARD HELPERS ---"s,
        rt_src,
    )
    m_help === nothing && error("Missing STRATA_TEST_SHARD helpers block in $rt_path")

    ast = Meta.parseall(rt_src; filename = rt_path)
    outer_body = nothing
    for arg in ast.args
        if arg isa Expr && arg.head === :macrocall && length(arg.args) >= 4 && arg.args[1] == Symbol("@testset")
            outer_body = arg.args[4]
            break
        end
    end
    outer_body === nothing && error("Missing outer @testset in $rt_path")

    sb = Module(gensym(:_O9RuntestsGatingSandbox))
    Base.eval(sb, :(using Test))
    Base.include_string(sb, String(m_help.captures[1]), "runtests_helpers.jl")

    inc_ref = String[]
    inline_ref = String[]
    guard_ref = String[]
    out_buf = IOBuffer()
    outer_ts = Test.DefaultTestSet("SandboxOuter")

    Base.eval(sb, :(const ENV = $(copy(env_map))))
    Base.eval(sb, :(const _SB_INCLUDED = $inc_ref))
    Base.eval(sb, :(const _SB_INLINE_TS = $inline_ref))
    Base.eval(sb, :(const _SB_GUARD_TS = $guard_ref))
    Base.eval(sb, :(const _SB_OUT = $out_buf))
    Base.eval(sb, :(const _SB_OUTER_TS = $outer_ts))
    Base.eval(sb, :(include(f::AbstractString) = push!(_SB_INCLUDED, String(f))))
    Base.eval(sb, :(println(args...) = write(_SB_OUT, string(args..., '\n'))))
    Base.eval(sb, :(flush(::IO) = nothing))

    rewritten = _o9_rewrite_runtests_body(outer_body)
    @_o9_with_testset outer_ts begin
        redirect_stdout(devnull) do
            redirect_stderr(devnull) do
                Base.eval(sb, rewritten)
            end
        end
    end

    tc = Test.get_test_counts(outer_ts)
    return (
        included = inc_ref,
        inline_ts = inline_ref,
        guard_ts = guard_ref,
        out = String(take!(out_buf)),
        passes = tc.passes + tc.cumulative_passes,
        fails = tc.fails + tc.cumulative_fails,
        errors = tc.errors + tc.cumulative_errors,
    )
end

# Same mapping as the runner's worker rc: a signal-terminated process reports exitcode 0,
# so fold termsignal into a shell-style 128 + signal code.
_o9_exit_code(proc) = proc.exitcode != 0 ? proc.exitcode : (proc.termsignal != 0 ? 128 + proc.termsignal : 0)

# True while `pid` is a live (non-zombie) process; used to prove a group kill reached a grandchild.
function _o9_pid_alive(pid::Integer)
    ccall(:kill, Cint, (Cint, Cint), pid, 0) == 0 || return false
    stat_path = "/proc/$(pid)/stat"
    if isfile(stat_path)
        m = match(r"^\d+ \(.*\) (\w)", read(stat_path, String))
        m !== nothing && m.captures[1] == "Z" && return false
    end
    return true
end

# Run `cmd` with output sent to a file, wait at most `timeout_s`, then kill it (and its process
# group when `group_kill`) and wait at most `reap_s` for it to exit. Never blocks past those bounds.
function _o9_run_bounded(cmd::Cmd, timeout_s::Real; group_kill::Bool = false, reap_s::Real = 15.0)
    td = mktempdir()
    out_path = joinpath(td, "out.txt")
    err_path = joinpath(td, "err.txt")
    cmd_run = (group_kill && Sys.isunix()) ? Cmd(cmd; detach = true) : cmd
    proc = run(pipeline(ignorestatus(cmd_run); stdout = out_path, stderr = err_path); wait = false)
    pid = try Int(getpid(proc)) catch; 0 end
    pgid = (group_kill && Sys.isunix()) ? pid : 0
    timed_out = timedwait(() -> !process_running(proc), Float64(timeout_s); pollint = 0.05) === :timed_out
    if timed_out
        if Sys.iswindows()
            if pid > 0
                try
                    run(pipeline(ignorestatus(`taskkill /F /T /PID $pid`); stdout = devnull, stderr = devnull); wait = true)
                catch
                end
            end
        elseif Sys.isunix() && pgid > 1
            try
                ccall(:kill, Cint, (Cint, Cint), -pgid, 9)
            catch
            end
        end
        try
            kill(proc, Base.SIGKILL)
        catch
        end
    end
    exited = timedwait(() -> !process_running(proc), Float64(reap_s); pollint = 0.05) !== :timed_out
    out_txt = isfile(out_path) ? read(out_path, String) : ""
    err_txt = isfile(err_path) ? read(err_path, String) : ""
    txt = if isempty(out_txt)
        err_txt
    elseif isempty(err_txt)
        out_txt
    else
        endswith(out_txt, '\n') ? (out_txt * err_txt) : (out_txt * "\n" * err_txt)
    end
    try
        rm(td; recursive = true, force = true)
    catch
    end
    return (
        proc = proc,
        pgid = pgid,
        timed_out = timed_out,
        exited = exited,
        rc = exited ? _o9_exit_code(proc) : -1,
        out = txt,
        stdout = out_txt,
        stderr = err_txt,
    )
end

# The checks for the "worker mode with no files exits non-zero" real-subprocess test.
function _o9_check_empty_worker(cmd::Cmd, timeout_s::Real; group_kill::Bool = false, reap_s::Real = 15.0)
    r = _o9_run_bounded(cmd, timeout_s; group_kill = group_kill, reap_s = reap_s)
    @test !r.timed_out
    @test r.exited
    @test r.rc != 0
    @test occursin("Runtime worker include count guard", r.out)
    @test occursin("files=0", r.out)
    return r
end

# Run `f` in a scratch testset (output silenced) and return its raw pass/fail/error counts.
function _o9_scratch_counts(f)
    ts = Test.DefaultTestSet("o9 scratch")
    local result
    @_o9_with_testset ts begin
        redirect_stdout(devnull) do
            redirect_stderr(devnull) do
                result = f()
            end
        end
    end
    tc = Test.get_test_counts(ts)
    return (
        result = result,
        passes = tc.passes + tc.cumulative_passes,
        fails = tc.fails + tc.cumulative_fails,
        errors = tc.errors + tc.cumulative_errors,
    )
end


@testset "O9 Local Multi-Worker Runner" begin
    runner = _o9_load_module(_O9_RUNNER_JL, :_O9RunnerMod)

    @testset "partition_test_lanes & _parse_test_jobs" begin
        parse_jobs = getfield(runner, :_parse_test_jobs)
        partition_fn = getfield(runner, :partition_test_lanes)
        load_meta = getfield(runner, :_load_runtests_shard_meta)
        serial_set = getfield(runner, :SERIAL_LANE_FILES)

        @test Base.invokelatest(parse_jobs, "") == 1
        @test Base.invokelatest(parse_jobs, " 1 ") == 1
        @test Base.invokelatest(parse_jobs, "4") == 4
        for bad in ("0", "-1", "abc", "2/3")
            @test_throws ErrorException Base.invokelatest(parse_jobs, bad)
        end

        meta = Base.invokelatest(load_meta, _O9_RUNTESTS_JL)
        all_files = meta.all_files
        @test length(all_files) == 65

        # Independent expected serial-lane set (kills SERIAL_LANE_FILES = Set{String}())
        expected_serial_set = Set{String}([
            "test_m12_dnd_window.jl",
            "test_shm_bridge.jl",
            "test_m12_shm_v2.jl",
            "test_shm_example.jl",
            "test_dev_live_e2e.jl",
            "test_io_poll.jl",
            "test_app_shell.jl",
            "test_sprites_audio.jl",
            "test_live_edit.jl",
            "test_png_cache.jl",
            "test_typography.jl",
            "test_m13_unicode_atlas.jl",
            "test_regular_file.jl",
        ])
        @test serial_set == expected_serial_set
        @test issubset(expected_serial_set, Set(all_files))
        @test getfield(runner, :_RUNNER_DEFAULT_WEIGHTS) == meta.weights

        # N=1 preserves exact sequential list
        lanes1 = Base.invokelatest(partition_fn, all_files, 1; weights = meta.weights)
        @test length(lanes1) == 1
        @test lanes1[1] == all_files

        @test_throws ErrorException Base.invokelatest(partition_fn, all_files, 0)

        for n in (2, 3, 4)
            lanes = Base.invokelatest(partition_fn, all_files, n; weights = meta.weights)
            lanes_again = Base.invokelatest(partition_fn, all_files, n; weights = meta.weights)
            @test length(lanes) == n
            @test lanes == lanes_again # deterministic

            combined = vcat(lanes...)
            @test length(combined) == length(all_files)
            @test length(unique(combined)) == length(all_files)
            @test Set(combined) == Set(all_files)

            # Serial-lane files must appear ONLY in lane 1, never in lanes 2..n
            if length(lanes) == n
                for k in 2:n
                    @test !isempty(lanes[k])
                    @test all(f -> !(f in expected_serial_set), lanes[k])
                end
            end
            expected_serial = String[f for f in all_files if f in expected_serial_set]
            @test lanes[1] == expected_serial
            if n == 3
                lane_limits = findfirst(l -> "test_png_limits.jl" in l, lanes)
                lane_o10 = findfirst(l -> "test_o10_windows_gauntlet.jl" in l, lanes)
                @test lane_limits in (2, 3)
                @test lane_o10 in (2, 3)
                @test lane_limits != lane_o10
            end
        end

        # Composition with STRATA_TEST_SHARD: shard picks bucket, JOBS=2 partitions inside it
        s_map = Base.invokelatest(meta.assign_shards, all_files, 3)
        for k in 1:3
            bucket = String[f for f in all_files if s_map[f] == k]
            sh_lanes = Base.invokelatest(partition_fn, bucket, 2; weights = meta.weights)
            @test length(sh_lanes) == 2
            sh_comb = vcat(sh_lanes...)
            @test length(sh_comb) == length(bucket)
            @test Set(sh_comb) == Set(bucket)
            if length(sh_lanes) == 2 && any(f -> f in expected_serial_set, bucket)
                @test all(f -> !(f in expected_serial_set), sh_lanes[2])
            end
        end

        # Shards with zero SERIAL_LANE_FILES (e.g. from 4/6/12-way sharding) must keep lane 1
        # non-empty and pass real test/runtests.jl "Runtime worker include count guard" across all lanes.
        zero_serial_specs = String[]
        for n_sh in (4, 6, 12)
            s_map_z = Base.invokelatest(meta.assign_shards, all_files, n_sh)
            found_k = 0
            for sh_k in 1:n_sh
                bucket_z = String[f for f in all_files if s_map_z[f] == sh_k]
                if !isempty(bucket_z) && !any(f -> f in expected_serial_set, bucket_z)
                    found_k == 0 && (found_k = sh_k)
                    push!(zero_serial_specs, "$(sh_k)/$(n_sh)")
                    z_lanes = Base.invokelatest(partition_fn, bucket_z, 2; weights = meta.weights)
                    @test !isempty(z_lanes[1])
                    if length(bucket_z) >= 2
                        @test !isempty(z_lanes[2])
                    end
                    @test Set(vcat(z_lanes...)) == Set(bucket_z)
                    for (li, lf) in enumerate(z_lanes)
                        isempty(lf) && continue
                        res_z = _o9_eval_runtests_gating(
                            _O9_RUNTESTS_JL,
                            Dict{String, String}(
                                "STRATA_TEST_WORKER_MODE" => "1",
                                "STRATA_TEST_WORKER_FILES" => join(lf, ","),
                                "STRATA_TEST_WORKER_INLINE" => li == 1 ? "1" : "0",
                                "STRATA_TEST_WORKER_CI_SHARDING" => li == 1 ? "1" : "0",
                            ),
                        )
                        @test res_z.fails == 0
                        @test res_z.errors == 0
                        expected_inc = li == 1 ? vcat(lf, ["test_ci_sharding.jl", "test_o9_jobs.jl"]) : lf
                        @test res_z.included == expected_inc
                    end
                    break
                end
            end
            n_sh == 12 && @test found_k >= 1
        end
        @test !isempty(zero_serial_specs)
    end


    @testset "precompile JULIA_LOAD_PATH includes @stdlib" begin
        lp_fn = getfield(runner, :_load_path_with_stdlib)
        sep = Sys.iswindows() ? ";" : ":"

        # Unset: leave unset (default load path already has @stdlib)
        @test Base.invokelatest(lp_fn, Dict{String, String}()) === nothing
        # Fully empty yields String[], not the default path: prefix a default-path
        # entry and append @stdlib so `using Pkg; Pkg.precompile()` can see both.
        @test Base.invokelatest(lp_fn, Dict("JULIA_LOAD_PATH" => "")) == sep * "@stdlib"
        # Empty entries inside a non-empty value already mean the default path
        @test Base.invokelatest(lp_fn, Dict("JULIA_LOAD_PATH" => sep)) == sep
        @test Base.invokelatest(lp_fn, Dict("JULIA_LOAD_PATH" => "@" * sep)) == "@" * sep
        # Already present: do not duplicate
        @test Base.invokelatest(lp_fn, Dict("JULIA_LOAD_PATH" => "@stdlib")) == "@stdlib"
        already = "@" * sep * "@stdlib"
        @test Base.invokelatest(lp_fn, Dict("JULIA_LOAD_PATH" => already)) == already
        # Pkg.test-shaped path without Pkg: append @stdlib, keep inherited entries
        no_pkg = "@" * sep * "/tmp/env-without-pkg"
        @test Base.invokelatest(lp_fn, Dict("JULIA_LOAD_PATH" => no_pkg)) == no_pkg * sep * "@stdlib"
    end

    @testset "runtests.jl worker-mode gating & include guard" begin
        load_meta = getfield(runner, :_load_runtests_shard_meta)
        meta = Base.invokelatest(load_meta, _O9_RUNTESTS_JL)
        all_files = meta.all_files

        # Default sequential mode: runs PART1, PART2, inline testsets, shard guard, and CI/O9 suites (kills T1-T4)
        res_def = _o9_eval_runtests_gating(_O9_RUNTESTS_JL, Dict{String, String}())
        @test res_def.guard_ts == ["Runtime shard include count guard"]
        @test res_def.fails == 0
        @test res_def.errors == 0
        @test res_def.passes == 3
        @test res_def.included == vcat(all_files, ["test_ci_sharding.jl", "test_o9_jobs.jl"])
        @test "test_sprites_audio.jl" in res_def.included
        @test "test_ci_sharding.jl" in res_def.included
        @test "test_o9_jobs.jl" in res_def.included
        @test "All primitives, metrics, vertices & commands are isbits" in res_def.inline_ts
        @test "Milestone Spec & Slice Plan Gate" in res_def.inline_ts
        @test !occursin("STRATA_WORKER_SUMMARY", res_def.out)

        # Worker mode with files + INLINE=1 + CI_SHARDING=1
        res_w1 = _o9_eval_runtests_gating(
            _O9_RUNTESTS_JL,
            Dict{String, String}(
                "STRATA_TEST_WORKER_MODE" => "1",
                "STRATA_TEST_WORKER_FILES" => "test_layout_engine.jl,test_table.jl",
                "STRATA_TEST_WORKER_INLINE" => "1",
                "STRATA_TEST_WORKER_CI_SHARDING" => "1",
            ),
        )
        @test res_w1.guard_ts == ["Runtime worker include count guard"]
        @test res_w1.fails == 0
        @test res_w1.errors == 0
        @test res_w1.passes == 4
        @test res_w1.included == ["test_layout_engine.jl", "test_table.jl", "test_ci_sharding.jl", "test_o9_jobs.jl"]
        @test "All primitives, metrics, vertices & commands are isbits" in res_w1.inline_ts
        @test "Milestone Spec & Slice Plan Gate" in res_w1.inline_ts
        @test occursin("STRATA_WORKER_SUMMARY ", res_w1.out)
        @test occursin("files=2", res_w1.out)

        # Worker mode with files + INLINE=0 + CI_SHARDING=0
        res_w2 = _o9_eval_runtests_gating(
            _O9_RUNTESTS_JL,
            Dict{String, String}(
                "STRATA_TEST_WORKER_MODE" => "1",
                "STRATA_TEST_WORKER_FILES" => "test_table.jl",
                "STRATA_TEST_WORKER_INLINE" => "0",
                "STRATA_TEST_WORKER_CI_SHARDING" => "0",
            ),
        )
        @test res_w2.guard_ts == ["Runtime worker include count guard"]
        @test res_w2.fails == 0
        @test res_w2.errors == 0
        @test res_w2.passes == 4
        @test res_w2.included == ["test_table.jl"]
        @test isempty(res_w2.inline_ts)
        @test occursin("files=1", res_w2.out)

        # Worker mode with missing/empty STRATA_TEST_WORKER_FILES must fail loudly via worker include guard
        res_w_empty = _o9_eval_runtests_gating(
            _O9_RUNTESTS_JL,
            Dict{String, String}("STRATA_TEST_WORKER_MODE" => "1"),
        )
        @test res_w_empty.guard_ts == ["Runtime worker include count guard"]
        @test res_w_empty.fails == 2
        @test res_w_empty.errors == 0

        # Real subprocess check: STRATA_TEST_WORKER_MODE=1 with no STRATA_TEST_WORKER_FILES exits non-zero
        julia_exe = first(Base.julia_cmd().exec)
        empty_env = copy(ENV)
        empty_env["STRATA_TEST_WORKER_MODE"] = "1"
        empty_env["STRATA_TEST_WORKER_FILES"] = ""
        empty_env["STRATA_TEST_WORKER_INLINE"] = "0"
        empty_env["STRATA_TEST_WORKER_CI_SHARDING"] = "0"
        # Put the top-level child in its own process group so timeout cleanup kills any
        # recursive descendants too; nested children stay in that same group (detach = false).
        is_nested_child = get(ENV, "_O9_WORKER_SUBPROC_DETACHED", "") == "1"
        empty_env["_O9_WORKER_SUBPROC_DETACHED"] = "1"
        empty_cmd = Cmd(`$julia_exe --startup-file=no --project=$_O9_ROOT $_O9_RUNTESTS_JL`; env = empty_env, dir = _O9_ROOT, detach = !is_nested_child)
        # Normal unmutated child median is ~7.24 s; 120 s (~16.6x) bounds hangs/recursion (e.g. T1b) cleanly.
        worker_subproc_timeout_s = 120.0
        _o9_check_empty_worker(empty_cmd, worker_subproc_timeout_s; group_kill = Sys.isunix() && !is_nested_child)
    end

    @testset "bounded subprocess check kills a hung job and reports a nonzero code" begin
        # Forced-hang fixture: a real julia job that prints the markers the empty-worker check
        # looks for, then sleeps far past a short timeout. On POSIX it also starts a grandchild
        # in the same process group, so the group kill is observable.
        julia_exe = first(Base.julia_cmd().exec)
        hang_script = """
        println("Runtime worker include count guard files=0")
        if !Sys.iswindows()
            gp = run(pipeline(`sleep 600`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
            println("GRANDCHILD_PID=", getpid(gp))
        end
        flush(stdout)
        sleep(600)
        """
        hang_cmd = Cmd(`$julia_exe --startup-file=no -e $hang_script`; detach = true)
        hang_timeout_s = 8.0
        grandchild_pid = 0
        r = nothing
        try
            counts = _o9_scratch_counts() do
                _o9_check_empty_worker(hang_cmd, hang_timeout_s; group_kill = true, reap_s = 15.0)
            end
            r = counts.result
            # Exactly one assertion fails under the hang: `!timed_out`. A mutated `!timed_out`
            # (always true), a missing kill, or a raw (unmapped) exit code changes these counts.
            @test counts.errors == 0
            @test counts.fails == 1
            @test counts.passes == 4
            @test r.timed_out
            @test r.exited
            if Sys.isunix()
                @test r.rc == 128 + 9
                gm = match(r"GRANDCHILD_PID=(\d+)", r.out)
                @test gm !== nothing
                if gm !== nothing
                    grandchild_pid = parse(Int, gm.captures[1])
                    gone = timedwait(() -> !_o9_pid_alive(grandchild_pid), 10.0; pollint = 0.05) !== :timed_out
                    @test gone
                end
            else
                @test r.rc != 0
                @test_skip false # grandchild process-group kill is POSIX-only
            end
        finally
            # Never leave a hung job behind, even if a mutant removed the kill under test.
            if r !== nothing
                try
                    process_running(r.proc) && kill(r.proc, Base.SIGKILL)
                catch
                end
                if Sys.isunix() && r.pgid > 1
                    try
                        ccall(:kill, Cint, (Cint, Cint), -r.pgid, 9)
                    catch
                    end
                end
            end
            if grandchild_pid > 1
                try
                    ccall(:kill, Cint, (Cint, Cint), grandchild_pid, 9)
                catch
                end
            end
        end
    end

    @testset "bounded subprocess check flags a job that exits 0" begin
        # A job that prints the markers and exits cleanly must fail exactly the `rc != 0` assertion.
        julia_exe = first(Base.julia_cmd().exec)
        ok_script = "println(\"Runtime worker include count guard files=0\")"
        ok_cmd = Cmd(`$julia_exe --startup-file=no -e $ok_script`)
        counts = _o9_scratch_counts() do
            _o9_check_empty_worker(ok_cmd, 60.0)
        end
        @test counts.errors == 0
        @test counts.fails == 1
        @test counts.passes == 4
        @test !counts.result.timed_out
        @test counts.result.exited
        @test counts.result.rc == 0
    end

    @testset "Worker exit-code propagation & count aggregation" begin
        run_jobs_fn = getfield(runner, :run_test_jobs)
        mktempdir() do td
            proj = joinpath(td, "proj")
            tdir = joinpath(proj, "test")
            mkpath(tdir)
            write(joinpath(proj, "Project.toml"), "name = \"MiniFixture\"\nversion = \"0.1.0\"\n\n[deps]\nTest = \"8dfed614-e22c-5e08-85e1-65c5234f0b40\"\n")
            write(joinpath(tdir, "f1.jl"), "@test 1 + 1 == 2\n")
            write(joinpath(tdir, "f2.jl"), "@test 2 + 2 == 4\n")
            write(joinpath(tdir, "f3.jl"), "@test 3 + 3 == 6\n")

            rc_ok = Base.invokelatest(
                run_jobs_fn;
                root = proj,
                n_jobs = 2,
                files_override = String["f1.jl", "f2.jl", "f3.jl"],
                test_dir_override = tdir,
                fixture_mode = true,
                quiet = true,
            )
            @test rc_ok == 0

            # Failing test in parallel worker must propagate non-zero exit code
            write(joinpath(tdir, "f3.jl"), "@test 3 + 3 == 999\n")
            rc_fail = Base.invokelatest(
                run_jobs_fn;
                root = proj,
                n_jobs = 2,
                files_override = String["f1.jl", "f2.jl", "f3.jl"],
                test_dir_override = tdir,
                fixture_mode = true,
                quiet = true,
            )
            @test rc_fail != 0

            # Worker process exiting non-zero without @testset summary must also fail the run
            write(joinpath(tdir, "f3.jl"), "exit(2)\n")
            rc_exit = Base.invokelatest(
                run_jobs_fn;
                root = proj,
                n_jobs = 2,
                files_override = String["f1.jl", "f2.jl", "f3.jl"],
                test_dir_override = tdir,
                fixture_mode = true,
                quiet = true,
            )
            @test rc_exit != 0

            # Clean summary followed by non-zero exit (atexit) must fail the run (kills R10)
            write(joinpath(tdir, "f3.jl"), "@test 3 + 3 == 6\natexit(() -> exit(7))\n")
            rc_atexit = Base.invokelatest(
                run_jobs_fn;
                root = proj,
                n_jobs = 2,
                files_override = String["f1.jl", "f2.jl", "f3.jl"],
                test_dir_override = tdir,
                fixture_mode = true,
                quiet = true,
            )
            @test rc_atexit != 0

            # Clean summary followed by signal termination must fail the run (kills R11)
            if Sys.isunix()
                write(joinpath(tdir, "f3.jl"), "@test 3 + 3 == 6\natexit(() -> ccall(:kill, Cint, (Cint, Cint), getpid(), 9))\n")
                rc_sig = Base.invokelatest(
                    run_jobs_fn;
                    root = proj,
                    n_jobs = 2,
                    files_override = String["f1.jl", "f2.jl", "f3.jl"],
                    test_dir_override = tdir,
                    fixture_mode = true,
                    quiet = true,
                )
                @test rc_sig != 0
            else
                @test_skip false
            end

            # Empty files_override must fail via total_files >= 1 guard (kills R21 & R17)
            rc_empty = Base.invokelatest(
                run_jobs_fn;
                root = proj,
                n_jobs = 2,
                files_override = String[],
                test_dir_override = tdir,
                fixture_mode = true,
                quiet = true,
            )
            @test rc_empty != 0
        end

        # Non-fixture worker env, zero-serial-file lane distribution (kills R12, R13, R18),
        # per-worker cache/home redirects (item 9), tmp_root cleanup, and isolated depot.
        mktempdir() do td
            fake_proj = joinpath(td, "fake_proj")
            log_dir = joinpath(td, "env_logs")
            depot_dir = joinpath(td, "depot")
            mkpath(joinpath(fake_proj, "src"))
            mkpath(joinpath(fake_proj, "test"))
            mkpath(log_dir)
            mkpath(depot_dir)
            sep = Sys.iswindows() ? ";" : ":"
            isolated_depot = depot_dir * sep * join(DEPOT_PATH, sep)

            write(
                joinpath(fake_proj, "Project.toml"),
                "name = \"MiniEnvProj\"\nuuid = \"11111111-2222-3333-4444-555555555555\"\nversion = \"0.1.0\"\n\n[deps]\nTest = \"8dfed614-e22c-5e08-85e1-65c5234f0b40\"\n",
            )
            write(joinpath(fake_proj, "src", "MiniEnvProj.jl"), "module MiniEnvProj\nend\n")
            write(
                joinpath(fake_proj, "test", "runtests.jl"),
                """
                using Test
                log_dir = get(ENV, "O9_ENV_LOG_DIR", "")
                w_files = filter(!isempty, split(get(ENV, "STRATA_TEST_WORKER_FILES", ""), ','))
                keys_to_log = [
                    "STRATA_TEST_WORKER_MODE",
                    "STRATA_TEST_WORKER_FILES",
                    "STRATA_TEST_WORKER_INLINE",
                    "STRATA_TEST_WORKER_CI_SHARDING",
                    "TMPDIR",
                    "TEMP",
                    "TMP",
                    "XDG_CACHE_HOME",
                    "LOCALAPPDATA",
                    "HOME",
                    "USERPROFILE",
                    "JULIA_DEPOT_PATH",
                ]
                dir_keys = ["TMPDIR", "TEMP", "TMP", "XDG_CACHE_HOME", "LOCALAPPDATA", "HOME", "USERPROFILE"]
                rec_path = joinpath(log_dir, "worker_\$(getpid())_\$(isempty(w_files) ? "empty" : "files").txt")
                open(rec_path, "w") do io
                    for k in keys_to_log
                        println(io, k, "=", get(ENV, k, ""))
                    end
                    for k in dir_keys
                        v = get(ENV, k, "")
                        println(io, "DIR_EXISTS_", k, "=", (!isempty(v) && isdir(v)) ? "1" : "0")
                    end
                end
                println("STRATA_WORKER_SUMMARY pass=1 fail=0 error=0 broken=0 files=\$(length(w_files))")
                flush(stdout)
                """,
            )

            # Non-serial files distribute across lanes 1 and 2 (f1.jl in lane 1, f2.jl in lane 2)
            rc_env = withenv("O9_ENV_LOG_DIR" => log_dir, "JULIA_DEPOT_PATH" => isolated_depot) do
                Base.invokelatest(
                    run_jobs_fn;
                    root = fake_proj,
                    n_jobs = 2,
                    files_override = String["f1.jl", "f2.jl"],
                    fixture_mode = false,
                    quiet = true,
                )
            end
            @test rc_env == 0

            rec_files = sort(readdir(log_dir; join = true))
            @test length(rec_files) == 2

            recs = Dict{String, String}[]
            for rf in rec_files
                d = Dict{String, String}()
                for ln in eachline(rf)
                    parts = split(ln, '='; limit = 2)
                    length(parts) == 2 && (d[String(parts[1])] = String(parts[2]))
                end
                push!(recs, d)
            end

            lane1_recs = filter(d -> get(d, "STRATA_TEST_WORKER_FILES", "") == "f1.jl", recs)
            lane2_recs = filter(d -> get(d, "STRATA_TEST_WORKER_FILES", "") == "f2.jl", recs)
            @test length(lane1_recs) == 1
            @test length(lane2_recs) == 1

            if length(lane1_recs) == 1 && length(lane2_recs) == 1
                r1 = lane1_recs[1]
                r2 = lane2_recs[1]
                @test r1["STRATA_TEST_WORKER_MODE"] == "1"
                @test r2["STRATA_TEST_WORKER_MODE"] == "1"
                @test r1["STRATA_TEST_WORKER_INLINE"] == "1"
                @test r1["STRATA_TEST_WORKER_CI_SHARDING"] == "1"
                @test r2["STRATA_TEST_WORKER_INLINE"] == "0"
                @test r2["STRATA_TEST_WORKER_CI_SHARDING"] == "0"
                @test !isempty(r1["JULIA_DEPOT_PATH"])
                @test !isempty(r2["JULIA_DEPOT_PATH"])
                @test !isdir(dirname(r1["TMPDIR"]))

                for k in ("TMPDIR", "TEMP", "TMP", "XDG_CACHE_HOME", "LOCALAPPDATA", "HOME", "USERPROFILE")
                    @test !isempty(r1[k])
                    @test !isempty(r2[k])
                    @test r1[k] != r2[k]
                    @test r1[k] != get(ENV, k, "")
                    @test r2[k] != get(ENV, k, "")
                    @test r1["DIR_EXISTS_" * k] == "1"
                    @test r2["DIR_EXISTS_" * k] == "1"
                end
            end


            # Pkg.test-shaped load path without Pkg: precompile child must still
            # exit 0 (kills reverting the @stdlib append).
            no_pkg_env = joinpath(td, "env_without_pkg")
            mkpath(no_pkg_env)
            write(joinpath(no_pkg_env, "Project.toml"), "[deps]\n")
            log_dir_stdlib = joinpath(td, "env_logs_stdlib")
            mkpath(log_dir_stdlib)
            rc_stdlib = withenv(
                "O9_ENV_LOG_DIR" => log_dir_stdlib,
                "JULIA_DEPOT_PATH" => isolated_depot,
                "JULIA_LOAD_PATH" => "@" * sep * no_pkg_env,
            ) do
                Base.invokelatest(
                    run_jobs_fn;
                    root = fake_proj,
                    n_jobs = 2,
                    files_override = String["f1.jl", "f2.jl"],
                    fixture_mode = false,
                    quiet = true,
                )
            end
            @test rc_stdlib == 0

            # Fully empty JULIA_LOAD_PATH must still let the precompile child
            # `using Pkg; Pkg.precompile()` (kills leaving "" unchanged, or
            # returning only "@stdlib" without a default-path entry).
            lp_fn = getfield(runner, :_load_path_with_stdlib)
            empty_lp = Base.invokelatest(lp_fn, Dict("JULIA_LOAD_PATH" => ""))
            @test empty_lp == (Sys.iswindows() ? ";" : ":") * "@stdlib"
            julia_exe = first(Base.julia_cmd().exec)
            empty_pre = addenv(
                Cmd(`$julia_exe --startup-file=no --project=$fake_proj -e "using Pkg; Pkg.precompile()"`; dir = fake_proj),
                "JULIA_LOAD_PATH" => empty_lp,
                "JULIA_DEPOT_PATH" => isolated_depot,
            )
            r_empty_pre = _o9_run_bounded(empty_pre, 120.0; group_kill = Sys.isunix())
            @test !r_empty_pre.timed_out
            @test r_empty_pre.exited
            @test r_empty_pre.rc == 0

            # Precompile failure must surface output to stderr rather than swallowing to devnull
            write(joinpath(fake_proj, "src", "MiniEnvProj.jl"), "module MiniEnvProj\nfunction broken(\nend\n")
            julia_exe = first(Base.julia_cmd().exec)
            pre_script = """
            include($(repr(_O9_RUNNER_JL)))
            rc = run_test_jobs(; root = $(repr(fake_proj)), n_jobs = 2, files_override = String["f1.jl"], fixture_mode = false, quiet = true)
            exit(rc)
            """
            pre_cmd = addenv(
                Cmd(`$julia_exe --startup-file=no --project=$_O9_ROOT -e $pre_script`; dir = _O9_ROOT),
                "JULIA_DEPOT_PATH" => isolated_depot,
            )
            r_pre_fail = _o9_run_bounded(pre_cmd, 120.0; group_kill = Sys.isunix())
            @test !r_pre_fail.timed_out
            @test r_pre_fail.exited
            @test r_pre_fail.rc != 0
            @test !isempty(strip(r_pre_fail.out))

            # Healthy root project with a reachable broken unused transitive dep in Manifest.toml must still exit 0
            # (MiniEnvProj -> DirectGoodDep -> BrokenUnusedDep, without `using BrokenUnusedDep`).
            direct_dep_dir = joinpath(td, "DirectGoodDep")
            mkpath(joinpath(direct_dep_dir, "src"))
            broken_dep_dir = joinpath(td, "BrokenUnusedDep")
            mkpath(joinpath(broken_dep_dir, "src"))
            write(
                joinpath(broken_dep_dir, "Project.toml"),
                "name = \"BrokenUnusedDep\"\nuuid = \"99999999-8888-7777-6666-555555555555\"\nversion = \"0.1.0\"\n",
            )
            write(joinpath(broken_dep_dir, "src", "BrokenUnusedDep.jl"), "module BrokenUnusedDep\nfunction broken(\nend\n")
            write(
                joinpath(direct_dep_dir, "Project.toml"),
                "name = \"DirectGoodDep\"\nuuid = \"22222222-3333-4444-5555-666666666666\"\nversion = \"0.1.0\"\n\n[deps]\nBrokenUnusedDep = \"99999999-8888-7777-6666-555555555555\"\n",
            )
            write(joinpath(direct_dep_dir, "src", "DirectGoodDep.jl"), "module DirectGoodDep\nend\n")
            write(
                joinpath(fake_proj, "Project.toml"),
                "name = \"MiniEnvProj\"\nuuid = \"11111111-2222-3333-4444-555555555555\"\nversion = \"0.1.0\"\n\n[deps]\nDirectGoodDep = \"22222222-3333-4444-5555-666666666666\"\nTest = \"8dfed614-e22c-5e08-85e1-65c5234f0b40\"\n",
            )
            write(joinpath(fake_proj, "src", "MiniEnvProj.jl"), "module MiniEnvProj\nusing DirectGoodDep\nend\n")
            write(
                joinpath(fake_proj, "Manifest.toml"),
                """
                julia_version = "$(VERSION)"
                manifest_format = "2.0"

                [[deps.BrokenUnusedDep]]
                path = $(repr(broken_dep_dir))
                uuid = "99999999-8888-7777-6666-555555555555"
                version = "0.1.0"

                [[deps.DirectGoodDep]]
                deps = ["BrokenUnusedDep"]
                path = $(repr(direct_dep_dir))
                uuid = "22222222-3333-4444-5555-666666666666"
                version = "0.1.0"

                [[deps.Test]]
                uuid = "8dfed614-e22c-5e08-85e1-65c5234f0b40"
                """,
            )
            log_dir_trans = joinpath(td, "env_logs_trans")
            mkpath(log_dir_trans)
            rc_trans = withenv("O9_ENV_LOG_DIR" => log_dir_trans, "JULIA_DEPOT_PATH" => isolated_depot) do
                Base.invokelatest(
                    run_jobs_fn;
                    root = fake_proj,
                    n_jobs = 2,
                    files_override = String["f1.jl", "f2.jl"],
                    fixture_mode = false,
                    quiet = true,
                )
            end
            @test rc_trans == 0
        end

        # Direct unit killers for _aggregate_worker_results (isolate r.rc != 0 from summary.fail > 0)
        agg_fn = getfield(runner, :_aggregate_worker_results)
        t_files = String["a.jl", "b.jl", "c.jl"]
        t_lanes = Vector{String}[String["a.jl"], String["b.jl", "c.jl"]]

        agg_ok = Base.invokelatest(
            agg_fn,
            [
                (lane = 1, rc = 0, out = "", summary = (pass = 2, fail = 0, error = 0, broken = 1, files = 1), expected_files = 1),
                (lane = 2, rc = 0, out = "", summary = (pass = 4, fail = 0, error = 0, broken = 2, files = 2), expected_files = 2),
            ],
            t_files,
            t_lanes;
            quiet = true,
        )
        @test agg_ok.rc == 0
        @test agg_ok.pass == 9 # 6 worker + 3 guard asserts
        @test agg_ok.fail == 0
        @test agg_ok.error == 0
        @test agg_ok.broken == 3
        @test agg_ok.files == 3

        # Kills O9-M4 independently: rc != 0 even when summary has fail=0, error=0, matching files
        agg_bad_rc = Base.invokelatest(
            agg_fn,
            [
                (lane = 1, rc = 2, out = "", summary = (pass = 2, fail = 0, error = 0, broken = 0, files = 1), expected_files = 1),
                (lane = 2, rc = 0, out = "", summary = (pass = 4, fail = 0, error = 0, broken = 0, files = 2), expected_files = 2),
            ],
            t_files,
            t_lanes;
            quiet = true,
        )
        @test agg_bad_rc.rc != 0
        @test agg_bad_rc.fail == 0
        @test agg_bad_rc.error == 0
        @test agg_bad_rc.files == 3

        # Kills O9-M4b & R20 independently: summary.fail > 0 on lane 1 followed by lane 2 fail=0
        agg_bad_fail = Base.invokelatest(
            agg_fn,
            [
                (lane = 1, rc = 0, out = "", summary = (pass = 1, fail = 1, error = 0, broken = 0, files = 1), expected_files = 1),
                (lane = 2, rc = 0, out = "", summary = (pass = 4, fail = 0, error = 0, broken = 0, files = 2), expected_files = 2),
            ],
            t_files,
            t_lanes;
            quiet = true,
        )
        @test agg_bad_fail.rc != 0
        @test agg_bad_fail.fail == 1
        @test agg_bad_fail.error == 0
        @test agg_bad_fail.files == 3

        # Kills R22 independently: summary.error > 0 on lane 1 followed by lane 2 error=0
        agg_bad_err = Base.invokelatest(
            agg_fn,
            [
                (lane = 1, rc = 0, out = "", summary = (pass = 1, fail = 0, error = 1, broken = 0, files = 1), expected_files = 1),
                (lane = 2, rc = 0, out = "", summary = (pass = 4, fail = 0, error = 0, broken = 0, files = 2), expected_files = 2),
            ],
            t_files,
            t_lanes;
            quiet = true,
        )
        @test agg_bad_err.rc != 0
        @test agg_bad_err.fail == 0
        @test agg_bad_err.error == 1
        @test agg_bad_err.files == 3

        agg_missing_sum = Base.invokelatest(
            agg_fn,
            [
                (lane = 1, rc = 0, out = "", summary = nothing, expected_files = 1),
                (lane = 2, rc = 0, out = "", summary = (pass = 4, fail = 0, error = 0, broken = 0, files = 2), expected_files = 2),
            ],
            t_files,
            t_lanes;
            quiet = true,
        )
        @test agg_missing_sum.rc != 0
        @test agg_missing_sum.fail == 1
        @test agg_missing_sum.error == 0
        @test agg_missing_sum.files == 2

        # Kills R14 independently of union file-count guard: empty lane 1 missing summary while lane 2 covers all target_files
        agg_missing_sum_empty_lane1 = Base.invokelatest(
            agg_fn,
            [
                (lane = 1, rc = 0, out = "", summary = nothing, expected_files = 0),
                (lane = 2, rc = 0, out = "", summary = (pass = 6, fail = 0, error = 0, broken = 0, files = 3), expected_files = 3),
            ],
            t_files,
            Vector{String}[String[], copy(t_files)];
            quiet = true,
        )
        @test agg_missing_sum_empty_lane1.rc != 0
        @test agg_missing_sum_empty_lane1.fail == 0
        @test agg_missing_sum_empty_lane1.files == 3

        agg_bad_files = Base.invokelatest(
            agg_fn,
            [
                (lane = 1, rc = 0, out = "", summary = (pass = 2, fail = 0, error = 0, broken = 0, files = 0), expected_files = 1),
                (lane = 2, rc = 0, out = "", summary = (pass = 4, fail = 0, error = 0, broken = 0, files = 2), expected_files = 2),
            ],
            t_files,
            t_lanes;
            quiet = true,
        )
        @test agg_bad_files.rc != 0
        @test agg_bad_files.fail == 1
        @test agg_bad_files.error == 0
        @test agg_bad_files.files == 2

        # Kills R19 independently of union file-count guard: per-lane file skew sums to length(target_files)
        agg_skewed_files = Base.invokelatest(
            agg_fn,
            [
                (lane = 1, rc = 0, out = "", summary = (pass = 0, fail = 0, error = 0, broken = 0, files = 0), expected_files = 1),
                (lane = 2, rc = 0, out = "", summary = (pass = 6, fail = 0, error = 0, broken = 0, files = 3), expected_files = 2),
            ],
            t_files,
            t_lanes;
            quiet = true,
        )
        @test agg_skewed_files.rc != 0
        @test agg_skewed_files.fail == 0
        @test agg_skewed_files.files == 3

        # Kills R21 & R17 directly on _aggregate_worker_results: empty target_files must fail
        agg_empty = Base.invokelatest(
            agg_fn,
            [
                (lane = 1, rc = 0, out = "", summary = (pass = 0, fail = 0, error = 0, broken = 0, files = 0), expected_files = 0),
            ],
            String[],
            Vector{String}[String[]];
            quiet = true,
        )
        @test agg_empty.rc != 0
        @test agg_empty.fail == 1
        @test agg_empty.error == 0
        @test agg_empty.files == 0

        # Multi-summary _parse_worker_summary takes the last summary line
        parse_sum_fn = getfield(runner, :_parse_worker_summary)
        multi_sum = Base.invokelatest(
            parse_sum_fn,
            "STRATA_WORKER_SUMMARY pass=1 fail=1 error=0 broken=0 files=1\nSTRATA_WORKER_SUMMARY pass=5 fail=0 error=0 broken=1 files=2\n",
        )
        @test multi_sum == (pass = 5, fail = 0, error = 0, broken = 1, files = 2)

        # timed_out=true with rc=0 and clean summary must still fail
        agg_timed_out = Base.invokelatest(
            agg_fn,
            [
                (lane = 1, rc = 0, out = "", summary = (pass = 2, fail = 0, error = 0, broken = 0, files = 1), expected_files = 1, timed_out = true),
                (lane = 2, rc = 0, out = "", summary = (pass = 4, fail = 0, error = 0, broken = 0, files = 2), expected_files = 2, timed_out = false),
            ],
            t_files,
            t_lanes;
            quiet = true,
        )
        @test agg_timed_out.rc != 0

        # Mismatched lanes vs target_files must fail
        agg_lane_mismatch = Base.invokelatest(
            agg_fn,
            [
                (lane = 1, rc = 0, out = "", summary = (pass = 2, fail = 0, error = 0, broken = 0, files = 1), expected_files = 1),
                (lane = 2, rc = 0, out = "", summary = (pass = 4, fail = 0, error = 0, broken = 0, files = 2), expected_files = 2),
            ],
            t_files,
            Vector{String}[String["a.jl"], String["b.jl"]];
            quiet = true,
        )
        @test agg_lane_mismatch.rc != 0
    end

    @testset "Worker timeout config & forced-hang worker termination" begin
        parse_to = getfield(runner, :_parse_worker_timeout_s)
        run_jobs_fn = getfield(runner, :run_test_jobs)

        @test Base.invokelatest(parse_to, "") == 600.0
        @test Base.invokelatest(parse_to, " 45.5 ") == 45.5
        for bad in ("0", "-1", "abc", "NaN", "Inf")
            @test_throws ErrorException Base.invokelatest(parse_to, bad)
        end

        mktempdir() do td
            proj = joinpath(td, "hang_proj")
            tdir = joinpath(proj, "test")
            gc_pid_file = joinpath(td, "hang_gc.pid")
            mkpath(tdir)
            write(joinpath(proj, "Project.toml"), "name = \"HangFixture\"\nversion = \"0.1.0\"\n\n[deps]\nTest = \"8dfed614-e22c-5e08-85e1-65c5234f0b40\"\n")
            write(joinpath(tdir, "ok.jl"), "@test 1 + 1 == 2\n")
            write(
                joinpath(tdir, "hang.jl"),
                """
                if !Sys.iswindows()
                    gp = run(pipeline(`sleep 600`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                    write($(repr(gc_pid_file)), string(getpid(gp)))
                end
                println("STRATA_WORKER_SUMMARY pass=1 fail=0 error=0 broken=0 files=1")
                flush(stdout)
                sleep(600)
                """,
            )

            gc_pid = 0
            try
                t0 = time()
                rc_to = Base.invokelatest(
                    run_jobs_fn;
                    root = proj,
                    n_jobs = 2,
                    files_override = String["ok.jl", "hang.jl"],
                    test_dir_override = tdir,
                    fixture_mode = true,
                    quiet = true,
                    worker_timeout_s = 3.0,
                )
                dt = time() - t0
                @test rc_to != 0
                @test dt < 12.0
                if Sys.isunix()
                    @test isfile(gc_pid_file)
                    gc_pid = isfile(gc_pid_file) ? parse(Int, strip(read(gc_pid_file, String))) : 0
                    @test gc_pid > 1
                    gone = timedwait(() -> !_o9_pid_alive(gc_pid), 10.0; pollint = 0.05) !== :timed_out
                    @test gone
                else
                    @test_skip false
                end
            finally
                if gc_pid > 1
                    try
                        ccall(:kill, Cint, (Cint, Cint), gc_pid, 9)
                    catch
                    end
                end
            end
        end

        # Direct _run_proc_bounded timeout check: kills Survivor #3 (rc != 0 on timeout)
        run_bounded_fn = getfield(runner, :_run_proc_bounded)
        julia_exe = first(Base.julia_cmd().exec)
        mktempdir() do td
            r_to = Base.invokelatest(
                run_bounded_fn,
                Cmd(`$julia_exe --startup-file=no -e "sleep(600)"`),
                joinpath(td, "direct_to.log"),
                1.5;
                reap_s = 10.0,
            )
            @test r_to.timed_out
            @test r_to.exited
            @test r_to.rc != 0
        end
    end

    @testset "stdout/stderr preservation & group_kill detach" begin
        run_jobs_fn = getfield(runner, :run_test_jobs)
        run_bounded_fn = getfield(runner, :_run_proc_bounded)
        julia_exe = first(Base.julia_cmd().exec)

        # 1. Passing worker with late stderr after STRATA_WORKER_SUMMARY must succeed (no offset-0 clobber)
        mktempdir() do td
            proj = joinpath(td, "pass_err_proj")
            tdir = joinpath(proj, "test")
            mkpath(tdir)
            write(joinpath(proj, "Project.toml"), "name = \"PassErrFixture\"\nversion = \"0.1.0\"\n\n[deps]\nTest = \"8dfed614-e22c-5e08-85e1-65c5234f0b40\"\n")
            write(
                joinpath(tdir, "ok_late_err.jl"),
                """
                @test 1 + 1 == 2
                atexit(() -> (println(stderr, "LATE_STDERR_" * repeat("z", 160)); flush(stderr)))
                """,
            )
            rc_late = Base.invokelatest(
                run_jobs_fn;
                root = proj,
                n_jobs = 2,
                files_override = String["ok_late_err.jl"],
                test_dir_override = tdir,
                fixture_mode = true,
                quiet = true,
            )
            @test rc_late == 0
        end

        # 2. Failing worker writing both stdout (Test Failed + STRATA_WORKER_SUMMARY) and late stderr
        #    must preserve all three in _run_proc_bounded output
        mktempdir() do td
            fail_script = """
            using Test
            try
                @testset "OuterFail" begin
                    @test false
                end
            finally
                println("STRATA_WORKER_SUMMARY pass=0 fail=1 error=0 broken=0 files=1")
                flush(stdout)
                println(stderr, "STDERR_DIAG_" * repeat("e", 160))
                flush(stderr)
            end
            """
            r_fail = Base.invokelatest(
                run_bounded_fn,
                Cmd(`$julia_exe --startup-file=no -e $fail_script`),
                joinpath(td, "fail_diag.log"),
                30.0;
                reap_s = 10.0,
            )
            @test r_fail.rc != 0
            @test occursin("Test Failed", r_fail.stdout)
            @test occursin("Test Failed", r_fail.out)
            @test occursin("STRATA_WORKER_SUMMARY", r_fail.stdout)
            @test occursin("STRATA_WORKER_SUMMARY", r_fail.out)
            @test occursin("STDERR_DIAG_", r_fail.stderr)
            @test occursin("STDERR_DIAG_", r_fail.out)
        end

        # 3. _o9_run_bounded preserves stdout + longer stderr, and group_kill=true detaches even when
        #    caller Cmd does NOT set detach=true
        r_both = _o9_run_bounded(
            Cmd(`$julia_exe --startup-file=no -e "println(\"OUT_MARK\"); flush(stdout); println(stderr, \"ERR_MARK_\" * repeat(\"x\", 160)); flush(stderr)"`),
            30.0,
        )
        @test r_both.rc == 0
        @test occursin("OUT_MARK", r_both.stdout)
        @test occursin("OUT_MARK", r_both.out)
        @test occursin("ERR_MARK_", r_both.stderr)
        @test occursin("ERR_MARK_", r_both.out)

        non_detach_script = """
        if !Sys.iswindows()
            gp = run(pipeline(`sleep 600`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
            println("GRANDCHILD_PID=", getpid(gp))
        end
        flush(stdout)
        sleep(600)
        """
        # Intentionally NO `detach = true` on this Cmd: _o9_run_bounded(..., group_kill = true) must detach it
        non_detach_cmd = Cmd(`$julia_exe --startup-file=no -e $non_detach_script`)
        gc_pid2 = 0
        r_nd = nothing
        try
            r_nd = _o9_run_bounded(non_detach_cmd, 2.0; group_kill = Sys.isunix(), reap_s = 10.0)
            @test r_nd.timed_out
            @test r_nd.exited
            @test r_nd.rc != 0
            if Sys.isunix()
                gm2 = match(r"GRANDCHILD_PID=(\d+)", r_nd.out)
                @test gm2 !== nothing
                if gm2 !== nothing
                    gc_pid2 = parse(Int, gm2.captures[1])
                    gone2 = timedwait(() -> !_o9_pid_alive(gc_pid2), 10.0; pollint = 0.05) !== :timed_out
                    @test gone2
                end
            else
                @test_skip false
            end
        finally
            if r_nd !== nothing
                try
                    process_running(r_nd.proc) && kill(r_nd.proc, Base.SIGKILL)
                catch
                end
                if Sys.isunix() && r_nd.pgid > 1
                    try
                        ccall(:kill, Cint, (Cint, Cint), -r_nd.pgid, 9)
                    catch
                    end
                end
            end
            if gc_pid2 > 1
                try
                    ccall(:kill, Cint, (Cint, Cint), gc_pid2, 9)
                catch
                end
            end
        end
    end

    @testset "End-to-end shard composition against real runtests.jl guard" begin
        run_jobs_fn = getfield(runner, :run_test_jobs)
        rt_src = read(_O9_RUNTESTS_JL, String)
        m_help = match(
            r"(# --- BEGIN STRATA_TEST_SHARD HELPERS ---\r?\n.*?\r?\n# --- END STRATA_TEST_SHARD HELPERS ---)"s,
            rt_src,
        )
        @test m_help !== nothing
        helpers_block = String(m_help.captures[1])
        load_meta = getfield(runner, :_load_runtests_shard_meta)
        meta = Base.invokelatest(load_meta, _O9_RUNTESTS_JL)

        mktempdir() do td
            sh_proj = joinpath(td, "shard_proj")
            sh_src = joinpath(sh_proj, "src")
            sh_test = joinpath(sh_proj, "test")
            sh_depot = joinpath(td, "depot")
            mkpath(sh_src)
            mkpath(sh_test)
            mkpath(sh_depot)

            write(
                joinpath(sh_proj, "Project.toml"),
                "name = \"ShardGuardProj\"\nuuid = \"22222222-3333-4444-5555-666666666666\"\nversion = \"0.1.0\"\n\n[deps]\nTest = \"8dfed614-e22c-5e08-85e1-65c5234f0b40\"\n",
            )
            write(joinpath(sh_src, "ShardGuardProj.jl"), "module ShardGuardProj\nend\n")
            for f in meta.all_files
                write(joinpath(sh_test, f), "@test true\n")
            end
            write(
                joinpath(sh_test, "runtests.jl"),
                """
                using Test
                $helpers_block
                @testset "ShardGuardOuter" begin
                    _worker_mode = get(ENV, "STRATA_TEST_WORKER_MODE", "") == "1"
                    _outer_ts = Test.get_testset()
                    _included_files = String[]
                    _w_files = String[]
                    try
                        if _worker_mode
                            _w_files = String[String(strip(s)) for s in split(get(ENV, "STRATA_TEST_WORKER_FILES", ""), ',') if !isempty(strip(s))]
                            for _wf in _w_files
                                include(_wf)
                                push!(_included_files, _wf)
                            end
                            @testset "Runtime worker include count guard" begin
                                @test !isempty(_w_files)
                                @test length(_included_files) >= 1
                                @test length(_included_files) == length(_w_files)
                                @test _included_files == _w_files
                            end
                        end
                    finally
                        if _worker_mode
                            _tc = Test.get_test_counts(_outer_ts)
                            println("STRATA_WORKER_SUMMARY pass=\$(_tc.passes + _tc.cumulative_passes) fail=\$(_tc.fails + _tc.cumulative_fails) error=\$(_tc.errors + _tc.cumulative_errors) broken=\$(_tc.broken + _tc.cumulative_broken) files=\$(length(_included_files))")
                            flush(stdout)
                        end
                    end
                end
                """,
            )

            sep = Sys.iswindows() ? ";" : ":"
            isolated_depot = sh_depot * sep * join(DEPOT_PATH, sep)
            serial_set = getfield(runner, :SERIAL_LANE_FILES)
            e2e_specs = String[]
            for n_sh in (4, 6, 12)
                s_map_e = Base.invokelatest(meta.assign_shards, meta.all_files, n_sh)
                for sh_k in 1:n_sh
                    b = String[f for f in meta.all_files if s_map_e[f] == sh_k]
                    if !isempty(b) && !any(f -> f in serial_set, b)
                        push!(e2e_specs, "$(sh_k)/$(n_sh)")
                        break
                    end
                end
            end
            @test !isempty(e2e_specs)
            for sh_spec in e2e_specs[1:min(2, length(e2e_specs))]
                rc_sh = withenv("JULIA_DEPOT_PATH" => isolated_depot) do
                    Base.invokelatest(
                        run_jobs_fn;
                        root = sh_proj,
                        n_jobs = 2,
                        shard_spec = sh_spec,
                        fixture_mode = false,
                        quiet = true,
                    )
                end
                @test rc_sh == 0
            end
        end
    end

    @testset "run.sh STRATA_TEST_JOBS dispatch & validation" begin
        run_sh = joinpath(_O9_ROOT, "run.sh")
        if Sys.isunix() && Sys.which("bash") !== nothing
            mktempdir() do td
                bin_dir = joinpath(td, "bin")
                mkpath(bin_dir)
                julia_stub = joinpath(bin_dir, "julia")
                write(julia_stub, "#!/usr/bin/env bash\necho \"STUB_JULIA:\$*\"\n")
                chmod(julia_stub, 0o755)
                stub_path = bin_dir * ":" * get(ENV, "PATH", "")

                for (label, val) in (("unset", nothing), ("empty", ""), ("one", "1"))
                    env_d = copy(ENV)
                    env_d["PATH"] = stub_path
                    if val === nothing
                        delete!(env_d, "STRATA_TEST_JOBS")
                    else
                        env_d["STRATA_TEST_JOBS"] = val
                    end
                    r = _o9_run_bounded(Cmd(`bash $run_sh test`; env = env_d, dir = _O9_ROOT), 15.0)
                    @test r.rc == 0
                    @test occursin("STUB_JULIA:--startup-file=no --project=. test/runtests.jl", r.out)
                end

                for val in ("2", "10")
                    env_d = copy(ENV)
                    env_d["PATH"] = stub_path
                    env_d["STRATA_TEST_JOBS"] = val
                    r = _o9_run_bounded(Cmd(`bash $run_sh test`; env = env_d, dir = _O9_ROOT), 15.0)
                    @test r.rc == 0
                    @test occursin("STUB_JULIA:--startup-file=no --project=. test/jobs_runner.jl", r.out)
                end

                for bad in ("0", "-1", "abc", " 1 ", " 2 ", "   ")
                    env_d = copy(ENV)
                    env_d["PATH"] = stub_path
                    env_d["STRATA_TEST_JOBS"] = bad
                    r = _o9_run_bounded(Cmd(`bash $run_sh test`; env = env_d, dir = _O9_ROOT), 15.0)
                    @test r.rc == 2
                    @test occursin("Invalid STRATA_TEST_JOBS", r.out)
                    @test !occursin("STUB_JULIA", r.out)
                end
            end
        else
            @test_skip false
        end
    end
end
