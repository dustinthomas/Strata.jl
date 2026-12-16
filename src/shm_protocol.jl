# Pure-Core Zero-Copy Shared-Memory Protocol (`M9-S1`).
# Zero I/O, zero ccall, zero Framebuffer — 100% concrete isbits & --trim=safe.

const SHM_MAGIC   = UInt64(0x5347465853484d31) # "SGFXSHM1"
const SHM_VERSION = UInt32(1)
"""
    SHM_MAGIC
    SHM_VERSION

Magic header (`"SGFXSHM1"`) and protocol version for [`ShmBridge`](@ref) shared-memory regions.
`SHM_VERSION` remains `1` for v2 because the trailing `ShmSpec` table/RPC fields are additive
and zero-initialized by older v1 hosts.
"""
SHM_MAGIC, SHM_VERSION

# Cache-line-aligned fixed header byte offsets (total header = 320 bytes)
const SHM_OFF_MAGIC         = Int64(0)
const SHM_OFF_VERSION       = Int64(8)
const SHM_OFF_TOTAL_BYTES   = Int64(16)
const SHM_OFF_TRIPLE_STATE  = Int64(64)
const SHM_OFF_HOST_HB_NS    = Int64(72)
const SHM_OFF_WORKER_HB_NS  = Int64(80)
const SHM_OFF_WORKER_PID    = Int64(88)
const SHM_OFF_WORKER_STATUS   = Int64(96)
const SHM_OFF_HOST_READ_SLOT  = Int64(104)
const SHM_OFF_CMD_HEAD        = Int64(128)
const SHM_OFF_CMD_TAIL      = Int64(136)
const SHM_OFF_LOG_HEAD      = Int64(192)
const SHM_OFF_LOG_TAIL      = Int64(200)
const SHM_OFF_SPEC          = Int64(256)
const SHM_HEADER_BYTES      = Int64(320)

@enum ShmCmdKind::UInt16 begin
    SHM_CMD_NONE       = 0x0000
    SHM_CMD_SET_PARAM  = 0x0001
    SHM_CMD_ACTION     = 0x0002
    SHM_CMD_TRIGGER_GC = 0x0003
    SHM_CMD_RESET      = 0x0004
    SHM_CMD_SHUTDOWN   = 0x0005
end
"""
    ShmCmdKind
    SHM_CMD_NONE
    SHM_CMD_SET_PARAM
    SHM_CMD_ACTION
    SHM_CMD_TRIGGER_GC
    SHM_CMD_RESET
    SHM_CMD_SHUTDOWN

Command opcode (`UInt16` enum) sent from host UI to worker via [`ShmCommand`](@ref).
"""
ShmCmdKind, SHM_CMD_NONE, SHM_CMD_SET_PARAM, SHM_CMD_ACTION, SHM_CMD_TRIGGER_GC, SHM_CMD_RESET, SHM_CMD_SHUTDOWN

@enum ShmStatus::UInt64 begin
    SHM_STATUS_BOOTING = UInt64(0)
    SHM_STATUS_READY   = UInt64(1)
    SHM_STATUS_BUSY_GC = UInt64(2)
    SHM_STATUS_STOPPED = UInt64(3)
end
"""
    ShmStatus
    SHM_STATUS_BOOTING
    SHM_STATUS_READY
    SHM_STATUS_BUSY_GC
    SHM_STATUS_STOPPED

Worker lifecycle state (`UInt64` enum) published via [`shm_worker_heartbeat!`](@ref).
"""
ShmStatus, SHM_STATUS_BOOTING, SHM_STATUS_READY, SHM_STATUS_BUSY_GC, SHM_STATUS_STOPPED

"""
    ShmCommand(kind::ShmCmdKind; flags = 0, param_id = 0, arg_i64 = 0, arg_f64 = 0.0, arg_f64_2 = 0.0, seq = 0)

64-byte `isbits` command packet queued in the [`ShmBridge`](@ref) host-to-worker command ring.

`_pad1`, `_pad2`, and `_pad3` are frozen encoding that keep the packet at 64 bytes. They are not a user knob.

# Stable fields

`kind`, `flags`, `param_id`, `arg_i64`, `arg_f64`, `arg_f64_2`, and `seq` are the supported surface. Construct with the keyword constructor.

# Do not read or construct positionally

Do not read or write the `_pad*` fields, and do not build a `ShmCommand` by field position.
"""
struct ShmCommand
    kind::ShmCmdKind
    flags::UInt16
    param_id::Int32
    arg_i64::Int64
    arg_f64::Float64
    arg_f64_2::Float64
    seq::UInt64
    _pad1::UInt64
    _pad2::UInt64
    _pad3::UInt64
