# Milestone 8 Behavioral PRD: Docking Workspaces, Multi-Window OS Shell & Cross-Platform Parity

- **Status:** Implemented
- **Slice Plan:** [`docs/specs/milestone-8-slices.md`](./milestone-8-slices.md)
- **Scope:** Core (`DockSpace` binary split-tree + drag-to-dock compass + layout serialization in `src/ui_dock.jl`, `NODE_DOCK_SPACE`/`NODE_DOCK_PANE` in `src/layout_engine.jl`, Pure-Core modal `ui_file_dialog!` in `src/ui_file_dialog.jl`), Adapters (`src/platform.jl` OS library/font/temp/dialog command builders), Platform Shell (`WindowManager` / `ManagedWindow` in `src/multi_window.jl`, `windowID` routing in `src/sdl_events.jl`, shared-GL context switching in `src/gl_backend.jl`, INI dock layout persistence in `src/settings.jl`), and Flagship App (`StaticGfx Studio / Inspector` upgraded with full docking, pop-out OS windows, and file dialog)
- **Foundation ADRs:** [`ADR-0001`](../adr/0001-static-dispatch-drawlist-aot.md) – [`ADR-0008`](../adr/0008-desktop-layouts-tree-and-editor.md), plus planned `ADR-0009`

---

## 1. Problem Statement

Milestone 7 delivered general-purpose desktop widgets (`Grid`, `Form`, `Tree`, `ComboBox`, `ColorPicker`, `CommandPalette`, `CodeEditor`) and `StaticGfx Studio`. To reach full desktop IDE / workstation parity (**Phase B, Part 2**), three architectural gaps remain:

1. **Docking Workspaces (`DockSpace`):** Fixed `begin_split!` trees cannot tear off tabs, re-dock panes onto any edge/center via a drop compass, close & restore panes, or persist workspace layouts to INI.
2. **Multi-Window OS Shell (`WindowManager`):** `StaticGfx` currently binds one `SDLWindow`/`GLBackend` to one `InputState`. Popping out a docked pane or inspector into a real secondary OS window requires routing SDL2 events by `windowID`, switching a shared OpenGL 3.3 Core context via `SDL_GL_MakeCurrent`, and managing independent per-window `UIContext`/`DrawList`/`Framebuffer` lifecycles at `0 B/frame`.
3. **Cross-Platform & File Dialog Parity:** Library names (`LIBSDL2`, `LIBFREETYPE`), system font discovery, temp/cache directories, RSS sampling, and native open/save/folder dialogs need clean Linux/Windows/macOS abstraction plus a Pure-Core `ui_file_dialog!` fallback that works identically on all platforms at `0 B/frame`.

---

## 2. Domain Glossary (Ubiquitous Language)

| Term | Layer | Contract & Invariant |
| :--- | :--- | :--- |
| **`DockSpace`** | Core (`src/ui_dock.jl`) | Flat-pool binary split-tree (`Vector{DockNode}`, `Vector{DockPane}`) with tabbed leaf nodes, divider resize, close/pop-out, and `Z_POPUP` drag-to-dock compass (`0 B/frame`). |
| **`DockZone`** | Core (`src/ui_dock.jl`) | `@enum DockZone::UInt8` (`DOCK_NONE`, `DOCK_CENTER`, `DOCK_LEFT`, `DOCK_RIGHT`, `DOCK_TOP`, `DOCK_BOTTOM`) targeting a leaf node during add/move/drop. |
| **`DockPane`** | Core (`src/ui_dock.jl`) | Registered pane metadata (`id::WidgetID`, `node_idx`, `order`, `open`, `floating`, `closeable`, `popout_enabled`) paired with `begin_dock_pane!` / `end_dock_pane!`. |
| **`FileDialogState`** | Core (`src/ui_file_dialog.jl`) | Pure-Core modal file/folder picker (`FileDialogMode`: `FILE_DIALOG_OPEN`, `FILE_DIALOG_SAVE`, `FILE_DIALOG_FOLDER`) populated via `file_dialog_set_entries!` / `file_dialog_scan_dir!` (`0 B/frame`). |
| **`WindowManager`** | Shell (`src/multi_window.jl`) | Multi-window coordinator owning primary + secondary `ManagedWindow`s, routing SDL2 events by `windowID`, and sharing one `SDFFontAtlas` + `GLBackend` context (`0 B/frame`). |
| **`Platform`** | Adapter (`src/platform.jl`) | OS-selected `LIBSDL2`, `LIBFREETYPE`, `platform_temp_dir`, font candidate tuples, and `platform_build_file_dialog_cmd` (`:linux`, `:macos`, `:windows`). |

