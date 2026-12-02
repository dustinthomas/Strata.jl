# ADR-0007: Plot v3 (`StripBuffer`, Min-Max Decimation, `PlotLinkGroup`), Workstation Chrome, and POSIX `poll()` Live I/O

- **Status:** Accepted
- **Date:** 2026-11-24
- **Milestone:** Milestone 6 (Phase A Completion — Engineering & Controls Workstation)
- **Related Specs:** [`docs/specs/milestone-6-plots-chrome-io.md`](../specs/milestone-6-plots-chrome-io.md), [`docs/specs/milestone-6-slices.md`](../specs/milestone-6-slices.md)

---

## Context

Milestones 1–5 established StaticGfx's zero-dependency Core, `ui_canvas!`, engineering Unicode & Bold SDF typography, vector icons, and precision controls (`ui_spinbox!`, `ui_gauge!`, `ui_led!`, `ui_segmented!`). Four workstation gaps remained before Phase B desktop generalization:
1. Short fixed-size plot arrays clipped historical runs, while large 100k-point strip charts overwhelmed `DrawList` budgets.
2. Multi-channel engineering analysis required Dual Y-axis (`y2`), synchronized X-zoom/pan/hover across stacked plots, and interactive `C1`/`C2` measurement cursors (`Δx`, `Δy`, `1/Δx` Hz).
3. Desktop engineering tools needed pure-Core Workstation Chrome (Menu Bar, Status Bar, Collapsible Accordion Sections, `Z_POPUP` Toasts, Shortcuts) and trim-safe INI persistence.
4. Live hardware telemetry (TCP/UDP/Serial) needed a non-blocking transport that works under `juliac --experimental --trim=safe`, where Julia `Task`s (`Threads.@spawn` / `Task(fn)`) are trimmed and libuv timers starve inside SDL/GL loops.

---

## Decisions

### 1. `StripBuffer` & Streaming Min-Max Pixel-Bucket Decimation (`src/ui_plots.jl`)
- `StripBuffer` stores pre-allocated `(xs, ys)` ring buffers (`strip_push!`, `strip_copy_into!`, `strip_view`) that integrate with `SnapshotBridge{T}` at `0 B/frame` without truncating long runs.
- `_emit_plot_line_decimated!` streams through `1..n` in a single pass when `cfg.decimate == true` and `n > 2 * ceil(pr.w)`, collapsing each horizontal pixel column to `(first_y, min_y, max_y, last_y)` segments. This caps emitted `Line` commands at `<= 2 * ceil(pr.w)` for 100k+ samples while preserving exact peak/trough envelopes and allocating `0 B`.

### 2. Concrete `PlotLinkGroup` & Dual Y-Axis Without Abstract Fields (`src/ui_plots.jl`, `src/ui_widgets.jl`)
- `PlotRenderReq` remains 100% concrete (`link::PlotLinkGroup`, `has_link::Bool`, defaulting to module constant `_UNLINKED_PLOT_GROUP`) so `LayoutBuffer.plot_reqs` has zero abstract fields and zero dynamic dispatch.
- `PlotLinkGroup` synchronizes `x_min`/`x_max` zoom/pan, hover X-crosshair, and draggable `C1`/`C2` vertical cursors across stacked `ui_plot!` widgets while preserving independent Y1 and Y2 (`y_axis = 0x01`) domains.

### 3. Clean Architecture Split: Core `ui_chrome.jl` vs. Shell `settings.jl` & `io_poll.jl`
- `src/ui_chrome.jl` (`shortcut_pressed`, `begin_menu_bar!`, `begin_menu!`, `begin_status_bar!`, `begin_section!`, `ToastQueue` / `ui_toasts!`) is 100% pure Core (zero I/O, zero FFI, `CRAP <= 30.0`), enforced by `test/runtests.jl`.
- `src/settings.jl` (`SettingsStore` INI/KV persistence via libc `fopen`/`fread`/`fwrite`/`fclose`) and `src/io_poll.jl` (`IOPollEndpoint` via POSIX libc `poll`/`socket`/`termios`) live in the **Platform Shell** layer so Core remains I/O-free.

### 4. Non-Blocking POSIX `poll()` Live Hardware I/O (`src/io_poll.jl`)
- `IOPollEndpoint` uses direct POSIX libc `ccall` (`socket`, `bind`, `connect`, `listen`, `accept`, `poll`, `recvfrom`, `read`, `write`, `sendto`, `termios`) with zero `Sockets` stdlib and zero spawned Julia `Task`s.
- `io_poll_read!` runs synchronously inside `run_app!(...; step_fn = ...)` at `0 B/frame`, verified across loopback UDP, loopback TCP, and Linux PTY serial devices (`posix_openpt`/`grantpt`/`unlockpt`/`ptsname`).

---

## Consequences

- **Positive:** `ProcessHMI` retains full run history, correlates Dual-Y & linked stacked strip charts with `C1`/`C2` cursors, persists INI settings, exposes workstation chrome, and ingests live UDP telemetry—all at `0 B/frame` under `juliac --trim=safe`.
- **Constraint:** `src/io_poll.jl` targets POSIX/Linux `poll()` and `termios`; Windows/macOS parity is deferred to Phase B (Milestones 7–8).
