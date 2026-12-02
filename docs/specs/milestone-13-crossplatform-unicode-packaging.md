# Milestone 13 Behavioral PRD: Dynamic Unicode SDF Paging, Multi-Monitor HiDPI, Cross-Platform CI & App Packaging

- **Status:** Approved Spec — Ready for Execution
- **Roadmap:** [`docs/ROADMAP.md`](../ROADMAP.md)
- **Slice Plan:** [`docs/specs/milestone-13-slices.md`](./milestone-13-slices.md)
- **Scope:** Core (`src/font_atlas.jl`, `src/ui_state.jl`), Adapters (`src/ttf_atlas.jl`, `src/gl_backend.jl`, `src/platform.jl`), Platform Shell (`src/sdl.jl`, `src/sdl_events.jl`, `src/multi_window.jl`, `src/app_shell.jl`), Packaging & CI (`scripts/package_app.jl`, `run.sh`, `.github/workflows/`), Docs (`ADR-0014`, `README.md`).
- **Foundation ADRs:** [`ADR-0001`](../adr/0001-static-dispatch-drawlist-aot.md) – `ADR-0013`, plus planned `ADR-0014`.

---

## 1. Problem Statement

After Milestone 12 brings Qt-grade interaction and `ShmBridge v2`, three structural barriers remain for broad cross-platform desktop distribution:

1. **Fixed 144-Glyph SDF Atlas:** `SDFFontAtlas` currently pre-bakes only ASCII (`32..127`) + 48 hardcoded `ENG_UNICODE_CP` symbols, turning accented Latin names, Greek/math symbols outside the 48-entry table, and box-drawing characters into `?`.
2. **Dynamic Multi-Monitor Fractional HiDPI:** `dpi_scale` is sampled at window creation, not updated dynamically when a window moves between 1.0× and 1.5×/2.0× displays.
3. **Cross-Platform CI Proof & End-User Packaging:** `platform.jl` and `shm_bridge.jl` include macOS and Windows code paths, but only Linux is exercised in CI, and there is no one-command `./run.sh package <app>` bundler or automated GitHub Release workflow.

---

## 2. Domain Glossary (Ubiquitous Language)

| Term | Layer | Contract & Invariant |
| :--- | :--- | :--- |
| **`GlyphCache` / `GlyphKey`** | Core (`src/font_atlas.jl`) + Adapter (`src/ttf_atlas.jl`) | Fixed-capacity open-addressing LRU glyph cache (`(codepoint::UInt32, slot::UInt8)`) backed by a preallocated atlas texture (`0 B/frame` on cache hit). |
| **`DisplayScaleEvent`** | Shell (`src/sdl_events.jl`, `src/multi_window.jl`) | Live per-window `dpi_scale` refresh triggered by `SDL_WINDOWEVENT_DISPLAY_CHANGED` / size-changed events. |
| **Portable App Bundle** | Scripts (`scripts/package_app.jl`) + CI (`.github/workflows/release.yml`) | Self-contained distributable archive (Linux `.tar.gz`/AppDir, macOS `.app`, Windows `.zip`) containing the `--trim=safe` binary + required runtime libraries. |

---

## 3. Hardened Design Decisions

1. **Zero-Alloc Steady-State Glyph Hits:** ASCII (`32..127`) remains O(1) direct-indexed; non-ASCII UTF-8 codepoints look up a fixed-capacity open-addressing LRU cache (`0 B/frame` on hit) and only invoke FreeType `FT_Load_Char` on first miss, updating the GL `GL_TEXTURE_2D` sub-region (`glTexSubImage2D`) incrementally.
2. **Additive Texture Upload Dirtiness Flag:** `SDFFontAtlas` tracks `dirty_version::UInt32` so `GLBackend` re-uploads only when new dynamic glyphs are paged in (`0` overhead otherwise).
3. **Reproducible Cross-Platform CI:** Separate `.github/workflows/cross-platform.yml` testing `ubuntu-latest`, `macos-latest`, and `windows-latest` with headless/offscreen SDL2 + `--trim=safe` smoke checks.

---

## 4. Public Seams & Contracts

1. **Dynamic Unicode Glyph Paging (`M13-S1`):**
   - `ensure_glyph!(atlas::SDFFontAtlas, cp::UInt32, slot::UInt8)::GlyphMetric` (Adapter hook or callback/cache)
   - Full UTF-8 rendering across Latin-1 Supplement, Greek, Math, Arrows, and Box-Drawing with `0 B/frame` steady-state hits
2. **Fractional Multi-Monitor HiDPI (`M13-S2`):**
   - Live `mw.dpi_scale` updates in `wm_route_event!` / `_run_app_interactive_wm!`
3. **Cross-Platform CI (`M13-S3`):**
   - `.github/workflows/cross-platform.yml` passing on `ubuntu-latest`, `macos-latest`, `windows-latest`
4. **Packaging & Release Automation (`M13-S4`):**
   - `scripts/package_app.jl` + `./run.sh package <app>`
   - `.github/workflows/release.yml` + `README.md` hero media & benchmarks

---

## 5. Quantitative Invariants

- `Project.toml` remains `0` dependencies; `sizeof(DrawCommand) == 36`; `@allocated == 0` steady-state on glyph cache hits; Core `CRAP <= 30.0`; all 9 `*-trim` builds green.

---

## 6. Testable Acceptance Criteria

- **Given** arbitrary UTF-8 strings containing accented Latin (`é`, `ü`), Greek (`λ`, `Σ`), math (`∫`, `≈`), and box-drawing (`─`, `│`), **when** rendered on CPU and GL backends, **then** every glyph resolves cleanly without `?` fallback and repeated frames allocate `0 B`.
- **Given** `./run.sh package gallery`, **when** executed, **then** it produces a self-contained runnable bundle in `build/dist/` with verified runtime library resolution.

---

## 7. Explicit Non-Goals & Open Risks

- **Non-Goals:** Full HarfBuzz BIDI/Arabic/Indic ligature shaping and OS screen-reader bridges (AT-SPI2/UIA).
- **Risks:** macOS/Windows `--trim=safe` linker flags in CI may require OS-specific `rpath` / `.dll` bundling adjustments in `scripts/package_app.jl`.
