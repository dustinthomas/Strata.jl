# ADR-0018: Scroll-Blit Hint Command (`CMD_SCROLL_HINT`)

- **Status:** Accepted
- **Date:** 2026-12-11
- **Scope:** Core (`src/types.jl`, `src/drawlist.jl`, `src/layout_engine.jl`, `src/Strata.jl`), Adapters (`src/layer_cache.jl`, `src/tiled_rasterizer.jl`, `src/gl_backend.jl`), Tests (`test/test_layer_cache.jl`)
- **Tracking issue:** [#80](https://github.com/dustinthomas/Strata.jl/issues/80)
- **Predecessors:** [ADR-0001](0001-static-dispatch-drawlist-aot.md) (static-dispatch drawlist), [ADR-0015](0015-glassmorphism-primitives.md) (36-byte `DrawCommand` encoding rules), [ADR-0017](0017-cpu-raster-layer-cache.md) (`execute_cached!`)

## Context

In `execute_cached!` ([ADR-0017](0017-cpu-raster-layer-cache.md)), scrolling a clipped region (`begin_scroll!` / `begin_table!`) shifts every visible row's `y` coordinates, causing the entire scroll viewport to be marked dirty and repainted from scratch. On software rasterizers (native CPU and downstream WasmGC), scrolling a full-height list or table wastes most of the frame budget repainting pixels that already exist `dy` scanlines away in the framebuffer.

Hard constraints:
- `sizeof(DrawCommand) == 36` and `isbits` layout unchanged ([ADR-0015](0015-glassmorphism-primitives.md)).
- Existing goldens, `execute!`, `execute_tiled!`, `GLBackend`, and `gpu_export_frame!` (`SGCB` v1.0) remain backward-compatible and bit-identical.
- `0` pixel mismatch between `execute_cached!` and `execute!` across all primitives, SDF glyphs, dithered gradients, shadows, rounded scroll-container corners, and overlays.
- `0 B/frame` steady-state allocations and zero dynamic dispatch (`code_typed` / `--trim=safe`).

## Decisions

### D1. Additive 36-Byte `CMD_SCROLL_HINT` Encoding (`0x16`)

Add `CMD_SCROLL_HINT = 0x16` to `CmdKind::UInt8` (unexported) with two exported `DrawList` helpers (`begin_scroll_hint!`, `end_scroll_hint!`):

- **Begin (`extra = SCROLL_HINT_BEGIN = 0x01`):**
  - `p0, p1, p2, p3`: scrolled viewport rectangle `(x, y, w, h)`
  - `p4, p5`: scroll offsets `(scroll_x, scroll_y)` as `Float32`
  - `color`: `ColorRGBA(region_id::UInt32)` (non-zero stable region identifier)
- **End (`extra = SCROLL_HINT_END = 0x02`):**
  - `color`: `ColorRGBA(region_id::UInt32)` matching the begin hint

`NODE_SCROLL` in `src/layout_engine.jl` automatically emits `begin_scroll_hint!` after `_push_clip!` and `end_scroll_hint!` before `_pop_clip!`, folding `WidgetID.raw` into a non-zero `UInt32` `region_id`.

### D2. Backward Compatibility Across Backends

`CMD_SCROLL_HINT` is a pure metadata hint:
- `execute!` (`_dispatch_cmd!`), `execute_tiled!` (`_cmd_y_bounds -> (0, 0)`), and `tessellate!` (`gl_backend.jl` + `gpu_export_frame!`) skip `CMD_SCROLL_HINT` as a zero-cost no-op without flushing GL batches, emitting vertices/indices/batches/SDF params/blur ops, or changing the `SGCB` wire layout or tessellated GPU payload (only the header `source_cmd_count` field reflects `list.count`).

### D3. Bit-Exact Scroll Blit Conditions

`execute_cached!` checks for a single moved `CMD_SCROLL_HINT` region (`scroll_x` unchanged, `dy = scroll_y_cur - scroll_y_prev` a non-zero finite integer with `abs(dy) < height`) before falling back to dirty-rect diffing:

1. **Vertical Background Invariance:** Pre-scroll commands overlapping the blit box `B` must be vertically translation-invariant (`CMD_FILL_RECT` covering `B` vertically, or `CMD_FILL_ROUNDED_RECT` / `CMD_STROKE_ROUNDED_RECT` / `CMD_STROKE_RECT` / `CMD_BLUR_BACKDROP` after trimming `B` inward past their top/bottom corner radii or stroke widths and adding the trimmed `R \ B` strips to `dirty_rects`).
2. **Sterbenz-Exact Primitive Shift (`_cmd_shifted_exact`):**
   - `CMD_SDF_GLYPH` verifies `gy0_2 === gy0_1 - dy`, `ceil(gy0_2 + gh) === ceil(gy0_1 + gh) - dy`, and `gy0 >= max(gh, 2.0f0)` (Sterbenz's Lemma guarantees zero ULP drift in `(y + 0.5f0 - gy0)`). Glyphs crossing a power-of-2 boundary fail the exact check and are cleanly added to `dirty_rects`.
   - Dithered glass gradients (`_pad1 & GLASS_FLAG_DITHER != 0`), `CMD_DROP_SHADOW`, `CMD_GLOW_RECT`, and triangles are never assumed shift-invariant; they are added to `dirty_rects` and repainted bit-identically.
3. **Overlay Protection:** Any post-scroll command overlapping `B` (scrollbars, popups, tooltips) has both its shifted source region and destination region added to `dirty_rects` so the blit never smears foreground overlays.
4. **Exposed Strip Repaint:** `_layer_scroll_blit!` shifts `B` in-place via overlap-safe `@simd` row copies, and only the exposed `abs(dy)` strip plus any non-invariant/margin/overlay dirty rects are restored and replayed.

### D4. Downstream Override Seam

`_layer_scroll_blit!(pixels::Vector{UInt32}, fb_w::Int32, r::ClipRect, dy::Int32)` is kept unexported with a concrete signature so downstream targets (such as WasmGC `@wasm_overlay` hooks) can replace the row-copy loop with bulk memory moves.

## Consequences

- **Positive:** Steady-state scrolling blits the unchanged interior in-place and repaints only the exposed strip + non-invariant glyphs/effects at `0 B/frame` and `0`-pixel mismatch.
- **Negative:** One new `CmdKind` (`0x16`) and one new `LayerCacheStats` counter (`scroll_blit_frames::UInt64`).
