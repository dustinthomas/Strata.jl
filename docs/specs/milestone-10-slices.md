# Milestone 10 Vertical Slice Plan: Engineer Dev Mode, Visual UI Builder & Native Real-Time Attach

- **PRD:** [`docs/specs/milestone-10-engineer-dev-mode.md`](./milestone-10-engineer-dev-mode.md)

## Slice Dependency DAG

```mermaid
flowchart LR
    S1["M10-S1: Core Dev Overlay, Input Masking & Layout Overrides"] --> S3["M10-S3: Freeform Canvas & Visual Builder (Edit/Play + Undo)"]
    S1 --> S5["M10-S5: WindowManager-Unified run_app! & Pop-Out Inspector"]
    S2["M10-S2: Hardened io_poll, DevCodec & Authenticated TCP DevBridge"] --> S5
    S3 --> S4["M10-S4: SGUI1 Persistence, Live Julia Codegen & dev_slot!"]
    S2 --> S6["M10-S6: Native DevClient (Studio Live Attach + Julia REPL)"]
    S4 --> S7["M10-S7: Studio Designer + Live Attach, ADR-0011, Docs & Review"]
    S5 --> S7
    S6 --> S7
```

---

## Slice `M10-S1`: Core Dev Mode Overlay, Input Masking, Overrides & Immediate-Mode Dev Knobs

- **Vertical Goal:** Enable `F12` / `Ctrl+Shift+I` Engineer Dev Mode in any StaticGfx app with configurable snap grid, rulers, box-model highlights, clip-aware click picking, zero-alloc input masking (safe `Escape`, zero leaked widget clicks), separate `dev_ui` inspector HUD, two-pass `resolve_layout_dev!` (`dx/dy`, `fixed_w/h`, `padding`, `gap`, `align`, `weight`, `hidden` with descendant translation), and immediate-mode `dev_knob!` / `dev_command!` at `0 B/frame`.
- **Pre-Agreed Public Seam:** `KEY_F12`, `KEY_I`, `KEY_G`, `KEY_Z`, `KEY_Y`, `KEY_D`, `DevOverride`, `DevOverrideTable`, `KnobKind`, `DevKnobEntry`, `DevState`, `dev_enable!`, `dev_set_override!`, `dev_clear_override!`, `dev_knob!`, `dev_command!`, `dev_intercept_input!`, `dev_pick_node`, `resolve_layout_dev!`, `emit_dev_overlay!`, `draw_sdf_hex64!`.
- **Depends On:** None. *(Parallel Lane A)*
- **File Ownership:** `src/types.jl`, `src/font_atlas.jl`, `src/dev_state.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_controls.jl`, `src/ui_dev.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_dev_mode.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_dev_mode.jl && ./run.sh test && ./run.sh crap` (`exit 0`, `@allocated == 0`, `sizeof(DrawCommand) == 36`, Core `CRAP <= 30.0`, `0` hotspots).

---

## Slice `M10-S2`: Hardened Cross-Platform `io_poll`, Pure-Core `DevCodec` & Authenticated TCP `DevServer`

- **Vertical Goal:** Harden `io_poll.jl` (`MSG_NOSIGNAL`/`SO_NOSIGPIPE`, safe `accept()`, `EINTR`, OS socket ABI + macOS `sin_len` in `platform.jl`, non-blocking client connect), build Pure-Core 12-byte little-endian framed `DevCodec` (256 KiB RX/TX rings, `MAX_DEV_FRAME_BYTES = 262_144`, `ACK`/`ERR`, `PING`/`PONG`), and deliver loopback-only (`127.0.0.1`) token-authenticated `DevServer` polled outside `@allocated` with dynamic `--idle-wait` latency capping.
- **Pre-Agreed Public Seam:** `io_has_pending_accept`, `io_send_tcp`, `io_begin_connect_tcp!`, `io_poll_connect_tcp!`, `DevMsgType`, `DevCapFlags`, `DevCodec`, `dev_codec_feed!`, `dev_codec_next_frame!`, `dev_codec_queue_frame!`, `DevServer`, `dev_server_start!`, `dev_server_poll!`, `dev_server_post_frame!`, `dev_server_stop!`.
- **Depends On:** None. *(Parallel Lane B)*
- **File Ownership:** `src/platform.jl`, `src/io_poll.jl`, `src/dev_protocol.jl`, `src/dev_bridge.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_dev_protocol.jl`, `test/test_io_poll.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_io_poll.jl && julia --startup-file=no --project=. test/test_dev_protocol.jl && ./run.sh test && ./run.sh crap` (`exit 0`, covers partial TCP reads, coalesced frames, `SIGPIPE` disconnect survival, malformed-length rejection, token auth, and `0 B/frame`).

