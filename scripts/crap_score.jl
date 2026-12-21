# Zero-dependency CRAP score analyzer for Strata.
#
#   CRAP(m) = CC^2 * (1 - cov)^3 + CC
#
# Collects per-line execution counts via Julia 1.12's LCOV tracefile flag in a
# temporary file (zero .cov/.info clutter left in the repository) and computes
# exact per-method Cyclomatic Complexity (CC) from Julia's built-in AST parser.
#
# Usage:
#   julia --startup-file=no --project=. scripts/crap_score.jl [options] [src/file.jl ...]
#
# Options:
#   --threshold=<float>   CRAP hotspot threshold (default: 30.0)
#   --top=<int>           Max methods to print (default: 20)
#   --all                 Print all methods
#   --strict              Exit non-zero if any method exceeds threshold
#   --strict-core         Exit non-zero if any Core-layer method exceeds threshold
#   --report-only         Always exit 0 even if threshold is exceeded
#   --lcov=<path>         Use an existing LCOV tracefile instead of running tests (repeatable; hit counts merge additively)

const ROOT = normpath(joinpath(@__DIR__, ".."))
include(joinpath(@__DIR__, "trim_build_helper.jl"))

const CORE_FILES = Set(["types.jl", "snapshot.jl", "font.jl", "font_atlas.jl", "drawlist.jl", "widgets.jl", "ui_state.jl", "ui_overlays.jl", "ui_plots.jl", "ui_heatmap.jl", "ui_icons.jl", "ui_dock.jl", "dev_state.jl", "layout_engine.jl", "ui_containers.jl", "ui_accessibility.jl", "ui_glass.jl", "ui_widgets.jl", "ui_table.jl", "ui_controls.jl", "ui_chrome.jl", "ui_desktop.jl", "ui_code_editor.jl", "ui_file_dialog.jl", "ui_dev.jl", "ui_designer.jl", "sgui_format.jl", "sgui_codegen.jl", "dev_protocol.jl", "shm_protocol.jl", "live_edit.jl"])
const ADAPTER_FILES = Set(["platform.jl", "ttf_atlas.jl", "rasterizer.jl", "tiled_rasterizer.jl", "gl_backend.jl", "png_export.jl", "png_decode.jl"])
const SHELL_FILES = Set(["sdl_events.jl", "sdl.jl", "settings.jl", "io_poll.jl", "dev_bridge.jl", "shm_bridge.jl", "app_shell.jl", "multi_window.jl", "demo_scenes.jl"])

struct MethodCRAP
    layer::String
    file::String
    line::Int
    end_line::Int
    name::String
    cc::Int
    inst_lines::Int
    hit_lines::Int
    cov::Float64
    crap::Float64
end

function layer_for(rel_path::String)::String
    base = basename(rel_path)
    base in CORE_FILES && return "Core"
    base in ADAPTER_FILES && return "Adapter"
    base in SHELL_FILES && return "Shell"
    return "Other"
end

function unwrap_func_expr(ex)
    cur = ex
    while cur isa Expr
        if cur.head === :function
            return cur
        elseif cur.head === :(=) && length(cur.args) >= 2 && is_func_sig(cur.args[1])
            return cur
        elseif cur.head === :macrocall
            # @inline, @noinline, Core.@doc, etc.: inspect last non-LineNumberNode expr
            found = nothing
            for a in reverse(cur.args)
                if !(a isa LineNumberNode)
                    found = a
                    break
                end
            end
            found === nothing && return nothing
            cur = found
        else
            return nothing
        end
    end
    return nothing
end

function is_func_sig(lhs)::Bool
    lhs isa Expr || return false
    lhs.head === :call && return true
    lhs.head === :(::) && length(lhs.args) >= 1 && return is_func_sig(lhs.args[1])
    lhs.head === :where && length(lhs.args) >= 1 && return is_func_sig(lhs.args[1])
    return false
end

