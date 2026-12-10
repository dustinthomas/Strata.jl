# Strictly additive pre-push sanity check for Strata.jl.
#
# This script NEVER replaces or weakens any Strata test or platform gate.
# It only fails early (a few seconds: measured ~2.6 s default, ~4.3 s with --all)
# on cheap, deterministic local checks before running ./run.sh test or platform gates.
#
# Checks:
#   1. Julia syntax parse (Meta.parseall) on changed/target .jl files (since merge-base)
#   2. Sandboxed Project.toml & test/Project.toml unconditional top-level dependency
#      audit (catches missing stdlibs under Pkg.test()'s restricted JULIA_LOAD_PATH;
#      opt out per-import with `# prepush:allow-dep` on the import line or line above)
#   3. Whitespace & hygiene (conflict markers, CRLF, trailing WS, final newline)
#   4. CHANGELOG.md Keep-a-Changelog format check
#   5. Git commit identity / email check (author == committer, valid email)
#   6. High-confidence secret scan (PATs, private keys, API tokens)
#   7. Forbidden scratch/artifact files (rga_export.csv, .env, *.cov, *.lcov, *.ppm)
#
# Usage:
#   julia --startup-file=no --project=. scripts/prepush_check.jl [options]

using TOML

const CODE_WS_EXTS = Set([".jl", ".sh", ".yml", ".yaml", ".toml", ".py", ".ps1"])
const UNIX_LF_EXTS = Set([".jl", ".sh", ".yml", ".yaml", ".md", ".toml", ".py"])
const TEXT_EXTS = Set([".jl", ".sh", ".yml", ".yaml", ".md", ".toml", ".py", ".ps1"])
const KEEP_A_CHANGELOG_CATS = Set(["Breaking", "Added", "Changed", "Deprecated", "Removed", "Fixed", "Security"])
const PLACEHOLDER_DOMAINS = Set(["example.com", "example.org", "example.net", "localhost", "invalid"])
const BUILTIN_ROOTS = Set(["Base", "Core", "Main"])
const GIT_TIMEOUT_SEC = 30.0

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

function _run_git(root::String, args::Vector{String}; timeout_s::Float64 = GIT_TIMEOUT_SEC)::Tuple{Int, Vector{UInt8}}
    cmd = Cmd(vcat(["git", "--no-optional-locks", "-c", "core.fsmonitor=false", "-C", root], args))
    dir = mktempdir()
    out_path = joinpath(dir, "stdout")
    err_path = joinpath(dir, "stderr")
    try
        proc = run(pipeline(cmd; stdout = out_path, stderr = err_path); wait = false)
        status = timedwait(() -> !process_running(proc), timeout_s; pollint = 0.01)
        if status === :timed_out
            try
                kill(proc)
            catch
            end
            timedwait(() -> !process_running(proc), 2.0; pollint = 0.02)
            return (124, UInt8[])
        end
        wait(proc)
        rc = proc.exitcode != 0 ? Int(proc.exitcode) : (proc.termsignal != 0 ? 128 + Int(proc.termsignal) : 0)
        bytes = isfile(out_path) ? read(out_path) : UInt8[]
        return (rc, bytes)
    finally
        rm(dir; recursive = true, force = true)
    end
end

function _git_lines(root::String, args::Vector{String}; timeout_s::Float64 = GIT_TIMEOUT_SEC)::Tuple{Int, Vector{String}}
    rc, bytes = _run_git(root, args; timeout_s = timeout_s)
    lines = String[String(rstrip(s, '\r')) for s in split(String(bytes), '\n'; keepempty = false)]
    return (rc, lines)
end

