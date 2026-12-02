# Milestone 5 Tracer-Bullet Vertical Slice DAG (`StaticGfx`)

- **Spec:** [`docs/specs/milestone-5-controls-typography-canvas.md`](./milestone-5-controls-typography-canvas.md)
- **Rule:** Every slice cuts end-to-end across affected layers, lands with unit + invariant tests, and keeps `./run.sh test`, `./run.sh app`, `./run.sh trim`, and `./run.sh crap` green.

```mermaid
flowchart LR
    S1["M5-S1: Engineering Unicode & Bold SDF Typography (Lane A)"] --> S3["M5-S3: Pure-Core Vector Icons + Controls-Safe ui_spinbox!"]
    S2["M5-S2: First-Class ui_canvas! + 2-Stage Flush & ParticleLife Retrofit (Lane B)"] --> S5["M5-S5: Flagship Vacuum & Thermal P&ID Process HMI + ADR-0006 & Gate"]
    S1 --> S4["M5-S4: Instrumentation Widgets (ui_gauge!, ui_led!, ui_segmented!)"]
    S3 --> S4
    S4 --> S5
```

---

## `M5-S1`: Engineering Unicode & Bold SDF Typography *(Lane A)*

- **Vertical Goal:** Expand `SDFFontAtlas` from `1..96` ASCII per slot to `1..144` (`1..96` ASCII + `97..144` curated engineering symbols: `° ± μ Ω Δ π σ α β γ λ θ φ ω ² ³ × ÷ ≤ ≥ ≈ ≠ ∞ → ← ↑ ↓ ↔ • — – … ✓ ✕`) across three `FontSlot`s (`FONT_REGULAR`, `FONT_MONO`, `FONT_BOLD`), stored in `DrawCommand._pad1` (`DrawCommand` stays `36` bytes `isbits`), with `SGF2` disk cache and pixel parity across CPU, Tiled CPU, and OpenGL 3.3 Core.
- **Pre-Agreed Public Seam:** `FontSlot` (`FONT_REGULAR`, `FONT_MONO`, `FONT_BOLD`), `default_system_bold_font_path()`, `load_sdf_font(...; bold_path, atlas_size = 2048)`, `bold::Bool = false` keyword on `measure_text_width`, `draw_sdf_text!`, `ui_label!`.
- **Depends On:** None (`Parallel Lane: A`, file-disjoint from `M5-S2` except `src/ui_widgets.jl` & `test/runtests.jl`)
- **File Ownership:** `src/types.jl`, `src/font_atlas.jl`, `src/drawlist.jl`, `src/ttf_atlas.jl`, `src/rasterizer.jl`, `src/tiled_rasterizer.jl`, `src/gl_backend.jl`, `src/ui_widgets.jl`, `test/test_typography.jl` (new), `test/runtests.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_typography.jl` (exit `0`, O(1) UTF-8 decoding `0 B` alloc, Regular/Bold/Mono advance widths, `SGF2` cache round-trip)
  - `./run.sh test && ./run.sh app && ./run.sh trim && ./run.sh crap` (all exit `0`, Core CRAP `<= 30`)

---

## `M5-S2`: First-Class `ui_canvas!` + 2-Stage Frame Flush & `ParticleLife` Retrofit *(Lane B)*

- **Vertical Goal:** Introduce `ui_canvas!`, `end_base!`, `begin_canvas!`, `end_canvas!`, and `end_overlays!` so custom 2D canvases clip cleanly to their laid-out `Rect` inside `Z_BASE` (strictly *under* `Z_POPUP` context menus/tooltips and `Z_MODAL` dialogs, with overlay pointer-capture isolation), while keeping `end_frame!(ui, list)` unchanged. Retrofit `ParticleLife` (`examples/particle_life/plife_app.jl`) onto `ui_canvas!` for both the particle arena and clickable force matrix.
- **Pre-Agreed Public Seam:** `ui_canvas!`, `end_base!`, `begin_canvas!`, `end_canvas!`, `end_overlays!`, `end_frame!`.
- **Depends On:** None (`Parallel Lane: B`, file-disjoint from `M5-S1` except `src/ui_widgets.jl` & `test/runtests.jl`)
- **File Ownership:** `src/layout_engine.jl`, `src/ui_widgets.jl`, `src/StaticGfx.jl`, `examples/particle_life/plife_app.jl`, `test/test_canvas.jl` (new), `test/test_plife_example.jl`, `test/runtests.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_canvas.jl && julia -t 4 --startup-file=no --project=. test/test_plife_example.jl` (exit `0`, Z-order & overlay hit-isolation proofs, `0 B/frame`)
  - `./run.sh plife-trim && ./run.sh test && ./run.sh crap` (all exit `0`, `max_frame_alloc_bytes=0`, `sim_steps_delta=22`, `particles_moved=1`)

