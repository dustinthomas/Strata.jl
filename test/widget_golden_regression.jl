using Test
using Strata

if !@isdefined(GoldenDiffStats)
    include("golden_harness.jl")
end

const WIDGET_GOLDEN_DIR = joinpath(@__DIR__, "golden", "widgets")
const _WG_DT = 0.016f0

function _wg_render_scene!(
    w::Int,
    h::Int,
    atlas::SDFFontAtlas,
    build_frame!::F,
) where {F}
    fb_seq = Framebuffer(w, h)
    fb_tiled = Framebuffer(w, h)
    work = TileWork(fb_tiled; ntiles = 4)
    list = DrawList(16384)
    vp = Rect(0.0f0, 0.0f0, Float32(w), Float32(h))

    # 2 warmup frames at fixed dt = 0.016f0 (zero wall-clock calls)
    bg = rgba(15, 23, 42)
    for frame_idx in 1:2
        reset!(list)
        bg = build_frame!(list, vp, frame_idx)
        clear!(fb_seq, bg)
        execute!(fb_seq, list, atlas)
    end

    # Measured steady-state frame (frame_idx = 3)
    reset!(list)
    bg = build_frame!(list, vp, 3)

    clear!(fb_seq, bg)
    alloc_exec = @allocated execute!(fb_seq, list, atlas)

    clear!(fb_tiled, bg)
    execute_tiled!(fb_tiled, list, atlas, work)

    return (fb_seq, fb_tiled, alloc_exec)
end

# ---------------------------------------------------------------------------
# 1. buttons_toggles (360x220)
# ---------------------------------------------------------------------------
function _scene_buttons_toggles!(atlas::SDFFontAtlas)
    ui = UIContext(atlas, InputState())
    opts = String["Alpha", "Beta", "Gamma"]
    seg_labels = String["Day", "Week", "Month"]
    return _wg_render_scene!(360, 220, atlas, (list, vp, _) -> begin
        begin_frame!(ui, vp, _WG_DT)
        begin_panel!(ui, "Buttons & Toggles"; padding = Edges(10.0f0))
            begin_hstack!(ui; gap = 8.0f0)
                ui_button!(ui, widget_id("bt_ok"), "Apply")
                ui_icon_button!(ui, widget_id("bt_ico"), ICON_PLAY, "Run")
                begin_disabled!(ui, true)
                    ui_button!(ui, widget_id("bt_dis"), "Locked")
                end_disabled!(ui)
            end_container!(ui)
            begin_hstack!(ui; gap = 12.0f0)
                ui_checkbox!(ui, widget_id("bt_chk"), "Auto-save", true)
                ui_toggle!(ui, widget_id("bt_tog"), "Live Sync", true)
            end_container!(ui)
            ui_segmented!(ui, widget_id("bt_seg"), seg_labels, Int32(2))
            ui_radio_group!(ui, widget_id("bt_rad"), opts, Int32(2); horizontal = true)
        end_container!(ui)
        end_frame!(ui, list)
        ui.theme.bg
    end)
end

# ---------------------------------------------------------------------------
# 2. sliders_knobs_spinbox (400x240)
# ---------------------------------------------------------------------------
function _scene_sliders_knobs_spinbox!(atlas::SDFFontAtlas)
    ui = UIContext(atlas, InputState())
    sb_st = SpinBoxState()
    return _wg_render_scene!(400, 240, atlas, (list, vp, _) -> begin
        begin_frame!(ui, vp, _WG_DT)
        begin_panel!(ui, "Controls & Meters"; padding = Edges(10.0f0))
            ui_slider!(ui, widget_id("sk_sl"), "Gain", 0.65f0, 0.0f0, 1.0f0)
            ui_range_slider!(ui, widget_id("sk_rsl"), 0.20f0, 0.78f0, 0.0f0, 1.0f0; label = "Band")
            begin_hstack!(ui; gap = 16.0f0)
                ui_knob!(ui, widget_id("sk_kn"), 0.72f0, 0.0f0, 1.0f0; label = "Drive", size = 48.0f0)
                begin_vstack!(ui; gap = 6.0f0, weight = 1.0f0)
                    ui_spinbox!(ui, widget_id("sk_sb"), sb_st, 42.5, 0.0, 100.0; step = 0.5)
                    ui_progress!(ui, 0.68f0)
                    begin_hstack!(ui; gap = 12.0f0)
                        ui_led!(ui, "PWR", STATUS_OK)
                        ui_led!(ui, "WARN", STATUS_WARN)
                        ui_led!(ui, "FLT", STATUS_FAULT)
                    end_container!(ui)
                end_container!(ui)
            end_container!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        ui.theme.bg
    end)
