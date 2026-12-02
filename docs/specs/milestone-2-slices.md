# Milestone 2 Tracer-Bullet Vertical Slice DAG (`StaticGfx`)

- **Spec:** [`docs/specs/milestone-2-engineering-core.md`](./milestone-2-engineering-core.md)
- **Rule:** Every slice cuts end-to-end across affected layers, lands with unit + invariant tests, and keeps `./run.sh test`, `./run.sh app`, `./run.sh trim`, and `./run.sh crap` green.

```mermaid
flowchart LR
    S1["M2-S1: SnapshotBridge{T} + Live Stream in Scene 4"] --> S2["M2-S2: InputState (Right-Click, DblClick, SDL_DROPFILE) + Native Picker"]
    S1 --> S3["M2-S3: Core ui_plot! (Line/Bar/Scatter, Log10, Zoom/Pan/Tooltip) (Lane A)"]
    S2 --> S3
    S2 --> S4["M2-S4: Z_MODAL Dialogs + Multi-Line ui_text_area! (Lane B)"]
    S3 --> S5["M2-S5: Upgrade RGA Viewer + New Live Vacuum Monitor App"]
    S4 --> S5
    S5 --> S6["M2-S6: Scene 4 Integration, ADR-0003, Docs Sync & M2 Release Gate"]
```

---

## `M2-S1`: Wait-Free Triple-Buffered `SnapshotBridge{T}` *(Tracer Bullet)*

- **Vertical Goal:** Add `SnapshotBridge{T}` (`writer_buffer`, `publish!`, `acquire_latest!`) in Pure Core (`src/snapshot.jl`), prove concurrent SPSC non-tearing and `0 B` UI reads, and wire a background telemetry producer into Scene 4.
- **Pre-Agreed Public Seam:** `SnapshotBridge`, `writer_buffer`, `publish!`, `acquire_latest!`.
- **Depends On:** None (`Parallel Lane: Main`)
- **File Ownership:** `src/snapshot.jl` (new), `src/StaticGfx.jl`, `test/test_snapshot.jl` (new, included by `test/runtests.jl`), `scripts/crap_score.jl`, `AGENTS.md`, `docs/src/dev/invariants_and_testing.md`
- **Verification Oracle:**
  - `./run.sh test` (exit `0`, 1,000+ concurrent publish/acquire stress + `@allocated == 0` + `code_typed`)
  - `./run.sh app` & `./run.sh trim` & `./run.sh crap` (all exit `0`, Core CRAP `<= 30`)

---

## `M2-S2`: Input Extensions (`Right-Click`, `Double-Click`, `SDL_DROPFILE`) & Native File Picker

- **Vertical Goal:** Extend `InputState` with right-mouse, double-click, and `SDL_DROPFILE` (`0x1000`) path decoding (C `offsetof` verified against `<SDL2/SDL_events.h>`), plus trim-safe Linux `native_open_file` / `native_open_folder` via libc `popen`/`pclose` (`zenity`/`kdialog`).
- **Pre-Agreed Public Seam:** `input_dropped_path`, `mouse_right_down`, `mouse_right_clicked`, `mouse_double_clicked`, `native_open_file`, `native_open_folder`.
- **Depends On:** `M2-S1` (`Parallel Lane: Main`)
- **File Ownership:** `src/types.jl`, `src/sdl_events.jl`, `src/StaticGfx.jl`, `test/test_input_focus.jl`
- **Verification Oracle:**
  - C `offsetof` check confirming `SDL_MouseButtonEvent.clicks`, `SDL_DropEvent.file`, and `SDL_DROPFILE == 0x1000`
  - `./run.sh test` & `./run.sh app` & `./run.sh trim` & `./run.sh crap` (all exit `0`)

---

## `M2-S3`: Reusable Core 2D Plot Engine (`ui_plot!`) *(Lane A)*

- **Vertical Goal:** Promote the `DrawList` 2D plot engine + `draw_sdf_sci!` / `draw_sdf_log10_tick!` into Pure Core (`src/ui_plots.jl`) supporting `PLOT_LINE`, `PLOT_BAR`, and `PLOT_SCATTER`, linear & `Log10` Y, wheel zoom, box zoom, right-drag / `Shift+Drag` pan, double-click reset, and hover tooltips at `0 B/frame`.
- **Pre-Agreed Public Seam:** `PlotKind`, `PlotDomain`, `PlotSeriesView`, `PlotConfig`, `PlotState`, `ui_plot!`, `draw_sdf_sci!`, `draw_sdf_log10_tick!`.
- **Depends On:** `M2-S1`, `M2-S2` (`Parallel Lane: A`, file-disjoint from `M2-S4`)
- **File Ownership:** `src/ui_plots.jl` (new), `src/font_atlas.jl`, `src/StaticGfx.jl`, `test/test_plots.jl` (new), `scripts/crap_score.jl`, `AGENTS.md`, `test/runtests.jl`
- **Verification Oracle:**
  - `./run.sh test` (exit `0`, `@allocated == 0` across line/bar/scatter + `code_typed` zero dynamic dispatch)
  - `./run.sh app` & `./run.sh trim` & `./run.sh crap` (exit `0`, Core CRAP `<= 30`)

