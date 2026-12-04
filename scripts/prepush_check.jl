# Strictly additive pre-push sanity check for Strata.jl (O8).
#
# This script NEVER replaces or weakens any Strata test or platform gate.
# It only fails early (<1-2s) on cheap, deterministic local checks before
# you spend minutes/hours running ./run.sh test, CI, UIT, or Windows gates.
#
# Checks:
#   1. Julia syntax parse (Meta.parseall) on changed/target .jl files
#   2. Sandboxed Project.toml & test/Project.toml dependency audit (catches
#      missing stdlibs under Pkg.test()'s restricted JULIA_LOAD_PATH)
#   3. Whitespace & hygiene (conflict markers, CRLF, trailing WS, final newline)
#   4. CHANGELOG.md Keep-a-Changelog format check
#   5. Git commit identity / email check (author == committer, valid email)
#   6. High-confidence secret scan (PATs, private keys, API tokens)
#   7. Forbidden scratch/artifact files (rga_export.csv, .env, *.cov, *.lcov, *.ppm, BOX-BUSY*)
#
# Usage:
#   julia --startup-file=no --project=. scripts/prepush_check.jl [options]

using TOML

const CODE_WS_EXTS = Set([".jl", ".sh", ".yml", ".yaml", ".toml", ".py", ".ps1"])
const UNIX_LF_EXTS = Set([".jl", ".sh", ".yml", ".yaml", ".md", ".toml", ".py"])
const TEXT_EXTS = Set([".jl", ".sh", ".yml", ".yaml", ".md", ".toml", ".py", ".ps1"])
const KEEP_A_CHANGELOG_CATS = Set(["Added", "Changed", "Deprecated", "Removed", "Fixed", "Security"])
const PLACEHOLDER_DOMAINS = Set(["example.com", "example.org", "example.net", "localhost", "invalid"])
const BUILTIN_ROOTS = Set(["Base", "Core", "Main"])

const CONFLICT_MARKER_RE = Regex("^(" * "<"^7 * "(?: |\$)|" * "="^7 * "\$|" * ">"^7 * "(?: |\$))")

const SECRET_PATTERNS = Pair{String, Regex}[
    "Private key header" => Regex("-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP )?PRIVATE" * " KEY-----"),
    "GitHub token" => Regex("\\b(?:gh" * "p_|gh" * "o_|gh" * "u_|gh" * "s_|github_" * "pat_)[A-Za-z0-9_]{20,}\\b"),
    "AWS access key" => Regex("\\bAK" * "IA[0-9A-Z]{16}\\b"),
    "API sk- token" => Regex("\\bsk" * "-(?:proj-|ant-)?[A-Za-z0-9_-]{20,}\\b"),
    "Slack token" => Regex("\\bxo" * "x[baprs]-[0-9A-Za-z-]{10,}\\b"),
    "Google API key" => Regex("\\bAI" * "za[0-9A-Za-z_-]{35}\\b"),
]

struct CheckFailure
    check::String
    detail::String
end

function _git_lines(root::String, args::Vector{String})::Tuple{Int, Vector{String}}
    cmd = Cmd(vcat(["git", "-C", root], args))
    out = IOBuffer()
    err = IOBuffer()
    proc = run(pipeline(cmd; stdout = out, stderr = err); wait = false)
    wait(proc)
    lines = String[String(s) for s in split(String(take!(out)), '\n'; keepempty = false)]
    return (proc.exitcode, lines)
end

function _detect_base(root::String, explicit_base::String)::String
    isempty(explicit_base) || return explicit_base
    rc, _ = _git_lines(root, ["rev-parse", "--verify", "--quiet", "origin/master"])
    rc == 0 && return "origin/master"
    rc2, _ = _git_lines(root, ["rev-parse", "--verify", "--quiet", "HEAD~1"])
    rc2 == 0 && return "HEAD~1"
    return ""
end

