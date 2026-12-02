# Milestone 6 Tracer-Bullet Vertical Slice DAG (`StaticGfx`)

- **Spec:** [`docs/specs/milestone-6-plots-chrome-io.md`](./milestone-6-plots-chrome-io.md)
- **Rule:** Every slice cuts end-to-end across affected layers, lands with unit + invariant tests, and keeps `./run.sh test`, `./run.sh app`, `./run.sh trim`, and `./run.sh crap` green.

```mermaid
flowchart LR
    S1["M6-S1: Plot v3 Core (StripBuffer, 100k Min-Max Decimation, Dual-Y) (Lane A)"] --> S2["M6-S2: Plot v3 Linking & Measurement Cursors (PlotLinkGroup, C1/C2)"]
    S2 --> S5["M6-S5: ProcessHMI Workstation Upgrade + ADR-0007 + Docs/CI & Gate"]
    S3["M6-S3: Workstation Chrome & Trim-Safe INI SettingsStore (Lane B)"] --> S5
    S4["M6-S4: Trim-Safe POSIX poll() Hardware I/O: TCP/UDP/Serial (Lane C)"] --> S5
```

---

## `M6-S1`: Plot v3 Core — `StripBuffer`, 100k-Point Min-Max Decimation & Dual Y-Axis *(Lane A)*

- **Vertical Goal:** Add pre-allocated `StripBuffer` history (replacing fixed short sliding arrays so full run history is preserved without clipping), streaming min-max pixel-bucket decimation in `_emit_plot_line!` (reducing 100k+ samples to `<= 2 * ceil(pr.w)` line segments with exact peak/trough envelopes at `0 B/frame`), and Dual Y-axis (`y_axis = 0x00 | 0x01`, right-hand ticks/labels, linear or log10) inside pure-Core `src/ui_plots.jl`.
- **Pre-Agreed Public Seam:** `StripBuffer`, `strip_push!`, `strip_clear!`, `strip_length`, `strip_view`, `strip_copy_into!`, `PlotSeriesView(...; y_axis, start_idx, point_count)`, `PlotMarker(0x02, ...)`, `PlotConfig(...; y2_label, log_y2, auto_bounds_y2, default_y2_min, default_y2_max, decimate)`.
- **Depends On:** None (`Parallel Lane: A`, file-disjoint from `M6-S3` and `M6-S4` except `src/StaticGfx.jl` & `test/runtests.jl`)
- **File Ownership:** `src/ui_plots.jl`, `src/StaticGfx.jl`, `test/test_plots_v3.jl` (new), `test/runtests.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_plots_v3.jl` (exit `0`, 100k-pt decimation command count `<= 2 * ceil(w) + 64`, peak/trough preservation, `StripBuffer` wrap/copy, Dual-Y bounds & ticks, `@allocated == 0`, `code_typed`)
  - `./run.sh test && ./run.sh crap` (all exit `0`, Core CRAP `<= 30`)

---

## `M6-S2`: Plot v3 Linking & Measurement Cursors (`PlotLinkGroup`, `C1`/`C2`)

- **Vertical Goal:** Add `PlotLinkGroup` to synchronize X-zoom, X-pan, hover X-crosshair, and draggable vertical `C1`/`C2` measurement cursors (`Δx`, `Δy`, `1/Δx` Hz HUD) across stacked `ui_plot!` widgets at `0 B/frame` without introducing abstract fields or dynamic dispatch into `PlotRenderReq`.
- **Pre-Agreed Public Seam:** `PlotLinkGroup`, `reset_plot_link!`, `plot_link_set_cursors!`, `plot_cursor_delta`, `ui_plot!(...; link = nothing)`.
- **Depends On:** `M6-S1` (`Parallel Lane: A`)
- **File Ownership:** `src/ui_plots.jl`, `src/ui_widgets.jl`, `src/StaticGfx.jl`, `test/test_plots_v3.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_plots_v3.jl` (exit `0`, linked X-zoom/pan/hover sync across 2 plots, `C1`/`C2` drag & `Δx`/`1/Δx` Hz readout, `@allocated == 0`, `code_typed`)
  - `./run.sh test && ./run.sh crap` (all exit `0`, Core CRAP `<= 30`)

---

## `M6-S3`: Workstation Chrome & Trim-Safe INI `SettingsStore` *(Lane B)*

