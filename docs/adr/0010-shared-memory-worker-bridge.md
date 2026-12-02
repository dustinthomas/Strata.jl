# ADR-0010: Cross-Process Zero-Copy Shared-Memory Worker Bridge (`ShmBridge`)

- **Status:** Accepted
- **Date:** 2026-11-24
- **Milestone:** 9 (`M9-S1`–`M9-S4`)

## Context

`StaticGfx` compiles UI applications into `~4 MiB` `juliac --experimental --trim=safe` executables that launch in `~300 ms` and render at `0 B/frame`. However, `--trim=safe` restricts the trimmed binary from importing untrimmable Julia ecosystem packages (`OrdinaryDiffEq.jl`, `DataFrames.jl`, `DSP.jl`, `Images.jl`, `CUDA.jl`, `HTTP.jl`).

## Decision

1. **Flat `isbits` Protocol & Typed Slabs (`src/shm_protocol.jl`):**
   - Never share Julia GC-managed heap objects or pointers across processes.
   - Compute deterministic 64-byte-aligned offsets (`ShmSpec` -> `ShmLayout`) for a 320-byte header (`SHM_MAGIC`, `SHM_VERSION`, triple-buffer atomic state, heartbeats, PID, status), a `64 B` `ShmCommand` SPSC ring (`ShmCmdRing`), a power-of-two UTF-8 `LogRing`, and 3 triple-buffered data slots (`ShmSlotMeta`, `Float64` scalars, `Float64` plot `xs`/`ys`, `UInt32` `Texture2D` pixels).
2. **OS Shared-Memory Bridge (`src/shm_bridge.jl`):**
   - Map via POSIX `shm_open`/`ftruncate`/`mmap`/`munmap`/`shm_unlink` or Windows `CreateFileMappingA`/`MapViewOfFile` (plus `shm_create_inmemory` for unit tests).
   - Bind `Vector{Float64}`, `PlotSeriesView`, and `Texture2D` (`unsafe_wrap(..., own = false)`) once at `shm_create`/`shm_attach`, using `Core.Intrinsics.atomic_pointer*` for wait-free triple-buffer swaps (`SnapshotBridge` protocol) so `shm_acquire!` and UI rendering stay strictly **`0 B/frame`**.
3. **Dual-Mode Host/Attach & GC-Isolated Workbench (`examples/shm_workbench.jl`, `examples/shm_worker.jl`):**
   - Trimmed UI spawns a stock-Julia worker (`shm_spawn_worker`) or attaches via `--shm=<name>`, remaining locked at `0 B/frame` even during 500 ms worker GC/compute stalls.

## Consequences

- **Positive:** Trimmed StaticGfx frontends can drive arbitrary stock-Julia packages in a background worker with zero-copy plots/heatmaps, `0 B/frame` UI reads, and zero external dependencies in `Project.toml`.
- **Invariant:** `sizeof(DrawCommand) == 36`, `sizeof(ShmCommand) == 64`, `Core CRAP <= 30.0`, `0` dynamic dispatch (`code_typed`), and Clean Architecture Dependency Rule remain intact.
