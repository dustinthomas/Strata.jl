# ADR-0009: Binary Split-Tree Docking, OS Multi-Window Shell & Cross-Platform Parity

- **Status:** Accepted
- **Date:** 2026-11-24
- **Milestone:** 8 (`M8-S1`–`M8-S5`)

## Context

Milestones 1–7 established StaticGfx's Pure-Core immediate-mode layout engine, engineering plots, workstation chrome, and desktop widgets (`Grid`, `Form`, `StyleStack`, `Tree`, `ComboBox`, `ColorPicker`, `CommandPalette`, `CodeEditor`) at `0 B/frame` under `juliac --experimental --trim=safe`. Three architectural capabilities remained for full desktop IDE / workstation parity:

1. **Docking Workspaces:** Users need tear-off tabs, drag-to-dock drop compasses (`Left`/`Right`/`Top`/`Bottom`/`Center`), resizable split dividers, close/restore, and layout persistence.
2. **Multi-Window OS Shell:** Popped-out panes must spawn real secondary OS windows sharing the OpenGL 3.3 Core context and `SDFFontAtlas`, with per-window SDL2 event routing.
3. **Cross-Platform & File Dialog Parity:** Library names (`LIBSDL2`, `LIBFREETYPE`), system font paths, temp/cache directories, RSS sampling, and native open/save/folder dialogs must abstract Linux/Windows/macOS cleanly alongside a Pure-Core `ui_file_dialog!` fallback.

## Decision

1. **Flat-Pool Binary Split-Tree `DockSpace` (`src/ui_dock.jl`, `src/layout_engine.jl`):**
   - `DockSpace` stores pre-allocated `Vector{DockNode}` (split/leaf nodes) and `Vector{DockPane}` (pane metadata) with zero runtime heap allocations.
   - `NODE_DOCK_SPACE` and `NODE_DOCK_PANE` integrate directly into `LayoutBuffer` (`dock_spaces::Vector{DockSpace}`, concrete, zero `Any`) so any existing StaticGfx subtree (`Tree`, `CodeEditor`, `Form`, `Grid`, `Plot`) docks inside a scissor-clipped `NODE_DOCK_PANE` at `0 B/frame`.
   - `dock_serialize_layout` / `dock_deserialize_layout!` encode/validate the split tree in Pure Core and persist to INI via `save_dock_layout!` / `load_dock_layout!` (`src/settings.jl`).
2. **Multi-Window `WindowManager` (`src/multi_window.jl`, `src/sdl_events.jl`, `src/gl_backend.jl`):**
   - `sdl_event_window_id` routes SDL2 events strictly to the matching `ManagedWindow.input` (`close_requested`, `window_focused`, resize, keyboard, mouse).
   - In OpenGL 3.3 Core mode, secondary windows share the primary `GLBackend` context (`SDL_GL_MakeCurrent` + `glViewport` + `SDL_GL_SwapWindow`) and the single uploaded `SDFFontAtlas` texture.
   - `StaticGfx Studio` (`examples/studio_inspector.jl`) runs `WindowManager` interactively for live Pop-Out / Re-Dock windows while preserving `run_app!` for `--headless` zero-alloc AOT smoke tests.
3. **Cross-Platform Adapter & Pure-Core `ui_file_dialog!` (`src/platform.jl`, `src/ui_file_dialog.jl`):**
   - `src/platform.jl` selects `LIBSDL2`, `LIBFREETYPE`, temp/cache dir, font candidates, and native open/save/folder dialog commands for `:linux`, `:macos`, and `:windows`.
   - `ui_file_dialog!` provides a Pure-Core `0 B/frame` modal file/folder picker populated by `file_dialog_scan_dir!` (`src/sdl_events.jl`).

## Consequences

- **Positive:** Full desktop docking, multi-window pop-out/re-dock, and cross-platform file dialogs work at `0 B/frame` with zero external dependencies and full `juliac --trim=safe` compatibility.
- **Invariant:** `sizeof(DrawCommand) == 36`, `Core CRAP <= 30.0`, `0` dynamic dispatch (`code_typed`), and Clean Architecture inward-only boundaries remain intact.
