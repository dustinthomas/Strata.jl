"""
    Strata

Julia `1.12+` immediate-mode GUI & 2D graphics library (runtime binaries via `SDL2_jll`
and `FreeType2_jll`; no other package dependencies, zero-JLL trimmed binaries) combining
multiple dispatch over concrete `isbits` primitives, a flat reusable [`DrawList`](@ref),
a 2-pass layout engine backed by retained [`WidgetID`](@ref) state, and whole-program
native AOT compilation via `juliac --experimental --trim=safe`.

The same [`DrawList`](@ref) and [`SDFFontAtlas`](@ref) execute across three backends:
- **CPU** (`BACKEND_CPU`): Pure-Julia SDF anti-aliased software rasterizer ([`Framebuffer`](@ref), [`execute!`](@ref)).
- **Tiled CPU** (`BACKEND_TILED`): Multi-threaded horizontal tile rasterizer ([`TileWork`](@ref), [`execute_tiled!`](@ref)).
- **OpenGL 3.3 Core** (`BACKEND_GL`): Batched triangle tessellation with 4x MSAA ([`GLBackend`](@ref), [`tessellate!`](@ref)).

# Architecture Layers
- **Core** (`src/types.jl` .. `src/shm_protocol.jl`): Zero I/O, zero C/FFI, zero [`Framebuffer`](@ref).
- **Adapters** (`platform.jl`, `ttf_atlas.jl`, `rasterizer.jl`, `tiled_rasterizer.jl`, `gl_backend.jl`, `png_export.jl`).
- **Platform Shell** (`sdl_events.jl`, `sdl.jl`, `settings.jl`, `io_poll.jl`, `multi_window.jl`, `dev_bridge.jl`, `shm_bridge.jl`, `app_shell.jl`, `demo_scenes.jl`).

# Names

`draw!` appends primitives. `push_cmd!` and `push_texture!` append raw draw-list slots. `push_node!`, `push_str!`, and `push_root_node!` append layout IR. `push_id!` is the id stack. `push_style!` is the theme stack. `push_toast!`, `push_log_line!`, and `strip_push!` are domain queues. The prefixes name layers, so `push_cmd!` is not an alias of `draw!`.

`reset!` applies only to [`DrawList`](@ref). `clear!` applies only to [`Framebuffer`](@ref). Other resets and clears stay qualified (`reset_clip!`, `reset_plot_zoom!`, `clear_log!`, `strip_clear!`).

Interactive leaves take a positional [`WidgetID`](@ref). Stateless leaves (`ui_label!`, `ui_spacer!`, `ui_progress!`, `ui_metric!`, `ui_rect!`) omit it. Containers take `id` as a keyword.
"""
module Strata

const _STRATA_UUID = Base.UUID("7a3e8b12-4c91-4d5a-9b21-1f8e4a6d3c01")
const _LIB_SOURCE = let v = get(Base.get_preferences(_STRATA_UUID), "lib_source", "jll")
    v == "system" ? "system" : (v == "bundled" && Sys.isapple() ? "bundled" : "jll")
end
Base.record_compiletime_preference(_STRATA_UUID, "lib_source")

@static if _LIB_SOURCE != "system"
    using SDL2_jll: SDL2_jll
end

# JuliaC can reuse incremental package caches, so the choice must be a
# compile-time preference. Only macOS has a self-contained SDL2 wrapper.
const _TRIM_MAC_FREETYPE = _LIB_SOURCE == "bundled"

@static if _TRIM_MAC_FREETYPE
    # Resolve the app's manifest at image build time. Only the hashes, never
    # absolute paths from the build machine, are needed by the executable.
    function _jll_artifact_hash(id::Base.PkgId, name::String)
        toml = joinpath(dirname(dirname(Base.locate_package(id))), "Artifacts.toml")
        Base.include_dependency(toml)
        hash = SDL2_jll.Artifacts.artifact_hash(name, toml)
        isnothing(hash) && error("No host artifact for " * name)
        return string(hash)
    end
    const _FT_HASH, _BZ_HASH = let ft = Base.identify_package(@__MODULE__, "FreeType2_jll")
        # These JLLs are deliberately not imported, so track resolver changes explicitly.
        manifest = Base.project_file_manifest_path(Base.active_project())
        isnothing(manifest) || Base.include_dependency(manifest)
        bz = Base.identify_package(ft, "Bzip2_jll")
        (_jll_artifact_hash(ft, "FreeType2"), _jll_artifact_hash(bz, "Bzip2"))
    end
    _ft_dylib::String = ""
elseif _LIB_SOURCE == "jll"
    using FreeType2_jll: FreeType2_jll
end

