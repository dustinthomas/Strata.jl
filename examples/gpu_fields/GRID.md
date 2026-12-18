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

## Explore a membrane

```sh
julia --project=. examples/gpu_fields/explorer.jl
julia --project=. examples/gpu_fields/explorer.jl --headless
```

The example samples a standing wave at cell centers. The pink square is a
deliberate gap. Click the palette name to cycle Viridis, Inferno, Plasma and
Grayscale. Edit Min and Max to hold a comparison range. Fit recomputes the
range from finite samples. A field without finite data uses 0 to 1 and
displays only the missing color. Equal bounds map the matching value to the
middle of the scale. Outliers clamp to the nearest endpoint. The legend
shows displacement in millimeters.

The CPU path reads the snapshot directly and writes a top-first ARGB image.
The lookup table contains 1,025 evenly spaced entries, including the exact
midpoint and endpoints. Round the normalized index to nearest with ties
to even. NaN and both infinities bypass this table. The scale, snapshot
identity and generation determine when to recolor. Changing the palette
preserves all solver samples. A changed CPU image needs a new texture
upload for GL presentation. An unchanged image keeps its texture version.

On dusty, alternating Viridis and Inferno on 1024 × 1024 uniform random
samples took 2.30 ms median and 2.36 ms p95 over 100 updates after ten
warmups. This excludes presentation and upload. Each change produces
4 MiB of pixels. Repeated frames change zero bytes. Both paths allocated
zero bytes at steady size.

## Inspect a cell

Click in the field to place the ring. X and Y give physical cell centers in
meters and Z gives displacement in millimeters. Use the arrow keys to walk
one cell at a time. After editing a number, click in the field to return
keyboard control. Scroll over a point to zoom around it, drag with the right
button to pan, and press Home to see the full grid. The canvas clips the
ring and the zoomed texture to the displayed rectangle.

Step advances the standing wave by one sixtieth of a period. The short trace
beside the readout retains the last 120 observed publications for that cell.
Newest samples appear at the right. The trace uses the color scale bounds
and breaks at missing values. A repeated frame or a palette change never
adds a point. Selecting a different cell, changing coordinates or units,
or switching snapshots starts a new history. This display history assumes a
single persistent snapshot and does not replace a solver recording.