end

@inline function ShmCommand(kind::ShmCmdKind;
                            flags::UInt16 = UInt16(0),
                            param_id::Int32 = Int32(0),
                            arg_i64::Int64 = Int64(0),
                            arg_f64::Float64 = 0.0,
                            arg_f64_2::Float64 = 0.0,
                            seq::UInt64 = UInt64(0))::ShmCommand
    return ShmCommand(kind, flags, param_id, arg_i64, arg_f64, arg_f64_2, seq, UInt64(0), UInt64(0), UInt64(0))
end

"""
    ShmSpec(; n_scalars = 16, n_series = 2, series_len = 256, tex_w = 64, tex_h = 64, cmd_cap = 64, log_bytes = 16384)

Immutable `isbits` geometry specification for a [`ShmBridge`](@ref) shared-memory region.

`_pad` is frozen encoding. It is not a user knob.

# Stable fields

`n_scalars`, `n_series`, `series_len`, `tex_w`, `tex_h`, `log_cap_bytes`, `cmd_ring_cap`, `table_rows`, `table_cols`, `table_cell_bytes`, and `rpc_slots` are the supported surface. Construct with the keyword constructor.

# Do not read or construct positionally

Do not read `_pad`, and do not build a `ShmSpec` by field position.
"""
struct ShmSpec
    n_scalars::Int32
    n_series::Int32
    series_len::Int32
    tex_w::Int32
    tex_h::Int32
    log_cap_bytes::Int32
    cmd_ring_cap::Int32
    _pad::Int32
    table_rows::Int32
    table_cols::Int32
    table_cell_bytes::Int32
    rpc_slots::Int32
end

ShmSpec(ns::Int32, nr::Int32, sl::Int32, tw::Int32, th::Int32, lc::Int32, cc::Int32, pad::Int32) =
    ShmSpec(ns, nr, sl, tw, th, lc, cc, pad, Int32(0), Int32(0), Int32(32), Int32(0))

@inline function _shm_next_pow2(n::Int32)::Int32
    p = Int32(1)
    while p < n && p < Int32(1 << 24)
        p <<= 1
    end
    return p
end

const SHM_MAX_SCALARS      = Int32(4096)
const SHM_MAX_SERIES       = Int32(64)
const SHM_MAX_SERIES_LEN   = Int32(1_048_576)
const SHM_MAX_TEX_DIM      = Int32(4096)
const SHM_MAX_LOG_CAP_BYTES = Int32(1_048_576)
const SHM_MAX_CMD_RING_CAP = Int32(4096)

function ShmSpec(; n_scalars::Int = 16, n_series::Int = 2, series_len::Int = 256,
                 tex_w::Int = 128, tex_h::Int = 128,
                 log_cap_bytes::Int = 8192, cmd_ring_cap::Int = 64,
                 table_rows::Int = 0, table_cols::Int = 0,
                 table_cell_bytes::Int = 32, rpc_slots::Int = 0)::ShmSpec
    ns = Int32(clamp(n_scalars, 1, Int(SHM_MAX_SCALARS)))
    nr = Int32(clamp(n_series, 0, Int(SHM_MAX_SERIES)))
    sl = Int32(clamp(series_len, 1, Int(SHM_MAX_SERIES_LEN)))
    tw = Int32(clamp(tex_w, 1, Int(SHM_MAX_TEX_DIM)))
    th = Int32(clamp(tex_h, 1, Int(SHM_MAX_TEX_DIM)))
    lc = _shm_next_pow2(Int32(clamp(log_cap_bytes, 256, Int(SHM_MAX_LOG_CAP_BYTES))))
    cc = _shm_next_pow2(Int32(clamp(cmd_ring_cap, 8, Int(SHM_MAX_CMD_RING_CAP))))
    tr = Int32(clamp(table_rows, 0, 4096))
    tc = Int32(clamp(table_cols, 0, 64))
    tcb = Int32(clamp(table_cell_bytes, 8, 256))
    rs = Int32(clamp(rpc_slots, 0, 256))
    return ShmSpec(ns, nr, sl, tw, th, lc, cc, Int32(0), tr, tc, tcb, rs)
