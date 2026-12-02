# ADR-0008: Phase B Desktop Layouts (`Grid`/`Form`), Scoped Styling, Hierarchical Tree, and Multi-Line Code Editor

- **Status:** Accepted
- **Date:** 2026-11-24
- **Milestone:** Milestone 7 (Phase B Part 1 — General-Purpose Desktop UI Core & Rich Widgets)
- **Related Specs:** [`docs/specs/milestone-7-desktop-ui-widgets.md`](../specs/milestone-7-desktop-ui-widgets.md), [`docs/specs/milestone-7-slices.md`](../specs/milestone-7-slices.md)

---

## Context

Milestones 1–6 delivered StaticGfx's zero-dependency Core and Engineering Workstation suite. Generalizing into a desktop Qt rival (Phase B) required multi-column grids, aligned property forms, per-widget/subtree styling, a hierarchical tree view, searchable combobox, HSV color picker, `Ctrl+K` command palette, and a virtualized multi-line code editor—all without bloating `LayoutNode` or breaking `0 B/frame` and `juliac --trim=safe`.

---

## Decisions

### 1. Scoped `Theme` Stack (`push_style!`/`pop_style!`) Instead of Heavy Per-Node CSS Structs
- `UIContext` holds a pre-allocated `style_stack::Vector{Theme}` (`style_depth::Int32`). `push_style!(ui; ...)` pushes the current `Theme` and swaps in overridden tokens (`accent`, `border`, `radius_sm`, `font_sm`, etc.); `pop_style!(ui)` restores the prior `Theme` at `0 B/frame`.
- `LayoutNode` remains compact `isbits`, preserving L1 cache density across the flat arena.

### 2. Flat `NODE_GRID` & `NODE_FORM` Containers (`src/layout_engine.jl`, `src/ui_containers.jl`)
- `begin_grid!(ui, cols)` (`NODE_GRID`) measures and places children in equal-width columns and uniform row heights without heap allocations.
- `begin_form!` (`NODE_FORM`) + `begin_form_row!(ui, label)` aligns fixed-width labels against flex-weighted controls via `UIContext.form_label_stack`.

### 3. Pure-Core Rich Desktop Widgets (`src/ui_desktop.jl`, `src/ui_code_editor.jl`)
- **Tree View:** `begin_tree_node!` / `end_tree_node!` / `ui_tree_leaf!` store expand/collapse state in `WidgetStateStore` (`ENTRY_FLAG_TREE_INIT` + `ENTRY_FLAG_OPEN`) and render indentation guides, chevrons, and icons.
- **Searchable ComboBox, HSV Color Picker & `Ctrl+K` Command Palette:** `ui_combobox!` filters into pre-allocated buffers in `Z_POPUP` (without setting `modal_active`), `ui_color_picker!` updates 32×32/16×32 `Texture2D` SV/Hue quads only when Hue changes, and `ui_command_palette!` renders a `Z_MODAL` fuzzy launcher.
- **Multi-Line `ui_code_editor!`:** `CodeBuffer` maintains a pre-allocated UTF-8 byte array + `line_starts::Vector{Int32}` index, and `draw_sdf_bytes_range!` / `measure_bytes_range_width` emit syntax-tinted Julia/INI spans directly from byte slices with `0 B` heap allocation.

---

## Consequences

- **Positive:** StaticGfx supports full desktop IDE/inspector layouts (`StaticGfx Studio / Inspector`, `./run.sh studio`, `./run.sh studio-trim`) at `0 B/frame` under `juliac --trim=safe` with Core `CRAP <= 30.0`.
- **Constraint:** Arbitrary multi-cell grid spans, dockable/tear-off panes, and multi-window OS support remain scoped to Milestone 8.
