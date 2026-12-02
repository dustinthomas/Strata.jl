# Milestone 10 Behavioral PRD: Engineer Dev Mode, Visual UI Builder & Native Real-Time Attach

- **Status:** Implemented (`feat/m10-engineer-dev-mode`)
- **Slice Plan:** [`docs/specs/milestone-10-slices.md`](./milestone-10-slices.md)
- **Scope:** Core (`src/dev_state.jl`, `src/ui_dev.jl`, `src/ui_designer.jl`, `src/sgui_format.jl`, `src/sgui_codegen.jl`, `src/dev_protocol.jl`, plus extensions to `src/types.jl`, `src/font_atlas.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_controls.jl`, `src/ui_widgets.jl`, `src/ui_code_editor.jl`), Adapters (`src/platform.jl` OS socket/errno ABI & `sockaddr_in`), Platform Shell (`src/io_poll.jl` hardened, `src/dev_bridge.jl` `DevServer`/`DevClient`, `src/app_shell.jl` `WindowManager`-unified `run_app!`, `src/multi_window.jl`), and Flagship App (`StaticGfx Studio` Visual Designer + Live Attach, `ADR-0011`)
- **Foundation ADRs:** [`ADR-0001`](../adr/0001-static-dispatch-drawlist-aot.md) – [`ADR-0010`](../adr/0010-shared-memory-worker-bridge.md), plus planned `ADR-0011`

---

## 1. Problem Statement

`StaticGfx` delivers immediate-mode UIs, docking workspaces, multi-window OS shells, and `~4 MiB` `--trim=safe` native binaries (`ShmWorkbench`, `ProcessHMI`, `StaticGfx Studio`, etc.) at `0 B/frame`. However, three high-leverage engineering workflows are still missing:

1. **In-App Engineer Dev Mode & Live Tweaking:** Engineers cannot toggle a grid, pixel rulers, or box-model X-ray overlay on a running app, pick/nudge/resize widgets non-destructively, or expose live runtime tuning knobs (`dev_knob!`) without recompiling or breaking `0 B/frame` and `--trim=safe`.
2. **Visual UI Builder (`DesignScene`):** StaticGfx's immediate-mode Julia `if`/`for` loops cannot accept runtime widget insertions directly. A Pure-Core flat retained `DesignScene` supporting both **Structured Flow** (`VStack`/`HStack`/`Grid`/`Panel`) and **Freeform Snap-Grid Canvas** (`NODE_FREE_CANVAS`/`NODE_FREE_ITEM`), with instant **Edit ↔ Play** switching, `.sgui` (`SGUI1`) persistence, real-time Julia codegen, and hybrid `dev_slot!` injection, bridges visual layout design with zero-alloc AOT code.
3. **Native Real-Time Attach (`DevServer` / `DevClient`):** Running apps — including compiled `--trim=safe` native binaries like `ProcessHMI` or `ShmWorkbench` with no Julia REPL — need a zero-dependency, loopback-authenticated TCP control plane built over hardened `IOPollEndpoint` so `StaticGfx Studio` or a Julia REPL can inspect the live tree, toggle overlays, tweak overrides/knobs, push `DesignScene` updates, and capture PNGs in real time.

---

## 2. Domain Glossary (Ubiquitous Language)

