#!/usr/bin/env julia
# Model 2 ShmBridge Worker Sysimage Builder (`./run.sh shm-sysimage`).
# Builds a precompiled sysimage when PackageCompiler is available, or validates
# the worker precompile workload in `--check-only` mode (zero-dep Project.toml safe).
#
# Flags:
#   --check-only            run the ShmBridge workload and print the output target and key.
#   --print-cache-key       print `key=<sha256>` for the current inputs and exit.
#   --worker-project=DIR    Strata project baked into the sysimage (default: repo root;
#                           relative paths resolve against the repo root). It also feeds the key.
#   --cache-dir=DIR         sysimage cache (default: $STRATA_SYSIMAGE_CACHE; empty = no cache).
# A cache entry is only ever written from a sysimage built fresh by this run.

include(joinpath(@__DIR__, "trim_build_helper.jl"))
include(joinpath(@__DIR__, "sysimage_cache_key.jl"))

function _inner_project_dir(root::String)::String
    active = Base.active_project()
    if active !== nothing && !isempty(active)
        return dirname(active)
    end
    return root
end

function _build_sysimage_inner(project::String, sys_out::String; expected_pc_version::String = "")::Int
    actual_pc_ver = packagecompiler_version()
    if !isempty(expected_pc_version) && actual_pc_ver != expected_pc_version
        error("PackageCompiler version mismatch: key hashed $(expected_pc_version), inner build sees $(actual_pc_ver)")
    end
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
    mktempdir() do td
        workload_file = joinpath(td, "shm_precompile_workload.jl")
        write(workload_file, _shm_precompile_workload_source())
        Base.invokelatest(
            create_fn,
            [:Strata];
            sysimage_path = sys_out,
            project = project,
            cpu_target = WORKER_SYSIMAGE_CPU_TARGET,
            precompile_execution_file = workload_file,
        )
    end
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

# Exercise the ShmBridge v2 workload. Strata is loaded lazily so that key printing,
# cache handling and the inner build step never need it.
function _run_shm_workload()::Nothing
    @eval Main using Strata
    Base.invokelatest(_shm_workload_body)
    return nothing
end

function _shm_precompile_workload_source()::String
    return """
    using Strata
    let
        spec = Strata.ShmSpec(; n_scalars = 8, n_series = 2, series_len = 64, tex_w = 16, tex_h = 16,
                              table_rows = 4, table_cols = 3, table_cell_bytes = 24, rpc_slots = 4)
        host, worker = Strata.shm_create_inmemory(spec)
        try
            Strata.shm_host_heartbeat!(host)
            Strata.shm_worker_heartbeat!(worker, Strata.SHM_STATUS_READY)
            Strata.shm_worker_status(host)
            Strata.shm_worker_pid(host)
            Strata.shm_worker_alive(host)
            Strata.shm_publish!(worker)
            Strata.shm_acquire!(host)
            Strata.shm_send_cmd!(host, Strata.ShmCommand(Strata.SHM_CMD_SET_PARAM; param_id = Int32(1), arg_f64 = 1.0))
            Strata.shm_poll_cmd!(worker)
            Strata.shm_push_log!(worker, "precompile")
            lb = Strata.LogBuffer(8)
            Strata.shm_drain_logs!(host, lb)
            cells = ["A" "B" "C"; "1" "2" "3"; "x" "y" "z"; "p" "q" "r"]
            Strata.shm_publish_table!(worker, cells)
            scratch = zeros(UInt8, 24)
            Strata.shm_reader_table_cell!(scratch, host, 1, 1)
            Strata.shm_reader_table_cell(host, 2, 2)
            rid = Strata.shm_send_rpc!(host, 1, UInt16(1); arg0 = 1.0f0, arg1 = 2.0f0)
            Strata.shm_rpc_progress(worker, 1)
            Strata.shm_worker_update_rpc!(worker, 1, UInt8(Strata.RPC_DONE), 1.0f0; req_id = rid, result0 = 3.0f0)
            Strata.shm_rpc_progress(host, 1)
            rid2 = Strata.shm_send_rpc!(host, 2, UInt16(2); arg0 = 4.0f0)
            Strata.shm_rpc_cancel!(host, 2)
            Strata.shm_rpc_call!(host, 3, UInt16(3); arg0 = 5.0f0, timeout_ms = 0.0)
            wp = Strata.ShmWorkerProcess(""; pid = Int32(0), log_path = "")
            Strata.shm_check_and_restart!(wp, lb; max_restarts = 0)
        finally
            Strata.shm_close!(worker)
            Strata.shm_close!(host)
        end
    end
    """
end

