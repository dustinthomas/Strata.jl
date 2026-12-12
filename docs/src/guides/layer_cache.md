```@meta
CurrentModule = Strata
```

# [CPU Raster Layer Cache](@id guide_layer_cache)

[`execute_cached!`](@ref) accelerates repeated CPU software rasterization onto a [`Framebuffer`](@ref) using a preallocated [`LayerCache`](@ref) ([ADR-0017](https://github.com/dustinthomas/Strata.jl/blob/master/docs/adr/0017-cpu-raster-layer-cache.md), [ADR-0018](https://github.com/dustinthomas/Strata.jl/blob/master/docs/adr/0018-scroll-blit-hint-command.md)). It maintains `0 B/frame` steady-state allocations, zero dynamic dispatch, and bit-identical pixel parity with [`execute!`](@ref) under two preconditions:

- **Full-framebuffer scissor:** `fb.clip` must start as the full framebuffer (as after `Framebuffer(...)`, [`clear!`](@ref), or [`reset_clip!`](@ref)). Incoming sub-rect scissors on `fb` are ignored and `fb.clip` is reset to the full framebuffer on return (matching [`execute_tiled!`](@ref)); clip commands inside `list` (`CMD_SET_CLIP`, `CMD_SET_ROUNDED_CLIP`, `CMD_RESET_CLIP`) are executed with full parity.
- **Texture freshness:** Callers that mutate [`Texture2D`](@ref) pixels in place (for example via [`texture_set_pixel!`](@ref)) must call [`texture_mark_dirty!`](@ref) so the cache detects the version change, matching the OpenGL backend contract.

---

## 1. Quick Start

Allocate a [`LayerCache`](@ref) once per [`Framebuffer`](@ref) and pass it to [`execute_cached!`](@ref) each frame:

```jldoctest
julia> using Strata

julia> fb = Framebuffer(160, 90);

julia> list = DrawList(32);

julia> cache = LayerCache(fb);

julia> draw!(list, Rect(0f0, 0f0, 160f0, 90f0), Fill(rgba(12, 18, 32)));

julia> draw!(list, Rect(20f0, 20f0, 40f0, 25f0), Fill(rgba(255, 100, 50)));

julia> execute_cached!(fb, list, cache);

julia> execute_cached!(fb, list, cache);

julia> st = layer_cache_stats(cache);

julia> (st.total_frames, st.full_frames, st.unchanged_frames)
(0x0000000000000002, 0x0000000000000001, 0x0000000000000001)
```

To inspect dirty-rectangle replay on a partial change:

```jldoctest
julia> using Strata

julia> fb = Framebuffer(160, 90);

julia> cache = LayerCache(fb);

julia> list = DrawList(32);

julia> draw!(list, Rect(0f0, 0f0, 160f0, 90f0), Fill(rgba(12, 18, 32)));

julia> draw!(list, Rect(20f0, 20f0, 30f0, 20f0), Fill(rgba(255, 0, 0)));

julia> execute_cached!(fb, list, cache);

julia> reset!(list);

julia> draw!(list, Rect(0f0, 0f0, 160f0, 90f0), Fill(rgba(12, 18, 32)));

julia> draw!(list, Rect(20f0, 20f0, 30f0, 20f0), Fill(rgba(0, 255, 0)));

julia> execute_cached!(fb, list, cache);

julia> st = layer_cache_stats(cache);

julia> (st.dirty_frames, st.last_dirty_rects)
(0x0000000000000001, 1)
```

---

## 2. Execution Modes & Fallbacks

On each call, [`execute_cached!`](@ref) selects the fastest valid mode:

| Mode | Stat Field | When Selected |
| :--- | :--- | :--- |
| **Unchanged** | `unchanged_frames` | Framebuffer, atlas, `clear_color`, and all commands/textures match the previous frame. |
| **Scroll Blit** | `scroll_blit_frames` | A single [`begin_scroll_hint!`](@ref)/[`end_scroll_hint!`](@ref) region scrolled vertically by an integer `dy` with invariant background; blits the kept interior and repaints only the exposed strip, non-invariant items, and overlapping overlays. |
| **Dirty** | `dirty_frames` | Clip-aware command diff produces bounded rects (tracking `CMD_SET_CLIP` / `CMD_SET_ROUNDED_CLIP` / `CMD_RESET_CLIP`, hollow knockout shadow/glow rings, merged within `16 px`, capped at `24` rects then unioned). |
| **Prefix** | `prefix_frames` | Diff hits an unbounded/non-finite command or full-viewport dirty rect, and a static-backdrop snapshot is valid. |
| **Full** | `full_frames` | Cold cache, resize, atlas/`clear_color` change, non-self-clearing list, or no valid prefix. |

Call [`layer_cache_stats`](@ref) to read a [`LayerCacheStats`](@ref) snapshot (`0 B` allocation), and [`reset!`](@ref)`(cache)` to invalidate cached pixels and zero all counters without freeing preallocated capacity.

---

## 3. Scroll Blit Hints & Retained Offscreen Layers

- **Scroll hints:** `NODE_SCROLL` containers (`begin_scroll!`, `begin_table!`) automatically emit [`begin_scroll_hint!`](@ref) and [`end_scroll_hint!`](@ref) (`CMD_SCROLL_HINT`). Custom `DrawList` producers can also wrap vertically scrolled regions with these helpers; non-caching rasterizers and OpenGL ignore them.
- **Retained layers:** [`RetainedLayer`](@ref) pairs an offscreen [`Framebuffer`](@ref), a [`LayerCache`](@ref), and a zero-copy [`Texture2D`](@ref) view. Render sub-scenes (e.g. a virtualized table or sliding drawer) with [`render_layer!`](@ref), resize in-place with [`resize_layer!`](@ref), and composite onto a destination [`Framebuffer`](@ref) with [`composite_layer!`](@ref) or draw via [`layer_texture`](@ref) at `0 B/frame`.

---

## 4. Self-Clearing Lists vs `clear_color`

- **4-arg / 3-arg without `clear_color`:** `execute_cached!(fb, list, atlas, cache)` and `execute_cached!(fb, list, cache)` assume `list` is self-clearing (contains a full-viewport opaque cover command before any clip command). If `list` is not self-clearing, `execute_cached!` safely falls back to full execution.
- **5-arg / 4-arg with `clear_color`:** `execute_cached!(fb, list, atlas, cache, clear_color)` and `execute_cached!(fb, list, cache, clear_color)` clear `fb` (or dirty rects when no prefix snapshot is present) to `clear_color` and support any [`DrawList`](@ref), including scenes without a full-viewport background command.

---

## 5. Internal Seams

All implementation helpers (`_layer_copy_full!`, `_layer_copy_rect!`, `_layer_fill_rect!`, `_layer_scroll_blit!`, `_layer_blit_opaque!`, `_layer_blit_alpha!`, `_cmd_bounds`, `_diff_to_dirty_rects!`, `_execute_range_clipped!`) are unexported and concretely typed, allowing downstream targets to override pixel bulk-copy primitives without changing the public API.
