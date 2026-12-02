# Milestone 7 Behavioral PRD: Phase B General-Purpose Desktop UI Core & Rich Widgets

- **Status:** Implemented
- **Slice Plan:** [`docs/specs/milestone-7-slices.md`](./milestone-7-slices.md)
- **Scope:** Core (`Grid` & `Form` layouts, zero-alloc `push_style!`/`pop_style!` `Theme` stack, hierarchical `begin_tree_node!`/`ui_tree_leaf!`, searchable `ui_combobox!`, HSV `ui_color_picker!`, `Ctrl+K` `ui_command_palette!`, multi-line `ui_code_editor!` with line numbers & syntax tinting) and Flagship App (`StaticGfx Studio / Inspector` in `examples/studio_inspector.jl`)
- **Foundation ADRs:** [`ADR-0001`](../adr/0001-static-dispatch-drawlist-aot.md) – [`ADR-0007`](../adr/0007-plots-v3-chrome-and-io-poll.md), plus planned `ADR-0008`

---

## 1. Problem Statement

Milestones 1–6 completed Phase A (Engineering & Controls Workstation). To generalize StaticGfx into a **general-purpose desktop Qt rival** (Phase B, Part 1), four Core UI gaps must be closed without violating `0 B/frame` steady-state allocations, zero dynamic dispatch, or `juliac --experimental --trim=safe`:

1. **Multi-Column Grids, Aligned Property Forms & Scoped Widget Styling:** General desktop apps and property inspectors need fixed-column `begin_grid!`, 2-column `begin_form!` (`label` + `control` alignment), and a zero-alloc `push_style!`/`pop_style!` `Theme` stack so individual widgets (e.g., danger buttons, custom sliders, warning panel borders) can be styled cleanly without bloating `LayoutNode`.
2. **Hierarchical Tree Navigation (`ui_tree!`):** File browsers, scene graphs, and configuration hierarchies need immediate-mode `begin_tree_node!`/`end_tree_node!`/`ui_tree_leaf!` with retained expand/collapse state in `WidgetStateStore`, indentation guides, icons, selection highlight, and keyboard navigation (`←`/`→`/`Enter`).
3. **Rich Desktop Controls:** General desktop apps require a searchable/filterable `ui_combobox!`, an interactive HSV `ui_color_picker!`, a `Ctrl+K` fuzzy-filtered `ui_command_palette!`, and a virtualized multi-line `ui_code_editor!` with line numbers, scrolling, selection, clipboard, and Julia/INI token tinting.
4. **End-to-End Desktop Showcase (`StaticGfx Studio / Inspector`):** A standalone desktop studio app (`./run.sh studio`, `./run.sh studio-trim`) is needed to prove all Phase B widgets together at `0 B/frame` under `juliac --trim=safe`.

---

## 2. Domain Glossary (Ubiquitous Language)