| Term | Layer | Contract & Invariant |
| :--- | :--- | :--- |
| **`DevState`** | Core (`src/dev_state.jl`) | Concrete struct embedded in `UIContext` with lazy 0-length initialization when disabled (`0 B` overhead when off); owns `DevOverrideTable`, `DevKnobTable`, `node_keys`, and `masked_input`. |
| **`DevOverride` / `DevOverrideTable`** | Core (`src/dev_state.jl`, `src/ui_dev.jl`) | `isbits` per-node override (`dx`, `dy`, `fixed_w`, `fixed_h`, `padding`, `gap`, `weight`, `align`, `color_bg`, `hidden`) in an open-addressed table with Knuth backward-shift deletion (`0 B/frame`). |
| **`DevKnobEntry` / `dev_knob!` / `dev_command!`** | Core (`src/dev_state.jl`, `src/ui_dev.jl`) | Immediate-mode value-return tuning hooks (`Float32`, `Float64`, `Int32`, `Bool`, one-shot command) backed by concrete `isbits` `DevKnobEntry` slots — zero closures, zero `Ref{T}`, `--trim=safe`. |
| **`NODE_FREE_CANVAS` / `NODE_FREE_ITEM`** | Core (`src/layout_engine.jl`, `src/ui_containers.jl`) | Clipping freeform canvas and relative-coordinate `(rel_x, rel_y, w, h)` item wrapper that hosts any `StaticGfx` widget without colliding with `value`/`aux`. |
| **`DesignScene` / `DesignNode` / `DesignRuntimePool`** | Core (`src/ui_designer.jl`) | Flat `isbits` retained UI builder tree (`PLACE_FLOW` / `PLACE_FREE`), pre-allocated Play Mode state pools (`0 B/frame`), Undo/Redo ring, and widget-family decomposed emitters (`CC <= 14`). |
| **`SGUI1`** | Core (`src/sgui_format.jl`) + Shell (`src/dev_bridge.jl`) | Dedicated O(N) versioned line-oriented `.sgui` record format with escaped strings and atomic temp-file `rename()` save. |
| **`dev_slot!`** | Core (`src/ui_designer.jl`) | Hybrid injection slot (`0` nodes, `0` gap, `0 B` when Dev Mode is off and empty; `push_id!`/`pop_id!`-scoped fragment injection when active). |
| **`DevCodec` / `DevMsgType` / `DevCapFlags`** | Core (`src/dev_protocol.jl`) | 12-byte little-endian framed binary protocol with 256 KiB RX accumulator + 256 KiB TX ring, `MAX_DEV_FRAME_BYTES = 262_144`, `ACK`/`ERR`, `PING`/`PONG`, and capability bitmask. |
| **`DevServer` / `DevClient`** | Shell (`src/dev_bridge.jl`) | Loopback-only (`127.0.0.1`), token-authenticated TCP bridge over hardened `IOPollEndpoint` (`run_app!` + `WindowManager` + Julia REPL), polled outside `@allocated`. |

---

## 3. Adversarial Review Ledger & Hardened Design Decisions

Every design decision below resolves a verified red-team finding from the 3-lens adversarial review (`Systems & Invariants`, `UI Engine & Semantics`, `Protocol, Networking & Security`):