end

@enum RpcStatus::UInt8 begin
    RPC_IDLE      = 0x00
    RPC_RUNNING   = 0x01
    RPC_DONE      = 0x02
    RPC_FAILED    = 0x03
    RPC_CANCELLED = 0x04
end
"""
    RpcStatus
    RPC_IDLE
    RPC_RUNNING
    RPC_DONE
    RPC_FAILED
    RPC_CANCELLED

Async RPC slot lifecycle status (`UInt8` enum) stored in [`ShmRpcState`](@ref).
"""
RpcStatus, RPC_IDLE, RPC_RUNNING, RPC_DONE, RPC_FAILED, RPC_CANCELLED

"""
    ShmRpcState

Concrete `isbits` async RPC slot record stored in `ShmBridge v2` shared memory.

# Stable fields

`req_id`, `cmd_kind`, `status`, `cancel_flag`, `progress`, `arg0`, `arg1`, `result0`, and `result1` are the wire record. Prefer [`shm_rpc_progress`](@ref) and the RPC calls over reading a slot you did not decode.

# Do not read or construct positionally

Field order is the wire encoding. Do not build a `ShmRpcState` by field position.
"""
struct ShmRpcState
    req_id::UInt32
    cmd_kind::UInt16
    status::UInt8
    cancel_flag::UInt8
    progress::Float32
    arg0::Float32
    arg1::Float32
    result0::Float32
    result1::Float32
end

# 64-byte single-writer RPC slot wire layout (host owns bytes 0..31, worker owns bytes 32..63)
const SHM_RPC_SLOT_BYTES      = Int64(64)
const SHM_RPC_OFF_HOST_SEQ    = Int64(0)   # UInt32 seqlock (odd=writing, even=published)
const SHM_RPC_OFF_REQ_ID      = Int64(4)   # UInt32 active request id (host-only)
const SHM_RPC_OFF_CMD_KIND    = Int64(8)   # UInt32 command kind (host-only)
const SHM_RPC_OFF_ARG0        = Int64(12)  # Float32 bitcast UInt32 (host-only)
const SHM_RPC_OFF_ARG1        = Int64(16)  # Float32 bitcast UInt32 (host-only)
const SHM_RPC_OFF_CANCEL_ID   = Int64(20)  # UInt32 cancelled req_id (host-only atomic)
const SHM_RPC_OFF_RESP_SEQ    = Int64(32)  # UInt32 seqlock (odd=writing, even=published)
const SHM_RPC_OFF_RESP_REQ_ID = Int64(36)  # UInt32 req_id answered by worker (worker-only)
const SHM_RPC_OFF_STATUS      = Int64(40)  # UInt32 RpcStatus (worker-only)
const SHM_RPC_OFF_PROGRESS    = Int64(44)  # Float32 bitcast UInt32 (worker-only)
const SHM_RPC_OFF_RESULT0     = Int64(48)  # Float32 bitcast UInt32 (worker-only)
const SHM_RPC_OFF_RESULT1     = Int64(52)  # Float32 bitcast UInt32 (worker-only)

"""
    ShmSlotMeta

`isbits` per-slot metadata header (`sim_time`, `step_count`, `series_valid_len`, `tex_valid`, `flags`).

# Stable fields

`sim_time`, `step_count`, `series_valid_len`, `tex_valid`, and `flags` are the supported surface.

# Do not read or construct positionally

Field order is the wire encoding. Do not build a `ShmSlotMeta` by field position.
"""
struct ShmSlotMeta
    sim_time::Float64
    step_count::Int64
    series_valid_len::Int32
    tex_valid::Int32
    flags::UInt64
end

