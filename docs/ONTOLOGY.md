# `Strata` Domain Ontology & Ubiquitous Language

- **Status:** Approved (Milestones 1 & 2 Baseline + Milestone 3 Draft Vocabulary)
- **Scope:** `Strata` Core, Adapters, Platform Shell, and Downstream Apps (`examples/`)
- **Review Cadence:** Reviewed and approved by the project owner at every milestone boundary and whenever a new Core subsystem or public seam is introduced.
- **Related Docs:** [`CONTRIBUTING.md`](../CONTRIBUTING.md), [`Invariants & testing`](./src/dev/invariants_and_testing.md), [`ADR-0001`](./adr/0001-static-dispatch-drawlist-aot.md), [`ADR-0002`](./adr/0002-flat-layout-retained-widget-state.md), [`ADR-0003`](./adr/0003-snapshot-bridge-and-engineering-plots.md), [`ADR-0004`](./adr/0004-app-shell-themes-tables.md), [`ADR-0005`](./adr/0005-textures-heatmaps-png-and-atlas-cache.md), [`ADR-0006`](./adr/0006-controls-typography-canvas.md), [`ADR-0007`](./adr/0007-plots-v3-chrome-and-io-poll.md), [`ADR-0008`](./adr/0008-desktop-layouts-tree-and-editor.md), [`Milestone 1 Spec`](./specs/milestone-1-core-gui.md), [`Milestone 2 Spec`](./specs/milestone-2-engineering-core.md), [`Milestone 3 Spec`](./specs/milestone-3-app-platform-data-ui.md), [`Milestone 4 Spec`](./specs/milestone-4-textures-heatmaps-sim.md), [`Milestone 5 Spec`](./specs/milestone-5-controls-typography-canvas.md), [`Milestone 6 Spec`](./specs/milestone-6-plots-chrome-io.md), [`Milestone 7 Spec`](./specs/milestone-7-desktop-ui-widgets.md)

---

## 1. Layer & Dependency Ontology (Inward Only)

Downstream packaging scripts can include `scripts/StrataBuild.jl` and call
`StrataBuild.bundle_native_dependencies!` to stage native libraries for macOS
JuliaC bundles. This build utility sits outside the runtime dependency graph.

`Strata` enforces Clean Architecture mechanically in `test/runtests.jl` (`Clean Architecture Dependency Rule`). Dependencies flow strictly inward:

```mermaid
flowchart TD
    Apps["Downstream Apps & Examples (demo.jl, rga_viewer.jl, vacuum_monitor.jl)"] --> Shell
    Apps --> Core
    Shell["Platform Shell (src/sdl_events.jl, src/sdl.jl, src/demo_scenes.jl)"] --> Adapters
    Shell --> Core
    Adapters["Adapters (src/ttf_atlas.jl, src/rasterizer.jl, src/tiled_rasterizer.jl, src/gl_backend.jl)"] --> Core
    Core["Pure Core (types, snapshot, font, font_atlas, drawlist, widgets, ui_state, ui_overlays, ui_plots, layout_engine, ui_containers, ui_widgets)"]
```

| Layer | Boundary Rules | Files |
| :--- | :--- | :--- |
| **Pure Core** | Zero I/O (`open`, `println`), zero C/FFI (`ccall`, `@ccall`, `SDL_`, `FT_`), zero `Framebuffer` / `GLBackend`. 100% concrete `isbits` / flat arrays, `0 B/frame`, `CRAP <= 30.0`. | `src/types.jl`, `src/snapshot.jl`, `src/font.jl`, `src/font_atlas.jl`, `src/drawlist.jl`, `src/widgets.jl`, `src/ui_state.jl`, `src/ui_overlays.jl`, `src/ui_plots.jl`, `src/ui_heatmap.jl`, `src/ui_icons.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_accessibility.jl`, `src/ui_glass.jl`, `src/ui_widgets.jl`, `src/ui_table.jl`, `src/ui_controls.jl`, `src/ui_chrome.jl`, `src/ui_desktop.jl`, `src/ui_code_editor.jl`, `src/live_edit.jl` |
| **Adapters** | Font loading (FreeType) & rendering backends (CPU, Tiled CPU, Layer Cache, OpenGL 3.3 Core, PNG). Consume `DrawList` + `SDFFontAtlas`; never import SDL2 or shell state. | `src/ttf_atlas.jl`, `src/rasterizer.jl`, `src/tiled_rasterizer.jl`, `src/layer_cache.jl`, `src/gl_backend.jl`, `src/png_export.jl` |
| **Platform Shell** | OS windowing, SDL2 event/clipboard/idle-wait decoding, INI settings persistence, POSIX `poll()` I/O, `run_app!`, interactive demo scenes. | `src/sdl_events.jl`, `src/sdl.jl`, `src/settings.jl`, `src/io_poll.jl`, `src/app_shell.jl`, `src/demo_scenes.jl` |
| **Apps / Examples** | Domain models, custom canvases, and `@main` entrypoints built *on top of* `Strata` without modifying `src/` or `Project.toml`. | `examples/demo.jl`, `examples/rga_viewer.jl`, `examples/vacuum_monitor.jl`, `examples/vacuum_tools.jl`, `examples/particle_life.jl`, `examples/process_hmi.jl`, `examples/studio_inspector.jl` |