---

## Slice `M10-S3`: `NODE_FREE_CANVAS` / `NODE_FREE_ITEM` & Visual UI Builder (`DesignScene`, Edit/Play, Undo/Redo)

- **Vertical Goal:** Deliver Pure-Core `NODE_FREE_CANVAS` + `NODE_FREE_ITEM` relative-coordinate placement and the interactive `DesignScene` visual builder supporting both Structured Flow (`VStack`/`HStack`/`Grid`/`Panel`) and Freeform Snap-Grid Canvas placement, palette drag-and-drop, 8-point anchored resize handles, smart alignment guides, Edit ↔ Play Mode (`0 B/frame` via `DesignRuntimePool`), and Undo/Redo (plus `_scoped_id` fix on `ui_canvas!`/`begin_canvas!`).
- **Pre-Agreed Public Seam:** `NODE_FREE_CANVAS`, `NODE_FREE_ITEM`, `begin_free_canvas!`, `begin_free_item!`, `DesignWidgetKind`, `PlacementMode`, `DesignNode`, `DesignRuntimePool`, `DesignScene`, `design_add_node!`, `design_move_node!`, `design_reparent_node!`, `design_delete_node!`, `design_undo!`, `design_redo!`, `render_design_scene!`, `ui_design_canvas!`.
- **Depends On:** `M10-S1`.
- **File Ownership:** `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_widgets.jl`, `src/ui_designer.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_designer.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_designer.jl && ./run.sh test && ./run.sh crap` (`exit 0`, `@allocated == 0` in Play Mode, Core `CRAP <= 30.0`, all Core methods `CC <= 14`).

---

## Slice `M10-S4`: `SGUI1` Persistence, Non-Clobbering Live Julia Codegen & Hybrid `dev_slot!`

- **Vertical Goal:** Add O(N) Pure-Core `SGUI1` serialization/deserialization with atomic temp-file `rename()` saving in Shell, real-time `CodeBuffer` Julia code generation (emitting both `mutable struct <Name>State` and `build_<name>_frame!` with `read_only` + view-preserving `ui_code_editor!`), "Copy Diff / Patch" for inspected immediate-mode apps, and zero-overhead `dev_slot!` injection into live apps.
- **Pre-Agreed Public Seam:** `sgui_serialize`, `sgui_deserialize!`, `sgui_save_file`, `sgui_load_file!`, `design_generate_julia!`, `design_generate_julia`, `dev_export_override_patch!`, `code_buffer_replace_keep_view!`, `dev_slot!`.
- **Depends On:** `M10-S3`.
- **File Ownership:** `src/sgui_format.jl`, `src/sgui_codegen.jl`, `src/ui_code_editor.jl`, `src/dev_bridge.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_sgui_codegen.jl`, `test/test_code_editor.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_sgui_codegen.jl && julia --startup-file=no --project=. test/test_code_editor.jl && ./run.sh test && ./run.sh crap` (`exit 0`, including `Meta.parse` syntax-validity check on generated Julia code with escaped quotes/newlines/interpolation).

---

## Slice `M10-S5`: `WindowManager`-Unified `run_app!`, `--dev` / `--dev-port` CLI & Pop-Out OS Dev Inspector

