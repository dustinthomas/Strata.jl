# Strata Test & Verification Map

## Routine triggers (`path` ∩ `claim`)

| Signal (Path Modified or Claim Made) | Required Verification Command(s) |
| :--- | :--- |
| `src/**`, `test/**`, `Project.toml` | `./run.sh test` and `./run.sh app` |
| `src/**`, `examples/demo.jl`, `scripts/build_trimmed.jl`, `Project.toml` | `./run.sh trim` |
| `src/gl_backend.jl`, `examples/demo.jl` (GL changes) | `julia --startup-file=no --project=. examples/demo.jl --headless --backend=gl --scene=4 --frames=10` |
| `src/tiled_rasterizer.jl` | `julia -t auto --startup-file=no --project=. examples/demo.jl --headless --backend=tiled --scene=4 --frames=10` |
| `scripts/**`, `run.sh`, `.github/workflows/**` | Run touched `./run.sh` subcommand(s) + `./run.sh test` |
| `scripts/crap_score.jl`, `tools/mutate/mutate.jl` | `./run.sh crap` and `./run.sh mutate src/drawlist.jl --func=hit_test` |
| `docs/specs/milestone-*.md` | `./run.sh test` (`Milestone Spec & Slice Plan Gate`) |
| New Core subsystem or public seam | Update [`docs/ONTOLOGY.md`](docs/ONTOLOGY.md) and mark for periodic owner review |
| Refactor / complexity hotspots | `./run.sh crap` (flag methods with `CRAP > 30`) |
| Claim: `"faster"`, `"optimized"`, `"zero-alloc"`, `"FPS"`, `"TTFF"` | `./run.sh bench` and/or `./run.sh bench-backends` |
| Claim: `"mutation-hardened"` | `./run.sh mutate <src/file.jl>` (`tools/mutate/mutate.jl`) via `/mutate` |

## Production → Tests Mapping

