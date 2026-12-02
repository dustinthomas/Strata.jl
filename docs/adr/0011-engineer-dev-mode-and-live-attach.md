# ADR-0011: Engineer Dev Mode, Visual UI Builder & Native Real-Time Attach

- **Status:** Accepted
- **Date:** 2026-11-24
- **Milestone:** 10 (`M10-S0`–`M10-S7`)

## Context

`StaticGfx` compiles desktop and engineering GUIs into `~4 MiB` `juliac --experimental --trim=safe` executables running at `0 B/frame`. To accelerate UI engineering without sacrificing zero-dependency AOT compilation or `0 B/frame` steady-state rendering, engineers need:
1. Non-destructive in-app layout inspection, grid/rulers, box-model X-ray, live overrides, and `dev_knob!` tuning hooks.
2. A Pure-Core visual UI builder (`DesignScene`) supporting both structured flow and freeform snap-grid placement (`NODE_FREE_CANVAS`/`NODE_FREE_ITEM`), `.sgui` (`SGUI1`) persistence, live Julia codegen, and hybrid `dev_slot!` injection.
3. A zero-dependency, loopback-authenticated TCP control plane (`DevServer`/`DevClient`) so `StaticGfx Studio` or a Julia REPL can attach to live apps — including compiled `--trim=safe` binaries with no REPL.

## Decision

1. **Pure-Core `DevState`, Input Masking & Separate `dev_ui` (`src/dev_state.jl`, `src/ui_dev.jl`):**
   - `UIContext` embeds `dev::DevState` with lazy 0-length vectors when disabled (`0 B` overhead when Dev Mode is off).
   - `dev_intercept_input!` masks app clicks/keys during pick/drag so Dev Mode never mutates underlying app controls.
   - `DevOverrideTable` uses open addressing with Knuth backward-shift deletion (`0 B/frame`); `dev_knob!` returns concrete typed values (`Float32`, `Float64`, `Int32`, `Bool`) from `DevKnobTable` without closures or `Ref{T}`.
   - The in-app Dev HUD renders in an isolated `dev_ui::UIContext` so the HUD never inspects or mutates its own widget tree.
2. **Freeform Canvas, `DesignScene`, `SGUI1` & `dev_slot!` (`src/layout_engine.jl`, `src/ui_designer.jl`, `src/sgui_format.jl`, `src/sgui_codegen.jl`):**
   - Added `NODE_FREE_CANVAS` and `NODE_FREE_ITEM` (storing relative coordinates in `value`/`aux` while wrapping arbitrary child widgets cleanly).
   - `DesignScene` + pre-allocated `DesignRuntimePool` render both Edit and Play modes at `0 B/frame`, serialize atomically to `SGUI1` (escaping strings, O(N) parsing, cycle rejection), and generate `Meta.parse`-valid Julia code (`design_generate_julia!`).
   - `dev_slot!` emits `0` nodes and `0 B` when Dev Mode is off and empty, or injects scoped `DesignScene` fragments when active.
3. **Cross-Platform `io_poll` & Loopback-Authenticated `DevCodec`/`DevServer`/`DevClient` (`src/platform.jl`, `src/io_poll.jl`, `src/dev_protocol.jl`, `src/dev_bridge.jl`):**
   - Hardened `IOPollEndpoint` across Linux, macOS (`SO_NOSIGPIPE`, `sin_len == 16`), and Windows (minimal Winsock2 `ws2_32.dll`: `WSAStartup`, `ioctlsocket`, `WSAPoll`, `recv`, `send`, `closesocket`, `WSAGetLastError`), with non-blocking connect and `EINTR` handling.
   - Pure-Core 12-byte little-endian `DevCodec` frames `DEV_MSG_*` over 256 KiB RX/TX rings; `DevServer` binds strictly to `127.0.0.1` with 64-bit token auth (`--dev-port`, `--dev-no-auth`), `DEV_CAP_*` bitmask, and `0 B/frame` idle polling outside `@allocated`.
4. **`WindowManager`-Unified `run_app!` & Studio Designer/Attach (`src/app_shell.jl`, `examples/studio_inspector/`):**
   - Interactive `run_app!` runs through `WindowManager` (`Ctrl+Shift+D` Pop-Out OS Dev Inspector window) with `CAPTURE_PNG` executing outside `@allocated` after frame presentation.
   - `StaticGfx Studio` unifies `IDE`, `Designer` (palette + `ui_design_canvas!` + live `ui_code_editor!` codegen), and `Attach` (`DevClient` live tree & remote knobs) at `0 B/frame`.

## Consequences

- **Positive:** Engineers can inspect, tweak, visually design, and live-attach to both stock-Julia and `--trim=safe` native StaticGfx binaries with zero external dependencies.
- **Invariant:** `sizeof(DrawCommand) == 36`, `0 B/frame` steady-state allocations, zero dynamic dispatch (`code_typed`), Core `CRAP <= 30.0`, and Clean Architecture Dependency Rule remain strictly enforced.
