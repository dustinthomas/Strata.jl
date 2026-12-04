using Test

const _O9_ROOT = normpath(joinpath(@__DIR__, ".."))
const _O9_RUNNER_JL = joinpath(_O9_ROOT, "test", "jobs_runner.jl")
const _O9_CRAP_NEEDS_JL = joinpath(_O9_ROOT, "scripts", "crap_needs_run.jl")
const _O9_RUNTESTS_JL = joinpath(_O9_ROOT, "test", "runtests.jl")
const _O9_CRAP_JL = joinpath(_O9_ROOT, "scripts", "crap_score.jl")

function _o9_load_module(path::String, mod_sym::Symbol)
    sb = Module(mod_sym)
    Base.eval(sb, :(using Test))
    Base.include(sb, path)
    return sb
end

function _o9_git_run(repo::AbstractString, args::AbstractVector{<:AbstractString})
    cmd = Cmd(vcat(["git", "--no-optional-locks", "-C", String(repo)], String[String(a) for a in args]))
    out = IOBuffer()
    proc = run(pipeline(ignorestatus(cmd); stdout = out, stderr = out); wait = false)
    wait(proc)
    return (proc.exitcode, String(take!(out)))
end

function _o9_init_git_repo(dir::AbstractString)
    mkpath(joinpath(dir, "src"))
    mkpath(joinpath(dir, "test"))
    mkpath(joinpath(dir, "scripts"))
    write(joinpath(dir, "Project.toml"), "name = \"Mini\"\nversion = \"0.1.0\"\n")
    write(joinpath(dir, "Manifest.toml"), "# mini\n")
    write(joinpath(dir, "test", "Project.toml"), "[deps]\nTest = \"8dfed614-e22c-5e08-85e1-65c5234f0b40\"\n")
    write(joinpath(dir, "src", "Strata.jl"), "module Strata\nend\n")
    write(joinpath(dir, "src", "types.jl"), "struct Foo\n    x::Int\nend\n")
    write(joinpath(dir, "src", "app_shell.jl"), "shell_ok() = 1\n")
    write(joinpath(dir, "test", "runtests.jl"), "using Test\ninclude(\"test_a.jl\")\n")
    write(joinpath(dir, "test", "test_a.jl"), "@test 1 == 1\n@test 2 == 2\n")
    cp(_O9_CRAP_JL, joinpath(dir, "scripts", "crap_score.jl"); force = true)
    cp(_O9_CRAP_NEEDS_JL, joinpath(dir, "scripts", "crap_needs_run.jl"); force = true)

    id_args = ["-c", "user.name=Test", "-c", "user.email=test@valid.org"]
    @assert _o9_git_run(dir, ["init"])[1] == 0
    @assert _o9_git_run(dir, ["add", "."])[1] == 0
    @assert _o9_git_run(dir, vcat(id_args, ["commit", "-m", "init"]))[1] == 0
    _, base_sha = _o9_git_run(dir, ["rev-parse", "HEAD"])
    return strip(base_sha)
end

