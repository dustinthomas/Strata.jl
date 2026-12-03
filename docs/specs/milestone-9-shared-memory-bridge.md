# Milestone 9 Behavioral PRD: Zero-Copy Shared-Memory Worker Bridge (`ShmBridge`)

- **Status:** Implemented
- **Slice Plan:** [`docs/specs/milestone-9-slices.md`](./milestone-9-slices.md)
- **Scope:** Core (`src/shm_protocol.jl` `isbits` `ShmSpec`/`ShmLayout`/`ShmCommand`/`ShmSlotMeta`), Platform Shell (`src/shm_bridge.jl` OS `ShmBridge` + atomic triple-buffered slabs + `ShmCmdRing` + UTF-8 `LogRing` + `shm_spawn_worker`), and Flagship App (`ShmWorkbench` in `examples/shm_workbench.jl` + `examples/shm_worker.jl`)
- **Foundation ADRs:** [`ADR-0001`](../adr/0001-static-dispatch-drawlist-aot.md) – [`ADR-0009`](../adr/0009-docking-multiwindow-crossplatform.md), plus planned `ADR-0010`

---

## 1. Problem Statement

`StaticGfx` compiles into `~4 MiB` `--trim=safe` native UI executables that launch in `~300 ms` and render at `0 B/frame`. However, `--trim=safe` prohibits importing untrimmable ecosystem packages (`OrdinaryDiffEq.jl`, `DataFrames.jl`, `DSP.jl`, `Images.jl`, `CUDA.jl`, `HTTP.jl`) inside the trimmed UI binary.

To unlock the full Julia scientific & industrial ecosystem while keeping the UI binary instant-start and immune to worker GC pauses or JIT latency, Milestone 9 introduces a **cross-process zero-copy shared-memory bridge (`ShmBridge`)**:
- A flat `isbits` header + triple-buffered typed slabs (`Float64` scalars, `Float64` plot series, `UInt32` `Texture2D` pixels) + SPSC `ShmCmdRing` (UI → Worker) + SPSC UTF-8 `LogRing` (Worker → UI).
- Pre-bound zero-copy Julia `Vector{Float64}`, `PlotSeriesView`, and `Texture2D` views so `shm_acquire!` and UI rendering execute at **`0 B/frame`** steady state.

---

## 2. Domain Glossary (Ubiquitous Language)

| Term | Layer | Contract & Invariant |
| :--- | :--- | :--- |
| **`ShmSpec` / `ShmLayout`** | Core (`src/shm_protocol.jl`) | `isbits` descriptor (`n_scalars`, `n_series`, `series_len`, `tex_w`, `tex_h`, `log_cap_bytes`, `cmd_ring_cap`) and deterministic 64-byte-aligned byte-offset layout calculator (`compute_shm_layout`). |
| **`ShmCommand`** | Core (`src/shm_protocol.jl`) | Cache-line-aligned **64-byte `isbits`** command packet (`ShmCmdKind`, `param_id`, `arg_i64`, `arg_f64`, `arg_f64_2`, `seq`) sent from UI → Worker over `ShmCmdRing`. |
| **`ShmBridge`** | Shell (`src/shm_bridge.jl`) | OS shared-memory mapping (`SHM_HOST` / `SHM_WORKER`) over POSIX `shm_open`/`mmap` or Windows `CreateFileMappingA`/`MapViewOfFile` (plus `shm_create_inmemory` for deterministic unit tests) with atomic triple-buffer swaps (`0 B/frame` UI reads). |
| **`ShmWorkbench`** | App (`examples/shm_workbench.jl`, `examples/shm_worker.jl`) | Trimmed UI frontend paired with a stock-Julia worker streaming a live 2D wave-interference `Texture2D`, multi-series `Plot v3`, KPIs, log stream, and GC-isolation demo (`./run.sh shm-lab`, `./run.sh shm-lab-trim`). |

---

## 3. Public Seams & Contracts

1. **Pure-Core Protocol (`src/shm_protocol.jl`):**
   - `SHM_MAGIC`, `SHM_VERSION`, `ShmCmdKind`, `ShmStatus`, `ShmCommand`, `ShmSpec`, `ShmSlotMeta`, `ShmLayout`
   - `compute_shm_layout(spec::ShmSpec)::ShmLayout`
   - `shm_validate_header(magic::UInt64, version::UInt64, total_bytes::UInt64, spec::ShmSpec)::Bool`
   - `shm_is_alive(worker_hb_ns::UInt64, now_ns::UInt64, timeout_ns::UInt64)::Bool`
2. **OS `ShmBridge` (`src/shm_bridge.jl`):**
   - `ShmRole`, `ShmBridge`, `shm_create`, `shm_attach`, `shm_create_inmemory`, `shm_close!`
   - `shm_writer_scalars`, `shm_writer_xs`, `shm_writer_ys`, `shm_writer_texture`, `shm_writer_set_meta!`, `shm_publish!`
   - `shm_acquire!`, `shm_reader_meta`, `shm_reader_scalars`, `shm_reader_xs`, `shm_reader_ys`, `shm_reader_plot_views`, `shm_reader_texture`
   - `shm_host_heartbeat!`, `shm_worker_heartbeat!`, `shm_worker_status`, `shm_worker_pid`, `shm_worker_alive`
   - `shm_send_cmd!`, `shm_poll_cmd!`, `shm_push_log!`, `shm_drain_logs!`, `shm_spawn_worker`