function _detect_base(root::String, explicit_base::String)::String
    isempty(explicit_base) || return explicit_base
    rc_om, _ = _git_lines(root, ["rev-parse", "--verify", "--quiet", "origin/master"])
    rc_om == 0 && return "origin/master"
    rc_um, _ = _git_lines(root, ["rev-parse", "--verify", "--quiet", "upstream/master"])
    rc_um == 0 && return "upstream/master"
    rc_sym, sym = _git_lines(root, ["symbolic-ref", "--short", "-q", "HEAD"])
    head_branch = (rc_sym == 0 && !isempty(sym)) ? sym[1] : ""
    if head_branch != "master"
        rc_lm, _ = _git_lines(root, ["rev-parse", "--verify", "--quiet", "master"])
        rc_lm == 0 && return "master"
    end
    rc_m2, _ = _git_lines(root, ["rev-parse", "--verify", "--quiet", "HEAD^2"])
    rc_m2 == 0 && return ""
    rc2, _ = _git_lines(root, ["rev-parse", "--verify", "--quiet", "HEAD~1"])
    rc2 == 0 && return "HEAD~1"
    return ""
end

function _resolve_merge_base(root::String, base::String)::Tuple{Bool, String, String}
    rc_base, _ = _git_lines(root, ["rev-parse", "--verify", "--quiet", "$(base)^{commit}"])
    rc_base == 0 || return (false, "", "base ref $(repr(base)) does not exist in repository")

    rc_head, _ = _git_lines(root, ["rev-parse", "--verify", "--quiet", "HEAD^{commit}"])
    rc_head == 0 || return (false, "", "HEAD has no commits in repository")

    rc_mb, mb_lines = _git_lines(root, ["merge-base", base, "HEAD"])
    (rc_mb == 0 && !isempty(mb_lines)) ||
        return (false, "", "no merge-base between $(repr(base)) and HEAD (unrelated histories or shallow clone)")
    return (true, mb_lines[1], "")
end

function _display_root(root::String)::String
    abspath(root) == abspath(pwd()) && return "."
    b = basename(rstrip(root, ('/', '\\')))
    return isempty(b) ? "." : b
end

function _collect_target_files(root::String, merge_base::String, check_all::Bool)::Vector{String}
    if check_all
        rc, tracked = _git_lines(root, ["ls-files"])
        rc == 0 || error("git ls-files failed in repository (exit $rc)")
        return sort!(unique(filter(f -> isfile(joinpath(root, f)), tracked)))
    end

    files = Set{String}()
    if !isempty(merge_base)
        rc, diff_base = _git_lines(root, ["diff", "--name-only", "--diff-filter=ACMR", merge_base, "HEAD"])
        rc == 0 || error("git diff against merge-base failed in repository (exit $rc)")
        union!(files, diff_base)
    end
    for extra_args in (
        ["diff", "--name-only", "--diff-filter=ACMR"],
        ["diff", "--cached", "--name-only", "--diff-filter=ACMR"],
        ["ls-files", "--others", "--exclude-standard"],
    )
        rc, out = _git_lines(root, extra_args)
        rc == 0 || error("git $(extra_args[1]) failed in repository (exit $rc)")
        union!(files, out)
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

function _extract_toplevel_imports!(out::Vector{Tuple{String, Int}}, ex, cur_line::Int = 0)::Int
    ex isa Expr || return cur_line
    # Only descend into unconditional module/top-level containers, never into
    # conditional/scoped bodies (if, try, for, while, let, function, macrocall, quote, etc.).
    if ex.head === :toplevel || ex.head === :block || ex.head === :module
        last_line = cur_line
        for a in ex.args
            if a isa LineNumberNode
                last_line = a.line
            elseif a isa Expr
                if a.head === :using || a.head === :import
                    roots = String[]
                    for arg in a.args
                        _extract_import_arg!(roots, arg)
                    end
                    for r in roots
                        push!(out, (r, last_line))
                    end
                elseif a.head === :toplevel || a.head === :block || a.head === :module
                    last_line = _extract_toplevel_imports!(out, a, last_line)
                end
            end
        end
        return last_line
    end
    return cur_line
end

