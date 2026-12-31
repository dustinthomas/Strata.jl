# Changelog

Unlinked issue numbers (`#N`) in `0.2.0` point to the pre-public development archive and do not resolve in this repository.

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.8.0] - 2026-12-31

### Added
- `begin_scroll!` now accepts `bordered = false` to render scroll containers without an outer border or background. ([#220](https://github.com/dustinthomas/Strata.jl/pull/220), fixes [#215](https://github.com/dustinthomas/Strata.jl/issues/215))
- Added `subtle` and `border` keyword arguments to `ui_badge!` for low-alpha tinted status pills with contrast-adjusted text in dense dark/light dashboards. ([#221](https://github.com/dustinthomas/Strata.jl/pull/221), fixes [#216](https://github.com/dustinthomas/Strata.jl/issues/216))

### Changed
- Added pixel-hinted FreeType R8 glyph cache for small UI sizes (<=18 px) on CPU and GL backends and native Wayland HiDPI logical-vs-physical scaling. ([#219](https://github.com/dustinthomas/Strata.jl/pull/219), fixes [#217](https://github.com/dustinthomas/Strata.jl/issues/217))

### Fixed
- Fixed `ui_chip!` truncating short labels with an ellipsis when unconstrained. ([#218](https://github.com/dustinthomas/Strata.jl/pull/218), fixes [#214](https://github.com/dustinthomas/Strata.jl/issues/214))

## [1.7.1] - 2026-12-28

### Changed
- Reduce CPU work when drawing rounded borders, shadows and text, speed up ASCII text measurement and widget lookups, and skip redundant OpenGL clipping changes. ([#210](https://github.com/dustinthomas/Strata.jl/pull/210))

### Fixed
- Preserve pixel rounding for CPU shadows drawn at fractional coordinates. ([#212](https://github.com/dustinthomas/Strata.jl/pull/212))
- Avoid the Bzip2 initialization failure during macOS JuliaC safe trimming. Set `lib_source = "bundled"` under `[preferences.Strata]` in the app's `Project.toml` to load FreeType and Bzip2 from the relocated JuliaC bundle without a post-build copy step. ([#212](https://github.com/dustinthomas/Strata.jl/pull/212))
- Install project dependencies before the first Linux distribution matrix check. ([#209](https://github.com/dustinthomas/Strata.jl/pull/209))

## [1.7.0] - 2026-12-21

### Added
- Capture visible controls and request keyboard focus with a reusable `AccessibilitySnapshot` for accessibility adapters. ([#201](https://github.com/dustinthomas/Strata.jl/pull/201))

### Changed
- Add non-blocking AF_UNIX and Windows named-pipe transport support to `IOPollEndpoint`. ([#207](https://github.com/dustinthomas/Strata.jl/pull/207), fixes [#206](https://github.com/dustinthomas/Strata.jl/issues/206))
- Supply reusable dialog translations through `DialogLabels` and preserve UTF-8 file name boundaries at file picker buffer limits. ([#202](https://github.com/dustinthomas/Strata.jl/pull/202))
- Pass `fallback_path` when loading or baking a font atlas to supply a Unicode fallback font for additional characters. ([#203](https://github.com/dustinthomas/Strata.jl/pull/203))

## [1.6.0] - 2026-12-20

### Added
- Build grouped virtual tables with variable row heights, pinned columns, status badges, progress bars and keyboard-accessible actions. Try `./run.sh fab` to explore Equipment Status and Active Lots. ([#195](https://github.com/dustinthomas/Strata.jl/pull/195))
- Choose from nine theme-aware surface styles for layout panels and custom drawing with `surface_style`. ([#196](https://github.com/dustinthomas/Strata.jl/pull/196))
- Edit multiline form notes with `ui_text_area!` and a persistent `CodeBuffer`. ([#191](https://github.com/dustinthomas/Strata.jl/pull/191))
- Try the Meridian solar dashboard in the browser from the Showcase Gallery. ([#189](https://github.com/dustinthomas/Strata.jl/pull/189))
- Inspect solar site production in the Meridian desktop example and follow the new walkthrough. ([#194](https://github.com/dustinthomas/Strata.jl/pull/194))
- Run `./run.sh visual-matrix` to compare responsive application scenes across window sizes, densities and themes. The suite now covers 192 cases. ([#183](https://github.com/dustinthomas/Strata.jl/pull/183))
- Compare Strata with Blazor WebAssembly, Dear ImGui, egui and Qt 6 in the documentation. ([#197](https://github.com/dustinthomas/Strata.jl/pull/197))

### Changed
- Desktop demos adapt control spacing to window size, all five browser demos support high-density displays, and the gallery has sharper recordings and posters. ([#204](https://github.com/dustinthomas/Strata.jl/pull/204))
- Text and icon buttons share selected, invalid, disabled and loading states. Both show keyboard activation and use the theme’s focus ring width. ([#198](https://github.com/dustinthomas/Strata.jl/pull/198))
- Closing a filter popover restores focus. Long dropdowns fit the viewport and support keyboard and wheel navigation. ([#199](https://github.com/dustinthomas/Strata.jl/pull/199))
- Use cubic Bézier easing, staggered starts and interruptible transitions for position, scale, opacity and color. Run `julia --project=. examples/motion.jl` and press Space to compare reduced motion. ([#200](https://github.com/dustinthomas/Strata.jl/pull/200))
- Press F9 in a native Strata window to toggle frame rate, resident memory and peak Julia allocations. ([#193](https://github.com/dustinthomas/Strata.jl/pull/193))
- Reuse a `TextStyle` across labels, wrapped text, measurement and custom drawing. ([#184](https://github.com/dustinthomas/Strata.jl/pull/184))
- Center bounded pages, reserve space for navigation and adapt padding and overflow with `begin_page!` and `page_geometry`. ([#185](https://github.com/dustinthomas/Strata.jl/pull/185))
- Span columns with `begin_grid_cell!`, switch rows to columns with `begin_reflow!` and share grid geometry with custom drawing. ([#186](https://github.com/dustinthomas/Strata.jl/pull/186))
- Navigate knobs, radio groups and both range slider thumbs by keyboard. Pointer clicks hide the keyboard focus ring. ([#188](https://github.com/dustinthomas/Strata.jl/pull/188))
- Use Home and End to navigate dropdowns and Escape to restore the opening selection. Clicking an option keeps focus on the trigger. ([#190](https://github.com/dustinthomas/Strata.jl/pull/190))
- Show inline field hints and errors and move focus to the first invalid field on submission. ([#192](https://github.com/dustinthomas/Strata.jl/pull/192))

## [1.5.0] - 2026-12-19

### Added
- Compare text positioning across CPU, tiled CPU and OpenGL with custom atlas sizes and multiple font styles. ([#178](https://github.com/dustinthomas/Strata.jl/pull/178))
- Run `./run.sh visual-matrix` to check 32 combinations of window size, UI density and theme. Add `--snapshots` to save PNGs. ([#180](https://github.com/dustinthomas/Strata.jl/pull/180))

### Changed
- Open Orbital Studio alongside Pelagic and Flux in the Showcase Gallery. ([#166](https://github.com/dustinthomas/Strata.jl/pull/166))
- OpenGL windows refresh both drawable dimensions when moving between displays with different pixel densities. ([#167](https://github.com/dustinthomas/Strata.jl/pull/167))
- Orbital Studio and Element Viewer render at browser pixel density and keep pointer input aligned when zoom or display scale changes. ([#168](https://github.com/dustinthomas/Strata.jl/pull/168))
- Responsive grids use the available inner width during both measurement and placement. ([#169](https://github.com/dustinthomas/Strata.jl/pull/169))
- Use `begin_responsive_grid!` to set a minimum column width and a column limit. ([#170](https://github.com/dustinthomas/Strata.jl/pull/170))
- Use `ui_breakpoint` to adapt a view to the window or to a named pane. ([#171](https://github.com/dustinthomas/Strata.jl/pull/171))
- Run `examples/responsive_dashboard.jl` to explore live plots that reflow when the window resizes. ([#172](https://github.com/dustinthomas/Strata.jl/pull/172))
- Choose Compact, Standard, Comfortable or Touch per window using `set_density!` and `density_metrics`. ([#173](https://github.com/dustinthomas/Strata.jl/pull/173))
- Controls, table rows, menus and dock tabs follow the selected density. Standard preserves existing dimensions. ([#174](https://github.com/dustinthomas/Strata.jl/pull/174))
- Save density in theme files and switch presets in the responsive dashboard without resetting keyboard zoom. ([#175](https://github.com/dustinthomas/Strata.jl/pull/175))
- Pass an existing `SDFFontAtlas` to `AppConfig` so layout and rendering share the same font metrics. ([#176](https://github.com/dustinthomas/Strata.jl/pull/176), [#99](https://github.com/dustinthomas/Strata.jl/issues/99))
- Use `bake_atlas` and `load_atlas` to prepare fonts before deployment and load them without FreeType. ([#177](https://github.com/dustinthomas/Strata.jl/pull/177), [#77](https://github.com/dustinthomas/Strata.jl/issues/77))
- Web demos use the shared font atlas API. A WasmGC test compares rendered text with native pixels. ([#179](https://github.com/dustinthomas/Strata.jl/pull/179))
- Run `./run.sh meridian` to explore a responsive solar dashboard with seven days of simulated site data. ([#181](https://github.com/dustinthomas/Strata.jl/pull/181))

## [1.4.0] - 2026-12-18

### Added
- Set `horizontal = true` on `ui_spinbox!` to place full-height minus and plus buttons on either side of the value. ([#154](https://github.com/dustinthomas/Strata.jl/pull/154))
- Set `selected = true` on `PanelPaint` to highlight the active panel and use `fill_body = false` with `PanelPaint` to frame opaque content. ([#155](https://github.com/dustinthomas/Strata.jl/pull/155))
- Align labels by capital height with `text_baseline_at_center` and draw scalable package, fuel, route, rocket, expand and collapse icons. ([#148](https://github.com/dustinthomas/Strata.jl/pull/148), [#150](https://github.com/dustinthomas/Strata.jl/pull/150))
- Explore experimental field visualization in the thermal workbench and membrane simulation. The examples cover bounded transfers from a solver, physical coordinates, sample history and shared color scales across CPU, OpenGL and WebGL. ([#157](https://github.com/dustinthomas/Strata.jl/pull/157), [#158](https://github.com/dustinthomas/Strata.jl/pull/158), [#159](https://github.com/dustinthomas/Strata.jl/pull/159), [#161](https://github.com/dustinthomas/Strata.jl/pull/161), [#162](https://github.com/dustinthomas/Strata.jl/pull/162), [#163](https://github.com/dustinthomas/Strata.jl/pull/163))
- Use the rendering examples to compare cached paths, layered strokes and fragment lighting at different viewport sizes. ([#156](https://github.com/dustinthomas/Strata.jl/pull/156))

### Changed
- Try two interactive simulations in the documentation or run their Julia examples on the desktop. Investigate a hot cell in **Flux** or use **Pelagic** to plan a sonar survey, inspect a seabed profile and save soundings across three synthetic regions. ([#164](https://github.com/dustinthomas/Strata.jl/pull/164))
- Stage native macOS dependencies for downstream JuliaC bundles. ([#160](https://github.com/dustinthomas/Strata.jl/pull/160))
- Linux demo bundles target generic x86-64 processors so they run across a wider range of hardware. ([#152](https://github.com/dustinthomas/Strata.jl/pull/152))

## [1.3.0] - 2026-12-17

### Added
- Animate custom controls with caller-owned `ScalarTransition` values. Use `step_transition` for explicit time steps or `ui_transition!` to request redraws until motion settles. ([#139](https://github.com/dustinthomas/Strata.jl/pull/139))
- Combine a shadow, gradient fill, border and inset highlight on a rounded rectangle with `PanelPaint`. ([#140](https://github.com/dustinthomas/Strata.jl/pull/140))
- Set letter spacing in pixels with the `tracking` keyword when measuring, drawing and truncating text. Use `text_top_at_baseline` to align different sizes and faces. ([#141](https://github.com/dustinthomas/Strata.jl/pull/141))
- Build reusable outlines with `VectorPath` and `draw_path!`. Paths support straight lines, quadratic and cubic curves, and strictly convex fills. ([#142](https://github.com/dustinthomas/Strata.jl/pull/142))
- Explore scientific visualization in the [experimental GPU field examples](https://github.com/dustinthomas/Strata.jl/tree/v1.3.0/examples/gpu_fields). Compare native OpenGL with CPU coloring, try WebGL 2 with Canvas fallback, and measure uploads when the solver and display run at different rates. The examples use private renderer interfaces. ([#144](https://github.com/dustinthomas/Strata.jl/pull/144), [#145](https://github.com/dustinthomas/Strata.jl/pull/145), [#146](https://github.com/dustinthomas/Strata.jl/pull/146))

## [1.2.0] - 2026-12-16

### Added
- `ui_slider!` and `ui_range_slider!` support step snapping and tick marks. Set `vertical = true` on `ui_slider!` for a vertical control. ([#128](https://github.com/dustinthomas/Strata.jl/pull/128))
- `ui_chip!` returns separate click and close actions. Chips support optional icons, selection styling and keyboard activation. ([#129](https://github.com/dustinthomas/Strata.jl/pull/129))
- `begin_button_group!` and `end_button_group!` connect buttons horizontally or vertically. `begin_card!` and `end_card!` add elevated, outlined and glass cards. ([#129](https://github.com/dustinthomas/Strata.jl/pull/129))
- Menu bars and context menus support up to four levels of submenus with `begin_submenu!` and `end_submenu!`, separators with `ui_menu_separator!`, and icons, checkmarks and disabled items with `ui_menu_item!`. ([#130](https://github.com/dustinthomas/Strata.jl/pull/130))
- Contributors can run `./run.sh check-fast`, `check-affected`, `check-full` or `check-integration` for parallel local checks with per-gate logs and a JSON report. ([#132](https://github.com/dustinthomas/Strata.jl/pull/132))

### Changed
- Context menus accept Up, Down and Return. The topmost open menu captures navigation keys so focused text and selection controls do not also handle them. ([#130](https://github.com/dustinthomas/Strata.jl/pull/130))
- Restarted ShmBridge workers recover the free write slot and producer sequence. After a legacy host publishes a frame, reconnecting workers require a host restart or upgrade. ([#134](https://github.com/dustinthomas/Strata.jl/pull/134))
- Reconnecting the sole ShmBridge reader preserves its last acquired frame and keeps unpublished writes out of the UI. ([#136](https://github.com/dustinthomas/Strata.jl/pull/136))
- Open menus suppress keyboard activation of chips and buttons. Stepped sliders advance to the adjacent grid point, cards start at the free-canvas origin, and the first 64 context-menu targets fit without resizing. ([#135](https://github.com/dustinthomas/Strata.jl/pull/135))
- Linux pull requests skip duplicate test runs. The Julia 1.13 compatibility check runs on `master` and manual builds. ([#132](https://github.com/dustinthomas/Strata.jl/pull/132))
- Expanded adapter and shell test coverage for application state, input, platform dialogs, shared memory, sprites and audio. ([#30](https://github.com/dustinthomas/Strata.jl/pull/30))

### Fixed
- The Windows gauntlet now handles spaces in repository and temporary paths when launching parallel jobs and reading trim results. ([#131](https://github.com/dustinthomas/Strata.jl/pull/131), [#117](https://github.com/dustinthomas/Strata.jl/issues/117))
- Windows trim builds finish launching Juliaup probes before changing `PATH`, so Julia no longer interprets `+1.12` as a filename. ([#133](https://github.com/dustinthomas/Strata.jl/pull/133))

## [1.1.0] - 2026-12-15

### Added
- Control variants and sizes: `ControlVariant` (`VARIANT_PRIMARY`, `VARIANT_SECONDARY`, `VARIANT_OUTLINE`, `VARIANT_GHOST`, `VARIANT_DESTRUCTIVE`, `VARIANT_SUBTLE`, `VARIANT_GLASS`) and `ControlSize` (`SIZE_XS`, `SIZE_SM`, `SIZE_MD`, `SIZE_LG`), with `variant`/`size` keywords on `ui_button!` and `ui_badge!` and `variant`/`control_size` on `ui_icon_button!`. Buttons default to `VARIANT_PRIMARY` and `SIZE_MD`, which render identically to 1.0.x.
- Theme presets and design tokens: `starship_theme()`, `theme_from_seed()`, the separate `ThemeTokens` struct with `theme_tokens` and `set_tokens!`, and `push_theme!`.
- Scoped styling in core: `with_style!` and the `@with_style` macro apply zero-allocation scoped `Theme`/`ThemeTokens` overrides that restore on normal exit, early `return` and exceptions.
- `ICON_NONE` sentinel on `IconKind` to draw buttons without an icon; buttons support a leading icon only.
- Per-element text alignment: `TextAlign` (`TextAlignH`/`TextAlignV`, `TEXT_START`, `TEXT_CENTER`, `TEXT_END`, `TEXT_TOP_*`, `TEXT_BOTTOM_*`) with a `text_align` keyword on labels, wrapped text, buttons, icon buttons, badges, text inputs, dropdowns, comboboxes, forms and table rows, plus `label_align` on form rows. `Align` stays for container layout. Justify and baseline alignment are deferred.
- Unified smooth `hover_t`/`active_t` hover and press transitions, with `ui_needs_redraw` settling, across the interactive controls.
- Elevation and widened design tokens: `ElevationLevel` (`ELEV_NONE`, `ELEV_SM`, `ELEV_MD`, `ELEV_LG`) with `elevation_shadow`, and `ThemeTokens` widened to 22 fields that widgets read (spacing `space_xs` to `space_lg`, `radius_lg`, shadow color and blur, glow, `focus_ring_width`, `anim_speed`, and `button_text_align`/`form_label_align`). `with_tokens` makes a modified copy at 0 B.
- Theme persistence for tokens: `save_theme_ini(path, theme, tokens)` writes a `[theme.tokens]` section and `load_theme_ini_tokens(path)` reads it back. INI files without that section load as before, and unknown or garbled token keys are ignored.
- `wcag_contrast_ratio` helper for checking theme color contrast.
- Theme Playground tab in the Showcase and Widget Gallery examples for trying presets, elevation levels and tokens live.
- Element Viewer: Electron Beam, a separate native example at `examples/element_viewer_beam` that simulates electron-beam interaction (electron trajectories and penetration) for the periodic-table elements. The physics runs in a separate, untrimmed [NeXLCore](https://github.com/usnistgov/NeXLCore.jl) worker process that exchanges commands and results with the viewer through `ShmBridge`, so the viewer itself stays `--trim=safe` compatible. Beam energy ranges from 1 to 30 keV (presets 2/5/10/20/30 keV, default 20 keV), densities are taken at 298 K, and superheavy elements are simulated and marked ESTIMATED. The original Element Viewer, `src/` and the root `Project.toml` are unchanged [#125](https://github.com/dustinthomas/Strata.jl/pull/125).

### Changed
- Settled hover colors on segmented controls, dropdowns and comboboxes differ slightly from 1.0.x because of the new hover animation. For example, the dropdown hover fill changes from `0xf50f172a` to `0xf2182234` and its border from `0xff475569` to `0xff6d8db3`; the segmented control's hovered track changes from `0xf50f172a` to `0xf3141d30` and its border from `0xff475569` to `0xee6d8db3`. Rest, pressed and focused colors and all geometry are unchanged.
- The focus ring width is a `ThemeTokens` field (`focus_ring_width`) that defaults to a fixed 2.4 px in every built-in theme, including `high_contrast_theme()`, so default drawing is unchanged from Phase 1. It can be overridden through tokens or the theme file.

## [1.0.2] - 2026-12-14

### Added
- Documentation: a new "Compiling to WebAssembly" guide (WasmGC build with Julia 1.12 and WasmTarget.jl, JS host, CPU blit and WebGL2 backends, constraints, and measured Element Viewer sizes) and a live, hosted Element Viewer demo in the docs gallery (Chrome/Edge). Reproducible build tooling for the web target lives in `examples/web/element_viewer/` [#122](https://github.com/dustinthomas/Strata.jl/pull/122).

### Changed
- `examples/element_viewer/element_viewer_app.jl`: three compile-safety rewrites (`x^1.5` to `x*sqrt(x)`, a `round(...; digits=2)` rewrite, and a `10.0^decimals` branch) so the app also compiles to WebAssembly. Results are numerically identical and the library API is unchanged [#122](https://github.com/dustinthomas/Strata.jl/pull/122).

## [1.0.1] - 2026-12-13

### Added
- UTF-8 grapheme-cluster text editing and IME preedit in `UIContext` text fields: caret movement, Backspace/Delete and selection move by grapheme cluster, and a `text_edit` (composition) event renders underlined at the caret without changing the committed buffer. Native SDL `SDL_TEXTEDITING` / `SDL_TEXTEDITING_EXT` decoding and `SDL_SetTextInputRect` positioning are wired in, and `input_text_edit!`, `ui_caret_rect` and `sdl_set_text_input_rect!` give non-SDL hosts (for example a web host) the same seam. Changes to `InputState` and `UIContext` are additive and the existing positional constructors still work; existing output and goldens are unchanged [#118](https://github.com/dustinthomas/Strata.jl/pull/118); fixes [#83](https://github.com/dustinthomas/Strata.jl/issues/83).

## [1.0.0] - 2026-12-12

**Stable 1.0 release.** Starting with `1.0.0`, Strata follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html) for its public API—names exported by `using Strata`, names marked `public`, and the exports of the `Strata.Dev` and `Strata.Shm` submodules. Breaking changes to the public API will only ship in a major release; unexported internal symbols may change in any release.

**Platform support:** Linux and Windows are tested on real hardware and CI. macOS has so far been tested only in CI (GitHub-hosted `macos-15` runners), not on real Mac hardware; real Mac hardware testing is coming.

### Added
- HiDPI drawable scaling support for the CPU and tiled software rasterizer backends (5-arg `execute!` and 6-arg `execute_tiled!` overloads, drawable-sized `SDLWindow`, and `WindowManager` HiDPI scaling) [#113](https://github.com/dustinthomas/Strata.jl/pull/113); fixes [#47](https://github.com/dustinthomas/Strata.jl/issues/47).
- SDF font atlas HiDPI small-text parameter verification and regression tests (existing defaults unchanged) [#114](https://github.com/dustinthomas/Strata.jl/pull/114); fixes [#46](https://github.com/dustinthomas/Strata.jl/issues/46).

### Changed
- Fixed `--idle-wait` throttling live plots to 100 ms by adding internal per-frame redraw requests (`Strata.ui_request_frame!` / `Strata.ui_request_frame_after!`, internal and not exported or `public`) and per-window minimized/hidden visibility tracking; `InputState`, `UIContext`, and `AppMetrics` are unchanged from `0.4.0` [#112](https://github.com/dustinthomas/Strata.jl/pull/112); fixes [#22](https://github.com/dustinthomas/Strata.jl/issues/22).
- Added `.\run.ps1 build-apps` and release-tag packaging (`strata-demos-windows-x86_64.zip`) for standalone Windows demo executables via `PackageCompiler.create_app` [#111](https://github.com/dustinthomas/Strata.jl/pull/111); fixes [#17](https://github.com/dustinthomas/Strata.jl/issues/17).
- Hardened `ShmBridge` creation spec validation, table cell UTF-8 truncation and clearing, worker log rotation and restart backoff, and the worker sysimage precompile workload [#110](https://github.com/dustinthomas/Strata.jl/pull/110); fixes [#7](https://github.com/dustinthomas/Strata.jl/issues/7), [#8](https://github.com/dustinthomas/Strata.jl/issues/8), [#10](https://github.com/dustinthomas/Strata.jl/issues/10).

## [0.4.0] - 2026-12-12

**Breaking release (API freeze before 1.0).** Strata.jl is still pre-1.0, so this minor bump carries the breaking changes. If you only call `Strata.name`, most of it keeps working. If you use `using Strata` and rely on the names below, follow the migration notes. Old widget names and `SDLK_*` still resolve when qualified (for example `Strata.Panel`) through deprecated aliases that warn; bare names under `using Strata` raise `UndefVarError`.

### Breaking
- `using Strata` no longer imports the `NODE_*` node-kind constants (including `NODE_GLASS_PANEL`). Write `Strata.NODE_TEXT_INPUT`, `Strata.NODE_SLIDER`, and so on; bare `NODE_*` names now raise `UndefVarError` with no deprecation warning. `NodeKind` stays available (it is `public`, not exported) [#106](https://github.com/dustinthomas/Strata.jl/pull/106).
- The bitmap text API is no longer exported: `Glyph`, `draw_text!`, `draw_int!`, and `draw_fixed2!` are `public` but not imported by `using Strata`. Call `Strata.draw_text!` (and the others) [#106](https://github.com/dustinthomas/Strata.jl/pull/106).
- `KEY_*` is now the only exported keyboard vocabulary. `SDLK_*` are no longer exported and survive only as deprecated aliases of `KEY_*` (`Strata.SDLK_R` resolves and warns; bare `SDLK_R` raises `UndefVarError`). The `SDL_SCANCODE_*` constants stay defined but are no longer exported, and `sdl_key_down` is `public`, not exported. Replace `SDLK_R` with `KEY_R` [#106](https://github.com/dustinthomas/Strata.jl/pull/106).
- The draw-list composites are renamed so they no longer clash with widget names: `Panel`/`PanelStyle` → `DrawPanel`/`DrawPanelStyle`, `Button`/`ButtonStyle` → `DrawButton`/`DrawButtonStyle`, `ProgressBar`/`ProgressBarStyle` → `DrawProgressBar`/`DrawProgressBarStyle`, `Crosshair` → `DrawCrosshair` (it has no style type). The old names are unexported deprecated aliases that warn, so `Strata.Panel` still resolves but `using Strata` no longer imports it [#106](https://github.com/dustinthomas/Strata.jl/pull/106).
- Internal helpers are no longer exported: `GLProcs`, `SDL_WINDOWEVENT_DISPLAY_CHANGED`, `platform_build_file_dialog_cmd`, `platform_parse_ipv4_be`, `platform_pack_sockaddr_in!`, `state_find_slot`, and the `state_update_*` mutators. `Strata.name` still resolves [#106](https://github.com/dustinthomas/Strata.jl/pull/106).
- The engineer-tool API and the shared-memory wire names move into the new `Strata.Dev` and `Strata.Shm` submodules and are no longer imported by `using Strata`: `DevServer`, `DesignScene`, `dev_slot!`, `sgui_*`, `DW_*`, `DevCodec`, `dev_capture_frame_png!` (use `using Strata.Dev`) and `SHM_MAGIC`, `ShmLayout`, `ShmCommand`, `ShmSlotMeta`, `ShmRpcState`, `compute_shm_layout`, `shm_validate_header`, `shm_is_alive` (use `using Strata.Shm`). The qualified `Strata.name` form still works, and the wire bytes are unchanged. `dev_knob!`, `dev_command!`, `SHM_VERSION`, `ShmBridge`, `ShmSpec`, and the `shm_*` product calls stay exported from `Strata` [#108](https://github.com/dustinthomas/Strata.jl/pull/108).
- `WindowManager.gl` is never `nothing`. In CPU mode it holds an inactive `GLBackend` (null window and context), so replace `wm.gl === nothing` with `wm.gl.window == C_NULL` (and `!== nothing` with `wm.gl.window != C_NULL`) [#107](https://github.com/dustinthomas/Strata.jl/pull/107).

### Added
- GPU command export: the `SGCB` v1.0 zero-allocation command-buffer format (`GpuExportBuffer`, `gpu_export_frame!`, `gpu_validate_buffer`, `gpu_decode_*`, `gpu_atlas_pixels`, `gpu_texture_pixels`) and portable GLSL ES 3.00 / GL 3.30 single-source shaders (`gpu_shader_source`, `shaders/es300/*.glsl`) for external WebGL2 executors, with ADR-0016 describing the format [#91](https://github.com/dustinthomas/Strata.jl/pull/91), [#93](https://github.com/dustinthomas/Strata.jl/pull/93), [#94](https://github.com/dustinthomas/Strata.jl/pull/94), [#96](https://github.com/dustinthomas/Strata.jl/pull/96), [#97](https://github.com/dustinthomas/Strata.jl/pull/97).
- CPU raster layer cache: `LayerCache`, `LayerCacheStats`, `layer_cache_stats`, and `execute_cached!` give zero-allocation incremental software rasterization with unchanged-frame short-circuiting, static-backdrop snapshots, and dirty-rectangle replay [#103](https://github.com/dustinthomas/Strata.jl/pull/103); [#79](https://github.com/dustinthomas/Strata.jl/issues/79).
- Layer cache follow-up: clip-aware dirty diffing, `CMD_SCROLL_HINT` scroll-region blitting (`begin_scroll_hint!`/`end_scroll_hint!`), offscreen `RetainedLayer` caching (`render_layer!`, `composite_layer!`, `layer_texture`, `resize_layer!`), and tighter hollow-interior shadow and glow bounds [#104](https://github.com/dustinthomas/Strata.jl/pull/104); [#80](https://github.com/dustinthomas/Strata.jl/issues/80).
- `Strata.Dev` and `Strata.Shm` submodules (see Breaking) [#108](https://github.com/dustinthomas/Strata.jl/pull/108).
- `export_plot_png` is the offscreen plot writer [#107](https://github.com/dustinthomas/Strata.jl/pull/107).
- `ui_slider!` gains an opt-in `is_int = false` keyword that shows the readout as an integer; the readout is safe for NaN and Inf [#74](https://github.com/dustinthomas/Strata.jl/pull/74).
- Showcase Gallery: Particle Life and Glassmorphism Starship Console scenes [#74](https://github.com/dustinthomas/Strata.jl/pull/74), a Periodic Table Element Viewer with all 118 elements and square tiles [#75](https://github.com/dustinthomas/Strata.jl/pull/75), and gallery videos and posters re-recorded at HiDPI with each app's native aspect ratio [#73](https://github.com/dustinthomas/Strata.jl/pull/73).
- macOS platform support: a `mach_task_basic_info` RSS sampler ([#56](https://github.com/dustinthomas/Strata.jl/pull/56)).

### Changed
- Trimmed (`--trim=safe`) binaries now run on macOS: the FreeType and SDL2 dylibs are bundled in `build/lib` with an `@executable_path/lib` rpath, the macOS zombie worker is reaped, and the trim temp-dir helper accepts macOS's `/tmp` → `/private/tmp` symlink [#76](https://github.com/dustinthomas/Strata.jl/pull/76).
- `begin_frame!` sanitizes non-finite, negative, and extreme `dt` values so timers and animations cannot be poisoned [#65](https://github.com/dustinthomas/Strata.jl/pull/65); fixes [#15](https://github.com/dustinthomas/Strata.jl/issues/15).
- Font, audio, settings, sgui, and PNG loaders open paths through a shared non-blocking regular-file check: non-regular paths now fail immediately, and sgui files over 1 MiB are rejected [#89](https://github.com/dustinthomas/Strata.jl/pull/89); fixes [#11](https://github.com/dustinthomas/Strata.jl/issues/11).
- `ShmBridge` v2 hardening: Windows worker pid handling, a private pid file, torn-read protection, atomic `rpc_seq`, and worker log lines buffered across read chunks [#92](https://github.com/dustinthomas/Strata.jl/pull/92); fixes [#6](https://github.com/dustinthomas/Strata.jl/issues/6).
- `end_wrap!` now closes through `end_container!` [#107](https://github.com/dustinthomas/Strata.jl/pull/107).
- Docstrings name the stable fields and match the methods they describe; no runtime behavior changed [#105](https://github.com/dustinthomas/Strata.jl/pull/105).
- CI: Windows tests now pass on hosted runners ([#88](https://github.com/dustinthomas/Strata.jl/pull/88)); a failing Windows job fails the Windows CI workflow ([#90](https://github.com/dustinthomas/Strata.jl/pull/90)); a failing macOS job fails the macOS CI workflow ([#86](https://github.com/dustinthomas/Strata.jl/pull/86)); macOS jobs cancelled for runner capacity are retried automatically ([#100](https://github.com/dustinthomas/Strata.jl/pull/100)); and Release Bundles build on tag push so TagBot releases get assets ([#87](https://github.com/dustinthomas/Strata.jl/pull/87)).

### Deprecated
- `Panel`, `PanelStyle`, `Button`, `ButtonStyle`, `ProgressBar`, `ProgressBarStyle`, and `Crosshair`: use the `Draw*` names [#106](https://github.com/dustinthomas/Strata.jl/pull/106).
- `SDLK_*`: use `KEY_*` [#106](https://github.com/dustinthomas/Strata.jl/pull/106).
- `export_plot_png!`: use `export_plot_png`. The bang form stays exported, warns once, and forwards the same keywords [#107](https://github.com/dustinthomas/Strata.jl/pull/107).

### Fixed
- macOS: POSIX `shm_open` ABI, flags, and name length now match macOS ([#58](https://github.com/dustinthomas/Strata.jl/pull/58)).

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

[unreleased]: https://github.com/dustinthomas/Strata.jl/compare/v1.8.0...HEAD
[1.8.0]: https://github.com/dustinthomas/Strata.jl/compare/v1.7.1...v1.8.0
[1.7.1]: https://github.com/dustinthomas/Strata.jl/compare/v1.7.0...v1.7.1
[1.7.0]: https://github.com/dustinthomas/Strata.jl/compare/v1.6.0...v1.7.0
[1.6.0]: https://github.com/dustinthomas/Strata.jl/compare/v1.5.0...v1.6.0
[1.5.0]: https://github.com/dustinthomas/Strata.jl/compare/v1.4.0...v1.5.0
[1.4.0]: https://github.com/dustinthomas/Strata.jl/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/dustinthomas/Strata.jl/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/dustinthomas/Strata.jl/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/dustinthomas/Strata.jl/compare/v1.0.2...v1.1.0
[1.0.2]: https://github.com/dustinthomas/Strata.jl/compare/v1.0.1...v1.0.2
[1.0.1]: https://github.com/dustinthomas/Strata.jl/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/dustinthomas/Strata.jl/compare/v0.4.0...v1.0.0
[0.4.0]: https://github.com/dustinthomas/Strata.jl/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/dustinthomas/Strata.jl/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/dustinthomas/Strata.jl/compare/34715f719889b6d2883c598de610e95b08c371a4...v0.2.0
