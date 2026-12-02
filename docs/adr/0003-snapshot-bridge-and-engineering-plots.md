# ADR-0003: Wait-Free `SnapshotBridge{T}`, Pure Core 2D Plot Engine, `Z_MODAL`, & Engineering Apps

- **Status:** Accepted
- **Date:** 2026-11-23
- **Scope:** Milestone 2 Engineering Core (`src/snapshot.jl`, `src/ui_plots.jl`, `src/font_atlas.jl`, `src/ui_overlays.jl`, `src/ui_state.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_widgets.jl`, `src/types.jl`, `src/sdl_events.jl`) & Downstream Apps (`examples/rga_viewer.jl`, `examples/vacuum_monitor.jl`)

## Context

`ADR-0002` established a zero-allocation, zero-dependency, `--trim=safe` Core GUI layout and widget system. Real-time scientific and instrumentation desktop tools (such as the RGA Spectrum Analyzer and Live Vacuum Telemetry Monitor) require four additional Core capabilities without sacrificing `0 B/frame` steady-state allocations, `code_typed` static dispatch, or `juliac --trim=safe` AOT compilation:
1. Lock-free telemetry ingestion from background DAQ/compute threads without UI locks or heap copies.
2. Extended mouse/drag-and-drop input (`right-click`, `double-click`, `SDL_DROPFILE`) and native Linux file/folder pickers without Julia stdlib `open(::Cmd)` bloat.
3. A reusable Pure Core 2D scientific plotting widget (`Log10` Y, scientific notation, box/wheel zoom, right-drag/`Shift+Drag` pan, hover tooltips).
4. Modal dialog isolation (`Z_MODAL`) and virtualized multi-line log/text viewers (`LogBuffer` + `ui_text_area!`).

## Decision

1. **Wait-Free Triple-Buffered SPSC `SnapshotBridge{T}` (`src/snapshot.jl`)**:
   - Three pre-allocated slots `(b1, b2, b3)` with a packed `@atomic shared::UInt64` exchange word (`dirty` bit + `slot_idx`) and monotonic `prod_seq`/`cons_seq`.
   - Producer mutates `writer_buffer(bridge)` (copying from producer-owned state, never touching `reader_buffer`) and calls `publish!(bridge)`; UI thread calls `acquire_latest!(bridge)` at `0 B/frame`.
2. **Extended `InputState` & Trim-Safe Native Picker (`src/types.jl`, `src/sdl_events.jl`)**:
   - Decode `SDL_MouseButtonEvent.clicks` (double-click), right button, and `SDL_DROPFILE` (`0x1000`, `file` offset `8`, `SDL_free`) into fixed-size `InputState` byte buffers.
   - Provide `native_open_file` / `native_open_folder` using libc `popen`/`pclose` (`zenity`/`kdialog`) so Shell pickers compile cleanly under `--trim=safe`.
3. **Pure Core 2D Plot Engine (`src/ui_plots.jl`, `src/font_atlas.jl`)**:
   - `ui_plot!` renders `PLOT_LINE`, `PLOT_BAR`, and `PLOT_SCATTER` in linear or `Log10` Y scale via `DrawList` and pre-allocated `LayoutBuffer.plot_reqs`, with zero-alloc `draw_sdf_sci!` (SDF + bitmap `Glyph` fallback) and `draw_sdf_log10_tick!`.
4. **`Z_MODAL` Dialogs & Virtualized `LogBuffer` (`src/ui_overlays.jl`, `src/ui_state.jl`, `src/ui_containers.jl`, `src/ui_widgets.jl`)**:
   - `begin_modal!` / `end_modal!` push `NODE_MODAL` onto root `ZSTACK` + `OVERLAY_MODAL_CAPTURE` onto `Z_MODAL`, trapping `Tab`/`Shift+Tab` focus, blocking background pointer/key activation, and supporting `Escape` or outside-click dismissal.
   - `LogBuffer` ring buffer + `ui_text_area!` virtualizes visible lines via `scroll_visible_range` at `0 B/frame`.

## Invariants & Verified Baselines

- **Zero runtime dependencies** in `Project.toml`.
- **Clean Architecture Dependency Rule** mechanically enforced across all 12 Core files (`test/runtests.jl`).
- **Zero steady-state allocations** (`@allocated == 0` / `max_frame_alloc_bytes=0`) across Demo Scene 4 (`ui_plot!` + `ui_text_area!` + `Z_MODAL`), `build/staticgfx_rga`, and `build/staticgfx_vacuum` (multi-threaded SPSC stream) on CPU, Tiled CPU, OpenGL 3.3 Core, and `--trim=safe`.
- **Code quality:** Core `CRAP <= 30.0` (`0` Core hotspots) enforced via `./run.sh crap`.
