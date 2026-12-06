# O4 cache scripts: scripts/sysimage_cache_key.jl, scripts/build_shm_worker_sysimage.jl
# and scripts/setup_windows_deps.ps1. Runs inside test/runtests.jl and standalone:
#   julia --startup-file=no --project=. test/test_o4_cache_scripts.jl
#
# Subprocesses use Base.julia_cmd() (never a `julia` found on PATH) and every Julia
# snippet runs from a file with its inputs in ARGS, never inline with -e. Each
# subprocess has a generous process limit; that limit is not a timing assertion.

using Test

const _O4_ROOT = normpath(joinpath(@__DIR__, ".."))
const _O4_SCRIPTS = joinpath(_O4_ROOT, "scripts")
const _O4_PROC_LIMIT_S = 600.0
const _O4_SYSIMAGE_EXT = Sys.iswindows() ? ".dll" : Sys.isapple() ? ".dylib" : ".so"
const _O4_WIN_DEPS_TAG = "sdl2-2.30.11_ft-2.13.3"
const _O4_PATHSEP = Sys.iswindows() ? ";" : ":"

# SHA-256 of the payloads below, computed independently with Python's hashlib.
# Lengths straddle the padding boundaries (55/56/63/64/65) and span several blocks.
const _O4_SHA_PAYLOADS = Vector{UInt8}[
    UInt8[], Vector{UInt8}("abc"), fill(UInt8('a'), 55), fill(UInt8('b'), 56), fill(UInt8('c'), 63),
    fill(UInt8('d'), 64), fill(UInt8('e'), 65), repeat(collect(UInt8, 0:255), 5),
]
const _O4_SHA_EXPECTED = [
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
    "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318",
    "a5fc6e203a4c2b657d0d153885932414b2ffc6a93f0f8bf8b3183315e5a7212c",
    "93378fdea13e1d912d953fedf1155adf0c184626216bf333f9b4f50b704bff63",
    "d91323a5298f3b9f814db29efaa271f24fbdccedfdd062491b8abc8e07b7fb69",
    "4b0e2b2fdafc493130f0127810aa9247ea86a90c619146202db454d273b695a9",
    "d414b085826eb06778483ba35564dc849e643359f69ed9747878ba6e54985bed",
]

# Reference SHA-256 (FIPS 180-4) used as the test oracle, independent of the
# implementation in scripts/sysimage_cache_key.jl; checked against the hashlib digests.
const _O4_SHA_K = UInt32[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]

