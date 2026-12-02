# Shared temporary-directory isolation helpers for juliac --trim=safe, sysimage, CRAP, and mutation runs.
# Julia 1.12's juliac.jl calls `mktempdir(cleanup=false)` for `img.a` and never removes it;
# scoping TMPDIR/TMP/TEMP to a validated, ownership-checked directory guarantees zero /tmp/jl_* leaks
# on success, failure, and interrupt without ever deleting a symlinked or unowned path.

function _has_dotdot(s::AbstractString)::Bool
    for part in split(s, ('/', '\\'))
        part == ".." && return true
    end
    return false
end

function _valid_temp_parent(raw::AbstractString)::String
    s_raw = String(raw)
    (isempty(s_raw) || occursin('\0', s_raw)) && return ""
    s = Sys.iswindows() ? String(rstrip(s_raw, ('/', '\\'))) : String(rstrip(s_raw, '/'))
    isempty(s) && return ""
    isabspath(s) || return ""
    _has_dotdot(s) && return ""
    islink(s) && return ""
    isdir(s) || return ""
    if !Sys.iswindows()
        ccall(:access, Cint, (Cstring, Cint), s, Cint(3)) == Cint(0) || return ""
    end
    return s
end

function _safe_temp_parent()::String
    keys = Sys.iswindows() ? ("TEMP", "TMP") : ("TMPDIR",)
    for k in keys
        v = _valid_temp_parent(get(ENV, k, ""))
        !isempty(v) && return v
    end
    fallback = Sys.iswindows() ?
        joinpath(String(rstrip(get(ENV, "SystemRoot", "C:\\Windows"), ('/', '\\'))), "Temp") :
        "/tmp"
    v = _valid_temp_parent(fallback)
    isempty(v) && error("No valid writable non-symlink temporary directory available")
    return v
end

function _safe_remove_owned_tempdir(workdir::String, parent::String, prefix::AbstractString,
                                    dev::UInt64, ino::UInt64)::Nothing
    isempty(workdir) && return nothing
    isabspath(workdir) || return nothing
    dirname(workdir) == parent || return nothing
    startswith(basename(workdir), prefix) || return nothing
    st = try
        lstat(workdir)
    catch
        return nothing
    end
    st.mode == 0 && return nothing
    islink(workdir) && return nothing
    (st.mode & 0o170000) == 0o040000 || return nothing
    if !Sys.iswindows()
        (UInt64(st.device) == dev && UInt64(st.inode) == ino) || return nothing
    end
    rm(workdir; recursive = true, force = true)
    return nothing
end

function with_clean_tempdir(f::Function; prefix::AbstractString = "strata_trim_")
    parent = _safe_temp_parent()
    workdir = mktempdir(parent; prefix = prefix)
    st = lstat(workdir)
    dev = UInt64(st.device)
    ino = UInt64(st.inode)
    cleaned = Ref(false)
    cleanup! = () -> begin
        cleaned[] && return nothing
        cleaned[] = true
        _safe_remove_owned_tempdir(workdir, parent, prefix, dev, ino)
        return nothing
    end
    atexit(cleanup!)
    try
        return f(workdir)
    finally
        cleanup!()
    end
end

function run_in_clean_tmpdir(cmd::Cmd; prefix::AbstractString = "strata_trim_")
    return with_clean_tempdir(; prefix = prefix) do workdir
        isolated = addenv(cmd, "TMPDIR" => workdir, "TMP" => workdir, "TEMP" => workdir)
        proc = run(isolated; wait = false)
        try
            wait(proc)
        catch e
            if process_running(proc)
                kill(proc)
                wait(proc)
            end
            rethrow(e)
        end
        success(proc) || throw(Base.ProcessFailedException(proc))
        return proc
    end
end

function build_trimmed_exe(label::String, entry_rel::Tuple{Vararg{String}}, out_name::String;
                           root::String = normpath(joinpath(@__DIR__, "..")))::String
    build_dir = joinpath(root, "build")
    mkpath(build_dir)

    juliac = joinpath(Sys.BINDIR, "..", "share", "julia", "juliac", "juliac.jl")
    isfile(juliac) || error("juliac.jl not found at $juliac (requires Julia 1.12+)")

    exe_name = Sys.iswindows() && !endswith(lowercase(out_name), ".exe") ? out_name * ".exe" : out_name
    out_bin = joinpath(build_dir, exe_name)
    entry = joinpath(root, entry_rel...)

    println("Building $label with Julia $(VERSION)...")
    println("  entry : $entry")
    println("  output: $out_bin")

    t0 = time()
    cmd = `$(Base.julia_cmd()) --project=$root $juliac --output-exe $out_bin --experimental --trim=safe --verbose $entry`
    run_in_clean_tmpdir(cmd)
    dt = round(time() - t0; digits = 2)
    sz_mb = round(filesize(out_bin) / (1024 * 1024); digits = 2)
    println("\nDone in $(dt)s -> $out_bin ($(sz_mb) MiB)")
    return out_bin
end
