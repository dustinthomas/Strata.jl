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