"""
    ShmLayout

Computed cache-line-aligned byte offsets for all 3 triple-buffer slots, command ring, and log ring
within a [`ShmBridge`](@ref) region. Compute via [`compute_shm_layout`](@ref).

# Stable fields

None for application code. Call [`compute_shm_layout`](@ref) and pass the result through. Offsets are an encoding of [`ShmSpec`](@ref).

# Do not read or construct positionally

Do not build a `ShmLayout` by field position. A new field here changes the slab.
"""
struct ShmLayout
    total_bytes::Int64
    cmd_ring_offset::Int64
    cmd_ring_bytes::Int64
    log_ring_offset::Int64
    log_ring_bytes::Int64
    slot_offsets::NTuple{3, Int64}
    slot_stride::Int64
    meta_rel::Int64
    scalars_rel::Int64
    xs_rel::Int64
    ys_rel::Int64
    ys_stride::Int64
    tex_rel::Int64
    table_off::Int64
    table_bytes::Int64
    rpc_off::Int64
    rpc_bytes::Int64
end

@inline function _shm_align64(n::Int64)::Int64
    return (n + Int64(63)) & ~Int64(63)
end

@inline function _shm_table_cell_stride(cell_bytes::Int32)::Int64
    return (Int64(4) + Int64(cell_bytes) + Int64(3)) & ~Int64(3)
end

"""
    compute_shm_layout(spec::ShmSpec) -> ShmLayout

Compute 64-byte-aligned [`ShmLayout`](@ref) offsets and total byte size for `spec`.
"""
function compute_shm_layout(spec::ShmSpec)::ShmLayout
    cmd_off = _shm_align64(SHM_HEADER_BYTES)
    cmd_bytes = Int64(spec.cmd_ring_cap) * Int64(sizeof(ShmCommand))
    log_off = _shm_align64(cmd_off + cmd_bytes)
    log_bytes = Int64(spec.log_cap_bytes)
    slots_base = _shm_align64(log_off + log_bytes)

    meta_rel = Int64(0)
    scalars_rel = _shm_align64(Int64(sizeof(ShmSlotMeta)))
    xs_rel = _shm_align64(scalars_rel + Int64(spec.n_scalars) * Int64(8))
    ys_rel = _shm_align64(xs_rel + Int64(spec.series_len) * Int64(8))
    ys_stride = _shm_align64(Int64(spec.series_len) * Int64(8))
    tex_rel = _shm_align64(ys_rel + Int64(spec.n_series) * ys_stride)
    tex_bytes = Int64(spec.tex_w) * Int64(spec.tex_h) * Int64(4)
    slot_stride = _shm_align64(tex_rel + tex_bytes)

    s1 = slots_base
    s2 = s1 + slot_stride
    s3 = s2 + slot_stride
    cur_end = _shm_align64(s3 + slot_stride)

    table_off = Int64(0)
    table_bytes = Int64(0)
    if spec.table_rows > Int32(0) && spec.table_cols > Int32(0)
        table_off = cur_end
        table_bytes = Int64(spec.table_rows) * Int64(spec.table_cols) * _shm_table_cell_stride(spec.table_cell_bytes)
        cur_end = _shm_align64(table_off + table_bytes)
    end

    rpc_off = Int64(0)
    rpc_bytes = Int64(0)
    if spec.rpc_slots > Int32(0)
        rpc_off = cur_end
        rpc_bytes = Int64(spec.rpc_slots) * SHM_RPC_SLOT_BYTES
        cur_end = _shm_align64(rpc_off + rpc_bytes)
    end

    return ShmLayout(
        cur_end, cmd_off, cmd_bytes, log_off, log_bytes,
        (s1, s2, s3), slot_stride, meta_rel, scalars_rel, xs_rel, ys_rel, ys_stride, tex_rel,
        table_off, table_bytes, rpc_off, rpc_bytes
    )
end

