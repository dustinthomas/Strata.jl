```@meta
CurrentModule = Strata
```

# [Architecture & Internals](@id dev_architecture)

## Clean Architecture Dependency Rule (Inward Only)

Strata enforces a strict 3-layer inward dependency boundary, verified mechanically by the `Clean Architecture Dependency Rule` testset in `test/runtests.jl`:

1. **Core (zero I/O, zero `ccall`/`@ccall`, zero `Framebuffer`, zero `GLBackend`, zero `SDL_`):**
   `types.jl`, `snapshot.jl`, `font.jl`, `drawlist.jl`, `font_atlas.jl`, `widgets.jl`, `ui_state.jl`, `ui_overlays.jl`, `ui_plots.jl`, `ui_heatmap.jl`, `ui_icons.jl`, `ui_dock.jl`, `dev_state.jl`, `layout_engine.jl`, `ui_containers.jl`, `ui_accessibility.jl`, `ui_glass.jl`, `ui_widgets.jl`, `ui_table.jl`, `ui_controls.jl`, `ui_chrome.jl`, `ui_desktop.jl`, `ui_code_editor.jl`, `ui_file_dialog.jl`, `ui_dev.jl`, `ui_designer.jl`, `sgui_format.jl`, `sgui_codegen.jl`, `dev_protocol.jl`, `shm_protocol.jl`, `live_edit.jl`.
2. **Adapters (Font & Rendering Backends):**
   `platform.jl`, `ttf_atlas.jl` (FreeType SDF atlas + `SGF2` disk cache), `rasterizer.jl` (single-thread CPU), `tiled_rasterizer.jl` (tiled multi-thread CPU), `layer_cache.jl` (CPU raster layer cache), `gpu_shaders.jl` (GLSL ES 3.00 / GL 3.30 shader sources), `gl_backend.jl` (OpenGL 3.3 Core), `gpu_export.jl` (`SGCB` v1.0 GPU command-buffer export/decode), `png_export.jl`.
3. **Platform Shell & App:**
   `sdl_events.jl`, `sdl.jl`, `settings.jl`, `io_poll.jl`, `multi_window.jl`, `dev_bridge.jl`, `shm_bridge.jl`, `app_shell.jl`, `demo_scenes.jl`.

## 36-Byte `DrawCommand` & `DrawList`

Rather than storing heterogeneous `Vector{AbstractPrimitive}` objects (which would box `isbits` values and trigger dynamic dispatch), [`draw!`](@ref) encodes every primitive into a flat, fixed-size 36-byte `isbits` [`DrawCommand`](@ref) inside a reusable [`DrawList`](@ref). All three backends consume this exact command stream.

## Architecture Decision Records & Ontology

- Domain Ontology & Ubiquitous Language: [`docs/ONTOLOGY.md`](https://github.com/dustinthomas/Strata.jl/blob/master/docs/ONTOLOGY.md)
- ADRs 0001–0018: [`docs/adr/`](https://github.com/dustinthomas/Strata.jl/tree/master/docs/adr)
- Milestone Specs & Slice Plans: [`docs/specs/`](https://github.com/dustinthomas/Strata.jl/tree/master/docs/specs)