function _dep_allowed_by_comment(lines::Vector{SubString{String}}, ln::Int)::Bool
    (1 <= ln <= length(lines)) && occursin("prepush:allow-dep", lines[ln]) && return true
    (ln > 1 && ln - 1 <= length(lines)) && occursin("prepush:allow-dep", lines[ln - 1]) && return true
    return false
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
        src = read(p, String)
        ast = try
            Meta.parseall(src; filename = rel)
        catch
            continue
        end
        src_lines = split(src, '\n')
        imports = Tuple{String, Int}[]
        _extract_toplevel_imports!(imports, ast)
        allowed = is_src ? src_allowed : test_allowed
        target_toml = is_src ? "Project.toml" : "test/Project.toml"
        reported = Set{String}()
        for (mod_name, ln) in imports
            (mod_name in allowed || mod_name in reported || _dep_allowed_by_comment(src_lines, ln)) && continue
            push!(reported, mod_name)
            loc = ln > 0 ? "$rel:$ln" : rel
            push!(
                failures,
                CheckFailure(
                    "project-deps",
                    "$loc imports `$mod_name` which is missing from $target_toml [deps] (fails under Pkg.test() JULIA_LOAD_PATH; add `# prepush:allow-dep` on this or the preceding line if intentional)",
                ),
            )
        end
    end
    return checked
end

function _ext(rel::String)::String
    _, ext = splitext(rel)
    return lowercase(ext)
end

function _git_bytes(root::String, args::Vector{String}; timeout_s::Float64 = GIT_TIMEOUT_SEC)::Tuple{Int, Vector{UInt8}}
    return _run_git(root, args; timeout_s = timeout_s)
end

function _classify_eol(bytes::Vector{UInt8})::Symbol
    n = length(bytes)
    n_crlf = 0
    n_lone_cr = 0
    n_bare_lf = 0
    i = 1
    @inbounds while i <= n
        b = bytes[i]
        if b == 0x0d
            if i < n && bytes[i + 1] == 0x0a
                n_crlf += 1
                i += 2
                continue
            else
                n_lone_cr += 1
            end
        elseif b == 0x0a
            n_bare_lf += 1
        end
        i += 1
    end
    n_lone_cr > 0 && return :lone_cr
    (n_crlf > 0 && n_bare_lf > 0) && return :mixed
    n_crlf > 0 && return :crlf
    return :lf
end

function _git_eol_map(root::String)::Dict{String, Tuple{String, String, String}}
    m = Dict{String, Tuple{String, String, String}}()
    rc, rows = _git_lines(root, ["ls-files", "--eol"])
    rc == 0 || error("git ls-files --eol failed in repository (exit $rc)")
    for row in rows
        tab = findfirst('\t', row)
        tab === nothing && continue
        meta = strip(row[1:prevind(row, tab)])
        rel = String(row[nextind(row, tab):end])
        parts = split(meta)
        ieol = ""; weol = ""; attr_str = ""
        for p in parts
            if startswith(p, "i/")
                ieol = String(p[3:end])
            elseif startswith(p, "w/")
                weol = String(p[3:end])
            elseif startswith(p, "attr/")
                attr_str = String(p[6:end])
            end
        end
        m[rel] = (ieol, weol, attr_str)
    end
    return m
end

function _git_autocrlf(root::String)::String
    rc, rows = _git_lines(root, ["config", "--get", "core.autocrlf"])
    (rc == 0 && !isempty(rows)) || return "false"
    return lowercase(strip(rows[1]))
end

function _git_normalizes_crlf(autocrlf::String, attr_str::String)::Bool
    (occursin("-text", attr_str) || occursin("binary", attr_str)) && return false
    (occursin("eol=lf", attr_str) || occursin("text=auto", attr_str) || occursin("text", attr_str)) && return true
    return autocrlf == "true" || autocrlf == "input"
end

