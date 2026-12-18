# Scientific workbenches

Run either application from the Strata project with Julia 1.12. Add
`--playing` to start immediately or `--headless --playing` to smoke-test
moving frames without opening a window.

```sh
julia --project=. examples/gpu_fields/thermal.jl
julia --project=. examples/gpu_fields/explorer.jl
```

Both examples use the [same view and probe controls](GRID.md). Run advances
once per rendered frame. Pause holds the displayed samples. Step advances
one publication and pauses. Reset restores the initial samples and clears
the trace, preserving the view and chosen scale. Wall time depends on the
display. Compare numerical results at the same step. The readout rounds
values for presentation. Use the Float32 samples for analysis.

## Hot plate

The grid covers 256 × 128 mm in 1 mm cells. The leftmost column is held at
373 K. The other edges stay at 293 K, with the left column taking precedence
at its two corners. Two Gaussian hot spots start inside the plate. One
displayed step advances eight diffusion substeps with the initial heat sources
removed after initialization. Each interior value retains 20 percent of
its old temperature and receives 20 percent from each of its four neighbors.
The weights sum to one, keeping new temperatures inside the prior range.
The test checks the impulse response, fixed edges, cooling and reset.
The coefficient is dimensionless. No particular material or time in seconds
is assumed.

## Membrane

The second application uses a closed-form standing wave. Its third horizontal
and second vertical modes have a 10 mm peak amplitude. Sixty steps make one
period. Tests check a zero crossing at step 15 and a sign reversal at step 30.
A deliberately missing region tests NaN handling. The same display reads
positions in meters here and millimeters on the plate.

## Measurements and ownership

On dusty, 100 warm 880 × 702 frames after 20 warmups included model update,
CPU color mapping, UI and GL execution through completion. Presentation
and screenshots were excluded. The last column measures application state
with Base.summarysize, excluding the renderer, font atlas and Julia runtime.

| Model | Moving median and p95 ms | Paused median and p95 ms | Changed image per step | State bytes |
| --- | --- | --- | ---: | ---: |
| Plate | 0.26 and 0.91 | 0.081 and 0.086 | 128 KiB | 683,647 |
| Membrane | 0.57 and 1.03 | 0.081 and 0.087 | 512 KiB | 2,125,391 |

Both paths allocated zero bytes per warm frame. Unchanged paused frames
changed no texture bytes. The interactive examples use CPU coloring with
Strata's normal image command so they also run on a software renderer.
The [GPU comparison](SCALAR.md) and [concurrent producer](HANDOFF.md)
exercise alternative paths separately.

To build both standalone executables on Linux, run the following from the
repository root. The normal trimming helper selects the system libraries.

```sh
julia --project=. -e '
include("scripts/trim_build_helper.jl")
for name in ("thermal", "explorer")
    build_trimmed_exe(name, ("examples", "gpu_fields", name * ".jl"), "strata_" * name)
end'
build/strata_thermal --headless --playing
build/strata_explorer --headless --playing
```

Keep the interface experimental. Both applications can own their sample
buffers and share the view, but their fixed 2:1 geometry and per-frame
step policy are specific to these examples. Integrate a sustained producer
with device recovery before deciding how a public API should represent
borrowed data, asynchronous transfers and invalidation. No package exports,
command layout changes or new runtime dependencies are required.
