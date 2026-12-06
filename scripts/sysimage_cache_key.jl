# Pure-Julia zero-dependency SHA-256 and sysimage cache-key helper.
# Safe to include under sandboxed JULIA_LOAD_PATH (no stdlib SHA needed).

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

@inline _rotr(x::UInt32, n::Int) = (x >> n) | (x << (32 - n))

function _sha256_bytes(data::Vector{UInt8})::String
    nbytes = length(data)
    bitlen = UInt64(nbytes) * 0x0000000000000008
    padded = copy(data)
    push!(padded, 0x80)
    while (length(padded) % 64) != 56
        push!(padded, 0x00)
    end
    for shift in 56:-8:0
        push!(padded, UInt8((bitlen >> shift) & 0xff))
    end

    h = UInt32[0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
               0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    w = Vector{UInt32}(undef, 64)
    for off in 1:64:length(padded)
        for i in 1:16
            j = off + (i - 1) * 4
            w[i] = (UInt32(padded[j]) << 24) | (UInt32(padded[j + 1]) << 16) |
                   (UInt32(padded[j + 2]) << 8) | UInt32(padded[j + 3])
        end
        for i in 17:64
            s0 = _rotr(w[i - 15], 7) ⊻ _rotr(w[i - 15], 18) ⊻ (w[i - 15] >> 3)
            s1 = _rotr(w[i - 2], 17) ⊻ _rotr(w[i - 2], 19) ⊻ (w[i - 2] >> 10)
            w[i] = w[i - 16] + s0 + w[i - 7] + s1
        end
        a, b, c, d, e, f, g, hh = h
        for i in 1:64
            S1 = _rotr(e, 6) ⊻ _rotr(e, 11) ⊻ _rotr(e, 25)
            ch = (e & f) ⊻ ((~e) & g)
            t1 = hh + S1 + ch + _SHA256_K[i] + w[i]
            S0 = _rotr(a, 2) ⊻ _rotr(a, 13) ⊻ _rotr(a, 22)
            maj = (a & b) ⊻ (a & c) ⊻ (b & c)
            t2 = S0 + maj
            hh = g; g = f; f = e; e = d + t1
            d = c; c = b; b = a; a = t1 + t2
        end
        h[1] += a; h[2] += b; h[3] += c; h[4] += d
        h[5] += e; h[6] += f; h[7] += g; h[8] += hh
    end
    return join(string.(h; base = 16, pad = 8))
end

# Inputs that change what the worker sysimage contains. The key covers the Julia
# build, the CPU target, the PackageCompiler version, the worker project files,
# every file under the worker project's `src/`, and the build scripts themselves.
const WORKER_SYSIMAGE_CPU_TARGET = "native"
const WORKER_SYSIMAGE_SCRIPTS = ("build_shm_worker_sysimage.jl", "sysimage_cache_key.jl", "trim_build_helper.jl")

# Version of the PackageCompiler that `import PackageCompiler` would load from the
# current LOAD_PATH, read from its Project.toml without loading it; "none" when absent.
function packagecompiler_version()::String
    pkgid = Base.identify_package("PackageCompiler")
    pkgid === nothing && return "none"
    entry = Base.locate_package(pkgid)
    entry === nothing && return "none"
    proj = joinpath(dirname(dirname(entry)), "Project.toml")
    isfile(proj) || return "unknown"
    for line in eachline(proj)
        m = match(r"^\s*version\s*=\s*\"([^\"]*)\"", line)
        m === nothing || return String(m.captures[1])
    end
    return "unknown"
end

function _append_framed!(buf::Vector{UInt8}, tag::AbstractString, name::AbstractString, raw::Vector{UInt8})
    append!(buf, codeunits("$(tag):$(name):$(length(raw))\n"))
    append!(buf, raw)
    push!(buf, UInt8('\n'))
    return buf
end

# Files under `dir`, as '/'-separated paths relative to `dir`, sorted bytewise.
function _sorted_relative_files(dir::AbstractString)::Vector{String}
    rels = String[]
    for (root, _, files) in walkdir(dir)
        for f in files
            push!(rels, replace(relpath(joinpath(root, f), dir), '\\' => '/'))
        end
    end
    sort!(rels)
    return rels
end

function _strip_toml_comment(line::AbstractString)::String
    in_dq = false
    in_sq = false
    esc = false
    i = firstindex(line)
    while i <= lastindex(line)
        c = line[i]
        if esc
            esc = false
        elseif in_dq
            if c == '\\'
                esc = true
            elseif c == '"'
                in_dq = false
            end
        elseif in_sq
            if c == '\''
                in_sq = false
            end
        else
            if c == '"'
                in_dq = true
            elseif c == '\''
                in_sq = true
            elseif c == '#'
                return String(SubString(line, firstindex(line), prevind(line, i)))
            end
        end
        i = nextind(line, i)
    end
    return String(line)
end

function _parse_project_source_paths(proj_path::AbstractString)::Vector{Pair{String, String}}
    isfile(proj_path) || return Pair{String, String}[]
    out = Pair{String, String}[]
    in_sources = false
    sub_pkg = ""
    sub_path = ""
    sub_subdir = ""
    flush_sub!() = begin
        if !isempty(sub_pkg) && !isempty(sub_path)
            rel = isempty(sub_subdir) ? sub_path : joinpath(sub_path, sub_subdir)
            push!(out, sub_pkg => rel)
        end
        sub_pkg = ""
        sub_path = ""
        sub_subdir = ""
    end
    for raw_line in eachline(proj_path)
        line = strip(_strip_toml_comment(raw_line))
        isempty(line) && continue
        if startswith(line, '[')
            flush_sub!()
            m_sub = match(r"^\[sources\.([A-Za-z0-9_.-]+)\]$", line)
            if m_sub !== nothing
                in_sources = false
                sub_pkg = String(m_sub.captures[1])
            elseif line == "[sources]"
                in_sources = true
            else
                in_sources = false
            end
            continue
        end
        if in_sources
            m_inline = match(r"^([A-Za-z0-9_.-]+)\s*=\s*\{(.*)\}$", line)
            if m_inline !== nothing
                pkg = String(m_inline.captures[1])
                body = m_inline.captures[2]
                mp = match(r"(?:^|,)\s*path\s*=\s*\"([^\"]+)\"", body)
                if mp !== nothing
                    ms = match(r"(?:^|,)\s*subdir\s*=\s*\"([^\"]+)\"", body)
                    rel = ms === nothing ? String(mp.captures[1]) : joinpath(String(mp.captures[1]), String(ms.captures[1]))
                    push!(out, pkg => rel)
                end
            end
        elseif !isempty(sub_pkg)
            mp = match(r"^path\s*=\s*\"([^\"]+)\"$", line)
            if mp !== nothing
                sub_path = String(mp.captures[1])
            end
            ms = match(r"^subdir\s*=\s*\"([^\"]+)\"$", line)
            if ms !== nothing
                sub_subdir = String(ms.captures[1])
            end
        end
    end
    flush_sub!()
    return out
end

function _parse_manifest_paths(manifest_path::AbstractString)::Vector{Pair{String, String}}
    isfile(manifest_path) || return Pair{String, String}[]
    out = Pair{String, String}[]
    cur_pkg = ""
    cur_path = ""
    flush_pkg!() = begin
        if !isempty(cur_pkg) && !isempty(cur_path)
            push!(out, cur_pkg => cur_path)
        end
        cur_pkg = ""
        cur_path = ""
    end
    for raw_line in eachline(manifest_path)
        line = strip(_strip_toml_comment(raw_line))
        isempty(line) && continue
        if startswith(line, '[')
            flush_pkg!()
            m_hdr = match(r"^\[\[(?:deps\.)?([A-Za-z0-9_.-]+)\]\]$", line)
            if m_hdr !== nothing
                cur_pkg = String(m_hdr.captures[1])
            end
            continue
        end
        if !isempty(cur_pkg)
            mp = match(r"^path\s*=\s*\"([^\"]+)\"$", line)
            if mp !== nothing
                cur_path = String(mp.captures[1])
            end
        end
    end
    flush_pkg!()
    return out
end

function _collect_local_path_deps(project_dir::AbstractString)::Vector{Pair{String, String}}
    root_abs = normpath(abspath(project_dir))
    visited_dirs = Set{String}([root_abs])
    seen_pairs = Set{Tuple{String, String}}()
    deps = Pair{String, String}[]
    queue = String[root_abs]
    while !isempty(queue)
        cur_dir = popfirst!(queue)
        raw_entries = vcat(
            _parse_project_source_paths(joinpath(cur_dir, "Project.toml")),
            _parse_manifest_paths(joinpath(cur_dir, "Manifest.toml")),
        )
        for (pkg, raw_p) in raw_entries
            dep_abs = isabspath(raw_p) ? normpath(raw_p) : normpath(abspath(joinpath(cur_dir, raw_p)))
            dep_abs == root_abs && continue
            key = (pkg, dep_abs)
            if !(key in seen_pairs)
                push!(seen_pairs, key)
                push!(deps, pkg => dep_abs)
            end
            if isdir(dep_abs) && !(dep_abs in visited_dirs)
                push!(visited_dirs, dep_abs)
                push!(queue, dep_abs)
            end
        end
    end
    sort!(deps; by = p -> (p.first, p.second))
    return deps
end

function compute_worker_sysimage_key(project_dir::AbstractString;
                                     packagecompiler::AbstractString = packagecompiler_version(),
                                     script_dir::AbstractString = @__DIR__,
                                     cpu_target::AbstractString = WORKER_SYSIMAGE_CPU_TARGET)::String
    buf = UInt8[]
    append!(buf, codeunits("julia=$(VERSION)|commit=$(Base.GIT_VERSION_INFO.commit)|arch=$(Sys.ARCH)|kernel=$(Sys.KERNEL)|cpu_target=$(cpu_target)|cpu=$(Sys.CPU_NAME)|packagecompiler=$(packagecompiler)\n"))
    for fname in ("Project.toml", "Manifest.toml")
        fpath = joinpath(project_dir, fname)
        if isfile(fpath)
            raw = read(fpath)
            append!(buf, codeunits("FILE:$(fname):$(length(raw))\n"))
            append!(buf, raw)
            push!(buf, UInt8('\n'))
        else
            append!(buf, codeunits("MISSING:$(fname)\n"))
        end
    end
    src_dir = joinpath(project_dir, "src")
    if isdir(src_dir)
        for rel in _sorted_relative_files(src_dir)
            _append_framed!(buf, "SRC", rel, read(joinpath(src_dir, rel)))
        end
    else
        append!(buf, codeunits("MISSING:src\n"))
    end
    for (pkg, dep_dir) in _collect_local_path_deps(project_dir)
        dep_proj = joinpath(dep_dir, "Project.toml")
        if isfile(dep_proj)
            _append_framed!(buf, "DEP_FILE", "$(pkg)/Project.toml", read(dep_proj))
        else
            append!(buf, codeunits("MISSING:DEP_FILE:$(pkg)/Project.toml\n"))
        end
        dep_src = joinpath(dep_dir, "src")
        if isdir(dep_src)
            for rel in _sorted_relative_files(dep_src)
                _append_framed!(buf, "DEP_SRC", "$(pkg)/$(rel)", read(joinpath(dep_src, rel)))
            end
        else
            append!(buf, codeunits("MISSING:DEP_SRC:$(pkg)/src\n"))
        end
    end
    for name in WORKER_SYSIMAGE_SCRIPTS
        spath = joinpath(script_dir, name)
        if isfile(spath)
            _append_framed!(buf, "SCRIPT", name, read(spath))
        else
            append!(buf, codeunits("MISSING:SCRIPT:$(name)\n"))
        end
    end
    return _sha256_bytes(buf)
end

if abspath(PROGRAM_FILE) == @__FILE__
    proj = length(ARGS) >= 1 ? ARGS[1] : normpath(joinpath(@__DIR__, ".."))
    println(compute_worker_sysimage_key(proj))
end
