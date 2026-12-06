# Foundation (c): Per-Widget Golden-Image Tests with Diff Artifacts

> **Scope:** Foundation item `(c)` — deterministic per-widget PNG golden baselines with `.actual.png` / `.diff.png` failure artifacts, split into **PR F3a** (golden comparison, diff engine, and compact compressed PNG helper + unit tests) and **PR F3b** (12 Tier-1 per-widget golden scenes and baselines), plus optional/deferred **PR F3c** (Tier-2 pinned-TTF SDF goldens, deferred per accepted Dec 4, 2026 decision).

---

## 1. Current State in Source

- **`test/visual_regression.jl:1-154` & `test/golden/primitives_v1.txt:1-7`:**
  - Renders **one** `320×200` scene of raw `DrawList` primitives (`Rect`, `RoundedRect`, `Circle`, `Line`, `Triangle`, `draw_text!`, `Panel`, `Button`, `ProgressBar`, `Crosshair`) using `atlas = empty_sdf_atlas()` (`:111`).
  - Asserts `@allocated execute!(fb_seq, list) == 0`, `fb_seq.pixels == fb_tiled.pixels`, 3 clip sentinel pixels, and 6 text-hash metrics (`width`, `height`, `fnv1a64`, `non_bg`, `sum_r`, `sum_g`, `sum_b`).
  - **No `UIContext` / layout-engine widgets** are tested, no PNG baseline exists, and no diff image is produced on mismatch.
- **`scripts/capture_ui_snapshots.jl:1-225` (`./run.sh visual-check`):**
  - Renders `1280×800` app snapshots into `build/ui_snapshots/`, checking only `isfile(path) && filesize(path) > 1000` (`:19, :35`).
- **`src/png_export.jl:66-137`:**
  - Pure-Julia PNG writer using **uncompressed zlib stored blocks** (`:103-130`) at 4 B/pixel (`1280×800` ≈ 4.1 MiB; `480×320` ≈ 615 KiB per image).
- **`src/png_decode.jl:1-666`:**
  - Pure-Julia RFC 1950/1951 PNG decoder (`load_png` -> `Texture2D`) supporting stored, fixed-Huffman, and dynamic-Huffman DEFLATE plus all 5 PNG scanline filters.
- **`src/font_atlas.jl:613-619`:**
  - When `!atlas.loaded` (`empty_sdf_atlas()`), `draw_sdf_text!` deterministically falls back to the built-in 5×7 bitmap font (`src/font.jl`).
- **`src/platform.jl:340-366`:**
  - `default_system_font_path()` selects OS/distro-specific fonts (`AdwaitaSans`, `DejaVuSans`, `segoeui`), which differ across Linux distros and Windows.

---

## 2. Design Challenges & Proposed Architecture

### 2.1 Challenge 1: Cross-Distro / Cross-OS Font Variance
System fonts vary across Linux distros and Windows, and FreeType versions can differ by ±1–2 alpha levels on SDF edges.
- **Tier 1 (PR F3b — default, Linux + Windows bit-exact `tol = 0`):** Render all 12 per-widget golden scenes on deterministic `BACKEND_CPU` using `empty_sdf_atlas()` (built-in 5×7 bitmap font, identical to `test/visual_regression.jl:111`). This gives **zero external font variance**, zero binary font files checked into git, and exact pixel parity across Linux and Windows while catching layout, geometry, colors, borders, radii, icons, plots, heatmaps, tables, trees, scrollbars, overlays, themes, and disabled states.
- **Tier 2 (Optional/Deferred PR F3c — accepted Dec 4, 2026: deferred until needed):** Bundle one small permissive-licensed TTF font under `test/assets/` (e.g., subsetted `LiberationSans` / `DejaVuSans` ~60–140 KiB) and add 2–3 SDF typography/ellipsis/markdown/code-editor golden scenes with a tight per-channel tolerance (`channel_tol = 2`, `max_diff_frac = 0.002`).

### 2.2 Challenge 2: Avoiding Git Bloat from Uncompressed PNGs
Using `src/png_export.jl` (uncompressed stored blocks) for 12 widget baselines (~400×240 each) would commit ~5.5 MiB of raw pixel data into git.
- **Solution:** Put a compact (~90-line) pure-Julia **fixed-Huffman + LZ77/RLE DEFLATE PNG writer** inside `test/golden_harness.jl` (zero external dependencies, round-trip verified against `Strata.load_png`). Keeping it in `test/` leaves `src/png_export.jl` untouched (zero `--trim=safe` or Adapter blast radius). Flat UI panels compress 15–30×, keeping all 12 widget golden PNGs to **`~200–400 KiB` total** in git.

