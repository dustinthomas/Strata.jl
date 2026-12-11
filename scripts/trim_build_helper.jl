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

function _trusted_system_temp_symlink(path::AbstractString, expected_target::AbstractString;
                                      require_root::Bool = true)::String
    s = String(path)
    islink(s) || return ""
    lst = try
        lstat(s)
    catch
        return ""
    end
    require_root && lst.uid != 0 && return ""
    resolved = try
        realpath(s)
    catch
        return ""
    end
    resolved == expected_target || return ""
    st = try
        lstat(resolved)
    catch
        return ""
    end
    islink(resolved) && return ""
    (st.mode & 0o170000) == 0o040000 || return ""
    require_root && st.uid != 0 && return ""
    (st.mode & 0o1000) != 0 || return ""
    return _valid_temp_parent(resolved)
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
    if isempty(v) && Sys.isapple()
        v = _trusted_system_temp_symlink(fallback, "/private/tmp")
    end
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

const _SHA256_K = UInt32[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]

@inline _rotr32(x::UInt32, n::Int)::UInt32 = (x >> n) | (x << (32 - n))

# Pure-Julia FIPS 180-4 SHA-256 so trim_build_helper.jl stays 100% zero-import
# (required because test/test_temp_cleanup.jl includes this file under Pkg.test()'s restricted LOAD_PATH).
function _sha256_bytes(data::AbstractVector{UInt8})::String
    n = length(data)
    bit_len = UInt64(n) * UInt64(8)
    pad_zeros = mod(56 - mod(n + 1, 64), 64)
    total = n + 1 + pad_zeros + 8
    buf = Vector{UInt8}(undef, total)
    if n > 0
        copyto!(buf, 1, data, 1, n)
    end
    buf[n + 1] = 0x80
    for i in (n + 2):(total - 8)
        buf[i] = 0x00
    end
    for k in 0:7
        buf[total - k] = UInt8((bit_len >> (8 * k)) & 0xff)
    end

    h0 = 0x6a09e667; h1 = 0xbb67ae85; h2 = 0x3c6ef372; h3 = 0xa54ff53a
    h4 = 0x510e527f; h5 = 0x9b05688c; h6 = 0x1f83d9ab; h7 = 0x5be0cd19
    w = Vector{UInt32}(undef, 64)

    for off in 1:64:total
        for i in 1:16
            j = off + (i - 1) * 4
            w[i] = (UInt32(buf[j]) << 24) | (UInt32(buf[j + 1]) << 16) | (UInt32(buf[j + 2]) << 8) | UInt32(buf[j + 3])
        end
        for i in 17:64
            s0 = _rotr32(w[i - 15], 7) ⊻ _rotr32(w[i - 15], 18) ⊻ (w[i - 15] >> 3)
            s1 = _rotr32(w[i - 2], 17) ⊻ _rotr32(w[i - 2], 19) ⊻ (w[i - 2] >> 10)
            w[i] = w[i - 16] + s0 + w[i - 7] + s1
        end

        a = h0; b = h1; c = h2; d = h3; e = h4; f = h5; g = h6; h = h7
        for i in 1:64
            S1 = _rotr32(e, 6) ⊻ _rotr32(e, 11) ⊻ _rotr32(e, 25)
            ch = (e & f) ⊻ ((~e) & g)
            temp1 = h + S1 + ch + _SHA256_K[i] + w[i]
            S0 = _rotr32(a, 2) ⊻ _rotr32(a, 13) ⊻ _rotr32(a, 22)
            maj = (a & b) ⊻ (a & c) ⊻ (b & c)
            temp2 = S0 + maj
            h = g; g = f; f = e; e = d + temp1
            d = c; c = b; b = a; a = temp1 + temp2
        end
        h0 += a; h1 += b; h2 += c; h3 += d
        h4 += e; h5 += f; h6 += g; h7 += h
    end

    io = IOBuffer()
    for hv in (h0, h1, h2, h3, h4, h5, h6, h7)
        print(io, string(hv; base = 16, pad = 8))
    end
    return String(take!(io))