@testset "O9 Local Multi-Worker Runner & CRAP Skip Gate" begin
    runner = _o9_load_module(_O9_RUNNER_JL, :_O9RunnerMod)
    skipper = _o9_load_module(_O9_CRAP_NEEDS_JL, :_O9CrapNeedsMod)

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
        end

        # Direct unit killers for _aggregate_worker_results (isolate r.rc != 0 from summary.fail > 0)
        agg_fn = getfield(runner, :_aggregate_worker_results)
        t_files = String["a.jl", "b.jl", "c.jl"]
        t_lanes = Vector{String}[String["a.jl"], String["b.jl", "c.jl"]]

        agg_ok = Base.invokelatest(
            agg_fn,
            [
                (lane = 1, rc = 0, out = "", summary = (pass = 2, fail = 0, error = 0, broken = 0, files = 1), expected_files = 1),
                (lane = 2, rc = 0, out = "", summary = (pass = 4, fail = 0, error = 0, broken = 0, files = 2), expected_files = 2),
            ],
            t_files,
            t_lanes;
            quiet = true,
        )
        @test agg_ok.rc == 0
        @test agg_ok.pass == 9 # 6 worker + 3 guard asserts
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

        # Kills O9-M4b independently: summary.fail > 0 even when rc == 0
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

        # Summary error > 0, missing summary, and file count mismatch with rc == 0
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
    end

    @testset "crap_needs_run.jl Core-change skip & fail-safe gate" begin
        read_core_fn = getfield(skipper, :read_core_files)
        decide_fn = getfield(skipper, :decide_crap_run)

        core_set = Base.invokelatest(read_core_fn, _O9_CRAP_JL)
        @test "types.jl" in core_set
        @test !("app_shell.jl" in core_set)

        mktempdir() do td
            repo = joinpath(td, "repo")
            base_sha = _o9_init_git_repo(repo)
            id_args = ["-c", "user.name=Test", "-c", "user.email=test@valid.org"]

            # 1. Non-Core src + test additions only -> skip (exit 0 / must_run == false)
            write(joinpath(repo, "src", "app_shell.jl"), "shell_ok() = 1\nshell_extra() = 2\n")
            write(joinpath(repo, "test", "test_a.jl"), "@test 1 == 1\n@test 2 == 2\n@test 3 == 3\n")
            @assert _o9_git_run(repo, ["add", "."])[1] == 0
            @assert _o9_git_run(repo, vcat(id_args, ["commit", "-m", "non-core + add test"]))[1] == 0
            must_run1, reason1 = Base.invokelatest(decide_fn, repo, base_sha, "HEAD")
            @test !must_run1 || (@info "skip reason1" reason1; false)

            # Verify CLI exits 0 on skip
            julia_exe = first(Base.julia_cmd().exec)
            proc_skip = run(pipeline(ignorestatus(`$julia_exe --startup-file=no $_O9_CRAP_NEEDS_JL --root=$repo --base=$base_sha --head=HEAD`); stdout = devnull, stderr = devnull))
            @test proc_skip.exitcode == 0

            # 2. Deleting a line in test/ -> MUST run (exit 1)
            @assert _o9_git_run(repo, ["checkout", "-b", "del-test", base_sha])[1] == 0
            write(joinpath(repo, "test", "test_a.jl"), "@test 1 == 1\n")
            @assert _o9_git_run(repo, ["add", "."])[1] == 0
            @assert _o9_git_run(repo, vcat(id_args, ["commit", "-m", "delete test line"]))[1] == 0
            must_run_del, _ = Base.invokelatest(decide_fn, repo, base_sha, "HEAD")
            @test must_run_del

            # 3. Touching a CORE_FILES file (src/types.jl) -> MUST run (exit 1)
            @assert _o9_git_run(repo, ["checkout", "-b", "core-edit", base_sha])[1] == 0
            write(joinpath(repo, "src", "types.jl"), "struct Foo\n    x::Int\n    y::Int\nend\n")
            @assert _o9_git_run(repo, ["add", "."])[1] == 0
            @assert _o9_git_run(repo, vcat(id_args, ["commit", "-m", "core edit"]))[1] == 0
            must_run_core, _ = Base.invokelatest(decide_fn, repo, base_sha, "HEAD")
            @test must_run_core

            # Verify CLI exits 1 on run
            proc_run = run(pipeline(ignorestatus(`$julia_exe --startup-file=no $_O9_CRAP_NEEDS_JL --root=$repo --base=$base_sha --head=HEAD`); stdout = devnull, stderr = devnull))
            @test proc_run.exitcode != 0

            # 4. Touching infra files (crap_score.jl, Project.toml, Manifest.toml, test/runtests.jl, src/Strata.jl) -> MUST run
            for (idx, (rel_p, extra)) in enumerate([
                ("scripts/crap_score.jl", "\n# comment\n"),
                ("Project.toml", "# touch\n"),
                ("Manifest.toml", "# touch\n"),
                ("test/runtests.jl", "# touch\n"),
                ("src/Strata.jl", "# touch\n"),
            ])
                @assert _o9_git_run(repo, ["checkout", "-b", "infra-$idx", base_sha])[1] == 0
                write(joinpath(repo, rel_p), read(joinpath(repo, rel_p), String) * extra)
                @assert _o9_git_run(repo, ["add", "."])[1] == 0
                @assert _o9_git_run(repo, vcat(id_args, ["commit", "-m", "infra $idx"]))[1] == 0
                mr, _ = Base.invokelatest(decide_fn, repo, base_sha, "HEAD")
                @test mr
            end

            # 5. Reads CORE_FILES dynamically from scripts/crap_score.jl (not hard-coded)
            @assert _o9_git_run(repo, ["checkout", "-b", "custom-core", base_sha])[1] == 0
            crap_txt = read(joinpath(repo, "scripts", "crap_score.jl"), String)
            write(joinpath(repo, "scripts", "crap_score.jl"), replace(crap_txt, "\"types.jl\"" => "\"types.jl\", \"custom_core.jl\""; count = 1))
            @assert _o9_git_run(repo, ["add", "."])[1] == 0
            @assert _o9_git_run(repo, vcat(id_args, ["commit", "-m", "add custom_core to CORE_FILES"]))[1] == 0
            _, custom_base = _o9_git_run(repo, ["rev-parse", "HEAD"])
            write(joinpath(repo, "src", "custom_core.jl"), "f() = 1\n")
            @assert _o9_git_run(repo, ["add", "."])[1] == 0
            @assert _o9_git_run(repo, vcat(id_args, ["commit", "-m", "touch custom_core"]))[1] == 0
            mr_custom, _ = Base.invokelatest(decide_fn, repo, strip(custom_base), "HEAD")
            @test mr_custom

            # 6. Fail-safe: unknown refs or non-git directory -> MUST run (true)
            mr_bad_base, _ = Base.invokelatest(decide_fn, repo, "nonexistent_ref_xyz", "HEAD")
            @test mr_bad_base
            mr_bad_head, _ = Base.invokelatest(decide_fn, repo, base_sha, "nonexistent_ref_xyz")
            @test mr_bad_head
            mr_nongit, _ = Base.invokelatest(decide_fn, td, base_sha, "HEAD")
            @test mr_nongit
        end
    end
end