---

## `M5-S3`: Pure-Core Vector Icons + Controls-Safe `ui_spinbox!`

- **Vertical Goal:** Add pure-Core geometric vector icons (`IconKind` enum rendered via `DrawList` primitives, zero external assets, `0 B/frame`) and precision `ui_spinbox!` (`SpinBoxState` with controls-safe explicit commit `live = false` default, opt-in `live = true`, `↑/↓` steppers, focused scroll-wheel with `Shift`=10× / `Ctrl`=0.1×, scientific notation, and Unicode unit suffixes).
- **Pre-Agreed Public Seam:** `IconKind`, `draw_icon!`, `ui_icon!`, `ui_icon_button!`, `SpinBoxState`, `ui_spinbox!`.
- **Depends On:** `M5-S1` (`Parallel Lane: Main`)
- **File Ownership:** `src/ui_icons.jl` (new), `src/ui_controls.jl` (new), `src/StaticGfx.jl`, `test/test_controls.jl` (new), `test/runtests.jl`, `scripts/crap_score.jl`, `AGENTS.md`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_controls.jl` (exit `0`, all `IconKind` variants, `live = false`/`true` commit/revert, scroll modifiers, scientific parsing, `@allocated == 0`, `code_typed`)
  - `./run.sh test && ./run.sh crap` (all exit `0`, Core CRAP `<= 30`, Dependency Rule)

---

## `M5-S4`: Instrumentation Widgets (`ui_gauge!`, `ui_led!`, `ui_segmented!`)

- **Vertical Goal:** Implement radial arc gauge `ui_gauge!` (`GaugeConfig` with green/amber/red threshold zones, needle, and Bold/Mono value+units readout), multi-state LED/interlock annunciator `ui_led!` (`AnnunciatorState`: `STATUS_OFF`, `STATUS_OK`, `STATUS_WARN`, `STATUS_FAULT`, `STATUS_LOCKED`), and `ui_segmented!` mode selector (`0 B/frame`), showcased in Demo Scene 4.
- **Pre-Agreed Public Seam:** `GaugeConfig`, `ui_gauge!`, `AnnunciatorState`, `ui_led!`, `ui_segmented!`.
- **Depends On:** `M5-S1`, `M5-S3` (`Parallel Lane: Main`)
- **File Ownership:** `src/ui_controls.jl`, `src/StaticGfx.jl`, `src/demo_scenes.jl`, `test/test_controls.jl`, `test/visual_regression.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_controls.jl` (exit `0`, `@allocated == 0`, `code_typed`)
  - `./run.sh test && ./run.sh app && ./run.sh crap` (all exit `0`, `13/13`+ golden visual regression, `0 B/frame`, Core CRAP `<= 30`)

---

## `M5-S5`: Flagship Vacuum & Thermal P&ID Process HMI + `ADR-0006` & Gate

- **Vertical Goal:** Build `examples/process_hmi.jl` (`./run.sh hmi`, `./run.sh hmi-trim`) demonstrating an interactive Vacuum & Thermal P&ID schematic inside `ui_canvas!` (chamber, turbo & roughing pumps, clickable interlocked valves), live `ui_gauge!`s, `ui_led!` interlocks, `ui_spinbox!` setpoints, `ui_segmented!` mode control, `ui_icon_button!` toolbar, and `ui_plot!` at `0 B/frame` under `juliac --trim=safe`; author `ADR-0006`, sync `docs/ONTOLOGY.md` / `README.md` / `AGENTS.md` / `.agents/rules/test-map.md` / `.github/workflows/ci.yml`, and pass full Test Gauntlet + independent `validator`.
- **Pre-Agreed Public Seam:** `ProcessHMIAppState`, `step_hmi!`, `build_hmi_frame!`, `./run.sh hmi`, `./run.sh hmi-trim`.
- **Depends On:** `M5-S2`, `M5-S4` (`Parallel Lane: Main`)
- **File Ownership:** `examples/process_hmi.jl` (new), `examples/process_hmi/hmi_app.jl` (new), `scripts/build_hmi_trimmed.jl` (new), `test/test_hmi_example.jl` (new), `run.sh`, `docs/adr/0006-controls-typography-canvas.md` (new), `docs/ONTOLOGY.md`, `README.md`, `AGENTS.md`, `.agents/rules/test-map.md`, `.github/workflows/ci.yml`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_hmi_example.jl` (exit `0`, interlocks, valve toggle, setpoint commit, `0 B/frame`)
  - `./run.sh hmi-trim && ./run.sh test && ./run.sh app && ./run.sh trim && ./run.sh crap` (all exit `0`, `max_frame_alloc_bytes=0`, `sim_steps_delta >= 20`)
  - Independent `validator` subagent returns `APPROVED`