| Production File | Primary Testsets / Gates |
| :--- | :--- |
| `src/types.jl` | `isbits` layout tests + Dependency Rule (`test/runtests.jl`) |
| `src/snapshot.jl` | Triple-buffered SPSC `SnapshotBridge{T}`, 0-alloc + `code_typed` (`test/test_snapshot.jl`) |
| `src/font.jl` | Primitive glyph rasterization + Dependency Rule (`test/runtests.jl`) + `test/visual_regression.jl` |
| `src/font_atlas.jl` | Pure `SDFFontAtlas` data, 0-alloc `measure_text_width`, `draw_sdf_*!` + Dependency Rule (`test/runtests.jl`) |
| `src/drawlist.jl` | Clipping, `hit_test`, `code_typed` static dispatch + Dependency Rule (`test/runtests.jl`) |
| `src/widgets.jl` | Composite widget `draw!` dispatch + Dependency Rule (`test/runtests.jl`) + `test/visual_regression.jl` |
| `src/ui_state.jl`, `src/layout_engine.jl`, `src/ui_containers.jl` | Flat 2-pass layout, `WidgetStateStore`, `ScrollArea`, `SplitPane`, 0-alloc + `code_typed` (`test/test_layout_engine.jl`, `test/scroll_split_tests.jl`, `test/runtests.jl`) |
| `src/ui_overlays.jl`, `src/ui_widgets.jl` | `OverlayQueue`, `TextBuffer`, `FocusState`, `Dropdown`, `TabBar`, `Slider`, `Checkbox`, `Toggle`, `begin_context_menu!`, `ui_tooltip!`, 0-alloc + `code_typed` (`test/test_input_focus.jl`, `test/overlay_widgets_tests.jl`, `test/test_modal_textarea.jl`, `test/test_menus_plotv2.jl`) + `./run.sh mutate src/ui_widgets.jl --func=text_buffer` |
| `src/ui_plots.jl` | Pure Core 2D `ui_plot!` (line/bar/scatter, log10 Y, Dual-Y, `StripBuffer`, 100k min-max decimation, `PlotLinkGroup`, `C1`/`C2` cursors), `draw_sdf_sci!`, `draw_sdf_log10_tick!`, 0-alloc + `code_typed` (`test/test_plots.jl`, `test/test_plots_v3.jl`, `test/test_menus_plotv2.jl`) |
| `src/ui_chrome.jl`, `src/settings.jl` | Workstation Chrome (`MenuBar`, `StatusBar`, `begin_section!`, `ToastQueue`, `shortcut_pressed`) & trim-safe INI `SettingsStore` (`test/test_chrome_settings.jl`) |
| `src/io_poll.jl` | Trim-safe POSIX `poll()` TCP/UDP/Linux Serial (`termios`) adapter (`test/test_io_poll.jl`) |
| `src/ui_desktop.jl`, `src/ui_code_editor.jl` | Phase B Desktop UI (`Grid`, `Form`, `StyleStack`, `Tree`, `ComboBox`, `ColorPicker`, `CommandPalette`, `CodeEditor`) (`test/test_desktop_ui.jl`, `test/test_code_editor.jl`) |
| `src/ui_dock.jl`, `src/ui_file_dialog.jl`, `src/platform.jl`, `src/multi_window.jl` | Milestone 8 Docking (`DockSpace`), Cross-Platform & `ui_file_dialog!`, OS Multi-Window `WindowManager` (`test/test_docking.jl`, `test/test_platform_dialogs.jl`, `test/test_multi_window.jl`) |
| `src/shm_protocol.jl`, `src/shm_bridge.jl`, `examples/shm_workbench/**`, `examples/shm_worker.jl` | Milestone 9 Zero-Copy Shared-Memory Worker Bridge & `ShmWorkbench` (`test/test_shm_bridge.jl`, `test/test_shm_example.jl`, `./run.sh shm-lab-trim`) |
| `src/dev_state.jl`, `src/ui_dev.jl` | Milestone 10 Core Dev Mode Overlay, Input Masking, Overrides & `dev_knob!` (`test/test_dev_mode.jl`, `./run.sh visual-check`) |
| `src/ui_designer.jl`, `src/sgui_format.jl`, `src/sgui_codegen.jl` | Milestone 10 Visual UI Builder `DesignScene`, `SGUI1`, Live Codegen & `dev_slot!` (`test/test_designer.jl`, `test/test_sgui_codegen.jl`) |
| `src/dev_protocol.jl`, `src/dev_bridge.jl` | Milestone 10 `DevCodec`, `DevServer`, `DevClient` Live Attach (`test/test_dev_protocol.jl`, `test/test_dev_live_e2e.jl`) |
| `scripts/capture_ui_snapshots.jl` | Headless CPU + OpenGL 3.3 Core PNG Snapshot Harness (`./run.sh visual-check`) |
| `scripts/e2e_ui_replay.jl` | Deterministic Multi-Frame Synthetic `InputState` E2E Replay Harness (`./run.sh e2e-ui`) |
| `src/**` (Milestone 11 Desktop Polish) | `test/test_m11_cursors_disabled.jl`, `test/test_m11_anim_shadow.jl`, `test/test_m11_theme_custom.jl`, `test/test_m11_widgets.jl`, `test/test_m11_plot_v4_knob.jl`, `test/test_m11_ergonomics.jl` |
| `src/**` (Milestone 12 Qt Ergonomics, Assets & `ShmBridge v2`) | `test/test_m12_text_editing.jl`, `test/test_m12_dnd_window.jl`, `test/test_m12_assets_markdown.jl`, `test/test_m12_qt_widgets.jl`, `test/test_m12_table_v2.jl`, `test/test_m12_shm_v2.jl`, `./run.sh gallery-trim`, `./run.sh shm-lab-trim` |
| `src/**` (Milestone 13 Dynamic UTF-8, HiDPI, CI & Packaging) | `test/test_m13_unicode_atlas.jl`, `test/test_m13_hidpi.jl`, `test/test_platform_dialogs.jl`, `./run.sh package gallery` |
| `examples/showcase.jl`, `examples/showcase/**` | Complete Platform Showcase (M1–M13 + `SpriteQuad`, `0 B/frame`, `--trim=safe`) (`test/test_showcase_example.jl`, `./run.sh showcase-trim`) |
| `scripts/docker_distro_matrix.sh`, `docker/verify_in_container.sh` | 6-Distro Linux Docker Verification Matrix (`./run.sh distro-test [all\|rocky\|debian\|ubuntu\|fedora\|arch\|opensuse]`) |
| `examples/studio_inspector.jl`, `examples/studio_inspector/**` | `Strata Studio / Inspector` (`test/test_studio_example.jl`, `./run.sh studio-trim`) |
| `src/ui_heatmap.jl` | Pure Core colormaps (`CMAP_*`), `update_heatmap!`, `ui_image!`, `ui_heatmap!`, 0-alloc + `code_typed` (`test/test_heatmap.jl`) |
| `src/ui_table.jl` | Virtualized sortable `begin_table!` / `table_row!` / `end_table!` (10k rows, header sort, row selection), 0-alloc + `code_typed` (`test/test_table.jl`) |
| `src/ttf_atlas.jl`, `src/png_export.jl` | `FreeType` font loading + SDF disk cache + trim-safe `export_png` (`test/test_png_cache.jl`, `test/runtests.jl`) |
| `src/rasterizer.jl` | Primitive rasterizer + Dependency Rule (`test/runtests.jl`) + `test/visual_regression.jl` + `./run.sh app` |
| `src/tiled_rasterizer.jl` | Exact pixel parity + 0-alloc single-thread (`test/runtests.jl`) + `test/visual_regression.jl` |
| `src/gl_backend.jl` | `MeshBuffer` tessellation, scissor batches, 0-alloc, `code_typed` (`test/runtests.jl`) |
| `src/sdl_events.jl`, `src/sdl.jl`, `src/app_shell.jl`, `src/demo_scenes.jl`, `examples/demo.jl` | 56-byte SDL2 event decoding (`test/test_input_focus.jl`), `run_app!` & HiDPI (`test/test_app_shell.jl`), steady-state 0-alloc (`test/runtests.jl`), `./run.sh app`, `./run.sh trim` |
| `src/live_edit.jl`, `ext/StrataReviseExt.jl`, `run_live!` | REPL live editing (`test/test_live_edit.jl`). Revise is a weakdep of the package and a test dep in `test/Project.toml`. `Pkg.test` and `./run.sh test` run the e2e in an isolated child (`Base.julia_cmd()`); the main test process does not load Revise. Steady `run_live!` frames are 0 bytes. `wm_poll_events!` records the timeout argument before the headless return, and the live call passes `h.poll_timeout_ms`. `run_app!` stays `0 B/frame`; `--trim=safe` must not load Revise. |
| `examples/rga_viewer.jl`, `examples/rga/**` | RGA parser, leak-check physics, Core `ui_plot!`, `begin_table!` / `table_row!` / `end_table!`, `run_app!`, `0 B/frame` (`test/test_rga_example.jl`, `./run.sh rga-trim`) |
| `examples/vacuum_monitor.jl`, `examples/vacuum/**` | `SnapshotBridge{VacuumSnapshot}`, Core `ui_plot!`, `run_app!`, `Z_MODAL`, `ui_text_area!`, `0 B/frame` (`julia -t 4 test/test_vacuum_example.jl`, `./run.sh vacuum-trim`) |
| `examples/vacuum_tools.jl`, `examples/vacuum_tools/**` | Vacuum unit converter (`Torr/mbar/Pa/atm/psi/mTorr`), gauge ranges, `begin_table!` / `table_row!` / `end_table!`, Plot v2, `0 B/frame` (`test/test_vtools_example.jl`, `./run.sh vtools-trim`) |
| `examples/particle_life.jl`, `examples/particle_life/**` | 6-species ParticleLife over `SnapshotBridge{PLifeSnapshot}`, `ui_heatmap!`, `export_png`, `0 B/frame` (`julia -t 4 test/test_plife_example.jl`, `./run.sh plife-trim`) |
| `examples/process_hmi.jl`, `examples/process_hmi/**` | Vacuum & Thermal P&ID Process HMI (`ui_canvas!`, `ui_gauge!`, `ui_led!`, `ui_spinbox!`, `ui_segmented!`, `ui_icon_button!`, `0 B/frame`) (`test/test_hmi_example.jl`, `./run.sh hmi-trim`) |