### 2.3 Golden Comparison & Diff Engine (`test/golden_harness.jl` — PR F3a)
Modeled on `egui_kittest`:
- **`GoldenDiffStats` (`isbits` struct):**
  - `width::Int32`, `height::Int32`, `total_pixels::Int64`, `diff_pixels::Int64`, `max_channel_diff::UInt8`, `first_x::Int32`, `first_y::Int32`, `expected_argb::UInt32`, `actual_argb::UInt32`, `size_mismatch::Bool`.
- **`compare_pixels(actual, expected, wa, ha, we, he; channel_tol = 0, max_diff_frac = 0.0) -> Tuple{Bool, GoldenDiffStats}`:**
  - Rejects dimension mismatch (`wa != we || ha != he`) immediately with `size_mismatch = true` without indexing out of bounds.
  - Checks all 4 channels (`R`, `G`, `B`, `A`) independently: `max(|r1-r2|, |g1-g2|, |b1-b2|, |a1-a2|) > channel_tol` counts as a differing pixel.
  - Passes iff `!size_mismatch && (diff_pixels / total_pixels) <= max_diff_frac`.
- **`build_diff_image(actual, expected, w, h; channel_tol = 0) -> Vector{UInt32}`:**
  - Matching pixels are dimmed to 25% grayscale luminance for spatial context.
  - Differing pixels are highlighted in bright magenta/red (`R = 255`, `G = 0`, `B = clamp(64 + 4 * max_ch_diff, 64, 255)`, `A = 255`) so even a ±2 channel anti-aliasing shift is immediately visible.
- **Artifacts & Update Workflow:**
  - On mismatch, write `<artifact_dir>/<name>.actual.png` and `<artifact_dir>/<name>.diff.png` into gitignored `build/golden_diffs/` (never polluting `test/golden/`).
  - Baseline updates occur **only** when `--update-golden` is in `ARGS` or `ENV["STRATA_UPDATE_GOLDENS"] == "1"` (and per `REVIEW.md:7`, goldens are always regenerated after rebase, never hand-merged).
  - Keep `test/visual_regression.jl` and `test/golden/primitives_v1.txt` untouched and running!
  - Exclude OpenGL baselines from this gate (driver/MSAA variance across GPUs/llvmpipe; GL continues to be covered by `e2e-ui` and `visual-check`).

### 2.4 12 Per-Widget Golden Scenes (`test/widget_golden_regression.jl` — PR F3b)
Each scene uses a fixed `dt = 0.016f0`, 2 warmup frames + fixed frame index (zero wall-clock calls), `empty_sdf_atlas()`, and checks **both** golden PNG match and `fb_seq.pixels == fb_tiled.pixels` (CPU vs Tiled CPU exact parity):

1. `test/golden/widgets/buttons_toggles.png` (`360×220`): `ui_button!`, `ui_icon_button!`, `ui_checkbox!`, `ui_toggle!`, `ui_radio_group!`, `ui_segmented!`, `begin_disabled!`
2. `test/golden/widgets/sliders_knobs_spinbox.png` (`400×240`): `ui_slider!`, `ui_range_slider!`, `ui_knob!`, `ui_spinbox!`, `ui_progress!`, `ui_led!`
3. `test/golden/widgets/inputs_dropdowns.png` (`400×240`): `ui_text_input!` (with selection & caret), `ui_dropdown!`, `ui_combobox!`, `ui_date_picker!`
4. `test/golden/widgets/layout_containers.png` (`400×240`): `begin_panel!`, `begin_hstack!`, `begin_vstack!`, `begin_grid!`, `begin_form!`, `begin_wrap!`, `begin_split!`, `ui_separator!`
5. `test/golden/widgets/tabs_menus_chrome.png` (`440×220`): `begin_menu_bar!`, `ui_tab_bar!`, `ui_breadcrumbs!`, `ui_badge!`, `ui_spinner!`, `begin_status_bar!`
6. `test/golden/widgets/table_v2.png` (`440×260`): `begin_table!` / `table_row!` / `end_table!` with multi-select, header, and ellipsis
7. `test/golden/widgets/tree_scroll.png` (`400×240`): `begin_tree_node!` / `ui_tree_leaf!`, `begin_scroll!` (2D scrollbars), `begin_section!`
8. `test/golden/widgets/plot_v4_modes.png` (`480×300`): `ui_plot!` (`PLOT_LINE` + `y_err`, `PLOT_BAR`, `PLOT_SCATTER`, `log_y`, legend)
9. `test/golden/widgets/gauges_heatmap.png` (`440×240`): `ui_gauge!` (`STATUS_OK`/`WARN`/`FAULT`) + `ui_heatmap!` (`CMAP_VIRIDIS`)
10. `test/golden/widgets/color_picker_markdown.png` (`440×240`): `ui_color_picker!` + `ui_markdown!` + `ui_text_wrapped!`
11. `test/golden/widgets/code_editor.png` (`440×240`): `ui_code_editor!` (`SYNTAX_JULIA`, line numbers, selection)
12. `test/golden/widgets/overlays_themes.png` (`440×260`): `begin_modal!`, `begin_popover!`, `ui_toasts!`, and `light_theme()` / `high_contrast_theme()` inset