| ID | Adversarial Finding | Hardened Milestone 10 Design Decision |
| :--- | :--- | :--- |
| **A1** | Closures / `Ref{T}` in `DevKnobRegistry` fail `juliac --trim=safe` (`jl_apply_generic`) and `code_typed` static dispatch. | Immediate-mode value-return `val = dev_knob!(ui, name, val; min_v, max_v)` and `dev_command!(ui, name)` backed by concrete `isbits` `DevKnobEntry` slots (`0 B/frame`, zero closures, zero `Ref`). |
| **A2** | `io_accept_tcp!` closes active client before `accept()`; `io_write` lacks `MSG_NOSIGNAL` (`SIGPIPE` crash) and drops partial writes; `io_poll_read!` has a stateless 4 KB buffer and treats `EINTR` as disconnect. | Poll `_POLLIN` on listener (`io_has_pending_accept`); `accept()` into local `cfd` before touching active `client`; add `io_send_tcp` (`MSG_NOSIGNAL` / `SO_NOSIGPIPE`); treat `EINTR`/`EWOULDBLOCK` as `0`; add Pure-Core `DevCodec` with persistent 256 KiB RX accumulator + bounded 256 KiB TX ring drained on `_POLLOUT`. |
| **A3** | `src/io_poll.jl` hardcodes Linux x86_64 socket/`fcntl`/`errno` constants and `sockaddr_in` layout (broken on macOS `sin_len` and dead on Windows). | Move OS socket/errno ABI constants and `sockaddr_in` packing to `src/platform.jl` (`:linux`, `:macos` `sin_len`). **Open Windows choice:** default compile-safe POSIX gate (Dev Bridge cleanly disabled on Windows) vs minimal Winsock2 (`ws2_32.dll`) adapter in `M10-S2`. |
| **A4** | `KEY_ESCAPE` unconditionally sets `input.quit = true` (`src/sdl_events.jl:26-29`); `KEY_F12`/`I`/`G`/`Z`/`Y`/`D` are missing from `src/types.jl`; `ui_spinbox!` (`src/ui_controls.jl:241-244`) forgets to clear `input.quit`. | Add `KEY_F12`, `KEY_I`, `KEY_G`, `KEY_Z`, `KEY_Y`, `KEY_D` to `src/types.jl`; run pre-frame `dev_intercept_input!` *before* `step_fn`/`render_fn` clearing `input.quit = false` on `Escape`; fix `ui_spinbox!` `Escape` handling. |
| **A5** | `OverlayQueue` click capture is bypassed by `begin_menu!`, `begin_context_menu!`, `_dock_update_interaction!`, `ui_combobox!`, `ui_heatmap!`, focused keys, and `step_fn` — clicking a button to inspect it triggers it. | **Zero-Alloc Input Masking**: pass a pre-allocated `masked_input::InputState` (pointer at `(-1e6, -1e6)`, clicks/keys/wheel zeroed; resize/dpi/focus preserved) to `step_fn` and app `ui.input` during Pick/Edit Mode, feeding real `InputState` to `dev_ui`. Flush `focus`/`active_id` on entry; gate canvas shortcuts on `dev_ui.focus.focused_id == WIDGET_ID_NONE`. |
| **A6** | Rendering an in-app Dev HUD on the app's `UIContext` calls `reset_layout_buffer!` (wiping the inspected tree) and double-increments `ui.frame_index` (breaking `WidgetStateStore` eviction). | Render in-app Dev HUD / Inspector through a **separate `dev_ui::UIContext`** sharing `SDFFontAtlas` and real `InputState`, emitted after `reset_clip!(list)`. |
| **A7** | `push_node!`/`resolve_layout!` take `LayoutBuffer` (not `UIContext`), and `UIContext` in `src/layout_engine.jl` creates an include cycle if `DevState` depends on `LayoutNode`. | Split `src/dev_state.jl` (included *before* `layout_engine.jl`, lazy 0-length vectors for `0` extra RSS when off) from `src/ui_dev.jl` (included *after* `ui_containers.jl`). Hook `end_base!` → dedicated `resolve_layout_dev!`. |
| **A8** | Resize handles fail on `weight > 0` and default `ALIGN_STRETCH` nodes; shifting `(dx, dy)` or hiding nodes orphans descendants and leaves ghost clicks in `ui.store`. | Two-pass `resolve_layout_dev!`: pre-measure applies overrides, clears `weight` on main-axis resize, honors `LayoutNode._pad` `HIDDEN`/`EXPLICIT_W`/`EXPLICIT_H` bits; post-place recursively translates descendants (including `NODE_DOCK_PANE`) by `(dx, dy)` before `emit_layout!`, and writes zero-rect with refreshed `last_seen_frame` for hidden subtrees. Lock parent-constrained handles (`Split`/`Grid`/`DockPane`). |
| **A9** | `FREEFORM` placement cannot reuse existing widget `value`/`aux` fields without colliding with `Slider`/`Split`/`Scroll`/`Grid`. | Add `NODE_FREE_CANVAS` + `NODE_FREE_ITEM` relative-coordinate wrapper (`begin_free_canvas!` / `begin_free_item!(ui, rel_x, rel_y, w, h)` / `end_container!`). |
| **A10** | `run_app!` uses single-window SDL/GL without `windowID` routing or `gl_make_current!`, whereas Studio uses `WindowManager`. | Unify interactive `run_app!` onto `WindowManager` (1 primary `ManagedWindow` default, `0 B/frame`) so any app can pop out/re-dock an OS Dev Inspector window; run `DevBridge` ticks outside `@allocated`. |
| **A11** | Monolithic `render_design_scene!` / `design_generate_julia!` / `sgui_deserialize!` over 15+ widgets will exceed `CC > 30`, failing `./run.sh crap --strict-core`. | Decompose every dispatch by widget family (`containers`, `basic`, `controls`, `instruments`), capping all Core methods at `CC <= 14`. |
| **A12** | Unauthenticated TCP port `9229` (collides with Node.js) with unbounded `len::UInt32` risks OOM DoS and unauthorized mutation of HMI apps. | Loopback `127.0.0.1` only; default port `9449` + `--dev-port=auto`; `MAX_DEV_FRAME_BYTES = 262_144`; per-session random 64-bit token verified in `HELLO` (`--dev-token=...`, opt-in `--dev-no-auth`); capability bitmask (`CAP_INSPECT`, `CAP_OVERRIDE`, `CAP_KNOBS`, `CAP_SCENE`, `CAP_CAPTURE`). |
| **A13** | `SettingsStore` INI (`src/settings.jl`) is flat, O(N²), strips whitespace, unescaped, and non-atomic — unsuitable for `.sgui` widget trees. | Dedicated `SGUI1` versioned line-oriented Pure-Core format (`src/sgui_format.jl`, O(N), `\"`/`\\`/`\n` escaping, cycle/dangling-parent rejection) + atomic temp-file `rename()` save in Shell. |
| **A14** | `WidgetID` is one-way FNV-1a and containers use `WIDGET_ID_NONE`; raw `child_index` hashes break on virtualized spacers; HUD string interpolation breaks `0 B/frame` & `--trim=safe`. | Structural fallback key `(parent_key, kind, text_hash, same_kind_ordinal)` + optional `id::WidgetID` kwargs on containers + dev-only debug label table + zero-alloc HUD (`NTuple` kind names, `draw_sdf_hex64!`, `draw_sdf_int!`). |
| **A15** | `--idle-wait` (`100 ms`) stalls live attach at 10 Hz; `io_open_tcp!` blocks 500 ms; live codegen into `ui_code_editor!` wipes user edits/scroll; `CAPTURE_PNG` stalls 4–19 MB & risks GL backbuffer race. | Dynamic `wait_ms` cap (`<= 8 ms` connected, `<= 16 ms` listening); non-blocking TCP connect state machine; `ui_code_editor!(...; read_only=true)` + `code_buffer_replace_keep_view!` + revision-debounced `design_generate_julia!(cb, scene)`; post-`execute!`/pre-`gl_present!` safe `CAPTURE_PNG` to user-private dir. |

