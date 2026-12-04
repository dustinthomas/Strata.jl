#!/usr/bin/env julia
# Model 2 ShmBridge Worker Sysimage Builder (`./run.sh shm-sysimage`).
# Builds a precompiled sysimage when PackageCompiler is available, or validates
# the worker precompile workload in `--check-only` mode (zero-dep Project.toml safe).

include(joinpath(@__DIR__, "trim_build_helper.jl"))
include(joinpath(@__DIR__, "sysimage_cache_key.jl"))

using Strata

function _build_sysimage_inner(root::String, sys_out::String)::Int
    pkg_mod = try
        @eval import PackageCompiler
        Base.invokelatest(() -> getfield(Main, :PackageCompiler))
    catch e
        if e isa ArgumentError
            println("PackageCompiler not installed in current environment; skipping native sysimage build.")
            println("Tip: install PackageCompiler globally or run stock-Julia worker with `--pkgimages=yes`.")
            return 0
        end
        rethrow(e)
    end

    create_fn = Base.invokelatest(getfield, pkg_mod, :create_sysimage)
    Base.invokelatest(
        create_fn,
        [:Strata];
        sysimage_path = sys_out,
        project = root,
    )
    println("Built ShmBridge worker sysimage -> $sys_out")
    return 0
end

function _parse_flag_value(args::Vector{String}, prefix::String, default_val::String)::String
    for a in args
        if startswith(a, prefix)
            return a[(length(prefix) + 1):end]
        end
    end
    return default_val
end

function main(args::Vector{String})
    check_only = "--check-only" in args
    build_inner = "--build-inner" in args
    print_key = "--print-cache-key" in args
    root = normpath(joinpath(@__DIR__, ".."))
    worker_proj = _parse_flag_value(args, "--worker-project=", root)
    if !isabspath(worker_proj)
        worker_proj = normpath(joinpath(root, worker_proj))
    end
    cache_dir = _parse_flag_value(args, "--cache-dir=", get(ENV, "STRATA_SYSIMAGE_CACHE", ""))
    key_full = compute_worker_sysimage_key(worker_proj)
    key16 = key_full[1:16]

    if print_key
        println("key=$key_full")
        return 0
    end

    out_dir = joinpath(root, "build")
    mkpath(out_dir)
    ext = Sys.iswindows() ? ".dll" : Sys.isapple() ? ".dylib" : ".so"
    sys_out = joinpath(out_dir, "shm_worker" * ext)

    if build_inner
        return _build_sysimage_inner(root, sys_out)
    end

    # Exercise ShmBridge v2 workload so precompilation/sysimage covers hot paths
    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 64, tex_w = 16, tex_h = 16,
                   table_rows = 4, table_cols = 3, rpc_slots = 4)
    host, worker = shm_create_inmemory(spec)
    shm_publish!(worker)
    shm_acquire!(host)
    shm_close!(worker)
    shm_close!(host)

    if check_only
        println("shm-sysimage check-only OK (output target: $sys_out, key=$key16)")
        return 0
    end

    cached_path = isempty(cache_dir) ? "" : joinpath(cache_dir, "shm_worker_$(key16)$(ext)")
    if !isempty(cached_path) && isfile(cached_path) && filesize(cached_path) > 0
        cp(cached_path, sys_out; force = true)
        println("Restored ShmBridge worker sysimage from cache -> $sys_out (key=$key16)")
        return 0
    end

    cmd = `$(Base.julia_cmd()) --startup-file=no --project=$root $(@__FILE__) --build-inner`
    run_in_clean_tmpdir(cmd; prefix = "strata_sysimg_")

    if !isempty(cached_path) && isfile(sys_out) && filesize(sys_out) > 0
        mkpath(cache_dir)
        tmp_cache = cached_path * ".tmp." * string(getpid())
        cp(sys_out, tmp_cache; force = true)
        mv(tmp_cache, cached_path; force = true)
        println("Cached ShmBridge worker sysimage -> $cached_path (key=$key16)")
    end
    return 0
end

exit(main(ARGS))