function _shm_workload_body()::Nothing
    S = getfield(Main, :Strata)
    spec = S.ShmSpec(; n_scalars = 8, n_series = 2, series_len = 64, tex_w = 16, tex_h = 16,
                     table_rows = 4, table_cols = 3, table_cell_bytes = 24, rpc_slots = 4)
    host, worker = S.shm_create_inmemory(spec)
    try
        S.shm_host_heartbeat!(host)
        S.shm_worker_heartbeat!(worker, S.SHM_STATUS_READY)
        S.shm_worker_status(host)
        S.shm_worker_pid(host)
        S.shm_worker_alive(host)
        S.shm_publish!(worker)
        S.shm_acquire!(host)
        S.shm_send_cmd!(host, S.ShmCommand(S.SHM_CMD_SET_PARAM; param_id = Int32(1), arg_f64 = 1.0))
        S.shm_poll_cmd!(worker)
        S.shm_push_log!(worker, "precompile")
        lb = S.LogBuffer(8)
        S.shm_drain_logs!(host, lb)
        cells = ["A" "B" "C"; "1" "2" "3"; "x" "y" "z"; "p" "q" "r"]
        S.shm_publish_table!(worker, cells)
        scratch = zeros(UInt8, 24)
        S.shm_reader_table_cell!(scratch, host, 1, 1)
        S.shm_reader_table_cell(host, 2, 2)
        rid = S.shm_send_rpc!(host, 1, UInt16(1); arg0 = 1.0f0, arg1 = 2.0f0)
        S.shm_rpc_progress(worker, 1)
        S.shm_worker_update_rpc!(worker, 1, UInt8(S.RPC_DONE), 1.0f0; req_id = rid, result0 = 3.0f0)
        S.shm_rpc_progress(host, 1)
        S.shm_send_rpc!(host, 2, UInt16(2); arg0 = 4.0f0)
        S.shm_rpc_cancel!(host, 2)
        S.shm_rpc_call!(host, 3, UInt16(3); arg0 = 5.0f0, timeout_ms = 0.0)
        wp = S.ShmWorkerProcess(""; pid = Int32(0), log_path = "")
        S.shm_check_and_restart!(wp, lb; max_restarts = 0)
    finally
        S.shm_close!(worker)
        S.shm_close!(host)
    end
    return nothing
end

function main(args::Vector{String}; out_dir::Union{Nothing, String} = nothing,
              run_workload::Function = _run_shm_workload)
    check_only = "--check-only" in args
    build_inner = "--build-inner" in args
    print_key = "--print-cache-key" in args
    root = normpath(joinpath(@__DIR__, ".."))
    worker_proj = _parse_flag_value(args, "--worker-project=", root)
    if !isabspath(worker_proj)
        worker_proj = normpath(joinpath(root, worker_proj))
    end

    if build_inner
        sys_target = _parse_flag_value(args, "--sysimage-out=", "")
        isempty(sys_target) && error("--build-inner requires --sysimage-out=PATH")
        expected_pc_ver = _parse_flag_value(args, "--expected-pc-version=", "")
        return _build_sysimage_inner(worker_proj, sys_target; expected_pc_version = expected_pc_ver)
    end

    cache_dir = _parse_flag_value(args, "--cache-dir=", get(ENV, "STRATA_SYSIMAGE_CACHE", ""))
    pc_ver = packagecompiler_version()
    key_full = compute_worker_sysimage_key(worker_proj; packagecompiler = pc_ver)
    key16 = key_full[1:16]

    if print_key
        println("key=$key_full")
        return 0
    end

    out_dir = out_dir === nothing ? joinpath(root, "build") : out_dir
    mkpath(out_dir)
    ext = Sys.iswindows() ? ".dll" : Sys.isapple() ? ".dylib" : ".so"
    sys_out = joinpath(out_dir, "shm_worker" * ext)

    run_workload()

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

    # Build into a fresh path so a sysimage left over from an earlier run (or a
    # skipped build) can never be installed or cached under the current key.
    fresh_out = joinpath(out_dir, "shm_worker.building.$(getpid())$(ext)")
    rm(fresh_out; force = true)
    try
        inner_proj = _inner_project_dir(root)
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=$inner_proj $(@__FILE__) --build-inner --worker-project=$worker_proj --sysimage-out=$fresh_out --expected-pc-version=$pc_ver`
        run_in_clean_tmpdir(cmd; prefix = "strata_sysimg_")
        if !(isfile(fresh_out) && filesize(fresh_out) > 0)
            println("No ShmBridge worker sysimage was built; $sys_out and the cache are unchanged.")
            return 0
        end
        mv(fresh_out, sys_out; force = true)
        println("Installed ShmBridge worker sysimage -> $sys_out (key=$key16)")
        if !isempty(cached_path)
            mkpath(cache_dir)
            tmp_cache = cached_path * ".tmp." * string(getpid())
            cp(sys_out, tmp_cache; force = true)
            mv(tmp_cache, cached_path; force = true)
            println("Cached ShmBridge worker sysimage -> $cached_path (key=$key16)")
        end
    finally
        rm(fresh_out; force = true)
    end
    return 0
end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(main(ARGS))
end