### Exact `src/StaticGfx.jl` Include Order
1. **Core:** `...`, `ui_dock.jl`, **`dev_state.jl`**, `layout_engine.jl`, `ui_containers.jl`, `...`, `ui_file_dialog.jl`, **`ui_dev.jl`**, **`ui_designer.jl`**, **`sgui_format.jl`**, **`sgui_codegen.jl`**, **`dev_protocol.jl`**
2. **Adapters:** `platform.jl`, `ttf_atlas.jl`, `rasterizer.jl`, `tiled_rasterizer.jl`, `gl_backend.jl`, `png_export.jl`
3. **Platform Shell:** `sdl_events.jl`, `sdl.jl`, `settings.jl`, `io_poll.jl`, `multi_window.jl`, **`dev_bridge.jl`**, `app_shell.jl`, `shm_bridge.jl`, `demo_scenes.jl`

### Concrete `isbits` Records & Wire Framing

```julia
struct DevOverride
    key::UInt64          # WidgetID.raw or structural fallback hash (0 = empty)
    mask::UInt16
    flags::UInt8         # bit 0: hidden, bit 1: structural_fallback
    align::Align
    dx::Float32
    dy::Float32
    fixed_w::Float32
    fixed_h::Float32
    padding::Edges
    gap::Float32
    weight::Float32
    color_bg::ColorRGBA
end

struct DevKnobEntry
    hash::UInt64
    kind::KnobKind       # KNOB_F32, KNOB_F64, KNOB_I32, KNOB_BOOL, KNOB_CMD
    dirty_from_dev::Bool
    triggered::Bool
    _pad::UInt8
    name_idx::Int32
    last_seen_frame::UInt32
    val_f64::Float64
    min_f64::Float64
    max_f64::Float64
    val_i32::Int32
    min_i32::Int32
    max_i32::Int32
    val_bool::Bool
    _pad2::UInt8
    _pad3::UInt16
end
```

