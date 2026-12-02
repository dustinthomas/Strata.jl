# ADR-0005: `Texture2D` / `ImageQuad`, Core Heatmaps, Pure-Julia PNG Export & Disk-Cached SDF Atlas

- **Status:** Accepted (Milestone 4)
- **Date:** 2026-11-23

## Context

Scientific and simulation UIs in StaticGfx needed dynamic 2D raster/heatmap rendering (`Texture2D`), screenshot/heatmap PNG export, and faster cold startup without adding any external Julia dependencies or breaking `DrawCommand` `isbits` layout and `0 B/frame` steady-state execution.

## Decision

1. **`Texture2D` + `ImageQuad` (`src/types.jl`, `src/drawlist.jl`):**
   - Represent dynamic ARGB8888 images as `Texture2D` (`pixels::Vector{UInt32}`, `width`, `height`, `version::UInt64`).
   - Keep `DrawCommand` `isbits` (`36` bytes) by storing `tex_slot::UInt16` in `extra` + `_pad1` under `CMD_IMAGE_QUAD`, while `DrawList` deduplicates `Texture2D` references via identity (`===`) into a pre-sized `textures` slot vector (`0 B/frame`).
   - Execute `CMD_IMAGE_QUAD` identically across single-thread CPU (`src/rasterizer.jl`), tiled CPU (`src/tiled_rasterizer.jl`), and OpenGL 3.3 Core (`src/gl_backend.jl` via `GL_TEXTURE1`, `GL_BGRA`, `GL_UNSIGNED_INT_8_8_8_8_REV`, and `glTexSubImage2D` dirty-version sync).
2. **Pure Core Colormaps & `ui_heatmap!` (`src/ui_heatmap.jl`, `src/layout_engine.jl`, `src/ui_widgets.jl`):**
   - Provide `CMAP_VIRIDIS`, `CMAP_INFERNO`, `CMAP_PLASMA`, and `CMAP_GRAYSCALE` via 8-stop piecewise linear interpolation, `HeatmapState`, `update_heatmap!`, `ui_image!`, and `ui_heatmap!` with colorbar and hover value readout.
3. **Pure-Julia `export_png` & Disk-Cached SDF Atlas (`src/png_export.jl`, `src/ttf_atlas.jl`):**
   - Implement `export_png` in Adapter using uncompressed zlib stored blocks, IEEE CRC32, Adler-32, and libc `fopen`/`fwrite`/`fclose`.
   - Cache baked dual-slot SDF atlases in `/tmp/staticgfx_sdf_<fnv64>.bin` so repeat launches skip FreeType SDF rasterization cleanly.

## Consequences

- `ParticleLife` (`./run.sh plife-trim`) compiles with `juliac --trim=safe` and executes at `0 B/frame` on CPU and OpenGL 3.3 Core.
- Core remains zero-I/O, zero-FFI, zero-dependency, `0 B/frame`, `0` dynamic dispatch (`code_typed`), and `CRAP <= 30.0`.