## Guardrail: Live Simulations in `juliac --trim=safe` & `run_app!`

- Never spawn background Julia `Task`s (`Threads.@spawn` / `Task(fn)`) in `juliac --trim=safe` `@main` entrypoints: Julia 1.12 `--trim=safe` trims C `start_task` → `jl_apply_generic` dispatch, causing spawned tasks to fail silently with `Core.MethodError` until `wait()`. Drive trimmed live simulations/telemetry via `run_app!(...; step_fn = ...)` over `SnapshotBridge` (`0 B/frame`), keep interactive and headless stepping unified, and verify `sim_steps_delta >= frames` (plus `particles_moved=1`) directly on the compiled trimmed binary in `run.sh`.
- For non-trimmed multi-threaded producer loops paired with `run_app!`, never use Julia's `sleep()` (libuv timers starve when Thread 1 stays in SDL/GL C loops); use POSIX `ccall(:usleep, Cint, (UInt32,), ...)`.
- **Milestone Spec & Slice Plan Parity:** Every `docs/specs/milestone-<N>-<slug>.md` MUST have a companion `docs/specs/milestone-<N>-slices.md` containing a Mermaid `flowchart` DAG and all five `slice-plan` fields (`Vertical Goal`, `Pre-Agreed Public Seam`, `Depends On`, `File Ownership`, `Verification Oracle`), enforced mechanically by `test/runtests.jl`.
- **UI & Layout Authoring Guardrails:** Follow [`.agents/rules/ui-layout-guardrails.md`](.agents/rules/ui-layout-guardrails.md) whenever editing Core widgets (`src/ui_*.jl`, `src/layout_engine.jl`) or app UIs (`examples/**/*.jl`).