function sig_name(sig)::String
    cur = sig
    while cur isa Expr
        if cur.head === :call && !isempty(cur.args)
            return string(cur.args[1])
        elseif cur.head === :(::) || cur.head === :where
            cur = cur.args[1]
        elseif cur.head === :tuple
            return "(anonymous)"
        else
            return string(cur)
        end
    end
    return string(cur)
end

function first_line_in_expr(ex, fallback::Int)::Int
    if ex isa LineNumberNode
        return ex.line
    elseif ex isa Expr
        for a in ex.args
            if a isa LineNumberNode
                return a.line
            end
        end
        for a in ex.args
            ln = first_line_in_expr(a, -1)
            ln > 0 && return ln
        end
    end
    return fallback
end

function count_decision_points(ex)::Int
    ex isa Expr || return 0
    dp = 0
    h = ex.head
    if h === :if || h === :elseif || h === :&& || h === :|| || h === :for || h === :while
        dp += 1
    elseif h === :try
        # args[3] is `false` when there is no catch block (e.g., try ... finally)
        if length(ex.args) >= 3 && ex.args[3] !== false
            dp += 1
        end
    end
    for a in ex.args
        dp += count_decision_points(a)
    end
    return dp
end

function extract_methods(abs_path::String, rel_path::String)
    src = read(abs_path, String)
    total_lines = count(==('\n'), src) + (endswith(src, '\n') ? 0 : 1)
    ex = Meta.parseall(src; filename = abs_path)

    # Collect top-level statements paired with their starting LineNumberNode
    items = Tuple{Int, Any}[]
    cur_line = 1
    if ex isa Expr && ex.head === :toplevel
        for arg in ex.args
            if arg isa LineNumberNode
                cur_line = arg.line
            else
                push!(items, (cur_line, arg))
            end
        end
    end

    methods = NamedTuple{(:layer, :file, :line, :end_line, :name, :cc), Tuple{String, String, Int, Int, String, Int}}[]
    layer = layer_for(rel_path)

    for idx in 1:length(items)
        start_ln, stmt = items[idx]
        end_ln = idx < length(items) ? max(start_ln, items[idx + 1][1] - 1) : total_lines
        fn = unwrap_func_expr(stmt)
        fn === nothing && continue
        # `function name end` declares a function with no methods: nothing to score.
        length(fn.args) >= 2 || continue

        sig = fn.args[1]
        body = fn.args[2]
        name = sig_name(sig)
        # Skip docstring offset if @doc wraps the function
        def_ln = first_line_in_expr(body, start_ln)
        if fn.head === :function && stmt isa Expr && stmt.head === :macrocall && stmt.args[1] == GlobalRef(Core, Symbol("@doc"))
            # Approximate function keyword line just before body
            def_ln = max(start_ln, def_ln - 1)
        elseif stmt isa Expr && stmt.head !== :macrocall
            def_ln = start_ln
        elseif stmt isa Expr && stmt.head === :macrocall && stmt.args[1] != GlobalRef(Core, Symbol("@doc"))
            def_ln = start_ln
        end
        cc = 1 + count_decision_points(body)
        push!(methods, (layer = layer, file = rel_path, line = def_ln, end_line = end_ln, name = name, cc = cc))
    end
    return methods
end

@inline function _norm_cov_key(p::AbstractString)::String
    np = abspath(normpath(String(p)))
    return Sys.iswindows() ? lowercase(np) : np
end

function parse_lcov!(cov::Dict{String, Dict{Int, Int}}, lcov_path::AbstractString)::Dict{String, Dict{Int, Int}}
    isfile(lcov_path) || error("LCOV file not found: $lcov_path")
    cur_file = ""
    for raw_line in eachline(lcov_path)
        line = strip(raw_line)
        if startswith(line, "SF:")
            p = strip(line[4:end])
            norm_p = _norm_cov_key(isabspath(p) ? p : joinpath(ROOT, p))
            cur_file = norm_p
            if !haskey(cov, cur_file)
                cov[cur_file] = Dict{Int, Int}()
            end
        elseif startswith(line, "DA:") && !isempty(cur_file)
            rest = line[4:end]
            parts = split(rest, ',')
            if length(parts) >= 2
                ln = tryparse(Int, parts[1])
                hits = tryparse(Int, parts[2])
                if ln !== nothing && hits !== nothing
                    prev = get(cov[cur_file], ln, 0)
                    cov[cur_file][ln] = prev + hits
                end
            end
        elseif line == "end_of_record"
            cur_file = ""
        end
    end
    return cov
