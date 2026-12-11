# Scoped, zero-dependency AST mutation tester for Strata pure-logic modules.
#
# Runs mutants strictly inside isolated temporary copies of the repository so
# the real working tree is NEVER modified or left dirty on interrupt.
#
# Usage:
#   julia --startup-file=no --project=. tools/mutate/mutate.jl <src/file.jl> [options]
#
# Options:
#   --func=<substr>      Scope mutations to methods whose name matches <substr>
#   --test=<file>        Test entrypoint relative to repo root (default: test/runtests.jl)
#   --log-dir=<dir>      Optional directory to save per-mutant stdout/stderr logs
#   --max-mutants=<int>  Cap number of mutants executed (0 = all)
#   --jobs=<int>         Parallel worker processes (default: min(4, CPU_THREADS))
#   --timeout=<sec>      Per-mutant timeout in seconds (default: 30.0)
#   --min-score=<pct>    Exit non-zero if mutation score < <pct> (default: 0.0)
#   --list               Print candidate mutation sites and exit without executing
#   --allow-driver       Allow mutating platform/GPU driver files (sdl.jl, gl_backend.jl)

const ROOT = normpath(joinpath(@__DIR__, "..", ".."))
include(joinpath(ROOT, "scripts", "trim_build_helper.jl"))
const DRIVER_FILES = Set(["sdl.jl", "gl_backend.jl"])

struct FuncSpan
    name::String
    def_line::Int
    body_start::Int
    end_line::Int
end

struct Mutant
    id::Int
    func_name::String
    line::Int
    orig_op::String
    mut_op::String
    orig_line::String
    mut_line::String
    source::String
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

function unwrap_func_expr(ex)
    cur = ex
    while cur isa Expr
        if cur.head === :function
            return cur
        elseif cur.head === :(=) && length(cur.args) >= 2 && is_func_sig(cur.args[1])
            return cur
        elseif cur.head === :macrocall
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

function first_line_in_expr(ex, fallback::Int)::Int
    if ex isa LineNumberNode
        return ex.line
    elseif ex isa Expr
        for a in ex.args
            a isa LineNumberNode && return a.line
        end
        for a in ex.args
            ln = first_line_in_expr(a, -1)
            ln > 0 && return ln
        end
    end
    return fallback
end

function extract_func_spans(src::String, abs_path::String)::Vector{FuncSpan}
    lines = split(src, '\n'; keepempty = true)
    total_lines = length(lines)
    ex = Meta.parseall(src; filename = abs_path)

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

    spans = FuncSpan[]
    for idx in 1:length(items)
        start_ln, stmt = items[idx]
        end_ln = idx < length(items) ? max(start_ln, items[idx + 1][1] - 1) : total_lines
        fn = unwrap_func_expr(stmt)
        fn === nothing && continue

        name = sig_name(fn.args[1])
        body = fn.args[2]
        body_start = first_line_in_expr(body, start_ln)
        if fn.head === :function
            # Multi-line signature: body starts after the header line(s)
            body_start = max(body_start, start_ln + 1)
        end
        push!(spans, FuncSpan(name, start_ln, body_start, end_ln))
    end
    return spans
end

"""Compute per-line code masks skipping `\"\"\"...\"\"\"` docstrings, `#=...=#`, `#...`, and literals."""
function line_is_doc_or_comment(lines::Vector{SubString{String}})::Vector{Bool}
    n = length(lines)
    skip = falses(n)
    in_doc = false
    block_depth = 0

    for idx in 1:n
        ln = String(lines[idx])
        if in_doc
            skip[idx] = true
            if occursin("\"\"\"", ln)
                # Count occurrences to handle closing on this line
                pos = 1
                while true
                    r = findnext("\"\"\"", ln, pos)
                    r === nothing && break
                    in_doc = !in_doc
                    pos = last(r) + 1
                end
            end
            continue
        end
        if block_depth > 0
            skip[idx] = true
            pos = 1
            while pos <= lastindex(ln)
                if pos < lastindex(ln) && ln[pos] == '#' && ln[nextind(ln, pos)] == '='
                    block_depth += 1
                    pos = nextind(ln, pos, 2)
                elseif pos < lastindex(ln) && ln[pos] == '=' && ln[nextind(ln, pos)] == '#'
                    block_depth -= 1
                    pos = nextind(ln, pos, 2)
                    block_depth == 0 && break
                else
                    pos = nextind(ln, pos)
                end
            end
            continue
        end
        s = lstrip(ln)
        if startswith(s, "\"\"\"")
            skip[idx] = true
            # Check if docstring closes on same line
            pos = firstindex(ln)
            cnt = 0
            while true
                r = findnext("\"\"\"", ln, pos)
                r === nothing && break
                cnt += 1
                pos = last(r) + 1
            end
            if isodd(cnt)
                in_doc = true
            end
        elseif startswith(s, "#=")
            skip[idx] = true
            block_depth = 1
            if occursin("=#", ln)
                block_depth = 0
            end
        elseif isempty(s) || startswith(s, '#')
            skip[idx] = true
        end
    end
    return skip
