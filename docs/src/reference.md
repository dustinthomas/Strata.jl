```@meta
CurrentModule = Strata
```

# Feature Catalog and Command List

This page keeps the longer reference material that used to live in the README: the backend summary, the widget and milestone catalog, per-distro install commands, the Windows FreeType notes, and the full `./run.sh` table. The short path for a new user is the repository [README](https://github.com/dustinthomas/Strata.jl/blob/master/README.md). Windows FreeType loading is specified in [Windows Setup](windows_setup.md).

## Backends

The same `DrawList` and FreeType TrueType SDF font atlas run on three backends:

- **CPU (`--backend=cpu`)**: Pure-Julia SDF anti-aliased software rasterizer with SWAR ARGB8888 blending, analytic SDF shadows/glow, linear gradients, and deterministic flat-tint fallback for `BackdropBlur`.
- **Tiled CPU (`--backend=tiled`)**: Cache-friendly horizontal tiles (`-t auto` for multi-core) with pixel parity against the single-thread CPU rasterizer.
- **OpenGL 3.3 (`--backend=gl`)**: Batched triangle tessellation with 4× MSAA (the window is created again without multisampling if the driver rejects 4×), pixel-snapped rects/glyphs, ~1 px SDF text smoothing, `glScissor`, `fwidth` SDF text and rounded clips, and Dual Kawase backdrop blur.

`AppConfig` selects them with `BACKEND_CPU`, `BACKEND_TILED`, and `BACKEND_GL`. `./run.sh demo` defaults to CPU. The other bundled app launchers pass `--backend=gl`.

## Interactive GUI Catalog (Milestones 1–13)

- **App Platform (`run_app!`):** Typed `AppConfig` and `AppMetrics` shell (`src/app_shell.jl`) unifying CPU, tiled CPU, and OpenGL 3.3, live multi-monitor fractional HiDPI (`wm_refresh_dpi!`), `--idle-wait`, headless checks, trim-safe `export_plot_csv` and `export_png`, pure-Julia `load_png`, `ui_alert_box`, and disk-cached `SGF2` SDF atlases with on-demand UTF-8 glyph paging (`DynamicGlyphCache`, `ensure_glyph!`).
- **Containers and data UI:** `begin_hstack!`, `begin_vstack!`, `begin_zstack!`, flow `begin_wrap!` / `end_wrap!`, `begin_panel!`, `begin_card!` / `end_card!` (with `ElevationLevel` and `ControlVariant`), `begin_button_group!` / `end_button_group!`, clipped `begin_scroll!` / `end_scroll!`, `begin_split!` / `end_split!` (close a plain stack, panel, grid, or glass panel with `end_container!`), `Z_MODAL` dialogs (`begin_modal!` / `end_modal!`, `ui_confirm_dialog!`, `ui_input_dialog!`), `Z_POPUP` context menus (`begin_context_menu!`), nested submenus (`begin_submenu!` / `end_submenu!`), menu separators (`ui_menu_separator!`), rich `ui_menu_item!` (`icon`, `checkable`, `checked`, `disabled`), and tooltips (`ui_tooltip!`), virtualized sortable tables (`begin_table!`, `table_row!`, `end_table!`, with multi-row selection, column visibility, ellipsis, and inline edit), `ui_canvas!`, `Texture2D` / `ui_image!` / `ui_heatmap!` (`CMAP_*`), `ui_markdown!`, light, dark, and `starship_theme()` `Theme` presets (`theme_from_seed`, `wcag_contrast_ratio`, `ThemeTokens`, `with_tokens`, `ElevationLevel`, `elevation_shadow`, `load_theme_ini_tokens`, `platform_is_dark_mode`; see [Theming & Design Tokens](@ref guide_theming)), vector `IconKind`s (with `ICON_NONE`), per-element `TextAlign` (`TEXT_START` .. `TEXT_BOTTOM_END`), and regular, bold, and mono SDF fonts.
- **Controls, instrumentation, and plots:** `ui_button!` (with `ControlVariant`, `ControlSize`, leading `icon`, and `text_align`), `ui_label!`, `ui_metric!`, `ui_progress!`, `ui_text_input!`, `ui_code_editor!` (word navigation, double- and triple-click selection, `Ctrl+F` / `Ctrl+H`), `ui_checkbox!`, `ui_toggle!`, `ui_slider!` (with `step`, `ticks`, and `vertical`), closable and reorderable `ui_tab_bar!`, `ui_dropdown!`, `ui_breadcrumbs!`, `ui_spinner!`, `ui_date_picker!`, `ui_icon_button!` (with `control_size` and `variant`), `ui_spinbox!`, `ui_gauge!`, `ui_led!`, `ui_segmented!`, virtualized `LogBuffer` `ui_text_area!`, and plot views (`StripBuffer`, min-max decimation, dual Y, `PlotLinkGroup`, `C1` / `C2` cursors). Milestone 11 adds `ui_separator!`, `ui_badge!`, `ui_chip!`, `ui_radio_group!`, `ui_range_slider!` (with `step` and `ticks`), `begin_popover!`, `ui_text_wrapped!`, `ui_knob!`, and plot v4 (`PLOT_STEP`, `PLOT_AREA`, error bands). `SpriteQuad` is the textured quad primitive used by the showcase.
- **Glassmorphism ([Glassmorphism](@ref guide_glassmorphism)):** `GlassStyle`, `glass_style`, `draw_glass!`, `begin_glass_panel!`, `ui_glass_panel!`, `Strata.NODE_GLASS_PANEL` (unexported; call `begin_glass_panel!`), `GradientFill`, `GradientStroke`, `DropShadow`, `GlowRect`, `BackdropBlur`, `RoundedClip`, and `set_rounded_clip!`.
- **Workstation chrome and hardware I/O:** Menu bar, status bar, collapsible sections, toasts, `shortcut_pressed`, trim-safe INI `SettingsStore` (`save_window_geometry!` / `load_window_geometry!`), wait-free `SnapshotBridge{T}`, and non-blocking `poll()` TCP, UDP, Unix domain sockets (`AF_UNIX`), Windows named pipes, and serial (`src/io_poll.jl`).
- **Desktop layouts, docking, and multi-window:** `begin_grid!`, `begin_form!` / `end_form!`, scoped `push_style!` / `push_theme!` / `pop_style!` / `with_style!` / `@with_style`, `begin_tree_node!` / `ui_tree_leaf!`, `ui_combobox!`, `ui_color_picker!`, `Ctrl+K` `ui_command_palette!`, drag-and-drop (`DragPayload`, `begin_drag_source!` / `begin_drop_target!`), `DockSpace`, `WindowManager` (`wm_set_size_limits!`, `sdl_set_window_icon!`), `src/platform.jl`, `ui_file_dialog!`, and Strata Studio (`./run.sh studio`).
- **Shared-memory worker bridge (`ShmBridge`):** Zero-copy OS shared-memory slabs for `Float64` series, `UInt32` heatmap textures, and UTF-8 table cells (`shm_publish_table!`), plus async RPC (`Strata.Shm.ShmRpcState`, `shm_send_rpc!`) and worker supervision (`ShmWorkerProcess`). `ShmRpcState` and low-level wire-layout helpers live in `Strata.Shm` (also available as `Strata.<name>`). `ShmCmdRing` and `LogRing` are internal to `src/shm_bridge.jl` and are not exported. `ShmWorkbench` is the example program (`./run.sh shm-lab`, `./run.sh shm-lab-trim`), not a public type. `./run.sh shm-sysimage` builds the stock-Julia worker sysimage. A trimmed UI pairs with a stock-Julia worker (`examples/shm_worker.jl`).
- **Engineer dev mode:** `--dev` and `--dev-port=auto` enable the in-app inspector (`F12`, `Ctrl+Shift+D`, `dev_knob!`), the `DesignScene` builder (`SGUI1`, `dev_slot!`), and the loopback `DevServer` / `DevClient` control plane; `DesignScene`, `dev_slot!`, `DevServer`, and `DevClient` live in `Strata.Dev` (also available as `Strata.<name>`). `./run.sh visual-check` writes headless CPU and OpenGL PNG snapshots under `build/ui_snapshots/`. The Complete Platform Showcase is `./run.sh showcase`.

These milestones are in the tree and tracked in [CHANGELOG.md](https://github.com/dustinthomas/Strata.jl/blob/master/CHANGELOG.md). The development branch (`master`) includes the newest unreleased features while remaining Milestone 13 cross-platform CI/packaging items are still in progress.

## Measured Performance (`1280×720`, Julia `1.12.7`)

| Mode / Backend | Wall TTFF | Scene 4 p50 | Throughput | Alloc / Frame |
| :--- | ---: | ---: | ---: | ---: |
| Stock Julia (`pkgimage`, CPU 1T) | `1388.1 ms` | `2.246 ms` | `445.2 FPS` | `0 B` |
| Tiled CPU (`-t auto`, 8 threads) | — | `1.172 ms` | `853.1 FPS` | `0 B` |
| `juliac --trim=safe` (CPU 1T) | **`39.7 ms`** | `2.938 ms` | `340.4 FPS` | `0 B` |
| `juliac --trim=safe` (OpenGL 3.3 GPU) | **`73.7 ms`** | **`0.410 ms`** | **`2,436.8 FPS`** | **`0 B`** |

## Linux Packages

`Pkg.add("Strata")` installs `SDL2_jll`, `FreeType2_jll`, and bundled fallback DejaVu fonts (`assets/fonts/`) automatically. The distro development packages below are needed for standalone `--trim=safe` builds (`lib_source = "system"`, `gcc`) and contributor/distro test suites (`./run.sh test`, `Pkg.test()`):

```bash
# Ubuntu / Debian
sudo apt-get install -y libsdl2-dev libfreetype6-dev fonts-dejavu-core gcc

# Fedora
sudo dnf install -y SDL2-devel freetype-devel dejavu-sans-fonts dejavu-sans-mono-fonts gcc

# Rocky Linux / RHEL 9
sudo dnf install -y dnf-plugins-core epel-release && sudo dnf config-manager --set-enabled crb
sudo dnf install -y SDL2-devel freetype-devel dejavu-sans-fonts dejavu-sans-mono-fonts gcc

# Arch Linux
sudo pacman -S sdl2 freetype2 ttf-dejavu gcc

# openSUSE Tumbleweed
sudo zypper install -y SDL2-devel freetype2-devel dejavu-fonts gcc
```

These are the packages the distro matrix installs before it builds Strata (see [`.github/workflows/linux-matrix.yml`](https://github.com/dustinthomas/Strata.jl/blob/master/.github/workflows/linux-matrix.yml)). That workflow runs only on `workflow_dispatch` or a `v*` tag. The matrix image also installs an Xvfb stack for the OpenGL job; the lines above are the compiler, SDL2, FreeType, and font packages.

## Windows FreeType Notes (Trim-Only Direct Load)

`Pkg.add("Strata")` users on Windows load FreeType 2 and SDL2 automatically via `FreeType2_jll` and `SDL2_jll` (overridable via `Preferences.jl` — see [Windows Setup](windows_setup.md)).

The `STRATA_LIBFREETYPE` environment variable and `build\win-deps` / executable-directory DLL search apply **only to standalone `juliac --trim=safe` builds** (`lib_source = "system"`), which load FreeType dynamically via Win32 `LoadLibraryExW`:

- **`STRATA_LIBFREETYPE`:** set it to an absolute path. Drive paths (`C:\deps\freetype-2.13.3\freetype.dll`) and UNC or extended paths (`\\server\share\freetype.dll`, `\\?\C:\deps\freetype.dll`) are accepted. Relative paths are rejected. When the variable is set, Strata does not also search the executable directory.
- **Executable-directory fallback:** when `STRATA_LIBFREETYPE` is unset, Strata looks only next to the running executable, first for `freetype.dll`, then for `libfreetype-6.dll`. The current directory and `PATH` are not searched.
- **Linux and macOS:** `STRATA_LIBFREETYPE` is ignored. Linux uses `libfreetype.so.6`. macOS uses `libfreetype.6.dylib`.

```powershell
$env:STRATA_LIBFREETYPE = "C:\deps\freetype-2.13.3\freetype.dll"
```

```cmd
set STRATA_LIBFREETYPE=C:\deps\freetype-2.13.3\freetype.dll
```

The Windows struct offsets used by Strata are tested with FreeType 2.13.3 and 2.15.0. FreeType does not ship official Windows binaries.

- **Community build:** [ubawurinna/freetype-windows-binaries v2.13.3](https://github.com/ubawurinna/freetype-windows-binaries/releases/tag/v2.13.3). In that tag the 64-bit DLL is `release dll\win64\freetype.dll` (not `win32`). Later tags, including v2.15.0, put it at `release dll\x64\`. That DLL has no extra runtime DLLs to place beside it. It does need the Microsoft Visual C++ 2015-2022 Redistributable (x64), which installs into system folders. Published SHA-256: `48267DF7F4619AB4B12A8EE75D513C4C378A30BFEC5C48CBABCB678B72F8F697`. Check with `(Get-FileHash .\freetype.dll -Algorithm SHA256).Hash`. The 32-bit `win32` DLL fails `LoadLibraryExW` with Windows error 193 (`ERROR_BAD_EXE_FORMAT`). Strata reports that as `Could not load FreeType library from STRATA_LIBFREETYPE: <value>` (or the executable-directory error when the variable is unset) and does not print the Win32 code.
- **vcpkg:** `vcpkg install freetype:x64-windows`
- **MSYS2:** `pacman -S mingw-w64-x86_64-freetype` (installs `libfreetype-6.dll`)

vcpkg and MSYS2 builds often depend on zlib, libpng, bzip2, brotli, and harfbuzz. Strata loads FreeType with `LoadLibraryExW` and `LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS`, so those DLLs have to sit in the same folder as `freetype.dll` or `libfreetype-6.dll`.

When FreeType cannot be loaded, `load_sdf_font` throws one of these `ErrorException` messages:

- `STRATA_LIBFREETYPE must be an absolute path, got: <value>`
- `Could not load FreeType library from STRATA_LIBFREETYPE: <value>`
- `Could not load FreeType library: set STRATA_LIBFREETYPE to an absolute DLL path or place freetype.dll / libfreetype-6.dll next to the executable`

Julia runtime DLLs for a trimmed executable are a separate requirement. `run.ps1` puts Julia 1.12's `Sys.BINDIR` first on `PATH` before it starts `build\*.exe`. See the README platform section.

## `./run.sh` Commands

`./run.sh help` prints this list. When a trimmed binary exists, the app targets below exec that binary instead of `julia`.

| Command | Purpose |
| :--- | :--- |
| `julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'` | Standard `Pkg.test()` suite |
| `./run.sh test` | Unit, `isbits`, layout, static-dispatch (`code_typed`), and dependency-rule tests |
| `./run.sh prepush` | Fast additive pre-push sanity checks (`scripts/prepush_check.jl`; never replaces a gate) |
| `./run.sh test-png-bounds` | `test/test_png_decode.jl` with `--check-bounds=yes` |
| `./run.sh app` | Golden visual regression plus headless CPU zero-allocation checks |
| `./run.sh e2e-ui` | Deterministic multi-frame synthetic `InputState` replay (CPU and OpenGL 3.3) |
| `./run.sh docs` | Build and verify the Documenter site (`docs/build/`) |
| `./run.sh docs-assets` | Regenerate the user-manual PNGs and MP4s |
| `./run.sh gallery-assets` | Regenerate scripted MP4 and WebP assets for the Showcase Gallery |
| `./run.sh visual-check` | Headless CPU and OpenGL UI snapshots (`build/ui_snapshots/*.png`) |
| `./run.sh distro-test` | Docker verification across the Linux distro matrix |
| `./run.sh trim` | `juliac --experimental --trim=safe` binary `build/strata_demo`, then a smoke check |
| `./run.sh crap` | Per-method CRAP score (Core CRAP ≤ 30) |
| `./run.sh mutate <src/file.jl>` | Scoped AST mutation testing for one pure-logic `src/` file |
| `./run.sh sysimage` | PackageCompiler sysimage `build/strata_sysimage.so` |
| `./run.sh shm-sysimage` | PackageCompiler sysimage for the ShmWorkbench stock-Julia worker |
| `./run.sh bench` | Stock Julia vs sysimage vs `juliac --trim=safe` startup and throughput |
| `./run.sh bench-backends` | CPU vs tiled CPU vs OpenGL 3.3 |
| `./run.sh demo` | Interactive demo. Add `--backend=gl --idle-wait` for a GPU window that sleeps while idle |
| `./run.sh gallery` / `./run.sh gallery-trim` | Widget gallery (`examples/widget_gallery.jl`, `build/strata_gallery`) |
| `./run.sh showcase` | Complete Platform Showcase (`examples/showcase.jl`). Adds `--backend=gl --idle-wait`, and uses `build/strata_showcase` when it exists. |
| `./run.sh showcase-trim` | `juliac --trim=safe` binary `build/strata_showcase`, then headless CPU and OpenGL smoke checks (`scripts/build_showcase_trimmed.jl`) |
| `./run.sh package <app>` | Package a `--trim=safe` app and its Julia runtime libraries into `build/dist/` (`scripts/package_app.jl`) |
| `./run.sh rga` / `./run.sh rga-trim` | RGA spectrum analyzer (`examples/rga_viewer.jl`, `build/strata_rga`) |
| `./run.sh vacuum` / `./run.sh vacuum-trim` | Vacuum telemetry monitor (`examples/vacuum_monitor.jl`, `build/strata_vacuum`) |
| `./run.sh vtools` / `./run.sh vtools-trim` | Vacuum units and gauges (`examples/vacuum_tools.jl`, `build/strata_vtools`) |
| `./run.sh plife` / `./run.sh plife-trim` | ParticleLife (`examples/particle_life.jl`, `build/strata_plife`) |
| `./run.sh starship` / `./run.sh starship-trim` | Glassmorphism Starship Console (`examples/starship_console.jl`, `build/strata_starship`) |
| `./run.sh element-viewer` | Periodic Table Element Viewer (`examples/element_viewer.jl`) |
| `./run.sh hmi` / `./run.sh hmi-trim` | Process HMI (`examples/process_hmi.jl`, `build/strata_hmi`) |
| `./run.sh studio` / `./run.sh studio-trim` | Strata Studio (`examples/studio_inspector.jl`, `build/strata_studio`) |
| `./run.sh shm-lab` / `./run.sh shm-lab-trim` | Shared-memory workbench (`examples/shm_workbench.jl`, `build/strata_shm_workbench`) |

On Windows, `.\run.ps1 help` lists the targets that launcher implements, including `setup-deps` and `gauntlet`.