end

# ---------------------------------------------------------------------------
# 3. inputs_dropdowns (400x240)
# ---------------------------------------------------------------------------
function _scene_inputs_dropdowns!(atlas::SDFFontAtlas)
    ui = UIContext(atlas, InputState())
    tb = TextBuffer("Strata GUI")
    tb.cursor = 6
    tb.sel_anchor = 0
    tb.blink_t = 0.1f0
    cb_st = ComboBoxState()
    cb_st.filter = TextBuffer("Free")
    dd_opts = String["CPU", "Tiled", "OpenGL"]
    cb_opts = String["FreeType", "Bitmap", "System"]
    dt_val = DateValue(2026, 12, 9)
    return _wg_render_scene!(400, 240, atlas, (list, vp, _) -> begin
        begin_frame!(ui, vp, _WG_DT)
        ui.focus.focused_id = widget_id("id_txt")
        begin_panel!(ui, "Inputs & Pickers"; padding = Edges(8.0f0))
            begin_hstack!(ui; gap = 8.0f0)
                begin_vstack!(ui; gap = 8.0f0, width = 156.0f0)
                    ui_text_input!(ui, widget_id("id_txt"), tb; placeholder = "Name...")
                    ui_dropdown!(ui, widget_id("id_dd"), Int32(2), dd_opts)
                    ui_combobox!(ui, widget_id("id_cb"), cb_st, cb_opts, Int32(1))
                end_container!(ui)
                ui_date_picker!(ui, widget_id("id_dt"), dt_val; width = 220.0f0)
            end_container!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        ui.theme.bg
    end)
end

# ---------------------------------------------------------------------------
# 4. layout_containers (400x240)
# ---------------------------------------------------------------------------
function _scene_layout_containers!(atlas::SDFFontAtlas)
    ui = UIContext(atlas, InputState())
    return _wg_render_scene!(400, 240, atlas, (list, vp, _) -> begin
        begin_frame!(ui, vp, _WG_DT)
        begin_panel!(ui, "Layout Containers"; padding = Edges(8.0f0))
            begin_split!(ui, widget_id("lc_split"); default_ratio = 0.48f0)
                begin_vstack!(ui; gap = 4.0f0)
                    begin_form!(ui; label_width = 56.0f0, gap = 4.0f0)
                        begin_form_row!(ui, "Host")
                            ui_label!(ui, "localhost")
                        end_form_row!(ui)
                        begin_form_row!(ui, "Port")
                            ui_metric!(ui, "TCP", 8080.0f0; is_int = true)
                        end_form_row!(ui)
                    end_form!(ui)
                    ui_separator!(ui; label = "Wrap")
                    begin_wrap!(ui; gap = 4.0f0, row_gap = 4.0f0)
                        ui_badge!(ui, "A1")
                        ui_badge!(ui, "B2")
                        ui_badge!(ui, "C3")
                    end_container!(ui)
                end_container!(ui)
                split_second!(ui)
                begin_vstack!(ui; gap = 6.0f0)
                    begin_hstack!(ui; gap = 4.0f0)
                        ui_label!(ui, "HStack:")
                        ui_badge!(ui, "OK")
                    end_container!(ui)
                    begin_grid!(ui, 2; gap = 6.0f0)
                        ui_rect!(ui, rgba(56, 189, 248, 180); height = 34.0f0)
                        ui_rect!(ui, rgba(52, 211, 153, 180); height = 34.0f0)
                        ui_rect!(ui, rgba(251, 191, 36, 180); height = 34.0f0)
                        ui_rect!(ui, rgba(244, 114, 182, 180); height = 34.0f0)
                    end_container!(ui)
                end_container!(ui)
            end_split!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        ui.theme.bg
    end)
