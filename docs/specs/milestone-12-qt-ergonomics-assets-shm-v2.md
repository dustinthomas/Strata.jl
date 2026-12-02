# Milestone 12 Behavioral PRD: Qt-Grade Desktop Ergonomics, Visual Assets, Table v2 & `ShmBridge v2`

- **Status:** Approved Spec — Ready for Execution
- **Roadmap:** [`docs/ROADMAP.md`](../ROADMAP.md)
- **Slice Plan:** [`docs/specs/milestone-12-slices.md`](./milestone-12-slices.md)
- **Scope:** Core (`src/types.jl`, `src/ui_state.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_widgets.jl`, `src/ui_controls.jl`, `src/ui_icons.jl`, `src/ui_table.jl`, `src/ui_code_editor.jl`, `src/shm_protocol.jl`), Adapters (`src/png_decode.jl`, `src/ttf_atlas.jl`), Platform Shell (`src/sdl.jl`, `src/sdl_events.jl`, `src/settings.jl`, `src/app_shell.jl`, `src/shm_bridge.jl`), Examples (`examples/gallery/`, `examples/shm_workbench/`), CI & Docs (`ADR-0013`).
- **Foundation ADRs:** [`ADR-0001`](../adr/0001-static-dispatch-drawlist-aot.md) – [`ADR-0012`](../adr/0012-desktop-polish-widgets-and-ergonomics.md), plus planned `ADR-0013`.

---

## 1. Problem Statement

Milestone 11 delivered OS cursors, disabled scopes, micro-animations, drop shadows, themes, desktop widgets, Plot v4, and zero-alloc `EditHistory` Undo/Redo. Five high-impact gaps still separate StaticGfx from everyday **Qt Widgets / Qt Creator** parity:

1. **Text & Mouse Interaction Depth:** `TextBuffer` and `CodeBuffer` lack mouse click-to-cursor placement, drag selection, double-click word / triple-click line selection, `Ctrl+Arrow`/`Ctrl+Backspace`/`Ctrl+Delete` word navigation, input context menus (`Cut`/`Copy`/`Paste`/`Select All`), and an in-editor `Ctrl+F`/`Ctrl+H` Find & Replace bar.
2. **Scroll, Drag-and-Drop & Window Ergonomics:** Scrolling steps discretely without smooth wheel inertia; widgets lack internal drag-and-drop (`begin_drag_source!` / `begin_drop_target!`) for reordering or moving data; and `WindowManager` / `AppConfig` lack min/max size constraints, persisted window geometry, window icons, OS dark-mode detection, and native alert dialogs.
3. **Asset Pipeline & Rich Content:** StaticGfx has trim-safe PNG *export* (`png_export.jl`) but no zero-dep PNG *decoder* (`load_png` → `Texture2D`), only 22 vector icons (`ui_icons.jl`), and no lightweight rich-text/Markdown viewer (`ui_markdown!`).
4. **Everyday Qt Widgets & `begin_table! / table_row! / end_table!` v2:** Missing `begin_wrap!` (`FlowLayout`), closable/reorderable tabs, `ui_spinner!`, `ui_breadcrumbs!`, `ui_confirm_dialog!` / `ui_input_dialog!`, `ui_date_picker!`, and Qt-grade table features (multi-row `Shift+Click` / `Ctrl+Click` selection, cell `…` ellipsis + hover tooltip, column hide/show, inline cell editing).
5. **`ShmBridge v2` Dual-Process Ergonomics:** `ShmBridge` streams scalars, plots, and 1 texture, but lacks structured table/property channels, typed async RPC with progress & cancellation, worker crash auto-restart with `stdout`/`stderr` capture into `LogRing`, and automated `./run.sh shm-sysimage` Model 2 worker building.

---

## 2. Domain Glossary (Ubiquitous Language)