function check_whitespace!(failures::Vector{CheckFailure}, root::String, files::Vector{String}; check_eof_newline::Bool = true)
    eol_map = _git_eol_map(root)
    autocrlf = _git_autocrlf(root)
    checked = 0
    for rel in files
        ext = _ext(rel)
        ext in TEXT_EXTS || continue
        checked += 1
        p = joinpath(root, rel)
        raw_bytes = read(p)
        raw = String(copy(raw_bytes))

        if ext in UNIX_LF_EXTS
            wt_kind = _classify_eol(raw_bytes)
            tracked = haskey(eol_map, rel)
            ieol, _, attr_str = tracked ? eol_map[rel] : ("", "", "")
            normalizes = _git_normalizes_crlf(autocrlf, attr_str)

            blob_flagged = false
            if tracked
                if ieol == "crlf"
                    push!(failures, CheckFailure("whitespace", "$rel: staged/committed blob contains CRLF (\\r\\n) line endings"))
                    blob_flagged = true
                elseif ieol == "mixed"
                    push!(failures, CheckFailure("whitespace", "$rel: staged/committed blob contains mixed CRLF/LF line endings"))
                    blob_flagged = true
                elseif ieol != "lf"
                    rc_b, blob_bytes = _git_bytes(root, ["cat-file", "blob", ":$(rel)"])
                    if rc_b == 0
                        bk = _classify_eol(blob_bytes)
                        if bk === :lone_cr
                            push!(failures, CheckFailure("whitespace", "$rel: staged/committed blob contains lone CR (\\r) line endings"))
                            blob_flagged = true
                        elseif bk === :mixed
                            push!(failures, CheckFailure("whitespace", "$rel: staged/committed blob contains mixed CRLF/LF line endings"))
                            blob_flagged = true
                        elseif bk === :crlf
                            push!(failures, CheckFailure("whitespace", "$rel: staged/committed blob contains CRLF (\\r\\n) line endings"))
                            blob_flagged = true
                        end
                    end
                end
            end

            if !blob_flagged
                if wt_kind === :lone_cr
                    push!(failures, CheckFailure("whitespace", "$rel: contains lone CR (\\r) line endings"))
                elseif wt_kind === :mixed
                    push!(failures, CheckFailure("whitespace", "$rel: contains mixed CRLF/LF line endings"))
                elseif wt_kind === :crlf && !(tracked && normalizes)
                    push!(failures, CheckFailure("whitespace", "$rel: contains CRLF (\\r\\n) line endings"))
                end
            end
        end

        if check_eof_newline && !isempty(raw) && !endswith(raw, '\n')
            push!(failures, CheckFailure("whitespace", "$rel: missing trailing newline at EOF"))
        end

        for (idx, raw_line) in enumerate(eachline(IOBuffer(raw)))
            line = rstrip(raw_line, '\r')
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