---

## 2. Frame Dataflow & State Ownership Lifecycle

Every frame executes deterministically in a single pass over pre-allocated buffers:

```mermaid
flowchart LR
    SDL["SDL2 Events / SDL_WaitEventTimeout"] --> Input["InputState (Per-Frame Snapshot)"]
    Input --> UI["UIContext (begin_frame! -> widgets -> end_frame!)"]
    UI --> Layout["LayoutBuffer (2-Pass Solve + Clip Stack)"]
    UI --> Store["WidgetStateStore (Retained Rect/Scroll/Split/Open)"]
    UI --> Ov["OverlayQueue (Z_BASE, Z_POPUP, Z_MODAL)"]
    Layout --> DL["DrawList (40B isbits DrawCommands)"]
    Ov --> DL
    DL --> Backends["CPU / Tiled CPU / OpenGL 3.3 GPU"]
```

### Ownership Rules
1. **Per-Frame Transient (Reset Every Frame):** `LayoutBuffer.nodes`, `LayoutBuffer.strings`, `OverlayQueue.items`, `DrawList.commands`, and `InputState` per-frame deltas (`mouse_clicked`, `last_key`, `wheel_x`/`wheel_y`, `text_len`).
2. **Retained Cross-Frame (Library-Owned in `UIContext`):** `WidgetStateStore` (`last_rect`, `scroll_y`, `content_h`, `split_ratio`, open/drag flags keyed by `WidgetID`), `FocusState` (`focused_id`, `prev_focus_order`), and `OverlayQueue.prev_items` (used for next-frame reverse-Z hit-testing).
3. **App-Owned Domain State:** Application structs (`DemoState`, `RGAAppState`), `TextBuffer` instances, and pre-formatted display strings live in the app so the library never allocates or owns domain data.

---

## 3. Ubiquitous Concept Taxonomy *(Implemented — Milestone 1)*

### Geometry, Primitives, & `DrawList`
| Concept | Source | Role & Invariant |
| :--- | :--- | :--- |
| `Vec2`, `ColorRGBA`, `Rect`, `ClipRect` | `src/types.jl` | Concrete `isbits` value types; `Float32` coordinates, packed `ARGB8888` `UInt32` color. |
| `AbstractPrimitive` (`Rect`, `RoundedRect`, `Circle`, `Line`, `Triangle`, `Glyph`, `SDFGlyph`) | `src/types.jl` | Concrete `isbits` shapes lowered via static multiple dispatch `draw!(list, prim, style)`. |
| `Fill`, `Stroke` | `src/types.jl` | `AbstractStyle` concretes for fill color and stroke color/width. |
| `DrawCommand`, `DrawList` | `src/types.jl`, `src/drawlist.jl` | 40-byte `isbits` tagged union command buffer; backend-agnostic single source of truth. |
| `SDFFontAtlas`, `GlyphMetric` | `src/font_atlas.jl` | Pure Core SDF glyph metrics + `measure_text_width` / `draw_sdf_*!` (`0 B/frame`). |

