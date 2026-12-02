# ADR-0002: Flat 2-Pass Immediate-Mode Layout, Retained `WidgetID` State Store, & `OverlayQueue`

- **Status:** Accepted
- **Date:** 2026-11-22
- **Scope:** Milestone 1 Core GUI Architecture (`src/font_atlas.jl`, `src/ui_state.jl`, `src/ui_overlays.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_widgets.jl`, `src/sdl_events.jl`)

## Context

`ADR-0001` locked `isbits` primitives, a flat `DrawList`, and `juliac --experimental --trim=safe` AOT compilation, but used a `Tuple`-parametric layout prototype (`src/layout.jl`). That prototype could not scale to 50+ widget desktop screens, conditional UI branches, runtime-variable virtualized lists, keyboard focus rings, text editing, or floating popups escaping clipped scroll containers.

## Decision

1. **Flat 2-Pass Immediate-Mode Layout Engine (`LayoutBuffer` / `LayoutNode`)**:
   - Replace `Tuple`-parametric layout trees with a pre-allocated flat `Vector{LayoutNode}` arena (`isbits` nodes) resolved in two linear passes (`resolve_layout!`: bottom-up intrinsic sizing, top-down rectangle placement) and emitted iteratively with a hierarchical clip stack (`emit_layout!`).
   - Plain Julia `if`/`for` control flow works naturally with `0 B/frame` steady-state allocations and zero dynamic dispatch.
2. **Retained Open-Addressed `WidgetStateStore` (`WidgetID` FNV-1a)**:
   - Key persistent UI state (`last_rect`, `scroll_y`, `content_h`, `drag_offset`, `split_ratio`, open/drag flags) by scoped 64-bit FNV-1a `WidgetID` (`push_id!`/`pop_id!`) in a power-of-two open-addressed `Vector{WidgetEntry}` table.
3. **Pure Core Split & `OverlayQueue`**:
   - Decouple pure `SDFFontAtlas` data and zero-alloc text helpers (`src/font_atlas.jl`) from FreeType FFI (`src/ttf_atlas.jl`).
   - Defer floating layers (`Z_BASE`, `Z_POPUP`, `Z_MODAL`) in `OverlayQueue` (`src/ui_overlays.jl`), drawing them after base layout with clip reset and hit-testing in reverse Z-order so `ui_dropdown!` menus escape `ScrollArea` scissor clips.
4. **Unified SDL2 Event Decoder & Desktop Idle Wait**:
   - Consolidate 56-byte SDL2 event decoding, text input, mouse wheel, clipboard, and `SDL_WaitEventTimeout` (`sdl_wait_or_poll_events_into!`) into `src/sdl_events.jl`, shared by both `SDLWindow` and `GLBackend` (`--idle-wait`).

## Invariants & Verified Baselines

- **Zero runtime dependencies** in `Project.toml`.
- **Clean Architecture Dependency Rule** mechanically enforced in `test/runtests.jl` across all Core files (`types.jl`, `font.jl`, `font_atlas.jl`, `drawlist.jl`, `widgets.jl`, `ui_state.jl`, `ui_overlays.jl`, `layout_engine.jl`, `ui_containers.jl`, `ui_widgets.jl`).
- **Zero steady-state allocations** (`@allocated == 0` / `max_frame_alloc_bytes=0`) across CPU, Tiled CPU, OpenGL 3.3 Core, and `--trim=safe` native binary, including 10,000-row virtualized `ScrollArea` lists (`< 0.25 ms`).
- **Zero dynamic dispatch** (`code_typed`) on layout, containers, widgets, and SDL event wait/poll paths.
- **Code quality:** Core `CRAP <= 30.0` (`0` hotspots) enforced via `./run.sh crap`.