| Term | Layer | Contract & Invariant |
| :--- | :--- | :--- |
| **`GridLayout`** | Core (`src/layout_engine.jl`, `src/ui_containers.jl`) | `NODE_GRID` fixed-column (`cols::Int >= 1`) layout container placing children in equal-width columns and uniform row heights (`0 B/frame`). |
| **`FormLayout`** | Core (`src/layout_engine.jl`, `src/ui_containers.jl`) | `NODE_FORM` + `begin_form_row!` 2-column inspector layout with fixed `label_width` left column and flex control right column (`0 B/frame`). |
| **`StyleStack`** | Core (`src/layout_engine.jl`, `src/ui_containers.jl`) | Pre-allocated `style_stack::Vector{Theme}` in `UIContext`; `push_style!(ui; ...)` pushes a modified `Theme` copy and `pop_style!(ui)` restores the previous `Theme` (`0 B/frame`). |
| **`TreeNode`** | Core (`src/ui_desktop.jl`, `src/ui_state.jl`, `src/layout_engine.jl`) | Immediate-mode `begin_tree_node!`/`end_tree_node!`/`ui_tree_leaf!` with retained expand/collapse state (`ENTRY_FLAG_OPEN`), indentation guides, chevron, and icon. |
| **`ComboBoxState`** | Core (`src/ui_desktop.jl`) | Caller-owned `TextBuffer` filter + open flag for searchable `ui_combobox!` rendered in `Z_POPUP` with case-insensitive substring matching (`0 B/frame`). |
| **`ColorPickerState`** | Core (`src/ui_desktop.jl`) | Caller-owned `(h, s, v, alpha)` HSV state for interactive `ui_color_picker!` (SV square + Hue bar + swatch + RGB readout, `0 B/frame`). |
| **`CommandPaletteState`** | Core (`src/ui_desktop.jl`) | `Z_MODAL` `Ctrl+K` command launcher (`CommandItem`, `TextBuffer` query, `selected_idx`, `is_open`) with case-insensitive fuzzy/substring filter and keyboard `↑`/`↓`/`Enter`/`Esc`. |
| **`CodeBuffer`** | Core (`src/ui_code_editor.jl`) | Pre-allocated UTF-8 byte buffer with pre-allocated `line_starts::Vector{Int32}` index, cursor, selection anchor, scroll_y, and `SyntaxMode` (`SYNTAX_NONE`, `SYNTAX_JULIA`, `SYNTAX_INI`) at `0 B/frame`. |
| **`StudioInspectorAppState`** | App (`examples/studio_inspector/`) | Flagship Phase B showcase (`./run.sh studio`, `./run.sh studio-trim`) uniting Tree, Form Inspector, Color Picker, Searchable ComboBox, Grid, Code Editor, and `Ctrl+K` Palette. |

---

## 3. Public Seams & Contracts

1. **Grid, Form & Scoped Styling (`src/layout_engine.jl`, `src/ui_containers.jl`):**
   - `begin_grid!(ui::UIContext, cols::Int; gap::Float32 = 8.0f0, padding::Edges = Edges(0.0f0), row_height::Float32 = 0.0f0, weight::Float32 = 0.0f0)::Nothing`
   - `begin_form!(ui::UIContext; label_width::Float32 = 130.0f0, gap::Float32 = 6.0f0, padding::Edges = Edges(4.0f0), weight::Float32 = 0.0f0)::Nothing`
   - `begin_form_row!(ui::UIContext, label::String; height::Float32 = 0.0f0)::Nothing`, `end_form_row!(ui::UIContext)::Nothing`
   - `push_style!(ui::UIContext; bg = ui.theme.bg, surface = ui.theme.surface, surface_alt = ui.theme.surface_alt, border = ui.theme.border, border_focus = ui.theme.border_focus, accent = ui.theme.accent, accent_hover = ui.theme.accent_hover, accent_active = ui.theme.accent_active, text = ui.theme.text, text_muted = ui.theme.text_muted, success = ui.theme.success, warning = ui.theme.warning, danger = ui.theme.danger, radius_sm = ui.theme.radius_sm, radius_md = ui.theme.radius_md, border_width = ui.theme.border_width, font_sm = ui.theme.font_sm, font_md = ui.theme.font_md, font_lg = ui.theme.font_lg)::Nothing`
   - `pop_style!(ui::UIContext)::Nothing`

2. **Hierarchical Tree View (`src/ui_desktop.jl`, `src/ui_state.jl`, `src/layout_engine.jl`):**
   - `begin_tree_node!(ui::UIContext, id::WidgetID, label::String; default_open::Bool = false, selected::Bool = false, icon::IconKind = ICON_FOLDER)::Tuple{Bool, Bool}`
   - `end_tree_node!(ui::UIContext)::Nothing`
   - `ui_tree_leaf!(ui::UIContext, id::WidgetID, label::String; selected::Bool = false, icon::IconKind = ICON_SETTINGS)::Bool`

