module FieldHandoff

using Strata
using ..ScalarFields
export FieldStream, submit!, DisplayCounts, present!

"""One writer and one display. Keep the stream alive across solver restarts."""
struct FieldStream
    bridge::SnapshotBridge{GridSnapshot}
    function FieldStream(initial::GridSnapshot)
        new(SnapshotBridge(() -> GridSnapshot(initial.x, initial.y, initial.unit, initial.samples)))
    end
end

"""Copy a completed step. Only the producer may call this function."""
function submit!(stream::FieldStream, samples::Matrix{Float32}, x::GridAxis, y::GridAxis, unit::String)
    slot = writer_buffer(stream.bridge)
    publish_grid!(slot, samples, x, y, unit)
    return publish!(stream.bridge)
end

mutable struct DisplayCounts
    displayed::UInt64
    repeated::UInt64
    superseded::UInt64
end
DisplayCounts() = DisplayCounts(0, 0, 0)

"""
Call consume(grid, sequence, fresh) synchronously, including on repeated frames.
Sequence zero starts with the initial field. Do not retain borrowed storage across
the next acquisition or call present! recursively.
"""
function present!(consume::F, stream::FieldStream, counts::DisplayCounts) where {F}
    previous = snapshot_seq(stream.bridge)
    grid, sequence, fresh = acquire_latest!(stream.bridge)
    if fresh
        counts.displayed += 1
        # SnapshotBridge uses a wrapping 61-bit publication sequence.
        counts.superseded += (sequence - previous - UInt64(1)) & ((UInt64(1) << 61) - 1)
    else
        counts.repeated += 1
    end
    return consume(grid, sequence, fresh)
end

end