end

_sha256_file(path::AbstractString)::String = _sha256_bytes(read(path))

function _trim_collect_tree_files(dir::AbstractString, rel_prefix::String)::Vector{Tuple{String, String}}
    isdir(dir) || return Tuple{String, String}[]
    out = Tuple{String, String}[]
    for (rpath, _, files) in walkdir(dir; follow_symlinks = false)
        rrel = relpath(rpath, dir)
        for fn in files
            (startswith(fn, ".") || endswith(fn, ".cov") || endswith(fn, ".lcov")) && continue
            rel = rrel == "." ? join((rel_prefix, fn), "/") : join((rel_prefix, replace(rrel, '\\' => '/'), fn), "/")
            full = joinpath(rpath, fn)
            isfile(full) && !islink(full) && push!(out, (rel, full))
        end
    end
    sort!(out; by = first)
    return out
end

function _trim_build_fingerprint(
    root::String,
    entry_rel::Tuple{Vararg{String}},
    out_name::String;
    build_script::String = "",
    juliac_path::String = "",
    julia_version::String = string(VERSION),
    julia_commit::String = string(Base.GIT_VERSION_INFO.commit),
)::String
    io = IOBuffer()
    println(io, "schema=1")
    println(io, "julia_version=", julia_version)
    println(io, "julia_commit=", julia_commit)
    println(io, "arch=", Sys.ARCH)
    println(io, "kernel=", Sys.KERNEL)
    println(io, "word_size=", Sys.WORD_SIZE)
    println(io, "out_name=", out_name)
    println(io, "entry=", join(entry_rel, "/"))
    println(io, "flags=--experimental --trim=safe")

    inputs = Tuple{String, String}[]
    proj = joinpath(root, "Project.toml")
    isfile(proj) && push!(inputs, ("Project.toml", proj))
    append!(inputs, _trim_collect_tree_files(joinpath(root, "src"), "src"))
    append!(inputs, _trim_collect_tree_files(joinpath(root, "examples"), "examples"))

    entry_abs = joinpath(root, entry_rel...)
    entry_key = join(entry_rel, "/")
    if isfile(entry_abs) && !any(p -> p[1] == entry_key, inputs)
        push!(inputs, (entry_key, entry_abs))
    end

    helper_path = abspath(@__FILE__)
    isfile(helper_path) && push!(inputs, ("__helper__/trim_build_helper.jl", helper_path))

    bs = isempty(build_script) ? (isempty(PROGRAM_FILE) ? "" : abspath(PROGRAM_FILE)) : abspath(build_script)
    !isempty(bs) && isfile(bs) && push!(inputs, ("__build_script__/" * basename(bs), bs))

    !isempty(juliac_path) && isfile(juliac_path) && push!(inputs, ("__juliac__/juliac.jl", juliac_path))

    sort!(inputs; by = first)
    for (label, abs_p) in inputs
        sz = filesize(abs_p)
        digest = _sha256_file(abs_p)
        println(io, label, "|", sz, "|", digest)
    end
    return _sha256_bytes(take!(io))
end

_trim_stamp_path(out_bin::AbstractString)::String = String(out_bin) * ".trim-stamp"

function _read_trim_stamp(stamp_path::AbstractString)::Dict{String, String}
    d = Dict{String, String}()
    isfile(stamp_path) || return d
    for raw in eachline(stamp_path)
        idx = findfirst('=', raw)
        idx === nothing && continue
        k = strip(raw[1:prevind(raw, idx)])
        v = strip(raw[nextind(raw, idx):end])
        d[String(k)] = String(v)
    end
    return d
end

function _write_trim_stamp(stamp_path::AbstractString, fingerprint::String, binary_sha256::String, julia_version::String)
    tmp = String(stamp_path) * ".tmp." * string(getpid())
    open(tmp, "w") do io
        println(io, "schema=1")
        println(io, "fingerprint=", fingerprint)
        println(io, "binary_sha256=", binary_sha256)
        println(io, "julia_version=", julia_version)
    end
    mv(tmp, stamp_path; force = true)
