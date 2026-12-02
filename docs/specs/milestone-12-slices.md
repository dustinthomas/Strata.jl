# Milestone 12 Vertical Slice Plan: Qt-Grade Ergonomics, Assets, Table v2 & `ShmBridge v2`

- **PRD:** [`docs/specs/milestone-12-qt-ergonomics-assets-shm-v2.md`](./milestone-12-qt-ergonomics-assets-shm-v2.md)

## Slice Dependency DAG

```mermaid
flowchart LR
    S1["M12-S1: Pro Text Editing & In-Editor Ctrl+F/H Find/Replace"] --> S2["M12-S2: Smooth Scroll, Widget D&D & Window Ergonomics"]
    S1 --> S4["M12-S4: Qt Widgets & Dialogs (Wrap, Closable Tabs, Spinner, Breadcrumbs, Modals, DatePicker)"]
    S1 --> S5["M12-S5: Qt-Grade begin_table! / table_row! / end_table! v2 (Multi-Select, Ellipsis+Tip, Col Menu, Inline Edit)"]
    S3["M12-S3: Pure-Julia load_png, 64+ Vector Icons & ui_markdown!"] --> S4
    S2 --> S7["M12-S7: Gallery/Showcase Upgrades, e2e-ui, Manual Guides, ADR-0013 & Validator"]
    S4 --> S7
    S5 --> S7
    S6["M12-S6: ShmBridge v2 (Table/Prop Channels, Async RPC+Progress/Cancel, Auto-Restart, shm-sysimage)"] --> S7
```

---

## Slice `M12-S1`: Pro-Grade Text Editing & In-Editor `Ctrl+F`/`Ctrl+H` Find/Replace *(Tracer-Bullet)*

- **Vertical Goal:** Add mouse click-to-cursor placement, mouse drag selection, double-click word & triple-click line selection, `Ctrl+Left`/`Ctrl+Right`/`Ctrl+Backspace`/`Ctrl+Delete` word ops, right-click input context menus (`Cut`/`Copy`/`Paste`/`Select All`), and an in-editor `Ctrl+F`/`Ctrl+H` Find & Replace bar inside `ui_code_editor!`.
- **Pre-Agreed Public Seam:** `code_buffer_replace_next!`, `code_buffer_replace_all!`, `ui_text_input!` mouse/word selection, `ui_code_editor!` built-in Find/Replace overlay.
- **Depends On:** None. *(Tracer-Bullet)*
- **File Ownership:** `src/ui_state.jl`, `src/ui_widgets.jl`, `src/ui_code_editor.jl`, `src/StaticGfx.jl`, `test/test_m12_text_editing.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m12_text_editing.jl && ./run.sh test && ./run.sh studio-trim && ./run.sh crap` (`exit 0`, `@allocated == 0`, Core `CRAP <= 30.0`).

---

## Slice `M12-S2`: Smooth Inertial Scrolling, Internal Widget Drag-and-Drop & Native Window Ergonomics

- **Vertical Goal:** Add smooth inertial wheel scrolling in `begin_scroll!` (`ui_needs_redraw`), internal widget drag-and-drop (`begin_drag_source!` / `begin_drop_target!`), min/max window size limits, INI window geometry persistence (`save_window_geometry!` / `load_window_geometry!`), `SDL_SetWindowIcon`, OS dark-mode detection (`platform_is_dark_mode`), and `ui_alert_box`.
- **Pre-Agreed Public Seam:** `begin_drag_source!`, `begin_drop_target!`, `wm_set_size_limits!`, `save_window_geometry!`, `load_window_geometry!`, `sdl_set_window_icon!`, `platform_is_dark_mode`, `ui_alert_box`.
- **Depends On:** `M12-S1`.
- **File Ownership:** `src/ui_containers.jl`, `src/layout_engine.jl`, `src/platform.jl`, `src/sdl.jl`, `src/multi_window.jl`, `src/settings.jl`, `src/StaticGfx.jl`, `test/test_m12_dnd_window.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m12_dnd_window.jl && ./run.sh test && ./run.sh app && ./run.sh crap` (`exit 0`, `@allocated == 0`, Core `CRAP <= 30.0`).

---

## Slice `M12-S3`: Pure-Julia Zero-Dep `load_png`, 64+ Vector Icons & `ui_markdown!` Rich Text Viewer

- **Vertical Goal:** Implement a pure-Julia zero-dependency `--trim=safe` PNG decoder (`load_png` → `Texture2D`) supporting RGB/RGBA/Grayscale + RFC 1951 deflate, expand `ui_icons.jl` from 22 to 64+ vector icons, and add zero-alloc `ui_markdown!` rich text rendering with clickable links.
- **Pre-Agreed Public Seam:** `load_png`, expanded `IconKind` (`ICON_SEARCH`, `ICON_FILTER`, `ICON_UNDO`, `ICON_REDO`, `ICON_COPY`, `ICON_PASTE`, `ICON_TRASH`, `ICON_EDIT`, `ICON_REFRESH`, `ICON_INFO`, `ICON_EYE`, `ICON_PIN`, etc.), `ui_markdown!`.
- **Depends On:** None. *(Parallel Lane A)*
- **File Ownership:** `src/png_decode.jl`, `src/ui_icons.jl`, `src/ui_widgets.jl`, `src/layout_engine.jl`, `src/StaticGfx.jl`, `test/test_m12_assets_markdown.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m12_assets_markdown.jl && ./run.sh test && ./run.sh trim && ./run.sh crap` (`exit 0`, `Project.toml` zero-dep, Core `CRAP <= 30.0`).