### Layout Engine, Containers & Widgets
| Concept | Source | Role & Invariant |
| :--- | :--- | :--- |
| `UIContext` | `src/layout_engine.jl` | Per-app orchestrator holding `SDFFontAtlas`, `InputState`, `Theme`, `LayoutBuffer`, `WidgetStateStore`, `FocusState`, `OverlayQueue`. |
| `LayoutBuffer`, `LayoutNode`, `NodeKind` | `src/layout_engine.jl` | Pre-allocated flat `Vector{LayoutNode}` arena resolved in 2 linear passes (bottom-up measure, top-down place) and emitted iteratively with a hierarchical clip stack. Includes `NODE_GLASS_PANEL` with preallocated `glass_styles` table. |
| `Edges`, `Align`, `Theme` | `src/ui_state.jl` | Concrete `isbits` padding, cross-axis alignment (`ALIGN_START/CENTER/END/STRETCH`), and palette/radius tokens. |
| `WidgetID`, `widget_id`, `push_id!` / `pop_id!` | `src/ui_state.jl`, `src/ui_containers.jl` | 64-bit FNV-1a scoped widget identifier (`WIDGET_ID_NONE == 0` sentinel). |
| `WidgetStateStore`, `WidgetEntry` | `src/ui_state.jl` | Power-of-two open-addressed flat table storing persistent widget geometry/scroll/split/open state. |
| `FocusState` | `src/ui_state.jl`, `src/ui_containers.jl` | Deterministic `Tab` / `Shift+Tab` focus ring + `Enter`/`Space`/`Escape` handling (`is_focused`, `request_focus!`, `clear_focus!`). |
| `OverlayQueue`, `OverlayLayer`, `OverlayItem` | `src/ui_overlays.jl` | Deferred Z-layers (`Z_BASE`, `Z_POPUP`, `Z_MODAL`) drawn after base layout and hit-tested in reverse Z-order so popups escape `ScrollArea` clips. |
| `TextBuffer` | `src/ui_state.jl`, `src/ui_widgets.jl` | Pre-allocated mutable UTF-8 byte buffer with cursor, selection, and clipboard editing (`0 B/frame`). |
| Containers (`begin_hstack!`, `begin_vstack!`, `begin_zstack!`, `begin_panel!`, `begin_scroll!`, `begin_split!`) | `src/ui_containers.jl` | Plain Julia `if`/`for` immediate-mode containers (`scroll_visible_range` supports 10k+ row virtual lists at `< 0.25 ms`, `0 B`). |
| Controls (`ui_label!`, `ui_button!`, `ui_text_input!`, `ui_checkbox!`, `ui_toggle!`, `ui_slider!`, `ui_tab_bar!`, `ui_dropdown!`, `ui_progress!`, `ui_metric!`, `ui_rect!`, `ui_spacer!`) | `src/ui_containers.jl`, `src/ui_widgets.jl` | Concrete-return immediate-mode widgets (`Bool`, `Float32`, `Int32`, `Nothing`) with zero closures and zero dynamic dispatch. |

### Two-Gear App Model
- **Dev / Script Path (`julia --project=. examples/<app>.jl`):** Fast edit-run iteration (~1–1.5 s launch) with `0 B/frame` runtime rendering and idiomatic Julia I/O.
- **Ship / AOT Path (`juliac --experimental --trim=safe`):** Same Core + Shell compiled into a `~3 MiB` standalone native binary (`build/strata_demo`, `build/strata_rga`) with `~250–565 ms` cold-start TTFF and `62–104 MiB` RSS.

---

## 4. Non-Negotiable Invariants

1. **Concrete `isbits` Types:** Primitives, vertices, batches, `DrawCommand`, `LayoutNode`, `WidgetEntry`, and `OverlayItem` remain concrete `isbits`.
2. **Zero Steady-State Heap Allocations:** `@allocated == 0` (`max_frame_alloc_bytes=0`) across layout, widgets, tessellation, and rendering.
3. **Zero Dynamic Dispatch:** Hot Core and backend paths pass `code_typed` with `0` dynamic calls.
4. **Minimal JLL Dependencies & `--trim=safe`:** `Project.toml` allows only `SDL2_jll` and `FreeType2_jll` for runtime binaries (no other package dependencies); trimmed binaries use `lib_source = "system"` (zero JLLs loaded) and compile cleanly under `juliac --experimental --trim=safe`.
5. **Core Quality Gate:** `./run.sh crap` maintains `Core CRAP <= 30.0` (`0` Core hotspots).

---

## 5. Engineering Core Vocabulary *(Milestone 2 — Implemented & Approved)*

