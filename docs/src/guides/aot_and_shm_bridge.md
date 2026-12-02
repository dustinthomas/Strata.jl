```@meta
CurrentModule = Strata
```

# AOT Compilation (`--trim=safe`) & SHM Worker Bridge

Strata compiles to standalone `~3–4 MiB` native binaries via Julia `1.12+` `juliac --experimental --trim=safe`. When your application also needs arbitrary stock-Julia packages (DataFrames, DifferentialEquations, ML, HTTP), pair a trimmed Strata frontend ([`SHM_HOST`](@ref)) with a stock-Julia worker ([`SHM_WORKER`](@ref)) over POSIX shared memory ([`ShmBridge`](@ref)).

---

## 1. Building Trimmed Native Binaries

**Concept:** Keep all frame-loop code concrete, `isbits`, and statically dispatched (no `Any` containers, no runtime `eval`, no external `Project.toml` dependencies). Build and verify any of the 9 native binaries:

```bash
./run.sh trim         # Core Strata demo (~3-4 MiB native binary)
./run.sh gallery-trim # Interactive Widget & Milestone 11 Gallery
./run.sh rga-trim     # RGA Spectrum Analyzer
./run.sh vacuum-trim  # Vacuum Telemetry Monitor
./run.sh hmi-trim     # Vacuum & Thermal Process HMI
./run.sh studio-trim  # Strata Studio IDE + Designer
./run.sh shm-lab-trim # SHM Dual-Process Workbench
```

**Key Takeaways:**
- Every Core type (`DrawCommand`, `PlotSeriesView`, `WidgetID`, `Theme`) is `isbits` or backed by preallocated typed buffers so `juliac --trim=safe` tree-shakes unused runtime code cleanly.

---

## 2. Dual-Process SHM Worker Architecture

**Concept:** A trimmed Strata UI (`SHM_HOST`) spawns or attaches to a stock-Julia worker (`SHM_WORKER`) via [`shm_spawn_worker`](@ref) and [`ShmBridge`](@ref) over a lock-free shared-memory ring buffer ([`ShmCommand`](@ref), [`shm_send_cmd!`](@ref), [`shm_poll_cmd!`](@ref), [`shm_push_log!`](@ref), [`shm_drain_logs!`](@ref)). Even if the stock-Julia worker pauses for a 500 ms GC cycle, the UI stays locked at 60 FPS with `0 B/frame`.

```julia
# Host side (trimmed binary):
# - Reads zero-copy 2D field & 1D waveform slices from ShmBridge
# - Sends slider/button commands via shm_send_cmd!
# - Drains worker logs via shm_drain_logs!

begin_dock_space!(ui, widget_id("shm_dock"), ds; weight = 1.0f0)
    # Left pane: Worker Controls (Frequency, Damping, Amplitude, Pause/Reset, GC Stall button)
    # Top-center: 2D PDE Field via ui_heatmap! (zero-copy Texture2D)
    # Top-right: Wave Cross-Section via ui_plot! (zero-copy Plot v3)
    # Bottom: Worker Log Stream via ui_text_area! + LogBuffer
end_dock_space!(ui)
```

![SHM Workbench Architecture & UI](../assets/manual/guide_shm_workbench.png)

![Live 60 FPS SHM Workbench Video](../assets/manual/shm_workbench_live.mp4)

**Key Takeaways:**
- Commands travel `UI -> Worker` through [`shm_send_cmd!`](@ref) / [`shm_poll_cmd!`](@ref); telemetry, 2D fields, and logs travel `Worker -> UI` without serialization overhead.
- Run `./run.sh shm-lab` to launch the interactive dual-process workbench locally.
- Use `./run.sh shm-sysimage` to build a precompiled Model 2 worker sysimage (`--check-only` to validate without `PackageCompiler`).
- `ShmBridge v2` adds `shm_publish_table!`/`shm_reader_table_cell`, async RPC (`shm_send_rpc!`, `shm_rpc_progress`, `shm_rpc_cancel!`), and worker crash supervision (`shm_check_and_restart!`).
