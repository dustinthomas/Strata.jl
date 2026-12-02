# Milestone 6 Behavioral PRD: Plot v3, Workstation Chrome & Trim-Safe Live Hardware I/O

- **Status:** Implemented
- **Slice Plan:** [`docs/specs/milestone-6-slices.md`](./milestone-6-slices.md)
- **Scope:** Core (`Plot v3` `StripBuffer`, Min-Max Decimation, Dual Y-Axis, `PlotLinkGroup` & `C1`/`C2` Cursors; `Workstation Chrome` in `src/ui_chrome.jl`), Platform Shell (`SettingsStore` INI persistence in `src/settings.jl`, POSIX `poll()` TCP/UDP/Serial hardware I/O in `src/io_poll.jl`), and Flagship App (`ProcessHMI` Workstation Upgrade in `examples/process_hmi/`)
- **Foundation ADRs:** [`ADR-0001`](../adr/0001-static-dispatch-drawlist-aot.md), [`ADR-0002`](../adr/0002-flat-layout-retained-widget-state.md), [`ADR-0003`](../adr/0003-snapshot-bridge-and-engineering-plots.md), [`ADR-0004`](../adr/0004-app-shell-themes-tables.md), [`ADR-0005`](../adr/0005-textures-heatmaps-png-and-atlas-cache.md), [`ADR-0006`](../adr/0006-controls-typography-canvas.md), plus planned `ADR-0007`

---

## 1. Problem Statement

Milestones 1–5 established StaticGfx's zero-dependency Core, three rendering backends (CPU, Tiled CPU, OpenGL 3.3), `ui_canvas!`, engineering Unicode & Bold SDF typography, vector icons, and precision controls (`ui_spinbox!`, `ui_gauge!`, `ui_led!`, `ui_segmented!`). Four remaining gaps block StaticGfx from serving as a complete **Engineering & Controls Workstation GUI** (Phase A completion, before Phase B desktop generalization):

1. **History Clipping & 100k-Point Strip-Chart Performance:** `ProcessHMI` currently uses a fixed 160-point sliding array (~2.6 s of history), causing older run history to clip/scroll away. Plotting long runs (10k–100k+ samples) directly emits one `Line` command per sample, exceeding `DrawList` budgets and rasterization budgets. Built-in **Min-Max Pixel-Bucket Decimation** and a Core `StripBuffer` are required so full run history renders at `0 B/frame` with lossless peak envelopes.
2. **Multi-Channel Correlation & Measurement Cursors:** Engineers comparing coupled telemetry (e.g., Chamber Temperature °C vs. Log10 Chamber Pressure Torr, or stacked synchronized strip charts) need a right-hand **Dual Y-Axis (`y2`)**, **linked X-zoom/pan/hover crosshairs (`PlotLinkGroup`)**, and draggable **`C1`/`C2` measurement cursors** displaying `Δx`, `Δy`, and `1/Δx` (Hz).
3. **Workstation Chrome & Persistent Settings:** Desktop engineering tools require a **Menu Bar**, **Status Bar**, **Collapsible Accordion Sections**, auto-expiring **Toast Notifications**, a **Keyboard Shortcut helper**, and trim-safe **INI / Key-Value (`section.key = value`) settings persistence** that degrades cleanly to defaults on missing or corrupt files.
4. **Trim-Safe Live Hardware I/O:** Real instruments stream telemetry over **TCP, UDP, and Linux Serial (`/dev/ttyUSB*`, `/dev/ttyACM*`)**. Because `juliac --trim=safe` strips Julia `Task` dispatch and libuv timers starve inside SDL/GL loops, StaticGfx needs a **non-blocking POSIX `poll()` adapter (`src/io_poll.jl`)** driven synchronously inside `step_fn` at `0 B/frame` with zero spawned Julia `Task`s.

---

## 2. Domain Glossary (Ubiquitous Language)

