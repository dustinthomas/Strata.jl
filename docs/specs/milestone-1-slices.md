# Milestone 1 Tracer-Bullet Vertical Slice DAG (`StaticGfx` → `Strata`)

- **Spec:** [`docs/specs/milestone-1-core-gui.md`](./milestone-1-core-gui.md)
- **Rule:** Every slice cuts end-to-end across affected layers, lands with unit + invariant tests, and keeps `./run.sh test`, `./run.sh app`, `./run.sh trim`, and `./run.sh crap` green. Horizontal layer-by-layer slices are banned.

```mermaid
flowchart LR
    S1["M1-S1: Pure Core Split + Mutate/CRAP Hardening"] --> S2["M1-S2: Flat 2-Pass Layout + WidgetState + Button/Panel"]
    S2 --> S3["M1-S3: Unified SDL Events + Focus Ring + TextInput"]
    S3 --> S4["M1-S4: ScrollArea + 10k Virtual List + SplitPane (Lane A)"]
    S3 --> S5["M1-S5: OverlayQueue + Dropdown + TabBar + Form Controls (Lane B)"]
    S4 --> S6["M1-S6: Desktop Idle Wait + Dashboard Showcase + ADR-0002 + Gate"]
    S5 --> S6
    S6 --> S7["M1-S7: Atomic Rename StaticGfx -> Strata"]
```

---

## `M1-S1`: Pure Core Split & Quality Hardening *(Tracer Bullet)*

- **Vertical Goal:** Split pure `SDFFontAtlas` data & zero-alloc text helpers out of FreeType FFI into Core (`src/font_atlas.jl`), harden `hit_test` boundary tests (`>= 85%` mutation score) and `SizedBox` coverage (`Core CRAP < 30`), and tighten the Dependency Rule audit.
- **Pre-Agreed Public Seam:** `SDFFontAtlas`, `empty_sdf_atlas()`, `glyph_metric`, `measure_text_width`, `draw_sdf_text!`, `draw_sdf_int!`, `draw_sdf_fixed2!` exported identically from `StaticGfx`.
- **Depends On:** None (`Parallel Lane: Main`)
- **File Ownership:** `src/font_atlas.jl` (new), `src/ttf_atlas.jl`, `src/StaticGfx.jl`, `test/runtests.jl`, `AGENTS.md`, `docs/src/dev/invariants_and_testing.md`
- **Verification Oracle:**
  - `./run.sh test` (exit `0`)
  - `./run.sh app` (exit `0`)
  - `./run.sh trim` (exit `0`)
  - `./run.sh crap` (exit `0`, Core max CRAP `< 30`)
  - `./run.sh mutate src/drawlist.jl --func=hit_test --min-score=85` (exit `0`)

---

## `M1-S2`: Flat 2-Pass Layout Engine + `WidgetID` State Store + `Button`/`Panel` *(Tracer Bullet)*

- **Vertical Goal:** Replace `Tuple`-parametric `src/layout.jl` with the flat 2-pass `LayoutBuffer` engine, open-addressed `WidgetStateStore`, `Theme`, `begin_frame!`/`end_frame!`, `begin_hstack!`/`begin_vstack!`/`begin_zstack!`/`begin_panel!`, `ui_label!`, and `ui_button!`, wired live end-to-end in Scene 4 across CPU, Tiled CPU, and OpenGL 3.3 Core.
- **Pre-Agreed Public Seam:** `UIContext`, `WidgetID`, `widget_id`, `Theme`, `begin_frame!`, `end_frame!`, `begin_hstack!`, `begin_vstack!`, `begin_zstack!`, `begin_panel!`, `end_container!`, `ui_label!`, `ui_button!`.
- **Depends On:** `M1-S1` (`Parallel Lane: Main`)
- **File Ownership:** `src/ui_state.jl` (new), `src/layout_engine.jl` (new), `src/ui_containers.jl` (new), `src/layout.jl` (removed), `src/StaticGfx.jl`, `src/demo_scenes.jl`, `test/runtests.jl`, `scripts/precompile_workload.jl`
- **Verification Oracle:**
  - `./run.sh test` (exit `0`, `@allocated == 0` + `code_typed` zero dynamic dispatch on `end_frame!` / `ui_button!`)
  - `./run.sh app` (exit `0`)
  - `./run.sh trim` (exit `0`)
  - `./run.sh crap` (exit `0`, Core CRAP `<= 30`)

---

## `M1-S3`: Unified SDL Event Decoder, Focus Ring, & Zero-Alloc `TextInput`

- **Vertical Goal:** Extract shared SDL2 event decoding out of `sdl.jl` and `gl_backend.jl` (eliminating both `CRAP = 240.0` hotspots), add `SDL_TEXTINPUT`, `SDL_MOUSEWHEEL`, modifier keys, and clipboard helpers, implement `FocusState` (`Tab`/`Shift+Tab`/`Enter`/`Space`), and wire `TextBuffer` + `ui_text_input!` live in Scene 4.
- **Pre-Agreed Public Seam:** `InputFrame`, `FocusState`, `TextBuffer`, `is_focused`, `request_focus!`, `ui_text_input!`, shared `sdl_poll_events_into!` helper.
- **Depends On:** `M1-S2` (`Parallel Lane: Main`)
- **File Ownership:** `src/sdl_events.jl` (new), `src/sdl.jl`, `src/gl_backend.jl`, `src/ui_state.jl`, `src/ui_widgets.jl` (new), `src/demo_scenes.jl`, `test/runtests.jl`
- **Verification Oracle:**
  - C `offsetof` check confirming `SDL_TextInputEvent`, `SDL_MouseWheelEvent`, and `SDL_Keysym.mod` offsets on Linux x86_64
  - `./run.sh test` (exit `0`, including `TextBuffer` edit/selection/UTF-8 & focus-ring tests at `0 B`)
  - `./run.sh app` & `./run.sh trim` & `./run.sh crap` (exit `0`)
  - `./run.sh mutate src/ui_widgets.jl --func=text_buffer --min-score=80` (exit `0`)

