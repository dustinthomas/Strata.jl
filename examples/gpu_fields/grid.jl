module ScalarFields

export GridAxis, GridSnapshot, cell_at, center, publish_grid!, copy_rows!

"""Uniform cell edges in physical coordinates. Increasing y points up."""
struct GridAxis
    lower::Float32
    step::Float32
    count::Int
    unit::String

    function GridAxis(lower::Real, step::Real, count::Int, unit::String)
        a, d = Float32(lower), Float32(step)
        count > 0 || throw(ArgumentError("empty grid axis"))
        isfinite(a) && isfinite(d) && d > 0 || throw(ArgumentError("invalid axis"))
        # Reject axes too fine to distinguish a center from its bounding edges.
        edge = a
        for i in 1:count
            mid = fma(Float32(i) - 0.5f0, d, a)
            next = fma(Float32(i), d, a)
            edge < mid < next && isfinite(next) || throw(ArgumentError("unresolvable cell"))
            edge = next
        end
        new(a, d, count, unit)
    end
end

function center(axis::GridAxis, i::Int)
    1 <= i <= axis.count || throw(BoundsError(axis, i))
    return fma(Float32(i) - 0.5f0, axis.step, axis.lower)
end

"""One-based cell index, or zero outside the half-open domain."""
function cell_at(axis::GridAxis, position::Float32)
    position >= axis.lower || return 0
    # Compare actual edges so that rounding the inverse transform cannot
    # move an exact boundary into the preceding cell.
    lo, hi = 1, axis.count + 1
    while lo < hi
        mid = (lo + hi) >>> 1
        if position < fma(Float32(mid), axis.step, axis.lower)
            hi = mid
        else
            lo = mid + 1
        end
    end
    return lo <= axis.count ? lo : 0
end

"""One display-owned copy. Samples are indexed [x, y] from the lower left."""
mutable struct GridSnapshot
    x::GridAxis
    y::GridAxis
    unit::String
    samples::Matrix{Float32}
    generation::UInt64

    function GridSnapshot(x::GridAxis, y::GridAxis, unit::String, source::Matrix{Float32})
        check_shape(x, y, source)
        new(x, y, unit, copy(source), 1)
    end
end

function check_shape(x, y, source)
    size(source) == (x.count, y.count) || throw(DimensionMismatch("expected [x, y] samples"))
end

"""Publish between reads. The caller may reuse the solver buffer on return."""
function publish_grid!(grid::GridSnapshot, source::Matrix{Float32},
                       x::GridAxis = grid.x, y::GridAxis = grid.y, unit::String = grid.unit)
    check_shape(x, y, source)
    Base.mightalias(source, grid.samples) && throw(ArgumentError("expected independent storage"))
    generation = Base.Checked.checked_add(grid.generation, UInt64(1))
    samples = size(source) == size(grid.samples) ? grid.samples : similar(source)
    copyto!(samples, source)
    grid.x, grid.y, grid.unit = x, y, unit
    grid.samples, grid.generation = samples, generation
    return generation
end

"""Copy into top-first [row, column] order for a CPU heatmap, retaining nonfinite data."""
function copy_rows!(rows::Matrix{Float32}, grid::GridSnapshot)
    w, h = size(grid.samples)
    size(rows) == (h, w) || throw(DimensionMismatch("expected [row, column] output"))
    Base.mightalias(rows, grid.samples) && throw(ArgumentError("expected independent output"))
    # Tile the transpose to keep the strided reads in cache.
    @inbounds for j in 1:16:h, i in 1:16:w
        for x in i:min(i + 15, w), y in j:min(j + 15, h)
            rows[h + 1 - y, x] = grid.samples[x, y]
        end
    end
    return nothing
end

end
