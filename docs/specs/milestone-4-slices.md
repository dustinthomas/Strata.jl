# Milestone 4 Tracer-Bullet Vertical Slice DAG (`StaticGfx`)

- **Spec:** [`docs/specs/milestone-4-textures-heatmaps-sim.md`](./milestone-4-textures-heatmaps-sim.md)
- **Status:** Completed (`edb5644`)
- **Rule:** Every slice cuts end-to-end across affected layers, lands with unit + invariant tests, and keeps `./run.sh test`, `./run.sh app`, `./run.sh trim`, and `./run.sh crap` green.

```mermaid
flowchart LR
    S1["M4-S1: Texture2D + ImageQuad Across CPU, Tiled & GL (Tracer Bullet)"] --> S2["M4-S2: Core ui_image! & ui_heatmap! (Viridis/Inferno/Plasma/Gray)"]
    S1 --> S3["M4-S3: Trim-Safe export_png & Disk-Cached SDF Font Atlas"]
    S2 --> S4["M4-S4: ParticleLife 2D Interactive Simulation App"]
    S3 --> S4
    S4 --> S5["M4-S5: Scene 4 Heatmap Tab, ADR-0005, Docs & CI Sync"]
```

---

## `M4-S1`: `Texture2D` + `ImageQuad` Across CPU, Tiled CPU & OpenGL 3.3 *(Tracer Bullet)*

- **Vertical Goal:** Add mutable ARGB8888 `Texture2D` + `ImageQuad` (`CMD_IMAGE_QUAD`, `DrawList.textures` / `push_texture!`) keeping `DrawCommand` at `36` bytes `isbits`, rendered identically across CPU, Tiled CPU, and OpenGL 3.3 Core (`GL_TEXTURE1`, `glTexSubImage2D` dirty sync, `gl_read_framebuffer!`) at `0 B/frame`.
- **Pre-Agreed Public Seam:** `Texture2D`, `texture_mark_dirty!`, `texture_set_pixel!`, `ImageQuad`, `push_texture!`, `gl_read_framebuffer!`.
- **Depends On:** None (`Parallel Lane: Main`)
- **File Ownership:** `src/types.jl`, `src/drawlist.jl`, `src/rasterizer.jl`, `src/tiled_rasterizer.jl`, `src/gl_backend.jl`, `src/StaticGfx.jl`, `test/test_textures.jl`, `test/runtests.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_textures.jl` (exit `0`, CPU/Tiled/GL pixel parity, `0 B/frame`, `isbits`)
  - `./run.sh test && ./run.sh app && ./run.sh trim` (exit `0`)

---

## `M4-S2`: Core `ui_image!` & `ui_heatmap!` *(Lane A)*

- **Vertical Goal:** Implement Pure-Core 2D colormaps (`CMAP_VIRIDIS`, `CMAP_INFERNO`, `CMAP_PLASMA`, `CMAP_GRAYSCALE`), `HeatmapState`, `update_heatmap!`, `ui_image!`, and `ui_heatmap!` (colorbar + hover cell readout) integrated into `layout_engine.jl` (`NODE_IMAGE`, `NODE_HEATMAP`) at `0 B/frame`.
- **Pre-Agreed Public Seam:** `ColormapKind`, `HeatmapState`, `update_heatmap!`, `ui_image!`, `ui_heatmap!`.
- **Depends On:** `M4-S1` (`Parallel Lane: A`, file-disjoint from `M4-S3`)
- **File Ownership:** `src/ui_heatmap.jl`, `src/layout_engine.jl`, `src/ui_widgets.jl`, `src/StaticGfx.jl`, `test/test_heatmap.jl`, `test/runtests.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_heatmap.jl` (exit `0`, colormap LUTs, `0 B/frame`, `code_typed`)
  - `./run.sh test && ./run.sh crap` (exit `0`, Core CRAP `<= 30`)

---

## `M4-S3`: Trim-Safe `export_png` & Disk-Cached SDF Font Atlas *(Lane B)*

- **Vertical Goal:** Implement pure-Julia zero-dependency `export_png` (`Framebuffer` and `Texture2D` via stored DEFLATE + IEEE CRC32 + `fopen`/`fwrite`/`fclose`) and disk-cached `SDFFontAtlas` (`/tmp/staticgfx_sdf_<hash>.bin`) skipping FreeType on warm cache hits (`~7 ms` TTFF).
- **Pre-Agreed Public Seam:** `export_png`, `load_sdf_font(...; use_cache = true)`.
- **Depends On:** `M4-S1` (`Parallel Lane: B`, file-disjoint from `M4-S2`)
- **File Ownership:** `src/png_export.jl`, `src/ttf_atlas.jl`, `src/StaticGfx.jl`, `test/test_png_cache.jl`, `test/runtests.jl`
- **Verification Oracle:**
  - `julia --startup-file=no --project=. test/test_png_cache.jl` (exit `0`, PNG header/chunk validity, warm cache pixel/metric parity)
  - `./run.sh test && ./run.sh trim` (exit `0`)

---

## `M4-S4`: `ParticleLife` 2D Interactive Simulation App

- **Vertical Goal:** Build `examples/particle_life.jl` (`./run.sh plife`, `./run.sh plife-trim`) simulating 6-species particle dynamics over `SnapshotBridge{PLifeSnapshot}` with clickable red/green force matrix + outer species dots, dynamic particle count slider (`30..600`), spatial density `ui_heatmap!`, mean KE `ui_plot!`, RAM metric, and `export_png`, unified on `step_fn` for `juliac --trim=safe`.
- **Pre-Agreed Public Seam:** `PLifeAppState`, `step_plife!`, `build_plife_frame!`, `./run.sh plife`, `./run.sh plife-trim`.
- **Depends On:** `M4-S2`, `M4-S3` (`Parallel Lane: Main`)
- **File Ownership:** `examples/particle_life.jl`, `examples/particle_life/plife_app.jl`, `scripts/build_plife_trimmed.jl`, `run.sh`, `test/test_plife_example.jl`
- **Verification Oracle:**
  - `julia -t 4 --startup-file=no --project=. test/test_plife_example.jl` (exit `0`, live motion, matrix click/scroll, particle slider, `0 B/frame`)
  - `./run.sh plife-trim` (exit `0`, `max_frame_alloc_bytes=0`, `sim_steps_delta=22`, `particles_moved=1` on CPU & GL)

---

## `M4-S5`: Scene 4 Heatmap Tab, `ADR-0005`, Docs & CI Sync

- **Vertical Goal:** Add Scene 4 `"Heatmap"` tab in `src/demo_scenes.jl`, author `docs/adr/0005-textures-heatmaps-png-and-atlas-cache.md`, sync `docs/ONTOLOGY.md`, `README.md`, `AGENTS.md`, `docs/src/dev/invariants_and_testing.md`, `scripts/crap_score.jl`, and `.github/workflows/ci.yml`, and pass full Test Gauntlet + independent review approved.
- **Pre-Agreed Public Seam:** Scene 4 `"Heatmap"` tab + `ADR-0005`.
- **Depends On:** `M4-S4` (`Parallel Lane: Main`)
- **File Ownership:** `src/demo_scenes.jl`, `docs/adr/0005-textures-heatmaps-png-and-atlas-cache.md`, `docs/ONTOLOGY.md`, `README.md`, `AGENTS.md`, `docs/src/dev/invariants_and_testing.md`, `scripts/crap_score.jl`, `.github/workflows/ci.yml`
- **Verification Oracle:**
  - `./run.sh test && ./run.sh app && ./run.sh trim && ./run.sh plife-trim && ./run.sh crap` (all exit `0`, independent review approved)