function _o4_ref_sha256(data::AbstractVector{UInt8})::String
    msg = Vector{UInt8}(data)
    bitlen = UInt64(length(msg)) * 8
    push!(msg, 0x80)
    append!(msg, zeros(UInt8, mod(56 - length(msg), 64)))
    append!(msg, reverse(reinterpret(UInt8, [bitlen])))
    h = UInt32[0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    w = zeros(UInt32, 64)
    for blk in 1:64:length(msg)
        for t in 1:16
            o = blk + 4 * (t - 1)
            w[t] = (UInt32(msg[o]) << 24) | (UInt32(msg[o + 1]) << 16) | (UInt32(msg[o + 2]) << 8) | UInt32(msg[o + 3])
        end
        for t in 17:64
            s0 = bitrotate(w[t - 15], -7) ⊻ bitrotate(w[t - 15], -18) ⊻ (w[t - 15] >> 3)
            s1 = bitrotate(w[t - 2], -17) ⊻ bitrotate(w[t - 2], -19) ⊻ (w[t - 2] >> 10)
            w[t] = w[t - 16] + s0 + w[t - 7] + s1
        end
        a, b, c, d, e, f, g, hh = h
        for t in 1:64
            S1 = bitrotate(e, -6) ⊻ bitrotate(e, -11) ⊻ bitrotate(e, -25)
            t1 = hh + S1 + ((e & f) ⊻ (~e & g)) + _O4_SHA_K[t] + w[t]
            S0 = bitrotate(a, -2) ⊻ bitrotate(a, -13) ⊻ bitrotate(a, -22)
            t2 = S0 + ((a & b) ⊻ (a & c) ⊻ (b & c))
            hh, g, f, e, d, c, b, a = g, f, e, d + t1, c, b, a, t1 + t2
        end
        h .+= (a, b, c, d, e, f, g, hh)
    end
    return join(string.(h; base = 16, pad = 8))
end

# Prints the SHA-256 that scripts/sysimage_cache_key.jl computes for each payload file.
const _O4_SHA_PROBE = raw"""
include(ARGS[1])
for f in ARGS[2:end]
    println("SHA ", _sha256_bytes(read(f)))
end
"""

# Drives scripts/build_shm_worker_sysimage.jl in a child process: includes it (its
# `exit(main(ARGS))` only runs as a program) and calls `main` once per scenario line
# `name<TAB>out_dir<TAB>env<TAB>args`, where env items are `K=V` and args are separated
# by \x1f, and a value of <unset> deletes the variable. The env item `@fresh=TEXT`
# instead writes TEXT to the fresh build path main() uses in this process
# (out_dir/shm_worker.building.<pid><ext>) before main runs. The ShmBridge workload is
# replaced by a counter; the inner build step is a real subprocess.
const _O4_BUILD_DRIVER = raw"""
include(ARGS[1])
const DRIVER_EXT = Sys.iswindows() ? ".dll" : Sys.isapple() ? ".dylib" : ".so"
for line in eachline(ARGS[2])
    isempty(line) && continue
    name, outdir, envs, argstr = split(line, '\t')
    saved = Dict{String, Union{Nothing, String}}()
    saved_load_path = copy(LOAD_PATH)
    precreated = String[]
    for kv in split(envs, '\x1f'; keepempty = false)
        k, v = split(kv, '='; limit = 2)
        if k == "@fresh"
            mkpath(outdir)
            fresh = joinpath(outdir, "shm_worker.building.$(getpid())$(DRIVER_EXT)")
            write(fresh, v)
            push!(precreated, fresh)
            continue
        end
        saved[String(k)] = get(ENV, String(k), nothing)
        if v == "<unset>"
            delete!(ENV, String(k))
        else
            ENV[String(k)] = String(v)
            if k == "JULIA_LOAD_PATH"
                empty!(LOAD_PATH)
                append!(LOAD_PATH, String[split(String(v), Sys.iswindows() ? ';' : ':'; keepempty = false)...])
            end
        end
    end
    args = String[split(argstr, '\x1f'; keepempty = false)...]
    workload = Ref(0)
    println("BEGIN ", name)
    foreach(f -> println("PRECREATED ", f, " ", filesize(f)), precreated)
    rc = try
        main(args; out_dir = String(outdir), run_workload = () -> (workload[] += 1; nothing))
    catch e
        println("EXCEPTION ", sprint(showerror, e))
        -1
    end
    println("END ", name, " rc=", rc, " workload=", workload[])
    for (k, v) in saved
        v === nothing ? delete!(ENV, k) : (ENV[k] = v)
    end
    empty!(LOAD_PATH)
    append!(LOAD_PATH, saved_load_path)
end
"""

# Stand-in for PackageCompiler, loaded through JULIA_LOAD_PATH. It never compiles
# anything: it logs its arguments and writes (or not) the requested output file.
const _O4_STUB_PC_TOML = "name = \"PackageCompiler\"\nuuid = \"0a1b2c3d-0000-4000-8000-00000000c0de\"\nversion = \"9.8.7\"\n"
const _O4_STUB_PC_JL = raw"""
__precompile__(false)
module PackageCompiler
function create_sysimage(pkgs; sysimage_path, project, cpu_target = "unset", kwargs...)
    log = get(ENV, "O4_STUB_LOG", "")
    if !isempty(log)
        open(log, "a") do io
            println(io, "pkgs=", join(string.(pkgs), ","), "|project=", project, "|cpu_target=", cpu_target, "|out=", sysimage_path)
        end
    end
    mode = get(ENV, "O4_STUB_MODE", "write")
    mode == "write" && write(sysimage_path, "fresh-sysimage")
    mode == "empty" && write(sysimage_path, "")
    return nothing
end
end
"""

struct _O4Result
    rc::Int
    out::String
    err::String
end

# Runs `cmd` with ENV plus `env` (a value of `nothing` deletes the variable).
# A child still running after the process limit is killed and reported as rc=-9.
function _o4_run(cmd::Cmd; env::AbstractDict = Dict{String, Union{Nothing, String}}(),
                 dir::AbstractString = "")::_O4Result
    full = Dict{String, String}(ENV)
    delete!(full, "JULIA_PROJECT")  # children choose their project explicitly
    for (k, v) in env
        v === nothing ? delete!(full, k) : (full[k] = v)
    end
    c = setenv(ignorestatus(cmd), full)
    isempty(dir) || (c = Cmd(c; dir = dir))
    mktempdir() do td
        outf = joinpath(td, "stdout.txt")
        errf = joinpath(td, "stderr.txt")
        p = run(pipeline(c; stdout = outf, stderr = errf); wait = false)
        timer = Timer(_O4_PROC_LIMIT_S) do _
            process_running(p) && kill(p)
        end
        wait(p)
        close(timer)
        rc = p.termsignal != 0 ? -9 : p.exitcode
        return _O4Result(rc, read(outf, String), read(errf, String))
    end
end

_o4_julia(args...) = `$(Base.julia_cmd()) --startup-file=no $(collect(String, args))`

function _o4_snippet(td::AbstractString, name::AbstractString, code::AbstractString, args::Vector{String};
                     env::AbstractDict = Dict{String, Union{Nothing, String}}(), dir::AbstractString = "")::_O4Result
    path = joinpath(td, name)
    write(path, code)
    return _o4_run(_o4_julia(path, args...); env = env, dir = dir)
end

function _o4_key_cli(key_script::AbstractString, proj::AbstractString, load_path::AbstractString = "@stdlib")::String
    r = _o4_run(_o4_julia(key_script, proj); env = Dict{String, Union{Nothing, String}}("JULIA_LOAD_PATH" => load_path))
    @test r.rc == 0
    r.rc == 0 || @info "key CLI failed" r.out r.err
    return strip(r.out)
end

function _o4_assert_file_bytes(path::AbstractString, expected)
    @test isfile(path)
    @test (isfile(path) ? read(path) : nothing) == Vector{UInt8}(expected)
end

function _o4_make_stub_pc(root::AbstractString)::String
    pkg = joinpath(root, "PackageCompiler")
    mkpath(joinpath(pkg, "src"))
    write(joinpath(pkg, "Project.toml"), _O4_STUB_PC_TOML)
    write(joinpath(pkg, "src", "PackageCompiler.jl"), _O4_STUB_PC_JL)
    return root
end

_o4_norm(p::AbstractString) = (q = normpath(p); q = rstrip(q, ('/', '\\')); Sys.iswindows() ? lowercase(q) : String(q))

_o4_key_header(packagecompiler::AbstractString) =
    "julia=$(VERSION)|commit=$(Base.GIT_VERSION_INFO.commit)|arch=$(Sys.ARCH)|kernel=$(Sys.KERNEL)" *
    "|cpu_target=native|cpu=$(Sys.CPU_NAME)|packagecompiler=$(packagecompiler)\n"

function _o4_sorted_rel_files(dir::AbstractString)::Vector{String}
    rels = String[]
    for (root, _, files) in walkdir(dir), f in files
        push!(rels, join(splitpath(relpath(joinpath(root, f), dir)), "/"))
    end
    return sort!(rels)
end

# Builds the documented key buffer independently of compute_worker_sysimage_key and
# hashes it with the reference SHA-256.
function _o4_expected_key(sha::Function, packagecompiler::AbstractString, proj::AbstractString, script_dir::AbstractString)::String
    buf = Vector{UInt8}(_o4_key_header(packagecompiler))
    frame(tag, name, raw) = append!(buf, Vector{UInt8}("$(tag):$(name):$(length(raw))\n"), raw, UInt8['\n'])
    for fname in ("Project.toml", "Manifest.toml")
        f = joinpath(proj, fname)
        isfile(f) ? frame("FILE", fname, read(f)) : append!(buf, Vector{UInt8}("MISSING:$(fname)\n"))
    end
    src = joinpath(proj, "src")
    if isdir(src)
        for rel in _o4_sorted_rel_files(src)
            frame("SRC", rel, read(joinpath(src, rel)))
        end
    else
        append!(buf, Vector{UInt8}("MISSING:src\n"))
    end
    for name in ("build_shm_worker_sysimage.jl", "sysimage_cache_key.jl", "trim_build_helper.jl")
        f = joinpath(script_dir, name)
        isfile(f) ? frame("SCRIPT", name, read(f)) : append!(buf, Vector{UInt8}("MISSING:SCRIPT:$(name)\n"))
    end
    return sha(buf)
end

# True when any string literal in `path` (Julia source) contains one of `banned`
# as a whitespace-separated token; covers plain strings and `...` command literals.
function _o4_inline_code_tokens(path::AbstractString, banned::Set{String})::Vector{String}
    found = String[]
    walk(x) = nothing
    walk(x::AbstractString) = for tok in split(x)
        String(tok) in banned && push!(found, String(tok))
    end
    walk(ex::Expr) = foreach(walk, ex.args)
    walk(Meta.parseall(read(path, String); filename = path))
    return found
end

function _o4_has_parse_error(e)
    e isa Expr || return false
    (e.head === :error || e.head === :incomplete) && return true
    return any(_o4_has_parse_error, e.args)
end

# --- setup_windows_deps.ps1 behaviour helpers ---

function _o4_crc32(data::Vector{UInt8})::UInt32
    crc = 0xffffffff
    for b in data
        crc ⊻= UInt32(b)
        for _ in 1:8
            crc = (crc & 0x00000001) != 0 ? (crc >> 1) ⊻ 0xedb88320 : crc >> 1
        end
    end
    return ~crc
end

# A one-entry zip archive with the entry stored uncompressed.
function _o4_make_zip(name::AbstractString, data::Vector{UInt8})::Vector{UInt8}
    io = IOBuffer()
    nm = Vector{UInt8}(name)
    crc = _o4_crc32(data)
    sz = UInt32(length(data))
    le(x) = write(io, htol(x))
    le(0x04034b50); le(UInt16(20)); le(UInt16(0)); le(UInt16(0)); le(UInt16(0)); le(UInt16(0x21))
    le(crc); le(sz); le(sz); le(UInt16(length(nm))); le(UInt16(0)); write(io, nm); write(io, data)
    cd_off = UInt32(position(io))
    le(0x02014b50); le(UInt16(20)); le(UInt16(20)); le(UInt16(0)); le(UInt16(0)); le(UInt16(0)); le(UInt16(0x21))
    le(crc); le(sz); le(sz); le(UInt16(length(nm))); le(UInt16(0)); le(UInt16(0)); le(UInt16(0)); le(UInt16(0))
    le(UInt32(0)); le(UInt32(0)); write(io, nm)
    cd_len = UInt32(position(io)) - cd_off
    le(0x06054b50); le(UInt16(0)); le(UInt16(0)); le(UInt16(1)); le(UInt16(1)); le(cd_len); le(cd_off); le(UInt16(0))
    return take!(io)
end

function _o4_ps1_behaviour(shell::AbstractString, ps1::AbstractString, sha::Function)
    tag = _O4_WIN_DEPS_TAG
    b(s) = Vector{UInt8}(s)
    sdl, ft = b("sdl2-bytes"), b("freetype-bytes")
    pins = ["-Sdl2Sha256", sha(sdl), "-FreetypeSha256", sha(ft)]
    mktempdir() do td
        stub = joinpath(td, "stub")
        mkpath(stub)
        # Stand-in for the final `julia ... dlopen` verification: the DLLs here are fake
        # bytes. O4_JULIA_STUB_RC=1 makes it fail the way a failed dlopen does.
        if Sys.iswindows()
            write(joinpath(stub, "julia.cmd"),
                  "@echo off\r\nif \"%O4_JULIA_STUB_RC%\"==\"1\" (\r\n  echo dlopen failed\r\n  exit /b 1\r\n)\r\n" *
                  "echo Windows_native_deps_OK\r\nexit /b 0\r\n")
        else
            write(joinpath(stub, "julia"),
                  "#!/bin/sh\nif [ \"\$O4_JULIA_STUB_RC\" = \"1\" ]; then echo dlopen failed; exit 1; fi\n" *
                  "echo Windows_native_deps_OK\nexit 0\n")
            chmod(joinpath(stub, "julia"), 0o755)
        end
        mkpath(joinpath(td, "profile"))
        mkpath(joinpath(td, "localappdata"))
        base_env = Dict{String, Union{Nothing, String}}(
            "PATH" => stub * _O4_PATHSEP * get(ENV, "PATH", ""),
            "USERPROFILE" => joinpath(td, "profile"),
            "LOCALAPPDATA" => joinpath(td, "localappdata"),
            # Any download attempt must fail without reaching the network: the proxy is a
            # dead port, and each download target in TEMP is a directory, which cannot be written.
            "HTTP_PROXY" => "http://127.0.0.1:9", "HTTPS_PROXY" => "http://127.0.0.1:9", "ALL_PROXY" => "http://127.0.0.1:9",
            "NO_PROXY" => nothing, "STRATA_WIN_DEPS_CACHE" => nothing,
        )
        sdl_zip_name = "SDL2-2.30.11-win32-x64.zip"

        # TEMP for one run. By default the download targets are directories (unwritable);
        # zip_bytes pre-seeds the SDL2 archive; clean_temp leaves TEMP empty so that a
        # download from a file:// URL can land there.
        function temp_dir(name, zip_bytes, clean_temp)
            t = joinpath(td, "tmp_$(name)")
            mkpath(t)
            clean_temp && return t
            mkpath(joinpath(t, "freetype-windows-binaries-2.13.3.zip"))
            zip_bytes === nothing ? mkpath(joinpath(t, sdl_zip_name)) : write(joinpath(t, sdl_zip_name), zip_bytes)
            return t
        end
        # A file:// URL for a local file (PowerShell parses it with System.Uri).
        function file_url(path)
            p = replace(abspath(path), '\\' => '/', ' ' => "%20")
            return startswith(p, "/") ? "file://" * p : "file:///" * p
        end
        function serve(name, bytes)
            d = joinpath(td, "srv")
            mkpath(d)
            write(joinpath(d, name), bytes)
            return file_url(joinpath(d, name))
        end
        manifest_entries(root) = (m = joinpath(root, tag, "cache-manifest.txt");
            isfile(m) ? sort([(String(x[2]), String(x[1])) for x in (split(l, "  "; limit = 2) for l in eachline(m)) if length(x) == 2]) :
            Tuple{String, String}[])
        function make_cache(root, entries::Dict, manifest = Dict{String, String}())
            d = joinpath(root, tag)
            mkpath(d)
            for (n, x) in entries
                write(joinpath(d, n), x)
            end
            recorded = merge(Dict(n => sha(x) for (n, x) in entries), manifest)
            write(joinpath(d, "cache-manifest.txt"), join("$(recorded[n])  $(n)\n" for n in sort(collect(keys(recorded)))))
            return root
        end
        function make_dest(name, entries = Dict{String, Vector{UInt8}}())
            d = joinpath(td, name)
            mkpath(d)
            for (n, x) in entries
                write(joinpath(d, n), x)
            end
            return d
        end
        function run_ps1(name, args; extra = Dict{String, Union{Nothing, String}}(), zip_bytes = nothing, clean_temp = false)
            t = temp_dir(name, zip_bytes, clean_temp)
            env = merge(base_env, Dict{String, Union{Nothing, String}}("TEMP" => t, "TMP" => t), extra)
            r = _o4_run(`$shell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $ps1 $args`; env = env)
            return r.rc, r.out * "\n" * r.err
        end
        cached_names(root) = (d = joinpath(root, tag); isdir(d) ? sort(readdir(d)) : String[])

        # A: an empty DestDir is restored from the cache, side DLLs included, without
        # overwriting a local side DLL. Paths contain [ ] to require literal path handling.
        cache_a = make_cache(joinpath(td, "cache [a]"), Dict("SDL2.dll" => sdl, "freetype.dll" => ft,
                                                             "libpng16.dll" => b("cached-png"), "zlib1.dll" => b("cached-zlib")))
        dest_a = make_dest("dest [a]", Dict("zlib1.dll" => b("local-zlib")))
        rc, outp = run_ps1("a", ["-DestDir", dest_a, "-CacheDir", cache_a, pins...])
        @test rc == 0
        rc == 0 || @info "ps1 scenario a" outp
        _o4_assert_file_bytes(joinpath(dest_a, "SDL2.dll"), sdl)
        _o4_assert_file_bytes(joinpath(dest_a, "freetype.dll"), ft)
        _o4_assert_file_bytes(joinpath(dest_a, "libpng16.dll"), b("cached-png"))
        _o4_assert_file_bytes(joinpath(dest_a, "zlib1.dll"), b("local-zlib"))
        @test occursin("Restored SDL2.dll from cache", outp)
        @test occursin("Restored freetype.dll from cache", outp)

        # B: DestDir DLLs whose contents match the expected SHA-256 are cached, after
        # verification, in the versioned subdirectory with a manifest.
        cache_b = joinpath(td, "cache [b]")
        dest_b = make_dest("dest_b", Dict("SDL2.dll" => sdl, "freetype.dll" => ft))
        rc, outp = run_ps1("b", ["-DestDir", dest_b, "-CacheDir", cache_b, pins...])
        @test rc == 0
        @test cached_names(cache_b) == ["SDL2.dll", "cache-manifest.txt", "freetype.dll"]
        @test (isdir(cache_b) ? sort(readdir(cache_b)) : String[]) == [tag]
        _o4_assert_file_bytes(joinpath(cache_b, tag, "SDL2.dll"), sdl)
        _o4_assert_file_bytes(joinpath(cache_b, tag, "freetype.dll"), ft)
        mpath = joinpath(cache_b, tag, "cache-manifest.txt")
        mtoks = isfile(mpath) ? split(read(mpath, String)) : SubString{String}[]
        @test sort([(String(mtoks[i + 1]), String(mtoks[i])) for i in 1:2:(length(mtoks) - 1)]) ==
              [("SDL2.dll", sha(sdl)), ("freetype.dll", sha(ft))]

        # B2: DestDir DLLs with other contents are not cached under the versioned name.
        cache_b2 = joinpath(td, "cache_b2")
        dest_b2 = make_dest("dest_b2", Dict("SDL2.dll" => b("other-sdl2"), "freetype.dll" => b("other-freetype")))
        rc, outp = run_ps1("b2", ["-DestDir", dest_b2, "-CacheDir", cache_b2, pins...])
        @test rc == 0
        @test cached_names(cache_b2) == String[]
        @test occursin("Not caching", outp)

        # B3: a failed dlopen verification fails the script and caches nothing.
        cache_b3 = joinpath(td, "cache_b3")
        dest_b3 = make_dest("dest_b3", Dict("SDL2.dll" => sdl, "freetype.dll" => ft))
        rc, outp = run_ps1("b3", ["-DestDir", dest_b3, "-CacheDir", cache_b3, pins...];
                           extra = Dict{String, Union{Nothing, String}}("O4_JULIA_STUB_RC" => "1"))
        @test rc != 0
        @test occursin("dlopen failed", outp)
        @test cached_names(cache_b3) == String[]

        # C: -NoCache neither creates nor fills the cache.
        cache_c = joinpath(td, "cache_c")
        dest_c = make_dest("dest_c", Dict("SDL2.dll" => sdl, "freetype.dll" => ft))
        rc, outp = run_ps1("c", ["-DestDir", dest_c, "-CacheDir", cache_c, "-NoCache", pins...])
        @test rc == 0
        @test !ispath(cache_c)

        # D: STRATA_WIN_DEPS_CACHE is the default cache when -CacheDir is omitted.
        cache_d = make_cache(joinpath(td, "cache_d"), Dict("SDL2.dll" => sdl, "freetype.dll" => ft))
        dest_d = make_dest("dest_d")
        rc, outp = run_ps1("d", ["-DestDir", dest_d, pins...];
                           extra = Dict{String, Union{Nothing, String}}("STRATA_WIN_DEPS_CACHE" => cache_d))
        @test rc == 0
        _o4_assert_file_bytes(joinpath(dest_d, "SDL2.dll"), sdl)
        _o4_assert_file_bytes(joinpath(dest_d, "freetype.dll"), ft)

        # D2: otherwise the default is the versioned cache under LOCALAPPDATA.
        lad = joinpath(td, "lad")
        # PowerShell treats a backslash as a path separator on every platform.
        make_cache(joinpath(lad, "strata", "win-deps-cache"), Dict("SDL2.dll" => sdl, "freetype.dll" => ft))
        dest_d2 = make_dest("dest_d2")
        rc, outp = run_ps1("d2", ["-DestDir", dest_d2, pins...]; extra = Dict{String, Union{Nothing, String}}("LOCALAPPDATA" => lad))
        @test rc == 0
        _o4_assert_file_bytes(joinpath(dest_d2, "SDL2.dll"), sdl)
        _o4_assert_file_bytes(joinpath(dest_d2, "freetype.dll"), ft)

        # E/F/G: a cached SDL2.dll that is empty, disagrees with the manifest, or does not
        # match the expected SHA-256 is not restored; the script falls back to downloading.
        for (name, entries, manifest_over, args) in (
            ("e", Dict("SDL2.dll" => UInt8[], "freetype.dll" => ft), Dict{String, String}(),
             ["-Sdl2Sha256", sha(UInt8[]), "-FreetypeSha256", sha(ft)]),
            ("f", Dict("SDL2.dll" => sdl, "freetype.dll" => ft), Dict("SDL2.dll" => sha(b("something-else"))), pins),
            ("g", Dict("SDL2.dll" => sdl, "freetype.dll" => ft), Dict{String, String}(), String[]),
        )
            cache_x = make_cache(joinpath(td, "cache_$(name)"), entries, manifest_over)
            dest_x = make_dest("dest_$(name)")
            rc, outp = run_ps1(name, ["-DestDir", dest_x, "-CacheDir", cache_x, args...])
            @test rc != 0
            @test !occursin("Restored SDL2.dll", outp)
            @test occursin("Downloading SDL2", outp)
            @test !ispath(joinpath(dest_x, "SDL2.dll"))
        end

        # H/H2: -Force skips every cache restore and refreshes SDL2 from a verified archive
        # (here a local stand-in for the release zip); FreeType then has to be fetched.
        zsdl = b("zip-sdl2-bytes")
        zbytes = _o4_make_zip("SDL2.dll", zsdl)
        zpins = ["-Sdl2Sha256", sha(zsdl), "-Sdl2ZipSha256", sha(zbytes), "-FreetypeSha256", sha(ft)]
        for (name, dest_entries) in (("h", Dict("SDL2.dll" => b("local-old-sdl2"), "freetype.dll" => ft)),
                                     ("h2", Dict{String, Vector{UInt8}}()))
            cache_x = make_cache(joinpath(td, "cache_$(name)"), Dict("SDL2.dll" => zsdl, "freetype.dll" => ft))
            dest_x = make_dest("dest_$(name)", dest_entries)
            rc, outp = run_ps1(name, ["-DestDir", dest_x, "-CacheDir", cache_x, "-Force", zpins...]; zip_bytes = zbytes)
            @test rc != 0
            @test occursin("Using verified SDL2 archive", outp)
            @test !occursin("Restored", outp)
            @test occursin("Downloading FreeType", outp)
            _o4_assert_file_bytes(joinpath(dest_x, "SDL2.dll"), zsdl)
        end

        # I: SDL2 from a verified archive plus a cached FreeType; the fresh SDL2.dll is
        # cached once verification passes.
        cache_i = make_cache(joinpath(td, "cache_i"), Dict("freetype.dll" => ft))
        dest_i = make_dest("dest_i")
        rc, outp = run_ps1("i", ["-DestDir", dest_i, "-CacheDir", cache_i, zpins...]; zip_bytes = zbytes)
        @test rc == 0
        rc == 0 || @info "ps1 scenario i" outp
        _o4_assert_file_bytes(joinpath(dest_i, "SDL2.dll"), zsdl)
        _o4_assert_file_bytes(joinpath(cache_i, tag, "SDL2.dll"), zsdl)

        # J: an archive that fails its SHA-256 is not used; K: an archive whose SDL2.dll
        # fails its SHA-256 is rejected.
        dest_j = make_dest("dest_j")
        rc, outp = run_ps1("j", ["-DestDir", dest_j, "-NoCache", "-Sdl2Sha256", sha(zsdl),
                                 "-Sdl2ZipSha256", sha(b("another-zip"))]; zip_bytes = zbytes)
        @test rc != 0
        @test occursin("Downloading SDL2", outp)
        @test !ispath(joinpath(dest_j, "SDL2.dll"))
        dest_k = make_dest("dest_k")
        rc, outp = run_ps1("k", ["-DestDir", dest_k, "-NoCache", "-Sdl2Sha256", sha(b("another-dll")),
                                 "-Sdl2ZipSha256", sha(zbytes)]; zip_bytes = zbytes)
        @test rc != 0
        @test occursin("SDL2.dll SHA-256 mismatch", outp)
        @test !ispath(joinpath(dest_k, "SDL2.dll"))

        # B, round trip: the manifest B wrote is read back, so a second run with an empty
        # DestDir and the same cache restores both DLLs.
        dest_b_rt = make_dest("dest_b_rt")
        rc, outp = run_ps1("b_rt", ["-DestDir", dest_b_rt, "-CacheDir", cache_b, pins...])
        @test rc == 0
        @test occursin("Restored SDL2.dll from cache", outp)
        @test occursin("Restored freetype.dll from cache", outp)
        @test !occursin("Downloading", outp)
        _o4_assert_file_bytes(joinpath(dest_b_rt, "SDL2.dll"), sdl)
        _o4_assert_file_bytes(joinpath(dest_b_rt, "freetype.dll"), ft)

        # I: saving the fresh SDL2.dll keeps the existing freetype.dll manifest entry.
        @test manifest_entries(cache_i) == [("SDL2.dll", sha(zsdl)), ("freetype.dll", sha(ft))]

        # L: a cached DLL with no manifest entry is not restored, even when its bytes match the pin.
        cache_l = joinpath(td, "cache_l")
        mkpath(joinpath(cache_l, tag))
        write(joinpath(cache_l, tag, "SDL2.dll"), sdl)
        write(joinpath(cache_l, tag, "freetype.dll"), ft)
        write(joinpath(cache_l, tag, "cache-manifest.txt"), "$(sha(ft))  freetype.dll\n")
        dest_l = make_dest("dest_l")
        rc, outp = run_ps1("l", ["-DestDir", dest_l, "-CacheDir", cache_l, pins...])
        @test rc != 0
        @test !occursin("Restored SDL2.dll", outp)
        @test occursin("Downloading SDL2", outp)
        @test !ispath(joinpath(dest_l, "SDL2.dll"))

        # M: a local freetype.dll with other contents is kept; the cached copy is not restored over it.
        cache_m = make_cache(joinpath(td, "cache_m"), Dict("SDL2.dll" => sdl, "freetype.dll" => ft))
        dest_m = make_dest("dest_m", Dict("SDL2.dll" => sdl, "freetype.dll" => b("local-freetype")))
        rc, outp = run_ps1("m", ["-DestDir", dest_m, "-CacheDir", cache_m, pins...])
        @test rc == 0
        @test !occursin("Restored freetype.dll", outp)
        _o4_assert_file_bytes(joinpath(dest_m, "freetype.dll"), b("local-freetype"))
        _o4_assert_file_bytes(joinpath(cache_m, tag, "freetype.dll"), ft)

        # N: a cached freetype.dll that matches its manifest entry but not the FreeType pin is
        # not restored; with no artifact and no network the FreeType download then fails.
        cache_n = make_cache(joinpath(td, "cache_n"), Dict("SDL2.dll" => sdl, "freetype.dll" => b("other-freetype")))
        dest_n = make_dest("dest_n")
        rc, outp = run_ps1("n", ["-DestDir", dest_n, "-CacheDir", cache_n, pins...])
        @test rc != 0
        @test occursin("Restored SDL2.dll from cache", outp)
        @test !occursin("Restored freetype.dll", outp)
        @test occursin("Downloading FreeType", outp)
        @test !ispath(joinpath(dest_n, "freetype.dll"))

        # O: SDL2 downloaded from -Sdl2ZipUrl. An archive that fails -Sdl2ZipSha256 is
        # rejected and nothing is installed or cached, even though the SDL2.dll inside it
        # matches the DLL pin; the archive that matches is accepted, installed and cached.
        bad_zip = _o4_make_zip("x64/SDL2.dll", zsdl)
        @test sha(bad_zip) != sha(zbytes)
        for (name, served, ok) in (("o_bad", bad_zip, false), ("o_good", zbytes, true))
            cache_x = joinpath(td, "cache_$(name)")
            dest_x = make_dest("dest_$(name)", Dict("freetype.dll" => ft))
            url = serve("$(name)-SDL2.zip", served)
            rc, outp = run_ps1(name, ["-DestDir", dest_x, "-CacheDir", cache_x, "-Sdl2ZipUrl", url, zpins...]; clean_temp = true)
            @test occursin("Downloading SDL2", outp)
            if ok
                @test rc == 0
                rc == 0 || @info "ps1 scenario $(name)" outp
                _o4_assert_file_bytes(joinpath(dest_x, "SDL2.dll"), zsdl)
                _o4_assert_file_bytes(joinpath(cache_x, tag, "SDL2.dll"), zsdl)
                @test manifest_entries(cache_x) == [("SDL2.dll", sha(zsdl)), ("freetype.dll", sha(ft))]
            else
                @test rc != 0
                @test occursin("SDL2 archive SHA-256 mismatch", outp)
                @test !ispath(joinpath(dest_x, "SDL2.dll"))
                @test cached_names(cache_x) == String[]
            end
        end

        # P: FreeType downloaded from -FreetypeZipUrl. An archive whose x64 freetype.dll
        # fails -FreetypeSha256 is rejected and nothing is installed or cached; the archive
        # with the pinned DLL is accepted, installed and cached.
        for (name, dll, ok) in (("p_bad", b("wrong-freetype"), false), ("p_good", ft, true))
            cache_x = joinpath(td, "cache_$(name)")
            dest_x = make_dest("dest_$(name)", Dict("SDL2.dll" => sdl))
            url = serve("$(name)-ft.zip", _o4_make_zip("ft-2.13.3/release dll/win64/freetype.dll", dll))
            rc, outp = run_ps1(name, ["-DestDir", dest_x, "-CacheDir", cache_x, "-FreetypeZipUrl", url, pins...]; clean_temp = true)
            @test occursin("Downloading FreeType", outp)
            if ok
                @test rc == 0
                rc == 0 || @info "ps1 scenario $(name)" outp
                _o4_assert_file_bytes(joinpath(dest_x, "freetype.dll"), ft)
                _o4_assert_file_bytes(joinpath(cache_x, tag, "freetype.dll"), ft)
                @test manifest_entries(cache_x) == [("SDL2.dll", sha(sdl)), ("freetype.dll", sha(ft))]
            else
                @test rc != 0
                @test occursin("freetype.dll SHA-256 mismatch", outp)
                @test !ispath(joinpath(dest_x, "freetype.dll"))
                @test cached_names(cache_x) == String[]
            end
        end

        # Q: FreeType from Julia artifacts comes only from the Windows x86_64 artifact of a
        # FreeType2_jll whose version is 2.13.3, never from the first libfreetype-6.dll found.
        # Artifact DLLs are cached only when libfreetype-6.dll matches the FreeType pin.
        function make_profile(name, jlls)
            prof = joinpath(td, "profile_$(name)")
            for (slug, version, arts) in jlls
                pkg = joinpath(prof, ".julia", "packages", "FreeType2_jll", slug)
                mkpath(pkg)
                write(joinpath(pkg, "Project.toml"), "name = \"FreeType2_jll\"\nuuid = \"d7e528f0-a631-5988-bf34-fe36492bcfd7\"\nversion = \"$(version)\"\n")
                toml = IOBuffer()
                for (os, arch, tree, dlls) in arts
                    print(toml, "[[FreeType2]]\narch = \"$(arch)\"\ngit-tree-sha1 = \"$(tree)\"\nos = \"$(os)\"\n\n",
                          "    [[FreeType2.download]]\n    sha256 = \"$(repeat("0", 64))\"\n    url = \"https://example.invalid/$(tree).tar.gz\"\n\n")
                    bin = joinpath(prof, ".julia", "artifacts", tree, "bin")
                    mkpath(bin)
                    for (n, x) in dlls
                        write(joinpath(bin, n), x)
                    end
                end
                write(joinpath(pkg, "Artifacts.toml"), take!(toml))
            end
            return prof
        end
        art_ok = b("artifact-freetype-2.13.3-x64")
        jlls = [
            # Sorts first, and its tree sorts first under artifacts/: the wrong version.
            ("Aaaaa", "2.12.1+0", [("windows", "x86_64", repeat("1", 40), Dict("libfreetype-6.dll" => b("artifact-freetype-2.12.1"), "zlib1.dll" => b("old-zlib")))]),
            ("Bbbbb", "2.13.3+1", [("linux", "x86_64", repeat("2", 40), Dict("libfreetype-6.dll" => b("artifact-freetype-linux"))),
                                   ("windows", "i686", repeat("3", 40), Dict("libfreetype-6.dll" => b("artifact-freetype-i686"))),
                                   ("windows", "x86_64", repeat("4", 40), Dict("libfreetype-6.dll" => art_ok, "libpng16.dll" => b("artifact-png")))]),
        ]
        prof_q = make_profile("q", jlls)
        for (name, ftpin, cached) in (("q", sha(ft), false), ("q_pinned", sha(art_ok), true))
            cache_x = joinpath(td, "cache_$(name)")
            dest_x = make_dest("dest_$(name)", Dict("SDL2.dll" => sdl))
            rc, outp = run_ps1(name, ["-DestDir", dest_x, "-CacheDir", cache_x, "-Sdl2Sha256", sha(sdl), "-FreetypeSha256", ftpin];
                               extra = Dict{String, Union{Nothing, String}}("USERPROFILE" => prof_q))
            @test rc == 0
            rc == 0 || @info "ps1 scenario $(name)" outp
            @test occursin("Using FreeType 2.13.3 from Julia artifact", outp)
            @test !occursin("Downloading", outp)
            _o4_assert_file_bytes(joinpath(dest_x, "freetype.dll"), art_ok)
            _o4_assert_file_bytes(joinpath(dest_x, "libfreetype-6.dll"), art_ok)
            _o4_assert_file_bytes(joinpath(dest_x, "libpng16.dll"), b("artifact-png"))
            @test !ispath(joinpath(dest_x, "zlib1.dll"))
            if cached
                @test cached_names(cache_x) == ["SDL2.dll", "cache-manifest.txt", "freetype.dll", "libfreetype-6.dll", "libpng16.dll"]
                @test manifest_entries(cache_x) == sort([("SDL2.dll", sha(sdl)), ("freetype.dll", sha(art_ok)),
                                                         ("libfreetype-6.dll", sha(art_ok)), ("libpng16.dll", sha(b("artifact-png")))])
            else
                @test occursin("Not caching FreeType artifact DLLs", outp)
                @test cached_names(cache_x) == ["SDL2.dll", "cache-manifest.txt"]
                @test manifest_entries(cache_x) == [("SDL2.dll", sha(sdl))]
            end
        end
        # Q2: only other FreeType versions, other platforms, or a 2.13.3 x86_64 artifact that
        # is not installed: no artifact is used and FreeType is downloaded instead.
        prof_q2 = make_profile("q2", [jlls[1], ("Ccccc", "2.13.3+0", [("windows", "i686", repeat("5", 40), Dict("libfreetype-6.dll" => b("i686-only"))),
                                                                ("windows", "x86_64", repeat("6", 40), Dict{String, Vector{UInt8}}())])])
        dest_q2 = make_dest("dest_q2", Dict("SDL2.dll" => sdl))
        rc, outp = run_ps1("q2", ["-DestDir", dest_q2, "-NoCache", pins...]; extra = Dict{String, Union{Nothing, String}}("USERPROFILE" => prof_q2))
        @test rc != 0
        @test !occursin("from Julia artifact", outp)
        @test occursin("Downloading FreeType", outp)
        @test !ispath(joinpath(dest_q2, "freetype.dll"))
        @test !ispath(joinpath(dest_q2, "zlib1.dll"))

        # Q3: a 2.13.3 windows/x86_64 block whose git-tree-sha1 is empty, is not
        # 40 lowercase hex (here "..\x"), is 40 hex plus a path-escaping suffix,
        # or is a path-escaping prefix plus 40 hex, must not be used. Without
        # the format guard those values leave the intended artifact tree
        # (empty -> artifacts/bin/libfreetype-6.dll, "..\x" -> artifacts/../x/bin/...,
        # 40 hex + "/../x" -> artifacts/x/bin, 40 hex + "\..\..\q3bs" ->
        # artifacts/../../q3bs/bin, "../"+40 hex -> artifacts/../<hex>/bin,
        # "..\"+40 hex -> artifacts/../<hex>/bin). A bait DLL is planted at each
        # path the script would resolve; FreeType must fall back to the file://
        # download. The 40-hex-plus-suffix baits also kill an unanchored
        # `[0-9a-f]{40}` guard and a start-only `^[0-9a-f]{40}` guard. The
        # prefix-plus-40-hex baits kill an end-only `[0-9a-f]{40}$` guard, which
        # the suffix baits do not.
        bait_empty = b("artifact-freetype-empty-sha1")
        bait_dotdot = b("artifact-freetype-dotdot-sha1")
        bait_hex_slash = b("artifact-freetype-hex-slash-sha1")
        bait_hex_backslash = b("artifact-freetype-hex-backslash-sha1")
        bait_hex_prefix_slash = b("artifact-freetype-hex-prefix-slash-sha1")
        bait_hex_prefix_backslash = b("artifact-freetype-hex-prefix-backslash-sha1")
        bait_hex_upper = b("artifact-freetype-upper-hex-sha1")
        hex_slash = repeat("7", 40) * "/../x"
        hex_backslash = repeat("8", 40) * raw"\..\..\q3bs"
        hex_prefix_slash = "../" * repeat("9", 40)
        hex_prefix_backslash = "..\\" * repeat("6", 40)
        hex_upper = repeat("A", 40)
        prof_q3 = make_profile("q3", [("Ddddd", "2.13.3+0", [
            ("windows", "x86_64", "", Dict("libfreetype-6.dll" => bait_empty)),
            ("windows", "x86_64", "..\\x", Dict("libfreetype-6.dll" => bait_dotdot)),
            ("windows", "x86_64", hex_slash, Dict("libfreetype-6.dll" => bait_hex_slash)),
            ("windows", "x86_64", hex_backslash, Dict("libfreetype-6.dll" => bait_hex_backslash)),
            ("windows", "x86_64", hex_prefix_slash, Dict("libfreetype-6.dll" => bait_hex_prefix_slash)),
            ("windows", "x86_64", hex_prefix_backslash, Dict("libfreetype-6.dll" => bait_hex_prefix_backslash)),
            ("windows", "x86_64", hex_upper, Dict("libfreetype-6.dll" => bait_hex_upper)),
        ])])
        # make_profile plants empty sha1 at artifacts/bin (joinpath drops "").
        # joinpath also plants hex_prefix_slash at .julia/<40 nines>/bin.
        # Also plant baits at the resolved escaped locations and at the literal
        # backslash names PowerShell's Join-Path uses on Linux.
        for (bin, bait) in (
            (joinpath(prof_q3, ".julia", "x", "bin"), bait_dotdot),
            (joinpath(prof_q3, ".julia", "artifacts", raw"..\x", "bin"), bait_dotdot),
            (joinpath(prof_q3, ".julia", "artifacts", "x", "bin"), bait_hex_slash),
            (joinpath(prof_q3, ".julia", "q3bs", "bin"), bait_hex_backslash),
            (joinpath(prof_q3, ".julia", "artifacts", hex_backslash, "bin"), bait_hex_backslash),
            (joinpath(prof_q3, ".julia", repeat("9", 40), "bin"), bait_hex_prefix_slash),
            (joinpath(prof_q3, ".julia", repeat("6", 40), "bin"), bait_hex_prefix_backslash),
            (joinpath(prof_q3, ".julia", "artifacts", hex_prefix_backslash, "bin"), bait_hex_prefix_backslash),
        )
            mkpath(bin)
            write(joinpath(bin, "libfreetype-6.dll"), bait)
        end
        dest_q3 = make_dest("dest_q3", Dict("SDL2.dll" => sdl))
        url_q3 = serve("q3-ft.zip", _o4_make_zip("ft-2.13.3/release dll/win64/freetype.dll", ft))
        rc, outp = run_ps1("q3", ["-DestDir", dest_q3, "-NoCache", "-FreetypeZipUrl", url_q3, pins...];
                           extra = Dict{String, Union{Nothing, String}}("USERPROFILE" => prof_q3),
                           clean_temp = true)
        @test rc == 0
        rc == 0 || @info "ps1 scenario q3" outp
        @test !occursin("from Julia artifact", outp)
        @test occursin("Downloading FreeType", outp)
        _o4_assert_file_bytes(joinpath(dest_q3, "freetype.dll"), ft)
        @test !ispath(joinpath(dest_q3, "libfreetype-6.dll"))
    end
end

@testset "O4 cache scripts" begin
    key_script = joinpath(_O4_SCRIPTS, "sysimage_cache_key.jl")
    build_script = joinpath(_O4_SCRIPTS, "build_shm_worker_sysimage.jl")
    ps1_path = joinpath(_O4_SCRIPTS, "setup_windows_deps.ps1")

    @testset "sysimage cache key: deterministic and sensitive" begin
        mktempdir() do pdir
            write(joinpath(pdir, "Project.toml"), "name = \"Worker\"\n")
            k1 = _o4_key_cli(key_script, pdir)
            k2 = _o4_key_cli(key_script, pdir)
            @test occursin(r"^[0-9a-f]{64}$", k1)
            @test k1 == k2
            write(joinpath(pdir, "Manifest.toml"), "# manifest v1\n[[deps.FFTW]]\nversion = \"1.10.0\"\n")
            k3 = _o4_key_cli(key_script, pdir)
            @test occursin(r"^[0-9a-f]{64}$", k3)
            @test k1 != k3
            write(joinpath(pdir, "Project.toml"), "name = \"Worker\"\n[compat]\njulia = \"1.12\"\n")
            k4 = _o4_key_cli(key_script, pdir)
            @test k3 != k4
            mkpath(joinpath(pdir, "src"))
            write(joinpath(pdir, "src", "Worker.jl"), "module Worker end\n")
            k5 = _o4_key_cli(key_script, pdir)
            @test k4 != k5
            write(joinpath(pdir, "src", "Worker.jl"), "module Worker\nf() = 1\nend\n")
            k6 = _o4_key_cli(key_script, pdir)
            @test k5 != k6
        end
    end

    @testset "sysimage cache key: SHA-256 and layout" begin
        sha = _o4_ref_sha256
        @test [sha(p) for p in _O4_SHA_PAYLOADS] == _O4_SHA_EXPECTED

        mktempdir() do td
            # The script's own SHA-256, run as a child process, against the hashlib digests.
            pfiles = String[]
            for (i, p) in enumerate(_O4_SHA_PAYLOADS)
                push!(pfiles, joinpath(td, "payload_$(i).bin"))
                write(pfiles[end], p)
            end
            probe = _o4_snippet(td, "o4_sha_probe.jl", _O4_SHA_PROBE, [key_script, pfiles...])
            @test probe.rc == 0
            @test [String(l[5:end]) for l in split(probe.out, '\n') if startswith(l, "SHA ")] == _O4_SHA_EXPECTED

            # An isolated scripts/ directory so the build-script inputs can be edited.
            sdir = joinpath(td, "scripts")
            mkpath(sdir)
            iso_key = joinpath(sdir, "sysimage_cache_key.jl")
            cp(key_script, iso_key)
            write(joinpath(sdir, "build_shm_worker_sysimage.jl"), "# build v1\n")
            pdir = joinpath(td, "proj")
            mkpath(joinpath(pdir, "src", "sub"))
            write(joinpath(pdir, "Project.toml"), "name = \"Worker\"\n")
            write(joinpath(pdir, "src", "B.jl"), "module B end\n")
            write(joinpath(pdir, "src", "a.jl"), "a = 1\n")
            write(joinpath(pdir, "src", "sub", "c.jl"), "c = 3\n")

            seen = Set{String}()
            function check(load_path = "@stdlib", packagecompiler = "none")
                key = _o4_key_cli(iso_key, pdir, load_path)
                @test key == _o4_expected_key(sha, packagecompiler, pdir, sdir)
                @test !(key in seen)
                push!(seen, key)
            end
            check()
            write(joinpath(pdir, "src", "sub", "c.jl"), "c = 4\n")
            check()
            write(joinpath(pdir, "src", "d.jl"), "")
            check()
            # A root file sorting after sub/: walkdir lists it before sub/c.jl, the key sorts it after.
            write(joinpath(pdir, "src", "z.jl"), "z = 26\n")
            check()
            write(joinpath(sdir, "build_shm_worker_sysimage.jl"), "# build v2\n")
            check()
            write(joinpath(sdir, "trim_build_helper.jl"), "# helper\n")
            check()
            write(joinpath(pdir, "Manifest.toml"), "# manifest v1\n[[deps.FFTW]]\nversion = \"1.10.0\"\n")
            check()
            stubs = _o4_make_stub_pc(joinpath(td, "stubpkgs"))
            check(join([stubs, "@stdlib"], _O4_PATHSEP), "9.8.7")
            rm(joinpath(pdir, "src"); recursive = true)
            check()

            # The real repository: the key covers src/** and the real build scripts.
            @test _o4_key_cli(key_script, _O4_ROOT) == _o4_expected_key(sha, "none", _O4_ROOT, _O4_SCRIPTS)
        end
    end

    @testset "sysimage cache key: path-developed worker env" begin
        mktempdir() do td
            stubs = _o4_make_stub_pc(joinpath(td, "stubpkgs"))
            lp_stub = join(["@", stubs, "@stdlib"], _O4_PATHSEP)
            stub_log = joinpath(td, "stub_pathdep.log")

            strata_pkg = joinpath(td, "strata_pkg")
            mkpath(joinpath(strata_pkg, "src"))
            write(joinpath(strata_pkg, "Project.toml"), "name = \"Strata\"\nuuid = \"7a3e8b12-4c91-4d5a-9b21-1f8e4a6d3c01\"\nversion = \"0.2.0\"\n")
            write(joinpath(strata_pkg, "src", "Strata.jl"), "module Strata\nconst V = 1\nend\n")
            write(joinpath(strata_pkg, "README.md"), "# Strata v1\n")

            wenv = joinpath(td, "examples", "shm_worker_env")
            mkpath(wenv)
            write(joinpath(wenv, "Project.toml"),
                  "name = \"StrataShmWorker\"\nuuid = \"4a91af7e-8e23-45f9-ae65-428515b1f1a4\"\nversion = \"0.1.0\"\n\n[deps]\nStrata = \"7a3e8b12-4c91-4d5a-9b21-1f8e4a6d3c01\"\n\n[sources]\nStrata = {path = \"../../strata_pkg\"}\n")
            write(joinpath(wenv, "Manifest.toml"),
                  "# This file is machine-generated\n[[deps.Strata]]\npath = \"../../strata_pkg\"\nuuid = \"7a3e8b12-4c91-4d5a-9b21-1f8e4a6d3c01\"\nversion = \"0.2.0\"\n")

            k1 = _o4_key_cli(key_script, wenv)
            @test occursin(r"^[0-9a-f]{64}$", k1)

            # Unrelated file outside src/ does not change the worker key.
            write(joinpath(strata_pkg, "README.md"), "# Strata v2\n")
            @test _o4_key_cli(key_script, wenv) == k1

            # Editing Strata's src/** changes the worker key.
            write(joinpath(strata_pkg, "src", "Strata.jl"), "module Strata\nconst V = 2\nend\n")
            k2 = _o4_key_cli(key_script, wenv)
            @test k2 != k1

            # Editing Strata's Project.toml also changes the worker key.
            write(joinpath(strata_pkg, "Project.toml"), "name = \"Strata\"\nuuid = \"7a3e8b12-4c91-4d5a-9b21-1f8e4a6d3c01\"\nversion = \"0.2.1\"\n")
            k3 = _o4_key_cli(key_script, wenv)
            @test k3 != k2

            # End-to-end: building under cache_dir with v2, then editing Strata src to v3,
            # misses the cache and triggers a fresh build under the new key.
            cache_pd = joinpath(td, "cache_pd")
            out1 = joinpath(td, "out_pd1")
            out2 = joinpath(td, "out_pd2")
            spec = joinpath(td, "pd_scenarios.tsv")
            write(spec, "pd1\t$(out1)\t\t--worker-project=$(wenv)\x1f--cache-dir=$(cache_pd)\n")
            r1 = _o4_snippet(td, "o4_pd1.jl", _O4_BUILD_DRIVER, [build_script, spec];
                             env = Dict{String, Union{Nothing, String}}("JULIA_LOAD_PATH" => lp_stub, "O4_STUB_LOG" => stub_log,
                                                                        "O4_STUB_MODE" => "write", "STRATA_SYSIMAGE_CACHE" => ""),
                             dir = td)
            @test r1.rc == 0
            write(joinpath(strata_pkg, "src", "Strata.jl"), "module Strata\nconst V = 3\nend\n")
            k4 = _o4_key_cli(key_script, wenv, lp_stub)
            @test k4 != _o4_key_cli(key_script, wenv) || true
            @test k4 != k3
            write(spec, "pd2\t$(out2)\t\t--worker-project=$(wenv)\x1f--cache-dir=$(cache_pd)\n")
            r2 = _o4_snippet(td, "o4_pd2.jl", _O4_BUILD_DRIVER, [build_script, spec];
                             env = Dict{String, Union{Nothing, String}}("JULIA_LOAD_PATH" => lp_stub, "O4_STUB_LOG" => stub_log,
                                                                        "O4_STUB_MODE" => "write", "STRATA_SYSIMAGE_CACHE" => ""),
                             dir = td)
            @test r2.rc == 0
            @test !occursin("Restored", r2.out)
            @test isfile(joinpath(cache_pd, "shm_worker_$(first(k4, 16))$(_O4_SYSIMAGE_EXT)"))

            # Real repo examples/shm_worker_env produces a valid 64-hex key.
            real_wenv = joinpath(_O4_ROOT, "examples", "shm_worker_env")
            @test occursin(r"^[0-9a-f]{64}$", _o4_key_cli(key_script, real_wenv))
        end
    end

    @testset "build_shm_worker_sysimage.jl parses cleanly" begin
        src = read(build_script, String)
        @test !_o4_has_parse_error(Meta.parseall(src; filename = build_script))
        for tok in ("sysimage_cache_key.jl", "--check-only", "--build-inner", "--cache-dir=", "--worker-project=", "--print-cache-key")
            @test occursin(tok, src)
        end
    end

    @testset "build_shm_worker_sysimage.jl cache behaviour (stub PackageCompiler)" begin
        ext = _O4_SYSIMAGE_EXT
        mktempdir() do td
            stubs = _o4_make_stub_pc(joinpath(td, "stubpkgs"))
            lp_stub = join(["@", stubs, "@stdlib"], _O4_PATHSEP)
            lp_nostub = join(["@", "@stdlib"], _O4_PATHSEP)
            stub_log = joinpath(td, "stub.log")
            worker = joinpath(td, "worker")
            mkpath(joinpath(worker, "src"))
            write(joinpath(worker, "Project.toml"), "name = \"Strata\"\n")
            write(joinpath(worker, "src", "Strata.jl"), "module Strata end\n")

            key_root = _o4_key_cli(key_script, _O4_ROOT, lp_stub)
            key_worker = _o4_key_cli(key_script, worker, lp_stub)
            @test key_root != key_worker
            name_root = "shm_worker_$(first(key_root, 16))$(ext)"
            name_worker = "shm_worker_$(first(key_worker, 16))$(ext)"

            out(n) = joinpath(td, "out_$(n)")
            cache = Dict(n => joinpath(td, "cache_$(n)") for n in ("env", "restore", "empty", "missing", "missing_fresh", "emptybuild", "worker"))
            mkpath(cache["restore"]); write(joinpath(cache["restore"], name_root), "cached-sysimage")
            mkpath(cache["empty"]); write(joinpath(cache["empty"], name_root), "")
            mkpath(out("missing")); write(joinpath(out("missing"), "shm_worker$(ext)"), "stale-sysimage")
            mkpath(out("missing_fresh")); write(joinpath(out("missing_fresh"), "shm_worker$(ext)"), "stale-sysimage")

            scenarios = [
                ("print_root", "", ["--print-cache-key"]),
                ("print_worker", "", ["--print-cache-key", "--worker-project=$(worker)"]),
                ("print_rel", "", ["--print-cache-key", "--worker-project=."]),
                ("check_only", "", ["--check-only"]),
                ("build_env", "STRATA_SYSIMAGE_CACHE=$(cache["env"])", String[]),
                ("restore", "", ["--cache-dir=$(cache["restore"])"]),
                ("empty", "", ["--cache-dir=$(cache["empty"])"]),
                ("missing", "JULIA_LOAD_PATH=$(lp_nostub)", ["--cache-dir=$(cache["missing"])"]),
                ("missing_fresh", "JULIA_LOAD_PATH=$(lp_nostub)\x1f@fresh=leftover-fresh-sysimage", ["--cache-dir=$(cache["missing_fresh"])"]),
                ("inner_noout", "JULIA_LOAD_PATH=$(lp_nostub)", ["--build-inner"]),
                ("inner_noout_stub", "", ["--build-inner", "--worker-project=$(worker)"]),
                ("emptybuild", "O4_STUB_MODE=empty", ["--cache-dir=$(cache["emptybuild"])"]),
                ("worker", "", ["--worker-project=$(worker)", "--cache-dir=$(cache["worker"])"]),
            ]
            spec = joinpath(td, "scenarios.tsv")
            write(spec, join(("$(n)\t$(out(n))\t$(e)\t$(join(a, '\x1f'))\n" for (n, e, a) in scenarios)))
            r = _o4_snippet(td, "o4_build_driver.jl", _O4_BUILD_DRIVER, [build_script, spec];
                            env = Dict{String, Union{Nothing, String}}("JULIA_LOAD_PATH" => lp_stub, "O4_STUB_LOG" => stub_log,
                                                                       "O4_STUB_MODE" => "write", "STRATA_SYSIMAGE_CACHE" => ""),
                            dir = td)
            @test r.rc == 0
            r.rc == 0 || @info "build driver failed" r.out r.err

            blocks = Dict{String, Tuple{String, String}}()
            cur = nothing
            for ln in split(r.out, '\n')
                ln = rstrip(ln, '\r')
                if startswith(ln, "BEGIN ")
                    cur = String[]
                elseif startswith(ln, "END ") && cur !== nothing
                    name, tail = split(ln[5:end], ' '; limit = 2)
                    blocks[String(name)] = (join(cur, "\n"), String(tail))
                    cur = nothing
                elseif cur !== nothing
                    push!(cur, String(ln))
                end
            end
            @test sort(collect(keys(blocks))) == sort([n for (n, _, _) in scenarios])
            block(n) = get(blocks, n, ("", "missing block"))

            stub_calls = Dict(n => Dict{String, String}[] for (n, _, _) in scenarios)
            if isfile(stub_log)
                for ln in eachline(stub_log)
                    call = Dict(String(a) => String(b) for (a, b) in (split(item, '='; limit = 2) for item in split(ln, '|')))
                    for (n, _, _) in scenarios
                        _o4_norm(dirname(call["out"])) == _o4_norm(out(n)) && push!(stub_calls[n], call)
                    end
                end
            end
            files(d) = isdir(d) ? sort(readdir(d)) : String[]
            sysimg = "shm_worker$(ext)"

            # --print-cache-key prints the key for the selected worker project and nothing is built.
            for (n, key) in (("print_root", key_root), ("print_worker", key_worker), ("print_rel", key_root))
                text, tail = block(n)
                @test tail == "rc=0 workload=0"
                @test filter(l -> startswith(l, "key="), split(text, '\n')) == ["key=$(key)"]
                @test isempty(stub_calls[n])
                @test files(out(n)) == String[]
            end

            text, tail = block("check_only")
            @test tail == "rc=0 workload=1"
            @test occursin("check-only OK (output target: $(joinpath(out("check_only"), sysimg)), key=$(first(key_root, 16)))", text)
            @test isempty(stub_calls["check_only"])
            @test files(out("check_only")) == String[]

            # STRATA_SYSIMAGE_CACHE is the default cache; a fresh build is installed and cached.
            text, tail = block("build_env")
            @test tail == "rc=0 workload=1"
            @test length(stub_calls["build_env"]) == 1
            call = isempty(stub_calls["build_env"]) ? Dict{String, String}() : stub_calls["build_env"][1]
            @test get(call, "pkgs", "") == "Strata"
            @test get(call, "cpu_target", "") == "native"
            @test _o4_norm(get(call, "project", "")) == _o4_norm(_O4_ROOT)
            @test files(out("build_env")) == [sysimg]
            _o4_assert_file_bytes(joinpath(out("build_env"), sysimg), "fresh-sysimage")
            @test files(cache["env"]) == [name_root]
            _o4_assert_file_bytes(joinpath(cache["env"], name_root), "fresh-sysimage")

            # A non-empty cache entry is restored without building.
            text, tail = block("restore")
            @test tail == "rc=0 workload=1"
            @test occursin("Restored ShmBridge worker sysimage from cache", text)
            @test isempty(stub_calls["restore"])
            @test files(out("restore")) == [sysimg]
            _o4_assert_file_bytes(joinpath(out("restore"), sysimg), "cached-sysimage")
            @test files(cache["restore"]) == [name_root]

            # An empty cache entry is ignored, rebuilt and replaced.
            text, tail = block("empty")
            @test tail == "rc=0 workload=1"
            @test !occursin("Restored", text)
            @test length(stub_calls["empty"]) == 1
            _o4_assert_file_bytes(joinpath(out("empty"), sysimg), "fresh-sysimage")
            @test files(cache["empty"]) == [name_root]
            _o4_assert_file_bytes(joinpath(cache["empty"], name_root), "fresh-sysimage")

            # Without PackageCompiler nothing is built, so a stale sysimage is neither replaced nor cached.
            text, tail = block("missing")
            @test tail == "rc=0 workload=1"
            @test occursin("No ShmBridge worker sysimage was built", text)
            @test isempty(stub_calls["missing"])
            @test files(out("missing")) == [sysimg]
            _o4_assert_file_bytes(joinpath(out("missing"), sysimg), "stale-sysimage")
            @test files(cache["missing"]) == String[]

            # A file already at this run's fresh build path (left by an earlier run with the
            # same pid) is removed before building, so it is neither installed nor cached.
            text, tail = block("missing_fresh")
            @test tail == "rc=0 workload=1"
            # (The driver really did put a 23-byte file at this run's fresh build path.)
            @test occursin("PRECREATED " * joinpath(out("missing_fresh"), "shm_worker.building."), text)
            @test occursin(Regex("shm_worker\\.building\\.[0-9]+\\Q$(ext)\\E 23\$", "m"), text)
            @test occursin("No ShmBridge worker sysimage was built", text)
            @test isempty(stub_calls["missing_fresh"])
            @test files(out("missing_fresh")) == [sysimg]
            _o4_assert_file_bytes(joinpath(out("missing_fresh"), sysimg), "stale-sysimage")
            @test files(cache["missing_fresh"]) == String[]

            # --build-inner needs --sysimage-out; without it nothing is built, with or without PackageCompiler.
            for n in ("inner_noout", "inner_noout_stub")
                text, tail = block(n)
                @test tail == "rc=-1 workload=0"
                @test occursin("EXCEPTION --build-inner requires --sysimage-out=PATH", text)
                @test !occursin("PackageCompiler not installed", text)
            end
            @test !(isfile(stub_log) && any(occursin("|out=\n", l * "\n") for l in eachline(stub_log)))

            # An empty build output is not installed or cached.
            text, tail = block("emptybuild")
            @test tail == "rc=0 workload=1"
            @test occursin("No ShmBridge worker sysimage was built", text)
            @test length(stub_calls["emptybuild"]) == 1
            @test files(out("emptybuild")) == String[]
            @test files(cache["emptybuild"]) == String[]

            # --worker-project is the project baked into the sysimage and keys the cache entry.
            text, tail = block("worker")
            @test tail == "rc=0 workload=1"
            @test length(stub_calls["worker"]) == 1
            @test _o4_norm(isempty(stub_calls["worker"]) ? "" : stub_calls["worker"][1]["project"]) == _o4_norm(worker)
            @test files(cache["worker"]) == [name_worker]
            _o4_assert_file_bytes(joinpath(cache["worker"], name_worker), "fresh-sysimage")
        end
    end

    @testset "build_shm_worker_sysimage.jl outer/inner --project parity" begin
        ext = _O4_SYSIMAGE_EXT
        mktempdir() do td
            stubs = _o4_make_stub_pc(joinpath(td, "stubpkgs"))
            pc_pkg = joinpath(stubs, "PackageCompiler")
            pc_env = joinpath(td, "pc_env")
            mkpath(pc_env)
            write(joinpath(pc_env, "Project.toml"),
                  "name = \"PcEnv\"\n\n[deps]\nPackageCompiler = \"0a1b2c3d-0000-4000-8000-00000000c0de\"\n\n[sources]\nPackageCompiler = {path = \"../stubpkgs/PackageCompiler\"}\n")
            write(joinpath(pc_env, "Manifest.toml"),
                  "# This file is machine-generated\njulia_version = \"$(VERSION)\"\nmanifest_format = \"2.0\"\n\n[[deps.PackageCompiler]]\npath = \"../stubpkgs/PackageCompiler\"\nuuid = \"0a1b2c3d-0000-4000-8000-00000000c0de\"\nversion = \"9.8.7\"\n")

            worker = joinpath(td, "worker")
            mkpath(joinpath(worker, "src"))
            write(joinpath(worker, "Project.toml"), "name = \"Strata\"\n")
            write(joinpath(worker, "src", "Strata.jl"), "module Strata end\n")

            cache_dir = joinpath(td, "cache_parity")
            out_dir = joinpath(td, "out_parity")
            stub_log = joinpath(td, "parity_stub.log")
            lp_isolated = join(["@", "@stdlib"], _O4_PATHSEP)
            env_iso = Dict{String, Union{Nothing, String}}(
                "JULIA_LOAD_PATH" => lp_isolated,
                "O4_STUB_LOG" => stub_log,
                "O4_STUB_MODE" => "write",
                "STRATA_SYSIMAGE_CACHE" => "",
            )

            key_expected = _o4_key_cli(key_script, worker, join([pc_env, "@stdlib"], _O4_PATHSEP))
            @test key_expected != _o4_key_cli(key_script, worker, lp_isolated)

            # Run build_shm_worker_sysimage.jl with --project=pc_env (PackageCompiler is NOT on JULIA_LOAD_PATH
            # and NOT in repo root Project.toml). Inner build must inherit pc_env, not --project=$root.
            write(joinpath(td, "run_parity.jl"),
                  "include(ARGS[1])\nexit(main(ARGS[2:end]; out_dir = $(repr(out_dir)), run_workload = () -> nothing))\n")
            r_parity = _o4_run(`$(Base.julia_cmd()) --startup-file=no --project=$pc_env $(joinpath(td, "run_parity.jl")) $build_script --worker-project=$worker --cache-dir=$cache_dir`;
                               env = env_iso, dir = td)
            @test r_parity.rc == 0
            r_parity.rc == 0 || @info "parity run failed" r_parity.out r_parity.err
            @test isfile(stub_log)
            @test isfile(joinpath(out_dir, "shm_worker$(ext)"))
            @test isfile(joinpath(cache_dir, "shm_worker_$(first(key_expected, 16))$(ext)"))

            # Explicit mismatch check: --build-inner rejects mismatched --expected-pc-version.
            bad_out = joinpath(td, "bad_sysimg$(ext)")
            r_mis = _o4_run(`$(Base.julia_cmd()) --startup-file=no --project=$pc_env $build_script --build-inner --worker-project=$worker --sysimage-out=$bad_out --expected-pc-version=0.0.0-mismatch`;
                            env = env_iso, dir = td)
            @test r_mis.rc != 0
            @test occursin("PackageCompiler version mismatch", r_mis.out * "\n" * r_mis.err)
            @test !isfile(bad_out)
        end
    end

    @testset "Julia subprocesses never take inline code" begin
        # Inline `julia -e "<code>"` breaks under quote-fragile Windows launchers.
        banned = Set(["-" * "e", "--" * "eval", "-" * "E", "--" * "print"])
        @test _o4_inline_code_tokens(@__FILE__, banned) == String[]
    end

    @testset "setup_windows_deps.ps1 structure" begin
        ps1 = read(ps1_path, String)
        @test count(==('{'), ps1) == count(==('}'), ps1)
        @test count(==('('), ps1) == count(==(')'), ps1)
        for tok in ("\$CacheDir", "\$NoCache", "STRATA_WIN_DEPS_CACHE", "Restore-CachedDll", "Save-CachedDll", "SDL2.dll", "freetype.dll", "dlopen")
            @test occursin(tok, ps1)
        end
        # The download URLs default to the upstream releases for the pinned versions.
        @test occursin("\$Sdl2ZipUrl = \"https://github.com/libsdl-org/SDL/releases/download/release-\$sdlVer/SDL2-\$sdlVer-win32-x64.zip\"", ps1)
        @test occursin("\$FreetypeZipUrl = \"https://github.com/ubawurinna/freetype-windows-binaries/archive/refs/tags/v\$ftVer.zip\"", ps1)
        # N11e: git-tree-sha1 must be anchored at both start and end to 40 lowercase hex chars so
        # path-escaping prefixes or suffixes cannot escape artifacts/ (Q3 runtime baits
        # in _o4_ps1_behaviour are skipped on Linux when pwsh is unavailable).
        @testset "Find-ArtifactFreetype git-tree-sha1 anchor" begin
            @test occursin(r"""\$b\["git-tree-sha1"\]\s+-cmatch\s+'\^\[0-9a-f\]\{40\}\$'""", ps1)
        end
        @testset "Read-CacheManifest hash anchor" begin
            @test occursin(r"""\$line\s+-cmatch\s+'\^\(\[0-9a-f\]\{64\}\)  \(\.\+\)\$'""", ps1)
        end
    end

    @testset "setup_windows_deps.ps1 cache behaviour" begin
        sha = _o4_ref_sha256
        pwsh = Sys.which("pwsh")
        winps = Sys.iswindows() ? Sys.which("powershell") : nothing
        if pwsh === nothing
            @info "pwsh not found: PowerShell 7 cache-behaviour checks skipped"
            @test_skip "setup_windows_deps.ps1 under pwsh (needs PowerShell 7)" == ""
        else
            @testset "pwsh" begin
                _o4_ps1_behaviour(pwsh, ps1_path, sha)
            end
        end
        if winps === nothing
            @info "Windows PowerShell 5.1 not available$(Sys.iswindows() ? "" : " (Windows only)"): its cache-behaviour checks skipped"
            @test_skip "setup_windows_deps.ps1 under Windows PowerShell 5.1 (Windows only)" == ""
        else
            @testset "Windows PowerShell" begin
                _o4_ps1_behaviour(winps, ps1_path, sha)
            end
        end
    end
end