3. **Searchable ComboBox, HSV Color Picker & Command Palette (`src/ui_desktop.jl`, `src/types.jl`):**
   - `KEY_K = Int32(Int('k'))` in `src/types.jl`.
   - `ComboBoxState(; capacity::Int = 64)`
   - `ui_combobox!(ui::UIContext, id::WidgetID, st::ComboBoxState, options::Vector{String}, selected::Int32; placeholder::String = "Filter...", width::Float32 = 220.0f0, height::Float32 = 30.0f0, weight::Float32 = 0.0f0)::Int32`
   - `ColorPickerState(initial::ColorRGBA = rgba(59, 130, 246))`
   - `hsv_to_rgba(h::Float32, s::Float32, v::Float32, a::UInt8 = 0xff)::ColorRGBA`
   - `rgba_to_hsv(c::ColorRGBA)::Tuple{Float32, Float32, Float32}`
   - `ui_color_picker!(ui::UIContext, id::WidgetID, st::ColorPickerState; width::Float32 = 220.0f0, height::Float32 = 170.0f0, weight::Float32 = 0.0f0)::Tuple{ColorRGBA, Bool}`
   - `CommandItem(id::Int32, label::String, category::String, shortcut::String)`
   - `CommandPaletteState(; capacity::Int = 64)`
   - `open_command_palette!(st::CommandPaletteState)::Nothing`, `close_command_palette!(st::CommandPaletteState)::Nothing`
   - `ui_command_palette!(ui::UIContext, id::WidgetID, st::CommandPaletteState, items::Vector{CommandItem}; width::Float32 = 520.0f0, height::Float32 = 340.0f0)::Int32`

4. **Multi-Line Code / Text Editor (`src/ui_code_editor.jl`, `src/layout_engine.jl`):**
   - `@enum SyntaxMode::UInt8` (`SYNTAX_NONE = 0x00`, `SYNTAX_JULIA = 0x01`, `SYNTAX_INI = 0x02`)
   - `CodeBuffer(initial::String = ""; capacity::Int = 8192)`
   - `code_buffer_set!(cb::CodeBuffer, s::String)::Nothing`
   - `code_buffer_string(cb::CodeBuffer)::String`
   - `code_buffer_line_col(cb::CodeBuffer)::Tuple{Int32, Int32}`
   - `code_buffer_handle_input!(cb::CodeBuffer, input::InputState, focused::Bool)::Bool`
   - `ui_code_editor!(ui::UIContext, id::WidgetID, cb::CodeBuffer; syntax::SyntaxMode = SYNTAX_JULIA, show_line_numbers::Bool = true, font_size::Float32 = 14.0f0, width::Float32 = 400.0f0, height::Float32 = 260.0f0, weight::Float32 = 1.0f0)::Bool`

---

## 4. Quantitative Invariants

- **Zero external dependencies** in `Project.toml`.
- **`sizeof(DrawCommand) == 36` (`isbits`)** — no growth to `DrawCommand`.
- **`0 B/frame` steady-state allocations** (`@allocated == 0`, `max_frame_alloc_bytes=0`) across `Grid`, `Form`, `StyleStack`, `Tree`, `ComboBox`, `ColorPicker`, `CommandPalette`, `CodeEditor`, and `StudioInspector` on CPU, Tiled CPU, OpenGL 3.3, and `juliac --trim=safe`.
- **Zero dynamic dispatch** (`code_typed`) on Core hot paths.
- **Core `CRAP <= 30.0`** (`0` hotspots) and **Clean Architecture Dependency Rule** passing (`src/ui_desktop.jl` & `src/ui_code_editor.jl` are pure Core).

---

## 5. Acceptance Criteria

- **AC-1 (Grid, Form & Style Stack):** `begin_grid!`, `begin_form!`/`begin_form_row!`, and `push_style!`/`pop_style!` lay out and style single widgets or subtrees cleanly at `0 B/frame`.
- **AC-2 (Tree View):** `begin_tree_node!`/`end_tree_node!`/`ui_tree_leaf!` retain expand/collapse state across frames, render indentation guides, and support mouse click + keyboard `←`/`→`/`Enter` at `0 B/frame`.
- **AC-3 (ComboBox, Color Picker & Command Palette):** `ui_combobox!` filters options in `Z_POPUP`; `ui_color_picker!` tracks HSV SV-square + Hue bar drags accurately; `ui_command_palette!` opens in `Z_MODAL`, fuzzy-filters `CommandItem`s, and dispatches via `↑`/`↓`/`Enter`/`Esc` at `0 B/frame`.
- **AC-4 (Code Editor):** `ui_code_editor!` virtualizes visible lines with line numbers, supports multi-line cursor movement (`↑/↓/←/→/Home/End`), `Enter`/`Tab`/`Backspace`/`Delete`, `Ctrl+A`/`C`/`V`/`X`, and Julia/INI syntax tinting at `0 B/frame`.
- **AC-5 (`StaticGfx Studio / Inspector`):** `examples/studio_inspector.jl` (`./run.sh studio`, `./run.sh studio-trim`) integrates all Phase B widgets at `0 B/frame` under `juliac --trim=safe`.

