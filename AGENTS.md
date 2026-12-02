# Strata (`Strata.jl`) — Agent Harness

Zero hard-dependency Julia `1.12+` GUI & 2D graphics library (Revise is a weakdep only) combining multiple dispatch over `isbits` primitives with zero steady-state frame allocations and whole-program static AOT compilation (`juliac --experimental --trim=safe`).

## Working in an Issue Tab (#N)

- Stay in your worktree (`../Strata-wt/N`) and branch (`fix/N`); never work in the main checkout.
- Fix only issue `#N`; no unrelated changes.
- Add a regression test that reproduces the issue and passes with the fix.
- Run the test suite (`./run.sh test`) and golden/zero-allocation checks (`./run.sh app`).
- Never edit `Project.toml` version, `CHANGELOG.md`, or golden files unless explicitly told to.
- Rebase onto `origin/master` before opening the PR.
- PR title: clear one-line summary; PR body must contain `Fixes #N`.
- See [`CONTRIBUTING.md`](CONTRIBUTING.md) for team workflow rules and [`REVIEW.md`](REVIEW.md) for the review checklist.

## Clean Architecture Layers (Dependency Rule: Inward Only)

- **Core (zero I/O, zero C/FFI, zero `Framebuffer`):**
  `src/types.jl`, `src/snapshot.jl`, `src/font.jl`, `src/font_atlas.jl`, `src/drawlist.jl`, `src/widgets.jl`, `src/ui_state.jl`, `src/ui_overlays.jl`, `src/ui_plots.jl`, `src/ui_heatmap.jl`, `src/ui_icons.jl`, `src/ui_dock.jl`, `src/dev_state.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_widgets.jl`, `src/ui_table.jl`, `src/ui_controls.jl`, `src/ui_chrome.jl`, `src/ui_desktop.jl`, `src/ui_code_editor.jl`, `src/ui_file_dialog.jl`, `src/ui_dev.jl`, `src/ui_designer.jl`, `src/sgui_format.jl`, `src/sgui_codegen.jl`, `src/dev_protocol.jl`, `src/shm_protocol.jl`, `src/live_edit.jl`
- **Adapters (Font & Rendering Backends):**
  `src/platform.jl`, `src/ttf_atlas.jl` (FreeType SDF atlas + cache), `src/rasterizer.jl` (single-thread CPU), `src/tiled_rasterizer.jl` (tiled multi-thread CPU), `src/gl_backend.jl` (OpenGL 3.3 Core), `src/png_export.jl` (PNG writer), `src/png_decode.jl` (PNG decoder)
- **Platform Shell & App:**
  `src/sdl_events.jl`, `src/sdl.jl`, `src/sdl_audio.jl`, `src/settings.jl`, `src/io_poll.jl`, `src/multi_window.jl`, `src/dev_bridge.jl`, `src/shm_bridge.jl`, `src/app_shell.jl`, `src/demo_scenes.jl`, `examples/demo.jl`
- **Enforced mechanically** by the `Clean Architecture Dependency Rule` testset in `test/runtests.jl`.

## Hard Invariants

1. **Concrete `isbits` Types**: Coordinates are `Float32`, colors are packed ARGB8888 `UInt32`; primitives, glyph metrics, vertices, batches, and 36-byte `DrawCommand` structs stay `isbits`.
2. **Zero Steady-State Allocations**: `step_demo!`, `begin_frame!`, `end_frame!`, `tessellate!`, `execute!`, and `render_demo!` allocate `0` bytes per frame (`@allocated == 0`).
3. **Zero Dynamic Dispatch**: Hot paths remain statically dispatched (`code_typed` audit in `test/runtests.jl`).
4. **AOT & Dependency Discipline**: `Project.toml` stays zero hard-dependency; changes must compile cleanly under `juliac --experimental --trim=safe`. Revise is a weakdep only, loaded via `ext/StrataReviseExt.jl`, never by the core package or the trimmed binary.

## Verification Gates

- **Full suite:** `./run.sh test`
- **App gate:** `./run.sh app`, `./run.sh e2e-ui`, `./run.sh trim`, `./run.sh gallery-trim`, `./run.sh showcase-trim`, `./run.sh rga-trim`, `./run.sh vacuum-trim`, `./run.sh vtools-trim`, `./run.sh plife-trim`, `./run.sh hmi-trim`, `./run.sh studio-trim`, and `./run.sh shm-lab-trim`
- **Benchmarks (perf claims):** `./run.sh bench`, `./run.sh bench-backends`
- **Quality & lab routines:** `./run.sh crap` (Core CRAP ≤ 30), `./run.sh mutate <src/file.jl>` (opt-in scoped mutation testing)

## References

- Domain ontology & ubiquitous language: [`docs/ONTOLOGY.md`](docs/ONTOLOGY.md)
- Routine triggers & module map: [`.agents/rules/test-map.md`](.agents/rules/test-map.md)
- Architecture Decision Records: [`docs/adr/0001-static-dispatch-drawlist-aot.md`](docs/adr/0001-static-dispatch-drawlist-aot.md), [`docs/adr/0002-flat-layout-retained-widget-state.md`](docs/adr/0002-flat-layout-retained-widget-state.md), [`docs/adr/0003-snapshot-bridge-and-engineering-plots.md`](docs/adr/0003-snapshot-bridge-and-engineering-plots.md), [`docs/adr/0004-app-shell-themes-tables.md`](docs/adr/0004-app-shell-themes-tables.md), [`docs/adr/0005-textures-heatmaps-png-and-atlas-cache.md`](docs/adr/0005-textures-heatmaps-png-and-atlas-cache.md), [`docs/adr/0006-controls-typography-canvas.md`](docs/adr/0006-controls-typography-canvas.md), [`docs/adr/0007-plots-v3-chrome-and-io-poll.md`](docs/adr/0007-plots-v3-chrome-and-io-poll.md), [`docs/adr/0008-desktop-layouts-tree-and-editor.md`](docs/adr/0008-desktop-layouts-tree-and-editor.md), [`docs/adr/0009-docking-multiwindow-crossplatform.md`](docs/adr/0009-docking-multiwindow-crossplatform.md), [`docs/adr/0010-shared-memory-worker-bridge.md`](docs/adr/0010-shared-memory-worker-bridge.md), [`docs/adr/0011-engineer-dev-mode-and-live-attach.md`](docs/adr/0011-engineer-dev-mode-and-live-attach.md), [`docs/adr/0012-desktop-polish-widgets-and-ergonomics.md`](docs/adr/0012-desktop-polish-widgets-and-ergonomics.md), [`docs/adr/0013-qt-ergonomics-assets-and-shm-v2.md`](docs/adr/0013-qt-ergonomics-assets-and-shm-v2.md), [`docs/adr/0014-dynamic-unicode-hidpi-and-packaging.md`](docs/adr/0014-dynamic-unicode-hidpi-and-packaging.md)