---

## 3. Public Seams & Contracts

1. **Cross-Platform & File Dialogs (`src/platform.jl`, `src/ui_file_dialog.jl`, `src/sdl_events.jl`):**
   - `platform_os_symbol()::Symbol`, `platform_temp_dir()::String`, `platform_regular_font_paths()`, `platform_mono_font_paths()`, `platform_bold_font_paths()`, `platform_build_file_dialog_cmd(os::Symbol, title::String, start_dir::String, filter_ext::String, mode::UInt8)::String`
   - `native_save_file(; title::String = "Save File", start_dir::String = "", filter_ext::String = "", default_name::String = "")::String`
   - `FileDialogMode`, `FileEntry`, `FileDialogState`, `open_file_dialog!`, `close_file_dialog!`, `file_dialog_set_entries!`, `ui_file_dialog!`, `file_dialog_scan_dir!`
2. **Binary Split-Tree `DockSpace` & Persistence (`src/ui_dock.jl`, `src/layout_engine.jl`, `src/settings.jl`):**
   - `DockZone`, `DockNodeKind`, `DockNode`, `DockPane`, `DockSpace`
   - `dock_find_pane`, `dock_add_pane!`, `dock_split_node!`, `dock_move_pane!`, `dock_close_pane!`, `dock_reopen_pane!`, `dock_set_floating!`, `dock_pane_visible`, `dock_pane_rect`, `dock_popout_requested!`, `dock_layout!`, `dock_collapse_empty!`
   - `begin_dock_space!`, `begin_dock_pane!`, `end_dock_pane!`, `end_dock_space!`
   - `dock_serialize_layout`, `dock_deserialize_layout!`, `save_dock_layout!`, `load_dock_layout!`
3. **OS Multi-Window Shell (`src/multi_window.jl`, `src/sdl_events.jl`, `src/gl_backend.jl`, `src/types.jl`):**
   - `sdl_event_window_id(event_buf::Vector{UInt8})::UInt32`
   - `gl_make_current!`, `gl_swap_window!`
   - `ManagedWindow`, `WindowManager`, `wm_open_window!`, `wm_close_window!`, `wm_find_by_win_id`, `wm_find_by_tag`, `wm_open_count`, `wm_begin_frame_inputs!`, `wm_route_event!`, `wm_poll_events!`, `wm_present_window!`, `wm_destroy!`

---

## 4. Quantitative Invariants

- **Zero external dependencies** in `Project.toml`.
- **`sizeof(DrawCommand) == 36` (`isbits`)**.
- **`0 B/frame` steady-state allocations** (`@allocated == 0`, `max_frame_alloc_bytes=0`) across `DockSpace`, `ui_file_dialog!`, `WindowManager`, and `StaticGfx Studio` (CPU, Tiled CPU, OpenGL 3.3, and `juliac --trim=safe`).
- **Zero dynamic dispatch** (`code_typed`) on Core hot paths.
- **Core `CRAP <= 30.0`** (`0` hotspots) and **Clean Architecture Dependency Rule** passing.

---

## 5. Acceptance Criteria