export Vec2, dot2, len2,
       SnapshotBridge, writer_buffer, reader_buffer, publish!, acquire_latest!, snapshot_seq,
       ColorRGBA, rgba, color_a, color_r, color_g, color_b, with_alpha,
       ClipRect,
       VectorPath, move_to!, line_to!, quadratic_to!, cubic_to!, close_path!, draw_path!,
       AbstractStyle, Fill, Stroke,
       AbstractPrimitive, Rect, RoundedRect, Circle, Line, Triangle, FontSlot, FONT_REGULAR, FONT_MONO, FONT_BOLD, SDFGlyph,
       Texture2D, texture_mark_dirty!, texture_set_pixel!, ImageQuad, SpriteQuad,
       CmdKind, CMD_IMAGE_QUAD, CMD_SPRITE_QUAD, DrawCommand, DrawList, reset!, push_cmd!, push_texture!,
       GlyphMetric, GlyphKey, DynamicGlyphCache, SDFFontAtlas, empty_sdf_atlas, ensure_glyph!, default_system_font_path, default_system_mono_font_path, default_system_bold_font_path,
       AtlasMetadata, bake_atlas, load_atlas,
       load_sdf_font, glyph_metric, text_baseline_at_center, text_top_at_baseline, measure_text_width, measure_bytes_width,
       measure_int_width, measure_fixed2_width, measure_sci_width, measure_log10_tick_width,
       draw_sdf_text!, draw_sdf_text_ellipsis!, draw_sdf_bytes!, draw_sdf_bytes_range!, measure_bytes_range_width, draw_sdf_int!, draw_sdf_fixed2!,
       draw_sdf_sci!, draw_sdf_log10_tick!, draw_sdf_hex64!,
       draw!, set_clip!, set_rounded_clip!, reset_clip!, begin_scroll_hint!, end_scroll_hint!, draw_glass!, hit_test,
       GradientFill, GradientStroke, PanelPaint, DropShadow, GlowRect, BackdropBlur, RoundedClip, GlassStyle, glass_style,
       DrawPanelStyle, DrawPanel, DrawButtonStyle, DrawButton, DrawProgressBarStyle, DrawProgressBar, DrawCrosshair,
       KEY_TAB, KEY_RETURN, KEY_ESCAPE, KEY_SPACE, KEY_BACKSPACE, KEY_DELETE,
       KEY_PLUS, KEY_MINUS, KEY_0, KEY_1, KEY_2, KEY_3, KEY_4, KEY_A, KEY_C, KEY_D, KEY_E, KEY_F, KEY_G, KEY_H, KEY_I, KEY_K, KEY_M, KEY_O, KEY_P, KEY_R, KEY_S, KEY_T, KEY_V, KEY_X, KEY_Y, KEY_Z,
       KEY_RIGHT, KEY_LEFT, KEY_DOWN, KEY_UP, KEY_HOME, KEY_END, KEY_F9, KEY_F12,
       CursorKind, CURSOR_ARROW, CURSOR_IBEAM, CURSOR_HAND, CURSOR_HRESIZE, CURSOR_VRESIZE, CURSOR_CROSSHAIR, CURSOR_NESW, CURSOR_NWSE,
       MOD_NONE, MOD_SHIFT, MOD_CTRL, MOD_ALT,
       InputState, reset_frame_input!, input_push_text!, input_text_edit!, input_set_clipboard!, input_clipboard_string,
       input_has_dropped_file, input_set_dropped_path!, input_dropped_path,
       SDLWindow, sdl_create_window, sdl_resize_texture!,
       sdl_poll_events!, sdl_present!, sdl_destroy!, sdl_set_window_icon!, ui_alert_box,
       AudioVoice, AudioEngine, parse_wav_pcm16, audio_init!, audio_load_wav!, audio_play!, audio_update!, audio_shutdown!,
       decode_sdl_event!, sdl_poll_events_into!, sdl_wait_or_poll_events_into!, sdl_wait_or_poll_events!, sdl_start_text_input!, sdl_set_text_input_rect!,
       sdl_event_window_id,
       ManagedWindow, WindowManager, wm_open_window!, wm_close_window!, wm_set_size_limits!, wm_refresh_dpi!, wm_set_dpi_scale!, wm_find_by_win_id, wm_find_by_tag,
       wm_open_count, wm_begin_frame_inputs!, wm_route_event!, wm_poll_events!, wm_present_window!, wm_destroy!,
       platform_os_symbol, platform_temp_dir, platform_regular_font_paths, platform_mono_font_paths, platform_bold_font_paths,
       platform_is_dark_mode,
       native_open_file, native_save_file, native_open_folder, file_dialog_scan_dir!,
       DialogLabels, FileDialogMode, FILE_DIALOG_OPEN, FILE_DIALOG_SAVE, FILE_DIALOG_FOLDER,
       FileEntry, FileDialogState, open_file_dialog!, close_file_dialog!, file_dialog_set_entries!, ui_file_dialog!,
       Edges, Align, ALIGN_START, ALIGN_CENTER, ALIGN_END, ALIGN_STRETCH,
       TextAlignH, TEXT_ALIGN_START, TEXT_ALIGN_CENTER, TEXT_ALIGN_END,
       TextAlignV, TEXT_VALIGN_TOP, TEXT_VALIGN_CENTER, TEXT_VALIGN_BOTTOM,
       TextStyle, TextAlign, TEXT_START, TEXT_CENTER, TEXT_END,
       TEXT_TOP_START, TEXT_TOP_CENTER, TEXT_TOP_END,
       TEXT_BOTTOM_START, TEXT_BOTTOM_CENTER, TEXT_BOTTOM_END,
       WidgetID, WIDGET_ID_NONE, widget_id,
       Theme, default_theme, dark_theme, light_theme, compact_theme, high_contrast_theme, starship_theme, theme_from_seed,
       scale_theme, with_theme, set_theme!, wcag_contrast_ratio,
       ControlVariant, VARIANT_PRIMARY, VARIANT_SECONDARY, VARIANT_OUTLINE, VARIANT_GHOST, VARIANT_DESTRUCTIVE, VARIANT_SUBTLE, VARIANT_GLASS,
       ControlSize, SIZE_XS, SIZE_SM, SIZE_MD, SIZE_LG,
       SurfaceRole, surface_style, SURFACE_BACKGROUND, SURFACE_CARD, SURFACE_INSET, SURFACE_TOOLBAR,
       SURFACE_INTERACTIVE, SURFACE_POPUP, SURFACE_MODAL, SURFACE_FLOATING_NAV, SURFACE_SELECTED,
       ElevationLevel, ELEV_NONE, ELEV_SM, ELEV_MD, ELEV_LG,
       UIDensity, DENSITY_COMPACT, DENSITY_STANDARD, DENSITY_COMFORTABLE, DENSITY_TOUCH,
       DensityMetrics, density_metrics, set_density!,
       ThemeTokens, theme_tokens, with_tokens, set_tokens!, elevation_shadow,
       WidgetEntry, WidgetStateStore,
       save_theme_ini, load_theme_ini, load_theme_ini_tokens,
       ENTRY_FLAG_SPLIT_INIT, ENTRY_FLAG_OPEN, ENTRY_FLAG_DRAGGING, ENTRY_FLAG_SECTION_INIT, ENTRY_FLAG_TREE_INIT,
       FocusState, TextBuffer, EditHistory, DragPayload, text_buffer_undo!, text_buffer_redo!,
       LogBuffer, push_log_line!, clear_log!, log_line_count, log_get_line,
       state_get_or_insert!,
       OverlayLayer, Z_BASE, Z_POPUP, Z_MODAL, OverlayKind, OVERLAY_RECT, OVERLAY_DROPDOWN, OVERLAY_MODAL_CAPTURE, OVERLAY_TOOLTIP, OVERLAY_TOAST,
       OverlayItem, OverlayQueue,
       overlay_hit_test, overlay_begin_frame!, overlay_end_frame_sync!, overlay_pointer_captured,
       overlay_push_rect!, overlay_push_dropdown!, overlay_push_modal_capture!, overlay_push_tooltip!, overlay_push_toast!, emit_overlays!,
       PlotKind, PLOT_LINE, PLOT_BAR, PLOT_SCATTER, PLOT_STEP, PLOT_AREA,
       PlotDomain, PlotMarker, PlotSeriesView, StripBuffer, strip_push!, strip_clear!, strip_length, strip_view, strip_copy_into!,
       PlotConfig, PlotState, PlotLinkGroup, reset_plot_link!, plot_link_set_cursors!, plot_cursor_delta, PlotRenderReq,
       reset_plot_zoom!, fill_nice_linear_ticks!, fill_nice_log_ticks!, compute_plot_bounds, compute_plot_bounds_y2,
       update_plot_interaction!,
       LayoutNode, LayoutBuffer, reset_layout_buffer!, push_str!, push_node!, push_root_node!, push_text_buffer!, push_plot_req!, push_image_tex!, push_heatmap_req!, push_dock_space!,
       DockZone, DOCK_NONE, DOCK_CENTER, DOCK_LEFT, DOCK_RIGHT, DOCK_TOP, DOCK_BOTTOM,
       DockNodeKind, DOCK_NODE_EMPTY, DOCK_NODE_LEAF, DOCK_NODE_SPLIT_H, DOCK_NODE_SPLIT_V,
       DockNode, DockPane, DockSpace,
       dock_find_pane, dock_add_pane!, dock_split_node!, dock_move_pane!, dock_close_pane!, dock_reopen_pane!,
       dock_set_floating!, dock_pane_visible, dock_pane_rect, dock_popout_requested!, dock_layout!, dock_collapse_empty!,
       dock_serialize_layout, dock_deserialize_layout!,
       begin_dock_space!, begin_dock_pane!, end_dock_pane!, end_dock_space!,
       save_dock_layout!, load_dock_layout!,
       AccessibleRole, ROLE_NONE, ROLE_BUTTON, ROLE_CHECKBOX, ROLE_SWITCH, ROLE_TEXTBOX,
       ROLE_SLIDER, ROLE_COMBOBOX, ROLE_DIALOG, ROLE_PROGRESS, ROLE_TEXT,
       AccessibleNode, AccessibilitySnapshot, accessibility_snapshot!, accessible_name,
       accessible_description, accessible_value, set_accessible_name!,
       UIContext, resolve_layout!, emit_layout!,
       push_id!, pop_id!, widget_rect, is_focused, is_focus_visible, request_focus!, clear_focus!,
       begin_frame!, end_base!, end_overlays!, end_frame!,
       ScalarTransition, step_transition, ui_transition!, EasingCurve, EASE_LINEAR, EASE_SMOOTHSTEP, EASE_OUT_CUBIC,
       CubicBezier, MotionSettings, motion_settings, set_motion!, MotionValue, MotionTransition,
       motion_rect, motion_color, stagger_delay,
       ui_cursor, ui_set_cursor!, ui_caret_rect, ui_needs_redraw, begin_disabled!, end_disabled!, ui_is_disabled,
       ui_canvas!, begin_canvas!, end_canvas!,
       begin_hstack!, begin_vstack!, begin_zstack!, begin_wrap!, end_wrap!, begin_free_canvas!, begin_free_item!, begin_panel!, begin_glass_panel!, ui_glass_panel!, end_container!,
       begin_button_group!, end_button_group!, begin_card!, end_card!,
       begin_scroll!, end_scroll!, scroll_visible_range, begin_drag_source!, begin_drop_target!, begin_split!, split_second!, end_split!,
       begin_modal!, end_modal!,
       ui_label!, ui_button!, ui_spacer!, ui_progress!, ui_rect!, ui_metric!,
       text_buffer_has_selection, text_buffer_selection_range, text_buffer_delete_selection!,
       text_buffer_insert_bytes!, text_buffer_backspace!, text_buffer_delete!,
       text_buffer_move_cursor!, text_buffer_select_all!, text_buffer_copy_selection!,
       text_buffer_handle_input!, text_buffer_string, ui_text_input!,
       ui_checkbox!, ui_toggle!, ui_slider!, ui_tab_bar!, ui_tab_closed_index, ui_tab_reorder_swap, ui_tab_reorder_apply!, ui_dropdown!,
       ui_spinner!, ui_breadcrumbs!, ui_confirm_dialog!, ui_input_dialog!, DateValue, ui_date_picker!,
       ui_separator!, ui_badge!, ui_chip!, ui_radio_group!, ui_range_slider!,
       begin_popover!, end_popover!, ui_text_wrapped!,
       ui_plot!, ui_text_area!,
       begin_context_menu!, ui_menu_item!, ui_menu_separator!, begin_submenu!, end_submenu!, end_context_menu!, ui_tooltip!,
       Colormap, CMAP_VIRIDIS, CMAP_INFERNO, CMAP_PLASMA, CMAP_GRAYSCALE,
       colormap_sample, HeatmapState, HeatmapRenderReq, update_heatmap!, ui_image!, ui_heatmap!,
       IconKind, ICON_NONE, ICON_PLAY, ICON_PAUSE, ICON_STOP, ICON_SAVE, ICON_FOLDER, ICON_SETTINGS, ICON_RESET,
       ICON_ALERT, ICON_LOCK, ICON_UNLOCK, ICON_SUN, ICON_MOON, ICON_PLUS, ICON_MINUS, ICON_CHECK, ICON_CLOSE,
       ICON_VALVE, ICON_PUMP, ICON_ZOOM_IN, ICON_ZOOM_OUT, ICON_THERM, ICON_GAUGE,
       ICON_SEARCH, ICON_FILTER, ICON_UNDO, ICON_REDO, ICON_COPY, ICON_PASTE, ICON_CUT, ICON_TRASH,
       ICON_EDIT, ICON_REFRESH, ICON_INFO, ICON_WARNING, ICON_ERROR, ICON_EYE, ICON_EYE_OFF, ICON_PIN,
       ICON_HOME, ICON_FILE, ICON_FILE_PLUS, ICON_DOWNLOAD, ICON_UPLOAD, ICON_EXPORT, ICON_IMPORT,
       ICON_TERMINAL, ICON_CODE, ICON_BUG, ICON_LAYERS, ICON_GRID, ICON_LIST, ICON_TABLE, ICON_CHART,
       ICON_SLIDERS, ICON_CHEVRON_UP, ICON_CHEVRON_DOWN, ICON_CHEVRON_LEFT, ICON_CHEVRON_RIGHT,
       ICON_ARROW_UP, ICON_ARROW_DOWN, ICON_ARROW_LEFT, ICON_ARROW_RIGHT, ICON_MENU, ICON_MORE,
       ICON_PACKAGE, ICON_FUEL, ICON_ROUTE, ICON_ROCKET, ICON_EXPAND, ICON_COLLAPSE,
       draw_icon!, ui_icon!, ui_icon_button!, ui_markdown!,
       SpinBoxState, ui_spinbox!,
       AnnunciatorState, STATUS_OFF, STATUS_OK, STATUS_WARN, STATUS_FAULT, STATUS_LOCKED,
       GaugeConfig, GaugeRenderReq, ui_gauge!, ui_led!, ui_segmented!, ui_knob!,
       ToastSeverity, TOAST_INFO, TOAST_SUCCESS, TOAST_WARN, TOAST_ERROR, ToastItem, ToastQueue,
       push_toast!, step_toasts!, ui_toasts!, shortcut_pressed,
       begin_menu_bar!, end_menu_bar!, begin_menu!, end_menu!,
       begin_status_bar!, ui_status_item!, end_status_bar!,
       begin_section!, end_section!,
       Breakpoint, BP_SMALL, BP_MEDIUM, BP_LARGE, BP_WIDE, Breakpoints, width_class, ui_breakpoint,
       SizeLimits, constrained_rect, page_geometry, PageOverflow, PAGE_CLIP, PAGE_SCROLL, begin_page!, end_page!,
       begin_grid!, begin_responsive_grid!, begin_form!, end_form!, begin_form_row!, end_form_row!,
       begin_field!, end_field!, focus_first_invalid!, push_style!, push_theme!, pop_style!, with_style!, var"@with_style",
       grid_columns, grid_cell_rect, begin_grid_cell!, begin_reflow!,
       begin_tree_node!, end_tree_node!, ui_tree_leaf!,
       ComboBoxState, ui_combobox!,
       ColorPickerState, hsv_to_rgba, rgba_to_hsv, ui_color_picker!,
       CommandItem, CommandPaletteState, open_command_palette!, close_command_palette!, ui_command_palette!,
       SyntaxMode, SYNTAX_NONE, SYNTAX_JULIA, SYNTAX_INI, CodeBuffer, CodeEditorRenderReq,
       code_buffer_rebuild_lines!, code_buffer_set!, code_buffer_replace_keep_view!, code_buffer_string, code_buffer_line_col,
       code_buffer_handle_input!, code_buffer_undo!, code_buffer_redo!, code_buffer_find_next!, code_buffer_replace_next!, code_buffer_replace_all!, ui_code_editor!,
       SettingsStore, settings_load!, settings_save,
       settings_get_string, settings_get_float, settings_get_int, settings_get_bool, settings_set!,
       save_window_geometry!, load_window_geometry!,
       IOTransportKind, IO_NONE, IO_TCP, IO_UDP, IO_SERIAL, IO_UNIX, IOPollEndpoint,
       io_is_open, io_local_port, io_open_udp!, io_listen_tcp!, io_has_pending_accept, io_accept_tcp!, io_open_tcp!,
       io_begin_connect_tcp!, io_poll_connect_tcp!, io_poll_writable, io_send_tcp,
       io_listen_unix!, io_accept_unix!, io_begin_connect_unix!, io_poll_connect_unix!, io_open_unix!, io_open_pipe!, io_peer_uid,
       io_open_serial!, io_poll_read!, io_write, io_send_udp, io_close!,
       SHM_VERSION, ShmCmdKind, SHM_CMD_NONE, SHM_CMD_SET_PARAM, SHM_CMD_ACTION,
       SHM_CMD_TRIGGER_GC, SHM_CMD_RESET, SHM_CMD_SHUTDOWN,
       ShmStatus, SHM_STATUS_BOOTING, SHM_STATUS_READY, SHM_STATUS_BUSY_GC, SHM_STATUS_STOPPED,
       ShmSpec,
       ShmRole, SHM_HOST, SHM_WORKER, ShmBridge,
       RpcStatus, RPC_IDLE, RPC_RUNNING, RPC_DONE, RPC_FAILED, RPC_CANCELLED, ShmWorkerProcess,
       shm_create, shm_attach, shm_create_inmemory, shm_close!,
       shm_writer_scalars, shm_writer_xs, shm_writer_ys, shm_writer_texture, shm_writer_set_meta!, shm_publish!,
       shm_acquire!, shm_reader_meta, shm_reader_scalars, shm_reader_xs, shm_reader_ys, shm_reader_plot_views, shm_reader_texture,
       shm_host_heartbeat!, shm_worker_heartbeat!, shm_worker_status, shm_worker_pid, shm_worker_alive,
       shm_send_cmd!, shm_poll_cmd!, shm_push_log!, shm_drain_logs!, shm_spawn_worker,
       shm_publish_table!, shm_reader_table_cell, shm_reader_table_cell!,
       shm_send_rpc!, shm_rpc_call!, shm_rpc_progress, shm_rpc_cancel!, shm_worker_update_rpc!, shm_check_and_restart!,
       dev_knob!, dev_command!,
       RichTable, TableCell, TableRow, TableEvent, table_group, table_refresh!, ui_table!, table_cell_rect,
       TableColumn, TableState, begin_table!, table_row!, end_table!,
       table_is_row_selected, table_select_row!, table_clear_selection!,
       table_col_visible, table_set_col_visible!,
       Framebuffer, resize_framebuffer!, clear!, rasterize!, execute!, write_ppm, export_png, export_plot_png, export_plot_png!, load_png,
       TileWork, execute_tiled!,
       LayerCache, LayerCacheStats, layer_cache_stats, execute_cached!,
       RetainedLayer, render_layer!, resize_layer!, layer_texture, composite_layer!,
       Vertex, BatchCmd, MeshBuffer, reset_mesh!, tessellate!,
       GLBackend, gl_create_backend, gl_create_secondary_window, gl_make_current!, gl_swap_window!,
       gl_resize!, gl_finish!, gl_present!,
       gl_poll_events!, gl_destroy!, gl_read_framebuffer!,
       GpuShaderKind, GPU_SHADER_MAIN_VERT, GPU_SHADER_MAIN_FRAG, GPU_SHADER_KAWASE_VERT, GPU_SHADER_KAWASE_FRAG,
       GpuShaderTarget, GPU_SHADER_ES300, GPU_SHADER_GL330, gpu_shader_source, gpu_shader_filename,
       GPU_EXPORT_MAGIC, GPU_EXPORT_VERSION_MAJOR, GPU_EXPORT_VERSION_MINOR, GPU_EXPORT_HEADER_BYTES,
       GPU_ATLAS_RECORD_BYTES, GPU_TEXTURE_RECORD_BYTES, GPU_BATCH_RECORD_BYTES,
       GPU_VERTEX_RECORD_BYTES, GPU_INDEX_RECORD_BYTES, GPU_SDF_PARAM_RECORD_BYTES,
       GPU_BLUR_OP_RECORD_BYTES, GPU_EXT_ENTRY_BYTES,
       GPU_FRAME_FLAG_HAS_SDF_PARAMS, GPU_FRAME_FLAG_HAS_BLUR_OPS, GPU_FRAME_FLAG_ATLAS_LOADED,
       GPU_FRAME_FLAG_ATLAS_DIRTY, GPU_FRAME_FLAG_ATLAS_FULL_UPLOAD, GPU_FRAME_FLAG_HAS_EXTENSIONS,
       GPU_BATCH_FLAG_HAS_CLIP, GPU_BATCH_FLAG_HAS_RCLIP, GPU_BATCH_FLAG_HAS_BLUR_OP, GPU_BATCH_FLAG_HAS_TEXTURE,
       GPU_ATLAS_FLAG_LOADED, GPU_ATLAS_FLAG_DIRTY, GPU_ATLAS_FLAG_FULL_UPLOAD,
       GPU_ATLAS_FLAG_MONO_LOADED, GPU_ATLAS_FLAG_BOLD_LOADED,
       GPU_TEX_FLAG_DIRTY, GPU_TEX_FLAG_REALLOC, GPU_TEX_FLAG_INVALID,
       GPU_PIXEL_FORMAT_R8, GPU_PIXEL_FORMAT_ARGB8888, GPU_EXT_FLAG_REQUIRED,
       GpuExportHeader, GpuAtlasRecord, GpuTextureRecord, GpuBatchRecord, GpuBlurOpRecord, GpuExtEntry,
       GpuExportBuffer, reset_gpu_export!, gpu_export_frame!, gpu_export_bytes,
       gpu_atlas_pixels, gpu_texture_pixels,
       gpu_validate_buffer, gpu_decode_header, gpu_decode_atlas, gpu_decode_texture,
       gpu_decode_batch, gpu_decode_vertex, gpu_decode_index,
       gpu_decode_sdf_param, gpu_decode_blur_op, gpu_decode_extension,
       BACKEND_CPU, BACKEND_TILED, BACKEND_GL,
       AppConfig, AppMetrics, app_sample_rss_mib!, ui_app_metrics!, parse_app_args, run_app!, run_live!, stop_live!, LiveHandle, export_plot_csv