| Concept | Layer / File | Role & Contract |
| :--- | :--- | :--- |
| `SnapshotBridge{T}` (`writer_buffer`, `reader_buffer`, `publish!`, `acquire_latest!`, `snapshot_seq`) | Core (`src/snapshot.jl`) | Wait-free triple-buffered SPSC container for background compute/DAQ threads (`0 B/frame` UI reads). |
| `PlotKind` (`PLOT_LINE`, `PLOT_BAR`, `PLOT_SCATTER`), `PlotDomain`, `PlotSeriesView`, `PlotState`, `PlotConfig`, `PlotRenderReq`, `ui_plot!` | Core (`src/ui_plots.jl`, `src/ui_widgets.jl`) | Reusable 2D engineering plot widget (linear & `Log10` Y, wheel/box zoom, right-drag/`Shift+Drag` pan, double-click reset, hover tooltip). |
| `draw_sdf_sci!`, `draw_sdf_log10_tick!` | Core (`src/font_atlas.jl`) | Zero-alloc scientific notation and `10^exp` SDF/bitmap label emitters. |
| `begin_modal!`, `end_modal!`, `OVERLAY_MODAL_CAPTURE` | Core (`src/ui_overlays.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`) | `Z_MODAL` backdrop-dimmed dialog container capturing pointer & keyboard input (`Tab` trap, `Escape` / outside-click dismissal). |
| `LogBuffer`, `push_log_line!`, `clear_log!`, `log_line_count`, `log_get_line`, `ui_text_area!` | Core (`src/ui_state.jl`, `src/ui_widgets.jl`) | Pre-allocated virtualized scrollable multi-line text/log viewer (`0 B/frame`). |
| `mouse_right_down`, `mouse_right_clicked`, `mouse_double_clicked`, `SDL_DROPFILE` (`input_dropped_path`) | Core (`src/types.jl`) + Shell (`src/sdl_events.jl`) | Extended mouse & file drag-and-drop input decoding. |
| `native_open_file`, `native_open_folder` | Shell (`src/sdl_events.jl`) | Trim-safe Linux `zenity`/`kdialog` subprocess picker via libc `popen`/`pclose`. |

---

## 5b. Proposed Vocabulary *(Milestone 3 — Draft, Pending Owner Review)*

| Proposed Concept | Planned Layer / File | Role & Contract |
| :--- | :--- | :--- |
| `AppConfig`, `run_app!`, `dpi_scale` | Shell (`src/app_shell.jl`, `src/sdl.jl`, `src/gl_backend.jl`) | Zero-alloc typed app runner handling CLI flags, CPU/Tiled/GL, HiDPI drawable scaling, headless 0-alloc gate, and `--idle-wait`. |
| `run_live!`, `stop_live!`, `LiveHandle` | Core seam (`src/live_edit.jl`) + Shell (`src/app_shell.jl`) + optional `ext/StrataReviseExt.jl` | REPL live editing. `run_app!` stays `0 B/frame`. Revise is a weakdep and is not loaded by `--trim=safe`. |
| `dark_theme()`, `light_theme()`, `set_theme!` | Core (`src/ui_state.jl`, `src/layout_engine.jl`) | Built-in Light & Dark `Theme` presets switchable at runtime without allocations. |
| Dual-Slot Monospace `SDFFontAtlas` (`code \| 0x80`), `default_system_mono_font_path` | Core (`src/font_atlas.jl`) + Adapter (`src/ttf_atlas.jl`) | Packs monospace ASCII `32..126` into slots `128+b` of the single `1024×1024` SDF atlas (`0` extra GL textures/draw calls); `mono::Bool = false` on `ui_label!`/`ui_text_area!` and on `TableColumn`. |
| `TableColumn`, `TableState`, `begin_table!`, `table_row!`, `end_table!` | Core (`src/ui_table.jl`, `src/layout_engine.jl`) | Virtualized sortable data table (`scroll_visible_range`, header sort indicators, row selection, `0 B/frame` for 10k+ rows). |
| `begin_context_menu!`, `end_context_menu!`, `ui_menu_item!`, `ui_tooltip!` | Core (`src/ui_overlays.jl`, `src/ui_widgets.jl`) | `Z_POPUP` right-click context menus and hover tooltips with automatic viewport clamping. |
| `PlotMarker`, `PlotSeriesView.label`, `export_plot_csv` | Core (`src/ui_plots.jl`) + Shell (`src/app_shell.jl`) | Plot v2 in-plot legend, horizontal/vertical reference threshold lines, and trim-safe CSV export. |

---

## 5c. Proposed Vocabulary *(Milestone 4 — Implemented, Pending Owner Review)*

| Concept | Layer / File | Role & Contract |
| :--- | :--- | :--- |
| `Texture2D`, `ImageQuad`, `CMD_IMAGE_QUAD` | Core (`src/types.jl`, `src/drawlist.jl`) + Adapters | Mutable ARGB8888 texture buffer (`version` dirty counter) + `isbits` quad primitive deduplicated in `DrawList.textures` across CPU, Tiled CPU & GL (`GL_TEXTURE1`). |
| `Colormap`, `HeatmapState`, `ui_image!`, `ui_heatmap!` | Core (`src/ui_heatmap.jl`, `src/layout_engine.jl`, `src/ui_widgets.jl`) | Zero-alloc colormaps (`CMAP_VIRIDIS`, `CMAP_INFERNO`, `CMAP_PLASMA`, `CMAP_GRAYSCALE`), colorbar, and hover cell readout. |
| `export_png`, `gl_read_framebuffer!`, `_load_sdf_cache` | Adapter (`src/png_export.jl`, `src/gl_backend.jl`, `src/ttf_atlas.jl`) | Pure-Julia trim-safe PNG writer + GL readback + `/tmp` binary SDF atlas cache. |

