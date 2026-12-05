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

function _o9_rewrite_runtests_body(ex)
    ex isa Expr || return ex
    if ex.head === :macrocall && length(ex.args) >= 4 && ex.args[1] == Symbol("@testset")
        ts_name = ex.args[3]
        ts_body = ex.args[4]
        if ts_name isa String && (
            ts_name == "Runtime shard include count guard" ||
            ts_name == "Runtime worker include count guard"
        )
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
    Test.push_testset(outer_ts)
    try
        redirect_stdout(devnull) do
            redirect_stderr(devnull) do
                Base.eval(sb, rewritten)
            end
        end
    finally
        Test.pop_testset()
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
    mktempdir() do td
        out_path = joinpath(td, "out.txt")
        proc = run(pipeline(ignorestatus(cmd); stdout = out_path, stderr = out_path); wait = false)
        pgid = (group_kill && Sys.isunix()) ? (try Int(getpid(proc)) catch; 0 end) : 0
        timed_out = timedwait(() -> !process_running(proc), Float64(timeout_s); pollint = 0.05) === :timed_out
        if timed_out
            if Sys.isunix() && pgid > 1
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
        txt = isfile(out_path) ? read(out_path, String) : ""
        return (
            proc = proc,
            pgid = pgid,
            timed_out = timed_out,
            exited = exited,
            rc = exited ? _o9_exit_code(proc) : -1,
            out = txt,
        )
    end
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
    Test.push_testset(ts)
    try
        redirect_stdout(devnull) do
            redirect_stderr(devnull) do
                result = f()
            end
        end
    finally
        Test.pop_testset()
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
        @test length(all_files) == 54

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
                    @test all(f -> !(f in serial_set), lanes[k])
                end
            end
            expected_serial = String[f for f in all_files if f in serial_set]
            @test lanes[1] == expected_serial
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
            if length(sh_lanes) == 2
                @test all(f -> !(f in serial_set), sh_lanes[2])
            end
        end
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

        # Non-fixture worker env, empty lane 1 execution (kills R12, R13, R18), per-worker cache/home redirects (item 9)
        mktempdir() do td
            fake_proj = joinpath(td, "fake_proj")
            log_dir = joinpath(td, "env_logs")
            mkpath(joinpath(fake_proj, "src"))
            mkpath(joinpath(fake_proj, "test"))
            mkpath(log_dir)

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

            # Use non-serial files so lanes[1] is empty while lanes[2] holds both files
            rc_env = withenv("O9_ENV_LOG_DIR" => log_dir) do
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

            lane1_recs = filter(d -> get(d, "STRATA_TEST_WORKER_FILES", "") == "", recs)
            lane2_recs = filter(d -> get(d, "STRATA_TEST_WORKER_FILES", "") == "f1.jl,f2.jl", recs)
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
            sep = Sys.iswindows() ? ";" : ":"
            rc_stdlib = withenv(
                "O9_ENV_LOG_DIR" => log_dir_stdlib,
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
            )
            empty_buf = IOBuffer()
            empty_proc = run(pipeline(ignorestatus(empty_pre); stdout = empty_buf, stderr = empty_buf); wait = false)
            wait(empty_proc)
            @test success(empty_proc)

            # Precompile failure must surface output to stderr rather than swallowing to devnull
            write(joinpath(fake_proj, "src", "MiniEnvProj.jl"), "module MiniEnvProj\nfunction broken(\nend\n")
            julia_exe = first(Base.julia_cmd().exec)
            pre_err = IOBuffer()
            pre_script = """
            include($(repr(_O9_RUNNER_JL)))
            rc = run_test_jobs(; root = $(repr(fake_proj)), n_jobs = 2, files_override = String["f1.jl"], fixture_mode = false, quiet = true)
            exit(rc)
            """
            pre_proc = run(
                pipeline(
                    ignorestatus(Cmd(`$julia_exe --startup-file=no --project=$_O9_ROOT -e $pre_script`; dir = _O9_ROOT));
                    stdout = devnull,
                    stderr = pre_err,
                );
                wait = false,
            )
            wait(pre_proc)
            pre_err_txt = String(take!(pre_err))
            @test pre_proc.exitcode != 0
            @test !isempty(strip(pre_err_txt))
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
    end
end