| Term | Layer | Contract & Invariant |
| :--- | :--- | :--- |
| **`StripBuffer`** | Core (`src/ui_plots.jl`) | Pre-allocated circular/append `(xs::Vector{Float64}, ys::Vector{Float64})` strip-chart buffer (`capacity >= 8`) with `strip_push!`, `strip_clear!`, `strip_length`, `strip_view`, and `strip_copy_into!` for `SnapshotBridge` double/triple-buffering at `0 B/frame`. |
| **`MinMaxDecimator`** | Core (`src/ui_plots.jl`) | Streaming pixel-bucket decimation inside `_emit_plot_line!` when `cfg.decimate == true` and monotonic X-span exceeds `2 * ceil(pr.w)` samples: collapses each horizontal pixel column to `(entry, min, max, exit)` segments (`<= 2 * ceil(pr.w)` line commands for 100k+ points, exact peak/trough preservation, `0 B` heap alloc). |
| **`PlotLinkGroup`** | Core (`src/ui_plots.jl`) | Caller-owned concrete struct synchronizing `x_min`/`x_max` zoom/pan, hover `hover_x`, and `C1`/`C2` measurement cursors across stacked `ui_plot!` widgets at `0 B/frame`. |
| **`MeasurementCursor` (`C1`/`C2`)** | Core (`src/ui_plots.jl`) | Two draggable vertical X-cursors stored in `PlotLinkGroup` (`c1_x`, `c2_x`, `cursors_enabled`) rendering vertical dashed/solid markers plus a compact `C1 | C2 | Δx | Δy | 1/Δx` Hz HUD. |
| **`WorkstationChrome`** | Core (`src/ui_chrome.jl`, `src/ui_overlays.jl`, `src/types.jl`) | Pure-Core `begin_menu_bar!`/`begin_menu!`/`ui_menu_item!`/`end_menu!`/`end_menu_bar!`, `begin_status_bar!`/`ui_status_item!`/`end_status_bar!`, `begin_section!`/`end_section!`, `ToastQueue`/`ui_toasts!` (`Z_POPUP` via `OVERLAY_TOAST`), and `shortcut_pressed`. |
| **`SettingsStore`** | Platform Shell (`src/settings.jl`) | Trim-safe zero-dep INI/KV (`section.key = value`) store backed by libc `fopen`/`fread`/`fwrite`/`fclose`; typed `settings_get_*` / `settings_set!` overloads (`String`, `Float64`, `Int64`, `Bool`), returning defaults on missing or malformed lines. |
| **`IOPollEndpoint`** | Platform Shell (`src/io_poll.jl`) | Non-blocking POSIX `poll()` + libc `socket`/`bind`/`connect`/`listen`/`accept`/`termios` endpoint for `IO_UDP`, `IO_TCP`, and `IO_SERIAL`; `io_poll_read!` runs synchronously in `step_fn` with `0 B` steady-state allocations and zero spawned Julia `Task`s. |

---

## 3. Public Seams & Contracts

1. **Plot v3 Core (`src/ui_plots.jl`):**
   - `StripBuffer(capacity::Int = 8192)`
   - `strip_push!(sb::StripBuffer, x::Float64, y::Float64)::Nothing`
   - `strip_clear!(sb::StripBuffer)::Nothing`
   - `strip_length(sb::StripBuffer)::Int`
   - `strip_view(sb::StripBuffer, color::ColorRGBA; y_axis::UInt8 = 0x00, stroke_w::Float32 = 2.0f0, label::String = "")::PlotSeriesView`
   - `strip_copy_into!(dst::StripBuffer, src::StripBuffer)::Nothing`
   - `PlotSeriesView` preserves all existing fields/constructors and adds `y_axis::UInt8 = 0x00` (`0x00` = left Y1, `0x01` = right Y2), `start_idx::Int32 = Int32(1)`, and `point_count::Int32 = Int32(-1)` (`< 0` means full `min(length(xs), length(ys))`).
   - `PlotMarker` supports `axis == 0x00` (X vertical), `0x01` (Y1 horizontal), and `0x02` (Y2 horizontal).
   - `PlotConfig` preserves all existing keywords and adds `y2_label::String = ""`, `log_y2::Bool = false`, `auto_bounds_y2::Bool = true`, `default_y2_min::Float64 = 0.0`, `default_y2_max::Float64 = 1.0`, `decimate::Bool = true`.