end

function is_ident_char(c::Char)::Bool
    return isletter(c) || isdigit(c) || c == '_' || c == '!'
end

function code_prefix_and_string_mask(line::String)
    n = lastindex(line)
    i = firstindex(line)
    in_str = false
    in_char = false
    code_end = n
    in_lit = Dict{Int, Bool}()

    while i <= n
        c = line[i]
        if in_str
            in_lit[i] = true
            if c == '\\' && i < n
                ni = nextind(line, i)
                in_lit[ni] = true
                i = nextind(line, ni)
                continue
            elseif c == '"'
                in_str = false
            end
            i = nextind(line, i)
            continue
        elseif in_char
            in_lit[i] = true
            if c == '\\' && i < n
                ni = nextind(line, i)
                in_lit[ni] = true
                i = nextind(line, ni)
                continue
            elseif c == '\''
                in_char = false
            end
            i = nextind(line, i)
            continue
        end

        in_lit[i] = false
        if c == '#'
            code_end = prevind(line, i)
            break
        elseif c == '"'
            in_str = true
            in_lit[i] = true
        elseif c == '\''
            # Distinguish char literal from transpose `'` (preceded by ident/)]})
            prev_ch = i > firstindex(line) ? line[prevind(line, i)] : ' '
            if !(is_ident_char(prev_ch) || prev_ch in (')', ']', '}'))
                in_char = true
                in_lit[i] = true
            end
        end
        i = nextind(line, i)
    end
    return code_end, in_lit
end

const SKIP_3 = ("===", "!==", "<<=", ">>=", ">>>", "...", ":::")
const MUTATE_2 = (
    ("<=", "<"),
    (">=", ">"),
    ("==", "!="),
    ("!=", "=="),
    ("&&", "||"),
    ("||", "&&"),
)
const SKIP_2 = ("=>", "<:", ">:", "::", "<<", ">>", "->", "+=", "-=", "*=", "/=", "|=", "&=", "|>", "<|", ".=", ".<", ".>")

