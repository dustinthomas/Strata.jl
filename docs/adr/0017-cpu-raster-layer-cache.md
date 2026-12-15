# ADR-0017: CPU Raster Layer Cache (`execute_cached!`)

- **Status:** Accepted
- **Date:** 2026-12-11
- **Scope:** Adapters (`src/layer_cache.jl`), Module Exports (`src/Strata.jl`), Trim Probe (`examples/demo.jl`), Tests (`test/test_layer_cache.jl`), Docs (`docs/src/guides/layer_cache.md`)
- **Tracking issue:** [#79](https://github.com/dustinthomas/Strata.jl/issues/79)
- **Predecessors:** [ADR-0001](0001-static-dispatch-drawlist-aot.md) (static-dispatch drawlist), [ADR-0005](0005-textures-heatmaps-png-and-atlas-cache.md) (textures), [ADR-0015](0015-glassmorphism-primitives.md) (glassmorphism primitives), [ADR-0016](0016-gpu-command-export.md) (WasmGC/JS downstream target)

## Context

When rendering UI frames on the CPU software rasterizer (`execute!`), many consecutive frames either do not change at all or only mutate a small subset of widgets over a static backdrop. Re-rasterizing the full framebuffer on every frame wastes CPU cycles—especially in downstream WebAssembly (WasmGC) targets where software rasterization runs on the main thread, as well as in native desktop applications using `BACKEND_CPU`.

Hard constraints:
- Bit-exact pixel parity (`0`-pixel mismatch) with `execute!(fb, list, atlas)` across all 21 `CmdKind`s, clip commands, textures, and `SDFFontAtlas` states, under the preconditions that `fb.clip` starts as the full framebuffer (`execute_cached!` ignores incoming sub-rect scissors on `fb` and resets `fb.clip` on return, matching `execute_tiled!`) and in-place `Texture2D` pixel writes call `texture_mark_dirty!` (matching the OpenGL backend contract).
- Zero steady-state heap allocations (`@allocated == 0`) across all cache modes.
- Zero dynamic dispatch on hot paths (`code_typed` clean) and full `juliac --experimental --trim=safe` compatibility.
- Existing goldens and `execute!` / `execute_tiled!` behavior remain untouched.
- Clean Architecture Adapters boundary: no SDL2, FreeType, `GLBackend`, `GLProcs`, or `ccall`.

## Decisions

### D1. Four-Mode Execution Hierarchy

`execute_cached!` evaluates each frame in strict priority order:

1. **Unchanged (`unchanged_frames`):** If the framebuffer backing array/dimensions, `SDFFontAtlas` identity/version, `clear_color` mode, command count, and every command (plus referenced `Texture2D` identity/version/dimensions) match the previous frame, short-circuit immediately with zero pixel writes.
2. **Dirty (`dirty_frames`):** Diff the command list (common prefix, common suffix, index pairing for equal lengths, or old+new spans for unequal lengths) into conservative per-command bounding rectangles. Merge rectangles within `16 px` (`_LAYER_CACHE_MERGE_GAP = 16`), cap at `24` rectangles (`_LAYER_CACHE_MAX_DIRTY = 24`) by collapsing into a single union rectangle, restore each dirty rectangle from the prefix snapshot (or `clear_color`), and replay only intersecting commands from `prefix_len + 1` (or `1`) to `n` using a clip-intersecting executor.
3. **Prefix (`prefix_frames`):** When dirty-rect diffing cannot run (e.g. a changed clip command, a command without finite bounds, or a single full-viewport dirty rect) and a valid prefix snapshot exists, copy `prefix_pixels` into `fb.pixels` and replay `(prefix_len + 1):n`.
4. **Full (`full_frames`):** On cold cache, framebuffer swap/resize, atlas change, `clear_color` change, non-self-clearing `DrawList` without `clear_color`, or when neither dirty nor prefix applies, run a full pass `1:n` while capturing a prefix snapshot after the static backdrop.

### D2. Prefix Snapshot Invariant

A prefix snapshot is captured after the detected full-viewport opaque cover and any contiguous full-viewport backdrop commands (the automatic detector stops before any clip command), or after `backdrop_cmds` when explicitly configured (which may include clip commands because `prefix_rect_clip`, `prefix_rclip`, and `prefix_has_rclip` are captured with the snapshot and restored before replaying the suffix). Whenever the common prefix with the previous frame shrinks below `prefix_len`, or the framebuffer/atlas/clear state changes, `prefix_valid` is invalidated immediately before saving the new frame state so stale backdrop pixels are never replayed.

### D3. Bitwise Command Equivalence (`===`)

`CMD_FILL_GRADIENT_RECT` and `CMD_STROKE_GRADIENT_ROUNDED_RECT` encode their `stop::ColorRGBA` in `DrawCommand.p5` via `reinterpret(Float32, c.argb)`. For opaque colors with red channel `>= 128`, those bits form an IEEE-754 `NaN` bit pattern. Using `==` would treat identical `NaN` commands as unequal, while `isequal` would treat distinct `NaN` payloads (different stop colors) as equal. `LayerCache` therefore compares `DrawCommand` structs with `===` (`Core.egal`), checking all 36 bytes bitwise in registers with `0 B` allocation.

### D4. Bit-Exact Clipped Triangle Edge Stepping

`rasterize!(fb, tri::Triangle, s::Fill)` steps edge functions incrementally from `x0 = max(floor(min_x - 1), fb.clip.x0)`. Under a dirty-rect clip whose `x0` cuts into the left side of a triangle, starting incremental `Float32` additions from a different `x0` can differ by 1 ULP on boundary pixels. `_dispatch_tri_fill_clipped!` delegates directly to `rasterize!` when `fb.clip.x0 <= orig_x0`, and otherwise steps edge functions from `orig_x0` while only writing pixels with `x >= fb.clip.x0`, preserving bit-exact parity with `execute!` without altering `src/rasterizer.jl`.

### D5. Downstream Override Seams & Minimal Public API

Only four symbols are exported (`LayerCache`, `LayerCacheStats`, `layer_cache_stats`, `execute_cached!`), alongside a `reset!(cache::LayerCache)` method on the already-exported `reset!`. Internal pixel bulk operations (`_layer_copy_full!`, `_layer_copy_rect!`, `_layer_fill_rect!`) and diff/replay helpers are kept unexported with concrete signatures so downstream targets (such as WasmGC `@wasm_overlay` hooks) can override memory-copy primitives without polluting the public API.
