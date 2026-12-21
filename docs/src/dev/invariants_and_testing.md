```@meta
CurrentModule = Strata
```

# [Invariants & Testing](@id dev_invariants)

## Four Hard Invariants

1. **Concrete `isbits` Types:** Coordinates are `Float32`, colors are packed ARGB8888 `UInt32`; primitives, [`GlyphMetric`](@ref), [`Vertex`](@ref), [`BatchCmd`](@ref), [`LayoutNode`](@ref), and 36-byte [`DrawCommand`](@ref) structs remain `isbits`.
2. **Zero Steady-State Allocations (`@allocated == 0`):** `step_demo!`, `begin_frame!`, `end_frame!`, `tessellate!`, `execute!`, and `render_demo!` allocate `0` bytes per frame.
3. **Zero Dynamic Dispatch (`code_typed`):** Hot paths are statically dispatched with concrete return types and zero `jl_apply_generic` calls.
4. **Minimal Dependencies (JLLs Only) & `--trim=safe`:** Root `Project.toml` allows only `SDL2_jll` and `FreeType2_jll` in `[deps]` (no other runtime dependencies), and all 10 apps are targeted for `juliac --experimental --trim=safe`.

## Verification Gates

| Command | Gate |
| :--- | :--- |
| `julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'` | Standard Julia `Pkg.test()` runner |
| `./run.sh test` | Unit, `isbits`, layout, `code_typed` dispatch, Dependency Rule, Spec/Slice parity |
| `./run.sh app` | Golden visual regression + headless CPU `0 B/frame` |
| `./run.sh visual-matrix` | Run 192 responsive UI cases. Add `--cpu-only` for CI or `--snapshots` for PNG exports. |
| `./run.sh visual-check` | Render 13 CPU & OpenGL 3.3 Core PNG snapshots (9 CPU + 4 GL; `--cpu-only` writes the 9 CPU snapshots for headless CI) |
| `./run.sh docs` | `Documenter.jl` (`checkdocs = :exports`, `doctest = true`, `warnonly = false`) |
| `./run.sh crap` | Per-method CRAP score (`Core CRAP <= 30`) |
| `./run.sh mutate <src/file.jl>` | Scoped AST mutation testing |
| `./run.sh trim` .. `./run.sh shm-lab-trim` | Standalone `--trim=safe` binary builds + headless smoke checks |
| `./run.sh distro-test` | Docker verification across 6 Linux distros + cross-distro binary portability |

## Verified Linux Distributions

All 6 major Linux distributions are verified in Docker (`./run.sh distro-test all`) across `LIBSDL2`/`LIBFREETYPE` + TrueType SDF fonts, `Pkg.test()`, `./run.sh test`, `./run.sh app`, `Xvfb` Mesa `llvmpipe` OpenGL 3.3 Core (`./run.sh visual-check`), `--trim=safe` AOT builds, live `DevClient` attach, and cross-distro Rocky Linux 9 (`glibc 2.34`) portable binary execution:

| Distro | Image | `glibc` |
| :--- | :--- | :---: |
| **Rocky Linux 9** | `rockylinux:9` | `2.34` |
| **Debian 12 (Bookworm)** | `debian:12` | `2.36` |
| **Ubuntu 24.04 LTS** | `ubuntu:24.04` | `2.39` |
| **Fedora 41** | `fedora:41` | `2.40` |
| **Arch Linux** | `archlinux:latest` | `2.44` |
| **openSUSE Tumbleweed** | `opensuse/tumbleweed:latest` | `2.44` |

## What to run for a change

Run `./run.sh test` for any change under `src/`, `test/`, or `Project.toml`, and add the rows below that match the path or the claim. UI edits also follow [UI & Layout Guardrails](@ref dev_ui_guardrails).