2. **Plot v3 Linking & Cursors (`src/ui_plots.jl`, `src/ui_widgets.jl`):**
   - `PlotLinkGroup(; cursors_enabled::Bool = false, c1_x::Float64 = 0.0, c2_x::Float64 = 1.0)`
   - `reset_plot_link!(lg::PlotLinkGroup)::Nothing`
   - `plot_link_set_cursors!(lg::PlotLinkGroup, c1_x::Float64, c2_x::Float64; enabled::Bool = true)::Nothing`
   - `plot_cursor_delta(lg::PlotLinkGroup)::Tuple{Float64, Float64}` returning `(Δx, inv_Δx_hz)`.
   - `ui_plot!(ui::UIContext, id::WidgetID, ps::PlotState, series::Vector{PlotSeriesView}, cfg::PlotConfig; width::Float32 = 0.0f0, height::Float32 = 240.0f0, weight::Float32 = 0.0f0, link::Union{Nothing, PlotLinkGroup} = nothing)::Nothing` (concrete `PlotRenderReq` via sentinel/flag — zero abstract fields, zero dynamic dispatch).

3. **Workstation Chrome (`src/ui_chrome.jl`, `src/ui_overlays.jl`, `src/types.jl`):**
   - Key constants in `src/types.jl`: `KEY_E`, `KEY_M`, `KEY_O`, `KEY_P`, `KEY_S`, `KEY_T` (alongside existing `KEY_*` and `MOD_*`).
   - `shortcut_pressed(ui::UIContext, key::Int32, mods::UInt16 = MOD_NONE)::Bool` (respects `_keys_allowed(ui)` and avoids firing while a `TextBuffer` input/spinbox is actively editing).
   - Menu Bar: `begin_menu_bar!(ui::UIContext; height::Float32 = 28.0f0)::Nothing`, `begin_menu!(ui::UIContext, id::WidgetID, label::String; width::Float32 = 190.0f0)::Bool`, `ui_menu_item!(ui::UIContext, id::WidgetID, label::String; shortcut::String = "")::Bool`, `end_menu!(ui::UIContext)::Nothing`, `end_menu_bar!(ui::UIContext)::Nothing`.
   - Status Bar: `begin_status_bar!(ui::UIContext; height::Float32 = 24.0f0)::Nothing`, `ui_status_item!(ui::UIContext, text::String; color::ColorRGBA = ui.theme.text_muted, mono::Bool = false, weight::Float32 = 0.0f0)::Nothing`, `end_status_bar!(ui::UIContext)::Nothing`.
   - Collapsible Accordion: `begin_section!(ui::UIContext, id::WidgetID, title::String; default_open::Bool = true, gap::Float32 = 6.0f0, padding::Edges = Edges(8.0f0))::Bool`, `end_section!(ui::UIContext)::Nothing`.
   - Toasts: `ToastSeverity` (`TOAST_INFO`, `TOAST_SUCCESS`, `TOAST_WARN`, `TOAST_ERROR`), `ToastQueue(cap::Int = 8)`, `push_toast!(q::ToastQueue, msg::String; severity::ToastSeverity = TOAST_INFO, duration_s::Float32 = 3.5f0)::Nothing`, `step_toasts!(q::ToastQueue, dt::Float32)::Nothing`, `ui_toasts!(ui::UIContext, q::ToastQueue)::Nothing`.

4. **Trim-Safe INI Persistence (`src/settings.jl`):**
   - `SettingsStore()`
   - `settings_load!(st::SettingsStore, path::String)::Bool`
   - `settings_save(st::SettingsStore, path::String)::Bool`
   - `settings_get_string(st::SettingsStore, section::String, key::String, default::String = "")::String`
   - `settings_get_float(st::SettingsStore, section::String, key::String, default::Float64 = 0.0)::Float64`
   - `settings_get_int(st::SettingsStore, section::String, key::String, default::Int64 = Int64(0))::Int64`
   - `settings_get_bool(st::SettingsStore, section::String, key::String, default::Bool = false)::Bool`
   - `settings_set!(st::SettingsStore, section::String, key::String, val::String)::Nothing` (plus concrete overloads for `Float64`, `Int64`, `Bool`).

