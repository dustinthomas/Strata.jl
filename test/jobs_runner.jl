using Test

# Files pinned to serial lane 1 when STRATA_TEST_JOBS >= 2:
# - process-spawning / setsid / shm / IPC tests: test_m12_dnd_window.jl, test_shm_bridge.jl,
#   test_m12_shm_v2.jl, test_shm_example.jl, test_live_edit.jl
# - loopback TCP/UDP / PTY / dev-server tests: test_dev_live_e2e.jl, test_io_poll.jl
# - SDL / headless GL / audio context tests: test_app_shell.jl, test_sprites_audio.jl
# - SDF font / PNG disk cache tests touching shared cache dirs: test_png_cache.jl,
#   test_typography.jl, test_m13_unicode_atlas.jl, test_regular_file.jl
const SERIAL_LANE_FILES = Set{String}([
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

# Rounded Linux timings with extra allowance for Windows PowerShell fixtures.
const _RUNNER_DEFAULT_WEIGHTS = Dict{String, Float64}(
    "test_live_edit.jl" => 145.0,
    "test_typography.jl" => 77.0,
    "test_o10_windows_gauntlet.jl" => 70.0,
    "test_o4_cache_scripts.jl" => 58.0,
    "test_mutate_and_shm_shards.jl" => 52.0,
    "test_m12_table_v2.jl" => 49.0,
    "test_m12_shm_v2.jl" => 48.0,
    "test_temp_cleanup.jl" => 43.0,
    "test_m12_dnd_window.jl" => 36.0,
    "test_m12_qt_widgets.jl" => 27.0,
    "test_shm_bridge.jl" => 27.0,
    "test_gallery.jl" => 23.0,
    "test_m11_ergonomics.jl" => 21.0,
    "test_code_editor.jl" => 16.0,
    "test_shm_example.jl" => 16.0,
    "test_app_shell.jl" => 15.0,
    "test_m11_widgets.jl" => 15.0,
    "test_glass.jl" => 15.0,
    "test_png_decode.jl" => 14.0,
    "test_windows_apps.jl" => 12.0,
    "test_menus_plotv2.jl" => 11.0,
    "test_layer_cache.jl" => 11.0,
    "test_input_focus.jl" => 9.0,
    "test_io_poll.jl" => 9.0,
    "test_m13_hidpi.jl" => 8.0,
    "test_showcase_example.jl" => 8.0,
    "test_element_viewer_beam.jl" => 8.0,
    "test_m11_theme_custom.jl" => 7.0,
    "test_regular_file.jl" => 7.0,
    "test_png_limits.jl" => 6.0,
    "test_gpu_export.jl" => 6.0,
    "test_layout_engine.jl" => 5.0,
    "test_ui_polish.jl" => 5.0,
    "test_m13_unicode_atlas.jl" => 5.0,
    "test_desktop_ui.jl" => 5.0,
    "test_platform_dialogs.jl" => 5.0,
    "test_sprites_audio.jl" => 5.0,
)

const _DEFAULT_WORKER_TIMEOUT_S = 600.0

function _parse_worker_timeout_s(spec::AbstractString)::Float64
    s = strip(String(spec))
    isempty(s) && return _DEFAULT_WORKER_TIMEOUT_S
    v = tryparse(Float64, s)
    (v === nothing || !isfinite(v) || v <= 0.0) &&
        error("Invalid STRATA_TEST_WORKER_TIMEOUT_S=$(repr(spec)): expected positive number of seconds")
    return v
end

function _parse_test_jobs(spec::AbstractString)::Int
    s = strip(String(spec))
    isempty(s) && return 1
    m = match(r"^([1-9]\d*)$", s)
    m === nothing && error("Invalid STRATA_TEST_JOBS=$(repr(spec)): expected positive integer >= 1")
    return parse(Int, m.captures[1])
end

function partition_test_lanes(
    files::AbstractVector{<:AbstractString},
    n_jobs::Int;
    serial_files::AbstractSet{String} = SERIAL_LANE_FILES,
    weights::AbstractDict{String, Float64} = _RUNNER_DEFAULT_WEIGHTS,
)::Vector{Vector{String}}
    n_jobs >= 1 || error("n_jobs must be >= 1, got $n_jobs")
    n_lanes = n_jobs
    if n_lanes == 1
        return [String[String(f) for f in files]]
    end

    lanes = [String[] for _ in 1:n_lanes]
    parallel_candidates = Tuple{Int, String}[]
    for (idx, raw_f) in enumerate(files)
        f = String(raw_f)
        if f in serial_files
            push!(lanes[1], f)
        else
            push!(parallel_candidates, (idx, f))
        end
    end

    sort!(parallel_candidates; by = x -> (-get(weights, x[2], 1.0), x[1]))
    if isempty(lanes[1]) && !isempty(parallel_candidates)
        # No serial-lane files in this bucket: distribute across all 1..n_lanes so
        # lane 1 is non-empty and all N workers share the parallel workload.
        loads = fill(0.0, n_lanes)
        for (_, f) in parallel_candidates
            target = argmin(loads)
            push!(lanes[target], f)
            loads[target] += get(weights, f, 1.0)
        end
    else
        loads = fill(0.0, n_lanes - 1)
        for (_, f) in parallel_candidates
            rel_lane = argmin(loads)
            push!(lanes[1 + rel_lane], f)
            loads[rel_lane] += get(weights, f, 1.0)
        end
    end
    return lanes
end

function _load_runtests_shard_meta(runtests_path::AbstractString)
    rt_src = read(runtests_path, String)
    m_help = match(
        r"# --- BEGIN STRATA_TEST_SHARD HELPERS ---\r?\n(.*?)\r?\n# --- END STRATA_TEST_SHARD HELPERS ---"s,
        rt_src,
    )
    m_help === nothing && error("Missing STRATA_TEST_SHARD helpers block in $runtests_path")
    sb = Module(:_O9RuntestsMeta)
    Base.include_string(sb, String(m_help.captures[1]), "runtests_helpers.jl")
    part1 = Base.invokelatest(getfield, sb, :_RUNTEST_FILES_PART1)
    part2 = Base.invokelatest(getfield, sb, :_RUNTEST_FILES_PART2)
    weights = Base.invokelatest(getfield, sb, :_RUNTEST_WEIGHTS)
    parse_fn = Base.invokelatest(getfield, sb, :_parse_test_shard)
    assign_fn = Base.invokelatest(getfield, sb, :_assign_test_shards)
    inline_fn = Base.invokelatest(getfield, sb, :_should_run_inline)
    return (
        all_files = vcat(part1, part2),
        weights = weights,
        parse_shard = parse_fn,
        assign_shards = assign_fn,
        should_inline = inline_fn,
    )
end

function _parse_worker_summary(output::AbstractString)
    last_m = nothing
    for m in eachmatch(r"STRATA_WORKER_SUMMARY\s+pass=(\d+)\s+fail=(\d+)\s+error=(\d+)\s+broken=(\d+)\s+files=(\d+)", output)
        last_m = m
    end
    last_m === nothing && return nothing
    return (
        pass = parse(Int, last_m.captures[1]),
        fail = parse(Int, last_m.captures[2]),
        error = parse(Int, last_m.captures[3]),
        broken = parse(Int, last_m.captures[4]),
        files = parse(Int, last_m.captures[5]),
    )
end

function _build_fixture_worker_cmd(
    julia_exe::String,
    proj_dir::String,
    test_dir::String,
    files::Vector{String},
)
    code = """
    using Test
    let
        files = filter(!isempty, split(get(ENV, "STRATA_TEST_WORKER_FILES", ""), ','))
        executed = 0
        ts_err = nothing
        try
            @testset "Fixture Worker" begin
                ts = Test.get_testset()
                try
                    for f in files
                        include(joinpath($(repr(test_dir)), f))
                        executed += 1
                    end
                finally
                    tc = Test.get_test_counts(ts)
                    println("STRATA_WORKER_SUMMARY pass=\$(tc.passes + tc.cumulative_passes) fail=\$(tc.fails + tc.cumulative_fails) error=\$(tc.errors + tc.cumulative_errors) broken=\$(tc.broken + tc.cumulative_broken) files=\$executed")
                    flush(stdout)
                end
            end
        catch e
            ts_err = e
        end
        ts_err !== nothing && exit(1)
    end
    """
    return `$julia_exe --startup-file=no --project=$proj_dir -e $code`
end


# Ensure a precompile child can `using Pkg` under Pkg.test, where
# JULIA_LOAD_PATH is `@:<sandbox>` with no `@stdlib`. An unset value is
# left unset (Julia's default load path already includes `@stdlib`).
# A fully empty value yields String[] -- not the default path -- so the
# child has neither `@stdlib` nor the current project; prefix an empty
# default-path entry and append `@stdlib` (e.g. ":@stdlib"). An empty
# entry inside a non-empty value (a leading, trailing, or doubled
# separator) already expands to the default path and is left unchanged.
function _load_path_with_stdlib(env = ENV)
    sep = Sys.iswindows() ? ";" : ":"
    haskey(env, "JULIA_LOAD_PATH") || return nothing
    lp = String(env["JULIA_LOAD_PATH"])
    if isempty(lp)
        return sep * "@stdlib"
    end
    entries = split(lp, sep; keepempty = true)
    if any(isempty, entries) || any(isequal("@stdlib"), entries)
        return lp
    end
    return lp * sep * "@stdlib"
end

function _kill_proc_tree(proc, pid::Int)
    if Sys.iswindows()
        if pid > 0
            try
                run(pipeline(ignorestatus(`taskkill /F /T /PID $pid`); stdout = devnull, stderr = devnull); wait = true)
            catch
            end
        end
        try
            kill(proc, Base.SIGKILL)
        catch
        end
    else
        if pid > 1
            try
                ccall(:kill, Cint, (Cint, Cint), -pid, 9)
            catch
            end
        end
        try
            kill(proc, Base.SIGKILL)
        catch
        end
    end
    return nothing
end

function _run_proc_bounded(cmd::Cmd, log_path::AbstractString, timeout_s::Real; reap_s::Real = 15.0)
    cmd_run = Sys.isunix() ? Cmd(cmd; detach = true) : cmd
    out_path = string(log_path, ".out")
    err_path = string(log_path, ".err")
    proc = run(pipeline(ignorestatus(cmd_run); stdout = out_path, stderr = err_path); wait = false)
    pid = try Int(getpid(proc)) catch; 0 end
    timed_out = timedwait(() -> !process_running(proc), Float64(timeout_s); pollint = 0.05) === :timed_out
    if timed_out
        _kill_proc_tree(proc, pid)
    end
    exited = timedwait(() -> !process_running(proc), Float64(reap_s); pollint = 0.05) !== :timed_out
    out_str = isfile(out_path) ? read(out_path, String) : ""
    err_str = isfile(err_path) ? read(err_path, String) : ""
    combined = if isempty(out_str)
        err_str
    elseif isempty(err_str)
        out_str
    else
        endswith(out_str, '\n') ? (out_str * err_str) : (out_str * "\n" * err_str)
    end
    rc = if timed_out
        exited ? (proc.exitcode != 0 ? proc.exitcode : (proc.termsignal != 0 ? 128 + proc.termsignal : 124)) : 124
    else
        proc.exitcode != 0 ? proc.exitcode : (proc.termsignal != 0 ? 128 + proc.termsignal : 0)
    end
    return (rc = rc, out = combined, stdout = out_str, stderr = err_str, timed_out = timed_out, exited = exited)
end

function run_test_jobs(;
    root::AbstractString = normpath(joinpath(@__DIR__, "..")),
    n_jobs::Int = _parse_test_jobs(get(ENV, "STRATA_TEST_JOBS", "1")),
    shard_spec::AbstractString = get(ENV, "STRATA_TEST_SHARD", ""),
    files_override::Union{Nothing, Vector{String}} = nothing,
    test_dir_override::Union{Nothing, String} = nothing,
    fixture_mode::Bool = false,
    quiet::Bool = false,
    worker_timeout_s::Real = _parse_worker_timeout_s(get(ENV, "STRATA_TEST_WORKER_TIMEOUT_S", "")),
)::Int
    n_jobs >= 1 || error("n_jobs must be >= 1, got $n_jobs")
    (isfinite(Float64(worker_timeout_s)) && Float64(worker_timeout_s) > 0.0) ||
        error("worker_timeout_s must be positive and finite, got $worker_timeout_s")
    root_abs = abspath(String(root))
    julia_exe = first(Base.julia_cmd().exec)

    target_files = String[]
    weights = _RUNNER_DEFAULT_WEIGHTS
    run_inline = true
    run_ci_sharding = !fixture_mode

    if files_override !== nothing
        target_files = String[String(f) for f in files_override]
    else
        meta = _load_runtests_shard_meta(joinpath(root_abs, "test", "runtests.jl"))
        weights = meta.weights
        shard_idx, n_shards = Base.invokelatest(meta.parse_shard, shard_spec)
        if shard_idx == 0
            target_files = copy(meta.all_files)
            run_inline = true
        else
            s_map = Base.invokelatest(meta.assign_shards, meta.all_files, n_shards)
            target_files = String[f for f in meta.all_files if s_map[f] == shard_idx]
            run_inline = Base.invokelatest(meta.should_inline, shard_idx)
        end
    end

    lanes = partition_test_lanes(target_files, n_jobs; weights = weights)

    tmp_root = mktempdir(; prefix = "strata_jobs_")
    worker_results = Vector{NamedTuple{(:lane, :rc, :out, :summary, :expected_files, :timed_out), Tuple{Int, Int, String, Any, Int, Bool}}}(undef, length(lanes))

    try
        if !fixture_mode
            # Precompile the active project package and its direct non-sysimage dependencies
            # explicitly. In Julia 1.13, bare `Pkg.precompile()` (strict=false) exits 0 even
            # when the active project fails to precompile, whereas `strict=true` would fail on
            # unrelated unused transitive dependencies in Manifest.toml.
            pre_script = "using Pkg; ctx = Pkg.Types.Context(); pkgs = String[n for (n, u) in ctx.env.project.deps if !Base.in_sysimage(Base.PkgId(u, n))]; (ctx.env.pkg !== nothing && !Base.in_sysimage(Base.PkgId(ctx.env.pkg.uuid, ctx.env.pkg.name))) && push!(pkgs, ctx.env.pkg.name); isempty(pkgs) ? Pkg.precompile() : Pkg.precompile(pkgs)"
            pre_cmd = Cmd(`$julia_exe --startup-file=no --project=$root_abs -e $pre_script`; dir = root_abs)
            pre_lp = _load_path_with_stdlib()
            if pre_lp !== nothing
                pre_cmd = addenv(pre_cmd, "JULIA_LOAD_PATH" => pre_lp)
            end
            pre_res = _run_proc_bounded(pre_cmd, joinpath(tmp_root, "precompile.log"), worker_timeout_s)
            if pre_res.timed_out || pre_res.rc != 0
                if !isempty(pre_res.out)
                    print(stderr, pre_res.out)
                    endswith(pre_res.out, '\n') || println(stderr)
                end
                if pre_res.timed_out
                    println(stderr, "ERROR: Strata precompile timed out after $(worker_timeout_s)s")
                end
                return 1
            end
        end

        @sync for lane_idx in 1:length(lanes)
            lane_files = lanes[lane_idx]
            is_lane1 = (lane_idx == 1)
            if !is_lane1 && isempty(lane_files)
                worker_results[lane_idx] = (
                    lane = lane_idx,
                    rc = 0,
                    out = "",
                    summary = (pass = 0, fail = 0, error = 0, broken = 0, files = 0),
                    expected_files = 0,
                    timed_out = false,
                )
                continue
            end

            Threads.@spawn begin
                w_tmp = joinpath(tmp_root, "w$(lane_idx)")
                w_cache = joinpath(tmp_root, "cache$(lane_idx)")
                w_home = joinpath(tmp_root, "home$(lane_idx)")
                w_localapp = joinpath(tmp_root, "localappdata$(lane_idx)")
                mkpath(w_tmp)
                mkpath(w_cache)
                mkpath(w_home)
                mkpath(w_localapp)

                w_env = copy(ENV)
                # Preserve parent Julia depot before redirecting HOME/USERPROFILE so
                # workers reuse precompiled packages instead of rebuilding in w_home/.julia.
                w_env["JULIA_DEPOT_PATH"] = join(DEPOT_PATH, Sys.iswindows() ? ";" : ":")
                w_env["TMPDIR"] = w_tmp
                w_env["TEMP"] = w_tmp
                w_env["TMP"] = w_tmp
                w_env["XDG_CACHE_HOME"] = w_cache
                w_env["LOCALAPPDATA"] = w_localapp
                w_env["HOME"] = w_home
                w_env["USERPROFILE"] = w_home
                w_env["STRATA_TEST_WORKER_MODE"] = "1"
                w_env["STRATA_TEST_WORKER_FILES"] = join(lane_files, ",")
                w_env["STRATA_TEST_WORKER_INLINE"] = (is_lane1 && run_inline) ? "1" : "0"
                w_env["STRATA_TEST_WORKER_CI_SHARDING"] = (is_lane1 && run_ci_sharding) ? "1" : "0"

                base_cmd = if fixture_mode
                    _build_fixture_worker_cmd(julia_exe, root_abs, something(test_dir_override, joinpath(root_abs, "test")), lane_files)
                else
                    runtests_jl = joinpath(root_abs, "test", "runtests.jl")
                    `$julia_exe --startup-file=no --project=$root_abs $runtests_jl`
                end

                cmd = Cmd(base_cmd; env = w_env, dir = root_abs)
                res = _run_proc_bounded(cmd, joinpath(w_tmp, "worker.log"), worker_timeout_s)
                worker_results[lane_idx] = (
                    lane = lane_idx,
                    rc = res.rc,
                    out = res.out,
                    summary = _parse_worker_summary(res.stdout),
                    expected_files = length(lane_files),
                    timed_out = res.timed_out,
                )
            end
        end
    finally
        try
            rm(tmp_root; recursive = true, force = true)
        catch
        end
    end
    return _aggregate_worker_results(worker_results, target_files, lanes; quiet = quiet).rc
end

function _aggregate_worker_results(
    worker_results,
    target_files::AbstractVector{<:AbstractString},
    lanes::AbstractVector{<:AbstractVector{<:AbstractString}};
    quiet::Bool = false,
)
    total_pass = 0
    total_fail = 0
    total_err = 0
    total_broken = 0
    total_files = 0
    any_failed = false

    for r in worker_results
        r_timed_out = hasproperty(r, :timed_out) && r.timed_out
        if !quiet && (!isempty(r.out) || r_timed_out)
            to_tag = r_timed_out ? ", timed_out=true" : ""
            println("\n--- Worker Lane $(r.lane) (files=$(r.expected_files), rc=$(r.rc)$(to_tag)) ---")
            if !isempty(r.out)
                print(r.out)
                endswith(r.out, '\n') || println()
            end
        end
        if r.rc != 0 || r_timed_out
            any_failed = true
        end
        if r.summary === nothing
            any_failed = true
        else
            total_pass += r.summary.pass
            total_fail += r.summary.fail
            total_err += r.summary.error
            total_broken += r.summary.broken
            total_files += r.summary.files
            if r.summary.fail > 0 || r.summary.error > 0 || r.summary.files != r.expected_files
                any_failed = true
            end
        end
    end

    # Match the 3 assertions of "Runtime shard include count guard" from test/runtests.jl
    guard_pass = 0
    guard_fail = 0
    for cond in (total_files >= 1, total_files == length(target_files), length(vcat(lanes...)) == length(target_files))
        if cond
            guard_pass += 1
        else
            guard_fail += 1
            any_failed = true
        end
    end
    total_pass += guard_pass
    total_fail += guard_fail

    if !quiet
        println("\n=== Strata Union Test Summary (jobs=$(length(lanes)), files=$(total_files)/$(length(target_files))) ===")
        println("Union Totals: $(total_pass) passed, $(total_fail) failed, $(total_err) errored, $(total_broken) broken")
    end
    return (
        rc = any_failed ? 1 : 0,
        pass = total_pass,
        fail = total_fail,
        error = total_err,
        broken = total_broken,
        files = total_files,
    )
end

function main()
    n_jobs = _parse_test_jobs(get(ENV, "STRATA_TEST_JOBS", "1"))
    return run_test_jobs(; n_jobs = n_jobs)
end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(main())
end
