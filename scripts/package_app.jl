#!/usr/bin/env julia
# Package a --trim=safe Strata binary + Julia runtime libs into a portable bundle in build/dist/.
# Usage: julia --startup-file=no --project=. scripts/package_app.jl <app> [--rebuild]

const ROOT = normpath(joinpath(@__DIR__, ".."))

const APP_MAP = Dict(
    "demo"     => ("strata_demo", "trim"),
    "gallery"  => ("strata_gallery", "gallery-trim"),
    "showcase" => ("strata_showcase", "showcase-trim"),
    "rga"     => ("strata_rga", "rga-trim"),
    "vacuum"  => ("strata_vacuum", "vacuum-trim"),
    "vtools"  => ("strata_vtools", "vtools-trim"),
    "plife"   => ("strata_plife", "plife-trim"),
    "hmi"     => ("strata_hmi", "hmi-trim"),
    "studio"  => ("strata_studio", "studio-trim"),
    "shm-lab" => ("strata_shm_workbench", "shm-lab-trim"),
)

function _is_julia_runtime_lib(path::String)::Bool
    isempty(path) && return false
    isfile(path) || return false
    b = basename(path)
    # Exclude OS base libs and graphics/audio drivers so host drivers are used
    for pfx in ("libc.", "libm.", "libdl.", "libpthread.", "librt.", "ld-linux",
                "libGL", "libEGL", "libX11", "libwayland", "libSDL2", "libfreetype",
                "libfontconfig", "libdrm", "libvulkan")
        startswith(b, pfx) && return false
    end
    julia_prefix = normpath(joinpath(Sys.BINDIR, ".."))
    return startswith(normpath(path), julia_prefix) ||
           startswith(b, "libjulia") || startswith(b, "libLLVM") ||
           startswith(b, "libopenlibm") || startswith(b, "libuv") ||
           startswith(b, "libunwind")
end

function _discover_deps(bin_path::String)::Vector{String}
    deps = String[]
    if Sys.islinux()
        out = read(`ldd $bin_path`, String)
        for line in eachline(IOBuffer(out))
            m = match(r"=>\s+(/\S+)", line)
            m === nothing && continue
            p = String(m.captures[1])
            _is_julia_runtime_lib(p) && push!(deps, p)
        end
    elseif Sys.isapple()
        out = read(`otool -L $bin_path`, String)
        for line in eachline(IOBuffer(out))
            s = strip(line)
            isempty(s) && continue
            p = String(split(s)[1])
            _is_julia_runtime_lib(p) && push!(deps, p)
        end
    end
    return unique(deps)
end

function main(args::Vector{String})
    app = isempty(args) ? "gallery" : args[1]
    rebuild = "--rebuild" in args
    haskey(APP_MAP, app) || error("Unknown app '$app'. Valid apps: $(join(sort(collect(keys(APP_MAP))), ", "))")

    bin_name, trim_cmd = APP_MAP[app]
    bin_path = joinpath(ROOT, "build", bin_name)
    if rebuild || !isfile(bin_path)
        println("Building trimmed binary via ./run.sh $trim_cmd ...")
        run(Cmd(`./run.sh $trim_cmd`; dir = ROOT))
    end
    isfile(bin_path) || error("Missing trimmed binary: $bin_path")

    os_tag = Sys.islinux() ? "linux" : (Sys.isapple() ? "macos" : "windows")
    arch_tag = string(Sys.ARCH)
    bundle_name = "$(bin_name)-$(os_tag)-$(arch_tag)"
    dist_dir = joinpath(ROOT, "build", "dist")
    stage_dir = joinpath(dist_dir, bundle_name)
    bin_dir = joinpath(stage_dir, "bin")
    lib_dir = joinpath(stage_dir, "lib")
    rm(stage_dir; recursive = true, force = true)
    mkpath(bin_dir)
    mkpath(lib_dir)

    staged_bin = joinpath(bin_dir, bin_name)
    cp(bin_path, staged_bin; force = true)
    chmod(staged_bin, 0o755)

    fonts_src = joinpath(ROOT, "assets", "fonts")
    if isdir(fonts_src)
        fonts_dst = joinpath(stage_dir, "assets", "fonts")
        mkpath(dirname(fonts_dst))
        cp(fonts_src, fonts_dst; force = true)
    end

    deps = _discover_deps(bin_path)
    julia_lib_root = normpath(joinpath(Sys.BINDIR, "..", "lib"))
    for dep in deps
        ndep = normpath(dep)
        rel = startswith(ndep, julia_lib_root * "/") ? relpath(ndep, julia_lib_root) : basename(ndep)
        dst = joinpath(lib_dir, rel)
        mkpath(dirname(dst))
        cp(dep, dst; force = true, follow_symlinks = true)
        chmod(dst, 0o755)
    end
    # Also ensure libopenlibm & sibling Julia runtime libs in lib/julia/ are staged if needed
    julia_priv_lib = joinpath(julia_lib_root, "julia")
    if isdir(julia_priv_lib)
        dst_priv = joinpath(lib_dir, "julia")
        mkpath(dst_priv)
        for f in readdir(julia_priv_lib)
            (startswith(f, "libLLVM") || startswith(f, "libjulia-codegen") || startswith(f, "libclang")) && continue
            (endswith(f, ".so") || contains(f, ".so.") || endswith(f, ".dylib")) || continue
            src_f = joinpath(julia_priv_lib, f)
            isfile(src_f) || continue
            dst_f = joinpath(dst_priv, f)
            isfile(dst_f) || (cp(src_f, dst_f; force = true, follow_symlinks = true); chmod(dst_f, 0o755))
        end
    end
    if Sys.isapple()
        bundled_lib = joinpath(ROOT, "build", "lib")
        if isdir(bundled_lib)
            for f in readdir(bundled_lib)
                endswith(f, ".dylib") || continue
                src_f = joinpath(bundled_lib, f)
                (isfile(src_f) && !islink(src_f)) || continue
                dst_f = joinpath(lib_dir, f)
                cp(src_f, dst_f; force = true, follow_symlinks = true)
                chmod(dst_f, 0o755)
            end
        end
    end

    launcher = joinpath(stage_dir, bin_name)
    lib_env = Sys.isapple() ? "DYLD_LIBRARY_PATH" : "LD_LIBRARY_PATH"
    open(launcher, "w") do io
        println(io, "#!/usr/bin/env bash")
        println(io, "set -euo pipefail")
        println(io, "DIR=\"\$(cd \"\$(dirname \"\${BASH_SOURCE[0]}\")\" && pwd)\"")
        println(io, "export $(lib_env)=\"\$DIR/lib:\$DIR/lib/julia\${$(lib_env):+:\$$(lib_env)}\"")
        println(io, "exec \"\$DIR/bin/$(bin_name)\" \"\$@\"")
    end
    chmod(launcher, 0o755)

    tar_path = joinpath(dist_dir, "$(bundle_name).tar.gz")
    rm(tar_path; force = true)
    run(Cmd(`tar -czf $tar_path -C $dist_dir $bundle_name`))

    println("Packaged bundle: $stage_dir ($(length(deps)) runtime libs)")
    println("Packaged archive: $tar_path ($(round(filesize(tar_path) / (1024 * 1024); digits = 2)) MiB)")

    # Smoke-test packaged launcher headless
    out = read(`$launcher --headless --backend=cpu --frames=5`, String)
    print(out)
    occursin("max_frame_alloc_bytes=0", out) || error("Packaged bundle smoke test failed zero-alloc check")
    println("Packaged bundle smoke check PASSED (max_frame_alloc_bytes=0)")
end

main(ARGS)