end

parse_lcov(lcov_path::AbstractString)::Dict{String, Dict{Int, Int}} =
    parse_lcov!(Dict{String, Dict{Int, Int}}(), lcov_path)

function parse_lcov(lcov_paths::AbstractVector{<:AbstractString})::Dict{String, Dict{Int, Int}}
    cov = Dict{String, Dict{Int, Int}}()
    for p in lcov_paths
        parse_lcov!(cov, p)
    end
    return cov
end

function collect_coverage_lcov(tmp_lcov::String)::Int
    julia_exe = first(Base.julia_cmd().exec)
    # Test-only override hook (used by test/test_temp_cleanup.jl to verify non-zero exit propagation on coverage failure).
    eval_expr = get(ENV, "STRATA_CRAP_COV_EXPR", "include(\"test/runtests.jl\"); include(\"test/visual_regression.jl\")")
    cmd = Cmd(`$julia_exe --startup-file=no --pkgimages=no --code-coverage=$tmp_lcov --project=$ROOT -e $eval_expr`; dir = ROOT)
    out = IOBuffer()
    proc = run(pipeline(cmd; stdout = out, stderr = out); wait = false)
    wait(proc)
    if !success(proc)
        rc = proc.exitcode != 0 ? proc.exitcode : (proc.termsignal != 0 ? 128 + proc.termsignal : 1)
        println(stderr, "Coverage test run failed (exit=$rc):")
        println(stderr, String(take!(out)))
        return rc
    end
    return 0
end

function compute_crap(cc::Int, cov::Float64)::Float64
    u = clamp(1.0 - cov, 0.0, 1.0)
    return Float64(cc)^2 * (u^3) + Float64(cc)
end

function _collect_crap_results(targets::Vector{String}, lcov::Dict{String, Dict{Int, Int}})::Vector{MethodCRAP}
    out = MethodCRAP[]
    for rel in targets
        abs_p = abspath(normpath(isabspath(rel) ? rel : joinpath(ROOT, rel)))
        isfile(abs_p) || error("Source file not found: $abs_p")
        rel_norm = relpath(abs_p, ROOT)
        da = get(lcov, _norm_cov_key(abs_p), Dict{Int, Int}())
        for m in extract_methods(abs_p, rel_norm)
            inst = 0
            hits = 0
            for (ln, cnt) in da
                if ln >= m.line && ln <= m.end_line
                    inst += 1
                    cnt > 0 && (hits += 1)
                end
            end
            cov = inst > 0 ? (hits / inst) : 0.0
            push!(out, MethodCRAP(m.layer, m.file, m.line, m.end_line, m.name, m.cc, inst, hits, cov, compute_crap(m.cc, cov)))
        end
    end
    return out
end

function pad_right(s::String, w::Int)::String
    n = length(s)
    return n >= w ? s : s * repeat(" ", w - n)
end

function pad_left(s::String, w::Int)::String
    n = length(s)
    return n >= w ? s : repeat(" ", w - n) * s
end

