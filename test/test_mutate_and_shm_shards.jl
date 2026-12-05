using Test

function _o6_extract_includes(path::AbstractString)::Vector{String}
    src = read(path, String)
    ex = Meta.parseall(src; filename = String(path))
    found = String[]
    function walk(node)
        node isa Expr || return nothing
        if node.head === :call && length(node.args) == 2 && node.args[1] === :include && node.args[2] isa String
            push!(found, node.args[2])
        end
        for a in node.args
            walk(a)
        end
        return nothing
    end
    walk(ex)
    return found
end

function _o6_count_top_testsets(path::AbstractString)::Int
    src = read(path, String)
    ex = Meta.parseall(src; filename = String(path))
    n = 0
    if ex isa Expr && ex.head === :toplevel
        for stmt in ex.args
            if stmt isa Expr && stmt.head === :macrocall && !isempty(stmt.args) && stmt.args[1] == Symbol("@testset")
                n += 1
            end
        end
    end
    return n
end

@testset "ShmWorkbench test shard umbrella integrity" begin
    test_dir = @__DIR__
    umbrella_path = get(ENV, "STRATA_SHM_UMBRELLA_SRC", joinpath(test_dir, "test_shm_example.jl"))
    expected_shards = [
        "test_shm_example_unit.jl" => 13,
        "test_shm_example_solvers.jl" => 2,
        "test_shm_example_supervision.jl" => 2,
    ]

    incs = _o6_extract_includes(umbrella_path)
    expected_names = first.(expected_shards)
    for (fname, expected_n) in expected_shards
        @test count(==(fname), incs) == 1
        shard_path = joinpath(test_dir, fname)
        @test isfile(shard_path)
        @test _o6_count_top_testsets(shard_path) == expected_n
    end
    @test filter(f -> startswith(f, "test_shm_example_"), incs) == expected_names

    # Total @testset count implied by the umbrella's includes must equal 17.
    counts_by_file = Dict(fname => _o6_count_top_testsets(joinpath(test_dir, fname))
                          for (fname, _) in expected_shards if isfile(joinpath(test_dir, fname)))
    included_total = sum(get(counts_by_file, f, 0) for f in incs if startswith(f, "test_shm_example_"); init = 0)
    @test included_total == 17

    # test/runtests.jl must include the umbrella exactly once and never double-include shards.
    runtests_incs = _o6_extract_includes(joinpath(test_dir, "runtests.jl"))
    @test count(==("test_shm_example.jl"), runtests_incs) == 1
    for (fname, _) in expected_shards
        @test count(==(fname), runtests_incs) == 0
    end
end

module _StrataMutateToolTest
    const _MUTATE_SRC = get(
        ENV,
        "STRATA_MUTATE_TOOL_SRC",
        normpath(joinpath(@__DIR__, "..", "tools", "mutate", "mutate.jl")),
    )
    include(_MUTATE_SRC)
end

