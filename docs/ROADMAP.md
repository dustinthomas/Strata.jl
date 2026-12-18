# Strata Qt-Parity & Cross-Platform Roadmap

- **Current Baseline:** `v0.2.0` (`master`, `Core CRAP <= 30.0`, `0 B/frame`, `--trim=safe` standalone apps including `./run.sh gallery`)
- **Goal:** Bring Strata to **Qt Widgets / Qt Creator-grade** desktop ergonomics, visual asset completeness, `ShmBridge v2` dual-process power, dynamic Unicode text, and cross-platform packaging — while preserving `Project.toml` JLL-only runtime dependencies (`SDL2_jll` and `FreeType2_jll`), `sizeof(DrawCommand) == 36`, `0 B/frame` steady-state allocations, `code_typed` static dispatch, and Clean Architecture boundaries.

---

## Roadmap Overview

**Next work** — [Visual polish and scientific visualization](specs/polish-and-science.md) sequences the Orbital R3 comparison, reusable UI improvements and a later scalar field API review.

**Proposed follow-up after 1.2** — [Orbital visual parity](specs/orbital-parity.md) starts with the native fleet manifest and uses the widget gallery to evaluate reusable improvements to styling, motion, type, vector drawing and GPU surfaces. The [scientific visualization plan](specs/scientific-fields.md) tests the rendering approach on large simulation grids before a public API decision.

| Milestone | Theme | Vertical Slices | Specification & DAG |
| :--- | :--- | :--- | :--- |
| **Milestone 12** | **Qt-Grade Ergonomics, Assets, Table v2, Dialogs & `ShmBridge v2`** | `M12-S1` .. `M12-S7` | [PRD](specs/milestone-12-qt-ergonomics-assets-shm-v2.md) · [Slice DAG](specs/milestone-12-slices.md) |
| **Milestone 13** | **Dynamic Unicode Glyph Paging, Fractional HiDPI, macOS/Windows CI & App Packaging** | `M13-S1` .. `M13-S4` | [PRD](specs/milestone-13-crossplatform-unicode-packaging.md) · [Slice DAG](specs/milestone-13-slices.md) |

---

## Milestone 12 Summary: Qt-Grade Ergonomics, Assets & `ShmBridge v2`

1. **`M12-S1` — Pro Text Editing & In-Editor `Ctrl+F`/`Ctrl+H` Find/Replace:** Click-to-place cursor, mouse drag-selection, double-click word / triple-click line selection, `Ctrl+Left/Right/Backspace/Delete` word ops, right-click `Cut / Copy / Paste / Select All` menu, and a built-in `Ctrl+F` / `Ctrl+H` Find & Replace overlay inside `ui_code_editor!`.
2. **`M12-S2` — Smooth Scrolling, Widget Drag-and-Drop & Native Window Ergonomics:** Inertial wheel scrolling (`ui_needs_redraw`), internal `begin_drag_source!` / `begin_drop_target!` payload transfer, persisted window geometry + min/max size bounds, `SDL_SetWindowIcon`, OS dark/light theme query, and `ui_alert_box`.
3. **`M12-S3` — Zero-Dep `load_png`, 64+ Vector Icons & `ui_markdown!`:** Pure-Julia RFC 1951 inflate + PNG decoder (`load_png` → `Texture2D`), 40+ new vector icons in `ui_icons.jl`, and zero-alloc `ui_markdown!` rich text viewer.
4. **`M12-S4` — Everyday Qt Widgets & Standard Dialogs:** `begin_wrap!` (`FlowLayout`), closable/reorderable `ui_tab_bar!`, `ui_spinner!`, `ui_breadcrumbs!`, `ui_confirm_dialog!`, `ui_input_dialog!`, `ui_date_picker!`, and `SplitPane` double-click reset.
5. **`M12-S5` — Qt-Grade `begin_table! / table_row! / end_table!` v2:** `Shift+Click` / `Ctrl+Click` multi-row selection, automatic cell `…` ellipsis + hover tooltip, column visibility toggle menu, and double-click inline cell editing.
6. **`M12-S6` — `ShmBridge v2`:** Backward-compatible structured table/property channels over `/dev/shm`, typed async RPC with progress & cancellation, worker crash auto-restart + `stdout`/`stderr` capture into `LogRing`, and `./run.sh shm-sysimage` Model 2 fast worker boot.
7. **`M12-S7` — Gallery/Showcase Upgrades, User Manual & Release Prep:** `e2e-ui` coverage for all M12 workflows, `gallery-trim` in CI, updated User Manual guides (`layout_and_widgets.md`, `plots_and_data.md`, `aot_and_shm_bridge.md`), `ADR-0013`, docs/assets rebuild, and independent review.