function _collect_target_files(root::String, base::String, check_all::Bool)::Vector{String}
    if check_all
        rc, tracked = _git_lines(root, ["ls-files"])
        rc == 0 || error("git ls-files failed in $root")
        return sort!(unique(filter(f -> isfile(joinpath(root, f)), tracked)))
    end

    files = Set{String}()
    if !isempty(base)
        rc, diff_base = _git_lines(root, ["diff", "--name-only", "--diff-filter=ACMR", base])
        rc == 0 && union!(files, diff_base)
    end
    for extra_args in (
        ["diff", "--name-only", "--diff-filter=ACMR"],
        ["diff", "--cached", "--name-only", "--diff-filter=ACMR"],
        ["ls-files", "--others", "--exclude-standard"],
    )
        rc, out = _git_lines(root, extra_args)
        rc == 0 && union!(files, out)
    end
    return sort!(collect(filter(f -> isfile(joinpath(root, f)), files)))
end

function _has_parse_error(ex)::Bool
    ex isa Expr || return false
    (ex.head === :error || ex.head === :incomplete) && return true
    for a in ex.args
        _has_parse_error(a) && return true
    end
    return false
end

function check_julia_parse!(failures::Vector{CheckFailure}, root::String, files::Vector{String})
    jl_files = filter(f -> endswith(f, ".jl"), files)
    for rel in jl_files
        p = joinpath(root, rel)
        try
            src = read(p, String)
            ast = Meta.parseall(src; filename = rel)
            if _has_parse_error(ast)
                push!(failures, CheckFailure("julia-parse", "$rel: Meta.parseall reported syntax error/incomplete expression"))
            end
        catch err
            push!(failures, CheckFailure("julia-parse", "$rel: $(sprint(showerror, err))"))
        end
    end
    return length(jl_files)
end

function _extract_import_roots!(roots::Vector{String}, ex)
    ex isa Expr || return
    if ex.head === :using || ex.head === :import
        for arg in ex.args
            _extract_import_arg!(roots, arg)
        end
        return
    end
    for a in ex.args
        _extract_import_roots!(roots, a)
    end
end

function _extract_import_arg!(roots::Vector{String}, arg)
    if arg isa Expr
        if arg.head === :(:) && !isempty(arg.args)
            _extract_import_arg!(roots, arg.args[1])
        elseif arg.head === :(.) && !isempty(arg.args)
            first_sym = arg.args[1]
            # Relative import like `using .Foo` or `using ..Bar` starts with Symbol(".")
            if first_sym == Symbol(".") || first_sym === nothing
                return
            elseif first_sym isa Symbol
                push!(roots, String(first_sym))
            end
        elseif arg.head === :as && !isempty(arg.args)
            _extract_import_arg!(roots, arg.args[1])
        end
    elseif arg isa Symbol
        push!(roots, String(arg))
    end
end

function _load_project_deps(root::String)
    proj_path = joinpath(root, "Project.toml")
    isfile(proj_path) || return ("", Set{String}(), Set{String}())
    proj = TOML.parsefile(proj_path)
    pkg_name = String(get(proj, "name", ""))
    root_deps = Set{String}(String(k) for k in keys(get(proj, "deps", Dict{String, Any}())))
    test_proj_path = joinpath(root, "test", "Project.toml")
    test_deps = Set{String}()
    if isfile(test_proj_path)
        tproj = TOML.parsefile(test_proj_path)
        union!(test_deps, Set{String}(String(k) for k in keys(get(tproj, "deps", Dict{String, Any}()))))
    end
    return (pkg_name, root_deps, test_deps)
end