end

function _try_trim_carryover(out_bin::AbstractString, expected_fingerprint::String)::Bool
    (isfile(out_bin) && !islink(out_bin)) || return false
    stamp_path = _trim_stamp_path(out_bin)
    stamp = _read_trim_stamp(stamp_path)
    get(stamp, "schema", "") == "1" || return false
    get(stamp, "fingerprint", "") == expected_fingerprint || return false
    expected_bin = get(stamp, "binary_sha256", "")
    isempty(expected_bin) && return false
    return _sha256_file(out_bin) == expected_bin
end

function build_trimmed_exe(label::String, entry_rel::Tuple{Vararg{String}}, out_name::String;
                           root::String = normpath(joinpath(@__DIR__, "..")),
                           build_script::String = "")::String
    build_dir = joinpath(root, "build")
    mkpath(build_dir)

    juliac = joinpath(Sys.BINDIR, "..", "share", "julia", "juliac", "juliac.jl")
    isfile(juliac) || error("juliac.jl not found at $juliac (requires Julia 1.12+)")

    exe_name = Sys.iswindows() && !endswith(lowercase(out_name), ".exe") ? out_name * ".exe" : out_name
    out_bin = joinpath(build_dir, exe_name)
    entry = joinpath(root, entry_rel...)
    stamp_path = _trim_stamp_path(out_bin)
    fp = _trim_build_fingerprint(root, entry_rel, out_name; build_script = build_script, juliac_path = juliac)

    if get(ENV, "STRATA_TRIM_CARRYOVER", "0") == "1" && _try_trim_carryover(out_bin, fp)
        sz_mb = round(filesize(out_bin) / (1024 * 1024); digits = 2)
        println("Carry-over HIT (byte-identical source/script/Julia + verified binary): $out_bin ($(sz_mb) MiB)")
        return out_bin
    end

    isfile(stamp_path) && rm(stamp_path; force = true)
    println("Building $label with Julia $(VERSION)...")
    println("  entry : $entry")
    println("  output: $out_bin")

    t0 = time()
    if isfile(joinpath(root, "src", "Strata.jl"))
        with_clean_tempdir(; prefix = "strata_trim_proj_") do trim_proj
            write(joinpath(trim_proj, "Project.toml"), """
            [deps]
            Strata = "7a3e8b12-4c91-4d5a-9b21-1f8e4a6d3c01"
            """)
            write(joinpath(trim_proj, "LocalPreferences.toml"), """
            [Strata]
            lib_source = "system"
            """)
            manifest_src = joinpath(root, "Manifest.toml")
            isfile(manifest_src) && cp(manifest_src, joinpath(trim_proj, "Manifest.toml"); force = true)
            dev_cmd = `$(Base.julia_cmd()) --startup-file=no --project=$trim_proj -e 'using Pkg; Pkg.develop(PackageSpec(path=ARGS[1]); io=devnull)' $root`
            run_in_clean_tmpdir(dev_cmd)
            cmd = `$(Base.julia_cmd()) --project=$trim_proj $juliac --output-exe $out_bin --experimental --trim=safe --verbose $entry`
            run_in_clean_tmpdir(cmd)
        end
    else
        cmd = `$(Base.julia_cmd()) --project=$root $juliac --output-exe $out_bin --experimental --trim=safe --verbose $entry`
        run_in_clean_tmpdir(cmd)
    end
    _write_trim_stamp(stamp_path, fp, _sha256_file(out_bin), string(VERSION))
    dt = round(time() - t0; digits = 2)
    sz_mb = round(filesize(out_bin) / (1024 * 1024); digits = 2)
    println("\nDone in $(dt)s -> $out_bin ($(sz_mb) MiB)")
    return out_bin
end
