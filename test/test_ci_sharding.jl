using Test

const _O7_ROOT = normpath(joinpath(@__DIR__, ".."))
const _O7_WORKFLOWS_DIR = joinpath(_O7_ROOT, ".github", "workflows")
const _O7_CI_YML = joinpath(_O7_WORKFLOWS_DIR, "ci.yml")
const _O7_RUNTESTS_JL = joinpath(_O7_ROOT, "test", "runtests.jl")
const _O7_CRAP_JL = joinpath(_O7_ROOT, "scripts", "crap_score.jl")

const _O7_EXPECTED_EXAMPLES = String[
    "test/test_rga_example.jl",
    "test/test_vacuum_example.jl",
    "test/test_vtools_example.jl",
    "test/test_plife_example.jl",
    "test/test_hmi_example.jl",
    "test/test_studio_example.jl",
    "test/test_shm_example.jl",
]

const _O7_EXPECTED_TRIM_TARGETS = Set{String}([
    "trim",
    "gallery-trim",
    "showcase-trim",
    "meridian-trim",
    "fab-trim",
    "rga-trim",
    "vacuum-trim",
    "vtools-trim",
    "plife-trim",
    "hmi-trim",
    "studio-trim",
    "shm-lab-trim",
    "starship-trim",
])

const _O7_EXPECTED_RUNTEST_FILES = String[
    "test_layout_engine.jl",
    "test_input_focus.jl",
    "scroll_split_tests.jl",
    "overlay_widgets_tests.jl",
    "test_snapshot.jl",
    "test_plots.jl",
    "test_plots_v3.jl",
    "test_modal_textarea.jl",
    "test_app_shell.jl",
    "test_themes_mono.jl",
    "test_typography.jl",
    "test_canvas.jl",
    "test_controls.jl",
    "test_chrome_settings.jl",
    "test_ui_polish.jl",
    "test_m11_cursors_disabled.jl",
    "test_m11_anim_shadow.jl",
    "test_m11_theme_custom.jl",
    "test_m11_widgets.jl",
    "test_m11_plot_v4_knob.jl",
    "test_m11_ergonomics.jl",
    "test_m12_text_editing.jl",
    "test_m12_click_backspace.jl",
    "test_png_decode.jl",
    "test_png_limits.jl",
    "test_png_checksum.jl",
    "test_m12_assets_markdown.jl",
    "test_m12_table_v2.jl",
    "test_m12_shm_v2.jl",
    "test_m13_unicode_atlas.jl",
    "test_m13_hidpi.jl",
    "test_m12_dnd_window.jl",
    "test_m12_qt_widgets.jl",
    "test_desktop_ui.jl",
    "test_code_editor.jl",
    "test_platform_dialogs.jl",
    "test_docking.jl",
    "test_multi_window.jl",
    "test_shm_bridge.jl",
    "test_shm_example.jl",
    "test_mutate_and_shm_shards.jl",
    "test_dev_mode.jl",
    "test_dev_protocol.jl",
    "test_designer.jl",
    "test_sgui_codegen.jl",
    "test_dev_live_e2e.jl",
    "test_io_poll.jl",
    "test_table.jl",
    "test_menus_plotv2.jl",
    "test_textures.jl",
    "test_heatmap.jl",
    "test_png_cache.jl",
    "test_temp_cleanup.jl",
    "test_run_ps1_julia_bin_path.jl",
    "test_windows_apps.jl",
    "test_o10_windows_gauntlet.jl",
    "test_o4_cache_scripts.jl",
    "test_showcase_example.jl",
    "test_regular_file.jl",
    "test_sprites_audio.jl",
    "test_live_edit.jl",
    "test_glass.jl",
    "test_gpu_export.jl",
    "test_layer_cache.jl",
    "test_gallery.jl",
    "test_element_viewer_beam.jl",
    "test_api_freeze.jl",
]

