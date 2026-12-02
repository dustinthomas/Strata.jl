# ADR-0014: Dynamic Unicode SDF Paging, Live Multi-Monitor HiDPI & Portable Packaging

- **Status:** Accepted
- **Date:** 2026-11-26
- **Milestone:** 13 (`M13-S1`–`M13-S4`)
- **Predecessors:** [`ADR-0001`](0001-static-dispatch-drawlist-aot.md) – [`ADR-0013`](0013-qt-ergonomics-assets-and-shm-v2.md)

## Context

After Milestone 12 delivered Qt-grade widgets, pure-Julia PNG decoding, Markdown, and `ShmBridge v2`, three gaps remained for broad desktop distribution:

1. `SDFFontAtlas` pre-baked only ASCII (`0x20..0x7f`) plus 48 hardcoded `ENG_UNICODE_CP` symbols, turning arbitrary UTF-8 codepoints (accented Latin, Greek, math, box-drawing) into `?`.
2. `dpi_scale` was sampled only at window creation and resize, missing live monitor transitions (`SDL_WINDOWEVENT_DISPLAY_CHANGED`).
3. Cross-platform CI covered only Linux, and there was no one-command bundler for redistributing `--trim=safe` binaries with their Julia runtime shared libraries.

## Decisions

1. **Zero-Alloc Open-Addressing `DynamicGlyphCache` (`src/font_atlas.jl`, `src/ttf_atlas.jl`, `src/gl_backend.jl`):**
   - `SDFFontAtlas` gains a fixed-capacity (`DYN_GLYPH_CAP = 512`) open-addressing `DynamicGlyphCache` in Core, encoding dynamic glyph indices inside the existing 36-byte `DrawCommand` (`slot` bit `0x80` + `code` byte) so `sizeof(DrawCommand) == 36` and all three backends (`rasterizer.jl`, `tiled_rasterizer.jl`, `gl_backend.jl`) work without layout changes.
   - Cache hits allocate `0 B`; first misses page through `_FtPagerPool` (`FT_RENDER_MODE_NORMAL` -> `FT_RENDER_MODE_SDF`), bump `dirty_version`, and trigger incremental `glTexSubImage2D` uploads in `GLBackend`. `SGF2` cache format bumped to version `5` to persist the atlas packing cursor `(pen_x, pen_y, row_h)`.
2. **Live Multi-Monitor Fractional HiDPI (`src/types.jl`, `src/sdl.jl`, `src/sdl_events.jl`, `src/multi_window.jl`):**
   - Added `SDL_WINDOWEVENT_MOVED` / `SDL_WINDOWEVENT_DISPLAY_CHANGED`, `InputState.display_changed`, `wm_refresh_dpi!`, and `wm_set_dpi_scale!` so `ManagedWindow.dpi_scale`, `InputState.dpi_scale`, and `AppMetrics.dpi_scale` track fractional scales (`1.0x`, `1.25x`, `1.5x`, `2.0x`) at runtime.
3. **Cross-Platform CI Matrix & Portable Packaging (`.github/workflows/`, `scripts/package_app.jl`, `run.sh`):**
   - Added `.github/workflows/cross-platform.yml` (`ubuntu-latest`, `macos-latest`, `windows-latest`), `./run.sh package <app>` staging `--trim=safe` executables + Julia runtime shared libraries + wrapper launcher + `.tar.gz` into `build/dist/`, and `.github/workflows/release.yml` for tagged releases.

## Consequences

- Arbitrary UTF-8 text renders crisply across CPU, Tiled CPU, and OpenGL 3.3 Core at `0 B/frame` steady state.
- Core `CRAP <= 30.0`, `Project.toml` zero-dependency discipline, and all 9 `--trim=safe` binaries remain intact.