---

## 6. Tracer-Bullet Vertical Slice Summary

| Slice | Vertical Goal | Pre-Agreed Public Seam | Depends On | File Ownership | Exact Verification Oracle |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **M7-S1** | **Grid, Form & Scoped Styling** (`begin_grid!`, `begin_form!`, `push_style!`/`pop_style!`) | `begin_grid!`, `begin_form!`, `begin_form_row!`, `end_form_row!`, `push_style!`, `pop_style!` | — | `src/layout_engine.jl`, `src/ui_containers.jl`, `src/StaticGfx.jl`, `test/test_desktop_ui.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_desktop_ui.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M7-S2** | **Hierarchical Tree View** (`begin_tree_node!`, `end_tree_node!`, `ui_tree_leaf!`) | `begin_tree_node!`, `end_tree_node!`, `ui_tree_leaf!` | `M7-S1` | `src/ui_state.jl`, `src/layout_engine.jl`, `src/ui_desktop.jl`, `src/StaticGfx.jl`, `test/test_desktop_ui.jl`, `scripts/crap_score.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_desktop_ui.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M7-S3** | **Rich Desktop Controls** (Searchable `ui_combobox!`, HSV `ui_color_picker!`, `Ctrl+K` `ui_command_palette!`) | `KEY_K`, `ComboBoxState`, `ui_combobox!`, `ColorPickerState`, `hsv_to_rgba`, `rgba_to_hsv`, `ui_color_picker!`, `CommandItem`, `CommandPaletteState`, `open_command_palette!`, `close_command_palette!`, `ui_command_palette!` | `M7-S1` | `src/types.jl`, `src/ui_desktop.jl`, `src/StaticGfx.jl`, `test/test_desktop_ui.jl` | `julia --startup-file=no --project=. test/test_desktop_ui.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M7-S4** | **Multi-Line `ui_code_editor!`** (`CodeBuffer`, line numbers, selection, clipboard, `SyntaxMode`) | `SyntaxMode`, `CodeBuffer`, `code_buffer_set!`, `code_buffer_string`, `code_buffer_line_col`, `code_buffer_handle_input!`, `ui_code_editor!` | — | `src/layout_engine.jl`, `src/ui_code_editor.jl`, `src/StaticGfx.jl`, `test/test_code_editor.jl`, `scripts/crap_score.jl`, `test/runtests.jl` | `julia --startup-file=no --project=. test/test_code_editor.jl`, `./run.sh test`, `./run.sh crap` (`exit 0`) |
| **M7-S5** | **`StaticGfx Studio / Inspector`** (`./run.sh studio`, `./run.sh studio-trim`) + `ADR-0008` + Docs/CI Sync + Validator | `StudioInspectorAppState`, `build_studio_frame!`, `./run.sh studio`, `./run.sh studio-trim`, `ADR-0008` | `M7-S2`, `M7-S3`, `M7-S4` | `examples/studio_inspector.jl`, `examples/studio_inspector/studio_app.jl`, `scripts/build_studio_trimmed.jl`, `test/test_studio_example.jl`, `run.sh`, `docs/adr/0008-desktop-layouts-tree-and-editor.md`, `docs/ONTOLOGY.md`, `README.md`, `AGENTS.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml` | `julia --startup-file=no --project=. test/test_studio_example.jl`, `./run.sh studio-trim`, `./run.sh test`, `./run.sh app`, `./run.sh trim`, `./run.sh crap`, independent `validator` `APPROVED` (`exit 0`) |

---

## 7. Explicit Non-Goals (Queued for Milestone 8)

- **Milestone 8 (Docking, Multi-Window & Cross-Platform Parity):**
  - Dockable / tear-off tab panes and split workspaces.
  - Multi-window OS support (`WindowID` / secondary SDL2/GL contexts).
  - Cross-platform Linux / Windows / macOS backend & native file-dialog parity.