end

# ---------------------------------------------------------------------------
# 5. tabs_menus_chrome (440x220)
# ---------------------------------------------------------------------------
function _scene_tabs_menus_chrome!(atlas::SDFFontAtlas)
    ui = UIContext(atlas, InputState())
    tabs = String["Overview", "Metrics", "Console"]
    crumbs = String["Workspace", "Strata.jl", "Widgets"]
    return _wg_render_scene!(440, 220, atlas, (list, vp, _) -> begin
        begin_frame!(ui, vp, _WG_DT)
        begin_vstack!(ui; gap = 6.0f0)
            begin_menu_bar!(ui)
                if begin_menu!(ui, widget_id("tm_m_file"), "File")
                    end_menu!(ui)
                end
                if begin_menu!(ui, widget_id("tm_m_view"), "View")
                    end_menu!(ui)
                end
                ui_spacer!(ui)
                ui_badge!(ui, "v0.2")
            end_menu_bar!(ui)
            ui_tab_bar!(ui, widget_id("tm_tabs"), Int32(2), tabs)
            begin_panel!(ui, "Navigation & Chrome"; padding = Edges(8.0f0), weight = 1.0f0)
                ui_breadcrumbs!(ui, widget_id("tm_bc"), crumbs)
                begin_hstack!(ui; gap = 10.0f0)
                    ui_spinner!(ui; size = 20.0f0)
                    ui_badge!(ui, "PASS"; color = ui.theme.success)
                    ui_badge!(ui, "WARN"; color = ui.theme.warning)
                    ui_label!(ui, "Deterministic frame 3")
                end_container!(ui)
            end_container!(ui)
            begin_status_bar!(ui)
                ui_label!(ui, "Ready")
                ui_spacer!(ui)
                ui_label!(ui, "CPU 0 B/f")
            end_status_bar!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        ui.theme.bg
    end)
end

# ---------------------------------------------------------------------------
# 6. table_v2 (440x260)
# ---------------------------------------------------------------------------
function _scene_table_v2!(atlas::SDFFontAtlas)
    ui = UIContext(atlas, InputState())
    cols = TableColumn[
        TableColumn("Name"; width = 150.0f0),
        TableColumn("Status"; width = 90.0f0),
        TableColumn("Description"; width = 160.0f0),
    ]
    st = TableState()
    st.selected_row = Int32(2)
    st.selected_mask[1] = (UInt64(1) << 1) | (UInt64(1) << 3)
    rows = Vector{String}[
        String["buttons_toggles", "OK", "Primary interactive button controls"],
        String["sliders_knobs", "OK", "Continuous and discrete numeric inputs"],
        String["inputs_dropdowns", "WARN", "Text buffer selection and combo box"],
        String["layout_containers", "OK", "Split, grid, form, and wrap containers"],
        String["table_v2", "OK", "Multi-select header and ellipsis truncation"],
        String["overlays_themes", "OK", "Modal, popover, toast, and theme inset"],
    ]
    return _wg_render_scene!(440, 260, atlas, (list, vp, _) -> begin
        begin_frame!(ui, vp, _WG_DT)
        begin_panel!(ui, "Table v2"; padding = Edges(8.0f0))
            vis = begin_table!(ui, widget_id("tbl_v2"), st, cols, length(rows); row_h = 26.0f0)
            for idx in vis
                table_row!(ui, widget_id(Int32(idx)), st, idx, rows[idx], cols; row_h = 26.0f0)
            end
            end_table!(ui, length(rows), vis; row_h = 26.0f0)
        end_container!(ui)
        end_frame!(ui, list)
        ui.theme.bg
    end)
end