# Core (zero I/O, zero C/FFI, zero Framebuffer)
include("types.jl")
include("snapshot.jl")
include("font.jl")
include("drawlist.jl")
include("font_atlas.jl")
include("widgets.jl")
include("ui_state.jl")
include("ui_overlays.jl")
include("ui_plots.jl")
include("ui_heatmap.jl")
include("ui_icons.jl")
include("ui_dock.jl")
include("dev_state.jl")
include("layout_engine.jl")
include("ui_containers.jl")
include("ui_accessibility.jl")
include("ui_glass.jl")
include("ui_widgets.jl")
include("ui_table.jl")
include("ui_controls.jl")
include("ui_chrome.jl")
include("ui_desktop.jl")
include("ui_code_editor.jl")
include("ui_file_dialog.jl")
include("ui_dev.jl")
include("ui_designer.jl")
include("sgui_format.jl")
include("sgui_codegen.jl")
include("dev_protocol.jl")
include("shm_protocol.jl")
include("live_edit.jl")
# Adapters (Font & Rendering Backends)
include("platform.jl")
include("ttf_atlas.jl")
include("rasterizer.jl")
include("tiled_rasterizer.jl")
include("layer_cache.jl")
include("gpu_shaders.jl")
include("gl_backend.jl")
include("gpu_export.jl")
include("png_export.jl")
include("png_decode.jl")
# Platform Shell & Demo
include("sdl_events.jl")
include("sdl.jl")
include("sdl_audio.jl")
include("settings.jl")
include("io_poll.jl")
include("multi_window.jl")
include("dev_bridge.jl")
include("shm_bridge.jl")
include("app_shell.jl")
include("demo_scenes.jl")

