# Core-change skip gate for `scripts/crap_score.jl --strict-core`.
#
# Exit code contract:
#   0 => safe to skip CRAP (0 CORE_FILES touched, 0 infra files touched, 0 test/ deletions)
#   1 => MUST run CRAP (including any error, unknown ref, or ambiguity: fail-safe)

const _CNR_ALWAYS_RUN_FILES = Set{String}([
    "scripts/crap_score.jl",
    "scripts/crap_needs_run.jl",
    "Project.toml",
    "Manifest.toml",
    "test/Project.toml",
    "test/runtests.jl",
    "src/Strata.jl",
])

function _cnr_collect_strings!(out::Set{String}, ex)
    if ex isa String
        push!(out, ex)
    elseif ex isa Expr
        for a in ex.args
            _cnr_collect_strings!(out, a)
        end
    end
    return out
end

function read_core_files(crap_score_path::AbstractString)::Set{String}
    isfile(crap_score_path) || return Set{String}()
    ast = Meta.parseall(read(crap_score_path, String); filename = String(crap_score_path))
    ast isa Expr || return Set{String}()
    out = Set{String}()
    for arg in ast.args
        arg isa Expr || continue
        if arg.head === :const && !isempty(arg.args) && arg.args[1] isa Expr
            assign = arg.args[1]
            if assign.head === :(=) && !isempty(assign.args) && assign.args[1] === :CORE_FILES
                _cnr_collect_strings!(out, assign.args[2])
                return out
            end
        end
    end
    return out
end

function _cnr_git(root::AbstractString, args::AbstractVector{<:AbstractString})::Tuple{Int, String}
    cmd = Cmd(vcat(["git", "--no-optional-locks", "-C", String(root)], String[String(a) for a in args]))
    out = IOBuffer()
    proc = run(pipeline(ignorestatus(cmd); stdout = out, stderr = devnull); wait = false)
    wait(proc)
    rc = proc.exitcode != 0 ? proc.exitcode : (proc.termsignal != 0 ? 128 + proc.termsignal : 0)
    return (rc, String(take!(out)))
end

function decide_crap_run(
    root::AbstractString,
    base_ref::AbstractString,
    head_ref::AbstractString = "HEAD",
)::Tuple{Bool, String}
    try
        isempty(strip(String(base_ref))) && return (true, "empty base ref")
        isempty(strip(String(head_ref))) && return (true, "empty head ref")
        isdir(root) || return (true, "missing repository root")

        core_files = read_core_files(joinpath(root, "scripts", "crap_score.jl"))
        isempty(core_files) && return (true, "could not read CORE_FILES from scripts/crap_score.jl")

        rc_b, _ = _cnr_git(root, ["rev-parse", "--verify", "--quiet", "$(base_ref)^{commit}"])
        rc_b == 0 || return (true, "unknown base ref $(repr(base_ref))")

        rc_h, _ = _cnr_git(root, ["rev-parse", "--verify", "--quiet", "$(head_ref)^{commit}"])
        rc_h == 0 || return (true, "unknown head ref $(repr(head_ref))")

        rc_mb, mb_out = _cnr_git(root, ["merge-base", String(base_ref), String(head_ref)])
        mb = String(strip(mb_out))
        (rc_mb == 0 && !isempty(mb)) || return (true, "no merge-base between $(repr(base_ref)) and $(repr(head_ref))")

        rc_ns, ns_out = _cnr_git(root, ["diff", "--numstat", "--no-renames", mb, String(head_ref)])
        rc_ns == 0 || return (true, "git diff --numstat failed")

        for raw_ln in split(ns_out, '\n'; keepempty = false)
            parts = split(raw_ln, '\t'; limit = 3)
            length(parts) == 3 || return (true, "ambiguous numstat line: $(repr(raw_ln))")
            _added, deleted, path_raw = parts
            path = replace(String(path_raw), '\\' => '/')

            if path in _CNR_ALWAYS_RUN_FILES
                return (true, "infra file changed: $path")
            end
            if startswith(path, "src/") && basename(path) in core_files
                return (true, "core file changed: $path")
            end
            if startswith(path, "test/")
                deleted == "-" && return (true, "binary diff in test/: $path")
                del_n = tryparse(Int, deleted)
                (del_n === nothing || del_n > 0) && return (true, "test lines deleted in $path ($deleted)")
            end
        end

        return (false, "safe to skip: 0 CORE_FILES/infra files touched and 0 test lines deleted")
    catch err
        return (true, "error: $(sprint(showerror, err))")
    end
end

function main(args::Vector{String} = ARGS)::Int
    root = normpath(joinpath(@__DIR__, ".."))
    base_ref = ""
    head_ref = "HEAD"

    for a in args
        if startswith(a, "--root=")
            root = abspath(String(split(a, '='; limit = 2)[2]))
        elseif startswith(a, "--base=")
            base_ref = String(split(a, '='; limit = 2)[2])
        elseif startswith(a, "--head=")
            head_ref = String(split(a, '='; limit = 2)[2])
        else
            println("run_crap=true")
            println("reason=unknown option $(a)")
            return 1
        end
    end

    must_run, reason = decide_crap_run(root, base_ref, head_ref)
    println("run_crap=", must_run ? "true" : "false")
    println("reason=", reason)
    return must_run ? 1 : 0
end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(main())
end
