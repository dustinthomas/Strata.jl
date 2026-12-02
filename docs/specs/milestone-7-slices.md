# Milestone 7 Tracer-Bullet Vertical Slice DAG (`StaticGfx`)

- **Spec:** [`docs/specs/milestone-7-desktop-ui-widgets.md`](./milestone-7-desktop-ui-widgets.md)
- **Rule:** Every slice cuts end-to-end across affected layers, lands with unit + invariant tests, and keeps `./run.sh test`, `./run.sh app`, `./run.sh trim`, and `./run.sh crap` green.

```mermaid
flowchart LR
    S1["M7-S1: Grid, Form & Scoped Styling (push_style!/pop_style!) (Lane A)"] --> S2["M7-S2: Hierarchical Tree View (begin_tree_node!/ui_tree_leaf!)"]
    S1 --> S3["M7-S3: Searchable ComboBox, HSV Color Picker & Ctrl+K Command Palette"]
    S2 --> S5["M7-S5: StaticGfx Studio / Inspector + ADR-0008 + Docs/CI & Gate"]
    S3 --> S5
    S4["M7-S4: Multi-Line ui_code_editor! (CodeBuffer & Syntax Tint) (Lane B)"] --> S5
```

---

## `M7-S1`: Grid, Form & Scoped Styling *(Lane A)*

- **Vertical Goal:** Implement fixed-column `begin_grid!`, 2-column `begin_form!` / `begin_form_row!` / `end_form_row!`, and zero-alloc `push_style!` / `pop_style!` `Theme` stack in `UIContext` so individual widgets or subtrees can override colors, radii, borders, and font sizes without bloating `LayoutNode`.
- **Pre-Agreed Public Seam:** `begin_grid!`, `begin_form!`, `begin_form_row!`, `end_form_row!`, `push_style!`, `pop_style!`.
- **Depends On:** None (`Parallel Lane: A`)
- **File Ownership:** `src/layout_engine.jl`, `src/ui_containers.jl`, `src/StaticGfx.jl`, `test/test_desktop_ui.jl` (new), `test/runtests.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_desktop_ui.jl` (exit `0`, grid cell alignment, form label/control alignment, `push_style!`/`pop_style!` isolation, `@allocated == 0`, `code_typed`)
  - `./run.sh test && ./run.sh crap` (all exit `0`, Core CRAP `<= 30`)

---

## `M7-S2`: Hierarchical Tree View (`begin_tree_node!`, `ui_tree_leaf!`)

- **Vertical Goal:** Add immediate-mode hierarchical tree navigation (`begin_tree_node!`, `end_tree_node!`, `ui_tree_leaf!`) in pure-Core `src/ui_desktop.jl` with retained expand/collapse state in `WidgetStateStore`, indentation guides, icons, selection highlight, and keyboard navigation (`←`/`→`/`Enter`) at `0 B/frame`.
- **Pre-Agreed Public Seam:** `begin_tree_node!`, `end_tree_node!`, `ui_tree_leaf!`.
- **Depends On:** `M7-S1` (`Parallel Lane: A`)
- **File Ownership:** `src/ui_state.jl`, `src/layout_engine.jl`, `src/ui_desktop.jl` (new), `src/StaticGfx.jl`, `test/test_desktop_ui.jl`, `scripts/crap_score.jl`, `test/runtests.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_desktop_ui.jl` (exit `0`, expand/collapse persistence, nested indentation, keyboard nav, `@allocated == 0`, `code_typed`)
  - `./run.sh test && ./run.sh crap` (all exit `0`, Clean Architecture Dependency Rule, Core CRAP `<= 30`)

---

## `M7-S3`: Rich Desktop Controls (`ui_combobox!`, `ui_color_picker!`, `ui_command_palette!`)