@inline function _shm_valid_v1_spec(spec::ShmSpec)::Bool
    (Int32(1) <= spec.n_scalars <= SHM_MAX_SCALARS) || return false
    (Int32(0) <= spec.n_series <= SHM_MAX_SERIES) || return false
    (Int32(1) <= spec.series_len <= SHM_MAX_SERIES_LEN) || return false
    (Int32(1) <= spec.tex_w <= SHM_MAX_TEX_DIM) || return false
    (Int32(1) <= spec.tex_h <= SHM_MAX_TEX_DIM) || return false
    (Int32(256) <= spec.log_cap_bytes <= SHM_MAX_LOG_CAP_BYTES) || return false
    (Int32(8) <= spec.cmd_ring_cap <= SHM_MAX_CMD_RING_CAP) || return false
    ((spec.cmd_ring_cap & (spec.cmd_ring_cap - Int32(1))) == Int32(0)) || return false
    ((spec.log_cap_bytes & (spec.log_cap_bytes - Int32(1))) == Int32(0)) || return false
    return true
end

@inline function _shm_valid_v2_spec(spec::ShmSpec)::Bool
    (Int32(0) <= spec.table_rows <= Int32(4096)) || return false
    (Int32(0) <= spec.table_cols <= Int32(64)) || return false
    (Int32(0) <= spec.rpc_slots <= Int32(256)) || return false
    if spec.table_rows > Int32(0) && spec.table_cols > Int32(0)
        (Int32(8) <= spec.table_cell_bytes <= Int32(256)) || return false
    else
        (Int32(0) <= spec.table_cell_bytes <= Int32(256)) || return false
    end
    return true
end

@inline function _shm_checked_align64(n::Int64)::Tuple{Bool, Int64}
    n < Int64(0) && return (false, Int64(0))
    s, ov = Base.Checked.add_with_overflow(n, Int64(63))
    ov && return (false, Int64(0))
    return (true, s & ~Int64(63))
end

@inline function _shm_checked_mul_add_align64(base::Int64, a::Int64, b::Int64)::Tuple{Bool, Int64}
    prod, ov1 = Base.Checked.mul_with_overflow(a, b)
    ov1 && return (false, Int64(0))
    sumv, ov2 = Base.Checked.add_with_overflow(base, prod)
    ov2 && return (false, Int64(0))
    return _shm_checked_align64(sumv)
end

function _shm_checked_slot_stride(spec::ShmSpec)::Tuple{Bool, Int64}
    ok, scalars_rel = _shm_checked_align64(Int64(sizeof(ShmSlotMeta)))
    ok || return (false, Int64(0))
    ok, xs_rel = _shm_checked_mul_add_align64(scalars_rel, Int64(spec.n_scalars), Int64(8))
    ok || return (false, Int64(0))
    ok, ys_rel = _shm_checked_mul_add_align64(xs_rel, Int64(spec.series_len), Int64(8))
    ok || return (false, Int64(0))
    ok, ys_stride = _shm_checked_mul_add_align64(Int64(0), Int64(spec.series_len), Int64(8))
    ok || return (false, Int64(0))
    ok, tex_rel = _shm_checked_mul_add_align64(ys_rel, Int64(spec.n_series), ys_stride)
    ok || return (false, Int64(0))
    tex_px, ov_px = Base.Checked.mul_with_overflow(Int64(spec.tex_w), Int64(spec.tex_h))
    ov_px && return (false, Int64(0))
    return _shm_checked_mul_add_align64(tex_rel, tex_px, Int64(4))
end

function _shm_checked_v2_tail(cur_end::Int64, spec::ShmSpec)::Tuple{Bool, Int64}
    if spec.table_rows > Int32(0) && spec.table_cols > Int32(0)
        rc, ov = Base.Checked.mul_with_overflow(Int64(spec.table_rows), Int64(spec.table_cols))
        ov && return (false, Int64(0))
        ok, cur_end = _shm_checked_mul_add_align64(cur_end, rc, _shm_table_cell_stride(spec.table_cell_bytes))
        ok || return (false, Int64(0))
    end
    if spec.rpc_slots > Int32(0)
        ok, cur_end = _shm_checked_mul_add_align64(cur_end, Int64(spec.rpc_slots), SHM_RPC_SLOT_BYTES)
        ok || return (false, Int64(0))
    end
    return (true, cur_end)
end

