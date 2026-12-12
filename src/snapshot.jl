# Pure Core Wait-Free Triple-Buffered SPSC SnapshotBridge{T}.
# Zero I/O, zero C/FFI, zero Framebuffer — 0 B/frame UI reads and --trim=safe.

const _SNAP_SEQ_MASK  = UInt64(0x1fffffffffffffff)
const _SNAP_DIRTY_BIT = UInt64(1) << 63
const _SNAP_IDX_MASK  = UInt64(3)

"""
    SnapshotBridge{T}
    SnapshotBridge(b1::T, b2::T, b3::T)
    SnapshotBridge(init_fn)

Wait-free triple-buffered single-producer/single-consumer (SPSC) snapshot bridge
between a simulation/acquisition producer and a `0 B/frame` UI consumer.

Slot 1 starts as the producer write buffer, slot 2 as the middle exchange slot,
and slot 3 as the consumer read buffer. Core layer, `--trim=safe` compatible.

See also: [`writer_buffer`](@ref), [`reader_buffer`](@ref), [`publish!`](@ref), [`acquire_latest!`](@ref), [`snapshot_seq`](@ref).

# Stable fields

`slots` is the triple buffer. Read and write through [`writer_buffer`](@ref), [`reader_buffer`](@ref), [`publish!`](@ref), and [`acquire_latest!`](@ref).

# Do not read or construct positionally

`write_idx`, `read_idx`, and the sequence words are the exchange protocol. Do not build a `SnapshotBridge` by field position.

# Examples
```jldoctest
julia> bridge = SnapshotBridge(() -> Ref(0))
SnapshotBridge{Base.RefValue{Int64}}((Base.RefValue{Int64}(0), Base.RefValue{Int64}(0), Base.RefValue{Int64}(0)), 1, 3, 0x0000000000000000, 0x0000000000000000, 0x0000000000000001)

julia> writer_buffer(bridge)[] = 42;

julia> publish!(bridge)
0x0000000000000001

julia> buf, seq, fresh = acquire_latest!(bridge); (buf[], seq, fresh)
(42, 0x0000000000000001, true)
```
"""
mutable struct SnapshotBridge{T}
    const slots::Tuple{T, T, T}
    write_idx::Int32
    read_idx::Int32
    prod_seq::UInt64
    cons_seq::UInt64
    @atomic shared::UInt64
end

function SnapshotBridge(b1::T, b2::T, b3::T) where {T}
    # Initially: slot 1 = producer write, slot 2 = middle (clean), slot 3 = consumer read
    return SnapshotBridge{T}((b1, b2, b3), Int32(1), Int32(3), UInt64(0), UInt64(0), UInt64(1))
end

@inline SnapshotBridge(init_fn::F) where {F} =
    SnapshotBridge(init_fn(), init_fn(), init_fn())

"""
    writer_buffer(b::SnapshotBridge{T}) -> T

Return the producer's current writable slot in `b` (`0 B` allocation).
Call [`publish!`](@ref) after mutating it.
"""
@inline function writer_buffer(b::SnapshotBridge{T})::T where {T}
    return @inbounds b.slots[b.write_idx]
end

"""
    reader_buffer(b::SnapshotBridge{T}) -> T

Return the consumer's current read-only slot in `b` without advancing (`0 B` allocation).
"""
@inline function reader_buffer(b::SnapshotBridge{T})::T where {T}
    return @inbounds b.slots[b.read_idx]
end

"""
    snapshot_seq(b::SnapshotBridge{T}) -> UInt64

Return the sequence number of the last snapshot acquired by the consumer.
"""
@inline function snapshot_seq(b::SnapshotBridge{T})::UInt64 where {T}
    return b.cons_seq
end

"""
    publish!(b::SnapshotBridge{T}) -> UInt64

Atomically publish the current [`writer_buffer`](@ref) and swap in a free slot
for the producer, returning the new monotonic sequence number (`0 B` allocation).
"""
function publish!(b::SnapshotBridge{T})::UInt64 where {T}
    next_seq = (b.prod_seq + UInt64(1)) & _SNAP_SEQ_MASK
    b.prod_seq = next_seq
    new_val = _SNAP_DIRTY_BIT | (next_seq << 2) | UInt64(b.write_idx - Int32(1))
    old_val = @atomicswap :sequentially_consistent b.shared = new_val
    b.write_idx = Int32((old_val & _SNAP_IDX_MASK) + UInt64(1))
    return next_seq
end

"""
    acquire_latest!(b::SnapshotBridge{T}) -> Tuple{T, UInt64, Bool}

Acquire the latest published slot if dirty, returning `(slot, seq, is_fresh)`
with `0 B` allocation. If no new snapshot was published, returns the existing
[`reader_buffer`](@ref) with `is_fresh == false`.
"""
function acquire_latest!(b::SnapshotBridge{T})::Tuple{T, UInt64, Bool} where {T}
    cur = @atomic :acquire b.shared
    if (cur & _SNAP_DIRTY_BIT) == UInt64(0)
        return ((@inbounds b.slots[b.read_idx]), b.cons_seq, false)
    end
    new_val = (b.cons_seq << 2) | UInt64(b.read_idx - Int32(1))
    old_val = @atomicswap :sequentially_consistent b.shared = new_val
    b.read_idx = Int32((old_val & _SNAP_IDX_MASK) + UInt64(1))
    b.cons_seq = (old_val >> 2) & _SNAP_SEQ_MASK
    return ((@inbounds b.slots[b.read_idx]), b.cons_seq, true)
end