- **Vertical Goal:** Implement searchable `ui_combobox!` (`ComboBoxState`, `Z_POPUP` substring-filtered list), interactive HSV `ui_color_picker!` (`ColorPickerState`, `hsv_to_rgba`, `rgba_to_hsv`, SV square + Hue bar + swatch), and `Ctrl+K` `ui_command_palette!` (`CommandItem`, `CommandPaletteState`, `Z_MODAL` fuzzy filter + `↑`/`↓`/`Enter`/`Esc`) at `0 B/frame`.
- **Pre-Agreed Public Seam:** `KEY_K`, `ComboBoxState`, `ui_combobox!`, `ColorPickerState`, `hsv_to_rgba`, `rgba_to_hsv`, `ui_color_picker!`, `CommandItem`, `CommandPaletteState`, `open_command_palette!`, `close_command_palette!`, `ui_command_palette!`.
- **Depends On:** `M7-S1` (`Parallel Lane: A`)
- **File Ownership:** `src/types.jl`, `src/ui_desktop.jl`, `src/StaticGfx.jl`, `test/test_desktop_ui.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_desktop_ui.jl` (exit `0`, combobox filter/select, HSV round-trip + SV/Hue drag, palette open/filter/execute/Esc, `@allocated == 0`, `code_typed`)
  - `./run.sh test && ./run.sh crap` (all exit `0`, Core CRAP `<= 30`)

---

## `M7-S4`: Multi-Line `ui_code_editor!` (`CodeBuffer`, Line Numbers & Syntax Tint) *(Lane B)*

- **Vertical Goal:** Build pure-Core `CodeBuffer` (pre-allocated UTF-8 byte buffer + `line_starts` index) and virtualized `ui_code_editor!` with line numbers, scrolling, cursor/selection (`↑/↓/←/→/Home/End/Enter/Tab/Backspace/Delete/Ctrl+A/C/V/X`), and Julia/INI token tinting (`SYNTAX_JULIA`, `SYNTAX_INI`) at `0 B/frame`.
- **Pre-Agreed Public Seam:** `SyntaxMode`, `SYNTAX_NONE`, `SYNTAX_JULIA`, `SYNTAX_INI`, `CodeBuffer`, `code_buffer_set!`, `code_buffer_string`, `code_buffer_line_col`, `code_buffer_handle_input!`, `ui_code_editor!`.
- **Depends On:** None (`Parallel Lane: B`, file-disjoint from `M7-S1`..`M7-S3` except `src/layout_engine.jl`, `src/StaticGfx.jl`, `scripts/crap_score.jl`, `test/runtests.jl`)
- **File Ownership:** `src/layout_engine.jl`, `src/ui_code_editor.jl` (new), `src/StaticGfx.jl`, `test/test_code_editor.jl` (new), `scripts/crap_score.jl`, `test/runtests.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_code_editor.jl` (exit `0`, multi-line insert/newline/backspace/navigation, clipboard copy/paste, syntax tinting, `@allocated == 0`, `code_typed`)
  - `./run.sh test && ./run.sh crap` (all exit `0`, Clean Architecture Dependency Rule, Core CRAP `<= 30`)

---

## `M7-S5`: `StaticGfx Studio / Inspector` + `ADR-0008` + Docs/CI Sync & Validator Gate

- **Vertical Goal:** Build `examples/studio_inspector.jl` (`./run.sh studio`, `./run.sh studio-trim`) demonstrating Tree Explorer, Form Inspector, HSV Color Picker, Searchable ComboBox, Grid Swatches, Multi-Line Code Editor, Scoped Styling, and `Ctrl+K` Command Palette at `0 B/frame` under `juliac --trim=safe`; author `ADR-0008`, sync `docs/ONTOLOGY.md`/`README.md`/`AGENTS.md`/`.agents/rules/test-map.md`/`.github/workflows/ci.yml`, and pass full Test Gauntlet + independent `validator`.
- **Pre-Agreed Public Seam:** `StudioInspectorAppState`, `build_studio_frame!`, `./run.sh studio`, `./run.sh studio-trim`, `docs/adr/0008-desktop-layouts-tree-and-editor.md`.
- **Depends On:** `M7-S2`, `M7-S3`, `M7-S4` (`Parallel Lane: Main`)
- **File Ownership:** `examples/studio_inspector.jl` (new), `examples/studio_inspector/studio_app.jl` (new), `scripts/build_studio_trimmed.jl` (new), `test/test_studio_example.jl` (new), `run.sh`, `docs/adr/0008-desktop-layouts-tree-and-editor.md` (new), `docs/ONTOLOGY.md`, `README.md`, `AGENTS.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_studio_example.jl` (exit `0`, tree selection -> inspector update, color picker -> live style override, code editor edit, `Ctrl+K` command execution, `0 B/frame`)
  - `./run.sh studio-trim && ./run.sh test && ./run.sh app && ./run.sh trim && ./run.sh crap` (all exit `0`, `max_frame_alloc_bytes=0`, Core CRAP `<= 30`)
  - Independent `validator` subagent returns `APPROVED`
