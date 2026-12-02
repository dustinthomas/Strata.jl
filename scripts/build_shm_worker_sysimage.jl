#!/usr/bin/env julia
# Model 2 ShmBridge Worker Sysimage Builder (`./run.sh shm-sysimage`).
# Builds a precompiled sysimage when PackageCompiler is available, or validates
# the worker precompile workload in `--check-only` mode (zero-dep Project.toml safe).

include(joinpath(@__DIR__, "trim_build_helper.jl"))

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

function main(args::Vector{String})
    check_only = "--check-only" in args
    build_inner = "--build-inner" in args
    root = normpath(joinpath(@__DIR__, ".."))
    out_dir = joinpath(root, "build")
    mkpath(out_dir)
    sys_out = joinpath(out_dir, Sys.iswindows() ? "shm_worker.dll" : Sys.isapple() ? "shm_worker.dylib" : "shm_worker.so")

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
        println("shm-sysimage check-only OK (output target: $sys_out)")
        return 0
    end

    cmd = `$(Base.julia_cmd()) --startup-file=no --project=$root $(@__FILE__) --build-inner`
    run_in_clean_tmpdir(cmd; prefix = "strata_sysimg_")
    return 0
end

exit(main(ARGS))