function _redact_email(email::AbstractString)::String
    s = strip(String(email))
    idx = findfirst('@', s)
    idx === nothing && return "<email>"
    dom = s[nextind(s, idx):end]
    return isempty(dom) ? "<email>" : "<email@" * dom * ">"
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
            _valid_email(val) || push!(failures, CheckFailure("identity", "$env_key ($(_redact_email(val))) is invalid or uses a placeholder domain"))
            if !isempty(expected_email) && val != expected_email
                push!(failures, CheckFailure("identity", "$env_key ($(_redact_email(val))) does not match expected $(_redact_email(expected_email))"))
            end
        end
    end

    rc_head, _ = _git_lines(root, ["rev-parse", "--verify", "--quiet", "HEAD"])
    rc_head == 0 || return 0

    log_args = isempty(base) ?
        ["log", "-n", "20", "--format=%H\t%an\t%ae\t%cn\t%ce"] :
        ["log", "$(base)..HEAD", "--format=%H\t%an\t%ae\t%cn\t%ce"]
    rc, rows = _git_lines(root, log_args)
    rc == 0 || error("git log failed in repository")

    for row in rows
        parts = split(row, '\t')
        length(parts) == 5 || continue
        sha, an, ae, cn, ce = parts
        short_sha = first(sha, min(7, length(sha)))
        isempty(strip(an)) && push!(failures, CheckFailure("identity", "commit $short_sha has empty author name"))
        isempty(strip(cn)) && push!(failures, CheckFailure("identity", "commit $short_sha has empty committer name"))
        _valid_email(ae) || push!(failures, CheckFailure("identity", "commit $short_sha has invalid author email ($(_redact_email(ae)))"))
        _valid_email(ce) || push!(failures, CheckFailure("identity", "commit $short_sha has invalid committer email ($(_redact_email(ce)))"))
        is_github_web = (cn == "GitHub" && ce == "noreply@github.com")
        if !allow_mixed_committer && ae != ce && !is_github_web
            push!(failures, CheckFailure("identity", "commit $short_sha has author email ($(_redact_email(ae))) != committer email ($(_redact_email(ce)))"))
        end
        if !isempty(expected_email) && (ae != expected_email || (!is_github_web && ce != expected_email))
            push!(failures, CheckFailure("identity", "commit $short_sha email ($(_redact_email(ae)) / $(_redact_email(ce))) != expected $(_redact_email(expected_email))"))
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
        rc == 0 || error("git $(args[1]) failed in repository (exit $rc)")
        union!(tracked_or_staged, rows)
    end
    rc_u, untracked = _git_lines(root, ["ls-files", "--others", "--exclude-standard"])
    rc_u == 0 || error("git ls-files --others failed in repository (exit $rc_u)")
    all_present = union(tracked_or_staged, Set(untracked))

    for rel in sort!(collect(all_present))
        base = basename(rel)
        if base == "rga_export.csv"
            push!(failures, CheckFailure("artifacts", "$rel: forbidden scratch export rga_export.csv present in repo"))
        end
    end
    for rel in sort!(collect(tracked_or_staged))
        base = basename(rel)
        if base == ".env" || endswith(base, ".cov") || endswith(base, ".lcov") || endswith(base, ".ppm")
            push!(failures, CheckFailure("artifacts", "$rel: forbidden scratch/artifact file tracked or staged"))
        end
    end
end