---

## `M1-S4`: `ScrollArea`, 10k-Row Virtual List, & Draggable `SplitPane` *(Lane A)*

- **Vertical Goal:** Add clipped `begin_scroll!`/`end_scroll!` (wheel + thumb drag), `scroll_visible_range` driving a 10,000-row virtual list at `0 B/frame`, and horizontal/vertical draggable `begin_split!`/`split_second!`/`end_split!`, all live in Scene 4.
- **Pre-Agreed Public Seam:** `begin_scroll!`, `end_scroll!`, `scroll_visible_range`, `begin_split!`, `split_second!`, `end_split!`.
- **Depends On:** `M1-S3` (`Parallel Lane: A`, file-disjoint from `M1-S5` except wiring `demo_scenes.jl` at merge)
- **File Ownership:** `src/ui_containers.jl`, `test/scroll_split_tests.jl` (included by `test/runtests.jl`), Scene 4 left/bottom split pane
- **Verification Oracle:**
  - `./run.sh test` (exit `0`, 10k-row virtual list `@allocated == 0` and `< 0.25 ms`)
  - `./run.sh app` & `./run.sh trim` & `./run.sh crap` (exit `0`)

---

## `M1-S5`: `OverlayQueue` Z-Layers, `Dropdown`, `TabBar`, `Slider`, `Checkbox`, `Toggle` *(Lane B)*

- **Vertical Goal:** Add `OverlayQueue` (`Z_BASE`, `Z_POPUP`, `Z_MODAL`) with reverse-Z pointer hit testing so `ui_dropdown!` menus escape clipped parents, plus `ui_tab_bar!`, `ui_slider!`, `ui_checkbox!`, and `ui_toggle!`, all live in Scene 4.
- **Pre-Agreed Public Seam:** `OverlayQueue`, `ui_dropdown!`, `ui_tab_bar!`, `ui_slider!`, `ui_checkbox!`, `ui_toggle!`.
- **Depends On:** `M1-S3` (`Parallel Lane: B`, file-disjoint from `M1-S4` except wiring `demo_scenes.jl` at merge)
- **File Ownership:** `src/ui_overlays.jl` (new), `src/ui_widgets.jl`, `test/overlay_widgets_tests.jl` (included by `test/runtests.jl`), Scene 4 controls tab
- **Verification Oracle:**
  - `./run.sh test` (exit `0`, dropdown-inside-clipped-rect hit/draw test + `0 B` allocs)
  - `./run.sh app` & `./run.sh trim` & `./run.sh crap` (exit `0`)

---

## `M1-S6`: Event-Driven Desktop Idle Mode, Dashboard Showcase, `ADR-0002`, & M1 Release Gate

- **Vertical Goal:** Add `sdl_wait_or_poll_events!` (`--idle-wait` flag in `examples/demo.jl`), unify Scene 4 into an interactive Engineering Dashboard showcasing every Milestone 1 widget/container, lock `docs/adr/0002-flat-layout-retained-widget-state.md`, sync `README.md` / `AGENTS.md`, and pass the full Test Gauntlet + independent review.
- **Pre-Agreed Public Seam:** `sdl_wait_or_poll_events!`, `--idle-wait` CLI flag, Scene 4 unified showcase.
- **Depends On:** `M1-S4`, `M1-S5` (`Parallel Lane: Main`)
- **File Ownership:** `src/sdl_events.jl`, `examples/demo.jl`, `src/demo_scenes.jl`, `docs/adr/0002-flat-layout-retained-widget-state.md`, `README.md`, `AGENTS.md`, `test/visual_regression.jl`
- **Verification Oracle:**
  - `./run.sh test` & `./run.sh app` & `./run.sh trim` & `./run.sh crap` & `./run.sh bench-backends` (all exit `0`)
  - Headless GL smoke test (`--backend=gl --scene=4 --frames=20`, exit `0`, `max_frame_alloc_bytes=0`)
  - Independent review approved

---

## `M1-S7`: Dedicated Post-M1 Rename (`StaticGfx` → `Strata`)

- **Vertical Goal:** Atomically rename module, `Project.toml`, `src/Strata.jl`, `build/strata_demo`, `AGENTS.md`, `README.md`, tests, and CI references from `StaticGfx` to `Strata` once `M1-S6` is `APPROVED`.
- **Pre-Agreed Public Seam:** `using Strata` + `./build/strata_demo`.
- **Depends On:** `M1-S6` (`Parallel Lane: Main`)
- **File Ownership:** `Project.toml`, `src/`, `test/`, `scripts/`, `examples/`, `run.sh`, `AGENTS.md`, `README.md`, `.github/workflows/ci.yml`
- **Verification Oracle:**
  - `rg -n 'StaticGfx' src/ test/ examples/ scripts/ run.sh Project.toml` returns 0 stale code matches
  - `./run.sh test` & `./run.sh app` & `./run.sh trim` & `./run.sh crap` (all exit `0`) + independent review approved