public Glyph, draw_text!, draw_int!, draw_fixed2!, sdl_key_down, NodeKind

# Moved off `export` but kept public so the manual and `Strata.name` still resolve.
# `using Strata` does not import them. `using Strata.Dev` / `using Strata.Shm` does.
public SHM_MAGIC, ShmCommand, ShmSlotMeta, ShmLayout, compute_shm_layout,
    shm_validate_header, shm_is_alive, ShmRpcState,
    DEV_OVR_DX, DEV_OVR_DY, DEV_OVR_W, DEV_OVR_H, DEV_OVR_PAD, DEV_OVR_GAP,
    DEV_OVR_WEIGHT, DEV_OVR_ALIGN, DEV_OVR_BG, DEV_OVR_HIDDEN,
    DEV_OVR_FLAG_HIDDEN, DEV_OVR_FLAG_STRUCTURAL,
    DevOverride, DevOverrideTable, KnobKind, KNOB_F32, KNOB_F64, KNOB_I32, KNOB_BOOL, KNOB_CMD,
    DevKnobEntry, DevKnobTable, DevDragMode, DEV_DRAG_NONE, DEV_DRAG_MOVE,
    DEV_DRAG_RESIZE_N, DEV_DRAG_RESIZE_S, DEV_DRAG_RESIZE_E, DEV_DRAG_RESIZE_W,
    DEV_DRAG_RESIZE_NW, DEV_DRAG_RESIZE_NE, DEV_DRAG_RESIZE_SW, DEV_DRAG_RESIZE_SE, DevState,
    dev_enable!, dev_set_override!, dev_get_override, dev_clear_override!, dev_clear_all_overrides!,
    dev_intercept_input!, dev_pick_node, dev_update_interaction!,
    resolve_layout_dev!, emit_dev_overlay!, emit_dev_hud!,
    DEV_PROTO_MAGIC, DEV_PROTO_VERSION, DEV_HDR_BYTES, MAX_DEV_FRAME_BYTES, DEV_OVERRIDE_WIRE_BYTES,
    DevMsgType, DEV_MSG_HELLO, DEV_MSG_ACK, DEV_MSG_ERR, DEV_MSG_PING, DEV_MSG_PONG,
    DEV_MSG_GET_TREE, DEV_MSG_TREE_SNAP, DEV_MSG_SET_OVERLAY, DEV_MSG_SET_OVERRIDE, DEV_MSG_CLEAR_OVERRIDE,
    DEV_MSG_GET_KNOBS, DEV_MSG_KNOBS_SNAP, DEV_MSG_SET_KNOB, DEV_MSG_TRIGGER_CMD,
    DEV_MSG_SYNC_SCENE, DEV_MSG_CAPTURE_PNG, DEV_MSG_CAPTURE_RES,
    DEV_CAP_INSPECT, DEV_CAP_OVERRIDE, DEV_CAP_KNOBS, DEV_CAP_SCENE, DEV_CAP_CAPTURE, DEV_CAP_ALL,
    DevFrameHeader, DevCodec, dev_codec_reset!, dev_codec_feed!, dev_codec_next_frame!,
    dev_codec_queue_frame!, dev_codec_tx_avail, dev_codec_tx_advance!,
    dev_put_u16!, dev_put_u32!, dev_put_u64!, dev_put_f32!, dev_put_f64!,
    dev_get_u16, dev_get_u32, dev_get_u64, dev_get_f32, dev_get_f64,
    dev_encode_override!, dev_decode_override, dev_encode_tree_snapshot!, dev_encode_knobs_snapshot!,
    dev_generate_token, DevServer, dev_server_start!, dev_server_stop!,
    dev_server_wait_cap_ms, dev_server_post_frame!, dev_server_poll!,
    DesignWidgetKind, DW_VSTACK, DW_HSTACK, DW_PANEL, DW_GRID, DW_FREE_CANVAS,
    DW_LABEL, DW_BUTTON, DW_SPACER, DW_PROGRESS, DW_METRIC,
    DW_CHECKBOX, DW_TOGGLE, DW_SLIDER, DW_TEXT_INPUT, DW_SPINBOX, DW_DROPDOWN,
    DW_LED, DW_GAUGE, DW_PLOT, PlacementMode, PLACE_FLOW, PLACE_FREE,
    DesignNode, DesignRuntimePool, DesignScene,
    design_is_container, design_find_node, design_add_node!, design_move_node!,
    design_reparent_node!, design_delete_node!, design_undo!, design_redo!,
    render_design_scene!, ui_design_canvas!, dev_slot!,
    sgui_serialize, sgui_deserialize!, sgui_save_file, sgui_load_file!,
    design_generate_julia, design_generate_julia!, dev_export_override_patch!,
    RemoteTreeNode, RemoteKnobInfo, dev_decode_tree_snapshot!, dev_decode_knobs_snapshot!,
    dev_server_consume_scene!,
    DevClient, dev_client_connect!, dev_client_disconnect!, dev_client_poll!,
    dev_client_ping!, dev_client_req_tree!, dev_client_set_overlay!,
    dev_client_set_override!, dev_client_clear_override!,
    dev_client_req_knobs!, dev_client_set_knob!, dev_client_trigger_cmd!,
    dev_client_sync_scene!, dev_client_req_capture!,
    dev_capture_frame_png!, dev_render_inspector_window!