function check_project_deps!(failures::Vector{CheckFailure}, root::String, files::Vector{String})
    pkg_name, root_deps, test_deps = _load_project_deps(root)
    isempty(pkg_name) && return 0

    src_allowed = union(BUILTIN_ROOTS, root_deps)
    test_allowed = union(BUILTIN_ROOTS, Set([pkg_name]), root_deps, test_deps)

    checked = 0
    for rel in files
        endswith(rel, ".jl") || continue
        is_src = startswith(rel, "src/")
        is_test = startswith(rel, "test/")
        (is_src || is_test) || continue
        checked += 1

        p = joinpath(root, rel)
        ast = try
            Meta.parseall(read(p, String); filename = rel)
        catch
            continue
        end
        roots = String[]
        _extract_import_roots!(roots, ast)
        allowed = is_src ? src_allowed : test_allowed
        target_toml = is_src ? "Project.toml" : "test/Project.toml"
        for mod_name in unique(roots)
            if !(mod_name in allowed)
                push!(
                    failures,
                    CheckFailure(
                        "project-deps",
                        "$rel imports `$mod_name` which is missing from $target_toml [deps] (fails under Pkg.test() JULIA_LOAD_PATH)",
                    ),
                )
            end
        end
    end
    return checked
end

function _ext(rel::String)::String
    _, ext = splitext(rel)
    return lowercase(ext)
end

function check_whitespace!(failures::Vector{CheckFailure}, root::String, files::Vector{String}; check_eof_newline::Bool = true)
    checked = 0
    for rel in files
        ext = _ext(rel)
        ext in TEXT_EXTS || continue
        checked += 1
        p = joinpath(root, rel)
        raw = read(p, String)

        if (ext in UNIX_LF_EXTS) && occursin("\r\n", raw)
            push!(failures, CheckFailure("whitespace", "$rel: contains CRLF (\\r\\n) line endings"))
        end
        if check_eof_newline && !isempty(raw) && !endswith(raw, '\n')
            push!(failures, CheckFailure("whitespace", "$rel: missing trailing newline at EOF"))
        end

        for (idx, line) in enumerate(eachline(IOBuffer(raw)))
            if occursin(CONFLICT_MARKER_RE, line)
                push!(failures, CheckFailure("whitespace", "$rel:$idx: unresolved git conflict marker"))
                break
            end
            if (ext in CODE_WS_EXTS) && (endswith(line, ' ') || endswith(line, '\t'))
                push!(failures, CheckFailure("whitespace", "$rel:$idx: trailing whitespace"))
                break
            end
        end
    end
    return checked
end

function check_changelog!(failures::Vector{CheckFailure}, root::String)
    cl_path = joinpath(root, "CHANGELOG.md")
    isfile(cl_path) || return false
    lines = readlines(cl_path)
    has_title = any(l -> strip(l) == "# Changelog", lines)
    has_title || push!(failures, CheckFailure("changelog", "CHANGELOG.md: missing `# Changelog` header"))

    unreleased_count = 0
    h2_re = r"^## \[(Unreleased|\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)\](?: - (\d{4}-\d{2}-\d{2}))?$"
    for (idx, raw) in enumerate(lines)
        line = rstrip(raw, '\r')
        if startswith(line, "## ")
            m = match(h2_re, line)
            if m === nothing
                push!(failures, CheckFailure("changelog", "CHANGELOG.md:$idx: invalid version heading `$(line)`"))
                continue
            end
            tag = m.captures[1]
            dt = m.captures[2]
            if tag == "Unreleased"
                unreleased_count += 1
                dt !== nothing && push!(failures, CheckFailure("changelog", "CHANGELOG.md:$idx: [Unreleased] must not include a date"))
            elseif dt === nothing
                push!(failures, CheckFailure("changelog", "CHANGELOG.md:$idx: released version [$tag] must include ` - YYYY-MM-DD`"))
            end
        elseif startswith(line, "### ")
            cat = strip(line[5:end])
            if !(cat in KEEP_A_CHANGELOG_CATS)
                push!(failures, CheckFailure("changelog", "CHANGELOG.md:$idx: unknown Keep-a-Changelog category `### $cat`"))
            end
        end
    end
    unreleased_count == 1 || push!(failures, CheckFailure("changelog", "CHANGELOG.md: expected exactly 1 `## [Unreleased]` heading, found $unreleased_count"))
    return true