5. **Trim-Safe POSIX `poll()` Hardware I/O (`src/io_poll.jl`):**
   - `IOTransportKind` (`IO_NONE = 0x00`, `IO_TCP = 0x01`, `IO_UDP = 0x02`, `IO_SERIAL = 0x03`)
   - `IOPollEndpoint(; rx_capacity::Int = 4096)`
   - `io_is_open(ep::IOPollEndpoint)::Bool`, `io_local_port(ep::IOPollEndpoint)::UInt16`
   - `io_open_udp!(ep::IOPollEndpoint; host::String = "0.0.0.0", port::UInt16 = UInt16(0))::Bool`
   - `io_open_tcp!(ep::IOPollEndpoint, host::String, port::UInt16; timeout_ms::Int32 = Int32(500))::Bool`
   - `io_listen_tcp!(ep::IOPollEndpoint; host::String = "127.0.0.1", port::UInt16 = UInt16(0), backlog::Int32 = Int32(4))::Bool`
   - `io_accept_tcp!(listener::IOPollEndpoint, client::IOPollEndpoint)::Bool`
   - `io_open_serial!(ep::IOPollEndpoint, dev_path::String; baud::Int32 = Int32(115200))::Bool`
   - `io_poll_read!(ep::IOPollEndpoint; timeout_ms::Int32 = Int32(0))::Int` (reads available bytes into pre-allocated `ep.rx_buf` without allocating)
   - `io_write(ep::IOPollEndpoint, data::Vector{UInt8}, len::Int = length(data))::Int` (plus `io_write(ep, s::String)` / UDP `io_send_udp`)
   - `io_close!(ep::IOPollEndpoint)::Nothing`

---

## 4. Quantitative Invariants

- **Zero external dependencies** in `Project.toml`.
- **`sizeof(DrawCommand) == 36` (`isbits`)** — no growth to `DrawCommand`.
- **`0 B/frame` steady-state allocations** (`@allocated == 0`, `max_frame_alloc_bytes=0`) across:
  - 100k-point decimated `ui_plot!` + `StripBuffer` + Dual-Y + `PlotLinkGroup` + `C1`/`C2` cursors
  - Menu Bar, Status Bar, Accordion Sections, Toasts, and `shortcut_pressed`
  - `io_poll_read!` polling inside `step_fn`
  - Upgraded `ProcessHMI` on CPU, Tiled CPU, OpenGL 3.3, and `juliac --trim=safe`
- **Zero dynamic dispatch** (`code_typed`) on Core hot paths.
- **Core `CRAP <= 30.0`** (`0` hotspots) and **Clean Architecture Dependency Rule** passing (`src/ui_chrome.jl` is pure Core with zero I/O or FFI; `src/settings.jl` and `src/io_poll.jl` live in Platform Shell).
- **Trim-safe concurrency:** Zero spawned Julia `Task`s in `juliac --trim=safe` `@main` entrypoints; all live I/O polling runs synchronously inside `run_app!(...; step_fn = ...)`.

---

## 5. Acceptance Criteria

- **AC-1 (Plot v3 Decimation, `StripBuffer` & Dual-Y):** A 100,000-sample `StripBuffer` renders via `ui_plot!` with min-max pixel-bucket decimation emitting `<= 2 * ceil(plot_w) + 64` line commands while preserving exact min/max peaks and rendering at `0 B/frame`; Dual-Y (`y_axis = 0x01`) draws an independent right-hand axis and ticks (linear or log10).
- **AC-2 (`PlotLinkGroup` & `C1`/`C2` Cursors):** Linked stacked plots synchronize X-zoom, X-pan, hover X-crosshair, and draggable `C1`/`C2` cursors with `Δx`, `Δy`, and `1/Δx` Hz readout at `0 B/frame`.
- **AC-3 (Workstation Chrome):** Menu Bar (`begin_menu_bar!`/`begin_menu!`/`ui_menu_item!`), Status Bar (`begin_status_bar!`), Collapsible Sections (`begin_section!`), Toasts (`ToastQueue`/`ui_toasts!` in `Z_POPUP`), and `shortcut_pressed` pass unit, Z-order/pointer-isolation, and `0 B/frame` tests.
- **AC-4 (`SettingsStore` INI Persistence):** `settings_load!` and `settings_save` round-trip `String`, `Float64`, `Int64`, and `Bool` values cleanly via libc stdio under `juliac --trim=safe`, and safely fall back to defaults on missing or corrupt files.
- **AC-5 (`io_poll.jl` Live Hardware I/O):** `IOPollEndpoint` passes loopback UDP, loopback TCP (`listen`/`accept`/`connect`), and Linux PTY serial (`posix_openpt`/`grantpt`/`unlockpt`/`ptsname` + `io_open_serial!`) round-trips with `0 B` steady-state `io_poll_read!` allocations and compiles cleanly under `--trim=safe`.
- **AC-6 (`ProcessHMI` Workstation Upgrade):** `./run.sh hmi` and `./run.sh hmi-trim` expose Menu Bar, Status Bar, Collapsible Sections, Toasts, Settings persistence, Dual-Y + Linked Stacked Strip Charts (`StripBuffer` full run history without clipping + `C1`/`C2` cursors), and optional `--udp-port=PORT` live `io_poll` telemetry ingestion at `0 B/frame` with `sim_steps_delta >= 20`.

