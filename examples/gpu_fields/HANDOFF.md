# A heat solver with a bounded display handoff

Run the standalone experiment with two Julia threads.

```sh
julia --project=. --threads=2 examples/gpu_fields/producer.jl
```

The solver starts with a 293 K plate and a 373 K left boundary. Each explicit
diffusion step uses a five-point stencil with coefficient 0.2. The producer
records a checksum of every completed field and publishes a copy through
Strata's existing single-producer, single-consumer SnapshotBridge. The example
records one second of checksums for integrity checks. A lossless data logger
would save the actual samples at that same point in the solver.

The bridge owns three [grid snapshots](GRID.md). Only the writer touches
its staging slot. A publish exchanges it with the middle slot. Only the
display reads the acquired slot. Return from the display callback after
the last CPU read or synchronous upload. An asynchronous transfer must
finish using that memory before the next acquisition. A stalled display
can miss publications without stalling the producer. Its slot stays
intact even during a resize. Memory use is bounded by three grids plus
the solver's two working arrays and the separate recording.

A grid generation is local to its slot. Use the bridge sequence for stream
accounting and use snapshot identity together with generation for image
caching. Keep the bridge across solver restarts. If the entire stream is
replaced, reset the display counts and invalidate the previous image.
The bridge sequence wraps after 61 bits. Count fewer than one full cycle
of publications between acquisitions.

## What the test measures

The solver stalls for 50 ms at one quarter of its run and restarts with
a 257 × 129 plate halfway through, replacing the initial 320 × 180 plate.
The reader delays some uploads by 20 ms and validates the checksum before
and after each delay. A final acquisition drains the last publication.
Repeated frames include reads of the initial state. These counts vary with
scheduling. The tests separately check deterministic cadence and a producer
burst that replaces the middle slot 99 times during one read.

| Producer Hz | New displays | Repeats | Superseded | Recorded |
| ---: | ---: | ---: | ---: | ---: |
| 0 | 0 | 61 | 0 | 0 |
| 10 | 10 | 51 | 0 | 10 |
| 60 | 51 | 10 | 9 | 60 |
| 120 | 55 | 6 | 65 | 120 |

On dusty, a separate synchronous 1024 × 1024 stencil step, publication
and acquisition with a single sample read took 0.30 ms median and 0.58 ms
p95 over 100 steps after ten warmups. Steady-state allocation was zero.
The timed loop excludes recording and rendering. It transfers no textures.