end

function _valid_email(email::AbstractString)::Bool
    m = match(r"^[^@\s]+@([^@\s]+\.[^@\s]+)$", email)
    m === nothing && return false
    dom = lowercase(m.captures[1])
    return !(dom in PLACEHOLDER_DOMAINS)
end

function _project_author_email(root::String)::String
    proj_path = joinpath(root, "Project.toml")
    isfile(proj_path) || return ""
    proj = TOML.parsefile(proj_path)
    authors = get(proj, "authors", Any[])
    isempty(authors) && return ""
    m = match(r"<([^>]+)>", String(authors[1]))
    return m === nothing ? "" : strip(m.captures[1])
end

function check_identity!(
    failures::Vector{CheckFailure},
    root::String,
    base::String,
    expected_email::AbstractString,
    allow_mixed_committer::Bool,
)
    # Check explicit Git identity env vars if present in the shell
    for env_key in ("GIT_AUTHOR_EMAIL", "GIT_COMMITTER_EMAIL")
        val = strip(get(ENV, env_key, ""))
        if !isempty(val)
            _valid_email(val) || push!(failures, CheckFailure("identity", "$env_key=$(repr(val)) is invalid or uses a placeholder domain"))
            if !isempty(expected_email) && val != expected_email
                push!(failures, CheckFailure("identity", "$env_key=$(repr(val)) does not match expected $(repr(expected_email))"))
            end
        end
    end

    rc_head, _ = _git_lines(root, ["rev-parse", "--verify", "--quiet", "HEAD"])
    rc_head == 0 || return 0

    log_args = isempty(base) ?
        ["log", "-n", "20", "--format=%H\t%an\t%ae\t%cn\t%ce"] :
        ["log", "$(base)..HEAD", "--format=%H\t%an\t%ae\t%cn\t%ce"]
    rc, rows = _git_lines(root, log_args)
    rc == 0 || error("git log failed in $root")

    for row in rows
        parts = split(row, '\t')
        length(parts) == 5 || continue
        sha, an, ae, cn, ce = parts
        short_sha = first(sha, min(7, length(sha)))
        isempty(strip(an)) && push!(failures, CheckFailure("identity", "commit $short_sha has empty author name"))
        isempty(strip(cn)) && push!(failures, CheckFailure("identity", "commit $short_sha has empty committer name"))
        _valid_email(ae) || push!(failures, CheckFailure("identity", "commit $short_sha has invalid author email $(repr(ae))"))
        _valid_email(ce) || push!(failures, CheckFailure("identity", "commit $short_sha has invalid committer email $(repr(ce))"))
        if !allow_mixed_committer && ae != ce
            push!(failures, CheckFailure("identity", "commit $short_sha has author email $(repr(ae)) != committer email $(repr(ce))"))
        end
        if !isempty(expected_email) && (ae != expected_email || ce != expected_email)
            push!(failures, CheckFailure("identity", "commit $short_sha email ($ae / $ce) != expected $(repr(expected_email))"))
        end
    end
    return length(rows)
end

function check_secrets!(failures::Vector{CheckFailure}, root::String, files::Vector{String})
    checked = 0
    for rel in files
        (_ext(rel) in TEXT_EXTS) || continue
        checked += 1
        p = joinpath(root, rel)
        for (idx, line) in enumerate(eachline(p))
            occursin("prepush:allow-secret", line) && continue
            for (label, re) in SECRET_PATTERNS
                if occursin(re, line)
                    push!(failures, CheckFailure("secrets", "$rel:$idx: matched $label"))
                end
            end
        end
    end
    return checked
end