function find_line_mutations(line::String)::Vector{Tuple{String, String, String}}
    muts = Tuple{String, String, String}[]
    code_end, in_lit = code_prefix_and_string_mask(line)
    code_end < firstindex(line) && return muts

    i = firstindex(line)
    while i <= code_end
        if get(in_lit, i, false)
            i = nextind(line, i)
            continue
        end

        matched = false
        rem_str = SubString(line, i, code_end)

        for tok in SKIP_3
            if startswith(rem_str, tok)
                i = nextind(line, i, 3)
                matched = true
                break
            end
        end
        matched && continue

        for (orig, rep) in MUTATE_2
            if startswith(rem_str, orig)
                after = nextind(line, i, 2)
                new_line = (i > firstindex(line) ? line[firstindex(line):prevind(line, i)] : "") *
                           rep *
                           (after <= lastindex(line) ? line[after:end] : "")
                push!(muts, (orig, rep, new_line))
                i = after
                matched = true
                break
            end
        end
        matched && continue

        for tok in SKIP_2
            if startswith(rem_str, tok)
                i = nextind(line, i, 2)
                matched = true
                break
            end
        end
        matched && continue

        c = line[i]
        if c == '<' || c == '>'
            rep = c == '<' ? "<=" : ">="
            after = nextind(line, i)
            # Guard against standalone `<` / `>` inside symbols or unmatched contexts
            prev_ch = i > firstindex(line) ? line[prevind(line, i)] : ' '
            if !(prev_ch in (':', '.', '='))
                new_line = (i > firstindex(line) ? line[firstindex(line):prevind(line, i)] : "") *
                           rep *
                           (after <= lastindex(line) ? line[after:end] : "")
                push!(muts, (string(c), rep, new_line))
            end
            i = after
            continue
        elseif startswith(rem_str, " + ") || startswith(rem_str, " - ")
            orig = startswith(rem_str, " + ") ? " + " : " - "
            rep = orig == " + " ? " - " : " + "
            after = nextind(line, i, 3)
            new_line = (i > firstindex(line) ? line[firstindex(line):prevind(line, i)] : "") *
                       rep *
                       (after <= lastindex(line) ? line[after:end] : "")
            push!(muts, (orig, rep, new_line))
            i = after
            continue
        elseif startswith(rem_str, "true") || startswith(rem_str, "false")
            word = startswith(rem_str, "true") ? "true" : "false"
            rep = word == "true" ? "false" : "true"
            wlen = length(word)
            after = nextind(line, i, wlen)
            prev_ok = (i == firstindex(line)) || !is_ident_char(line[prevind(line, i)])
            next_ok = (after > code_end) || !is_ident_char(line[after])
            if prev_ok && next_ok
                new_line = (i > firstindex(line) ? line[firstindex(line):prevind(line, i)] : "") *
                           rep *
                           (after <= lastindex(line) ? line[after:end] : "")
                push!(muts, (word, rep, new_line))
                i = after
                continue
            end
        end

        i = nextind(line, i)
    end
    return muts
end

function generate_mutants(abs_path::String, func_filter::String)::Vector{Mutant}
    src = read(abs_path, String)
    lines = split(src, '\n'; keepempty = true)
    spans = extract_func_spans(src, abs_path)
    doc_skip = line_is_doc_or_comment(lines)

    if !isempty(func_filter)
        spans = filter(s -> occursin(func_filter, s.name), spans)
    end

    mutants = Mutant[]
    next_id = 1
    seen_lines = Set{Int}()

    for sp in spans
        for ln in sp.body_start:sp.end_line
            ln in seen_lines && continue
            (ln < 1 || ln > length(lines)) && continue
            doc_skip[ln] && continue

            orig_line = String(lines[ln])
            for (orig_op, mut_op, mut_line) in find_line_mutations(orig_line)
                new_lines = copy(lines)
                new_lines[ln] = SubString(mut_line)
                cand_src = join(new_lines, '\n')
                parsed = Meta.parseall(cand_src; filename = abs_path)
                # Ensure candidate parses cleanly with no Meta.ParseError / :incomplete
                if parsed isa Expr && parsed.head === :error
                    continue
                end
                if _has_parse_error(parsed)
                    continue
                end
                push!(mutants, Mutant(next_id, sp.name, ln, orig_op, mut_op, orig_line, mut_line, cand_src))
                next_id += 1
            end
            push!(seen_lines, ln)
        end
    end
    return mutants
end

function _has_parse_error(ex)::Bool
    ex isa Expr || return false
    (ex.head === :error || ex.head === :incomplete) && return true
    for a in ex.args
        _has_parse_error(a) && return true
    end
    return false
end

struct MutateConfig
    target_arg::String
    func_filter::String
    test_file::String
    log_dir::String
    max_mutants::Int
    jobs::Int
    timeout_sec::Float64
    min_score::Float64
    list_only::Bool
    allow_driver::Bool
    show_help::Bool
end

const DEFAULT_TEST_FILE = joinpath("test", "runtests.jl")
const ANSI_ESCAPE_RE = r"\e\[[0-9;]*[A-Za-z]"

strip_ansi(s::AbstractString)::String = replace(String(s), ANSI_ESCAPE_RE => "")

"""
Classify a mutant test run from exit code, timeout flag, and captured stdout/stderr.

Only a deterministic `"Test Failed at ..."` assertion with a `"Test Summary:"`
counts as `:KILLED`. Exceptions (`Error During Test` without a `Test Failed`
assert, `LoadError`, crashes) classify as `:ERROR`, and timeouts classify as
`:TIMEOUT`. Neither `:ERROR` nor `:TIMEOUT` counts as a kill.
"""
function classify_mutant_output(rc::Int, timed_out::Bool, output::AbstractString)::Symbol
    timed_out && return :TIMEOUT
    clean = strip_ansi(output)
    has_test_failed = occursin(r"(?:^|\s)Test Failed at "m, clean)
    has_error_during = occursin(r"(?:^|\s)Error During Test at "m, clean)
    has_summary = occursin("Test Summary:", clean)
    if rc == 0
        return (!has_test_failed && !has_error_during) ? :SURVIVED : :ERROR
    end
    if has_test_failed && has_summary
        return :KILLED
    end
    return :ERROR