---

## 4. Quantitative Invariants

- **Zero external dependencies** in `Project.toml`.
- **`sizeof(DrawCommand) == 36` (`isbits`)** and **`sizeof(ShmCommand) == 64` (`isbits`)**.
- **`0 B/frame` steady-state allocations** (`@allocated == 0`, `max_frame_alloc_bytes=0`) on `shm_acquire!`, `shm_send_cmd!`, `shm_drain_logs!` (empty), and `build_shm_workbench_frame!`.
- **Zero dynamic dispatch** (`code_typed`) on Core & hot `ShmBridge` paths; Core `CRAP <= 30.0` (`0` hotspots); Clean Architecture Dependency Rule passing.

---

## 5. Acceptance Criteria

- **AC-1 (`M9-S1`):** `ShmCommand` (`64 B`), `ShmSpec`, `ShmLayout`, and `ShmSlotMeta` are `isbits`; `compute_shm_layout` computes non-overlapping 64-byte-aligned regions; `shm_validate_header` and `shm_is_alive` pass all edge cases.
- **AC-2 (`M9-S2`):** `shm_create_inmemory` proves wait-free triple-buffer swaps, zero-copy `PlotSeriesView` & `Texture2D` reads, `ShmCmdRing` FIFO/backpressure, and UTF-8 `LogRing` wrap-around at `0 B/frame` with zero dynamic dispatch.
- **AC-3 (`M9-S3`):** Real 2-process POSIX `/dev/shm` integration test spawns a separate stock-Julia worker process, receives live plots/textures/logs, sends `SHM_CMD_SET_PARAM` & `SHM_CMD_SHUTDOWN`, and unlinks `/dev/shm/...` cleanly on exit.
- **AC-4 (`M9-S4`):** `./run.sh shm-lab-trim` compiles `build/staticgfx_shm_workbench` (`--trim=safe`), proves `max_frame_alloc_bytes=0` and `worker_frames_received > 0` with a real stock-Julia worker subprocess, and an independent review approves the result.

---

## 6. Tracer-Bullet Vertical Slice Summary

| Slice | Vertical Goal | Pre-Agreed Public Seam | Depends On | File Ownership | Exact Verification Oracle |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **M9-S1** | Pure-Core `ShmSpec`, `ShmLayout` & `ShmCommand` protocol | `SHM_MAGIC`, `SHM_VERSION`, `ShmCmdKind`, `ShmStatus`, `ShmCommand`, `ShmSpec`, `ShmSlotMeta`, `ShmLayout`, `compute_shm_layout`, `shm_validate_header`, `shm_is_alive` | — | `src/shm_protocol.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_shm_bridge.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M9-S2** | OS `ShmBridge` (triple-buffered slabs, `ShmCmdRing`, `LogRing`, in-memory) | `ShmRole`, `ShmBridge`, `shm_create`, `shm_attach`, `shm_create_inmemory`, `shm_close!`, `shm_publish!`, `shm_acquire!`, `shm_send_cmd!`, `shm_poll_cmd!`, `shm_push_log!`, `shm_drain_logs!`, `shm_reader_*`, `shm_writer_*`, `shm_heartbeat!` | `M9-S1` | `src/shm_bridge.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_shm_bridge.jl` | `julia --startup-file=no --project=. test/test_shm_bridge.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M9-S3** | Real 2-process POSIX `/dev/shm` IPC + `shm_spawn_worker` | `shm_spawn_worker`, multi-process `examples/shm_worker.jl` integration | `M9-S2` | `src/shm_bridge.jl`, `examples/shm_worker.jl`, `test/test_shm_bridge.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_shm_bridge.jl`, `./run.sh test` (`exit 0`) |
| **M9-S4** | `ShmWorkbench` (`./run.sh shm-lab`, `./run.sh shm-lab-trim`) + `ADR-0010` + Docs/CI & Review | `ShmWorkbenchAppState`, `build_shm_workbench_frame!`, `./run.sh shm-lab`, `./run.sh shm-lab-trim`, `ADR-0010` | `M9-S3` | `examples/shm_workbench.jl`, `examples/shm_workbench/workbench_app.jl`, `scripts/build_shm_trimmed.jl`, `run.sh`, `test/test_shm_example.jl`, `docs/adr/0010-shared-memory-worker-bridge.md`, `docs/ONTOLOGY.md`, `AGENTS.md`, `README.md`, `docs/src/dev/invariants_and_testing.md`, `.github/workflows/ci.yml` | `test/test_shm_example.jl`, `./run.sh shm-lab-trim`, `./run.sh test`, `./run.sh app`, `./run.sh crap`, all trimmed builds, independent review approved |

---

## 7. Explicit Non-Goals

- Sharing arbitrary Julia GC-managed heap objects or pointers across processes.
- Distributed multi-node RDMA/network transport (covered by `IOPollEndpoint` in `src/io_poll.jl`).