function check_forbidden_artifacts!(failures::Vector{CheckFailure}, root::String)
    tracked_or_staged = Set{String}()
    for args in (["ls-files"], ["diff", "--cached", "--name-only"])
        rc, rows = _git_lines(root, args)
        rc == 0 && union!(tracked_or_staged, rows)
    end
    _, untracked = _git_lines(root, ["ls-files", "--others", "--exclude-standard"])
    all_present = union(tracked_or_staged, Set(untracked))

    for rel in sort!(collect(all_present))
        base = basename(rel)
        if base == "rga_export.csv"
            push!(failures, CheckFailure("artifacts", "$rel: forbidden scratch export rga_export.csv present in repo"))
        end
    end
    for rel in sort!(collect(tracked_or_staged))
        base = basename(rel)
        if base == ".env" || endswith(base, ".cov") || endswith(base, ".lcov") || endswith(base, ".ppm") || startswith(base, "BOX-BUSY")
            push!(failures, CheckFailure("artifacts", "$rel: forbidden scratch/artifact file tracked or staged"))
        end
    end
end

function print_usage()
    println("""
    Usage: julia --startup-file=no --project=. scripts/prepush_check.jl [options]

    Strictly additive pre-push sanity check (does NOT replace ./run.sh test or platform gates).

    Options:
      --root=<dir>              Repository root (default: parent of scripts/)
      --base=<ref>              Base git ref for changed files & commit range (default: origin/master)
      --all                     Check all tracked files instead of only changed/untracked files
      --expected-email=<email>  Require author & committer email to match <email>
      --check-project-author    Derive --expected-email from Project.toml authors
      --allow-mixed-committer   Do not fail when author email != committer email
      -h, --help                Show this help
    """)
end

function main()
    root = normpath(joinpath(@__DIR__, ".."))
    explicit_base = ""
    check_all = false
    expected_email = String(strip(get(ENV, "STRATA_PREPUSH_EMAIL", "")))
    check_project_author = false
    allow_mixed_committer = false

    for a in ARGS
        if startswith(a, "--root=")
            root = abspath(String(split(a, '='; limit = 2)[2]))
        elseif startswith(a, "--base=")
            explicit_base = String(split(a, '='; limit = 2)[2])
        elseif a == "--all"
            check_all = true
        elseif startswith(a, "--expected-email=")
            expected_email = String(strip(String(split(a, '='; limit = 2)[2])))
        elseif a == "--check-project-author"
            check_project_author = true
        elseif a == "--allow-mixed-committer"
            allow_mixed_committer = true
        elseif a == "-h" || a == "--help"
            print_usage()
            return 0
        else
            error("Unknown option: $a")
        end
    end

    if check_project_author && isempty(expected_email)
        expected_email = _project_author_email(root)
    end

    base = _detect_base(root, explicit_base)
    files = _collect_target_files(root, base, check_all)

    println("=== Strata Additive Pre-Push Check (does NOT replace ./run.sh test or platform gates) ===")
    println("root=$(root)  base=$(isempty(base) ? "<none>" : base)  files=$(length(files))")

    failures = CheckFailure[]
    n_parse = check_julia_parse!(failures, root, files)
    n_deps = check_project_deps!(failures, root, files)
    n_ws = check_whitespace!(failures, root, files; check_eof_newline = !check_all)
    cl_ok = check_changelog!(failures, root)
    n_commits = check_identity!(failures, root, base, expected_email, allow_mixed_committer)
    n_sec = check_secrets!(failures, root, files)
    check_forbidden_artifacts!(failures, root)

    println("Checked: julia-parse=$n_parse, project-deps=$n_deps, whitespace=$n_ws, changelog=$cl_ok, commits=$n_commits, secrets=$n_sec, artifacts=ok")
    if isempty(failures)
        println("[PASS] All additive pre-push checks passed.")
        return 0
    end

    println("[FAIL] $(length(failures)) issue(s) found:")
    for f in failures
        println("  - [$(f.check)] $(f.detail)")
    end
    return 1
end

exit(main())