function _o7_has_parse_error(ex)::Bool
    ex isa Expr || return false
    (ex.head === :error || ex.head === :incomplete) && return true
    for a in ex.args
        _o7_has_parse_error(a) && return true
    end
    return false
end

function _o7_extract_jobs(ci_text::String)::Dict{String, String}
    lines = split(replace(ci_text, "\r\n" => "\n"), '\n')
    jobs_idx = findfirst(l -> strip(l) == "jobs:" && !startswith(l, ' '), lines)
    jobs_idx === nothing && return Dict{String, String}()

    blocks = Dict{String, String}()
    cur_name = ""
    buf = IOBuffer()
    for i in (jobs_idx + 1):length(lines)
        ln = lines[i]
        if !isempty(ln) && !startswith(ln, ' ') && !startswith(ln, '#')
            break
        end
        m = match(r"^  ([A-Za-z0-9_-]+):\s*$", ln)
        if m !== nothing
            if !isempty(cur_name)
                blocks[cur_name] = String(take!(buf))
            end
            cur_name = String(m.captures[1])
        elseif !isempty(cur_name)
            println(buf, ln)
        end
    end
    if !isempty(cur_name)
        blocks[cur_name] = String(take!(buf))
    end
    return blocks
end

function _o7_extract_steps(job_text::String)::Vector{String}
    lines = split(replace(job_text, "\r\n" => "\n"), '\n')
    steps_idx = findfirst(l -> match(r"^    steps:\s*$", l) !== nothing, lines)
    steps_idx === nothing && return String[]

    steps = String[]
    buf = IOBuffer()
    in_step = false
    for i in (steps_idx + 1):length(lines)
        ln = lines[i]
        if match(r"^    [A-Za-z0-9_-]+:", ln) !== nothing
            break
        end
        if match(r"^      - ", ln) !== nothing
            if in_step
                push!(steps, String(take!(buf)))
            end
            in_step = true
            println(buf, ln)
        elseif in_step
            println(buf, ln)
        end
    end
    if in_step
        push!(steps, String(take!(buf)))
    end
    return steps
end

function _o7_parse_bracket_list(raw::AbstractString)::Vector{String}
    inner = strip(String(raw))
    startswith(inner, "[") && endswith(inner, "]") || return String[]
    body = strip(inner[2:end-1])
    isempty(body) && return String[]
    return String[strip(strip(p), ('"', '\'')) for p in split(body, ',') if !isempty(strip(p))]
end

function _o7_collect_include_calls!(out::Vector{Expr}, ex)
    ex isa Expr || return
    ex.head === :function && return
    if ex.head === :call && !isempty(ex.args)
        fn = ex.args[1]
        if fn === :_run_sharded_includes!
            push!(out, ex)
            return
        end
    elseif ex.head === :for
        src = sprint(show, ex)
        if occursin("_RUNTEST_FILES_PART1", src) || occursin("_RUNTEST_FILES_PART2", src)
            push!(out, ex)
            return
        end
    end
    for a in ex.args
        _o7_collect_include_calls!(out, a)
    end
end