---

## Milestone 13 Summary: Dynamic Unicode, Multi-Monitor HiDPI, Cross-Platform CI & Packaging

1. **`M13-S1` — Dynamic On-Demand UTF-8 SDF Glyph Cache:** LRU glyph page eviction in `SDFFontAtlas` (`0 B/frame` cache hits) lifting the fixed 144-glyph limit for full Unicode Latin, Greek, math, and box-drawing coverage.
2. **`M13-S2` — Multi-Monitor Fractional HiDPI Scaling:** Dynamic DPI tracking (`SDL_WINDOWEVENT_DISPLAY_CHANGED`) and per-window fractional scale synchronization.
3. **`M13-S3` — Real `macos-latest` & `windows-latest` CI Matrix:** Automated GitHub Actions verification of SDL2, FreeType, OpenGL 3.3 Core, `IOPollEndpoint` (Winsock2/kqueue), `ShmBridge`, and `--trim=safe` across Linux, macOS, and Windows.
4. **`M13-S4` — Portable App Packaging & Release Automation:** `./run.sh package <app>` bundling standalone binaries + runtime libs, `.github/workflows/release.yml`, `README.md` hero showcase + fresh benchmarks, and `ADR-0014`.

---

## Locked Architectural Defaults

- **Pure-Julia `load_png`:** Implemented with pure-Julia RFC 1951 inflate + PNG filter reconstruction (zero `libz` FFI, no extra `Project.toml` deps, `--trim=safe`).
- **Backward-Compatible `ShmBridge v2`:** Additive SHM protocol slots so all existing Milestone 9 `ShmWorkbench` binaries and tests stay 100% compatible.
- **Hard Invariants:** Every slice must preserve `Project.toml` JLL-only runtime dependencies (`SDL2_jll` and `FreeType2_jll`), `sizeof(DrawCommand) == 36`, `@allocated == 0` steady-state frame rendering, `code_typed` zero dynamic dispatch, Clean Architecture Dependency Rule, and Core `CRAP <= 30.0`.

---

## Exit checks (Milestones 12 and 13)

Execute Milestones 12 and 13 according to this roadmap and
`docs/specs/milestone-12-qt-ergonomics-assets-shm-v2.md`,
`docs/specs/milestone-12-slices.md`,
`docs/specs/milestone-13-crossplatform-unicode-packaging.md`, and
`docs/specs/milestone-13-slices.md` (slices `M12-S1` through `M12-S7`, then `M13-S1` through `M13-S4`).
Do not tag or publish a release to GitHub.

1. Work slice-by-slice in DAG order (`M12-S1` through `M12-S7`, then `M13-S1` through `M13-S4`). Write tests first and run each slice's Verification Oracle before advancing.
2. Keep every Core method at `CRAP <= 30.0` (`CC <= 12`, `./run.sh crap`), `sizeof(DrawCommand) == 36`, `Project.toml` limited to `SDL2_jll` + `FreeType2_jll` runtime binaries (no other package deps, zero-JLL trimmed binaries), the Clean Architecture dependency rule green, `0 B/frame` steady-state allocations (`@allocated == 0`), and `code_typed` zero dynamic dispatch.
3. Inspect regenerated PNGs after `M12-S7` and `M13-S4` for crisp rendering and no text overlap or clipping across the gallery and example apps.
4. Commit per milestone. Do not stage `build/`.

The milestone is done when every command below exits 0 and an independent review approves the result:

- `./run.sh test`
- `./run.sh app`
- `./run.sh e2e-ui`
- `./run.sh visual-check`
- `./run.sh crap` (`Core hotspots(>30.0)=0`)
- `./run.sh docs-assets && ./run.sh docs`
- `./run.sh trim && ./run.sh gallery-trim && ./run.sh showcase-trim && ./run.sh rga-trim && ./run.sh vacuum-trim && ./run.sh vtools-trim && ./run.sh plife-trim && ./run.sh hmi-trim && ./run.sh studio-trim && ./run.sh shm-lab-trim`