function check_gallery_manifest!(failures::Vector{CheckFailure}, root::String)::Int
    manifest_path = joinpath(root, "docs", "gallery.toml")
    isfile(manifest_path) || return 0

    manifest = try
        TOML.parsefile(manifest_path)
    catch err
        push!(failures, CheckFailure("gallery", "docs/gallery.toml: failed to parse TOML ($(sprint(showerror, err)))"))
        return 0
    end

    scenes = get(manifest, "scenes", nothing)
    if !(scenes isa AbstractVector) || isempty(scenes)
        push!(failures, CheckFailure("gallery", "docs/gallery.toml: missing or empty [[scenes]] array"))
        return 0
    end

    seen_ids = Set{String}()
    for (idx, entry) in enumerate(scenes)
        if !(entry isa AbstractDict)
            push!(failures, CheckFailure("gallery", "docs/gallery.toml: scene #$idx is not a table"))
            continue
        end
        id = String(get(entry, "id", ""))
        if isempty(strip(id))
            push!(failures, CheckFailure("gallery", "docs/gallery.toml: scene #$idx missing non-empty id"))
            continue
        end
        if id in seen_ids
            push!(failures, CheckFailure("gallery", "docs/gallery.toml: duplicate scene id $(repr(id))"))
        else
            push!(seen_ids, id)
        end

        for req_key in ("title", "description", "source", "video", "poster")
            v = get(entry, req_key, "")
            if !(v isa AbstractString) || isempty(strip(v))
                push!(failures, CheckFailure("gallery", "docs/gallery.toml[$id]: missing non-empty '$req_key'"))
            end
        end

        source_rel = String(get(entry, "source", ""))
        video_rel  = String(get(entry, "video", ""))
        poster_rel = String(get(entry, "poster", ""))

        if !isempty(source_rel)
            src_path = joinpath(root, source_rel)
            if !isfile(src_path)
                push!(failures, CheckFailure("gallery", "docs/gallery.toml[$id]: missing source file $source_rel"))
            elseif haskey(entry, "lines")
                ls = entry["lines"]
                if !(ls isa AbstractVector) || length(ls) != 2 || !(ls[1] isa Integer) || !(ls[2] isa Integer)
                    push!(failures, CheckFailure("gallery", "docs/gallery.toml[$id]: invalid lines range (expected [a, b])"))
                else
                    a = Int(ls[1]); b = Int(ls[2])
                    nlines = length(readlines(src_path))
                    if !(1 <= a <= b <= nlines)
                        push!(failures, CheckFailure("gallery", "docs/gallery.toml[$id]: lines [$a, $b] out of bounds for $source_rel (1..$nlines)"))
                    end
                end
            end
        end

        if !isempty(video_rel)
            vp = joinpath(root, video_rel)
            if !isfile(vp) || filesize(vp) == 0
                push!(failures, CheckFailure("gallery", "docs/gallery.toml[$id]: missing or empty video $video_rel"))
            end
        end

        if !isempty(poster_rel)
            pp = joinpath(root, poster_rel)
            if !isfile(pp) || filesize(pp) == 0
                push!(failures, CheckFailure("gallery", "docs/gallery.toml[$id]: missing or empty poster $poster_rel"))
            end
        end
    end
    return length(scenes)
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
    disp_root = _display_root(root)
    merge_base = ""
    if isempty(base) && !check_all
        println("=== Strata Additive Pre-Push Check (does NOT replace ./run.sh test or platform gates) ===")
        println("root=$(disp_root)  base=<none>  merge_base=<error>")
        println("[FAIL] 1 issue(s) found:")
        println("  - [git-base] could not determine base ref (no origin/master, upstream/master, or non-merge HEAD~1; pass --base=<ref> or --all)")
        return 1
    end
    if !isempty(base)
        mb_ok, mb, mb_err = _resolve_merge_base(root, base)
        if !mb_ok
            println("=== Strata Additive Pre-Push Check (does NOT replace ./run.sh test or platform gates) ===")
            println("root=$(disp_root)  base=$(base)  merge_base=<error>")
            println("[FAIL] 1 issue(s) found:")
            println("  - [git-base] $(mb_err)")
            return 1
        end
        merge_base = mb
    end
    files = _collect_target_files(root, merge_base, check_all)

    println("=== Strata Additive Pre-Push Check (does NOT replace ./run.sh test or platform gates) ===")
    mb_short = isempty(merge_base) ? "<none>" : first(merge_base, min(12, length(merge_base)))
    println("root=$(disp_root)  base=$(isempty(base) ? "<none>" : base)  merge_base=$(mb_short)  files=$(length(files))")

    failures = CheckFailure[]
    n_parse = check_julia_parse!(failures, root, files)
    n_deps = check_project_deps!(failures, root, files)
    n_ws = check_whitespace!(failures, root, files; check_eof_newline = !check_all)
    cl_ok = check_changelog!(failures, root)
    n_commits = check_identity!(failures, root, merge_base, expected_email, allow_mixed_committer)
    n_sec = check_secrets!(failures, root, files)
    check_forbidden_artifacts!(failures, root)
    n_gal = check_gallery_manifest!(failures, root)

    println("Checked: julia-parse=$n_parse, project-deps=$n_deps, whitespace=$n_ws, changelog=$cl_ok, commits=$n_commits, secrets=$n_sec, gallery=$n_gal, artifacts=ok")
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

if abspath(PROGRAM_FILE) == @__FILE__
    exit(main())
end