---

## 5d. Proposed Vocabulary *(Milestone 5 — Implemented, Pending Owner Review)*

| Concept | Layer / File | Role & Contract |
| :--- | :--- | :--- |
| `FontSlot`, `ENG_UNICODE_CP`, `SGF2` | Core (`src/types.jl`, `src/font_atlas.jl`) + Adapter (`src/ttf_atlas.jl`) | 3 font slots (`FONT_REGULAR`, `FONT_MONO`, `FONT_BOLD`) with 144 glyphs/slot (ASCII + 48 curated engineering symbols) packed in `DrawCommand._pad1` (`36 B` `isbits`) and cached as `SGF2`. |
| `ui_canvas!`, `end_base!`, `begin_canvas!`, `end_canvas!`, `end_overlays!` | Core (`src/ui_containers.jl`, `src/ui_widgets.jl`) | 2-stage frame flush guaranteeing custom 2D canvases clip inside `Z_BASE` strictly under `Z_POPUP` and `Z_MODAL`. |
| `IconKind`, `draw_icon!`, `ui_icon!`, `ui_icon_button!` | Core (`src/ui_icons.jl`, `src/ui_controls.jl`) | 22 zero-dep geometric vector icons rendered via `DrawList` primitives at `0 B/frame`. |
| `SpinBoxState`, `ui_spinbox!`, `GaugeConfig`, `ui_gauge!`, `AnnunciatorState`, `ui_led!`, `ui_segmented!` | Core (`src/ui_controls.jl`, `src/layout_engine.jl`) | Precision controls & SCADA instrumentation (`live = false` default explicit commit + `live = true`, scientific notation, radial gauges, LEDs, segmented selector) at `0 B/frame`. |

---

## 5e. Proposed Vocabulary *(Milestone 6 — Implemented, Pending Owner Review)*

| Concept | Layer / File | Role & Contract |
| :--- | :--- | :--- |
| `StripBuffer`, `MinMaxDecimator`, `PlotLinkGroup`, `MeasurementCursor (C1/C2)` | Core (`src/ui_plots.jl`, `src/ui_widgets.jl`) | Full-history ring buffer, 100k-pt min-max pixel-bucket decimation (`0 B/frame`), Dual-Y (`y_axis = 0x01`), synced X-zoom/pan/hover, and draggable `C1`/`C2` cursors (`Δx`, `Δy`, `1/Δx` Hz). |
| `MenuBar`, `StatusBar`, `Accordion`, `ToastQueue`, `shortcut_pressed` | Core (`src/ui_chrome.jl`, `src/ui_overlays.jl`) | Workstation chrome (`begin_menu_bar!`, `begin_menu!`, `begin_status_bar!`, `begin_section!`, `Z_POPUP` toasts, `shortcut_pressed`) at `0 B/frame`. |
| `SettingsStore`, `IOPollEndpoint` | Shell (`src/settings.jl`, `src/io_poll.jl`) | Trim-safe INI/KV persistence (`fopen`/`fread`/`fwrite`) and non-blocking POSIX `poll()` / Win32 TCP/UDP/`AF_UNIX`/named-pipe/Serial hardware I/O (`0 B` steady-state polling inside `step_fn`). |

---

## 5f. Proposed Vocabulary *(Milestone 7 — Implemented, Pending Owner Review)*

| Concept | Layer / File | Role & Contract |
| :--- | :--- | :--- |
| `GridLayout`, `FormLayout`, `StyleStack` (`push_style!`/`pop_style!`) | Core (`src/layout_engine.jl`, `src/ui_containers.jl`) | Fixed-column `begin_grid!`, 2-column `begin_form!`/`begin_form_row!`, and zero-alloc `Theme` override stack (`0 B/frame`). |
| `TreeNode`, `ComboBoxState`, `ColorPickerState`, `CommandPaletteState` | Core (`src/ui_desktop.jl`, `src/ui_state.jl`) | Hierarchical `begin_tree_node!`/`ui_tree_leaf!`, searchable `ui_combobox!`, HSV `ui_color_picker!`, and `Ctrl+K` `Z_MODAL` `ui_command_palette!` (`0 B/frame`). |
| `CodeBuffer`, `SyntaxMode`, `ui_code_editor!` | Core (`src/ui_code_editor.jl`, `src/font_atlas.jl`) | Pre-allocated multi-line UTF-8 editor with `line_starts` index, line numbers, clipboard, and Julia/INI token tinting (`0 B/frame`). |