- **12-byte Little-Endian `DevCodec` Header:**
  `[magic::UInt16 (0x5347)][ver::UInt8 (0x01)][msg_type::UInt8][flags::UInt16][req_id::UInt16][len::UInt32]` (`len <= MAX_DEV_FRAME_BYTES = 262_144`).
- **`SGUI1` Record Example:**
  ```text
  SGUI1
  scene name="reactor_panel" theme="dark" grid=16
  node id=1 parent=0 order=1 kind=VSTACK name="root" pad=12,12,12,12 gap=8 align=STRETCH
  node id=2 parent=1 order=1 kind=FREE_CANVAS name="pid_canvas" weight=1.0
  node id=3 parent=2 order=1 kind=GAUGE name="pressure_gauge" place=FREE x=32 y=48 w=180 h=150 label="Pressure (Torr)"
  ```

---

## 4. Public Seams & Contracts

1. **Core Dev Mode & Knobs (`src/types.jl`, `src/font_atlas.jl`, `src/dev_state.jl`, `src/ui_dev.jl`, `src/layout_engine.jl`):**
   - `KEY_F12`, `KEY_I`, `KEY_G`, `KEY_Z`, `KEY_Y`, `KEY_D`, `draw_sdf_hex64!`
   - `DevOverride`, `DevOverrideTable`, `KnobKind`, `DevKnobEntry`, `DevState`
   - `dev_enable!`, `dev_set_override!`, `dev_clear_override!`, `dev_knob!`, `dev_command!`, `dev_intercept_input!`, `dev_pick_node`, `resolve_layout_dev!`, `emit_dev_overlay!`
2. **Visual UI Builder, `SGUI1` & Codegen (`src/ui_designer.jl`, `src/sgui_format.jl`, `src/sgui_codegen.jl`, `src/ui_code_editor.jl`):**
   - `NODE_FREE_CANVAS`, `NODE_FREE_ITEM`, `begin_free_canvas!`, `begin_free_item!`
   - `DesignWidgetKind`, `PlacementMode`, `DesignNode`, `DesignRuntimePool`, `DesignScene`
   - `design_add_node!`, `design_move_node!`, `design_reparent_node!`, `design_delete_node!`, `design_undo!`, `design_redo!`, `render_design_scene!`, `ui_design_canvas!`, `dev_slot!`
   - `sgui_serialize`, `sgui_deserialize!`, `sgui_save_file`, `sgui_load_file!`, `design_generate_julia!`, `design_generate_julia`, `dev_export_override_patch!`, `code_buffer_replace_keep_view!`
3. **Hardened Transport, `DevCodec` & Native Attach (`src/platform.jl`, `src/io_poll.jl`, `src/dev_protocol.jl`, `src/dev_bridge.jl`, `src/app_shell.jl`):**
   - `io_has_pending_accept`, `io_send_tcp`, `io_begin_connect_tcp!`, `io_poll_connect_tcp!`
   - `DevMsgType`, `DevCapFlags`, `DevCodec`, `dev_codec_feed!`, `dev_codec_next_frame!`, `dev_codec_queue_frame!`
   - `DevServer`, `dev_server_start!`, `dev_server_poll!`, `dev_server_post_frame!`, `dev_server_stop!`
   - `DevClient`, `dev_client_connect!`, `dev_client_poll!`, `dev_client_disconnect!`, `dev_client_req_tree!`, `dev_client_set_overlay!`, `dev_client_set_override!`, `dev_client_set_knob!`, `dev_client_sync_scene!`, `dev_client_req_capture!`
   - `AppConfig` (`dev_enabled`, `dev_port`, `dev_token`, `dev_caps`), `dev_render_inspector_window!`, `dev_capture_frame_png!`

---

## 5. Quantitative Invariants