@testset "O7 CI Sharding & LCOV Merge Verification" begin
    @testset "Workflow YAML structure, triggers & security" begin
        yml_files = sort(filter(f -> endswith(f, ".yml"), readdir(_O7_WORKFLOWS_DIR)))
        @test length(yml_files) >= 6
        for fname in yml_files
            txt = read(joinpath(_O7_WORKFLOWS_DIR, fname), String)
            lines = split(replace(txt, "\r\n" => "\n"), '\n')
            @test !any(l -> startswith(l, '\t'), lines)
            @test any(l -> match(r"^name:\s+\S", l) !== nothing, lines)
            @test any(l -> match(r"^on:\s*($|\S)", l) !== nothing, lines)
            @test any(l -> match(r"^jobs:\s*$", l) !== nothing, lines)
            @test !occursin("pull_request_target", txt)
        end

        ci_txt = read(_O7_CI_YML, String)
        @test occursin(r"(?m)^concurrency:\s*$", ci_txt)
        @test occursin(r"(?m)^\s+cancel-in-progress:\s*true\s*$", ci_txt)
    end

    @testset "macOS capacity retry reruns only runner-acquisition cancellations" begin
        path = joinpath(_O7_WORKFLOWS_DIR, "macos-retry.yml")
        @test isfile(path)
        txt = read(path, String)
        @test occursin(r"(?m)^name: macOS capacity retry\s*$", txt)
        @test occursin("workflows: [\"macOS CI\"]", txt)
        @test occursin("types: [completed]", txt)
        @test !occursin("workflows: [\"Windows CI\"]", txt)
        @test occursin("actions: write", txt)
        @test occursin("checks: read", txt)
        @test occursin("contents: read", txt)
        @test occursin("-f filter=all", txt)
        @test occursin("not acquired by Runner", txt)
        @test occursin("rerun-failed-jobs", txt)
        @test occursin("timed_out", txt)
        @test occursin("RUN_ATTEMPT >= 3", txt)
        # gh api turns -f/-F into POST unless -X GET is set. A POST to the
        # jobs and annotations endpoints is a 404, so the reads must be GET.
        @test length(collect(eachmatch(r"-X GET", txt))) == 3
        @test length(collect(eachmatch(r"--method POST", txt))) == 1
        @test occursin("ubuntu-24.04", txt)
        @test occursin("concurrency cancellation", txt)
        @test !occursin("actions/checkout", txt)
        @test !occursin("head_sha", txt)
        @test !occursin(r"(?m)^\s*uses:", txt)
    end

    @testset "CI actions are 40-hex SHA-pinned" begin
        ci_txt = read(_O7_CI_YML, String)
        uses_refs = String[String(m.captures[1]) for m in eachmatch(r"(?m)^\s*(?:-\s*)?uses:\s*([^\s#]+)", ci_txt)]
        @test !isempty(uses_refs)
        for ref in uses_refs
            @test occursin(r"^[^@\s]+@[0-9a-f]{40}$", ref)
        end
    end

    @testset "CI gates, timeouts, caches, shard env & aggregator result logic" begin
        ci_txt = read(_O7_CI_YML, String)
        jobs = _o7_extract_jobs(ci_txt)
        @test length(jobs) >= 1

        for (jname, jtxt) in jobs
            m_ro = match(r"(?m)^    runs-on:\s*([^\s#]+)\s*$", jtxt)
            @test m_ro !== nothing
            if m_ro !== nothing
                @test String(m_ro.captures[1]) == "ubuntu-24.04"
            end

            m_tmo = match(r"(?m)^    timeout-minutes:\s*(\d+)\s*$", jtxt)
            @test m_tmo !== nothing
            if m_tmo !== nothing
                tmo = parse(Int, m_tmo.captures[1])
                max_tmo = jname == "gauntlet" ? 60 : 30
                @test 1 <= tmo <= max_tmo
            end
        end

        # Aggregator job: preserved required check name, needs, if: always(), and result loop
        @test haskey(jobs, "gauntlet")
        if haskey(jobs, "gauntlet")
            gtxt = jobs["gauntlet"]
            m_needs = match(r"(?m)^    needs:\s*(\[[^\]]+\])\s*$", gtxt)
            @test m_needs !== nothing
            g_needs = m_needs !== nothing ? _o7_parse_bracket_list(m_needs.captures[1]) : String[]
            @test g_needs == ["unit-tests", "examples-and-app", "trim-matrix", "crap"]
            @test occursin(r"(?m)^    if:\s*always\(\)\s*$", gtxt)

            m_loop = match(r"(?s)for\s+([A-Za-z_][A-Za-z0-9_]*)\s+in\s+(.*?);\s*do\s+(.*?)\bdone\b", gtxt)
            @test m_loop !== nothing
            if m_loop !== nothing
                loop_var = String(m_loop.captures[1])
                loop_items = String(m_loop.captures[2])
                loop_body = String(m_loop.captures[3])
                checked_jobs = String[String(m.captures[1]) for m in eachmatch(r"\$\{\{\s*needs\.([A-Za-z0-9_-]+)\.result\s*\}\}", loop_items)]
                @test length(checked_jobs) == length(g_needs)
                @test Set(checked_jobs) == Set(g_needs)
                @test occursin(Regex("\\[\\s*\"?\\\$" * loop_var * "\"?\\s*!=\\s*\"success\"\\s*\\]"), loop_body)
                @test occursin(r"\bexit\s+1\b", loop_body)
            end
        end

        @test occursin("if: github.event_name != 'pull_request'", jobs["julia-1-13"])
        # 1. unit-tests: dynamic shard count, STRATA_TEST_SHARD, Pkg.test(), ./run.sh test, test-png-bounds on shard 1
        @test haskey(jobs, "unit-tests")
        if haskey(jobs, "unit-tests")
            utxt = jobs["unit-tests"]
            m_ush = match(r"(?m)^        shard:\s*(\[[^\]]+\])\s*$", utxt)
            @test m_ush !== nothing
            if m_ush !== nothing
                u_shards = parse.(Int, _o7_parse_bracket_list(m_ush.captures[1]))
                n_unit = length(u_shards)
                @test n_unit >= 2
                @test u_shards == collect(1:n_unit)

                u_steps = _o7_extract_steps(utxt)
                test_steps = filter(s -> occursin("Pkg.test()", s) && occursin("./run.sh test", s), u_steps)
                @test length(test_steps) == 1
                if length(test_steps) == 1
                    @test occursin(Regex("STRATA_TEST_SHARD:\\s*\\\$\\{\\{\\s*matrix\\.shard\\s*\\}\\}/$(n_unit)\\b"), test_steps[1])
                end

                @test occursin("python3 -B test/test_verify.py", utxt)
                @test occursin(r"Pkg\.test\(\).*?if \[\[ \"\$GITHUB_EVENT_NAME\" != pull_request \]\]; then\s+\./run\.sh test\s+fi"s, utxt)
                png_steps = filter(s -> occursin("./run.sh test-png-bounds", s), u_steps)
                @test length(png_steps) == 1
                if length(png_steps) == 1
                    @test occursin(r"(?m)^\s*if:\s*matrix\.shard\s*==\s*1\s*$", png_steps[1])
                end
            end
        end

        # 2. examples-and-app: all example suites, app + visual-check + e2e-ui; docs in docs.yml, showcase in runtests.jl
        @test haskey(jobs, "examples-and-app")
        if haskey(jobs, "examples-and-app")
            etxt = jobs["examples-and-app"]
            @test !occursin("./run.sh docs", etxt)
            @test !occursin("test_showcase_example.jl", etxt)
            @test occursin("test_showcase_example.jl", read(_O7_RUNTESTS_JL, String))
            for ex in _O7_EXPECTED_EXAMPLES
                @test occursin(ex, etxt)
            end
            @test occursin("./run.sh visual-matrix --cpu-only", etxt)
            @test occursin("./run.sh app && ./run.sh visual-check --cpu-only && ./run.sh e2e-ui --cpu-only", etxt)
        end

        # 3. trim-matrix: covers all trim targets without drops or duplicates
        @test haskey(jobs, "trim-matrix")
        if haskey(jobs, "trim-matrix")
            ttxt = jobs["trim-matrix"]
            seen_targets = String[]
            for m in eachmatch(r"(?m)^\s+targets:\s*\"([^\"]+)\"\s*$", ttxt)
                append!(seen_targets, split(m.captures[1]))
            end
            @test length(seen_targets) == length(_O7_EXPECTED_TRIM_TARGETS)
            @test Set(seen_targets) == _O7_EXPECTED_TRIM_TARGETS
        end

        # 4. crap-coverage -> crap: dynamic shard count matches STRATA_TEST_SHARD and --lcov count
        @test haskey(jobs, "crap-coverage")
        @test haskey(jobs, "crap")
        c_shards = Int[]
        if haskey(jobs, "crap-coverage")
            cctxt = jobs["crap-coverage"]
            m_csh = match(r"(?m)^        shard:\s*(\[[^\]]+\])\s*$", cctxt)
            @test m_csh !== nothing
            if m_csh !== nothing
                c_shards = parse.(Int, _o7_parse_bracket_list(m_csh.captures[1]))
                n_crap = length(c_shards)
                @test n_crap >= 2
                @test c_shards == collect(1:n_crap)
                @test occursin(Regex("STRATA_TEST_SHARD:\\s*\\\$\\{\\{\\s*matrix\\.shard\\s*\\}\\}/$(n_crap)\\b"), cctxt)
            end
            @test occursin("include(\"test/runtests.jl\"); include(\"test/visual_regression.jl\")", cctxt)
            @test occursin("include(\"test/runtests.jl\")", cctxt)
            @test occursin(r"name:\s*crap-lcov-shard-\$\{\{\s*matrix\.shard\s*\}\}", cctxt)
        end

        if haskey(jobs, "crap")
            ctxt = jobs["crap"]
            m_cneeds = match(r"(?m)^    needs:\s*(\[[^\]]+\])\s*$", ctxt)
            @test m_cneeds !== nothing
            if m_cneeds !== nothing
                @test _o7_parse_bracket_list(m_cneeds.captures[1]) == ["crap-coverage"]
            end
            if !isempty(c_shards)
                lcov_ids = Int[parse(Int, String(m.captures[1])) for m in eachmatch(r"--lcov=build/crap-lcov/lcov-shard-(\d+)\.info", ctxt)]
                @test length(lcov_ids) == length(c_shards)
                @test Set(lcov_ids) == Set(c_shards)
            end
        end

        # 5. Apt and Julia caches + cache keys on heavy jobs
        for jname in ("unit-tests", "examples-and-app", "trim-matrix", "crap-coverage")
            haskey(jobs, jname) || continue
            jsteps = _o7_extract_steps(jobs[jname])
            apt_steps = filter(s -> occursin("Cache apt archives", s), jsteps)
            @test length(apt_steps) == 1
            if length(apt_steps) == 1
                @test occursin("apt-sdl2-ft-dejavu-", apt_steps[1])
                @test occursin("hashFiles('.github/workflows/ci.yml')", apt_steps[1])
            end

            jl_steps = filter(s -> occursin("Cache Julia", s), jsteps)
            @test length(jl_steps) == 1
            if length(jl_steps) == 1
                @test occursin("Project.toml", jl_steps[1])
                @test occursin("test/Project.toml", jl_steps[1])
                @test occursin("Manifest.toml", jl_steps[1])
                if jname == "crap-coverage"
                    @test occursin(r"(?m)^\s+key:\s*.*julia-1\.12-deps-", jl_steps[1])
                    @test occursin(r"(?m)^\s+restore-keys:.*\r?\n\s+.*julia-1\.12-deps-", jl_steps[1])
                    @test !occursin("~/.julia/compiled", jl_steps[1])
                else
                    @test occursin(r"(?m)^\s+key:\s*.*julia-(?:1\.12|\$\{\{\s*matrix\.julia-version\s*\}\})-\$\{\{", jl_steps[1])
                end
            end
        end
    end

    @testset "Julia sharding and CRAP scripts parse cleanly" begin
        for path in (_O7_RUNTESTS_JL, _O7_CRAP_JL, @__FILE__)
            ast = Meta.parseall(read(path, String); filename = path)
            @test !_o7_has_parse_error(ast)
        end
    end

    @testset "runtests.jl sharding partition & runtime dispatch" begin
        for f in _O7_EXPECTED_RUNTEST_FILES
            @test isfile(joinpath(_O7_ROOT, "test", f))
        end

        rt_src = read(_O7_RUNTESTS_JL, String)
        m_help = match(
            r"# --- BEGIN STRATA_TEST_SHARD HELPERS ---\r?\n(.*?)\r?\n# --- END STRATA_TEST_SHARD HELPERS ---"s,
            rt_src,
        )
        @test m_help !== nothing
        helpers_src = String(m_help.captures[1])

        sb = Module(:_O7ShardSandbox)
        Base.include_string(sb, helpers_src, "runtests_helpers.jl")

        part1 = Base.invokelatest(getfield, sb, :_RUNTEST_FILES_PART1)
        part2 = Base.invokelatest(getfield, sb, :_RUNTEST_FILES_PART2)
        all_files = vcat(part1, part2)
        @test length(all_files) == length(_O7_EXPECTED_RUNTEST_FILES)
        @test length(unique(all_files)) == length(_O7_EXPECTED_RUNTEST_FILES)
        @test all_files == _O7_EXPECTED_RUNTEST_FILES

        parse_fn = getfield(sb, :_parse_test_shard)
        inline_fn = getfield(sb, :_should_run_inline)
        assign_fn = getfield(sb, :_assign_test_shards)
        weights = Base.invokelatest(getfield, sb, :_RUNTEST_WEIGHTS)
        @test get(weights, "test_o10_windows_gauntlet.jl", 0.0) >= 50.0
        by_weight = sort(all_files; by = f -> (-get(weights, f, 1.0), findfirst(==(f), all_files)))

        @test Base.invokelatest(parse_fn, "") == (0, 1)
        @test Base.invokelatest(parse_fn, " 2/3 ") == (2, 3)
        @test Base.invokelatest(parse_fn, "1/1") == (1, 1)
        @test Base.invokelatest(inline_fn, 0) == true
        @test Base.invokelatest(inline_fn, 1) == true
        @test Base.invokelatest(inline_fn, 2) == false
        @test Base.invokelatest(inline_fn, 3) == false
        for bad in ("0/3", "4/3", "abc", "1/0", "1/2/3", "-1/2")
            @test_throws ErrorException Base.invokelatest(parse_fn, bad)
        end

        for n in (1, 2, 3, 4)
            cmap = Base.invokelatest(assign_fn, all_files, n)
            buckets = [String[f for f in all_files if cmap[f] == k] for k in 1:n]
            for k in 1:n
                @test !isempty(buckets[k])
            end
            combined = vcat(buckets...)
            @test length(combined) == length(all_files)
            @test Set(combined) == Set(all_files)
            if n >= 2
                # Weight-balancing check: two heaviest files should not share a bucket
                @test cmap[by_weight[1]] != cmap[by_weight[2]]
            end
            if n >= 3
                # With 3+ shards, three heaviest files should sit in distinct buckets
                @test length(unique((cmap[by_weight[1]], cmap[by_weight[2]], cmap[by_weight[3]]))) == 3
            end
        end

        # Verify actual dispatch expressions in test/runtests.jl cover both PART1 and PART2 across N=1,2,3
        rt_ast = Meta.parseall(rt_src; filename = _O7_RUNTESTS_JL)
        calls = Expr[]
        _o7_collect_include_calls!(calls, rt_ast)
        call_srcs = join(sprint.(show, calls), "\n")
        @test occursin("_RUNTEST_FILES_PART1", call_srcs)
        @test occursin("_RUNTEST_FILES_PART2", call_srcs)
        @test occursin("length(_included_files) == length(_expected_bucket)", rt_src)
        @test occursin("include(\"test_ci_sharding.jl\")", rt_src)

        mock_called = Ref(String[])
        Base.eval(sb, :(const _MOCK_INCLUDED = $mock_called))
        Base.eval(sb, :(mock_include(f) = push!(_MOCK_INCLUDED[], String(f))))

        function _run_rt_dispatch_for_spec(spec::String)
            mock_called[] = String[]
            s_idx, n_sh = Base.invokelatest(parse_fn, spec)
            s_map = s_idx == 0 ? Dict{String, Int}() : Base.invokelatest(assign_fn, all_files, n_sh)
            Base.eval(sb, :(shard_idx = $s_idx))
            Base.eval(sb, :(shard_map = $s_map))
            Base.eval(sb, :(_included_files = String[]))
            Base.eval(sb, :(include = mock_include))
            for ex in calls
                Base.eval(sb, ex)
            end
            return copy(mock_called[])
        end

        @test _run_rt_dispatch_for_spec("") == _O7_EXPECTED_RUNTEST_FILES
        for n in (2, 3)
            cmap = Base.invokelatest(assign_fn, all_files, n)
            all_dispatched = String[]
            for k in 1:n
                got = _run_rt_dispatch_for_spec("$(k)/$(n)")
                expected_k = String[f for f in all_files if cmap[f] == k]
                @test !isempty(got)
                @test length(got) < length(all_files)
                @test got == expected_k
                append!(all_dispatched, got)
            end
            @test length(all_dispatched) == length(all_files)
            @test Set(all_dispatched) == Set(all_files)
        end
    end

    @testset "crap_score.jl additive LCOV merge & CLI" begin
        # Load crap_score.jl into a sandbox module without executing trailing main()
        crap_src = read(_O7_CRAP_JL, String)
        crap_ast = Meta.parseall(crap_src; filename = _O7_CRAP_JL)
        @test crap_ast isa Expr && crap_ast.head === :toplevel
        trimmed_args = Any[]
        for arg in crap_ast.args
            if arg isa Expr && arg.head === :call && !isempty(arg.args) && arg.args[1] === :main
                continue
            end
            push!(trimmed_args, arg)
        end
        sb = Module(:_O7CrapSandbox)
        crap_dir = dirname(_O7_CRAP_JL)
        Base.eval(sb, :(include(p::AbstractString) = Base.include($sb, isabspath(p) ? p : joinpath($crap_dir, p))))
        Base.eval(sb, Expr(:toplevel, trimmed_args...))

        extract_fn = getfield(sb, :extract_methods)
        parse_lcov_fn = getfield(sb, :parse_lcov)
        collect_fn = getfield(sb, :_collect_crap_results)
        norm_key_fn = getfield(sb, :_norm_cov_key)

        types_methods = Base.invokelatest(extract_fn, joinpath(_O7_ROOT, "src", "types.jl"), "src/types.jl")
        snap_methods = Base.invokelatest(extract_fn, joinpath(_O7_ROOT, "src", "snapshot.jl"), "src/snapshot.jl")
        m_types = first(filter(m -> m.end_line - m.line >= 3, types_methods))
        m_snap = first(filter(m -> m.end_line - m.line >= 1, snap_methods))
        ln_a, ln_b, ln_c = m_types.line, m_types.line + 1, m_types.line + 2
        ln_s1, ln_s2 = m_snap.line, m_snap.line + 1

        mktempdir() do td
            lcov1 = joinpath(td, "shard1.info")
            lcov2 = joinpath(td, "shard2.info")
            lcov_rep = joinpath(td, "repeated_sf.info")

            # shard1 hits ln_a=2, ln_b=0, ln_c=5 in types.jl AND covers snapshot.jl
            write(lcov1, "SF:src/types.jl\nDA:$ln_a,2\nDA:$ln_b,0\nDA:$ln_c,5\nend_of_record\nSF:src/snapshot.jl\nDA:$ln_s1,4\nDA:$ln_s2,1\nend_of_record\n")
            # shard2 hits ln_a=0, ln_b=3 in types.jl (ln_c omitted, snapshot.jl omitted)
            write(lcov2, "SF:src/types.jl\nDA:$ln_a,0\nDA:$ln_b,3\nend_of_record\n")
            # Repeated SF: record for the same file within a single LCOV must accumulate, not reset
            write(lcov_rep, "SF:src/types.jl\nDA:$ln_a,2\nend_of_record\nSF:src/types.jl\nDA:$ln_b,3\nend_of_record\n")

            merged = Base.invokelatest(parse_lcov_fn, String[lcov1, lcov2])
            k_types = Base.invokelatest(norm_key_fn, joinpath(_O7_ROOT, "src", "types.jl"))
            k_snap = Base.invokelatest(norm_key_fn, joinpath(_O7_ROOT, "src", "snapshot.jl"))
            da_types = get(merged, k_types, Dict{Int, Int}())
            da_snap = get(merged, k_snap, Dict{Int, Int}())
            @test !isempty(da_types)
            @test !isempty(da_snap)
            # Note: M3 (max(prev, hits) vs prev + hits) is equivalent for the CRAP gate because
            # _collect_crap_results only tests `cnt > 0` on non-negative line counts.
            @test get(da_types, ln_a, -1) == 2
            @test get(da_types, ln_b, -1) == 3
            @test get(da_types, ln_c, -1) == 5
            @test get(da_snap, ln_s1, -1) == 4
            @test get(da_snap, ln_s2, -1) == 1

            rep_cov = Base.invokelatest(parse_lcov_fn, lcov_rep)
            da_rep = get(rep_cov, k_types, Dict{Int, Int}())
            @test get(da_rep, ln_a, -1) == 2
            @test get(da_rep, ln_b, -1) == 3

        res = Base.invokelatest(collect_fn, String["src/types.jl", "src/snapshot.jl"], merged)
            r_types_list = filter(r -> replace(r.file, '\\' => '/') == "src/types.jl" && r.line == m_types.line, res)
            r_snap_list = filter(r -> replace(r.file, '\\' => '/') == "src/snapshot.jl" && r.line == m_snap.line, res)
            @test length(r_types_list) == 1
            @test length(r_snap_list) == 1
            if length(r_types_list) == 1
                r_types = r_types_list[1]
                @test r_types.inst_lines == 3 && r_types.hit_lines == 3 && r_types.cov == 1.0
            end
            if length(r_snap_list) == 1
                r_snap = r_snap_list[1]
                @test r_snap.inst_lines == 2 && r_snap.hit_lines == 2 && r_snap.cov == 1.0
            end

            # End-to-end CLI check: multiple --lcov= flags must merge rather than last-wins
            julia_exe = first(Base.julia_cmd().exec)
            cmd_ok = Cmd(`$julia_exe --startup-file=no --project=$_O7_ROOT $_O7_CRAP_JL --all --report-only --lcov=$lcov1 --lcov=$lcov2 src/types.jl src/snapshot.jl`; dir = _O7_ROOT)
            out_buf = IOBuffer()
            proc_ok = run(pipeline(cmd_ok; stdout = out_buf, stderr = out_buf); wait = false)
            wait(proc_ok)
            cli_out = String(take!(out_buf))
            @test success(proc_ok)
            @test occursin(Regex("src[/\\\\]types\\.jl:$(m_types.line)\\s+\\|.*\\|\\s+100\\.0%\\s+\\|"), cli_out)
            @test occursin(Regex("src[/\\\\]snapshot\\.jl:$(m_snap.line)\\s+\\|.*\\|\\s+100\\.0%\\s+\\|"), cli_out)

            # Missing LCOV file must fail cleanly
            missing_lcov = joinpath(td, "missing.info")
            cmd_bad = Cmd(`$julia_exe --startup-file=no --project=$_O7_ROOT $_O7_CRAP_JL --report-only --lcov=$missing_lcov src/types.jl`; dir = _O7_ROOT)
            proc_bad = run(pipeline(cmd_bad; stdout = devnull, stderr = devnull); wait = false)
            wait(proc_bad)
            @test !success(proc_bad)
        end
    end
end
