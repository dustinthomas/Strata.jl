# Changelog

Unlinked issue numbers (`#N`) in `0.2.0` point to the pre-public development archive and do not resolve in this repository.

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.1] - 2026-12-10

### Added
- Particle Life flagship Showcase Gallery scene (`./run.sh plife`): 6 species on a 0 B/step spatial grid with glowing trails, an interactive attraction/repulsion matrix, and presets ([#74](https://github.com/dustinthomas/Strata.jl/pull/74)).
- Glassmorphism Starship Console Showcase Gallery scene (`./run.sh starship`): `GlassStyle` frosted panels over a starfield with warp/thruster controls, power allocation, radar, and alert states ([#74](https://github.com/dustinthomas/Strata.jl/pull/74)).
- `ui_slider!(...; is_int)` keyword for integer sliders with a safe readout, and a `starship-trim` target in the CI trim matrix ([#74](https://github.com/dustinthomas/Strata.jl/pull/74)).

### Changed
- Showcase Gallery recordings are now crisp 1.5x HiDPI captures at each scene's native aspect ratio instead of fuzzy, squeezed 960x540 clips ([#73](https://github.com/dustinthomas/Strata.jl/pull/73)).
- The Periodic Table Element Viewer now shows all 118 elements (Periods 1–7 plus the Lanthanides 57–71 and Actinides 89–103) on square, non-stretched tiles, with live phase counts summing to 118 ([#73](https://github.com/dustinthomas/Strata.jl/pull/73), [#75](https://github.com/dustinthomas/Strata.jl/pull/75)).

## [0.3.0] - 2026-12-10

### Added
- Frosted-glass ("glassmorphism") rendering with a public API: `GlassStyle`, `glass_style`, `draw_glass!`, `begin_glass_panel!`, `ui_glass_panel!`, `NODE_GLASS_PANEL`, and the primitives `GradientFill`, `GradientStroke`, `DropShadow`, `GlowRect`, `BackdropBlur`, `RoundedClip`, `set_rounded_clip!`. The OpenGL 3.3 backend draws gradient fills, specular rims, analytic SDF shadow/glow, rounded clipping, and a Dual Kawase backdrop blur; the CPU and Tiled backends draw the same glass with analytic shadow/glow, a bounding-box rounded clip, and a tint fallback instead of blur. Steady-state frames allocate 0 bytes and the API is `--trim=safe` ([#55](https://github.com/dustinthomas/Strata.jl/pull/55), [#57](https://github.com/dustinthomas/Strata.jl/pull/57), [#59](https://github.com/dustinthomas/Strata.jl/pull/59), [#60](https://github.com/dustinthomas/Strata.jl/pull/60), [#61](https://github.com/dustinthomas/Strata.jl/pull/61), [#62](https://github.com/dustinthomas/Strata.jl/pull/62), [#66](https://github.com/dustinthomas/Strata.jl/pull/66), [#67](https://github.com/dustinthomas/Strata.jl/pull/67); [#54](https://github.com/dustinthomas/Strata.jl/issues/54)).
- Showcase Gallery in the docs: recorded interactive scenes (video) next to the exact example source they run, led by a new self-contained Periodic Table Element Viewer example (`./run.sh element-viewer`) ([#69](https://github.com/dustinthomas/Strata.jl/pull/69)).
- Informational Windows (`windows-latest`) and macOS (`macos-15`) CI workflows, both non-blocking ([#63](https://github.com/dustinthomas/Strata.jl/pull/63), [#52](https://github.com/dustinthomas/Strata.jl/pull/52)).

### Changed
- Windows OpenGL windows now enable `SDL_WINDOWS_DPI_SCALING` by default, so Strata renders at native HiDPI resolution instead of blurry OS-upscaled 1x ([#48](https://github.com/dustinthomas/Strata.jl/pull/48); [#45](https://github.com/dustinthomas/Strata.jl/issues/45)).
- OpenGL backend text edges are anti-aliased over about 1 px instead of about 2 px, so SDF text looks sharper ([#49](https://github.com/dustinthomas/Strata.jl/pull/49)).
- The GL backend snaps rect edges, stroke widths, and text origins to physical pixels, so the UI is sharper at fractional display scales; sub-pixel strokes draw as 1 physical pixel ([#50](https://github.com/dustinthomas/Strata.jl/pull/50)).
- `TextBuffer` undo/redo history is cleared on programmatic resets in numeric formatting, file dialog text, and combo/palette queries ([#64](https://github.com/dustinthomas/Strata.jl/pull/64); fixes [#14](https://github.com/dustinthomas/Strata.jl/issues/14)).
- Install and platform documentation refreshed: registry, development-branch and clone installs, per-OS prerequisites, a native Wayland note (`LocalPreferences.toml` with `[Strata] lib_source = "system"`), release bundle contents, and a glassmorphism user guide ([#70](https://github.com/dustinthomas/Strata.jl/pull/70)).

### Fixed
- Windows setup guide warns that the DLL override paths are placeholders and explains how to restore the bundled `SDL2_jll` / `FreeType2_jll` libraries after a bad override ([#44](https://github.com/dustinthomas/Strata.jl/pull/44); fixes [#43](https://github.com/dustinthomas/Strata.jl/issues/43)).
- Julia 1.13 compatibility in the test harness (IR audit helpers, `Test` testset API, precompile failure detection); the Julia 1.13 CI job now has the same native dependencies as the 1.12 job ([#68](https://github.com/dustinthomas/Strata.jl/pull/68)).

## [0.2.0] - 2026-12-09

**Pre-release.** Strata.jl is an early pre-release (0.x) moving quickly toward a stable 1.0. It is not yet recommended for production use: expect bugs, breaking changes, and frequent updates. Bug reports and feature requests are welcome on the [issue tracker](https://github.com/dustinthomas/Strata.jl/issues).

### Added
- `run_live!` reloads UI code in a running REPL window when Revise is loaded (`using Revise`, `Revise.includet`): steady frames allocate 0 bytes, `stop_live!` waits for the frame task including a sleep in user code, a recovered error is reported again if it comes back, and calling it without Revise hints to `using Revise`. The trimmed binary and `./run.sh demo` are not live paths.
- ShmWorkbench simulation menu: the trimmed UI switches the stock-Julia worker between the built-in wave field, a Lorenz attractor, Gray-Scott reaction-diffusion, and an FFTW spectrogram. DifferentialEquations and FFTW stay in `examples/shm_worker_env`, so the host binary stays `--trim=safe` and `0 B/frame`. Lorenz and Gray-Scott take `RK4` and `Euler` from `OrdinaryDiffEqLowOrderRK`, so DifferentialEquations 7 and 8 both step. A failed step names that error in the status bar. The instantiate hint is only for a missing package in that environment.
- Bundled fallback TrueType fonts (`DejaVuSans.ttf`, `DejaVuSansMono.ttf`, and `LICENSE` from DejaVu 2.37) in `assets/fonts/` so text renders out of the box after `Pkg.add("Strata")` and in `scripts/package_app.jl` bundles even when system fonts are absent.
- Local Windows tooling: `run.ps1`, `scripts/setup_windows_deps.ps1`, and `scripts/windows_gauntlet.ps1`.
- Standard Julia package formalization: `LICENSE` (Apache-2.0), `CONTRIBUTING.md`, `CHANGELOG.md`, `test/Project.toml` (`Pkg.test()` support), and `docs/Project.toml`.
- Complete standard Julia docstrings with `jldoctest` examples for the `Strata` module and all exported symbols.
- `Documenter.jl` documentation site (`docs/make.jl`, `docs/src/`) covering User Manual, Developer Guide, and categorized API Reference, plus `./run.sh docs` and `.github/workflows/docs.yml`.
- 6-distro Linux Docker verification suite (`./run.sh distro-test`, `.github/workflows/linux-matrix.yml`) covering Rocky Linux 9, Debian 12, Ubuntu 24.04, Fedora 41, Arch Linux, and openSUSE Tumbleweed (including cross-distro Rocky-9 binary portability, Fedora/Rocky/openSUSE TrueType font discovery, and `SDL_VIDEODRIVER=offscreen` headless GL fallback).
- Draggable split resize bars in `Strata Studio` (`Design` & `Attach` workspaces) and live `dev_slot!` hot-injection (`Push Target` / `Clear Target`) wired into `run_app!` and `ProcessHMI`.
- **Desktop Polish, Widgets & Ergonomics (`Milestone 11`):**
  - OS mouse cursor integration (`CursorKind`, `ui_cursor`, `ui_set_cursor!`), scoped `begin_disabled!` / `end_disabled!`, and `ui_needs_redraw` 60 Hz `--idle-wait` wakeups.
  - Smooth `hover_t` / `active_t` micro-animations, pure-Core layered drop shadows on `Z_POPUP` / `Z_MODAL`, `0.35s` hover-dwell `ui_tooltip!`, and zero-alloc `draw_sdf_text_ellipsis!`.
  - Theme presets (`compact_theme`, `high_contrast_theme`), `scale_theme`, `with_theme`, `Ctrl±`/`Ctrl+0` zoom, trim-safe `save_theme_ini` / `load_theme_ini`, and `AppConfig` custom font paths + `ui_scale`.
  - Six desktop widgets (`ui_separator!`, `ui_badge!`, `ui_radio_group!`, `ui_range_slider!`, `begin_popover!`/`end_popover!`, `ui_text_wrapped!`) plus rotary `ui_knob!`.
  - Plot v4 (`PLOT_STEP`, `PLOT_AREA`, `y_err` error bands, clickable legend series toggle, and offscreen `export_plot_png!`).
  - Zero-alloc `EditHistory` ring Undo/Redo (`Ctrl+Z`/`Ctrl+Y`) for `TextBuffer` and `CodeBuffer`, `code_buffer_find_next!`, 2D `ScrollArea`, resizable `TableState.col_widths`, full keyboard nav, and deterministic `./run.sh e2e-ui` replay harness.
  - Interactive 4-tab **Widget Gallery** (`./run.sh gallery` / `./run.sh gallery-trim`) showcasing all Milestone 11 widgets, Plot v4, themes, Undo/Redo, and live `ui_app_metrics!` telemetry.
- `shm_spawn_worker` optional `julia_flags` keyword (pass the parent's cache-relevant Julia flags to the worker) and `log_path` keyword (capture the worker's stderr to a file). Defaults are unchanged.
- `begin_table!` optional `filter::String = ""` keyword (cancels a pending inline edit immediately when the filter string changes, `0 B/frame`).
- `load_png` accepts a `max_idat` keyword to cap compressed image data (#80).
- **Qt Convenience Widgets, Tab Reorder & Standard Dialogs (`Milestone 12`):**
  - Flow-wrapping `begin_wrap!` / `end_wrap!` container (`NODE_WRAP`), animated `ui_spinner!`, clickable `ui_breadcrumbs!`, `SplitPane` double-click reset, `ui_confirm_dialog!`, `ui_input_dialog!`, and `DateValue` / `ui_date_picker!`.
  - Closable and drag-reorderable `ui_tab_bar!` with per-bar `ui_tab_closed_index`, `ui_tab_reorder_swap`, move-semantics `ui_tab_reorder_apply!`, and automatic active-tab tracking.
- **ShmBridge v2 (`Milestone 12`):**
  - Streaming shared-memory string table channel (`shm_publish_table!`, `shm_reader_table_cell`, `shm_reader_table_cell!`) with 4-byte-aligned cell strides and `0 B/frame` reads.
  - Async RPC slots (`RpcStatus`, `RPC_IDLE`, `RPC_RUNNING`, `RPC_DONE`, `RPC_FAILED`, `RPC_CANCELLED`, `ShmRpcState`, `shm_send_rpc!`, `shm_rpc_progress`, `shm_rpc_cancel!`, `shm_worker_update_rpc!`) requiring explicit non-zero `req_id`.
  - Trim-safe worker process supervision (`ShmWorkerProcess`, `shm_check_and_restart!`) and Model 2 worker sysimage builder (`./run.sh shm-sysimage`).
- Windows setup guide (`docs/src/windows_setup.md`), now covering `FreeType2_jll` default loading and trim-only `STRATA_LIBFREETYPE` (#102).
- `begin_table!` accepts an optional `row_key` so inline edits stay on the right record when rows move (#81).
- `load_png` accepts a `verify` keyword to turn off checksum checks (#84).
- On Windows, `IOPollEndpoint` now does non-blocking serial I/O on COM ports, including `COM10` and above, and on `PIPE_NOWAIT` named pipes (`io_open_serial!`, `io_poll_read!`, `io_write`, `io_close!`) (#92).
- `ShmBridge` now works on Windows (#91).
- `shm_rpc_call!` sends a shared-memory RPC and waits for its reply. `shm_send_rpc!` now refuses a new request on a slot until the previous reply has been read or cancelled, unless you pass `supersede = true`. Both are safe to call from several tasks or threads at once on the same bridge (#100).
- `SpriteQuad` and audio loading (`load_audio`); FIFOs and other non-regular files are refused, as are files over 64 MiB.

### Changed
- `SDL2_jll` and `FreeType2_jll` are now declared in `Project.toml` `[deps]` and loaded via `SDL2_jll.libsdl2` and `FreeType2_jll.libfreetype` by default so `Pkg.add("Strata")` works without system SDL2/FreeType packages; custom builds are configured via `Preferences.set_preferences!` on `Strata.SDL2_jll` / `Strata.FreeType2_jll` (`libsdl2_path` / `libfreetype_path` in `LocalPreferences.toml`, followed by a Julia restart). Standalone `--trim=safe` builds (`./run.sh trim`, `scripts/package_app.jl`) use a trim-only `lib_source = "system"` project to load system libraries and `STRATA_LIBFREETYPE` / `build\win-deps` directly without JLLs.
- `shm_spawn_worker` now always passes `--parent-pid=<host pid>` (the worker exits when the host dies).
- Interactive demo helpers (`DemoState`, `init_particles`, `step_demo!`, `build_demo_list!`, `render_demo!`, `render_demo_tiled!`, `record_frame_time!`) are no longer exported. Call them as `Strata.name` (#134).
- `load_png` now checks the CRC-32 of the IHDR, PLTE, IDAT, tRNS and IEND chunks and the zlib Adler-32 checksum by default, and refuses corrupt files that used to load. Pass `verify = false` to skip the checks (#84).
- POSIX shared-memory bridges are now created owner-only (0600). A stale bridge left by a crash of your own process is recovered automatically, and attaching to one owned by another user is refused (#91).
- `platform_temp_dir()` now validates `TMPDIR`/`TEMP`/`TMP` (absolute, existing, non-symlink, writable) and falls back to `/tmp` (`%SystemRoot%\Temp` on Windows); Linux now honors `TMPDIR` (#76).
- `begin_table!`/`table_row!` inline editing: Return/Escape only commit/cancel while the cell editor has keyboard focus; Escape is swallowed instead of quitting while an unfocused edit is pending; a pending edit is cancelled when the sort/filter changes or the edited cell's text shifts (#51, #52, #74).
- **`platform_is_dark_mode` Atomic `pipe2(O_CLOEXEC)` & `setsid` Escapee Cleanup:** Switched Linux probe pipe creation to `pipe2(O_CLOEXEC)` with read-end-only `O_NONBLOCK` to eliminate the fd-leak race window without making child stdout non-blocking, and added bounded Linux `/proc` process-tree and `_STRATA_PROBE_TAG` cleanup on timeout so grandchildren that escape via `setsid()` are terminated (#56).
- **`platform_is_dark_mode` Precedence, Timeout, Output Cap & Process-Group Hardening:** `STRATA_THEME` now takes precedence over `GTK_THEME`; added `timeout_ms` keyword argument (default `200` ms, `0` skips subprocesses) and bounded subprocess output cap (`max_bytes`, default `512` B) (#39); spawned OS theme probes via `posix_spawn` in an isolated process group (`POSIX_SPAWN_SETPGROUP`) with bounded `waitpid(WNOHANG)` reap and `-pgid` `SIGKILL`, ensuring `timeout_ms` holds unconditionally under delayed shell startup (#43), post-EOF lingering children (#44), and wrapper scripts with grandchildren (#45).
- **ShmBridge v2 Protocol & Validation:** Added additive table/RPC geometry fields to `ShmSpec` and `ShmLayout` (preserving v1 byte layout when zero), and hardened `shm_validate_header` and POSIX `shm_attach` against negative/overflowing dimensions and truncated shared-memory backings.
- **UI Typography & Layout Polish:** Scaled `Theme` typography (`font_sm=16`, `font_md=19`, `font_lg=28`, `panel_header_h=40`) and chrome (`34px` menu bar, `30px` menu rows, `28px` status bar), added zero-alloc numeric text measurement (`measure_int_width`, `measure_fixed2_width`, `measure_sci_width`, `measure_log10_tick_width`), eliminated text overlaps in `ui_gauge!`, `ui_plot!` (header/Y-label separation, tick thinning, co-located markers, `C1`/`C2` vs delta banner, dynamic hover readout), `ui_tooltip!`, dropdowns, and bundled apps, and regenerated all User Manual PNG/MP4 assets.
- `load_png` now refuses images over about 89.5 megapixels by default and caps compressed data, to stop decompression bombs. Pass larger `max_pixels`/`max_raw`/`max_idat` to allow bigger images (#80).
- **SDF Font Disk Cache Location & Fallback Hardening:** Moved the SDF font cache from `TMPDIR` to a per-user directory (`$XDG_CACHE_HOME/strata/sdf_cache` or `~/.cache/strata/sdf_cache` on Linux, `~/Library/Caches/Strata/sdf_cache` on macOS, `%LOCALAPPDATA%\Strata\sdf_cache` on Windows) with a `0700` temp fallback (`strata_sdf_cache_<uid>`) verified via `lstat` (real directory, owned by current UID, no group/other permission bits; fails closed and skips caching otherwise).

### Fixed
- `load_sdf_font` now refuses a FreeType library that isn't version 2.x with a clear error, instead of loading it with the wrong struct layout (#106).
- `platform_is_dark_mode` no longer returns an empty result when the probe's output exactly fills its read buffer (#88).
- Text drawn on colored backgrounds now picks whichever of white, dark or the fallback color has the highest WCAG 2.1 contrast, so it stays readable on mid-tone backgrounds (#60).
- Windows trim builds and CRAP coverage: `.exe` output suffix in `scripts/trim_build_helper.jl` (`build_trimmed_exe`) and case-insensitive Windows LCOV path normalization (`_norm_cov_key`) in `scripts/crap_score.jl`.
- On Windows, `platform_temp_dir()` now accepts UNC and `\\?\` temp paths, checks that its `%SystemRoot%\Temp` fallback exists and is writable, and raises a clear error when no usable temp directory exists (#82).
- `io_open_serial!` now refuses a baud rate that isn't positive before it opens the port, instead of leaking the open file descriptor (#92).
- Trim builds (`scripts/trim_build_helper.jl` and all `scripts/build_*trimmed*.jl` / `scripts/build_dark_mode_probe.jl` + `scripts/build_sysimage.jl`), `run.sh` PNG probe, test suites, `scripts/crap_score.jl`, `tools/mutate/mutate.jl`, and `docs/generate_assets.jl` now isolate `TMPDIR`/`TMP`/`TEMP` to validated, ownership-checked directories and clean up `mktempdir()`/`img.a`/PNG captures on error and interrupt (#76).
- Windows platform & runtime primitives: added `platform_sleep_us` (`Sleep`), `platform_replace_file` (`MoveFileExA`), `platform_is_dir` (`GetFileAttributesA`), zero-alloc Win32 `K32GetProcessMemoryInfo` RSS sampling, Windows Registry `AppsUseLightTheme` dark-mode probe, CRT `_popen`/`_pclose`, `"wb"` binary CSV export, PowerShell environment-variable dialog parameter passing, and Windows drive-root parent directory handling.
- FreeType 2 Windows x64 (`LLP64`) struct offsets (`FT_FACE_GLYPH_OFFSET`, `FT_GLYPH_ADVANCE_X_OFFSET`, `FT_GLYPH_BITMAP_OFFSET`, `FT_GLYPH_BITMAP_LEFT_OFFSET`, `FT_GLYPH_BITMAP_TOP_OFFSET`), secure `--trim=safe` Win32 `LoadLibraryExW` absolute-path FreeType loading (`STRATA_LIBFREETYPE` or executable directory only, rejecting relative paths and never searching CWD/PATH), and `joinpath` SDF cache paths (#90).
- M9-S3 two-process shared-memory test no longer times out under `Pkg.test`: the worker now reuses the parent's precompile cache instead of compiling Strata from scratch, and its stderr is printed on timeout (#8).
- Core CRAP gate: unit tests now cover `_history_evict_half!` (half-ring eviction, slab compaction, continuation-group boundaries, and TextBuffer undo after overflow) (#8).
- **Code Editor & Text Buffer Undo History:** Clear undo/redo history when an edit or Replace/Replace All group exceeds the fixed `EditHistory` slab capacity (`64 KiB` default / `8 KiB` for `TextBuffer`) instead of silently dropping the edit and letting `Ctrl+Z` apply stale prior ops (#42).
- **Code Editor Replace/Replace All `Int32` Guard & In-Place Rewrite:** Guard `_code_splice_bytes!`, `_code_replace_next_bytes!`, and `_code_replace_all_bytes!` against `typemax(Int32)` overflow before mutating `EditHistory` or buffer state, and rewrite Replace All in-place without retaining process-global replacement scratch buffers (#46).
- **PNG non-blocking open & regular-file guard (`#48`):** `load_png(path)` now opens files with `O_RDONLY | O_NONBLOCK | O_CLOEXEC` and verifies `S_ISREG` via `fstat` on POSIX so FIFOs without a writer and non-regular files fail immediately instead of blocking.
- **PNG `PLTE` & `IHDR` chunk-ordering validation (`#49`):** `load_png` now enforces `IHDR` as the first 13-byte chunk, rejects duplicate `IHDR` / `PLTE` chunks, and rejects `PLTE` appearing after `IDAT`.
- **PNG early `max_pixels` / `max_raw` cap enforcement (`#50`):** `load_png` now validates `IHDR` dimensions and `max_pixels` / `max_raw` caps immediately upon reading the header—before copying `IDAT` payloads or reading full files.
- **PNG test temp-path isolation (`#64`):** Replaced the shared `tempdir()/strata_m12_roundtrip.png` path in `test/test_png_decode.jl` (and `test/trim_png_probe.jl`) with isolated `mktempdir()` directories cleaned up in `finally`.
- **Table Inline Editing (`begin_table!`, `#51`, `#52`, `#74`):** Fixed inline cell edits committing phantom rows past `total_rows` or leaving stale editors after deletion (#51), committing on Return while unfocused (#52), and committing to the wrong record after row shifts, sorting, or filtering mid-edit (#74).
- **ShmBridge v2 Worker Supervision:** Spawn supervised POSIX workers directly via `--trim=safe` `posix_spawn` instead of shell pid files, eliminating `/tmp/strata_shm_worker.pid` symlink and concurrent pid-file races (#62).
- **ShmBridge v2 RPC Seqlock:** Fail closed in `shm_rpc_progress` when the 64-retry `HOST_SEQ` or `RESP_SEQ` seqlock cap is exhausted (returning `RPC_IDLE` / `RPC_RUNNING` with zeroed payload fields instead of torn reads) and heal odd `RESP_SEQ` parity monotonically forward (#65).
- Table inline edits now verify row identity before committing instead of relying on visible row index or row count, preventing wrong-record commits on same-frame or scrolled-out shifts of distinct rows and allowing inline editing while rows are appended (#81, #77).
- `shm_attach` now rejects a malformed or undersized header with an error instead of crashing (#91).
- Linux theme probe now spawns through a tiny `x86_64` subreaper (`PR_SET_CHILD_SUBREAPER`) helper so `setsid` double-fork descendants are still reaped when the 20 ms `/proc` scan budget expires ([#23](https://github.com/dustinthomas/Strata.jl/pull/23)).

## [0.1.0] - 2026-11-24

### Added
- **Core 2D Graphics & 3 Backends (`Milestones 1–3`):** Zero-dependency concrete `isbits` primitives, 36-byte `DrawCommand` / `DrawList`, pure-Julia CPU SDF rasterizer, multi-threaded Tiled CPU rasterizer, and batched OpenGL 3.3 Core backend (`4× MSAA`, `glScissor`, `fwidth` SDF text).
- **Flat 2-Pass Immediate-Mode Layout & Retained State:** `HStack`, `VStack`, `ZStack`, `Panel`, `ScrollArea`, `SplitPane`, `Grid`, `Form`, `WidgetID` state store, `OverlayQueue` (`Z_BASE`, `Z_POPUP`, `Z_MODAL`), and `Theme` / `push_style!`.
- **Engineering Instrumentation & Data UI (`Milestones 2–6`):** `SnapshotBridge{T}` wait-free triple-buffered SPSC bridge, Plot v3 (`StripBuffer`, 100k-point min-max decimation, log10, Dual-Y, `PlotLinkGroup`, `C1`/`C2` cursors), `Texture2D`, `ui_heatmap!` (`CMAP_*`), virtualized sortable `ui_table!`, `ui_spinbox!`, `ui_gauge!`, `ui_led!`, `ui_segmented!`, `ui_text_area!`, `MenuBar`, `StatusBar`, `ToastQueue`, `SettingsStore`, and non-blocking `IOPollEndpoint` (TCP/UDP/Serial).
- **Desktop UI, Docking & Multi-Window (`Milestones 7–8`):** `Tree`, `ui_combobox!`, `ui_color_picker!`, `Ctrl+K` `ui_command_palette!`, virtualized UTF-8 `ui_code_editor!`, binary split-tree `DockSpace` with INI persistence, cross-platform `platform.jl` + `ui_file_dialog!`, and `WindowManager` multi-window OS shell.
- **Cross-Process Shared-Memory Bridge (`Milestone 9`):** Zero-copy `ShmBridge` triple-buffered `/dev/shm` IPC (`ShmCmdRing`, UTF-8 `LogRing`) pairing `~4 MiB` `--trim=safe` UIs with stock-Julia workers.
- **Engineer Dev Mode, Visual UI Builder & Live Attach (`Milestone 10`):** In-app `F12` Dev Mode overlay, `dev_knob!` / `dev_command!`, `DesignScene` visual builder (`SGUI1` format, live `0 B/frame` Julia codegen, `dev_slot!`), and authenticated loopback TCP `DevServer` / `DevClient`.
- **8 Standalone `--trim=safe` Apps & Quality Gates:** `demo`, `rga`, `vacuum`, `vtools`, `plife`, `hmi`, `studio`, and `shm-lab`, verified with `@allocated == 0`, `code_typed` static dispatch, Clean Architecture Dependency Rule, golden visual regression, and `Core CRAP <= 30`.

[unreleased]: https://github.com/dustinthomas/Strata.jl/compare/v0.3.1...HEAD
[0.3.1]: https://github.com/dustinthomas/Strata.jl/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/dustinthomas/Strata.jl/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/dustinthomas/Strata.jl/compare/34715f719889b6d2883c598de610e95b08c371a4...v0.2.0
