# Milestone 8 Vertical Slice Plan: Docking, Multi-Window & Cross-Platform Parity

- **PRD:** [`docs/specs/milestone-8-docking-multiwindow-crossplatform.md`](./milestone-8-docking-multiwindow-crossplatform.md)

## Slice Dependency DAG

```mermaid
flowchart LR
    S1["M8-S1: Cross-Platform Layer & File Dialogs"] --> S4["M8-S4: Multi-Window WindowManager (SDL2/GL + CPU)"]
    S2["M8-S2: Pure-Core Binary Split-Tree DockSpace"] --> S3["M8-S3: Dock Layout Persistence (Core + INI)"]
    S3 --> S5["M8-S5: Studio Docking + Pop-Out + ADR-0009 + CI/Docs"]
    S4 --> S5
```

---

## Slice `M8-S1`: Cross-Platform Layer & Pure-Core File Dialog

- **Vertical Goal:** Abstract OS-specific library names (`LIBSDL2`, `LIBFREETYPE`), font discovery, temp/cache paths, RSS sampling, and native open/save/folder command builders for Linux/Windows/macOS, paired with a Pure-Core `0 B/frame` modal `ui_file_dialog!` fallback and Shell `file_dialog_scan_dir!`.
- **Pre-Agreed Public Seam:** `platform_os_symbol`, `platform_temp_dir`, `platform_regular_font_paths`, `platform_mono_font_paths`, `platform_bold_font_paths`, `platform_build_file_dialog_cmd`, `native_save_file`, `FileDialogMode`, `FileEntry`, `FileDialogState`, `open_file_dialog!`, `close_file_dialog!`, `file_dialog_set_entries!`, `ui_file_dialog!`, `file_dialog_scan_dir!`.
- **Depends On:** None. (Parallel Lane A)
- **File Ownership:** `src/platform.jl`, `src/ui_file_dialog.jl`, `src/sdl.jl`, `src/ttf_atlas.jl`, `src/sdl_events.jl`, `src/app_shell.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_platform_dialogs.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_platform_dialogs.jl` and `./run.sh test && ./run.sh crap` (`exit 0`, Core `CRAP <= 30.0`, `0` hotspots).

---

## Slice `M8-S2`: Pure-Core Binary Split-Tree `DockSpace`

- **Vertical Goal:** Deliver a `0 B/frame`, statically-dispatched binary split-tree `DockSpace` supporting tabbed leaf panes, draggable split dividers, tab switching, close + auto-collapse + reopen, pop-out requests (`↗`), 5-zone drag-to-dock drop compass (`CENTER/LEFT/RIGHT/TOP/BOTTOM`), and `begin_dock_space!` / `begin_dock_pane!` / `end_dock_pane!` / `end_dock_space!`.
- **Pre-Agreed Public Seam:** `DockZone`, `DockNodeKind`, `DockNode`, `DockPane`, `DockSpace`, `dock_find_pane`, `dock_add_pane!`, `dock_split_node!`, `dock_move_pane!`, `dock_close_pane!`, `dock_reopen_pane!`, `dock_set_floating!`, `dock_pane_visible`, `dock_pane_rect`, `dock_popout_requested!`, `dock_layout!`, `dock_collapse_empty!`, `begin_dock_space!`, `begin_dock_pane!`, `end_dock_pane!`, `end_dock_space!`.
- **Depends On:** None. (Parallel Lane B)
- **File Ownership:** `src/ui_dock.jl`, `src/layout_engine.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_docking.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_docking.jl` and `./run.sh test && ./run.sh crap` (`exit 0`, Core `CRAP <= 30.0`, `0` hotspots).

---

## Slice `M8-S3`: Dock Layout Persistence (Core Serialization + INI Bridge)

- **Vertical Goal:** Serialize and deserialize `DockSpace` split trees and pane assignments deterministically in Pure Core (rejecting malformed inputs safely) and persist/restore them through `SettingsStore` INI files.
- **Pre-Agreed Public Seam:** `dock_serialize_layout`, `dock_deserialize_layout!`, `save_dock_layout!`, `load_dock_layout!`.
- **Depends On:** `M8-S2`.
- **File Ownership:** `src/ui_dock.jl`, `src/settings.jl`, `src/StaticGfx.jl`, `test/test_docking.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_docking.jl` and `./run.sh test && ./run.sh crap` (`exit 0`).

---

## Slice `M8-S4`: OS Multi-Window `WindowManager` (`windowID` Routing + Shared GL)

- **Vertical Goal:** Support a primary OS window plus `N` secondary OS windows in `WindowManager` with strict `windowID` SDL2 event routing, per-window close/resize/focus handling, shared OpenGL 3.3 Core context switching (`SDL_GL_MakeCurrent`), and CPU/headless parity at `0 B/frame`.
- **Pre-Agreed Public Seam:** `sdl_event_window_id`, `gl_make_current!`, `gl_swap_window!`, `ManagedWindow`, `WindowManager`, `wm_open_window!`, `wm_close_window!`, `wm_find_by_win_id`, `wm_find_by_tag`, `wm_open_count`, `wm_begin_frame_inputs!`, `wm_route_event!`, `wm_poll_events!`, `wm_present_window!`, `wm_destroy!`.
- **Depends On:** `M8-S1`.
- **File Ownership:** `src/types.jl`, `src/sdl_events.jl`, `src/gl_backend.jl`, `src/multi_window.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_multi_window.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_multi_window.jl`, `./run.sh test`, and `./run.sh trim` (`exit 0`, `max_frame_alloc_bytes=0`).

---

## Slice `M8-S5`: Upgrade `StaticGfx Studio` + `ADR-0009` + Docs/CI Sync + Validator

- **Vertical Goal:** Upgrade `StaticGfx Studio / Inspector` with full `DockSpace` (4 dockable/tabbed/splittable panes), secondary OS window Pop-Out & Re-Dock, `ui_file_dialog!` file loading, and INI layout save/load, plus `ADR-0009`, ontology/docs/CI sync, and independent `validator` approval.
- **Pre-Agreed Public Seam:** Upgraded `StudioInspectorAppState`, `build_studio_frame!`, `build_studio_detached_pane_frame!`, `./run.sh studio`, `./run.sh studio-trim`, `docs/adr/0009-docking-multiwindow-crossplatform.md`.
- **Depends On:** `M8-S3`, `M8-S4`.
- **File Ownership:** `examples/studio_inspector.jl`, `examples/studio_inspector/studio_app.jl`, `test/test_studio_example.jl`, `docs/adr/0009-docking-multiwindow-crossplatform.md`, `docs/ONTOLOGY.md`, `AGENTS.md`, `README.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml`.
- **Exact Verification Oracle:** `./run.sh test && julia --startup-file=no --project=. test/test_studio_example.jl && ./run.sh app && ./run.sh crap` and all 7 `*-trim` builds (`studio-trim`, `trim`, `rga-trim`, `vacuum-trim`, `vtools-trim`, `plife-trim`, `hmi-trim`), plus independent `validator` `APPROVED` (`exit 0`).
