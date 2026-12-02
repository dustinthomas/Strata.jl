# Milestone 3 Tracer-Bullet Vertical Slice DAG (`StaticGfx`)

- **Spec:** [`docs/specs/milestone-3-app-platform-data-ui.md`](./milestone-3-app-platform-data-ui.md)
- **Rule:** Every slice cuts end-to-end across affected layers, lands with unit + invariant tests, and keeps `./run.sh test`, `./run.sh app`, `./run.sh trim`, and `./run.sh crap` green.

```mermaid
flowchart LR
    S1["M3-S1: AppConfig + run_app! Shell Harness + HiDPI (Tracer Bullet)"] --> S2["M3-S2: Light/Dark Themes + Dual-Slot Monospace SDF (Lane A)"]
    S1 --> S3["M3-S3: Virtualized Sortable begin_table! / table_row! / end_table! (Lane B)"]
    S1 --> S4["M3-S4: Context Menus, Tooltips & Plot v2 (Lane C)"]
    S2 --> S5["M3-S5: Upgrade rga_viewer/vacuum_monitor + New vacuum_tools App"]
    S3 --> S5
    S4 --> S5
    S5 --> S6["M3-S6: Scene 4 Upgrade, ADR-0004, Docs/CI Sync & M3 Release Gate"]
```

---

## `M3-S1`: `AppConfig` + `run_app!` Shell Harness + HiDPI *(Tracer Bullet)*

- **Vertical Goal:** Eliminate ~150 lines of duplicated SDL/GL/CPU/headless runner boilerplate via `AppConfig` and `run_app!` in Platform Shell (`src/app_shell.jl`), add `dpi_scale` to `InputState`/`SDLWindow`/`GLBackend`, and prove it end-to-end with `--trim=safe`.
- **Pre-Agreed Public Seam:** `AppConfig`, `run_app!`, `InputState.dpi_scale`.
- **Depends On:** None (`Parallel Lane: Main`)
- **File Ownership:** `src/app_shell.jl` (new), `src/types.jl`, `src/sdl.jl`, `src/gl_backend.jl`, `src/StaticGfx.jl`, `test/test_app_shell.jl` (new, included by `test/runtests.jl`)
- **Verification Oracle:**
  - `./run.sh test` (exit `0`, `AppConfig` CLI parsing + headless CPU `run_app!` `0 B/frame` + `code_typed`)
  - `./run.sh app && ./run.sh trim && ./run.sh crap` (all exit `0`, Core CRAP `<= 30`)

---

## `M3-S2`: `light_theme()` / `dark_theme()` + Dual-Slot Monospace SDF *(Lane A)*

- **Vertical Goal:** Add `dark_theme()`, `light_theme()`, and `set_theme!`, plus dual-slot monospace ASCII (`code | 0x80`) packed into the single `1024×1024` `SDFFontAtlas` (`default_system_mono_font_path`, `mono::Bool = false` on `draw_sdf_text!`, `measure_text_width`, `ui_label!`, `ui_text_area!`) with zero extra GL textures or draw calls.
- **Pre-Agreed Public Seam:** `dark_theme`, `light_theme`, `set_theme!`, `default_system_mono_font_path`, `mono::Bool` keyword arg.
- **Depends On:** `M3-S1` (`Parallel Lane: A`, file-disjoint from `M3-S3` & `M3-S4`)
- **File Ownership:** `src/font_atlas.jl`, `src/ttf_atlas.jl`, `src/ui_state.jl`, `src/ui_containers.jl`, `test/test_themes_mono.jl` (new)
- **Verification Oracle:**
  - `./run.sh test` (exit `0`, proportional vs monospace advance widths, `0 B/frame` theme switch & mono rendering, `code_typed`)
  - `./run.sh app && ./run.sh trim && ./run.sh crap` (all exit `0`)

---

## `M3-S3`: Virtualized Sortable `begin_table! / table_row! / end_table!` *(Lane B)*

- **Vertical Goal:** Implement `TableColumn`, `TableState`, `begin_table!`, `table_row!`, and `end_table!` in Pure Core (`src/ui_table.jl`) with clickable sortable headers, row hover/selection, and `scroll_visible_range` virtualization (`0 B/frame` for 10,000+ rows).
- **Pre-Agreed Public Seam:** `TableColumn`, `TableState`, `begin_table!`, `table_row!`, `end_table!`.
- **Depends On:** `M3-S1` (`Parallel Lane: B`, file-disjoint from `M3-S2` & `M3-S4`)
- **File Ownership:** `src/ui_table.jl` (new), `src/StaticGfx.jl`, `test/test_table.jl` (new), `test/runtests.jl`, `scripts/crap_score.jl`, `AGENTS.md`
- **Verification Oracle:**
  - `./run.sh test` (exit `0`, 10k-row virtualization `< 0.3 ms`, `@allocated == 0`, header sort toggle, `code_typed`, Dependency Rule)
  - `./run.sh app && ./run.sh trim && ./run.sh crap` (all exit `0`, Core CRAP `<= 30`)

