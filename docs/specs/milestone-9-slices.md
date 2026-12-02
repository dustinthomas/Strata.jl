# Milestone 9 Vertical Slice Plan: Zero-Copy Shared-Memory Worker Bridge

- **PRD:** [`docs/specs/milestone-9-shared-memory-bridge.md`](./milestone-9-shared-memory-bridge.md)

## Slice Dependency DAG

```mermaid
flowchart LR
    S1["M9-S1: Pure-Core ShmSpec, ShmLayout & ShmCommand"] --> S2["M9-S2: OS ShmBridge (Triple-Buffer Slabs, CmdRing, LogRing)"]
    S2 --> S3["M9-S3: 2-Process POSIX IPC & shm_spawn_worker"]
    S3 --> S4["M9-S4: ShmWorkbench App, shm-lab-trim, ADR-0010 & Validator"]
```

---

## Slice `M9-S1`: Pure-Core `ShmSpec`, `ShmLayout` & `ShmCommand` Protocol

- **Vertical Goal:** Define the `isbits` shared-memory protocol, cache-line-aligned 64-byte `ShmCommand`, deterministic `compute_shm_layout` offset calculator, header validation, and heartbeat liveness check in Pure Core.
- **Pre-Agreed Public Seam:** `SHM_MAGIC`, `SHM_VERSION`, `ShmCmdKind`, `ShmStatus`, `ShmCommand`, `ShmSpec`, `ShmSlotMeta`, `ShmLayout`, `compute_shm_layout`, `shm_validate_header`, `shm_is_alive`.
- **Depends On:** None.
- **File Ownership:** `src/shm_protocol.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_shm_bridge.jl`, `./run.sh test && ./run.sh crap` (`exit 0`, Core `CRAP <= 30.0`).

---

## Slice `M9-S2`: OS `ShmBridge` (Triple-Buffered Slabs, `ShmCmdRing`, `LogRing`)

- **Vertical Goal:** Implement OS shared-memory mapping (`shm_open`/`mmap` on POSIX, `CreateFileMappingA`/`MapViewOfFile` on Windows, plus `shm_create_inmemory`) with atomic triple-buffer swaps, pre-bound zero-copy `Vector{Float64}`/`PlotSeriesView`/`Texture2D` views, `ShmCmdRing`, and UTF-8 `LogRing` at `0 B/frame`.
- **Pre-Agreed Public Seam:** `ShmRole`, `ShmBridge`, `shm_create`, `shm_attach`, `shm_create_inmemory`, `shm_close!`, `shm_writer_scalars`, `shm_writer_xs`, `shm_writer_ys`, `shm_writer_texture`, `shm_writer_set_meta!`, `shm_publish!`, `shm_acquire!`, `shm_reader_meta`, `shm_reader_scalars`, `shm_reader_xs`, `shm_reader_ys`, `shm_reader_plot_views`, `shm_reader_texture`, `shm_send_cmd!`, `shm_poll_cmd!`, `shm_push_log!`, `shm_drain_logs!`, `shm_host_heartbeat!`, `shm_worker_heartbeat!`, `shm_worker_status`, `shm_worker_pid`, `shm_worker_alive`.
- **Depends On:** `M9-S1`.
- **File Ownership:** `src/shm_bridge.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_shm_bridge.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_shm_bridge.jl`, `./run.sh test && ./run.sh crap` (`exit 0`).

---

## Slice `M9-S3`: Real 2-Process POSIX IPC & Worker Spawner

- **Vertical Goal:** Spawn a real external stock-Julia worker (`examples/shm_worker.jl`) from `shm_spawn_worker`, stream live multi-series plots, `Texture2D` heatmap frames, and logs over POSIX `/dev/shm`, deliver `SHM_CMD_SET_PARAM` & `SHM_CMD_SHUTDOWN`, and verify clean `shm_unlink`.
- **Pre-Agreed Public Seam:** `shm_spawn_worker`, `examples/shm_worker.jl`, multi-process integration test in `test/test_shm_bridge.jl`.
- **Depends On:** `M9-S2`.
- **File Ownership:** `src/shm_bridge.jl`, `examples/shm_worker.jl`, `test/test_shm_bridge.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_shm_bridge.jl` and `./run.sh test` (`exit 0`).

---

## Slice `M9-S4`: `ShmWorkbench` App, `shm-lab-trim`, `ADR-0010`, Docs/CI & Validator

- **Vertical Goal:** Build `ShmWorkbench` (`./run.sh shm-lab`, `./run.sh shm-lab-trim`) pairing a `~4 MiB` `--trim=safe` `0 B/frame` UI with the stock-Julia scientific worker (including a 500 ms worker GC-stall proof), author `ADR-0010`, sync docs/CI, and pass independent `validator` audit.
- **Pre-Agreed Public Seam:** `ShmWorkbenchAppState`, `build_shm_workbench_frame!`, `./run.sh shm-lab`, `./run.sh shm-lab-trim`, `docs/adr/0010-shared-memory-worker-bridge.md`.
- **Depends On:** `M9-S3`.
- **File Ownership:** `examples/shm_workbench.jl`, `examples/shm_workbench/workbench_app.jl`, `scripts/build_shm_trimmed.jl`, `run.sh`, `test/test_shm_example.jl`, `docs/adr/0010-shared-memory-worker-bridge.md`, `docs/ONTOLOGY.md`, `AGENTS.md`, `README.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_shm_example.jl && ./run.sh shm-lab-trim && ./run.sh test && ./run.sh app && ./run.sh crap`, all trimmed builds, and independent `validator` `APPROVED` (`exit 0`).
