# A CPU snapshot for a scalar field

This experiment uses only Julia Base. The solver owns a dense Float32 matrix with
the horizontal index first, like the native field upload. Its first sample
is the **lower left** cell. Positive x points right and positive y points up.
Each axis records its lower edge, positive uniform spacing, number of cells
and physical unit. Unit labels are descriptive. No conversion is implied.

From the repository root, try a temperature field with three columns and two rows.

```julia
include("examples/gpu_fields/grid.jl")
using .ScalarFields
x = GridAxis(-1, 0.5, 3, "m")
y = GridAxis(10, 2, 2, "mm")
solver = Float32[280 310; 290 320; 300 330]
field = GridSnapshot(x, y, "K", solver)
rows = zeros(Float32, 2, 3)
copy_rows!(rows, field)
@assert rows == Float32[310 320 330; 280 290 300]
@assert center(y, 1) == 11f0
@assert cell_at(x, -0.5f0) == 2
@assert cell_at(x, 0.5f0) == 0
solver .+= 1f0
@assert publish_grid!(field, solver) == 2
```

Each cell includes its lower edge and excludes its upper edge. Queries outside
the grid and nonfinite coordinates return index zero. Empty axes, indistinguishable
centers and nonfinite edges are rejected. Nonfinite samples survive the copy
so the display can mark them as missing. Apply that policy before mapping colors.
The existing heatmap uses top-first row and column indices. Use `copy_rows!`
only when that layout is needed.

## Ownership and invalidation

The initial copy is generation one. A successful publication increments the
counter once, even when the numbers happen to match. The solver must keep the
source stable during the copy and can reuse it immediately afterwards. The
display owns the snapshot. Treat its fields as read-only and finish every
read or upload before publishing again. This single-threaded prototype has
no synchronization. A concurrent solver needs a separate handoff.

For a resize, pass the new axes and optional value unit to
`publish_grid!(field, source, x, y, unit)`. A shape change replaces the sample
buffer. An incompatible shape or generation overflow leaves the last good
snapshot intact. Cache by snapshot identity and generation together. On restart
a new snapshot may have the same number. Panning and recoloring leave it alone.

On dusty, 100 warm 1024 × 1024 updates after ten warmups measured 0.085 ms
median and 0.092 ms p95 to publish, plus 1.22 ms median and 1.41 ms p95 for
the optional row conversion. Each operation allocated zero bytes at steady
size. These are CPU copies only, with no renderer or texture transfers.