---

## 5g. Proposed Vocabulary *(Milestone 8 — Implemented, Pending Owner Review)*

| Concept | Layer / File | Role & Contract |
| :--- | :--- | :--- |
| `DockSpace`, `DockNode`, `DockPane`, `DockZone` | Core (`src/ui_dock.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`) | Flat-pool binary split-tree docking (`NODE_DOCK_SPACE`, `NODE_DOCK_PANE`) with tabbed leaves, divider resize, 5-zone drag-to-dock compass, close/reopen, pop-out, and deterministic layout serialization (`0 B/frame`). |
| `FileDialogState`, `FileEntry`, `FileDialogMode`, `ui_file_dialog!` | Core (`src/ui_file_dialog.jl`) + Shell (`src/sdl_events.jl`) | Pure-Core modal file/folder picker (`0 B/frame`) populated via `file_dialog_scan_dir!`. |
| `WindowManager`, `ManagedWindow`, `sdl_event_window_id` | Shell (`src/multi_window.jl`, `src/sdl_events.jl`, `src/gl_backend.jl`) | Primary + secondary OS windows with `windowID` event routing, shared OpenGL 3.3 Core context (`gl_make_current!`), and Pop-Out / Re-Dock support (`0 B/frame`). |
| `platform_os_symbol`, `platform_temp_dir`, `platform_build_file_dialog_cmd` | Adapter (`src/platform.jl`) | Cross-platform Linux/Windows/macOS abstraction for `LIBSDL2`, `LIBFREETYPE` (with Windows `STRATA_LIBFREETYPE` / exe-directory DLL resolution in `src/ttf_atlas.jl`), system fonts, temp/cache dirs, and native open/save/folder dialogs. |

---

## 5h. Proposed Vocabulary *(Milestone 9 — Implemented, Pending Owner Review)*

| Concept | Layer / File | Role & Contract |
| :--- | :--- | :--- |
| `ShmSpec`, `ShmLayout`, `ShmCommand`, `ShmSlotMeta` | Core (`src/shm_protocol.jl`) | Pure `isbits` cross-process shared-memory layout calculator, 64-byte cache-line-aligned `ShmCommand`, header validation, and heartbeat liveness (`0` I/O, `0` ccalls). |
| `ShmBridge`, `shm_create`, `shm_attach`, `shm_publish!`, `shm_acquire!`, `shm_send_cmd!`, `shm_drain_logs!` | Shell (`src/shm_bridge.jl`) | OS shared-memory mapping (POSIX `shm_open`/`mmap` & Windows `CreateFileMappingA`/`MapViewOfFile`) with wait-free triple-buffered zero-copy `PlotSeriesView` & `Texture2D` slabs, `ShmCmdRing`, UTF-8 `LogRing`, and `shm_spawn_worker` (`0 B/frame`). |

---

## 5i. Proposed Vocabulary *(Milestone 10 — Implemented, Pending Owner Review)*

| Concept | Layer / File | Role & Contract |
| :--- | :--- | :--- |
| `DevState`, `DevOverrideTable`, `DevKnobEntry`, `dev_knob!`, `dev_command!` | Core (`src/dev_state.jl`, `src/ui_dev.jl`) | Lazy-initialized in-app Dev Mode state, Knuth backward-shift override table, input masking, isolated `dev_ui` HUD, and zero-closure `--trim=safe` live tuning hooks (`0 B/frame`). |
| `NODE_FREE_CANVAS`, `NODE_FREE_ITEM`, `DesignScene`, `DesignRuntimePool`, `dev_slot!` | Core (`src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_designer.jl`) | Freeform snap-grid canvas, flat `isbits` retained UI builder (`PLACE_FLOW`/`PLACE_FREE`), pre-allocated Play Mode pool (`0 B/frame`), Undo/Redo, and hybrid `dev_slot!` injection. |
| `SGUI1`, `sgui_serialize`, `sgui_deserialize!`, `design_generate_julia!` | Core (`src/sgui_format.jl`, `src/sgui_codegen.jl`) | Escaped O(N) versioned `.sgui` serialization (atomic `rename()` save in Shell) and `Meta.parse`-valid live Julia codegen. |
| `DevCodec`, `DevServer`, `DevClient`, `RemoteTreeNode`, `RemoteKnobInfo` | Core (`src/dev_protocol.jl`) + Shell (`src/dev_bridge.jl`, `src/io_poll.jl`) | 12-byte LE framed binary protocol over hardened Linux/macOS/Windows Winsock2 `IOPollEndpoint` (`127.0.0.1` loopback, token auth, `0 B/frame` idle poll). |