| Term | Layer | Contract & Invariant |
| :--- | :--- | :--- |
| **`DragPayload`** | Core (`src/ui_state.jl`, `src/ui_containers.jl`) | Fixed-size `isbits` active drag tag/index/kind (`begin_drag_source!` / `begin_drop_target!`) enabling `0 B/frame` widget-to-widget drag-and-drop. |
| **`load_png`** | Adapter (`src/png_decode.jl`) | Pure-Julia, zero-dependency, `--trim=safe` RFC 1951 inflate + PNG chunk/filter decoder returning a `Texture2D`. |
| **`ui_markdown!`** | Core (`src/ui_widgets.jl`, `src/layout_engine.jl`) | Zero-alloc byte-range rich text renderer supporting `#` headings, `**bold**`, `` `code` ``, `-` bullets, and clickable `[label](url)` spans. |
| **`begin_wrap!`** | Core (`src/layout_engine.jl`, `src/ui_containers.jl`) | `NODE_WRAP` flow-wrapping container that wraps children onto new rows when horizontal width is exceeded (`0 B/frame`). |
| **`TableSelection` / Inline Edit** | Core (`src/ui_table.jl`) | Multi-row selection (`BitVector`/fixed `UInt64` bitmask or range), cell `…` truncation with hover tooltip, column visibility mask, and double-click cell editing. |
| **`ShmTableChannel` & `ShmRpcState`** | Core (`src/shm_protocol.jl`) + Shell (`src/shm_bridge.jl`) | Additive SHM v2 slots for streaming string-table cells/properties, async command progress/cancel, crash auto-restart, and Model 2 sysimage workers. |

---

## 3. Hardened Design Decisions

1. **Pure-Julia RFC 1951 PNG Decoder:** Implement `load_png` in `src/png_decode.jl` with pure-Julia stored/fixed/dynamic Huffman deflate decompression and PNG filter reconstruction (`None`, `Sub`, `Up`, `Average`, `Paeth`). Preserves `Project.toml` zero-dependency and `--trim=safe`.
2. **Additive Backward-Compatible `ShmBridge v2`:** Extend `ShmSpec` / `ShmLayout` with optional `table_rows`, `table_cols`, and `rpc_slots` fields defaulting to `0`, keeping all Milestone 9 `ShmWorkbench` tests and binaries 100% backward-compatible.
3. **Zero-Alloc Text & Rich Text Scanning:** Click-to-cursor, word boundaries, `ui_markdown!`, and `Ctrl+F`/`Ctrl+H` operate strictly on UTF-8 byte offsets in preallocated buffers (`0 B` during typing/selection/rendering).
4. **Core `CRAP <= 30.0` Discipline:** Decompose PNG Huffman decoding, Table v2 cell editing/selection, and `ShmBridge v2` framing into small helpers (`CC <= 12`).

---

## 4. Public Seams & Contracts

1. **Text Editing & Code Find/Replace (`M12-S1`):**
   - Mouse click/drag/double-click/triple-click selection + `Ctrl+Left`/`Ctrl+Right`/`Ctrl+Backspace`/`Ctrl+Delete` in `TextBuffer` & `CodeBuffer`
   - `code_buffer_replace_next!(cb, needle, replacement; case_sensitive = true)::Bool` and `code_buffer_replace_all!(...) -> Int`
   - Built-in `Ctrl+F` / `Ctrl+H` overlay inside `ui_code_editor!` + right-click edit context menu
2. **Smooth Scroll, Drag-and-Drop & Window Ergonomics (`M12-S2`):**
   - `begin_scroll!(...; smooth = true)` inertial wheel smoothing (`ui_needs_redraw`)
   - `begin_drag_source!(ui, id, kind::UInt16, index::Int32; preview = "")::Bool`, `begin_drop_target!(ui, id, accepted_kind::UInt16)::Tuple{Bool, Int32}`
   - `wm_set_size_limits!`, `save_window_geometry!` / `load_window_geometry!`, `sdl_set_window_icon!`, `platform_is_dark_mode()`, `ui_alert_box`