function _shm_checked_total_bytes(spec::ShmSpec)::Tuple{Bool, Int64}
    ok, cmd_off = _shm_checked_align64(SHM_HEADER_BYTES)
    ok || return (false, Int64(0))
    ok, log_off = _shm_checked_mul_add_align64(cmd_off, Int64(spec.cmd_ring_cap), Int64(sizeof(ShmCommand)))
    ok || return (false, Int64(0))
    ok, slots_base = _shm_checked_mul_add_align64(log_off, Int64(spec.log_cap_bytes), Int64(1))
    ok || return (false, Int64(0))
    ok, slot_stride = _shm_checked_slot_stride(spec)
    ok || return (false, Int64(0))
    ok, cur_end = _shm_checked_mul_add_align64(slots_base, Int64(3), slot_stride)
    ok || return (false, Int64(0))
    return _shm_checked_v2_tail(cur_end, spec)
end

function _shm_validate_spec!(spec::ShmSpec)::Nothing
    _shm_valid_v1_spec(spec) || error("Invalid ShmSpec: v1 geometry fields out of range or non-power-of-two ring capacity")
    _shm_valid_v2_spec(spec) || error("Invalid ShmSpec: v2 table/RPC fields out of range")
    ok, need = _shm_checked_total_bytes(spec)
    (ok && need >= SHM_HEADER_BYTES) || error("Invalid ShmSpec: computed shared-memory size overflows or is invalid")
    return nothing
end

"""
    shm_validate_header(magic::UInt64, version::UInt64, total_bytes::UInt64, spec::ShmSpec) -> Bool

Validate a shared-memory region header against [`SHM_MAGIC`](@ref), [`SHM_VERSION`](@ref), and `spec`.
"""
function shm_validate_header(magic::UInt64, version::UInt64, total_bytes::UInt64, spec::ShmSpec)::Bool
    magic == SHM_MAGIC || return false
    version == UInt64(SHM_VERSION) || return false
    _shm_valid_v1_spec(spec) || return false
    _shm_valid_v2_spec(spec) || return false
    ok, need = _shm_checked_total_bytes(spec)
    (ok && need >= SHM_HEADER_BYTES) || return false
    return total_bytes >= UInt64(need)
end

const _SHM_SEQ_MASK = UInt64(0x1fffffffffffffff)

"""
    _shm_recover_worker_slot(read_slot_1b::UInt64, triple_state::UInt64) -> Tuple{Bool, Int32, UInt64}

Pure-Core recovery of the worker's 1-based write slot and producer sequence
from `SHM_OFF_HOST_READ_SLOT` (`0` = legacy host, `1..3` = host read slot) and
`SHM_OFF_TRIPLE_STATE`. On legacy hosts (`read_slot_1b == 0`), succeeds only for
the untouched initial triple word (`triple_state == UInt64(1)`), returning
`(true, Int32(1), UInt64(0))`. Returns `(false, Int32(0), UInt64(0))` on any
other legacy snapshot, out-of-range fields, or torn (`r0 == m`) observations so
the caller can retry and fail closed.
"""
function _shm_recover_worker_slot(read_slot_1b::UInt64, triple_state::UInt64)::Tuple{Bool, Int32, UInt64}
    if read_slot_1b == UInt64(0)
        triple_state == UInt64(1) && return (true, Int32(1), UInt64(0))
        return (false, Int32(0), UInt64(0))
    end
    m = triple_state & UInt64(3)
    (read_slot_1b > UInt64(3) || m > UInt64(2)) && return (false, Int32(0), UInt64(0))
    seq = (triple_state >> 2) & _SHM_SEQ_MASK
    r0 = read_slot_1b - UInt64(1)
    r0 == m && return (false, Int32(0), UInt64(0))
    w0 = UInt64(3) - r0 - m
    return (true, Int32(w0 + UInt64(1)), seq)
end

"""
    shm_is_alive(worker_hb_ns::UInt64, now_ns::UInt64, timeout_ns::UInt64) -> Bool

Return `true` if `worker_hb_ns` is non-zero and within `timeout_ns` of `now_ns`.
"""
@inline function shm_is_alive(worker_hb_ns::UInt64, now_ns::UInt64, timeout_ns::UInt64)::Bool
    worker_hb_ns == UInt64(0) && return false
    now_ns <= worker_hb_ns && return true
    return (now_ns - worker_hb_ns) <= timeout_ns
end