end

function compute_mutation_score(outcomes::AbstractVector{Symbol})::Float64
    total = length(outcomes)
    total == 0 && return 100.0
    killed = count(==(:KILLED), outcomes)
    return killed / total * 100.0
end

function parse_mutate_args(args::AbstractVector{<:AbstractString};
                           default_jobs::Int = min(4, max(Sys.CPU_THREADS, 1)))::MutateConfig
    target_arg = ""
    func_filter = ""
    test_file = DEFAULT_TEST_FILE
    log_dir = ""
    max_mutants = 0
    jobs = default_jobs
    timeout_sec = 30.0
    min_score = 0.0
    list_only = false
    allow_driver = false
    show_help = false

    for a_raw in args
        a = String(a_raw)
        if startswith(a, "--func=")
            func_filter = String(split(a, '='; limit = 2)[2])
        elseif startswith(a, "--test=")
            val = strip(String(split(a, '='; limit = 2)[2]))
            isempty(val) && error("--test= requires a non-empty path")
            test_file = val
        elseif startswith(a, "--log-dir=")
            val = strip(String(split(a, '='; limit = 2)[2]))
            isempty(val) && error("--log-dir= requires a non-empty path")
            log_dir = val
        elseif startswith(a, "--max-mutants=")
            v = tryparse(Int, split(a, '='; limit = 2)[2])
            v !== nothing && (max_mutants = v)
        elseif startswith(a, "--jobs=")
            v = tryparse(Int, split(a, '='; limit = 2)[2])
            v !== nothing && v >= 1 && (jobs = v)
        elseif startswith(a, "--timeout=")
            v = tryparse(Float64, split(a, '='; limit = 2)[2])
            v !== nothing && v > 0.0 && (timeout_sec = v)
        elseif startswith(a, "--min-score=")
            v = tryparse(Float64, split(a, '='; limit = 2)[2])
            v !== nothing && (min_score = v)
        elseif a == "--list"
            list_only = true
        elseif a == "--allow-driver"
            allow_driver = true
        elseif a == "--help" || a == "-h"
            show_help = true
        elseif !startswith(a, "-") && isempty(target_arg)
            target_arg = a
        else
            error("Unexpected argument: $a")
        end
    end

    return MutateConfig(
        target_arg,
        func_filter,
        test_file,
        log_dir,
        max_mutants,
        jobs,
        timeout_sec,
        min_score,
        list_only,
        allow_driver,
        show_help,
    )
end

function _is_relpath_inside_root(rel::AbstractString)::Bool
    s = String(rel)
    isempty(s) && return false
    isabspath(s) && return false
    !isempty(first(splitdrive(s))) && return false
    s == ".." && return false
    startswith(s, ".." * Base.Filesystem.path_separator) && return false
    return true
end

function resolve_test_relpath(test_arg::AbstractString, root::AbstractString = ROOT)::String
    abs_root = abspath(normpath(String(root)))
    abs_test = abspath(normpath(isabspath(test_arg) ? String(test_arg) : joinpath(abs_root, String(test_arg))))
    isfile(abs_test) || error("Test file not found: $abs_test")
    real_root = isdir(abs_root) ? realpath(abs_root) : abs_root
    real_test = realpath(abs_test)
    rel = relpath(real_test, real_root)
    _is_relpath_inside_root(rel) ||
        error("Test file must reside inside repository root: $test_arg")
    return rel
end