- **Vertical Goal:** Implement pure-Core Workstation Chrome (`shortcut_pressed`, Menu Bar `begin_menu_bar!`/`begin_menu!`/`ui_menu_item!`, Status Bar `begin_status_bar!`/`ui_status_item!`, Collapsible Accordion `begin_section!`/`end_section!`, and `Z_POPUP` `ToastQueue`/`ui_toasts!`) plus Platform Shell trim-safe INI/KV persistence (`SettingsStore`, `settings_load!`, `settings_save`, typed `settings_get_*`/`settings_set!` via libc stdio).
- **Pre-Agreed Public Seam:** `KEY_E`, `KEY_M`, `KEY_O`, `KEY_P`, `KEY_S`, `KEY_T`, `shortcut_pressed`, `begin_menu_bar!`, `begin_menu!`, `ui_menu_item!`, `end_menu!`, `end_menu_bar!`, `begin_status_bar!`, `ui_status_item!`, `end_status_bar!`, `begin_section!`, `end_section!`, `ToastSeverity`, `TOAST_INFO`, `TOAST_SUCCESS`, `TOAST_WARN`, `TOAST_ERROR`, `ToastQueue`, `push_toast!`, `step_toasts!`, `ui_toasts!`, `SettingsStore`, `settings_load!`, `settings_save`, `settings_get_string`, `settings_get_float`, `settings_get_int`, `settings_get_bool`, `settings_set!`.
- **Depends On:** None (`Parallel Lane: B`, file-disjoint from `M6-S1`/`M6-S2`/`M6-S4` except `src/StaticGfx.jl` & `test/runtests.jl`)
- **File Ownership:** `src/types.jl`, `src/ui_overlays.jl`, `src/layout_engine.jl`, `src/ui_chrome.jl` (new), `src/settings.jl` (new), `src/StaticGfx.jl`, `test/test_chrome_settings.jl` (new), `test/runtests.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_chrome_settings.jl` (exit `0`, menu open/hover/select + `Z_POPUP` isolation, accordion collapse/expand, toast expiry, `shortcut_pressed`, INI round-trip + missing/corrupt fallback, `@allocated == 0`, `code_typed`)
  - `./run.sh test && ./run.sh app && ./run.sh crap` (all exit `0`, Clean Architecture Dependency Rule, Core CRAP `<= 30`)

---

## `M6-S4`: Trim-Safe POSIX `poll()` Live Hardware I/O (`src/io_poll.jl`) *(Lane C)*

- **Vertical Goal:** Build a zero-dependency, `juliac --trim=safe` Platform Shell POSIX `poll()` adapter (`src/io_poll.jl`) supporting non-blocking UDP, TCP (client + listener/accept), and Linux Serial (`/dev/ttyUSB*`/`/dev/ttyACM*` via libc `termios`) driven synchronously inside `step_fn` with `0 B` steady-state `io_poll_read!` allocations and zero spawned Julia `Task`s.
- **Pre-Agreed Public Seam:** `IOTransportKind` (`IO_NONE`, `IO_TCP`, `IO_UDP`, `IO_SERIAL`), `IOPollEndpoint`, `io_is_open`, `io_local_port`, `io_open_udp!`, `io_open_tcp!`, `io_listen_tcp!`, `io_accept_tcp!`, `io_open_serial!`, `io_poll_read!`, `io_write`, `io_close!`.
- **Depends On:** None (`Parallel Lane: C`, file-disjoint from `M6-S1`..`M6-S3` except `src/StaticGfx.jl` & `test/runtests.jl`)
- **File Ownership:** `src/io_poll.jl` (new), `src/StaticGfx.jl`, `test/test_io_poll.jl` (new), `test/runtests.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_io_poll.jl` (exit `0`, loopback UDP round-trip, loopback TCP listen/accept/read/write, Linux PTY serial `termios` round-trip, `io_poll_read!` `@allocated == 0`)
  - `./run.sh test && ./run.sh trim` (all exit `0`, Dependency Rule & `--trim=safe` compilation)

---

## `M6-S5`: `ProcessHMI` Workstation Upgrade + `ADR-0007` + Docs/CI Sync & Validator Gate

- **Vertical Goal:** Upgrade `examples/process_hmi/` (`./run.sh hmi`, `./run.sh hmi-trim`) into a full Milestone 6 Workstation HMI featuring Menu Bar, Status Bar, Collapsible Sections, Toasts, INI `SettingsStore` persistence, Dual-Y + Linked Stacked Strip Charts (`StripBuffer` preserving full run history without clipping + `C1`/`C2` cursors), and optional `--udp-port=PORT` live `io_poll` telemetry ingestion at `0 B/frame` under `juliac --trim=safe`; author `ADR-0007`, sync `docs/ONTOLOGY.md`, `README.md`, `AGENTS.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml`, and pass full Test Gauntlet + independent `validator`.
- **Pre-Agreed Public Seam:** `ProcessHMIAppState` (M6 workstation state, `StripBuffer`, `PlotLinkGroup`, `ToastQueue`, `SettingsStore`, `IOPollEndpoint`), `--udp-port=PORT`, `./run.sh hmi`, `./run.sh hmi-trim`, `docs/adr/0007-plots-v3-chrome-and-io-poll.md`.
- **Depends On:** `M6-S2`, `M6-S3`, `M6-S4` (`Parallel Lane: Main`)
- **File Ownership:** `examples/process_hmi/hmi_app.jl`, `examples/process_hmi.jl`, `test/test_hmi_example.jl`, `docs/adr/0007-plots-v3-chrome-and-io-poll.md` (new), `docs/ONTOLOGY.md`, `README.md`, `AGENTS.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_hmi_example.jl` (exit `0`, full-history `StripBuffer` non-clipping, linked Dual-Y + `C1`/`C2` cursors, settings persistence, loopback UDP `io_poll` ingestion, `0 B/frame`)
  - `./run.sh hmi-trim && ./run.sh test && ./run.sh app && ./run.sh trim && ./run.sh crap` (all exit `0`, `max_frame_alloc_bytes=0`, `sim_steps_delta >= 20`, Core CRAP `<= 30`)
  - Independent `validator` subagent returns `APPROVED`
