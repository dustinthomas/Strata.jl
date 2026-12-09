# Zero-allocation ShmBridge frame reader & sequence-gap tracker for the gRPC + ShmBridge example.
# Included by examples/grpc_shm_viewer/viewer.jl and test/test_grpc_shm_example.jl.

using Strata

"""
    GrpcFrameStats

Mutable concrete state tracking frames received, sequence-gap drops, and latest slot metadata
from a [`ShmBridge`](@ref) host region (`0 B/frame`).
"""
mutable struct GrpcFrameStats
    frames_received::Int64
    frames_dropped::Int64
    last_seq::Int64
    last_sim_time::Float64
    last_valid_len::Int32
    last_tex_valid::Int32
end

GrpcFrameStats() = GrpcFrameStats(Int64(0), Int64(0), Int64(-1), 0.0, Int32(0), Int32(0))

"""
    poll_grpc_frame!(host::ShmBridge, stats::GrpcFrameStats) -> Bool

Stamp host heartbeat, atomically acquire any newly published [`ShmBridge`](@ref) slot, and update
`stats` including sequence-gap drop counts (`0 B` allocation). Returns `true` if a new frame was acquired.
"""
@inline function poll_grpc_frame!(host::ShmBridge, stats::GrpcFrameStats)::Bool
    host.is_open || return false
    shm_host_heartbeat!(host)
    shm_acquire!(host) || return false
    meta = shm_reader_meta(host)
    stats.frames_received += Int64(1)
    seq = meta.step_count
    if stats.last_seq >= Int64(0) && seq > stats.last_seq + Int64(1)
        stats.frames_dropped += (seq - stats.last_seq - Int64(1))
    end
    stats.last_seq = seq
    stats.last_sim_time = meta.sim_time
    stats.last_valid_len = meta.series_valid_len
    stats.last_tex_valid = meta.tex_valid
    return true
end

function _gv_parse_flags(args::Vector{String})::Tuple{String, Float64}
    shm_name = "/strata_grpc_example"
    seconds = 0.0
    i = 1
    n = length(args)
    while i <= n
        a = args[i]
        if a == "--shm" && i < n
            val = args[i + 1]
            isempty(val) || (shm_name = val)
            i += 2
            continue
        elseif startswith(a, "--shm=")
            val = String(SubString(a, 7))
            isempty(val) || (shm_name = val)
        elseif a == "--seconds" && i < n
            v = tryparse(Float64, args[i + 1])
            v !== nothing && (seconds = max(v, 0.0))
            i += 2
            continue
        elseif startswith(a, "--seconds=")
            v = tryparse(Float64, SubString(a, 11))
            v !== nothing && (seconds = max(v, 0.0))
        end
        i += 1
    end
    return (shm_name, seconds)
end

function _gv_resolve_headless_timing(cfg::AppConfig, args::Vector{String}, seconds::Float64)::Tuple{AppConfig, UInt32}
    has_frames_flag = any(a -> startswith(a, "--frames="), args)
    target_frames = cfg.frames
    pace_us = UInt32(0)
    if cfg.headless && seconds > 0.0
        if !has_frames_flag
            target_frames = clamp(round(Int, seconds * 100.0), 1, 100_000)
            pace_us = UInt32(10_000)
        else
            pace_us = unsafe_trunc(UInt32, clamp(round((seconds * 1.0e6) / max(target_frames, 1)), 0.0, 1_000_000.0))
        end
        cfg = AppConfig(
            title = cfg.title,
            width = cfg.width,
            height = cfg.height,
            vsync = cfg.vsync,
            idle_wait = cfg.idle_wait,
            headless = cfg.headless,
            backend = cfg.backend,
            frames = target_frames,
            show_help = cfg.show_help,
        )
    end
    return (cfg, pace_us)
end