---

## 5j. Proposed Vocabulary *(Milestone 11 — Implemented, Pending Owner Review)*

| Concept | Layer / File | Role & Contract |
| :--- | :--- | :--- |
| `CursorKind`, `begin_disabled!`, `ui_needs_redraw` | Core (`src/types.jl`, `src/ui_containers.jl`) + Shell (`src/sdl.jl`, `src/app_shell.jl`) | OS cursor feedback (`SDL_CreateSystemCursor`), nested input/focus/dimming scopes (`NODE_FLAG_DISABLED`), and 60 Hz `--idle-wait` wakeups while animations/timers run. |
| `EditHistory`, `EditOp`, `code_buffer_find_next!` | Core (`src/ui_state.jl`, `src/ui_widgets.jl`, `src/ui_code_editor.jl`) | Preallocated `isbits` op-ring + byte slab (`0 B` Undo/Redo `Ctrl+Z`/`Ctrl+Y` and `Ctrl+F` search). |
| `compact_theme`, `high_contrast_theme`, `scale_theme`, `with_theme`, `save_theme_ini`, `load_theme_ini` | Core (`src/ui_state.jl`) + Shell (`src/settings.jl`, `src/app_shell.jl`) | Density/accessibility presets, runtime `Ctrl±`/`Ctrl+0` UI scaling, INI persistence, and custom font paths. |
| `ui_separator!`, `ui_badge!`, `ui_radio_group!`, `ui_range_slider!`, `begin_popover!`, `ui_text_wrapped!`, `ui_knob!` | Core (`src/ui_widgets.jl`, `src/ui_containers.jl`, `src/ui_controls.jl`, `src/layout_engine.jl`) | Zero-alloc desktop widgets, `Z_POPUP` anchored popovers with layered shadows, and rotary engineering knob. |
| `PLOT_STEP`, `PLOT_AREA`, `PlotSeriesView.y_err`, `PlotState.hidden_mask`, `export_plot_png` | Core (`src/ui_plots.jl`) + Adapter (`src/png_export.jl`) | Plot v4 series modes, shaded `y ± σ` error bands, clickable legend series toggling, and offscreen PNG export. |

| `GlassStyle`, `glass_style`, `draw_glass!`, `begin_glass_panel!`, `ui_glass_panel!`, `NODE_GLASS_PANEL` | Core (`src/types.jl`, `src/drawlist.jl`, `src/layout_engine.jl`, `src/ui_glass.jl`) + Adapters | `isbits` frosted-glass style, Dual-Kawase GL backdrop blur (8/frame budget, `reuse_backdrop` snapshot sharing) with deterministic CPU/Tiled `fallback_alpha` tint, analytic SDF shadow/glow (`DropShadow`, `GlowRect`), linear gradient fill/stroke (`GradientFill`, `GradientStroke`), and `RoundedClip` / `set_rounded_clip!` (`0 B/frame`). |
| `GpuExportBuffer`, `gpu_export_frame!`, `gpu_validate_buffer`, `gpu_shader_source` | Adapters (`src/gpu_export.jl`, `src/gpu_shaders.jl`) + `shaders/es300/` | `SGCB` v1.0 little-endian GPU command-buffer export (`GpuExportHeader`, `GpuAtlasRecord`, `GpuTextureRecord`, `GpuBatchRecord`, `GpuBlurOpRecord`, `GpuExtEntry`), overflow-safe validation/decoding, `0 B/frame` steady state, and compile-time embedded GLSL ES 3.00 / GL 3.30 single-source shaders. |
| `LayerCache`, `RetainedLayer`, `execute_cached!`, `begin_scroll_hint!` | Core (`src/drawlist.jl`) + Adapters (`src/layer_cache.jl`) | 5-mode CPU raster cache (`Unchanged -> Scroll Blit -> Dirty -> Prefix -> Full`), clip-aware dirty diff, `CMD_SCROLL_HINT` (`0x16`), offscreen [`RetainedLayer`](@ref) (`render_layer!`, `composite_layer!`), and hollow-interior shadow/glow bounds (`0 B/frame`, bit-exact with `execute!`). |

---

## 6. Review & Approval Log