# ---------------------------------------------------------------------------
# 7. tree_scroll (400x240)
# ---------------------------------------------------------------------------
function _scene_tree_scroll!(atlas::SDFFontAtlas)
    ui = UIContext(atlas, InputState())
    return _wg_render_scene!(400, 240, atlas, (list, vp, _) -> begin
        begin_frame!(ui, vp, _WG_DT)
        begin_panel!(ui, "Tree & Scroll"; padding = Edges(8.0f0))
            begin_hstack!(ui; gap = 8.0f0)
                begin_vstack!(ui; gap = 4.0f0, width = 166.0f0)
                    if begin_section!(ui, widget_id("ts_sec"), "Hierarchy")
                        open_node, _ = begin_tree_node!(ui, widget_id("ts_root"), "src/"; default_open = true)
                        if open_node
                            ui_tree_leaf!(ui, widget_id("ts_l1"), "rasterizer.jl"; selected = true)
                            ui_tree_leaf!(ui, widget_id("ts_l2"), "layout.jl")
                            end_tree_node!(ui)
                        end
                        end_section!(ui)
                    end
                end_container!(ui)
                begin_scroll!(ui, widget_id("ts_scr"); height = 180.0f0, width = 206.0f0, horizontal = true, content_width = 640.0f0)
                    for i in 1:10
                        ui_label!(ui, "Row $(i): deterministic content wider than viewport 0123456789ABCDEF")
                    end
                end_scroll!(ui)
            end_container!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        ui.theme.bg
    end)
end

# ---------------------------------------------------------------------------
# 8. plot_v4_modes (480x300)
# ---------------------------------------------------------------------------
function _scene_plot_v4_modes!(atlas::SDFFontAtlas)
    ui = UIContext(atlas, InputState())
    xs = Float64[1, 2, 3, 4, 5, 6, 7, 8]
    y_line = Float64[1.2, 2.4, 3.8, 6.5, 11.0, 18.5, 29.0, 44.0]
    y_err = Float64[0.5, 1.0, 1.6, 2.8, 4.8, 8.0, 12.5, 19.0]
    y_bar = Float64[0.8, 1.5, 2.2, 3.1, 5.0, 8.2, 12.0, 19.0]
    y_scat = Float64[1.6, 2.9, 4.4, 7.2, 12.5, 21.0, 32.0, 48.0]
    s_line = PlotSeriesView[PlotSeriesView(xs, y_line, rgba(56, 189, 248); label = "Signal", y_err = y_err)]
    s_bar = PlotSeriesView[PlotSeriesView(xs, y_bar, rgba(52, 211, 153); label = "Base")]
    s_scat = PlotSeriesView[PlotSeriesView(xs, y_scat, rgba(251, 191, 36); label = "Pts")]
    ps_line = PlotState()
    ps_bar = PlotState()
    ps_scat = PlotState()
    cfg_line = PlotConfig(; kind = PLOT_LINE, log_y = true, show_legend = true, x_label = "Sample", y_label = "Log")
    cfg_bar = PlotConfig(; kind = PLOT_BAR, show_legend = true)
    cfg_scat = PlotConfig(; kind = PLOT_SCATTER, show_legend = true)
    return _wg_render_scene!(480, 300, atlas, (list, vp, _) -> begin
        begin_frame!(ui, vp, _WG_DT)
        begin_panel!(ui, "Plot v4 Modes"; padding = Edges(8.0f0))
            ui_plot!(ui, widget_id("pl_line"), ps_line, s_line, cfg_line; height = 128.0f0)
            begin_hstack!(ui; gap = 6.0f0)
                ui_plot!(ui, widget_id("pl_bar"), ps_bar, s_bar, cfg_bar; width = 220.0f0, height = 104.0f0)
                ui_plot!(ui, widget_id("pl_scat"), ps_scat, s_scat, cfg_scat; width = 220.0f0, height = 104.0f0)
            end_container!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        ui.theme.bg
    end)
end