# Unexported aliases. `export_old=false` keeps `using Strata` from importing the old names.
Base.@deprecate_binding PanelStyle DrawPanelStyle false
Base.@deprecate_binding Panel DrawPanel false
Base.@deprecate_binding ButtonStyle DrawButtonStyle false
Base.@deprecate_binding Button DrawButton false
Base.@deprecate_binding ProgressBarStyle DrawProgressBarStyle false
Base.@deprecate_binding ProgressBar DrawProgressBar false
Base.@deprecate_binding Crosshair DrawCrosshair false
Base.@deprecate_binding SDLK_ESCAPE KEY_ESCAPE false
Base.@deprecate_binding SDLK_SPACE KEY_SPACE false
Base.@deprecate_binding SDLK_1 KEY_1 false
Base.@deprecate_binding SDLK_2 KEY_2 false
Base.@deprecate_binding SDLK_3 KEY_3 false
Base.@deprecate_binding SDLK_4 KEY_4 false
Base.@deprecate_binding SDLK_PLUS KEY_PLUS false
Base.@deprecate_binding SDLK_MINUS KEY_MINUS false
Base.@deprecate_binding SDLK_R KEY_R false

include("Shm.jl")
include("Dev.jl")
public Dev, Shm

# ---------------------------------------------------------------------------
# Built-in Precompile Workload (native code cached in Julia's pkgimage!)
# ---------------------------------------------------------------------------
let
    fb = Framebuffer(64, 64)
    list = DrawList(512)
    input = InputState()
    atlas = empty_sdf_atlas()
    ui = UIContext(atlas, input)
    work = TileWork(fb; ntiles = 4)
    mesh = MeshBuffer(1024, 3072, 16)
    st = DemoState(64, 64; scene = 1, stress_count = 16)
    for sc in (Int32(1), Int32(2), Int32(3), Int32(4))
        st.scene = sc
        step_demo!(st, input, 0.016f0, 64.0f0, 64.0f0)
        render_demo!(fb, list, st, input, ui)
        execute_tiled!(fb, list, atlas, work)
        tessellate!(mesh, list, atlas, Int32(64), Int32(64))
    end
    record_frame_time!(st, 1.0f0, 0.016f0, Int32(0))
    reset!(list)
    draw!(list, Rect(2.0f0, 2.0f0, 20.0f0, 20.0f0), Stroke(rgba(255, 255, 255), 2.0f0))
    draw!(list, Circle(16.0f0, 16.0f0, 10.0f0), Stroke(rgba(255, 255, 255), 2.0f0))
    draw!(list, Triangle(Vec2(1.0f0, 1.0f0), Vec2(20.0f0, 2.0f0), Vec2(10.0f0, 20.0f0)), Stroke(rgba(255, 255, 255), 1.5f0))
    draw_glass!(list, Rect(4.0f0, 4.0f0, 32.0f0, 24.0f0), glass_style(ui.theme))
    execute!(fb, list, atlas)
    tessellate!(mesh, list, atlas, Int32(64), Int32(64))
    gbuf = GpuExportBuffer(; vcap = 1024, icap = 3072, bcap = 16, byte_cap = 32768)
    gpu_export_frame!(gbuf, list, atlas, Int32(64), Int32(64))
    gpu_validate_buffer(gpu_export_bytes(gbuf))
    lcache = LayerCache(fb)
    execute_cached!(fb, list, atlas, lcache, rgba(11, 17, 32))
    execute_cached!(fb, list, atlas, lcache, rgba(11, 17, 32))
    _ = layer_cache_stats(lcache)
    reset!(lcache)
    rlayer = RetainedLayer(32, 32)
    render_layer!(rlayer, list, atlas, rgba(11, 17, 32))
    render_layer!(rlayer, list, atlas, rgba(11, 17, 32))
    composite_layer!(fb, rlayer, Int32(0), Int32(0))
    _ = layer_texture(rlayer)
    resize_layer!(rlayer, 32, 32)
    reset!(rlayer)
end

function __init__()
    @static if _TRIM_MAC_FREETYPE
        _init_trim_freetype!()
    end
    _register_run_live_error_hint!()
    return nothing
end

end # module Strata