3. **PNG Decoder, 64+ Icons & Markdown (`M12-S3`):**
   - `load_png(path::String)::Texture2D` and `load_png(bytes::AbstractVector{UInt8})::Texture2D`
   - Expanded `IconKind` enum (40+ additional desktop/instrument icons)
   - `ui_markdown!(ui, id, text::String; width = 0.0f0)::String` (returns clicked link URL or `""`)
4. **Desktop Widgets & Dialogs (`M12-S4`):**
   - `begin_wrap!(ui; gap = 6.0f0, row_gap = 6.0f0, padding = Edges(0.0f0), weight = 0.0f0)` / `end_wrap!(ui)`
   - `ui_tab_bar!(...; closable = false, reorderable = false)`
   - `ui_spinner!(ui; size = 20.0f0, color = ui.theme.accent)`
   - `ui_breadcrumbs!(ui, id, parts::Vector{String})::Int32`
   - `ui_confirm_dialog!`, `ui_input_dialog!`, `ui_date_picker!`
5. **Table v2 (`M12-S5`):**
   - `TableState`: `selected_mask`, `col_visible_mask`, `editing_row`, `editing_col`, `edit_buf`
   - `Shift+Click` / `Ctrl+Click` multi-select, cell `…` truncation + tooltip, column show/hide context menu, double-click inline cell edit
6. **`ShmBridge v2` (`M12-S6`):**
   - `shm_publish_table!`, `shm_reader_table_cell`, `shm_send_rpc!`, `shm_rpc_progress`, `shm_rpc_cancel!`, `shm_check_and_restart!`
   - `./run.sh shm-sysimage` building a precompiled Model 2 worker sysimage

---

## 5. Quantitative Invariants

| Invariant | Target |
| :--- | :--- |
| `Project.toml` external dependencies | `0` |
| `sizeof(DrawCommand)` | `36` bytes |
| Steady-state heap allocations | `0 B/frame` (`@allocated == 0`) across `TextBuffer`, `CodeBuffer`, `begin_table! / table_row! / end_table!`, `ui_markdown!`, `begin_wrap!`, `ShmBridge v2` |
| Core `CRAP` score (`./run.sh crap`) | `<= 30.0` (`0` Core hotspots) |
| Clean Architecture Dependency Rule | `0` violations |
| All `--trim=safe` AOT binaries | Compile & pass `max_frame_alloc_bytes=0` |

---

## 6. Testable Acceptance Criteria

- **Given** a `TextBuffer` or `CodeBuffer` rendered with text, **when** the user double-clicks a word or drags across characters or presses `Ctrl+Left`/`Ctrl+Backspace`, **then** the cursor and selection update accurately at `0 B` allocation.
- **Given** a PNG encoded by `export_png`, **when** `load_png` decodes it into a `Texture2D`, **then** pixel dimensions and ARGB8888 values match identically without external deps or `libz`.
- **Given** a multi-row `begin_table! / table_row! / end_table!`, **when** `Shift+Click` or `Ctrl+Click` or double-click inline edit is performed, **then** selection masks and edited cell buffers update at `0 B/frame`.
- **Given** a `ShmBridge v2` worker process, **when** it streams table rows, reports async RPC progress, or crashes, **then** the host UI continues at 60 FPS (`0 B/frame`), captures `stderr` in `LogRing`, and auto-restarts the worker.

---

## 7. Explicit Non-Goals & Open Risks

- **Non-Goals:** Full HarfBuzz shaping / RTL / IME (dynamic Unicode glyph cache is in Milestone 13), OS screen-reader bridges (AT-SPI2/UIA), and macOS/Windows CI runners (Milestone 13).
- **Risks:** Dynamic Huffman deflate edge cases in `load_png` (mitigate by testing against PNG test suite + `export_png` round-trips); `--trim=safe` reflection sensitivity in `ShmBridge v2` RPC helpers (mitigate by keeping all RPC payloads concrete `isbits` structs).