function create_isolated_workspace(tmp_dir::String)::Nothing
    cp(joinpath(ROOT, "Project.toml"), joinpath(tmp_dir, "Project.toml"); force = true)
    cp(joinpath(ROOT, "src"), joinpath(tmp_dir, "src"); force = true)
    cp(joinpath(ROOT, "test"), joinpath(tmp_dir, "test"); force = true)
    for opt_dir in ("examples", "scripts")
        src_p = joinpath(ROOT, opt_dir)
        isdir(src_p) && cp(src_p, joinpath(tmp_dir, opt_dir); force = true)
    end
    for opt_file in ("run.sh", "run.ps1")
        src_p = joinpath(ROOT, opt_file)
        isfile(src_p) && cp(src_p, joinpath(tmp_dir, opt_file); force = true)
    end
    docs_root = joinpath(ROOT, "docs")
    if isdir(docs_root)
        mkpath(joinpath(tmp_dir, "docs"))
        for sub in ("src", "specs")
            sp = joinpath(docs_root, sub)
            isdir(sp) && cp(sp, joinpath(tmp_dir, "docs", sub); force = true)
        end
    end
    return nothing
end

function run_unit_suite_in(workdir::String, timeout_sec::Float64;
                           test_rel::String = DEFAULT_TEST_FILE,
                           log_path::String = "")::Tuple{Symbol, String}
    julia_exe = first(Base.julia_cmd().exec)
    test_entry = joinpath(workdir, test_rel)
    cmd = Cmd(`$julia_exe --startup-file=no --compiled-modules=no --project=$workdir $test_entry`; dir = workdir)
    own_log = isempty(log_path)
    out_file = own_log ? joinpath(workdir, ".strata_mut_run.log") : log_path
    proc = open(out_file, "w") do io
        run(pipeline(cmd; stdout = io, stderr = io); wait = false)
    end
    deadline = time() + timeout_sec
    timed_out = false
    while process_running(proc)
        if time() >= deadline
            timed_out = true
            try
                kill(proc, Base.SIGKILL)
            catch
            end
            wait(proc)
            break
        end
        sleep(0.05)
    end
    !timed_out && wait(proc)
    output = isfile(out_file) ? read(out_file, String) : ""
    own_log && rm(out_file; force = true)
    rc = timed_out ? -1 : (proc.exitcode != 0 ? Int(proc.exitcode) : (proc.termsignal != 0 ? 128 + Int(proc.termsignal) : 0))
    return classify_mutant_output(rc, timed_out, output), output
end