---

## 6. Tracer-Bullet Vertical Slice Summary

| Slice | Vertical Goal | Pre-Agreed Public Seam | Depends On | File Ownership | Exact Verification Oracle |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **M6-S1** | **Plot v3 Core:** `StripBuffer`, 100k-pt Min-Max Decimation & Dual Y-Axis | `StripBuffer`, `strip_push!`, `strip_view`, `PlotSeriesView(..., y_axis)`, `PlotConfig(..., decimate, y2_label)` | — | `src/ui_plots.jl`, `src/StaticGfx.jl`, `test/test_plots_v3.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_plots_v3.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M6-S2** | **Plot v3 Linking & Cursors:** `PlotLinkGroup`, Synced X-Zoom/Pan/Hover & `C1`/`C2` | `PlotLinkGroup`, `reset_plot_link!`, `plot_link_set_cursors!`, `plot_cursor_delta`, `ui_plot!(...; link)` | `M6-S1` | `src/ui_plots.jl`, `src/ui_widgets.jl`, `src/StaticGfx.jl`, `test/test_plots_v3.jl` | `julia --startup-file=no --project=. test/test_plots_v3.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M6-S3** | **Workstation Chrome & INI `SettingsStore`:** Menu Bar, Status Bar, Accordion, Toasts, Shortcuts & Persistence | `shortcut_pressed`, `begin_menu_bar!`, `begin_menu!`, `begin_status_bar!`, `begin_section!`, `ToastQueue`, `SettingsStore` | — | `src/types.jl`, `src/ui_overlays.jl`, `src/layout_engine.jl`, `src/ui_chrome.jl`, `src/settings.jl`, `src/StaticGfx.jl`, `test/test_chrome_settings.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_chrome_settings.jl`, `./run.sh test`, `./run.sh app`, `./run.sh crap` (`exit 0`) |
| **M6-S4** | **Trim-Safe POSIX `poll()` Hardware I/O:** Non-blocking TCP, UDP & Linux Serial (`termios`) | `IOTransportKind`, `IOPollEndpoint`, `io_open_udp!`, `io_open_tcp!`, `io_listen_tcp!`, `io_accept_tcp!`, `io_open_serial!`, `io_poll_read!`, `io_write`, `io_close!` | — | `src/io_poll.jl`, `src/StaticGfx.jl`, `test/test_io_poll.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_io_poll.jl`, `./run.sh test`, `./run.sh trim` (`exit 0`) |
| **M6-S5** | **`ProcessHMI` Workstation Upgrade** (`StripBuffer` full history, Linked Dual-Y, Chrome, Settings, `--udp-port`) + `ADR-0007` + Docs/CI + Validator | `ProcessHMIAppState` (M6 chrome/settings/UDP), `./run.sh hmi`, `./run.sh hmi-trim`, `ADR-0007` | `M6-S1..S4` | `examples/process_hmi/hmi_app.jl`, `examples/process_hmi.jl`, `test/test_hmi_example.jl`, `docs/adr/0007-plots-v3-chrome-and-io-poll.md`, `docs/ONTOLOGY.md`, `README.md`, `AGENTS.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml` | `julia --startup-file=no --project=. test/test_hmi_example.jl`, `./run.sh hmi-trim`, `./run.sh test`, `./run.sh app`, `./run.sh trim`, `./run.sh crap`, independent `validator` `APPROVED` (`exit 0`) |

---

## 7. Explicit Non-Goals (Queued for Phase B: Milestones 7–8)

- **Milestone 7–8 (Generalized Desktop Qt Rival):**
  - `ui_tree!` (collapsible tree / property inspector), Grid & Form layouts, Scoped Styling (`push_style!`/`pop_style!`), Multi-line Text/Code Editor, Searchable ComboBox, Color Picker, Command Palette (`Ctrl+K`).
  - Dockable / Tear-off Panes, Multi-Window Support, and Cross-Platform Linux / Windows / macOS backend parity.