| Signal (path or claim) | Command |
| :--- | :--- |
| `src/**`, `test/**`, `Project.toml` | `./run.sh test` and `./run.sh app` |
| `src/**`, `examples/demo.jl`, `scripts/build_trimmed.jl`, `Project.toml` | `./run.sh trim` |
| `src/gl_backend.jl`, `examples/demo.jl` (GL changes) | `julia --startup-file=no --project=. examples/demo.jl --headless --backend=gl --scene=4 --frames=10` |
| `src/tiled_rasterizer.jl` | `julia -t auto --startup-file=no --project=. examples/demo.jl --headless --backend=tiled --scene=4 --frames=10` |
| `scripts/**`, `run.sh`, `.github/workflows/**` | Touched `./run.sh` subcommand(s) and `./run.sh test` |
| `docs/**`, docstrings in `src/**` | `./run.sh docs` |
| `scripts/crap_score.jl`, `tools/mutate/mutate.jl` | `./run.sh crap` and `./run.sh mutate src/drawlist.jl --func=hit_test` |
| `docs/specs/milestone-*.md` | `./run.sh test` (Milestone Spec & Slice Plan Gate) |
| New Core subsystem or public seam | Update [`docs/ONTOLOGY.md`](https://github.com/dustinthomas/Strata.jl/blob/master/docs/ONTOLOGY.md) |
| Refactor or complexity hotspots | `./run.sh crap` (flag methods with `CRAP > 30`) |
| Claim: faster, optimized, zero-alloc, FPS, or TTFF | `./run.sh bench` and/or `./run.sh bench-backends` |
| Claim: mutation-hardened | `./run.sh mutate <src/file.jl>` |

## Production file to test

| Production file | Tests |
| :--- | :--- |
| `src/types.jl` | `isbits` layout and the dependency rule in `test/runtests.jl` |
| `src/snapshot.jl` | `test/test_snapshot.jl` (SPSC `SnapshotBridge`, 0-alloc, `code_typed`) |
| `src/font.jl` | `test/runtests.jl`, `test/visual_regression.jl` |
| `src/font_atlas.jl` | `test/runtests.jl` (`SDFFontAtlas`, `measure_text_width`, `draw_sdf_*!`) |
| `src/drawlist.jl` | `test/runtests.jl` (clipping, `hit_test`, `code_typed`) |
| `src/widgets.jl` | `test/runtests.jl`, `test/visual_regression.jl` |
| `src/ui_state.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_accessibility.jl` | `test/test_layout_engine.jl`, `test/scroll_split_tests.jl`, `test/runtests.jl` |
| `src/ui_glass.jl` | `test/test_glass.jl` (`test/glass/test_glass_api.jl`) |
| `src/ui_overlays.jl`, `src/ui_widgets.jl` | `test/test_input_focus.jl`, `test/overlay_widgets_tests.jl`, `test/test_modal_textarea.jl`, `test/test_menus_plotv2.jl` |
| `src/ui_plots.jl` | `test/test_plots.jl`, `test/test_plots_v3.jl`, `test/test_menus_plotv2.jl` |
| `src/ui_chrome.jl`, `src/settings.jl` | `test/test_chrome_settings.jl` |
| `src/io_poll.jl` | `test/test_io_poll.jl` |
| `src/ui_desktop.jl`, `src/ui_code_editor.jl` | `test/test_desktop_ui.jl`, `test/test_code_editor.jl` |
| `src/ui_dock.jl`, `src/ui_file_dialog.jl`, `src/platform.jl`, `src/multi_window.jl` | `test/test_docking.jl`, `test/test_platform_dialogs.jl`, `test/test_multi_window.jl` |
| `src/shm_protocol.jl`, `src/shm_bridge.jl`, `examples/shm_workbench/**`, `examples/shm_worker.jl` | `test/test_shm_bridge.jl`, `test/test_shm_example.jl`, `./run.sh shm-lab-trim` |
| `src/dev_state.jl`, `src/ui_dev.jl` | `test/test_dev_mode.jl`, `./run.sh visual-check` |
| `src/ui_designer.jl`, `src/sgui_format.jl`, `src/sgui_codegen.jl` | `test/test_designer.jl`, `test/test_sgui_codegen.jl` |
| `src/dev_protocol.jl`, `src/dev_bridge.jl` | `test/test_dev_protocol.jl`, `test/test_dev_live_e2e.jl` |
| `scripts/capture_ui_snapshots.jl` | `./run.sh visual-check` |
| `scripts/e2e_ui_replay.jl` | `./run.sh e2e-ui` |
| `src/**` (Milestone 11 desktop polish) | `test/test_m11_cursors_disabled.jl`, `test/test_m11_anim_shadow.jl`, `test/test_m11_theme_custom.jl`, `test/test_m11_widgets.jl`, `test/test_m11_plot_v4_knob.jl`, `test/test_m11_ergonomics.jl` |
| `src/**` (Milestone 12 ergonomics, assets, `ShmBridge` v2) | `test/test_m12_text_editing.jl`, `test/test_m12_dnd_window.jl`, `test/test_m12_assets_markdown.jl`, `test/test_m12_qt_widgets.jl`, `test/test_m12_table_v2.jl`, `test/test_m12_shm_v2.jl`, `./run.sh gallery-trim`, `./run.sh shm-lab-trim` |
| `src/**` (Milestone 13 Unicode, HiDPI, packaging) | `test/test_m13_unicode_atlas.jl`, `test/test_m13_hidpi.jl`, `test/test_platform_dialogs.jl`, `./run.sh package gallery` |
| `examples/fab.jl`, `examples/fab/**` | `test/test_table.jl`, `./run.sh fab-trim`, `./run.sh visual-matrix` |
| `examples/meridian.jl`, `examples/meridian/**` | `test/test_showcase_example.jl`, `./run.sh meridian-trim` |
| `examples/showcase.jl`, `examples/showcase/**` | `test/test_showcase_example.jl`, `./run.sh showcase-trim` |
| `scripts/docker_distro_matrix.sh`, `docker/verify_in_container.sh` | `./run.sh distro-test` (`all`, `rocky`, `debian`, `ubuntu`, `fedora`, `arch`, `opensuse`) |
| `examples/studio_inspector.jl`, `examples/studio_inspector/**` | `test/test_studio_example.jl`, `./run.sh studio-trim` |
| `src/ui_heatmap.jl` | `test/test_heatmap.jl` |
| `src/ui_table.jl` | `test/test_table.jl` |
| `src/ttf_atlas.jl`, `src/png_export.jl` | `test/test_png_cache.jl`, `test/runtests.jl` |
| `src/rasterizer.jl` | `test/runtests.jl`, `test/visual_regression.jl`, `./run.sh app` |
| `src/tiled_rasterizer.jl` | `test/runtests.jl`, `test/visual_regression.jl` |
| `src/layer_cache.jl` | `test/test_layer_cache.jl`, `./run.sh trim` |
| `src/gl_backend.jl` | `test/runtests.jl` (tessellation, scissor batches, 0-alloc, `code_typed`) |
| `src/gpu_shaders.jl`, `src/gpu_export.jl` | `test/test_gpu_export.jl` (ES 3.00/GL 3.30 parity, `SGCB` v1.0 format, round-trip, `0 B/frame`, `code_typed`) |
| `src/sdl_events.jl`, `src/sdl.jl`, `src/app_shell.jl`, `src/demo_scenes.jl`, `examples/demo.jl` | `test/test_input_focus.jl`, `test/test_app_shell.jl`, `test/runtests.jl`, `./run.sh app`, `./run.sh trim` |
| `src/live_edit.jl`, `ext/StrataReviseExt.jl`, `run_live!` | `test/test_live_edit.jl`. Revise is a weakdep of the package and a test dep in `test/Project.toml`. `Pkg.test` and `./run.sh test` run the e2e in an isolated child (`Base.julia_cmd()`); the main test process does not load Revise. Steady `run_live!` frames are 0 bytes. `wm_poll_events!` records the timeout argument before the headless return, and the live call passes `h.poll_timeout_ms`. `run_app!` stays `0 B/frame`; `--trim=safe` must not load Revise. |
| `examples/rga_viewer.jl`, `examples/rga/**` | `test/test_rga_example.jl`, `./run.sh rga-trim` |
| `examples/vacuum_monitor.jl`, `examples/vacuum/**` | `julia -t 4 test/test_vacuum_example.jl`, `./run.sh vacuum-trim` |
| `examples/vacuum_tools.jl`, `examples/vacuum_tools/**` | `test/test_vtools_example.jl`, `./run.sh vtools-trim` |
| `examples/particle_life.jl`, `examples/particle_life/**` | `julia -t 4 test/test_plife_example.jl`, `./run.sh plife-trim` |
| `examples/process_hmi.jl`, `examples/process_hmi/**` | `test/test_hmi_example.jl`, `./run.sh hmi-trim` |
| `examples/starship_console.jl`, `examples/starship_console/**` | `test/test_gallery.jl`, `./run.sh starship-trim` |

## Trimmed live simulations

- Do not spawn Julia `Task`s (`Threads.@spawn` or `Task(fn)`) inside a `juliac --trim=safe` `@main` entrypoint. Julia 1.12 `--trim=safe` trims `start_task` to `jl_apply_generic`, so a spawned task fails with `Core.MethodError` until `wait()`. Drive trimmed simulations through `run_app!(...; step_fn = ...)` on a `SnapshotBridge`, and check `sim_steps_delta >= frames` on the compiled binary.
- For a non-trimmed producer thread next to `run_app!`, do not call Julia `sleep()`. A libuv timer stalls while thread 1 stays inside an SDL or OpenGL C loop. Use POSIX `ccall(:usleep, Cint, (UInt32,), ...)`.
- Every `docs/specs/milestone-<N>-<slug>.md` has a companion `docs/specs/milestone-<N>-slices.md` with a Mermaid `flowchart` and the fields `Vertical Goal`, `Pre-Agreed Public Seam`, `Depends On`, `File Ownership`, and `Verification Oracle`. `test/runtests.jl` checks those headings.

## Local Linux verification

Use a separate topic worktree per candidate. Install Python 3.9+ for the local
scheduler (standard library only), prepare the Julia environment as described
in CONTRIBUTING.md, and make sure the checkout has an origin/master ref.
The ordinary Julia and Windows entry points remain independent of Python.

| Command | Scope |
| :--- | :--- |
| `./run.sh check-fast` | Pre-push hygiene and scheduler regression tests |
| `./run.sh check-affected` | Fast checks plus known standalone examples and their trims, or docs for prose under docs/src. Unknown, shared, or empty changes expand to the full plan. |
| `./run.sh check-full` | Fast checks, uninstrumented suite, PNG bounds, sharded coverage with visual regression, Core CRAP, app, visual check, E2E replay, docs, seven example suites and all eleven Linux CI trims |
| `./run.sh check-integration` | Full plan plus parallel Pkg.test() shards. Requires a clean checkout. |

Use `--dry-run` to inspect a plan. The defaults are `--slots 8 --jobs 4 --shards 3 --timeout 1800`.
Slots limit concurrent work within one checkout. Standard test workers and the
four-thread examples reserve multiple slots. Trim builds share a two-build
limit. Each gate has its own temporary and cache directories. Allow a working
OpenGL display for the full local run. Run only one full candidate at a time
on a host with shared graphics or IPC resources. Review and focused checks
in independent worktrees can continue while it runs.

Each run writes logs and an atomically updated `build/verification/<run>/result.json`.
Only a passed full or integration report from a clean checkout at the intended
commit qualifies as local candidate evidence. A timed-out process, missing
trace, failed dependency, interrupted run, or changed source invalidates it.
The affected plan can reuse fingerprint-verified trim builds. Full and
integration runs rebuild them. No prior test verdict is reused.
Set `STRATA_TEST_TIMINGS=1` for per-file timings outside the scheduler.

For parallel development, agree on public interfaces and file ownership first.
Freeze each candidate before independent review. Test combined changes in an
isolated integration worktree and repeat verification when the candidate changes.
Record native Windows results separately at the same commit using
`run.ps1 gauntlet`. A Linux report covers Linux only.

Linux pull requests run Julia 1.12 Pkg.test() and direct coverage shards.
Mainline pushes and manual dispatches also run the uninstrumented direct
suite and informational Julia 1.13 jobs. All events retain PNG bounds,
example, visual, trim and Core CRAP checks.

## Responsive visual matrix

Run `./run.sh visual-matrix` after changing the dashboard, responsive controls,
theme density or rasterizers. Each of six scenes covers 32 combinations.
Relay checks responsive cards and actions. Meridian checks KPI placement,
sparkline bounds and the chart-to-site-list transition. The equipment scene
combines a constrained validation message, text input, filter popup and
virtualized rows. Its popup stays inside the viewport while the validation
message stays visible. Fab operations checks aligned header and body cells,
pinned identifiers and reachable row actions after horizontal scrolling.

The surface scene checks all nine roles in one or three columns.
The motion scene exercises staggered entry, adjacent dock targets, reversals,
reduced motion and redraws stopping on the final frame.
The 192 cases cover four logical windows
(480×800, 1440×900, 1920×1080 and 2560×1440), all four UI densities and
both light and dark themes. CPU scale rotates through 1×, 1.25×, 1.5× and
2× so each width and density sees each scale. This is pairwise coverage.

Every case checks scene geometry, visible content,
zero steady-state layout allocations and exact CPU versus tiled pixels.
OpenGL runs at the actual display scale. Its reference is a separate CPU
render at the drawable dimensions. Mean absolute error across RGB channels
must stay below 5 on a 0–255 scale to allow for different edge smoothing.

Inspect `build/ui_matrix/results.csv` for scene names, dimensions and errors.
The column count describes grid tracks for dashboards and fields for tables.
`--snapshots` adds CPU and GL images to that directory and can use over
1 GB. Existing golden files are never rewritten.
