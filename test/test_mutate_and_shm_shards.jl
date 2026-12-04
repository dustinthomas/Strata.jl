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

        err_only_log = """
        Unit Suite: Error During Test at test/foo.jl:42
          Test threw exception
          InexactError: Int64(1.0e20)
        Test Summary: | Pass  Error  Total  Time
        Unit Suite    |   11      1     12  0.1s
        """
        @test M.classify_mutant_output(1, false, err_only_log) === :ERROR
        @test M.classify_mutant_output(1, false, err_only_log) !== :KILLED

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
            write(joinpath(td, "test", "custom_hang.jl"), "sleep(30)\n")

            st_pass, out_pass = withenv("JULIA_LOAD_PATH" => nothing) do
                M.run_unit_suite_in(td, 30.0; test_rel = joinpath("test", "runtests.jl"))
            end
            @test st_pass === :SURVIVED
            @test occursin("Test Summary:", out_pass)

            # If run_unit_suite_in ignored test_rel and ran test/runtests.jl, this would return :SURVIVED.
            st_fail, out_fail = withenv("JULIA_LOAD_PATH" => nothing) do
                M.run_unit_suite_in(td, 30.0; test_rel = joinpath("test", "custom_fail.jl"))
            end
            @test st_fail === :KILLED
            @test occursin("Test Failed at", M.strip_ansi(out_fail))

            st_err, out_err = withenv("JULIA_LOAD_PATH" => nothing) do
                M.run_unit_suite_in(td, 30.0; test_rel = joinpath("test", "custom_err.jl"))
            end
            @test st_err === :ERROR
            @test occursin("Error During Test at", M.strip_ansi(out_err))

            st_to, _ = withenv("JULIA_LOAD_PATH" => nothing) do
                M.run_unit_suite_in(td, 0.4; test_rel = joinpath("test", "custom_hang.jl"))
            end
            @test st_to === :TIMEOUT
        end
    end
end