- **AC-1 (`M8-S1`):** `platform.jl` resolves OS-specific libraries, font candidates, temp dirs, and native open/save/folder command builders for `:linux`, `:macos`, and `:windows`; `ui_file_dialog!` navigates directories, filters/selects files, and operates at `0 B/frame` with zero dynamic dispatch.
- **AC-2 (`M8-S2`):** `DockSpace` partitions bounds via binary split nodes, renders tabbed leaf headers, supports divider drag resize, tab switch, close + auto-collapse + reopen, pop-out `↗`, and 5-zone drag-to-dock compass (`CENTER/LEFT/RIGHT/TOP/BOTTOM`) at `0 B/frame`.
- **AC-3 (`M8-S3`):** `dock_serialize_layout` / `dock_deserialize_layout!` round-trip cleanly (rejecting malformed layouts without mutating `DockSpace`) and persist through `SettingsStore` (`save_dock_layout!` / `load_dock_layout!`).
- **AC-4 (`M8-S4`):** `WindowManager` routes SDL2 events strictly by `windowID`, handles per-window close/resize and shared OpenGL 3.3 context switching, and runs multi-window frame loops at `0 B/frame`.
- **AC-5 (`M8-S5`):** `StaticGfx Studio` integrates `DockSpace`, pop-out secondary OS windows with Re-Dock, `ui_file_dialog!`, and INI layout persistence, passing `./run.sh test`, `test/test_studio_example.jl`, `./run.sh app`, `./run.sh crap`, all 7 `*-trim` binaries, and independent `validator` `APPROVED`.

---

## 6. Tracer-Bullet Vertical Slice Summary

| Slice | Vertical Goal | Pre-Agreed Public Seam | Depends On | File Ownership | Exact Verification Oracle |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **M8-S1** | Cross-platform abstraction & Pure-Core `ui_file_dialog!` | `platform_temp_dir`, `platform_build_file_dialog_cmd`, `native_save_file`, `FileDialogState`, `ui_file_dialog!`, `file_dialog_scan_dir!` | — | `src/platform.jl`, `src/ui_file_dialog.jl`, `src/sdl.jl`, `src/ttf_atlas.jl`, `src/sdl_events.jl`, `src/app_shell.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_platform_dialogs.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_platform_dialogs.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M8-S2** | Pure-Core binary split-tree `DockSpace` | `DockSpace`, `DockZone`, `dock_add_pane!`, `dock_split_node!`, `dock_move_pane!`, `dock_close_pane!`, `dock_reopen_pane!`, `dock_set_floating!`, `dock_layout!`, `begin_dock_space!`, `begin_dock_pane!`, `end_dock_pane!`, `end_dock_space!` | — | `src/ui_dock.jl`, `src/layout_engine.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_docking.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_docking.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M8-S3** | Dock layout serialization (Core) & INI persistence (Shell) | `dock_serialize_layout`, `dock_deserialize_layout!`, `save_dock_layout!`, `load_dock_layout!` | `M8-S2` | `src/ui_dock.jl`, `src/settings.jl`, `src/StaticGfx.jl`, `test/test_docking.jl` | `julia --startup-file=no --project=. test/test_docking.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M8-S4** | OS Multi-Window `WindowManager` (`windowID` routing + shared GL) | `WindowManager`, `ManagedWindow`, `wm_open_window!`, `wm_close_window!`, `wm_route_event!`, `wm_poll_events!`, `wm_present_window!`, `wm_destroy!`, `sdl_event_window_id` | `M8-S1` | `src/types.jl`, `src/sdl_events.jl`, `src/gl_backend.jl`, `src/multi_window.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/test_multi_window.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_multi_window.jl`, `./run.sh test`, `./run.sh trim` (`exit 0`) |
| **M8-S5** | Studio Docking + Pop-Out OS Windows + File Dialog + `ADR-0009` + Docs/CI + Validator | `StudioInspectorAppState`, `build_studio_frame!`, `build_studio_detached_pane_frame!`, `./run.sh studio`, `./run.sh studio-trim`, `ADR-0009` | `M8-S3`, `M8-S4` | `examples/studio_inspector.jl`, `examples/studio_inspector/studio_app.jl`, `test/test_studio_example.jl`, `docs/adr/0009-docking-multiwindow-crossplatform.md`, `docs/ONTOLOGY.md`, `AGENTS.md`, `README.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml` | `./run.sh test`, `test/test_studio_example.jl`, `./run.sh app`, `./run.sh crap`, all 7 `*-trim` binaries, independent `validator` `APPROVED` (`exit 0`) |

---

## 7. Explicit Non-Goals

- OS-level cross-monitor DPI drag-and-drop between separate processes.
- Native Win32/Cocoa menu bar integration outside SDL2 windows.