---

## `M3-S4`: `Z_POPUP` Context Menus, Tooltips & Plot v2 *(Lane C)*

- **Vertical Goal:** Add `begin_context_menu!` / `ui_menu_item!` / `end_context_menu!` and `ui_tooltip!` on `Z_POPUP`, plus Plot v2 (`PlotMarker` horizontal/vertical reference lines, `PlotSeriesView.label` in-plot legend, and Shell `export_plot_csv`).
- **Pre-Agreed Public Seam:** `begin_context_menu!`, `ui_menu_item!`, `end_context_menu!`, `ui_tooltip!`, `PlotMarker`, `export_plot_csv`.
- **Depends On:** `M3-S1` (`Parallel Lane: C`, file-disjoint from `M3-S2` & `M3-S3`)
- **File Ownership:** `src/ui_overlays.jl`, `src/ui_plots.jl`, `src/ui_widgets.jl`, `src/app_shell.jl`, `test/test_menus_plotv2.jl` (new)
- **Verification Oracle:**
  - `./run.sh test` (exit `0`, right-click context menu & tooltip hit-isolation, `PlotMarker`/legend `@allocated == 0`, `export_plot_csv`, `code_typed`)
  - `./run.sh app && ./run.sh trim && ./run.sh crap` (all exit `0`, Core CRAP `<= 30`)

---

## `M3-S5`: Upgrade `rga_viewer`/`vacuum_monitor` & Build `examples/vacuum_tools.jl`

- **Vertical Goal:** Migrate `examples/rga_viewer.jl` and `examples/vacuum_monitor.jl` onto `run_app!`, `light_theme`/`dark_theme` toggle, monospace tables/logs, `begin_table! / table_row! / end_table!` (ATM peaks & ratios in RGA), and Plot v2 (`PlotMarker` alarm/mass lines + legend + CSV export); and build `examples/vacuum_tools.jl` (`./run.sh vtools` & `./run.sh vtools-trim`) for vacuum unit conversion & multi-gauge calibration/regime analysis.
- **Pre-Agreed Public Seam:** `./run.sh vtools`, `./run.sh vtools-trim`, `./run.sh rga-trim`, `./run.sh vacuum-trim`.
- **Depends On:** `M3-S2`, `M3-S3`, `M3-S4` (`Parallel Lane: Main`)
- **File Ownership:** `examples/rga_viewer.jl`, `examples/rga/rga_app.jl`, `examples/vacuum_monitor.jl`, `examples/vacuum/vacuum_app.jl`, `examples/vacuum_tools.jl` (new), `examples/vacuum_tools/vtools_app.jl` (new), `scripts/build_vtools_trimmed.jl` (new), `run.sh`, `test/test_rga_example.jl`, `test/test_vacuum_example.jl`, `test/test_vtools_example.jl` (new)
- **Verification Oracle:**
  - `./run.sh rga-trim && ./run.sh vacuum-trim && ./run.sh vtools-trim` (exit `0`, `max_frame_alloc_bytes=0` on CPU & GL)
  - `julia --startup-file=no --project=. test/test_rga_example.jl && julia -t 4 --startup-file=no --project=. test/test_vacuum_example.jl && julia --startup-file=no --project=. test/test_vtools_example.jl` (exit `0`)

---

## `M3-S6`: Scene 4 Upgrade, `ADR-0004`, Docs/CI Sync & M3 Release Gate

- **Vertical Goal:** Showcase Light/Dark theme toggle, `begin_table! / table_row! / end_table!`, context menu, tooltip, monospace numbers, and `PlotMarker` in Demo Scene 4 (`examples/demo.jl` using `run_app!`), lock `docs/adr/0004-app-shell-themes-tables.md`, sync `README.md` / `AGENTS.md` / `.agents/rules/test-map.md` / `.github/workflows/ci.yml` / `docs/ONTOLOGY.md`, and pass the full Test Gauntlet + independent `validator`.
- **Pre-Agreed Public Seam:** Scene 4 Milestone 3 showcase + `ADR-0004`.
- **Depends On:** `M3-S5` (`Parallel Lane: Main`)
- **File Ownership:** `src/demo_scenes.jl`, `examples/demo.jl`, `docs/adr/0004-app-shell-themes-tables.md` (new), `README.md`, `AGENTS.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml`, `docs/ONTOLOGY.md`
- **Verification Oracle:**
  - `./run.sh test && ./run.sh app && ./run.sh trim && ./run.sh crap && ./run.sh bench-backends && ./run.sh rga-trim && ./run.sh vacuum-trim && ./run.sh vtools-trim` (all exit `0`)
  - Independent `validator` subagent returns `APPROVED`