---

## `M2-S4`: `Z_MODAL` Dialogs & Multi-Line `ui_text_area!` *(Lane B)*

- **Vertical Goal:** Implement `begin_modal!` / `end_modal!` on `Z_MODAL` (dimmed backdrop, centered frame, pointer/key isolation, `Escape` close) and `LogBuffer` + clipped scrollable `ui_text_area!` at `0 B/frame`.
- **Pre-Agreed Public Seam:** `begin_modal!`, `end_modal!`, `LogBuffer`, `push_log_line!`, `clear_log!`, `ui_text_area!`.
- **Depends On:** `M2-S2` (`Parallel Lane: B`, file-disjoint from `M2-S3`)
- **File Ownership:** `src/ui_overlays.jl`, `src/ui_widgets.jl`, `src/ui_state.jl`, `src/StaticGfx.jl`, `test/test_modal_textarea.jl` (new)
- **Verification Oracle:**
  - `./run.sh test` (exit `0`, modal hit/key blocking + `ui_text_area!` `@allocated == 0` + `code_typed`)
  - `./run.sh app` & `./run.sh trim` & `./run.sh crap` (exit `0`, Core CRAP `<= 30`)

---

## `M2-S5`: Upgrade `examples/rga_viewer.jl` & Build `examples/vacuum_monitor.jl`

- **Vertical Goal:** Migrate `examples/rga_viewer.jl` onto Core `ui_plot!`, right-drag pan, double-click reset, `SDL_DROPFILE` drag-and-drop, and `Open Files` / `Folder` native picker; and build `examples/vacuum_monitor.jl` (`./run.sh vacuum` & `./run.sh vacuum-trim`) streaming live multi-channel vacuum pressure via `SnapshotBridge` into `ui_plot!` + `ui_text_area!`.
- **Pre-Agreed Public Seam:** `./run.sh rga`, `./run.sh rga-trim`, `./run.sh vacuum`, `./run.sh vacuum-trim`.
- **Depends On:** `M2-S3`, `M2-S4` (`Parallel Lane: Main`)
- **File Ownership:** `examples/rga/rga_plot.jl`, `examples/rga/rga_app.jl`, `examples/vacuum_monitor.jl` (new), `scripts/build_vacuum_trimmed.jl` (new), `run.sh`, `test/test_rga_example.jl`, `test/test_vacuum_example.jl` (new)
- **Verification Oracle:**
  - `./run.sh rga-trim` & `./run.sh vacuum-trim` (exit `0`, `max_frame_alloc_bytes=0` on CPU & GL)
  - `julia --startup-file=no --project=. test/test_rga_example.jl && julia --startup-file=no --project=. test/test_vacuum_example.jl` (exit `0`)

---

## `M2-S6`: Scene 4 Live Telemetry Integration, `ADR-0003`, Docs Sync & M2 Release Gate

- **Vertical Goal:** Wire `SnapshotBridge` + `ui_plot!` + `ui_text_area!` + `Z_MODAL` into Scene 4, lock `docs/adr/0003-snapshot-bridge-and-engineering-plots.md`, sync `README.md` / `AGENTS.md` / `docs/src/dev/invariants_and_testing.md`, and pass the full Test Gauntlet + independent review.
- **Pre-Agreed Public Seam:** Scene 4 live streaming plot/modal/log showcase + `ADR-0003`.
- **Depends On:** `M2-S5` (`Parallel Lane: Main`)
- **File Ownership:** `src/demo_scenes.jl`, `docs/adr/0003-snapshot-bridge-and-engineering-plots.md` (new), `README.md`, `AGENTS.md`, `docs/src/dev/invariants_and_testing.md`
- **Verification Oracle:**
  - `./run.sh test && ./run.sh app && ./run.sh trim && ./run.sh crap && ./run.sh bench-backends && ./run.sh rga-trim && ./run.sh vacuum-trim` (all exit `0`)
  - Independent review approved
