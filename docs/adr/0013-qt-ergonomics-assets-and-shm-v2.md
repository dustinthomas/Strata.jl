# ADR-0013: Qt-Grade Desktop Ergonomics, Visual Assets, Table v2 & ShmBridge v2

- **Status:** Accepted
- **Date:** 2026-11-26
- **Deciders:** StaticGfx maintainers
- **Scope:** Core (`ui_state.jl`, `layout_engine.jl`, `ui_containers.jl`, `ui_widgets.jl`, `ui_controls.jl`, `ui_icons.jl`, `ui_table.jl`, `ui_code_editor.jl`, `shm_protocol.jl`), Adapters (`png_decode.jl`, `platform.jl`), Platform Shell (`sdl.jl`, `sdl_events.jl`, `multi_window.jl`, `settings.jl`, `shm_bridge.jl`)

## Context

Milestone 11 brought OS cursors, disabled scopes, micro-animations, drop shadows, themes, desktop widgets, Plot v4, and zero-alloc `EditHistory`. Five gaps remained between StaticGfx and everyday Qt Widgets / Qt Creator ergonomics:
1. Pro-grade mouse/word text editing and in-editor `Ctrl+F`/`Ctrl+H` Find & Replace.
2. Smooth inertial wheel scrolling, zero-alloc internal widget drag-and-drop, and OS window ergonomics (size limits, geometry INI persistence, window icon, OS dark-mode probe, native alert box).
3. A pure-Julia zero-dep `--trim=safe` PNG decoder (`load_png`), expanded vector icon library (64 icons), and zero-alloc `ui_markdown!`.
4. Everyday desktop widgets (`begin_wrap!`, closable/reorderable tabs, `ui_spinner!`, `ui_breadcrumbs!`, `SplitPane` double-click reset, `ui_confirm_dialog!`, `ui_input_dialog!`, `ui_date_picker!`) and Qt-grade `begin_table! / table_row! / end_table!` v2 (multi-select, `…` ellipsis + tooltip, column show/hide menu, inline cell edit).
5. `ShmBridge v2` structured table channels, typed async RPC with progress/cancel, worker crash auto-restart + log capture, and `./run.sh shm-sysimage`.

## Decision

1. **Pure-Julia RFC 1951 PNG Decoder (`src/png_decode.jl`):** Implemented stored/fixed/dynamic Huffman inflate + PNG scanline unfiltering (`None`, `Sub`, `Up`, `Average`, `Paeth`) in the Adapter layer without `libz` or external dependencies (`Project.toml` remains 0 deps, `--trim=safe`).
2. **Zero-Alloc Byte-Range Scanning:** Word boundaries, `ui_markdown!`, and `Ctrl+F`/`Ctrl+H` operate over UTF-8 byte offsets in preallocated `TextBuffer` / `CodeBuffer` fields (`0 B/frame` steady state).
3. **Additive `ShmBridge v2` Layout:** Extended `ShmSpec` and `ShmLayout` with optional `table_rows`, `table_cols`, `table_cell_bytes`, and `rpc_slots` defaulting to `0`, keeping all Milestone 9 layouts and binaries 100% backward-compatible.
4. **CRAP <= 30.0 Discipline:** Decomposed icon categories, table cell editing, and modal/tab hit-testing into small single-purpose helpers (`CC <= 12`).

## Consequences

- **Positive:** StaticGfx achieves everyday Qt desktop ergonomics while preserving `0` dependencies, `sizeof(DrawCommand) == 36`, `0 B/frame` steady-state allocations, `0` Core CRAP hotspots, and `--trim=safe` compilation across all 9 binaries.
- **Negative / Trade-offs:** Interlaced Adam7 PNGs and 1/2/4-bit packed PNGs are rejected explicitly; dynamic UTF-8 glyph paging and multi-monitor HiDPI live scaling remain scoped to Milestone 13 (`ADR-0014`).