- **Zero external dependencies** in `Project.toml`.
- **`sizeof(DrawCommand) == 36` (`isbits`)** and `isbitstype` for `DevOverride`, `DevKnobEntry`, and `DesignNode`.
- **`0 B/frame` steady-state allocations** (`@allocated == 0`, `max_frame_alloc_bytes=0`) with Dev Mode OFF (zero regression across all 8 trimmed apps) **and** with Dev Overlay / Designer Play Mode / idle `DevBridge` polling ON.
- **Zero dynamic dispatch** (`code_typed`) on `resolve_layout_dev!`, `dev_knob!`, `render_design_scene!`, `DevCodec`, and `dev_server_poll!`.
- **Core `CRAP <= 30.0`** (`0` hotspots, every new Core method `CC <= 14`) and **Clean Architecture Dependency Rule** passing (all new Core files registered in `test/runtests.jl` `core_files` and `scripts/crap_score.jl` `CORE_FILES`; `dev_bridge.jl` in `SHELL_FILES`).
- **`juliac --experimental --trim=safe`:** All 8 `*-trim` builds pass, plus live `DevClient` attach smoke test against compiled `build/staticgfx_hmi --headless --dev-port=auto`.

---

## 6. Acceptance Criteria

- **AC-1 (`M10-S1`):** `F12` / `Ctrl+Shift+I` toggles Dev Overlay (grid, rulers, box-model, 8-point handles) using a separate `dev_ui` and zero-alloc `masked_input` (never leaking clicks or quitting on `Esc`); `resolve_layout_dev!` applies overrides and descendant `(dx, dy)` shifts at `0 B/frame`; `dev_knob!` / `dev_command!` run with zero closures/refs.
- **AC-2 (`M10-S2`):** `io_poll.jl` survives client disconnect without `SIGPIPE`, handles partial/coalesced TCP frames in `DevCodec`, rejects oversized/bad-magic headers, enforces loopback + session token auth + `DevCapFlags`, and polls at `0 B/frame`.
- **AC-3 (`M10-S3`):** `DesignScene` supports Flow + Freeform (`NODE_FREE_CANVAS`/`NODE_FREE_ITEM`) drag-and-drop, 8-point anchored resize, smart alignment guides, Edit ↔ Play (`0 B/frame` via `DesignRuntimePool`), and Undo/Redo.
- **AC-4 (`M10-S4`):** `SGUI1` round-trips cleanly with atomic file saves; `design_generate_julia!` emits syntactically valid `mutable struct <Name>State` + `build_<name>_frame!` into `read_only` view-preserving `ui_code_editor!`; `dev_slot!` injects zero overhead when empty/off.
- **AC-5 (`M10-S5`):** Interactive `run_app!` runs cleanly over `WindowManager` (`0 B/frame`), supports `--dev` / `--dev-port` / `--dev-token` / `--dev-no-auth`, pops out a secondary OS Dev Inspector window, and captures PNGs safely post-`execute!`/pre-`gl_present!`.
- **AC-6 (`M10-S6`):** Zero-dep `DevClient` attaches to live headless/interactive targets (both JIT and `--trim=safe`), inspects trees, toggles grid, tweaks overrides/knobs, and pushes `DesignScene` updates at `0 B/frame`.
- **AC-7 (`M10-S7`):** `StaticGfx Studio` ships docked **Visual Designer** + **Live Attach** workspaces, `ADR-0011` + docs/CI sync land, all 8 `*-trim` builds + live attach smoke test on `hmi-trim` pass, and independent `validator` returns `APPROVED`.

---

## 7. Tracer-Bullet Vertical Slice Summary