# ---------------------------------------------------------------------------
# 9. gauges_heatmap (440x240)
# ---------------------------------------------------------------------------
function _scene_gauges_heatmap!(atlas::SDFFontAtlas)
    ui = UIContext(atlas, InputState())
    g_ok = GaugeConfig(; min_val = 0.0, max_val = 100.0, warn_val = 65.0, fault_val = 85.0, units = "%", label = "CPU")
    g_warn = GaugeConfig(; min_val = 0.0, max_val = 100.0, warn_val = 65.0, fault_val = 85.0, units = "C", label = "TEMP")
    g_flt = GaugeConfig(; min_val = 0.0, max_val = 100.0, warn_val = 65.0, fault_val = 85.0, units = "Pa", label = "VAC")
    hs = HeatmapState(8, 8; cmap = CMAP_VIRIDIS)
    mat = Float64[(i + j) / 16.0 for i in 1:8, j in 1:8]
    update_heatmap!(hs, mat)
    return _wg_render_scene!(440, 240, atlas, (list, vp, _) -> begin
        begin_frame!(ui, vp, _WG_DT)
        begin_panel!(ui, "Gauges & Heatmap"; padding = Edges(8.0f0))
            begin_vstack!(ui; gap = 6.0f0)
                begin_hstack!(ui; gap = 16.0f0)
                    ui_gauge!(ui, widget_id("gh_ok"), 38.0, g_ok; width = 82.0f0, height = 82.0f0)
                    ui_gauge!(ui, widget_id("gh_wn"), 74.0, g_warn; width = 82.0f0, height = 82.0f0)
                    ui_gauge!(ui, widget_id("gh_fl"), 93.0, g_flt; width = 82.0f0, height = 82.0f0)
                end_container!(ui)
                ui_heatmap!(ui, widget_id("gh_hm"), hs, mat; width = 280.0f0, height = 96.0f0)
            end_container!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        ui.theme.bg
    end)
end

# ---------------------------------------------------------------------------
# 10. color_picker_markdown (440x240)
# ---------------------------------------------------------------------------
function _scene_color_picker_markdown!(atlas::SDFFontAtlas)
    ui = UIContext(atlas, InputState())
    cp_st = ColorPickerState(rgba(56, 189, 248))
    md_text = "# Strata UI\n- **Zero alloc** CPU\n- `isbits` commands"
    wrap_text = "Wrapped text inside panel bounds."
    return _wg_render_scene!(440, 240, atlas, (list, vp, _) -> begin
        begin_frame!(ui, vp, _WG_DT)
        begin_panel!(ui, "Color Picker & Markdown"; padding = Edges(8.0f0))
            begin_hstack!(ui; gap = 10.0f0)
                ui_color_picker!(ui, widget_id("cpm_cp"), cp_st; width = 176.0f0)
                begin_vstack!(ui; gap = 6.0f0, weight = 1.0f0)
                    ui_markdown!(ui, widget_id("cpm_md"), md_text)
                    ui_separator!(ui)
                    ui_text_wrapped!(ui, wrap_text)
                end_container!(ui)
            end_container!(ui)
        end_container!(ui)
        end_frame!(ui, list)
        ui.theme.bg
    end)
end

# ---------------------------------------------------------------------------
# 11. code_editor (440x240)
# ---------------------------------------------------------------------------
function _scene_code_editor!(atlas::SDFFontAtlas)
    ui = UIContext(atlas, InputState())
    src = """function step_frame!(fb, list, atlas)
    clear!(fb, rgba(15, 23, 42))
    execute!(fb, list, atlas)
    return 0
end"""
    cb = CodeBuffer(src)
    cb.cursor = 48
    cb.sel_anchor = 32
    cb.blink_t = 0.1f0
    return _wg_render_scene!(440, 240, atlas, (list, vp, _) -> begin
        begin_frame!(ui, vp, _WG_DT)
        ui.focus.focused_id = widget_id("ce_ed")
        begin_panel!(ui, "Code Editor (Julia)"; padding = Edges(8.0f0))
            ui_code_editor!(ui, widget_id("ce_ed"), cb; syntax = SYNTAX_JULIA, height = 180.0f0, show_line_numbers = true)
        end_container!(ui)
        end_frame!(ui, list)
        ui.theme.bg
    end)
end