---

## Slice `M12-S4`: Everyday Qt Widgets & Standard Dialogs (`Wrap`, Closable Tabs, `Spinner`, `Breadcrumbs`, `Confirm`/`Input`/`DatePicker`)

- **Vertical Goal:** Add `begin_wrap!` / `end_wrap!` (`NODE_WRAP`), closable & drag-reorderable `ui_tab_bar!`, animated `ui_spinner!`, clickable `ui_breadcrumbs!`, `SplitPane` double-click ratio reset, and reusable modal helpers `ui_confirm_dialog!`, `ui_input_dialog!`, and `ui_date_picker!`.
- **Pre-Agreed Public Seam:** `begin_wrap!`, `end_wrap!`, `ui_spinner!`, `ui_breadcrumbs!`, `ui_confirm_dialog!`, `ui_input_dialog!`, `ui_date_picker!`.
- **Depends On:** `M12-S1`, `M12-S3`.
- **File Ownership:** `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_widgets.jl`, `src/ui_controls.jl`, `src/StaticGfx.jl`, `test/test_m12_qt_widgets.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m12_qt_widgets.jl && ./run.sh test && ./run.sh gallery-trim && ./run.sh crap` (`exit 0`, `@allocated == 0`, Core `CRAP <= 30.0`).

---

## Slice `M12-S5`: Qt-Grade `begin_table! / table_row! / end_table!` v2 (Multi-Select, Ellipsis + Tooltip, Column Menu, Inline Edit)

- **Vertical Goal:** Upgrade `begin_table! / table_row! / end_table!` with `Shift+Click` / `Ctrl+Click` multi-row selection, automatic `…` cell truncation + hover tooltip on clipped cells, column show/hide context menu, and double-click inline cell editing (`TextBuffer`).
- **Pre-Agreed Public Seam:** `TableState` (`selected_mask`, `col_visible_mask`, `editing_row`, `editing_col`), `table_is_row_selected`.
- **Depends On:** `M12-S1`.
- **File Ownership:** `src/ui_table.jl`, `src/layout_engine.jl`, `src/StaticGfx.jl`, `test/test_m12_table_v2.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m12_table_v2.jl && ./run.sh test && ./run.sh vtools-trim && ./run.sh crap` (`exit 0`, `@allocated == 0`, Core `CRAP <= 30.0`).

---

## Slice `M12-S6`: `ShmBridge v2` (Table/Property Channels, Async RPC + Progress/Cancel, Auto-Restart & `shm-sysimage`)

- **Vertical Goal:** Extend `ShmProtocol` + `ShmBridge` backward-compatibly with structured table/property channels, typed async RPC request/progress/cancel status, automatic worker crash restart + `stdout`/`stderr` capture into `LogRing`, and `./run.sh shm-sysimage` Model 2 worker automation.
- **Pre-Agreed Public Seam:** `shm_publish_table!`, `shm_reader_table_cell`, `shm_send_rpc!`, `shm_rpc_progress`, `shm_rpc_cancel!`, `shm_check_and_restart!`, `./run.sh shm-sysimage`.
- **Depends On:** None. *(Parallel Lane B)*
- **File Ownership:** `src/shm_protocol.jl`, `src/shm_bridge.jl`, `scripts/build_shm_worker_sysimage.jl`, `run.sh`, `src/StaticGfx.jl`, `test/test_m12_shm_v2.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m12_shm_v2.jl && ./run.sh test && ./run.sh shm-lab-trim && ./run.sh crap` (`exit 0`, `0 B/frame`, Core `CRAP <= 30.0`).

---

## Slice `M12-S7`: Gallery/Showcase Upgrades, `e2e-ui`, User Manual Guides, `ADR-0013` & Validator

- **Vertical Goal:** Showcase all M12 widgets (`begin_wrap!`, `ui_spinner!`, `ui_markdown!`, `load_png`, Table v2 inline edit, `Ctrl+F/H`) in `examples/gallery/` and `examples/shm_workbench/`, expand `scripts/e2e_ui_replay.jl`, add `gallery-trim` to `.github/workflows/ci.yml`, update User Manual guides (`layout_and_widgets.md`, `plots_and_data.md`, `aot_and_shm_bridge.md`), author `ADR-0013`, regenerate docs/assets, and pass independent `validator`.
- **Pre-Agreed Public Seam:** `docs/adr/0013-qt-ergonomics-assets-and-shm-v2.md`, `./run.sh e2e-ui`, `./run.sh docs`.
- **Depends On:** `M12-S2`, `M12-S4`, `M12-S5`, `M12-S6`.
- **File Ownership:** `examples/gallery/**`, `examples/shm_workbench/**`, `scripts/e2e_ui_replay.jl`, `.github/workflows/ci.yml`, `docs/adr/0013-qt-ergonomics-assets-and-shm-v2.md`, `docs/src/**`, `docs/ONTOLOGY.md`, `CHANGELOG.md`, `.agents/rules/test-map.md`.
- **Exact Verification Oracle:** `./run.sh test && ./run.sh app && ./run.sh e2e-ui && ./run.sh visual-check && ./run.sh docs-assets && ./run.sh docs && ./run.sh crap` + all 9 `*-trim` builds + independent `validator` **`APPROVED`** (`exit 0`).