Add `./run.sh update-golden-widgets` (and `run.ps1` equivalent) for one-command regeneration, and upload `build/golden_diffs/` in `.github/workflows/ci.yml` (and `cross-platform.yml`) on `if: failure()`.

---

## 3. Risks & Unknowns

| Risk / Unknown | Impact | Mitigation / Status |
|---|---|---|
| **Cross-platform `Float32` rounding in CPU rasterizer** | Low on x86_64 Linux/Windows; keeps `channel_tol` / `max_diff_frac` parameters platform-neutral on `compare_pixels` if any future architecture differs by ±1 LSB. | Keep `tol = 0` default on Linux and Windows x86_64; per-platform tolerance override is cheap if ever needed. |
| **Golden churn on theme/widget tweaks** | Frequent baseline updates when styling changes. | Per-widget split isolates diffs to 1–2 PNGs; `./run.sh update-golden-widgets` regenerates all 12 in <2 s. |
| **Tier-1 `empty_sdf_atlas()` blindness to SDF text bugs** | 5×7 bitmap text cannot catch FreeType SDF glyph overlap/clipping regressions. | Mitigated by existing `visual-check` + optional Tier-2 PR F3c (vendored TTF font). |

---

## 4. Test Plan & Mutant Killers

Create **`test/test_golden_harness.jl`** (added to `_RUNTEST_FILES_PART1`/`_RUNTEST_FILES_PART2` in `test/runtests.jl` and `_O7_EXPECTED_RUNTEST_FILES` in `test/test_ci_sharding.jl` from landed PR `#32`, `cc357e8`):

| ID | Mutant | Exact Killing Assertion |
|---|---|---|
| `GH-M1` | `compare_pixels` ignores Red/Green/Blue/Alpha channel diff | 4 separate single-pixel tests differing by `1` in `R`, `G`, `B`, and `A` independently -> each must return `ok == false` with `diff_pixels == 1` |
| `GH-M2` | `channel_tol` off-by-one (`>=` vs `>`) | Channel diff `== channel_tol` passes; diff `== channel_tol + 1` fails |
| `GH-M3` | `max_diff_frac` off-by-one or integer division truncation | `1/100` differing pixels passes `max_diff_frac = 0.01`, fails `0.009` |
| `GH-M4` | `size_mismatch` not checked before indexing | `3×2` vs `2×3` returns `(false, stats)` with `stats.size_mismatch == true` (no `BoundsError`) |
| `GH-M5` | `build_diff_image` leaves matching pixels un-dimmed or swaps match/diff colors | Matching pixel becomes dimmed gray (`r==g==b < 128`); differing pixel becomes bright magenta/red (`r==255, g==0`) |
| `GH-M6` | Compact DEFLATE PNG writer corrupts Adler-32, CRC32, or RLE match length | Round-trip `write_compact_png` -> `Strata.load_png` across solid (RLE >= 258 B), checkerboard, gradient, and random noise buffers asserting `tex.pixels == src` |
| `GH-M7` | Failure path skips writing `.actual.png` / `.diff.png`, or normal run overwrites baseline | Mismatch writes both files in `mktempdir()` and leaves baseline byte-identical; `--update-golden` writes updated baseline |

`test/widget_golden_regression.jl` additionally asserts `fb_seq.pixels == fb_tiled.pixels` and `@allocated == 0` steady-state rendering on widget scenes.

---

## 5. Windows, `--trim=safe`, Core CRAP, and Docs/CHANGELOG Impact

- **Zero `src/` changes:** Zero `--trim=safe` risk, zero Core CRAP impact (`CORE_FILES` untouched), zero Clean Architecture risk.
- **Windows / Linux:** Pure-Julia PNG codec + CPU rasterizer works identically across Linux (`ci.yml`) and Windows (`cross-platform.yml`), with `build/golden_diffs/` uploaded on failure.
- **Docs:** Document `test/widget_golden_regression.jl`, `./run.sh update-golden-widgets`, and `build/golden_diffs/` in `docs/src/dev/invariants_and_testing.md`.
- **`CHANGELOG.md`:** **Do NOT touch `CHANGELOG.md`** (internal test infrastructure is not user-facing).