function main()
    threshold = 30.0
    top_n = 20
    show_all = false
    strict = false
    strict_core = false
    report_only = false
    lcov_paths = String[]
    targets = String[]

    for a in ARGS
        if startswith(a, "--threshold=")
            v = tryparse(Float64, split(a, '='; limit = 2)[2])
            v !== nothing && (threshold = v)
        elseif startswith(a, "--top=")
            v = tryparse(Int, split(a, '='; limit = 2)[2])
            v !== nothing && (top_n = v)
        elseif a == "--all"
            show_all = true
        elseif a == "--strict"
            strict = true
        elseif a == "--strict-core"
            strict_core = true
        elseif a == "--report-only"
            report_only = true
        elseif startswith(a, "--lcov=")
            p = String(split(a, '='; limit = 2)[2])
            isempty(p) && error("Empty --lcov= path")
            push!(lcov_paths, p)
        elseif a == "--help" || a == "-h"
            println("Usage: julia --startup-file=no --project=. scripts/crap_score.jl [--threshold=30] [--top=20] [--all] [--strict|--strict-core|--report-only] [--lcov=file.info ...] [src/file.jl ...]")
            return
        elseif !startswith(a, "-")
            push!(targets, a)
        else
            error("Unknown option: $a")
        end
    end

    if report_only
        strict = false
        strict_core = false
    end

    if isempty(targets)
        src_dir = joinpath(ROOT, "src")
        for f in sort(readdir(src_dir))
            endswith(f, ".jl") || continue
            f == "Strata.jl" && continue
            push!(targets, joinpath("src", f))
        end
    end

    results = MethodCRAP[]
    cov_rc = 0
    if isempty(lcov_paths)
        cov_rc = with_clean_tempdir(; prefix = "strata_crap_") do tmp_dir
            cov_path = joinpath(tmp_dir, "coverage.lcov.info")
            println("Collecting line coverage (pkgimages=no) via test/runtests.jl + test/visual_regression.jl...")
            rc = collect_coverage_lcov(cov_path)
            if rc == 0
                lcov = parse_lcov(cov_path)
                append!(results, _collect_crap_results(targets, lcov))
            end
            return rc
        end
    else
        lcov = parse_lcov(lcov_paths)
        append!(results, _collect_crap_results(targets, lcov))
    end
    cov_rc != 0 && exit(cov_rc)

    sort!(results; by = r -> (-r.crap, -r.cc, r.file, r.line))

    limit = show_all ? length(results) : min(top_n, length(results))
    println("\n=== Strata CRAP Score Report (threshold=$(round(threshold; digits=1)), methods=$(length(results))) ===")
    println(
        pad_right("Layer", 8), " | ",
        pad_right("Location", 30), " | ",
        pad_right("Method", 26), " | ",
        pad_left("CC", 4), " | ",
        pad_left("Cov%", 6), " | ",
        pad_left("CRAP", 7), " | Status"
    )
    println(repeat("-", 104))
    for i in 1:limit
        r = results[i]
        loc = "$(r.file):$(r.line)"
        cov_str = "$(round(r.cov * 100.0; digits=1))%"
        crap_str = "$(round(r.crap; digits=1))"
        status = r.crap > threshold ? "HOTSPOT" : "ok"
        println(
            pad_right(r.layer, 8), " | ",
            pad_right(loc, 30), " | ",
            pad_right(r.name, 26), " | ",
            pad_left(string(r.cc), 4), " | ",
            pad_left(cov_str, 6), " | ",
            pad_left(crap_str, 7), " | ", status
        )
    end

    println("\n--- Layer Summary ---")
    core_violations = MethodCRAP[]
    all_violations = MethodCRAP[]
    for layer in ("Core", "Adapter", "Shell")
        sub = filter(r -> r.layer == layer, results)
        isempty(sub) && continue
        max_crap = maximum(r.crap for r in sub)
        hot = count(r -> r.crap > threshold, sub)
        avg_cov = sum(r.cov for r in sub) / length(sub) * 100.0
        println("  $(pad_right(layer, 8)): methods=$(length(sub)), avg_method_cov=$(round(avg_cov; digits=1))%, max_CRAP=$(round(max_crap; digits=1)), hotspots(>$(round(threshold; digits=1)))=$hot")
    end

    for r in results
        if r.crap > threshold
            push!(all_violations, r)
            r.layer == "Core" && push!(core_violations, r)
        end
    end

    if strict && !isempty(all_violations)
        println(stderr, "\nERROR: $(length(all_violations)) method(s) exceeded CRAP threshold $(threshold).")
        exit(1)
    elseif strict_core && !isempty(core_violations)
        println(stderr, "\nERROR: $(length(core_violations)) Core method(s) exceeded CRAP threshold $(threshold).")
        exit(1)
    end
    return nothing
end

main()