@testset "tools/mutate/mutate.jl classifier, score, and --test parsing" begin
    M = _StrataMutateToolTest

    @testset "classify_mutant_output pure log classification" begin
        pass_log = """
        Test Summary: | Pass  Total  Time
        Unit Suite    |   12     12  0.1s
        """
        @test M.classify_mutant_output(0, false, pass_log) === :SURVIVED

        fail_log = """
        Unit Suite: Test Failed at test/foo.jl:42
          Expression: x == 1
           Evaluated: 2 == 1
        Test Summary: | Pass  Fail  Total  Time
        Unit Suite    |   11     1     12  0.1s
        """
        @test M.classify_mutant_output(1, false, fail_log) === :KILLED

        ansi_fail_log = "\e[31mUnit Suite: Test Failed at test/foo.jl:42\e[0m\n\e[1mTest Summary:\e[0m | Pass Fail Total\n"
        @test M.classify_mutant_output(1, false, ansi_fail_log) === :KILLED

        # ANSI escapes inside the "Test Failed" phrase must still strip cleanly.
        ansi_inner_fail_log = "Unit Suite: \e[91m\e[1mTest Failed\e[22m\e[39m at test/foo.jl:42\n\e[1mTest Summary:\e[0m | Pass Fail Total\n"
        @test M.classify_mutant_output(1, false, ansi_inner_fail_log) === :KILLED

        # rc == 0 must NOT be treated as :SURVIVED if Test Failed or Error During Test appeared.
        @test M.classify_mutant_output(0, false, fail_log) === :ERROR

        err_only_log = """
        Unit Suite: Error During Test at test/foo.jl:42
          Test threw exception
          InexactError: Int64(1.0e20)
        Test Summary: | Pass  Error  Total  Time
        Unit Suite    |   11      1     12  0.1s
        """
        @test M.classify_mutant_output(1, false, err_only_log) === :ERROR
        @test M.classify_mutant_output(1, false, err_only_log) !== :KILLED
        @test M.classify_mutant_output(0, false, err_only_log) === :ERROR

        load_err_log = "ERROR: LoadError: UndefVarError: `bogus` not defined\n"
        @test M.classify_mutant_output(1, false, load_err_log) === :ERROR

        # Crash before reaching Test Summary is not a clean assert kill.
        no_summary_fail = "Unit Suite: Test Failed at test/foo.jl:42\nSegmentation fault\n"
        @test M.classify_mutant_output(139, false, no_summary_fail) === :ERROR

        # Timeout is NEVER a kill, even if output had partial lines before SIGKILL.
        @test M.classify_mutant_output(-1, true, "") === :TIMEOUT
        @test M.classify_mutant_output(1, true, fail_log) === :TIMEOUT
        @test M.classify_mutant_output(0, true, pass_log) === :TIMEOUT

        # Both a deterministic Test Failed assert and an unrelated Error During Test
        # with a Test Summary counts as KILLED because a Test Failed assert fired.
        mixed_log = """
        Unit Suite: Error During Test at test/foo.jl:10
        Unit Suite: Test Failed at test/foo.jl:42
        Test Summary: | Pass  Fail  Error  Total  Time
        Unit Suite    |   10     1      1     12  0.1s
        """
        @test M.classify_mutant_output(1, false, mixed_log) === :KILLED
    end

    @testset "compute_mutation_score counts ONLY :KILLED" begin
        @test M.compute_mutation_score([:KILLED, :ERROR, :TIMEOUT, :SURVIVED]) == 25.0
        @test M.compute_mutation_score([:ERROR, :ERROR]) == 0.0
        @test M.compute_mutation_score([:TIMEOUT, :TIMEOUT]) == 0.0
        @test M.compute_mutation_score([:KILLED, :KILLED]) == 100.0
        @test M.compute_mutation_score(Symbol[]) == 100.0
    end

    @testset "parse_mutate_args and --test resolution" begin
        cfg_default = M.parse_mutate_args(["src/drawlist.jl"]; default_jobs = 2)
        @test cfg_default.target_arg == "src/drawlist.jl"
        @test cfg_default.test_file == joinpath("test", "runtests.jl")
        @test cfg_default.log_dir == ""
        @test cfg_default.jobs == 2
        @test cfg_default.show_help == false
        cfg_help = try
            M.parse_mutate_args(["--help"])
        catch
            nothing
        end
        @test cfg_help !== nothing && cfg_help.show_help == true
        cfg_h = try
            M.parse_mutate_args(["-h"])
        catch
            nothing
        end
        @test cfg_h !== nothing && cfg_h.show_help == true

        cfg_custom = M.parse_mutate_args([
            "src/shm_bridge.jl",
            "--func=shm_",
            "--test=test/test_shm_example_unit.jl",
            "--log-dir=build/mut_logs",
            "--max-mutants=5",
            "--jobs=3",
            "--timeout=15.5",
            "--min-score=80",
            "--list",
        ])
        @test cfg_custom.target_arg == "src/shm_bridge.jl"
        @test cfg_custom.func_filter == "shm_"
        @test cfg_custom.test_file == "test/test_shm_example_unit.jl"
        @test cfg_custom.log_dir == "build/mut_logs"
        @test cfg_custom.max_mutants == 5
        @test cfg_custom.jobs == 3
        @test cfg_custom.timeout_sec == 15.5
        @test cfg_custom.min_score == 80.0
        @test cfg_custom.list_only == true

        @test_throws ErrorException M.parse_mutate_args(["src/drawlist.jl", "--test="])
        @test_throws ErrorException M.parse_mutate_args(["src/drawlist.jl", "--log-dir="])
        @test_throws ErrorException M.parse_mutate_args(["src/drawlist.jl", "--unknown-flag"])

        repo_root = normpath(joinpath(@__DIR__, ".."))
        @test M.resolve_test_relpath("test/test_shm_example_unit.jl", repo_root) ==
              joinpath("test", "test_shm_example_unit.jl")
        @test M.resolve_test_relpath(joinpath("test", "runtests.jl"), repo_root) ==
              joinpath("test", "runtests.jl")
        @test_throws ErrorException M.resolve_test_relpath("test/nonexistent_o6_test.jl", repo_root)
        @test_throws ErrorException M.resolve_test_relpath("../outside.jl", repo_root)

        # Real existing file outside repo root must be rejected by the root guard, not by !isfile.
        mktempdir() do outside_dir
            outside_file = joinpath(outside_dir, "outside_test.jl")
            write(outside_file, "using Test\n")
            @test isfile(outside_file)
            for bad_arg in (outside_file, relpath(outside_file, repo_root))
                err = try
                    M.resolve_test_relpath(bad_arg, repo_root)
                    nothing
                catch e
                    e
                end
                @test err isa ErrorException
                @test err isa ErrorException && occursin("must reside inside repository root", err.msg)
            end
        end
    end

    @testset "create_isolated_workspace copies required repo entries" begin
        mktempdir() do td
            M.create_isolated_workspace(td)
            @test isfile(joinpath(td, "Project.toml"))
            for d in ("src", "test", "examples", "scripts")
                dp = joinpath(td, d)
                @test isdir(dp)
                @test isdir(dp) && !isempty(readdir(dp))
            end
            @test isfile(joinpath(td, "run.sh"))
            @test isfile(joinpath(td, "run.ps1"))
            for sub in ("src", "specs")
                dp = joinpath(td, "docs", sub)
                @test isdir(dp)
                @test isdir(dp) && !isempty(readdir(dp))
            end
        end
    end

    @testset "mutate.jl subprocess script-mode, --help, --test, and --log-dir" begin
        repo_root = normpath(joinpath(@__DIR__, ".."))
        julia_exe = first(Base.julia_cmd().exec)
        function _run_mutate_cli(cli_args::Vector{String})
            out_io = IOBuffer()
            err_io = IOBuffer()
            cmd = Cmd(`$julia_exe --startup-file=no --project=$repo_root $(M._MUTATE_SRC) $cli_args`; dir = repo_root)
            proc = withenv("JULIA_LOAD_PATH" => nothing) do
                run(pipeline(ignorestatus(cmd); stdout = out_io, stderr = err_io))
            end
            return proc.exitcode, String(take!(out_io)), String(take!(err_io))
        end

        rc_empty, _, err_empty = _run_mutate_cli(String[])
        @test rc_empty == 2
        @test occursin("target source file required", err_empty)

        rc_help, out_help, _ = _run_mutate_cli(["--help"])
        @test rc_help == 0
        @test occursin("Usage:", out_help)
        @test occursin("--test=", out_help)

        mktempdir() do log_parent
            fresh_log_dir = joinpath(log_parent, "mut_logs")
            rc_list, out_list, err_list = _run_mutate_cli([
                "src/shm_bridge.jl",
                "--func=shm_",
                "--test=test/test_shm_example_unit.jl",
                "--log-dir=$fresh_log_dir",
                "--list",
            ])
            @test rc_list == 0
            @test isempty(strip(err_list))
            @test occursin("=== Strata Scoped Mutator ===", out_list)
            @test occursin("test   : " * joinpath("test", "test_shm_example_unit.jl"), out_list)
            @test isdir(fresh_log_dir)
        end

        rc_badtest, _, _ = _run_mutate_cli(["src/shm_bridge.jl", "--test=test/nonexistent_o6_test.jl", "--list"])
        @test rc_badtest != 0
    end

    @testset "run_unit_suite_in honors test_rel and classifies live subprocess output" begin
        mktempdir() do td
            write(joinpath(td, "Project.toml"), """
            [deps]
            Test = "8dfed614-e22c-5e08-85e1-65c5234f0b40"
            """)
            mkpath(joinpath(td, "test"))
            # Default runtests.jl intentionally passes; custom test files exercise each outcome.
            write(joinpath(td, "test", "runtests.jl"), "using Test\n@testset \"default\" begin @test true end\n")
            write(joinpath(td, "test", "custom_fail.jl"), "using Test\n@testset \"fail\" begin @test 1 == 2 end\n")
            write(joinpath(td, "test", "custom_err.jl"), "using Test\n@testset \"err\" begin @test error(\"boom\") end\n")
            write(joinpath(td, "test", "custom_sigkill.jl"), """
            println("Test Summary: | Pass  Total  Time")
            println("Unit Suite    |    1      1  0.0s")
            flush(stdout)
            if Sys.isunix()
                ccall(:kill, Cint, (Cint, Cint), getpid(), Cint(9))
            else
                exit(137)
            end
            """)
            write(joinpath(td, "test", "custom_hang.jl"), "sleep(30)\n")

            st_pass, out_pass = withenv("JULIA_LOAD_PATH" => nothing) do
                M.run_unit_suite_in(td, 600.0; test_rel = joinpath("test", "runtests.jl"))
            end
            @test st_pass === :SURVIVED
            @test occursin("Test Summary:", out_pass)
            @test !isfile(joinpath(td, ".strata_mut_run.log"))

            # If run_unit_suite_in ignored test_rel and ran test/runtests.jl, this would return :SURVIVED.
            # Also verify log_path writes and retains the per-mutant log.
            log_dir = joinpath(td, "saved_logs")
            mkpath(log_dir)
            saved_log = joinpath(log_dir, "fail.log")
            st_fail, out_fail = withenv("JULIA_LOAD_PATH" => nothing) do
                M.run_unit_suite_in(td, 600.0; test_rel = joinpath("test", "custom_fail.jl"), log_path = saved_log)
            end
            @test st_fail === :KILLED
            @test occursin("Test Failed at", M.strip_ansi(out_fail))
            @test isfile(saved_log)
            saved_text = isfile(saved_log) ? read(saved_log, String) : ""
            @test saved_text == out_fail
            @test !isfile(joinpath(td, ".strata_mut_run.log"))

            st_err, out_err = withenv("JULIA_LOAD_PATH" => nothing) do
                M.run_unit_suite_in(td, 600.0; test_rel = joinpath("test", "custom_err.jl"))
            end
            @test st_err === :ERROR
            @test occursin("Error During Test at", M.strip_ansi(out_err))

            st_sig, _ = withenv("JULIA_LOAD_PATH" => nothing) do
                M.run_unit_suite_in(td, 600.0; test_rel = joinpath("test", "custom_sigkill.jl"))
            end
            @test st_sig === :ERROR

            st_to, _ = withenv("JULIA_LOAD_PATH" => nothing) do
                M.run_unit_suite_in(td, 0.4; test_rel = joinpath("test", "custom_hang.jl"))
            end
            @test st_to === :TIMEOUT
        end
    end
end