function main(args::AbstractVector{<:AbstractString} = ARGS)
    cfg = parse_mutate_args(args)
    if cfg.show_help
        println("Usage: julia --startup-file=no --project=. tools/mutate/mutate.jl <src/file.jl> [--func=substr] [--test=test/runtests.jl] [--log-dir=DIR] [--max-mutants=N] [--jobs=4] [--timeout=30] [--min-score=0] [--list] [--allow-driver]")
        return
    end

    if isempty(cfg.target_arg)
        println(stderr, "ERROR: target source file required (e.g. ./run.sh mutate src/drawlist.jl --func=hit_test)")
        exit(2)
    end

    abs_target = abspath(normpath(isabspath(cfg.target_arg) ? cfg.target_arg : joinpath(ROOT, cfg.target_arg)))
    isfile(abs_target) || error("Target file not found: $abs_target")
    rel_target = relpath(abs_target, ROOT)
    startswith(rel_target, "src" * Base.Filesystem.path_separator) || error("Target must reside under src/: $rel_target")

    if basename(abs_target) in DRIVER_FILES && !cfg.allow_driver
        println(stderr, "ERROR: Refusing to mutate platform/GPU driver '$rel_target' without --allow-driver (unit-suite guardrail).")
        exit(2)
    end

    test_rel = resolve_test_relpath(cfg.test_file, ROOT)
    !isempty(cfg.log_dir) && mkpath(cfg.log_dir)

    mutants = generate_mutants(abs_target, cfg.func_filter)
    if cfg.max_mutants > 0 && length(mutants) > cfg.max_mutants
        mutants = mutants[1:cfg.max_mutants]
    end

    println("=== Strata Scoped Mutator ===")
    println("  target : $rel_target" * (isempty(cfg.func_filter) ? "" : " (func ~ '$(cfg.func_filter)')"))
    println("  test   : $test_rel")
    println("  mutants: $(length(mutants))")

    if cfg.list_only
        for m in mutants
            println("  [M$(lpad(m.id, 3, '0'))] $(rel_target):$(m.line) ($(m.func_name)): `$(strip(m.orig_op))` -> `$(strip(m.mut_op))` | $(strip(m.orig_line))")
        end
        return
    end

    if isempty(mutants)
        println("No candidate mutants matched; nothing to execute.")
        return
    end

    t0 = time()
    # Baseline pre-flight in isolated tempdir
    base_ok = with_clean_tempdir(; prefix = "strata_mut_") do base_tmp
        create_isolated_workspace(base_tmp)
        print("Running baseline pre-flight in isolated workspace... ")
        flush(stdout)
        base_log = isempty(cfg.log_dir) ? "" : joinpath(cfg.log_dir, "baseline.log")
        base_status, _ = run_unit_suite_in(base_tmp, max(cfg.timeout_sec, 60.0);
                                           test_rel = test_rel, log_path = base_log)
        if base_status != :SURVIVED
            println("FAILED ($base_status)")
            println(stderr, "ERROR: Baseline test suite failed before mutation; aborting.")
            return false
        end
        println("PASS")
        return true
    end
    base_ok || exit(1)

    n_workers = min(cfg.jobs, length(mutants))
    outcomes = Vector{Symbol}(undef, length(mutants))
    ch = Channel{Int}(length(mutants))
    for i in 1:length(mutants)
        put!(ch, i)
    end
    close(ch)

    print_lock = ReentrantLock()
    @sync for _ in 1:n_workers
        @async begin
            with_clean_tempdir(; prefix = "strata_mut_") do wtmp
                create_isolated_workspace(wtmp)
                w_target = joinpath(wtmp, rel_target)
                for idx in ch
                    m = mutants[idx]
                    write(w_target, m.source)
                    mut_log = isempty(cfg.log_dir) ? "" : joinpath(cfg.log_dir, "M$(lpad(m.id, 3, '0')).log")
                    res, _ = run_unit_suite_in(wtmp, cfg.timeout_sec; test_rel = test_rel, log_path = mut_log)
                    outcomes[idx] = res
                    lock(print_lock) do
                        tag = res == :KILLED ? "KILLED  " :
                              res == :ERROR ? "ERROR   " :
                              res == :TIMEOUT ? "TIMEOUT " : "SURVIVED"
                        println("  [$tag] M$(lpad(m.id, 3, '0')) $(rel_target):$(m.line) ($(m.func_name)) `$(strip(m.orig_op))` -> `$(strip(m.mut_op))`")
                    end
                end
            end
        end
    end

    elapsed = round(time() - t0; digits = 2)
    killed = count(==(:KILLED), outcomes)
    errored_idxs = findall(==(:ERROR), outcomes)
    errored = length(errored_idxs)
    timed_out = count(==(:TIMEOUT), outcomes)
    survived_idxs = findall(==(:SURVIVED), outcomes)
    survived = length(survived_idxs)
    total = length(mutants)
    score = compute_mutation_score(outcomes)

    println("\n=== Mutation Summary ($rel_target) ===")
    println("  Total   : $total")
    println("  Killed  : $killed")
    println("  Error   : $errored (NOT counted as kills)")
    println("  Timeout : $timed_out (NOT counted as kills)")
    println("  Survived: $survived")
    println("  Score   : $(round(score; digits=1))% ($(elapsed)s, jobs=$n_workers)")

    if !isempty(errored_idxs)
        println("\n--- Errored Mutants (not kills; add a Test Failed assert) ---")
        for idx in errored_idxs
            m = mutants[idx]
            println("  $(rel_target):$(m.line) ($(m.func_name)): `$(strip(m.orig_op))` -> `$(strip(m.mut_op))`")
            println("    - $(strip(m.orig_line))")
            println("    + $(strip(m.mut_line))")
        end
    end

    if !isempty(survived_idxs)
        println("\n--- Surviving Mutants ---")
        for idx in survived_idxs
            m = mutants[idx]
            println("  $(rel_target):$(m.line) ($(m.func_name)): `$(strip(m.orig_op))` -> `$(strip(m.mut_op))`")
            println("    - $(strip(m.orig_line))")
            println("    + $(strip(m.mut_line))")
        end
    end

    if score + 1e-9 < cfg.min_score
        println(stderr, "\nERROR: Mutation score $(round(score; digits=1))% is below --min-score=$(cfg.min_score)%.")
        exit(1)
    end
    return nothing
end

if abspath(PROGRAM_FILE) == abspath(@__FILE__)
    main()
end