# ---------------------------------------------------------------------------
# 12. overlays_themes (440x260)
# ---------------------------------------------------------------------------
function _scene_overlays_themes!(atlas::SDFFontAtlas)
    ui = UIContext(atlas, InputState())
    base_th = dark_theme()
    lt_th = light_theme()
    hc_th = high_contrast_theme()
    tq = ToastQueue(4)
    push_toast!(tq, "Baseline verified"; severity = TOAST_INFO, duration_s = 5.0f0)
    push_toast!(tq, "Zero-alloc steady"; severity = TOAST_WARN, duration_s = 5.0f0)
    return _wg_render_scene!(440, 260, atlas, (list, vp, _) -> begin
        set_theme!(ui, base_th)
        begin_frame!(ui, vp, _WG_DT)
        begin_panel!(ui, "Overlays & Themes"; padding = Edges(8.0f0))
            ui_spacer!(ui)
            begin_hstack!(ui; gap = 12.0f0)
                set_theme!(ui, lt_th)
                begin_panel!(ui, "Light Inset"; padding = Edges(6.0f0), width = 195.0f0, height = 74.0f0)
                    ui_button!(ui, widget_id("ot_lbtn"), "Light OK")
                end_container!(ui)
                set_theme!(ui, hc_th)
                begin_panel!(ui, "High Contrast"; padding = Edges(6.0f0), width = 195.0f0, height = 74.0f0)
                    ui_button!(ui, widget_id("ot_hcbtn"), "HC OK")
                end_container!(ui)
                set_theme!(ui, base_th)
            end_container!(ui)
            if begin_popover!(ui, widget_id("ot_pop"), Rect(14.0f0, 24.0f0, 110.0f0, 20.0f0), true; width = 150.0f0, height = 44.0f0)
                ui_label!(ui, "Popover details")
                end_popover!(ui)
            end
            begin_modal!(ui, widget_id("ot_mod"), "Confirm"; width = 180.0f0, height = 72.0f0)
            ui_label!(ui, "Modal overlay active")
            end_modal!(ui)
            ui_toasts!(ui, tq)
        end_container!(ui)
        end_frame!(ui, list)
        ui.theme.bg
    end)
end

const WIDGET_GOLDEN_SCENES = (
    ("buttons_toggles", 360, 220, _scene_buttons_toggles!),
    ("sliders_knobs_spinbox", 400, 240, _scene_sliders_knobs_spinbox!),
    ("inputs_dropdowns", 400, 240, _scene_inputs_dropdowns!),
    ("layout_containers", 400, 240, _scene_layout_containers!),
    ("tabs_menus_chrome", 440, 220, _scene_tabs_menus_chrome!),
    ("table_v2", 440, 260, _scene_table_v2!),
    ("tree_scroll", 400, 240, _scene_tree_scroll!),
    ("plot_v4_modes", 480, 300, _scene_plot_v4_modes!),
    ("gauges_heatmap", 440, 240, _scene_gauges_heatmap!),
    ("color_picker_markdown", 440, 240, _scene_color_picker_markdown!),
    ("code_editor", 440, 240, _scene_code_editor!),
    ("overlays_themes", 440, 260, _scene_overlays_themes!),
)

function run_widget_golden_regression(;
    update::Bool = should_update_goldens(),
    os_baseline::Bool = should_write_os_golden_baseline(),
    golden_dir::AbstractString = WIDGET_GOLDEN_DIR,
    artifact_dir::AbstractString = default_golden_artifact_dir(),
)
    atlas = empty_sdf_atlas()
    @testset "Widget Golden Regression (F3b)" begin
        for (name, w, h, scene_fn) in WIDGET_GOLDEN_SCENES
            @testset "$name" begin
                fb_seq, fb_tiled, alloc_exec = scene_fn(atlas)
                @test fb_seq.width == w
                @test fb_seq.height == h
                @test alloc_exec == 0
                @test fb_seq.pixels == fb_tiled.pixels

                golden_path = resolve_widget_golden_path(
                    golden_dir, name;
                    update = update,
                    os_baseline = os_baseline,
                )
                ok, stats = check_golden_png(
                    name, fb_seq.pixels, w, h, golden_path;
                    artifact_dir = artifact_dir,
                    channel_tol = 0,
                    max_diff_frac = 0.0,
                    update = update,
                )
                @test ok
                @test !stats.size_mismatch
                @test stats.diff_pixels == 0
                if update
                    println("Updated widget golden: ", golden_path, " (", filesize(golden_path), " B)")
                end
            end
        end
    end
end

run_widget_golden_regression()