| Slice | Vertical Goal | Pre-Agreed Public Seam | Depends On | File Ownership | Exact Verification Oracle |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **M10-S1** | Core Dev Overlay, Input Masking, Overrides & `dev_knob!` | `KEY_F12`, `DevState`, `DevOverrideTable`, `dev_knob!`, `dev_intercept_input!`, `resolve_layout_dev!`, `emit_dev_overlay!`, `draw_sdf_hex64!` | — | `src/types.jl`, `src/font_atlas.jl`, `src/dev_state.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_controls.jl`, `src/ui_dev.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_dev_mode.jl`, `test/runtests.jl` | `test/test_dev_mode.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M10-S2** | Hardened `io_poll`, `DevCodec` & Authenticated TCP `DevServer` | `io_has_pending_accept`, `io_send_tcp`, `DevCodec`, `DevServer`, `dev_server_start!`, `dev_server_poll!`, `dev_server_post_frame!` | — | `src/platform.jl`, `src/io_poll.jl`, `src/dev_protocol.jl`, `src/dev_bridge.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_dev_protocol.jl`, `test/test_io_poll.jl`, `test/runtests.jl` | `test/test_io_poll.jl`, `test/test_dev_protocol.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M10-S3** | `NODE_FREE_CANVAS`/`ITEM` & Visual Builder (`DesignScene`, Edit/Play, Undo) | `begin_free_canvas!`, `begin_free_item!`, `DesignScene`, `DesignRuntimePool`, `render_design_scene!`, `ui_design_canvas!` | `M10-S1` | `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_widgets.jl`, `src/ui_designer.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_designer.jl`, `test/runtests.jl` | `test/test_designer.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M10-S4** | `SGUI1` Persistence, Live Julia Codegen & `dev_slot!` | `sgui_serialize`, `sgui_deserialize!`, `sgui_save_file`, `design_generate_julia!`, `dev_export_override_patch!`, `code_buffer_replace_keep_view!`, `dev_slot!` | `M10-S3` | `src/sgui_format.jl`, `src/sgui_codegen.jl`, `src/ui_code_editor.jl`, `src/dev_bridge.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_sgui_codegen.jl`, `test/test_code_editor.jl`, `test/runtests.jl` | `test/test_sgui_codegen.jl`, `test/test_code_editor.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M10-S5** | `WindowManager`-Unified `run_app!`, `--dev-port` CLI & Pop-Out Inspector | `AppConfig` (`dev_*`), `run_app!`, `dev_render_inspector_window!`, `dev_capture_frame_png!` | `M10-S1`, `M10-S2` | `src/app_shell.jl`, `src/multi_window.jl`, `src/dev_bridge.jl`, `test/test_app_shell.jl`, `test/test_multi_window.jl` | `test/test_app_shell.jl`, `test/test_multi_window.jl`, `./run.sh app`, `./run.sh trim`, `./run.sh hmi-trim` (`exit 0`) |
| **M10-S6** | Zero-Dep Native `DevClient` (Remote Tree, Overrides, Knobs, Scene Push & REPL) | `DevClient`, `dev_client_connect!`, `dev_client_poll!`, `dev_client_set_knob!`, `dev_client_sync_scene!`, `dev_client_req_capture!` | `M10-S2`, `M10-S4` | `src/dev_protocol.jl`, `src/dev_bridge.jl`, `src/StaticGfx.jl`, `test/test_dev_live_e2e.jl` | `test/test_dev_live_e2e.jl`, `./run.sh test` (`exit 0`) |
| **M10-S7** | Studio Designer + Live Attach, `ADR-0011`, Docs/CI Sync & Validator | Upgraded `StudioInspectorAppState`, `./run.sh studio`, `./run.sh studio-trim`, `ADR-0011` | `M10-S5`, `M10-S6` | `examples/studio_inspector.jl`, `examples/studio_inspector/studio_app.jl`, `examples/process_hmi/hmi_app.jl`, `test/test_studio_example.jl`, `docs/adr/0011-engineer-dev-mode-and-live-attach.md`, `docs/ONTOLOGY.md`, `AGENTS.md`, `README.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml` | `./run.sh test`, `test/test_studio_example.jl`, `./run.sh app`, `./run.sh crap`, all 8 `*-trim` builds + live attach on `hmi-trim`, `validator` `APPROVED` (`exit 0`) |

---

## 8. Explicit Non-Goals & Open Coordination Items

- **Explicit Non-Goals:**
  - Unauthenticated non-loopback / remote internet attach (without TLS).
  - Runtime `eval` or `Revise.jl` hot-code loading inside `juliac --trim=safe` binaries.
- **Open Coordination Decisions (Before `M10-S2` / Kickoff):**
  1. **Windows `M10-S2` Scope:** Confirm whether `src/io_poll.jl` on Windows uses a compile-safe POSIX gate (Dev Bridge disabled on Windows, full Linux/macOS support) or a minimal Winsock2 (`ws2_32.dll`) backend.
  2. **Milestone Sequencing:** Sequence Engineer Dev Mode, Visual UI Builder & Native Attach as **Milestone 10**, bumping Production Polish & v1.0 Packaging to **Milestone 11**.