| Date | Scope Reviewed | Owner Status | Notes |
| :--- | :--- | :--- | :--- |
| 2026-11-23 | Sections 1–5 (Milestone 1 Baseline + Milestone 2 Draft) | **Approved** | Owner approved initial ontology before starting `M2-S1`. |
| 2026-11-23 | `M2-S1`..`M2-S6` Milestone 2 Engineering Core (`SnapshotBridge`, `SDL_DROPFILE`/picker, `ui_plot!`, `begin_modal!`/`LogBuffer`, RGA + Vacuum apps, Scene 4, `ADR-0003`) | **Approved** | Owner approved Milestone 2 ontology baseline before starting Milestone 3. |
| 2026-11-23 | Section 5b (Milestone 3 App Platform & Data UI: `run_app!`, `light_theme`/`dark_theme`, Dual-Slot Mono, `begin_table! / table_row! / end_table!`, `Z_POPUP` Menus/Tooltips, Plot v2, `ADR-0004`) | **Implemented — Pending Owner Review** | Implemented across `M3-S1`..`M3-S6` (`test/runtests.jl`, `rga-trim`, `vacuum-trim`, `vtools-trim`). |
| 2026-11-23 | Section 5c (Milestone 4 Textures, Heatmaps, PNG Export, SDF Cache & ParticleLife, `ADR-0005`) | **Implemented — Pending Owner Review** | Implemented across `M4-S1`..`M4-S5` (`test/runtests.jl`, `plife-trim`). |
| 2026-11-24 | Section 5d (Milestone 5 Controls Instrumentation, Engineering Typography, Vector Icons, `ui_canvas!` & `ProcessHMI`, `ADR-0006`) | **Implemented — Pending Owner Review** | Implemented across `M5-S1`..`M5-S5` (`test/runtests.jl`, `hmi-trim`, `plife-trim`). |
| 2026-11-24 | Section 5e (Milestone 6 Plot v3, Workstation Chrome, INI `SettingsStore`, POSIX `poll()` I/O, `ProcessHMI` Workstation, `ADR-0007`) | **Implemented — Pending Owner Review** | Implemented across `M6-S1`..`M6-S5` (`test/runtests.jl`, `test_plots_v3.jl`, `test_chrome_settings.jl`, `test_io_poll.jl`, `hmi-trim`). |
| 2026-11-24 | Section 5f (Milestone 7 Phase B Desktop Layouts, Scoped Styling, Tree, Rich Controls, Code Editor & `Strata Studio`, `ADR-0008`) | **Implemented — Pending Owner Review** | Implemented across `M7-S1`..`M7-S5` (`test/runtests.jl`, `test_desktop_ui.jl`, `test_code_editor.jl`, `studio-trim`). |
| 2026-11-24 | Section 5g (Milestone 8 Docking Workspaces, Multi-Window OS Shell, Cross-Platform Parity & `ADR-0009`) | **Implemented — Pending Owner Review** | Implemented across `M8-S1`..`M8-S5` (`test/runtests.jl`, `test_platform_dialogs.jl`, `test_docking.jl`, `test_multi_window.jl`, `studio-trim`). |
| 2026-11-24 | Section 5h (Milestone 9 Zero-Copy Shared-Memory Worker Bridge `ShmBridge`, `ShmWorkbench` & `ADR-0010`) | **Implemented — Pending Owner Review** | Implemented across `M9-S1`..`M9-S4` (`test/test_shm_bridge.jl`, `test/test_shm_example.jl`, `shm-lab-trim`). |
| 2026-11-24 | Section 5i (Milestone 10 Engineer Dev Mode, Visual UI Builder `DesignScene`/`SGUI1`, Native `DevServer`/`DevClient` & `ADR-0011`) | **Implemented — Pending Owner Review** | Implemented across `M10-S0`..`M10-S7` (`test/test_dev_mode.jl`, `test/test_dev_protocol.jl`, `test/test_designer.jl`, `test/test_sgui_codegen.jl`, `test/test_dev_live_e2e.jl`, `./run.sh visual-check`). |
| 2026-11-26 | Section 5j (Milestone 11 Desktop Polish, Widgets, Plot v4, Undo/Redo, 2D Scroll, Resizable Tables & `ADR-0012`) | **Implemented — Pending Owner Review** | Implemented across `M11-S1`..`M11-S7` (`test/test_m11_*.jl`, `./run.sh e2e-ui`, `./run.sh visual-check`). |
| 2026-11-26 | Milestone 12 & 13 (`load_png`, `IconKind`, `ui_markdown!`, `ShmBridge v2`, `DynamicGlyphCache`, `wm_refresh_dpi!`, `package_app.jl`, `ADR-0013`, `ADR-0014`) | **Implemented — Pending Owner Review** | Implemented across `M12-S1`..`M13-S4` (`test/test_m12_*.jl`, `test/test_m13_*.jl`, `./run.sh package gallery`). |
