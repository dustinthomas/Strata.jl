# Milestone 4 Behavioral Spec: Textures, Heatmaps, PNG Export, SDF Cache & ParticleLife

- **Status:** Implemented
- **Slice Plan:** [`docs/specs/milestone-4-slices.md`](./milestone-4-slices.md)
- **Scope:** Core (`Texture2D`, `ImageQuad`, `CMD_IMAGE_QUAD`, `ui_heatmap.jl`, `ui_image!`, `ui_heatmap!`), Adapters (CPU/Tiled/GL `Texture2D` rendering, `export_png`, disk-cached `SDFFontAtlas`), and App (`ParticleLife` 2D simulation)
- **Foundation ADRs:** [`ADR-0001`](../adr/0001-static-dispatch-drawlist-aot.md), [`ADR-0002`](../adr/0002-flat-layout-retained-widget-state.md), [`ADR-0003`](../adr/0003-snapshot-bridge-and-engineering-plots.md), [`ADR-0004`](../adr/0004-app-shell-themes-tables.md), [`ADR-0005`](../adr/0005-textures-heatmaps-png-and-atlas-cache.md)

## Acceptance Criteria

- **AC-1 (`Texture2D` / `ImageQuad`):** Arbitrary ARGB8888 textures draw identically across CPU, Tiled CPU, and OpenGL 3.3 Core (`GL_TEXTURE1`, `GL_BGRA`) at `0 B/frame`, keeping `DrawCommand` `isbits`.
- **AC-2 (`ui_heatmap!` / `ui_image!`):** Pure Core colormaps (`CMAP_VIRIDIS`, `CMAP_INFERNO`, `CMAP_PLASMA`, `CMAP_GRAYSCALE`), `update_heatmap!`, colorbar, and hover cell readout run at `0 B/frame` and `0` dynamic dispatch.
- **AC-3 (`export_png`):** Pure-Julia trim-safe PNG writer exports `Framebuffer` and `Texture2D` with valid `IHDR`/`IDAT`/`IEND` chunks and IEEE CRC32, returning `false` cleanly on unwritable paths.
- **AC-4 (Disk-Cached SDF Atlas):** `load_sdf_font(...; use_cache = true)` caches baked atlases in `/tmp/staticgfx_sdf_<hash>.bin` and skips FreeType on cache hits with pixel- and metric-identical output.
- **AC-5 (`ParticleLife`):** Standalone `examples/particle_life.jl` (`./run.sh plife` & `./run.sh plife-trim`) simulates 6-species particle dynamics over `SnapshotBridge{PLifeSnapshot}`, displays live `6×6` attraction and `24×24` density heatmaps + kinetic-energy `ui_plot!` + `export_png`, and runs at `0 B/frame`.
