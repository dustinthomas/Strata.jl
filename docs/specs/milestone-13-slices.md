# Milestone 13 Vertical Slice Plan: Dynamic Unicode SDF Paging, Multi-Monitor HiDPI, Cross-Platform CI & App Packaging

- **PRD:** [`docs/specs/milestone-13-crossplatform-unicode-packaging.md`](./milestone-13-crossplatform-unicode-packaging.md)

## Slice Dependency DAG

```mermaid
flowchart LR
    S1["M13-S1: Dynamic On-Demand UTF-8 SDF Glyph Cache"] --> S2["M13-S2: Multi-Monitor Fractional HiDPI Scaling"]
    S1 --> S3["M13-S3: Cross-Platform Windows & macOS CI Matrix"]
    S2 --> S4["M13-S4: Portable App Packaging, Release Workflow, README Hero & ADR-0014"]
    S3 --> S4
```

---

## Slice `M13-S1`: Dynamic On-Demand UTF-8 SDF Glyph Cache *(Tracer-Bullet)*

- **Vertical Goal:** Replace the fixed 48-symbol Unicode table limit with an on-demand LRU glyph page cache in `SDFFontAtlas` + FreeType paging (`ttf_atlas.jl`) and incremental `glTexSubImage2D` upload (`gl_backend.jl`), preserving `0 B/frame` steady-state hits.
- **Pre-Agreed Public Seam:** `glyph_metric(atlas, cp::UInt32, slot)`, `SDFFontAtlas.dirty_version`, dynamic UTF-8 `draw_sdf_text!` / `measure_text_width`.
- **Depends On:** None. *(Tracer-Bullet)*
- **File Ownership:** `src/font_atlas.jl`, `src/ttf_atlas.jl`, `src/gl_backend.jl`, `src/StaticGfx.jl`, `test/test_m13_unicode_atlas.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m13_unicode_atlas.jl && ./run.sh test && ./run.sh app && ./run.sh crap` (`exit 0`, `@allocated == 0` steady-state, Core `CRAP <= 30.0`).

---

## Slice `M13-S2`: Live Multi-Monitor Fractional HiDPI Scaling

- **Vertical Goal:** Track `SDL_WINDOWEVENT_DISPLAY_CHANGED` and window size/drawable-size ratio changes in `sdl_events.jl` / `multi_window.jl` / `app_shell.jl` so windows dragged across 1.0× and 1.5×/2.0× displays rescale crisply at runtime.
- **Pre-Agreed Public Seam:** `wm_refresh_dpi!`, `ManagedWindow.dpi_scale`, `InputState.dpi_scale`.
- **Depends On:** `M13-S1`.
- **File Ownership:** `src/sdl.jl`, `src/sdl_events.jl`, `src/multi_window.jl`, `src/app_shell.jl`, `test/test_m13_hidpi.jl`, `test/runtests.jl`.
- **Exact Verification Oracle:** `julia --startup-file=no --project=. test/test_m13_hidpi.jl && ./run.sh test && ./run.sh studio-trim && ./run.sh crap` (`exit 0`, Core `CRAP <= 30.0`).

---

## Slice `M13-S3`: Cross-Platform Windows & macOS CI Matrix

- **Vertical Goal:** Add `.github/workflows/cross-platform.yml` running test suites, `IOPollEndpoint` (Winsock2/kqueue), `ShmBridge`, and `--trim=safe` smoke builds across `ubuntu-latest`, `macos-latest`, and `windows-latest`, fixing any OS-specific path/ccall/linker gaps uncovered.
- **Pre-Agreed Public Seam:** `.github/workflows/cross-platform.yml`, `src/platform.jl`.
- **Depends On:** `M13-S1`.
- **File Ownership:** `.github/workflows/cross-platform.yml`, `src/platform.jl`, `test/test_platform_dialogs.jl`.
- **Exact Verification Oracle:** `./run.sh test && ./run.sh trim && ./run.sh gallery-trim` (`exit 0`, valid YAML workflow syntax).

---

## Slice `M13-S4`: Portable App Packaging, Release Automation, `README.md` Hero & `ADR-0014`

- **Vertical Goal:** Add `scripts/package_app.jl` + `./run.sh package <app>` producing self-contained distributable bundles in `build/dist/`, add `.github/workflows/release.yml`, embed hero showcase media + fresh `./run.sh bench` / `bench-backends` numbers in `README.md`, author `ADR-0014`, and pass full exit oracle + independent `validator`.
- **Pre-Agreed Public Seam:** `./run.sh package`, `scripts/package_app.jl`, `.github/workflows/release.yml`, `docs/adr/0014-dynamic-unicode-hidpi-and-packaging.md`.
- **Depends On:** `M13-S2`, `M13-S3`.
- **File Ownership:** `scripts/package_app.jl`, `run.sh`, `.github/workflows/release.yml`, `README.md`, `docs/adr/0014-dynamic-unicode-hidpi-and-packaging.md`, `CHANGELOG.md`, `AGENTS.md`, `docs/ONTOLOGY.md`, `.agents/rules/test-map.md`.
- **Exact Verification Oracle:** `./run.sh test && ./run.sh app && ./run.sh e2e-ui && ./run.sh visual-check && ./run.sh docs-assets && ./run.sh docs && ./run.sh crap` + `./run.sh package gallery` + all 9 `*-trim` builds + independent `validator` **`APPROVED`** (`exit 0`).