- **Vertical Goal:** Unify interactive `run_app!` onto `WindowManager` (`0 B/frame`), wire `--dev`, `--dev-port=<port|auto>`, `--dev-token=<tok>`, and `--dev-no-auth` CLI flags into `AppConfig`, enable `F12` in-window Dev Drawer + secondary OS window Pop-Out/Re-Dock for every StaticGfx app, and add safe post-`execute!` / pre-`gl_present!` `CAPTURE_PNG`.
- **Pre-Agreed Public Seam:** `AppConfig` (`dev_enabled`, `dev_port`, `dev_token`, `dev_caps`), `run_app!`, `dev_render_inspector_window!`, `dev_capture_frame_png!`.
- **Depends On:** `M10-S1`, `M10-S2`.
- **File Ownership:** `src/app_shell.jl`, `src/multi_window.jl`, `src/dev_bridge.jl`, `test/test_app_shell.jl`, `test/test_multi_window.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_app_shell.jl && julia --startup-file=no --project=. test/test_multi_window.jl && ./run.sh app && ./run.sh trim && ./run.sh hmi-trim` (`exit 0`, `max_frame_alloc_bytes=0`, `code_typed` clean).

---

## Slice `M10-S6`: Zero-Dep Native `DevClient` (Remote Tree, Overrides, Knobs, Scene Push & REPL Helper)

- **Vertical Goal:** Build zero-dependency `DevClient` over `IOPollEndpoint` + `DevCodec` supporting non-blocking connect, `HELLO` auth, remote tree snapshot decoding, live remote overlay/grid toggle, remote override/knob tweaking, live `SYNC_SCENE` push into a running target (script or `--trim=safe` binary), and ergonomic Julia REPL helpers.
- **Pre-Agreed Public Seam:** `DevClient`, `dev_client_connect!`, `dev_client_poll!`, `dev_client_disconnect!`, `dev_client_req_tree!`, `dev_client_set_overlay!`, `dev_client_set_override!`, `dev_client_set_knob!`, `dev_client_sync_scene!`, `dev_client_req_capture!`.
- **Depends On:** `M10-S2`, `M10-S4`.
- **File Ownership:** `src/dev_protocol.jl`, `src/dev_bridge.jl`, `src/StaticGfx.jl`, `test/test_dev_live_e2e.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_dev_live_e2e.jl && ./run.sh test` (`exit 0`, end-to-end loopback test attaching `DevClient` to a live headless target, toggling grid, mutating a knob, pushing a `DesignScene`, and verifying `0 B/frame`).

---

## Slice `M10-S7`: Upgrade `StaticGfx Studio` (Visual Designer + Live Attach), `ADR-0011`, Docs/CI Sync & Review

- **Vertical Goal:** Upgrade `StaticGfx Studio` with docked **Visual Designer** (Palette + Snap Grid + Property Form + Live Julia Code Pane + Edit/Play toggle + `.sgui` Open/Save) and **Live Attach** (`host:port` + token connect to any running StaticGfx app, including compiled `hmi-trim`), author `ADR-0011`, sync `ONTOLOGY.md` / `AGENTS.md` / `README.md` / `docs/src/dev/invariants_and_testing.md` / CI, and pass independent review.
- **Pre-Agreed Public Seam:** Upgraded `StudioInspectorAppState` (`DESIGN` + `ATTACH` workspaces), `./run.sh studio`, `./run.sh studio-trim`, `docs/adr/0011-engineer-dev-mode-and-live-attach.md`.
- **Depends On:** `M10-S5`, `M10-S6`.
- **File Ownership:** `examples/studio_inspector.jl`, `examples/studio_inspector/studio_app.jl`, `examples/process_hmi/hmi_app.jl`, `test/test_studio_example.jl`, `docs/adr/0011-engineer-dev-mode-and-live-attach.md`, `docs/ONTOLOGY.md`, `AGENTS.md`, `README.md`, `docs/src/dev/invariants_and_testing.md`, `.github/workflows/ci.yml`.
- **Exact Verification Oracle:** `./run.sh test && julia --startup-file=no --project=. test/test_studio_example.jl && ./run.sh app && ./run.sh crap` + all 8 `*-trim` builds (`trim`, `rga-trim`, `vacuum-trim`, `vtools-trim`, `plife-trim`, `hmi-trim`, `studio-trim`, `shm-lab-trim`) + live `DevClient` attach smoke test against compiled `build/staticgfx_hmi --headless --dev-port=auto` + independent review approved.
