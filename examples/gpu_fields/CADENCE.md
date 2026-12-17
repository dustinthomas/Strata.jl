# Simulation cadence experiment

Run `julia --project=. examples/gpu_fields/cadence.jl` from the Strata root in a desktop GL session. The experiment models one second of a 60 Hz display using deterministic counters. It runs as fast as possible. It measures synchronized frame costs independently of the simulated clock.

The producer writes the staging grid completely before swapping it with the current grid. One sequence number marks each completed publication. The display uploads the latest generation once, then reuses it while changing the amplitude. Grid markers detect incomplete publications. The first upload after initialization is outside the counts.

| Solver Hz | Produced | Displayed updates | Superseded | Reused frames | Uploaded |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 0 | 0 | 0 | 0 | 60 | 0 |
| 10 | 10 | 10 | 0 | 50 | 40 MiB |
| 60 | 60 | 60 | 0 | 0 | 240 MiB |
| 120 | 120 | 60 | 60 | 0 | 240 MiB |

Each grid contains 1024 × 1024 Float32 samples. The two CPU grids use 8 MiB together. Measurements exclude generation, validation and initial resource setup. The separate upload measurement includes GL completion.

Use latest-value semantics for live visualization. A recorder or numerical integrator may need every step and should receive data independently. This model runs on one thread. A concurrent solver must protect the reader's snapshot against reuse until upload completes. A sequence number alone cannot provide that protection.
