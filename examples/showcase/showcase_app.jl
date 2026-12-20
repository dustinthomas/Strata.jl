include("../demo_theme.jl")

# Complete Platform Showcase — Zero-Allocation (0 B/frame), --trim=safe Flagship Demo
# Demonstrates Milestones 1–13 + SpriteQuad across 6 interactive tabs.

mutable struct ThemePlaygroundState
    preset_idx::Int32
    target_color_idx::Int32
    cp_state::ColorPickerState
    custom_theme::Theme
    custom_tokens::ThemeTokens
    override_active::Bool
    ui_scale::Float32
    radius_sm::Float32
    radius_md::Float32
    border_w::Float32
    shadow_idx::Int32
    glass_blur::Float32
    preview_toggle::Bool
    preview_check::Bool
    preview_slider::Float32
    preview_seg::Int32
    preview_dd::Int32
    preview_tab::Int32
    preset_labels::Vector{String}
    target_labels::Vector{String}
    elev_labels::Vector{String}
    variant_labels::Vector{String}
    preview_seg_opts::Vector{String}
    preview_dd_opts::Vector{String}
    preview_tab_opts::Vector{String}
    cr_labels::Vector{String}
    # P3-B demo state (preallocated, 0 B/frame)
    chip_labels::Vector{String}
    chip_selected::Vector{Bool}
    chip_visible::Vector{Bool}
    bgrp_h_active::Int32
    bgrp_v_active::Int32
    bgrp_h_labels::Vector{String}
    bgrp_v_labels::Vector{String}
end

function ThemePlaygroundState()
    th = dark_theme()
    tk = theme_tokens(th)
    cr_labels = [string(round(1.0 + 0.1 * i; digits = 1), ":1") for i in 0:200]
    return ThemePlaygroundState(
        Int32(1), Int32(1), ColorPickerState(th.accent), th, tk, false,
        1.0f0, th.radius_sm, th.radius_md, th.border_width, Int32(3), 10.0f0,
        true, true, 0.65f0, Int32(1), Int32(1), Int32(1),
        ["Dark", "Light", "Compact", "HC", "Starship"],
        ["Accent", "Bg", "Surface", "Danger"],
        ["None", "SM", "MD", "LG"],
        ["Primary", "Secondary", "Outline", "Ghost", "Destructive", "Subtle"],
        ["Alpha", "Beta", "Gamma"],
        ["Option 1", "Option 2", "Option 3"],
        ["Preview A", "Preview B"],
        cr_labels,
        ["Julia", "Zero-Alloc", "OpenGL", "Trim-Safe"],
        [true, false, true, false],
        [true, true, true, true],
        Int32(1), Int32(1),
        ["Left", "Center", "Right"],
        ["Top", "Mid", "Bot"]
    )
end

mutable struct ShowcaseAppState
    sim_steps::Int64
    sim_time::Float32
    live_running::Bool
    theme_idx::Int32
    ui_scale::Float32
    locked::Bool
    active_tab::Int32
    tab_labels::Vector{String}
    tab_order::Vector{Int32}
    theme_labels::Vector{String}
    radio_opts::Vector{String}
    radio_sel::Int32
    chk_val::Bool
    tog_val::Bool
    slider_val::Float32
    vslider_val::Float32
    range_lo::Float32
    range_hi::Float32
    knob_gain::Float32
    knob_freq::Float32
    spin_st::SpinBoxState
    spin_val::Float64
    dd_sel::Int32
    dd_opts::Vector{String}
    cb_st::ComboBoxState
    cb_sel::Int32
    cb_opts::Vector{String}
    bc_parts::Vector{String}
    dnd_bucket_a::Vector{String}
    dnd_bucket_b::Vector{String}
    dnd_in_b::Vector{Bool}
    picked_date::DateValue

    # Overlays & Dialogs
    pop_open::Bool
    show_about::Bool
    show_confirm::Bool
    show_input_dlg::Bool
    dlg_input_buf::TextBuffer
    dlg_name::String
    palette_st::CommandPaletteState
    palette_items::Vector{CommandItem}
    file_dlg::FileDialogState
    toasts::ToastQueue

    # Live Plots & Field (Tab 2)
    strip_a::StripBuffer
    strip_b::StripBuffer
    xs_view::Vector{Float64}
    ys_a_view::Vector{Float64}
    ys_b_view::Vector{Float64}
    yerr_view::Vector{Float64}
    plot_state::PlotState
    plot_kind_idx::Int32
    plot_kind_opts::Vector{String}
    show_err_band::Bool
    series_err::Vector{PlotSeriesView}
    series_plain::Vector{PlotSeriesView}
    plot_cfgs::Vector{PlotConfig}
    g_temp::GaugeConfig
    g_speed::GaugeConfig
    g_power::GaugeConfig
    hm_sts::Vector{HeatmapState}
    hm_data::Matrix{Float64}
    cmap_idx::Int32
    cmap_opts::Vector{String}

    # Table v2, Tree & 2D Scroll (Tab 3)
    table_st::TableState
    table_cols::Vector{TableColumn}
    table_rows::Vector{Vector{String}}
    cp_st::ColorPickerState

    # Canvas, Icons & Sprites (Tab 4)
    sprite_tex::Texture2D
    png_tex::Texture2D
    all_icons::Vector{IconKind}
    icon_names::Vector{String}

    # Code Editor, Markdown & Unicode (Tab 5)
    code_buf::CodeBuffer
    md_doc::String

    # DockSpace & Logs (Tab 6)
    dock_space::DockSpace
    log_buf::LogBuffer

    # Theme Playground (Tab 7)
    playground::ThemePlaygroundState

    # Status
    os_dark::Bool
    status_msg::String
    headless_menu_smoke::Bool
end

function _make_showcase_texture(w::Int, h::Int)::Texture2D
    tex = Texture2D(w, h)
    for y in 1:h, x in 1:w
        u = Float32(x - 1) / Float32(max(w - 1, 1))
        v = Float32(y - 1) / Float32(max(h - 1, 1))
        dx = u - 0.5f0
        dy = v - 0.5f0
        r = sqrt(dx * dx + dy * dy)
        if r < 0.44f0
            cr = round(Int, clamp(40 + 210 * u, 0, 255))
            cg = round(Int, clamp(90 + 160 * (1.0f0 - r * 2.0f0), 0, 255))
            cb = round(Int, clamp(180 + 75 * v, 0, 255))
            ca = (x + y) % 7 == 0 ? 255 : 235
            texture_set_pixel!(tex, x, y, rgba(cr, cg, cb, ca))
        else
            texture_set_pixel!(tex, x, y, rgba(0, 0, 0, 0))
        end
    end
    return tex
end

function _copy_strip!(xs::Vector{Float64}, ys::Vector{Float64}, sb::StripBuffer)::Nothing
    cnt = Int(sb.count)
    cap = Int(sb.capacity)
    cnt <= 0 && return nothing
    start = cnt < cap ? 1 : (Int(sb.head) % cap) + 1
    @inbounds for i in 1:cnt
        idx = ((start + i - 2) % cap) + 1
        xs[i] = sb.xs[idx]
        ys[i] = sb.ys[idx]
    end
    return nothing
end

function ShowcaseAppState()
    n_pts = 96
    strip_a = StripBuffer(n_pts)
    strip_b = StripBuffer(n_pts)
    for i in 1:n_pts
        t = Float64(i - 1) * 0.1
        strip_push!(strip_a, t, 1.8 + 1.1 * sin(0.9 * t) + 0.25 * cos(2.1 * t))
        strip_push!(strip_b, t, 1.1 + 0.7 * cos(0.65 * t))
    end
    xs_v = zeros(Float64, n_pts)
    ys_a = zeros(Float64, n_pts)
    ys_b = zeros(Float64, n_pts)
    yerr = fill(0.28, n_pts)
    _copy_strip!(xs_v, ys_a, strip_a)
    _copy_strip!(xs_v, ys_b, strip_b)

    series_err = [
        PlotSeriesView(xs_v, ys_a, rgba(56, 189, 248); label = "Signal A (y ± σ)", y_err = yerr),
        PlotSeriesView(xs_v, ys_b, rgba(52, 211, 153); label = "Reference B"),
    ]
    series_plain = [
        PlotSeriesView(xs_v, ys_a, rgba(56, 189, 248); label = "Signal A"),
        PlotSeriesView(xs_v, ys_b, rgba(52, 211, 153); label = "Reference B"),
    ]
    plot_cfgs = [
        PlotConfig(; title = "Plot v4 — Live Line Mode (Click Legend / Drag Zoom)", x_label = "Time [s]", y_label = "Amplitude [V]", kind = PLOT_LINE),
        PlotConfig(; title = "Plot v4 — Live Area Mode (Click Legend / Drag Zoom)", x_label = "Time [s]", y_label = "Amplitude [V]", kind = PLOT_AREA),
        PlotConfig(; title = "Plot v4 — Live Step Mode (Click Legend / Drag Zoom)", x_label = "Time [s]", y_label = "Amplitude [V]", kind = PLOT_STEP),
        PlotConfig(; title = "Plot v4 — Live Bar Mode (Click Legend / Drag Zoom)", x_label = "Time [s]", y_label = "Amplitude [V]", kind = PLOT_BAR),
        PlotConfig(; title = "Plot v4 — Live Scatter Mode (Click Legend / Drag Zoom)", x_label = "Time [s]", y_label = "Amplitude [V]", kind = PLOT_SCATTER),
    ]

    hm_data = [sin(0.25 * r) * cos(0.25 * c) for r in 1:24, c in 1:32]
    hm_sts = [
        HeatmapState(; cmap = CMAP_VIRIDIS),
        HeatmapState(; cmap = CMAP_PLASMA),
        HeatmapState(; cmap = CMAP_INFERNO),
        HeatmapState(; cmap = CMAP_GRAYSCALE),
    ]
    for hs in hm_sts
        update_heatmap!(hs, hm_data)
    end

    table_cols = [
        TableColumn("Subsystem"; width = 165.0f0),
        TableColumn("Milestone"; width = 92.0f0),
        TableColumn("Notes (Double-Click to Edit)"; width = 220.0f0, weight = 1.0f0),
        TableColumn("Alloc"; width = 76.0f0, align = ALIGN_END, mono = true),
    ]
    table_rows = [
        ["DrawList + SDF", "M1", "36-byte isbits commands across CPU/Tiled/GL", "0 B"],
        ["Flat Layout", "M1–M2", "2-pass HStack/VStack/ZStack + ScrollArea", "0 B"],
        ["Plot v4 + Gauges", "M2–M11", "StripBuffer, Dual-Y, Area/Step, PNG export", "0 B"],
        ["DockSpace + WM", "M8", "Binary split tree & secondary OS windows", "0 B"],
        ["ShmBridge v2", "M9–M12", "Zero-copy IPC tables & async RPC", "0 B"],
        ["Dev Mode + SGUI1", "M10", "F12 inspector, Visual Builder & live attach", "0 B"],
        ["Table v2 + D&D", "M12", "Multi-select, col visibility, inline edit", "0 B"],
        ["UTF-8 + HiDPI", "M13", "DynamicGlyphCache + DISPLAY_CHANGED + Packager", "0 B"],
    ]

    spr = _make_showcase_texture(48, 48)
    # Round-trip a procedural Texture2D through pure-Julia export_png + load_png
    rt_path = joinpath(platform_temp_dir(), "strata_showcase_rt.png")
    png_tex = spr
    if export_png(rt_path, spr)
        png_tex = load_png(rt_path)
        rm(rt_path; force = true)
    end

    icons = collect(instances(IconKind))
    icon_names = [string(ic) for ic in icons]

    sample_code = """# Strata Showcase (Milestones 1–13)
function render_widget!(ui, app)
    ui_badge!(ui, "0 B/frame"; color = ui.theme.success)
    begin_wrap!(ui; gap = 6.0f0)
    ui_spinner!(ui; size = 18.0f0)
    ui_markdown!(ui, app.md_doc)
    end_wrap!(ui)
    return nothing
end"""

    ds = DockSpace()
    p_logs = dock_add_pane!(ds, widget_id("sc_dock_logs"), "Event Log"; zone = DOCK_LEFT, ratio = 0.45f0)
    dock_add_pane!(ds, widget_id("sc_dock_sys"), "HiDPI & Platform"; zone = DOCK_RIGHT, target_node = p_logs, ratio = 0.55f0)
    dock_add_pane!(ds, widget_id("sc_dock_kpi"), "Live KPIs"; zone = DOCK_BOTTOM, target_node = p_logs, ratio = 0.45f0)

    lb = LogBuffer(128)
    push_log_line!(lb, "[init] Strata Showcase initialized (0 B/frame)")
    push_log_line!(lb, "[m12]  Table v2, D&D, load_png, 64+ icons, Markdown ready")
    push_log_line!(lb, "[m13]  DynamicGlyphCache, live HiDPI & Packager ready")

    pal_items = [
        CommandItem(Int32(1), "Tab: Controls & D&D", "Jump to Tab 1", "1"),
        CommandItem(Int32(2), "Tab: Live Plots & Field", "Jump to Tab 2", "2"),
        CommandItem(Int32(3), "Tab: Table v2 & Tree", "Jump to Tab 3", "3"),
        CommandItem(Int32(4), "Tab: Canvas, Icons & Sprites", "Jump to Tab 4", "4"),
        CommandItem(Int32(5), "Tab: Editor, MD & Unicode", "Jump to Tab 5", "5"),
        CommandItem(Int32(6), "Tab: DockSpace & Logs", "Jump to Tab 6", "6"),
        CommandItem(Int32(7), "Tab: Theme Playground", "Jump to Tab 7", "7"),
        CommandItem(Int32(10), "Theme: Dark", "Switch to dark_theme()", ""),
        CommandItem(Int32(11), "Theme: Light", "Switch to light_theme()", ""),
        CommandItem(Int32(12), "Theme: Compact", "Switch to compact_theme()", ""),
        CommandItem(Int32(13), "Theme: High Contrast", "Switch to high_contrast_theme()", ""),
        CommandItem(Int32(20), "Toggle Live Simulation", "Pause / resume waveforms & sprites", ""),
        CommandItem(Int32(21), "Open Confirm Dialog", "Show M12 ui_confirm_dialog!", ""),
        CommandItem(Int32(22), "Open Input Dialog", "Show M12 ui_input_dialog!", ""),
        CommandItem(Int32(23), "Open File Dialog", "Show M8 ui_file_dialog!", ""),
    ]

    return ShowcaseAppState(
        Int64(0), 0.0f0, true, Int32(1), 1.0f0, false, Int32(1),
        ["1 Controls & D&D", "2 Plots & Field", "3 Table v2 & Tree", "4 Canvas & Icons", "5 Editor & UTF-8", "6 Dock & Logs", "7 Theme Playground"],
        Int32[1, 2, 3, 4, 5, 6, 7],
        ["Dark", "Light", "Compact", "AAA"],
        ["Alpha", "Beta", "Gamma"], Int32(2),
        true, true, 0.65f0, 50.0f0, 20.0f0, 80.0f0, 52.0f0, 64.0f0,
        SpinBoxState(24.0; scientific = false), 24.0,
        Int32(1), ["Turbo Pump", "Ion Gauge", "RGA Head", "Cryo Trap"],
        ComboBoxState(), Int32(1), ["Dark Cobalt", "Light Slate", "Compact", "High Contrast"],
        ["Strata", "Showcase", "M1–M13"],
        ["Widget Tag A", "Plot Tag B", "IPC Tag C"],
        ["Widget Tag A", "Plot Tag B", "IPC Tag C"],
        Bool[false, true, false],
        DateValue(Int32(2026), Int32(11), Int32(26)),
        false, false, false, false, TextBuffer("Strata User"; capacity = 128), "Strata User",
        CommandPaletteState(), pal_items, FileDialogState(), ToastQueue(),
        strip_a, strip_b, xs_v, ys_a, ys_b, yerr, PlotState(), Int32(2),
        ["Line", "Area", "Step", "Bar", "Scatter"], true,
        series_err, series_plain, plot_cfgs,
        GaugeConfig(0.0, 200.0, 140.0, 175.0, "°C", "Chamber Temp", false),
        GaugeConfig(0.0, 60.0, 48.0, 56.0, "kRPM", "Turbo Speed", false),
        GaugeConfig(0.0, 100.0, 75.0, 90.0, "%", "Heater Power", false),
        hm_sts, hm_data, Int32(1), ["Viridis", "Plasma", "Inferno", "Gray"],
        TableState(), table_cols, table_rows, ColorPickerState(rgba(59, 130, 246)),
        spr, png_tex, icons, icon_names,
        CodeBuffer(sample_code; capacity = 8192),
        "# Markdown & Links (`0 B/frame`)\n- **Bold**, `inline code`, [Docs](https://strata.dev)\n- Click links or inspect UTF-8 below",
        ds, lb,
        ThemePlaygroundState(),
        true,
        "Ready — Ctrl+K Command Palette | F12 Dev Mode | Drag Dock Tabs | 0 B/frame",
        false
    )
end

@inline function _sc_cursor_str(c::CursorKind)::String
    c == CURSOR_HAND && return "CURSOR_HAND"
    c == CURSOR_IBEAM && return "CURSOR_IBEAM"
    c == CURSOR_HRESIZE && return "CURSOR_HRESIZE"
    c == CURSOR_VRESIZE && return "CURSOR_VRESIZE"
    c == CURSOR_CROSSHAIR && return "CURSOR_CROSSHAIR"
    return "CURSOR_ARROW"
end

function _sc_base_theme(idx::Int32)::Theme
    idx == Int32(2) && return light_theme()
    idx == Int32(3) && return compact_theme()
    idx == Int32(4) && return high_contrast_theme()
    return dark_theme()
end

function step_showcase!(app::ShowcaseAppState, input::InputState, dt::Float32, w::Float32, h::Float32)::Nothing
    app.sim_steps += Int64(1)
    if app.live_running
        app.sim_time += dt
        t = Float64(app.sim_time) + 9.6
        va = 1.8 + 1.1 * sin(0.9 * t) + 0.25 * cos(2.1 * t)
        vb = 1.1 + 0.7 * cos(0.65 * t)
        strip_push!(app.strip_a, t, va)
        strip_push!(app.strip_b, t, vb)
        _copy_strip!(app.xs_view, app.ys_a_view, app.strip_a)
        _copy_strip!(app.xs_view, app.ys_b_view, app.strip_b)
        nr, nc = size(app.hm_data)
        ph = Float64(app.sim_time) * 1.4
        @inbounds for c in 1:nc, r in 1:nr
            app.hm_data[r, c] = sin(0.25 * r + ph) * cos(0.25 * c - 0.6 * ph)
        end
        update_heatmap!(@inbounds(app.hm_sts[clamp(app.cmap_idx, Int32(1), Int32(4))]), app.hm_data)
    end
    return nothing
end

function _sc_menu_bar!(app::ShowcaseAppState, ui::UIContext, metrics::AppMetrics)::Nothing
    th = ui.theme
    begin_menu_bar!(ui)
    if begin_menu!(ui, widget_id("sc_m_file"), "File")
        if ui_menu_item!(ui, widget_id("sc_mi_fod"), "Open File Dialog...")
            open_file_dialog!(app.file_dlg, FILE_DIALOG_OPEN, pwd())
        end
        if ui_menu_item!(ui, widget_id("sc_mi_exp"), "Export Plot PNG")
            p = joinpath(platform_temp_dir(), "strata_showcase_plot.png")
            svec = app.show_err_band ? app.series_err : app.series_plain
            cfg = @inbounds app.plot_cfgs[clamp(app.plot_kind_idx, Int32(1), Int32(5))]
            ok = export_plot_png(p, svec, cfg, app.plot_state, ui.atlas; width = 960, height = 540, theme = th)
            push_toast!(app.toasts, ok ? "Exported Plot PNG" : "Plot PNG failed"; severity = ok ? TOAST_SUCCESS : TOAST_ERROR)
        end
        if ui_menu_item!(ui, widget_id("sc_mi_sth"), "Save Theme INI")
            ok = save_theme_ini(joinpath(platform_temp_dir(), "strata_showcase_theme.ini"), th)
            push_toast!(app.toasts, ok ? "Saved Theme INI" : "Save failed"; severity = ok ? TOAST_SUCCESS : TOAST_INFO)
        end
        if ui_menu_item!(ui, widget_id("sc_mi_alert"), "Native OS Alert")
            ui_alert_box("Strata Showcase", "Native SDL2 alert box from trimmed/JIT Julia.")
        end
        ui_menu_separator!(ui)
        if begin_submenu!(ui, widget_id("sc_sub_recent"), "Recent"; icon = ICON_FOLDER)
            if ui_menu_item!(ui, widget_id("sc_rec_1"), "chamber_run_042.ini"; icon = ICON_FILE)
                push_toast!(app.toasts, "Opened chamber_run_042.ini"; severity = TOAST_INFO)
            end
            if ui_menu_item!(ui, widget_id("sc_rec_2"), "starship_telemetry.ini"; icon = ICON_FILE)
                push_toast!(app.toasts, "Opened starship_telemetry.ini"; severity = TOAST_INFO)
            end
            ui_menu_separator!(ui)
            ui_menu_item!(ui, widget_id("sc_rec_clr"), "Clear Recent"; icon = ICON_TRASH, disabled = true)
            end_submenu!(ui)
        end
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("sc_m_view"), "Theme")
        ui_menu_item!(ui, widget_id("sc_th_d"), "Dark"; checkable = true, checked = (app.theme_idx == Int32(1))) && (app.theme_idx = Int32(1))
        ui_menu_item!(ui, widget_id("sc_th_l"), "Light"; checkable = true, checked = (app.theme_idx == Int32(2))) && (app.theme_idx = Int32(2))
        ui_menu_item!(ui, widget_id("sc_th_c"), "Compact"; checkable = true, checked = (app.theme_idx == Int32(3))) && (app.theme_idx = Int32(3))
        ui_menu_item!(ui, widget_id("sc_th_h"), "High Contrast"; checkable = true, checked = (app.theme_idx == Int32(4))) && (app.theme_idx = Int32(4))
        ui_menu_separator!(ui)
        if ui_menu_item!(ui, widget_id("sc_th_os"), "Toggle Dark / Light")
            app.os_dark = !app.os_dark
            app.theme_idx = app.os_dark ? Int32(1) : Int32(2)
        end
        ui_menu_item!(ui, widget_id("sc_th_rz"), "Reset Zoom (100%)") && (app.ui_scale = 1.0f0)
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("sc_m_tools"), "Tools")
        ui_menu_item!(ui, widget_id("sc_tl_pal"), "Command Palette (Ctrl+K)") && (app.palette_st.is_open = true)
        ui_menu_item!(ui, widget_id("sc_tl_cnf"), "Confirm Dialog") && (app.show_confirm = true)
        ui_menu_item!(ui, widget_id("sc_tl_inp"), "Input Dialog") && (app.show_input_dlg = true)
        ui_menu_item!(ui, widget_id("sc_tl_abt"), "About Showcase") && (app.show_about = true)
        end_menu!(ui)
    end
    ui_spacer!(ui; weight = 1.0f0)
    ui_app_metrics!(ui, metrics; size_px = 13.5f0)
    end_menu_bar!(ui)
    return nothing
end

function _sc_header!(app::ShowcaseAppState, ui::UIContext)::Nothing
    th = ui.theme
    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER, height = 36.0f0)
    ui_icon!(ui, ICON_SETTINGS; size = 18.0f0, color = th.accent)
    ui_label!(ui, "Strata Platform Showcase"; size_px = th.font_md, color = th.text, bold = true)
    ui_badge!(ui, "M1–M13"; color = th.accent)
    ui_badge!(ui, app.live_running ? "LIVE" : "PAUSED"; color = app.live_running ? th.success : th.warning)
    ui_spacer!(ui; weight = 1.0f0)
    app.theme_idx = ui_segmented!(ui, widget_id("sc_th_seg"), app.theme_labels, app.theme_idx; height = 28.0f0)
    ui_button!(ui, widget_id("sc_zm_dn"), "-"; min_w = 30.0f0, height = 28.0f0) && (app.ui_scale = clamp(app.ui_scale - 0.1f0, 0.75f0, 1.5f0))
    ui_button!(ui, widget_id("sc_zm_up"), "+"; min_w = 30.0f0, height = 28.0f0) && (app.ui_scale = clamp(app.ui_scale + 0.1f0, 0.75f0, 1.5f0))
    ui_button!(ui, widget_id("sc_pal_btn"), "Ctrl+K"; min_w = 68.0f0, height = 28.0f0) && (app.palette_st.is_open = true)
    app.locked = ui_toggle!(ui, widget_id("sc_lock"), "Lock", app.locked)
    end_container!(ui)
    return nothing
end

function _sc_tab1_controls!(app::ShowcaseAppState, ui::UIContext)::Nothing
    th = ui.theme
    begin_hstack!(ui; gap = 12.0f0, weight = 1.0f0)

    begin_panel!(ui, "Controls, Scoped Disabled & Wrap Flow"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)
    begin_hstack!(ui; gap = 8.0f0, height = 34.0f0)
    if ui_button!(ui, widget_id("sc_tip_btn"), "Hover for Tooltip"; height = 32.0f0, weight = 1.0f0)
        app.status_msg = "Primary button clicked"
    end
    ui_tooltip!(ui, widget_id("sc_tip_btn"), "0.35s hover dwell tooltip with layered Z_POPUP shadow"; delay_s = 0.35f0)
    if ui_icon_button!(ui, widget_id("sc_play_btn"), app.live_running ? ICON_PAUSE : ICON_PLAY, app.live_running ? "Pause" : "Resume"; height = 32.0f0)
        app.live_running = !app.live_running
    end
    end_container!(ui)

    begin_disabled!(ui, app.locked)
    begin_hstack!(ui; gap = 10.0f0, height = 28.0f0)
    app.chk_val = ui_checkbox!(ui, widget_id("sc_chk"), "Interlock", app.chk_val)
    app.tog_val = ui_toggle!(ui, widget_id("sc_tog"), "Telemetry", app.tog_val)
    end_container!(ui)
    app.radio_sel = ui_radio_group!(ui, widget_id("sc_radio"), app.radio_opts, app.radio_sel; horizontal = true)
    begin_hstack!(ui; gap = 8.0f0, height = 36.0f0)
    app.dd_sel = ui_dropdown!(ui, widget_id("sc_dd"), app.dd_sel, app.dd_opts; width = 160.0f0)
    app.cb_sel = ui_combobox!(ui, widget_id("sc_cb"), app.cb_st, app.cb_opts, app.cb_sel; width = 185.0f0)
    end_container!(ui)
    begin_hstack!(ui; gap = 12.0f0, align = ALIGN_START)
    begin_vstack!(ui; gap = 8.0f0, weight = 1.0f0)
    app.slider_val = ui_slider!(ui, widget_id("sc_sld"), "Master Level", app.slider_val, 0.0f0, 1.0f0; step = 0.1f0, ticks = Int32(11))
    app.range_lo, app.range_hi = ui_range_slider!(ui, widget_id("sc_rng"), app.range_lo, app.range_hi, 0.0f0, 100.0f0; label = "Threshold Band", step = 10.0f0, ticks = Int32(11))
    end_container!(ui)
    app.vslider_val = ui_slider!(ui, widget_id("sc_vsld"), "Trim", app.vslider_val, 0.0f0, 100.0f0; height = 120.0f0, is_int = true, step = 10.0f0, ticks = Int32(11), vertical = true)
    end_container!(ui)
    end_disabled!(ui)

    ui_separator!(ui; label = "Wrap, Spinner & Breadcrumbs")
    begin_wrap!(ui; gap = 6.0f0, row_gap = 4.0f0)
    ui_spinner!(ui; size = 18.0f0)
    bc_clk = ui_breadcrumbs!(ui, widget_id("sc_bc"), app.bc_parts; height = 24.0f0)
    bc_clk > Int32(0) && (app.status_msg = "Breadcrumb clicked")
    ui_badge!(ui, "OK"; color = th.success)
    ui_badge!(ui, "WARN"; color = th.warning)
    ui_led!(ui, app.locked ? "Locked" : "Active", app.locked ? STATUS_LOCKED : STATUS_OK)
    end_wrap!(ui)

    ui_separator!(ui; label = "Widget Drag & Drop (Drag Tags Between Buckets)")
    begin_hstack!(ui; gap = 8.0f0, height = 128.0f0)
    begin_panel!(ui, "Bucket A"; id = widget_id("sc_drop_a"), weight = 1.0f0, padding = Edges(8.0f0), gap = 6.0f0)
    begin_wrap!(ui; gap = 6.0f0, row_gap = 6.0f0)
    @inbounds for i in 1:3
        app.dnd_in_b[i] && continue
        did = widget_id("sc_dnd_a", widget_id(Int32(i)))
        begin_drag_source!(ui, did, UInt16(1), Int32(i); preview = app.dnd_bucket_a[i])
        ui_badge!(ui, app.dnd_bucket_a[i]; id = did, color = th.accent)
    end
    end_wrap!(ui)
    end_container!(ui)

    begin_panel!(ui, "Bucket B"; id = widget_id("sc_drop_b"), weight = 1.0f0, padding = Edges(8.0f0), gap = 6.0f0)
    begin_wrap!(ui; gap = 6.0f0, row_gap = 6.0f0)
    @inbounds for i in 1:3
        app.dnd_in_b[i] || continue
        did = widget_id("sc_dnd_b", widget_id(Int32(i)))
        begin_drag_source!(ui, did, UInt16(1), Int32(i); preview = app.dnd_bucket_b[i])
        ui_badge!(ui, app.dnd_bucket_b[i]; id = did, color = th.success)
    end
    end_wrap!(ui)
    end_container!(ui)
    end_container!(ui)
    dropped_a, p_a = begin_drop_target!(ui, widget_id("sc_drop_a"), UInt16(1))
    dropped_a && p_a >= Int32(1) && p_a <= Int32(3) && (@inbounds app.dnd_in_b[p_a] = false)
    dropped_b, p_b = begin_drop_target!(ui, widget_id("sc_drop_b"), UInt16(1))
    dropped_b && p_b >= Int32(1) && p_b <= Int32(3) && (@inbounds app.dnd_in_b[p_b] = true)
    end_container!(ui)

    begin_panel!(ui, "Knobs, DatePicker & Dialogs"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)
    begin_disabled!(ui, app.locked)
    begin_hstack!(ui; gap = 16.0f0, height = 104.0f0)
    app.knob_gain = ui_knob!(ui, widget_id("sc_k1"), app.knob_gain, 0.0f0, 100.0f0; label = "Gain", units = "%", size = 60.0f0, color = th.accent)
    app.knob_freq = ui_knob!(ui, widget_id("sc_k2"), app.knob_freq, 10.0f0, 200.0f0; label = "Freq", units = "Hz", size = 60.0f0, color = th.accent_alt)
    begin_vstack!(ui; gap = 6.0f0, weight = 1.0f0)
    app.spin_val, _ = ui_spinbox!(ui, widget_id("sc_spin"), app.spin_st, app.spin_val, 0.0, 500.0; step = 1.0, units = "°C")
    ui_progress!(ui, app.slider_val; height = 16.0f0)
    end_container!(ui)
    end_container!(ui)
    end_disabled!(ui)

    ui_separator!(ui; label = "Calendar DatePicker")
    begin_hstack!(ui; gap = 0.0f0, align = ALIGN_CENTER)
    ui_spacer!(ui; weight = 1.0f0)
    app.picked_date, _ = ui_date_picker!(ui, widget_id("sc_date"), app.picked_date; width = 320.0f0)
    ui_spacer!(ui; weight = 1.0f0)
    end_container!(ui)
    ui_spacer!(ui; weight = 1.0f0)

    begin_hstack!(ui; gap = 6.0f0, height = 32.0f0)
    ui_button!(ui, widget_id("sc_pop_btn"), "Popover"; height = 30.0f0, weight = 1.0f0) && (app.pop_open = !app.pop_open)
    ui_button!(ui, widget_id("sc_cnf_btn"), "Confirm"; height = 30.0f0, weight = 1.0f0) && (app.show_confirm = true)
    ui_button!(ui, widget_id("sc_inp_btn"), "Input Dlg"; height = 30.0f0, weight = 1.0f0) && (app.show_input_dlg = true)
    end_container!(ui)
    end_container!(ui)

    end_container!(ui)
    return nothing
end

function _sc_tab2_plots!(app::ShowcaseAppState, ui::UIContext)::Nothing
    th = ui.theme
    begin_vstack!(ui; gap = 8.0f0, weight = 1.0f0)
    begin_hstack!(ui; gap = 10.0f0, height = 112.0f0)
    t_val = 115.0 + 18.0 * sin(Float64(app.sim_time))
    s_val = 42.0 + 4.5 * cos(Float64(app.sim_time) * 0.7)
    ui_gauge!(ui, widget_id("sc_g1"), t_val, app.g_temp; weight = 1.0f0, height = 110.0f0)
    ui_gauge!(ui, widget_id("sc_g2"), s_val, app.g_speed; weight = 1.0f0, height = 110.0f0)
    ui_gauge!(ui, widget_id("sc_g3"), Float64(app.knob_gain), app.g_power; weight = 1.0f0, height = 110.0f0)
    end_container!(ui)

    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER, height = 32.0f0)
    app.plot_kind_idx = ui_segmented!(ui, widget_id("sc_pk_seg"), app.plot_kind_opts, app.plot_kind_idx; height = 28.0f0)
    app.show_err_band = ui_checkbox!(ui, widget_id("sc_err_chk"), "Error Band", app.show_err_band)
    old_cmap = app.cmap_idx
    app.cmap_idx = ui_segmented!(ui, widget_id("sc_cm_seg"), app.cmap_opts, app.cmap_idx; height = 28.0f0)
    hs = @inbounds app.hm_sts[clamp(app.cmap_idx, Int32(1), Int32(4))]
    app.cmap_idx != old_cmap && update_heatmap!(hs, app.hm_data)
    ui_spacer!(ui; weight = 1.0f0)
    ui_button!(ui, widget_id("sc_plt_rst"), "Reset Zoom"; height = 28.0f0) && reset_plot_zoom!(app.plot_state)
    end_container!(ui)

    begin_hstack!(ui; gap = 10.0f0, weight = 1.0f0)
    svec = app.show_err_band ? app.series_err : app.series_plain
    cfg = @inbounds app.plot_cfgs[clamp(app.plot_kind_idx, Int32(1), Int32(5))]
    ui_plot!(ui, widget_id("sc_plot"), app.plot_state, svec, cfg; weight = 1.6f0, height = 300.0f0)
    ui_heatmap!(ui, widget_id("sc_hm"), hs, app.hm_data; title = "Live 2D Field", weight = 1.0f0, height = 300.0f0)
    end_container!(ui)
    end_container!(ui)
    return nothing
end

function _sc_tab3_data!(app::ShowcaseAppState, ui::UIContext)::Nothing
    th = ui.theme
    begin_split!(ui, widget_id("sc_split3"); default_ratio = 0.56f0, min_px = 260.0f0)
    begin_panel!(ui, "Table v2 (Right-Click Header, Multi-Select, Inline Edit)"; weight = 1.0f0, padding = Edges(10.0f0), gap = 6.0f0)
    vis = begin_table!(ui, widget_id("sc_tbl"), app.table_st, app.table_cols, length(app.table_rows); height = 280.0f0, weight = 1.0f0)
    @inbounds for r in vis
        table_row!(ui, widget_id("sc_tbl"), app.table_st, r, app.table_rows[r], app.table_cols; editable = true)
    end
    end_table!(ui, length(app.table_rows), vis)
    if app.table_st.edit_committed
        er = Int(app.table_st.edit_commit_row)
        ec = Int(app.table_st.edit_commit_col)
        if er >= 1 && er <= length(app.table_rows) && ec >= 1 && ec <= length(app.table_cols)
            @inbounds app.table_rows[er][ec] = text_buffer_string(app.table_st.edit_buf)
            app.status_msg = "Edited table cell"
        end
    end
    ui_label!(ui, "Tip: Ctrl/Shift+Click rows, right-click header for columns, double-click cell to edit"; size_px = 13.0f0, color = th.text_muted)
    end_container!(ui)

    split_second!(ui)
    begin_panel!(ui, "Accordion, Tree, ColorPicker & Smooth 2D Scroll"; weight = 1.0f0, padding = Edges(10.0f0), gap = 6.0f0)
    if begin_section!(ui, widget_id("sc_sec1"), "Architecture Tree"; default_open = true)
        op1, _ = begin_tree_node!(ui, widget_id("sc_tr1"), "Strata"; default_open = true, icon = ICON_FOLDER)
        if op1
            ui_tree_leaf!(ui, widget_id("sc_tr_l1"), "Core (28 files, 0 FFI)"; icon = ICON_SETTINGS)
            ui_tree_leaf!(ui, widget_id("sc_tr_l2"), "Adapters (CPU / Tiled / GL)"; icon = ICON_GAUGE)
            end_tree_node!(ui)
        end
        end_section!(ui)
    end
    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_START, height = 220.0f0)
    ui_color_picker!(ui, widget_id("sc_cp"), app.cp_st; width = 210.0f0, height = 210.0f0)
    begin_scroll!(ui, widget_id("sc_s2d"); weight = 1.0f0, height = 210.0f0, content_height = 360.0f0, content_width = 580.0f0, horizontal = true, smooth = true)
    ui_label!(ui, "Smooth Inertial 2D ScrollArea (580×360)"; size_px = th.font_sm, color = th.text)
    ui_badge!(ui, "smooth = true"; color = th.accent)
    ui_spacer!(ui; min_px = 200.0f0)
    ui_label!(ui, "Bottom-left of 2D canvas"; size_px = th.font_sm, color = th.text_muted)
    end_scroll!(ui)
    end_container!(ui)
    end_container!(ui)
    end_split!(ui)
    return nothing
end

function _sc_tab4_canvas_icons!(app::ShowcaseAppState, ui::UIContext)::Nothing
    th = ui.theme
    begin_hstack!(ui; gap = 12.0f0, weight = 1.0f0)

    begin_panel!(ui, "2-Stage ui_canvas!, load_png & SpriteQuad"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)
    ui_canvas!(ui, widget_id("sc_canvas"); weight = 1.0f0, height = 250.0f0)
    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER, height = 84.0f0)
    ui_image!(ui, widget_id("sc_img"), app.png_tex; width = 52.0f0, height = 52.0f0)
    ui_text_wrapped!(ui, "Above: live 2-stage Canvas + rotating SpriteQuad. Thumbnail: pure-Julia export_png + load_png round-trip."; width = 360.0f0, weight = 1.0f0)
    end_container!(ui)
    end_container!(ui)

    begin_panel!(ui, "64+ Geometric Vector Icons (IconKind)"; weight = 1.2f0, padding = Edges(10.0f0), gap = 8.0f0)
    begin_scroll!(ui, widget_id("sc_ic_scr"); weight = 1.0f0, content_height = 380.0f0, smooth = true)
    begin_wrap!(ui; gap = 8.0f0, row_gap = 8.0f0)
    @inbounds for i in 1:length(app.all_icons)
        ic = app.all_icons[i]
        ic_id = widget_id("sc_ic", widget_id(Int32(i)))
        ui_icon_button!(ui, ic_id, ic, ""; height = 32.0f0) && (app.status_msg = app.icon_names[i])
        ui_tooltip!(ui, ic_id, app.icon_names[i]; delay_s = 0.25f0)
    end
    end_wrap!(ui)
    end_scroll!(ui)
    end_container!(ui)

    end_container!(ui)
    return nothing
end

function _sc_draw_canvas!(list::DrawList, app::ShowcaseAppState, ui::UIContext, r::Rect, interactive::Bool)::Nothing
    th = ui.theme
    cx = r.x + r.w * 0.5f0
    cy = r.y + r.h * 0.5f0
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 6.0f0), Fill(rgba(12, 18, 32)))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 6.0f0), Stroke(th.border, 1.0f0))

    # Orbiting geometry
    for k in 0:5
        ang = app.sim_time * 1.3f0 + Float32(k) * 1.0472f0
        px = cx + cos(ang) * 76.0f0
        py = cy + sin(ang) * 56.0f0
        draw!(list, Line(Vec2(cx, cy), Vec2(px, py)), Stroke(with_alpha(th.accent, 0x90), 1.5f0))
        draw!(list, Circle(px, py, 8.0f0), Fill(k % 2 == 0 ? th.accent : th.accent_alt))
    end

    # Rotating SpriteQuad in the center
    slot = push_texture!(list, app.sprite_tex)
    flip = mod(floor(Int, app.sim_time * 0.5f0), 2) == 1
    u0 = flip ? 1.0f0 : 0.0f0
    u1 = flip ? 0.0f0 : 1.0f0
    draw!(list, SpriteQuad(cx - 26.0f0, cy - 26.0f0, 52.0f0, 52.0f0, slot, u0, 0.0f0, u1, 1.0f0, app.sim_time), Fill(rgba(255, 255, 255)))
    return nothing
end

function _sc_tab5_editor_unicode!(app::ShowcaseAppState, ui::UIContext)::Nothing
    th = ui.theme
    begin_split!(ui, widget_id("sc_split5"); default_ratio = 0.52f0, min_px = 260.0f0)
    begin_panel!(ui, "CodeEditor (Ctrl+F/H, Word Nav, Undo/Redo)"; weight = 1.0f0, padding = Edges(10.0f0), gap = 6.0f0)
    begin_hstack!(ui; gap = 6.0f0, height = 30.0f0)
    ui_button!(ui, widget_id("sc_ce_u"), "Undo"; height = 28.0f0) && code_buffer_undo!(app.code_buf)
    ui_button!(ui, widget_id("sc_ce_r"), "Redo"; height = 28.0f0) && code_buffer_redo!(app.code_buf)
    ui_button!(ui, widget_id("sc_ce_f"), "Find (Ctrl+F)"; height = 28.0f0) && (app.code_buf.find_open = true; app.code_buf.find_focus = UInt8(1))
    end_container!(ui)
    ui_code_editor!(ui, widget_id("sc_code"), app.code_buf; syntax = SYNTAX_JULIA, weight = 1.0f0)
    end_container!(ui)

    split_second!(ui)
    begin_panel!(ui, "Markdown & M13 Dynamic UTF-8 SDF Paging"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)
    lk = ui_markdown!(ui, widget_id("sc_md"), app.md_doc; width = 460.0f0)
    !isempty(lk) && push_toast!(app.toasts, "Clicked Markdown link"; severity = TOAST_INFO)
    ui_separator!(ui; label = "Dynamic UTF-8 Paging (Regular / Bold / Mono)")
    ui_label!(ui, "Latin: Café über naïve — Español ñ"; size_px = 18.0f0, color = th.text)
    ui_label!(ui, "Greek: α β γ Δ θ λ μ π σ φ Ψ Ω"; size_px = 18.0f0, color = th.accent, bold = true)
    ui_label!(ui, "Math:  ∫ ∂ √ ∞ ≈ ≠ ≤ ≥ ± × ÷"; size_px = 18.0f0, color = th.accent_alt)
    ui_label!(ui, "┌───────────┐"; size_px = 15.0f0, color = th.success, mono = true)
    ui_label!(ui, "│ Strata │"; size_px = 15.0f0, color = th.success, mono = true)
    ui_label!(ui, "└───────────┘"; size_px = 15.0f0, color = th.success, mono = true)
    begin_hstack!(ui; gap = 10.0f0, height = 28.0f0)
    ui_metric!(ui, "Paged Glyphs", Float32(ui.atlas.cache.count); is_int = true, value_color = th.text)
    ui_metric!(ui, "Atlas Ver", Float32(ui.atlas.cache.dirty_version); is_int = true, value_color = th.text_muted)
    end_container!(ui)
    end_container!(ui)
    end_split!(ui)
    return nothing
end

function _sc_tab6_dock!(app::ShowcaseAppState, ui::UIContext, metrics::AppMetrics)::Nothing
    th = ui.theme
    begin_dock_space!(ui, widget_id("sc_dock"), app.dock_space; weight = 1.0f0)
    if begin_dock_pane!(ui, app.dock_space, widget_id("sc_dock_logs"))
        ui_text_area!(ui, widget_id("sc_log_area"), app.log_buf; weight = 1.0f0)
        end_dock_pane!(ui)
    end
    if begin_dock_pane!(ui, app.dock_space, widget_id("sc_dock_sys"))
        ui_label!(ui, "HiDPI & Platform Telemetry"; size_px = th.font_md, color = th.text, bold = true)
        ui_separator!(ui)
        ui_label!(ui, platform_os_symbol() === :linux ? "OS: Linux" : platform_os_symbol() === :macos ? "OS: macOS" : "OS: Windows"; size_px = th.font_sm, color = th.text)
        ui_label!(ui, app.os_dark ? "OS Theme: Dark" : "OS Theme: Light"; size_px = th.font_sm, color = th.text_muted)
        ui_metric!(ui, "DPI Scale ×100", Float32(round(metrics.dpi_scale * 100.0f0)); is_int = true, value_color = th.accent)
        ui_metric!(ui, "Alloc (B)", Float32(metrics.alloc_bytes); is_int = true, value_color = th.success)
        begin_hstack!(ui; align = ALIGN_START, height = 32.0f0)
        if ui_button!(ui, widget_id("sc_dock_rst"), "Save Dock Layout"; min_w = 160.0f0, height = 30.0f0)
            save_dock_layout!(joinpath(platform_temp_dir(), "strata_showcase_dock.ini"), app.dock_space)
            push_toast!(app.toasts, "Saved DockLayout INI"; severity = TOAST_INFO)
        end
        end_container!(ui)
        end_dock_pane!(ui)
    end
    if begin_dock_pane!(ui, app.dock_space, widget_id("sc_dock_kpi"))
        ui_metric!(ui, "Sim Steps", Float32(app.sim_steps & 0x7fffffff); is_int = true, value_color = th.accent)
        ui_metric!(ui, "Glyphs Paged", Float32(ui.atlas.cache.count); is_int = true, value_color = th.accent_alt)
        end_dock_pane!(ui)
    end
    end_dock_space!(ui)
    return nothing
end

@inline function _pg_preset_theme(idx::Int32)::Theme
    idx == Int32(2) && return light_theme()
    idx == Int32(3) && return compact_theme()
    idx == Int32(4) && return high_contrast_theme()
    idx == Int32(5) && return starship_theme()
    return dark_theme()
end

@inline function _pg_target_color(th::Theme, idx::Int32)::ColorRGBA
    idx == Int32(2) && return th.bg
    idx == Int32(3) && return th.surface
    idx == Int32(4) && return th.danger
    return th.accent
end

@inline function _pg_apply_target_color(th::Theme, idx::Int32, col::ColorRGBA)::Theme
    idx == Int32(2) && return with_theme(th; bg = col)
    idx == Int32(3) && return with_theme(th; surface = col)
    idx == Int32(4) && return with_theme(th; danger = col)
    return with_theme(th; accent = col)
end

@inline function _pg_elevation(idx::Int32)::ElevationLevel
    idx == Int32(1) && return ELEV_NONE
    idx == Int32(2) && return ELEV_SM
    idx == Int32(4) && return ELEV_LG
    return ELEV_MD
end

@inline function _pg_set_cp_color!(cp::ColorPickerState, col::ColorRGBA)::Nothing
    h, s, v = rgba_to_hsv(col)
    cp.h = h
    cp.s = s
    cp.v = v
    cp.alpha = color_a(col)
    return nothing
end

function _pg_sync_preset!(pg::ThemePlaygroundState, idx::Int32)::Nothing
    pg.preset_idx = idx
    th = _pg_preset_theme(idx)
    pg.custom_theme = th
    pg.custom_tokens = theme_tokens(th)
    pg.ui_scale = 1.0f0
    pg.radius_sm = th.radius_sm
    pg.radius_md = th.radius_md
    pg.border_w = th.border_width
    _pg_set_cp_color!(pg.cp_state, _pg_target_color(th, pg.target_color_idx))
    return nothing
end

@inline function _pg_effective_theme(pg::ThemePlaygroundState)::Theme
    base = with_theme(pg.custom_theme; radius_sm = pg.radius_sm, radius_md = pg.radius_md, border_width = pg.border_w)
    return scale_theme(base, pg.ui_scale)
end

@inline function _pg_contrast_str(pg::ThemePlaygroundState, a::ColorRGBA, b::ColorRGBA)::String
    cr = wcag_contrast_ratio(a, b)
    idx = clamp(unsafe_trunc(Int, (cr - 1.0f0) * 10.0f0 + 0.5f0) + 1, 1, length(pg.cr_labels))
    return @inbounds pg.cr_labels[idx]
end

function _sc_tab7_playground!(app::ShowcaseAppState, ui::UIContext)::Nothing
    pg = app.playground
    begin_hstack!(ui; gap = 12.0f0, weight = 1.0f0)

    # Left Control Rail
    begin_panel!(ui, "Theme Controls"; width = 340.0f0, padding = Edges(10.0f0), gap = 6.0f0)
    begin_scroll!(ui, widget_id("sc_pg_scroll"); weight = 1.0f0, gap = 6.0f0, padding = Edges(4.0f0))
    new_preset = ui_segmented!(ui, widget_id("sc_pg_preset"), pg.preset_labels, pg.preset_idx; height = 28.0f0)
    if new_preset != pg.preset_idx
        _pg_sync_preset!(pg, new_preset)
    end

    new_tgt = ui_segmented!(ui, widget_id("sc_pg_target"), pg.target_labels, pg.target_color_idx; height = 26.0f0)
    if new_tgt != pg.target_color_idx
        pg.target_color_idx = new_tgt
        _pg_set_cp_color!(pg.cp_state, _pg_target_color(pg.custom_theme, new_tgt))
    end

    begin_vstack!(ui; align = ALIGN_START, gap = 4.0f0)
    picked_col, cp_changed = ui_color_picker!(ui, widget_id("sc_pg_cp"), pg.cp_state)
    if cp_changed
        pg.custom_theme = _pg_apply_target_color(pg.custom_theme, pg.target_color_idx, picked_col)
        pg.custom_tokens = theme_tokens(pg.custom_theme)
    end
    end_container!(ui)

    if ui_button!(ui, widget_id("sc_pg_seed"), "Derive from Accent"; variant = VARIANT_SUBTLE, icon = ICON_SLIDERS, height = 30.0f0)
        is_dark = pg.preset_idx != Int32(2)
        is_cmp = pg.preset_idx == Int32(3)
        pg.custom_theme = theme_from_seed(pg.custom_theme.accent; dark = is_dark, compact = is_cmp)
        pg.custom_tokens = theme_tokens(pg.custom_theme)
        pg.radius_sm = pg.custom_theme.radius_sm
        pg.radius_md = pg.custom_theme.radius_md
        pg.border_w = pg.custom_theme.border_width
        _pg_set_cp_color!(pg.cp_state, _pg_target_color(pg.custom_theme, pg.target_color_idx))
    end

    pg.ui_scale = ui_slider!(ui, widget_id("sc_pg_scale"), "UI Scale", pg.ui_scale, 0.75f0, 1.5f0)
    pg.radius_sm = ui_slider!(ui, widget_id("sc_pg_rsm"), "Radius SM", pg.radius_sm, 0.0f0, 16.0f0)
    pg.radius_md = ui_slider!(ui, widget_id("sc_pg_rmd"), "Radius MD", pg.radius_md, 0.0f0, 24.0f0)
    pg.border_w = ui_slider!(ui, widget_id("sc_pg_bw"), "Border W", pg.border_w, 0.5f0, 4.0f0)
    pg.glass_blur = ui_slider!(ui, widget_id("sc_pg_blur"), "Glass Blur", pg.glass_blur, 2.0f0, 24.0f0)

    ui_label!(ui, "Elevation Level"; size_px = ui.theme.font_sm, color = ui.theme.text_muted)
    pg.shadow_idx = ui_segmented!(ui, widget_id("sc_pg_elev"), pg.elev_labels, pg.shadow_idx; height = 26.0f0)

    preview_th = _pg_effective_theme(pg)
    preview_tk = pg.custom_tokens
    ui_separator!(ui; label = "WCAG Contrast")
    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER)
    ui_label!(ui, "Text/Surf:"; size_px = ui.theme.font_sm, color = ui.theme.text_muted)
    ui_badge!(ui, _pg_contrast_str(pg, preview_th.text, preview_th.surface);
              variant = wcag_contrast_ratio(preview_th.text, preview_th.surface) >= 4.5f0 ? VARIANT_SUBTLE : VARIANT_DESTRUCTIVE)
    ui_label!(ui, "OnAccent:"; size_px = ui.theme.font_sm, color = ui.theme.text_muted)
    ui_badge!(ui, _pg_contrast_str(pg, preview_tk.on_accent, preview_th.accent);
              variant = wcag_contrast_ratio(preview_tk.on_accent, preview_th.accent) >= 4.5f0 ? VARIANT_SUBTLE : VARIANT_DESTRUCTIVE)
    end_container!(ui)

    begin_hstack!(ui; gap = 8.0f0)
    if ui_button!(ui, widget_id("sc_pg_save"), "Save INI"; icon = ICON_SAVE, height = 30.0f0, weight = 1.0f0)
        p = joinpath(platform_temp_dir(), "strata_playground_theme.ini")
        ok = save_theme_ini(p, preview_th, preview_tk)
        push_toast!(app.toasts, ok ? "Saved playground INI" : "Save failed"; severity = ok ? TOAST_SUCCESS : TOAST_ERROR)
    end
    if ui_button!(ui, widget_id("sc_pg_reset"), "Reset"; variant = VARIANT_OUTLINE, icon = ICON_RESET, height = 30.0f0, weight = 1.0f0)
        _pg_sync_preset!(pg, Int32(1))
        pg.shadow_idx = Int32(3)
        pg.glass_blur = 10.0f0
    end
    end_container!(ui)
    end_scroll!(ui)
    end_container!(ui)

    # Right Live Preview Canvas (scoped via push_theme! / pop_style!)
    push_theme!(ui, preview_th, preview_tk)
    begin_panel!(ui, "Live Preview Canvas"; weight = 1.0f0, padding = Edges(12.0f0), gap = 10.0f0)
    begin_scroll!(ui, widget_id("sc_pg_prev_scroll"); weight = 1.0f0, gap = 10.0f0, padding = Edges(4.0f0))

    ui_separator!(ui; label = "Button Variants x Sizes")
    for (vi, v) in ((1, VARIANT_PRIMARY), (2, VARIANT_SECONDARY), (3, VARIANT_OUTLINE),
                    (4, VARIANT_GHOST), (5, VARIANT_DESTRUCTIVE), (6, VARIANT_SUBTLE))
        lbl = @inbounds pg.variant_labels[vi]
        begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER)
        ui_label!(ui, lbl; size_px = preview_th.font_sm, color = preview_th.text_muted, weight = 0.0f0)
        ui_button!(ui, widget_id("sc_pg_bsm", widget_id(Int32(vi))), lbl; variant = v, size = SIZE_SM)
        ui_button!(ui, widget_id("sc_pg_bmd", widget_id(Int32(vi))), lbl; variant = v, size = SIZE_MD)
        ui_button!(ui, widget_id("sc_pg_blg", widget_id(Int32(vi))), lbl; variant = v, size = SIZE_LG)
        end_container!(ui)
    end

    begin_disabled!(ui, true)
    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER)
    ui_label!(ui, "Disabled"; size_px = preview_th.font_sm, color = preview_th.text_muted)
    ui_button!(ui, widget_id("sc_pg_dis1"), "Primary"; variant = VARIANT_PRIMARY, size = SIZE_SM)
    ui_button!(ui, widget_id("sc_pg_dis2"), "Outline"; variant = VARIANT_OUTLINE, size = SIZE_SM)
    ui_button!(ui, widget_id("sc_pg_dis3"), "Danger"; variant = VARIANT_DESTRUCTIVE, size = SIZE_SM)
    end_container!(ui)
    end_disabled!(ui)

    ui_separator!(ui; label = "Surfaces & Glass")
    begin_hstack!(ui; gap = 12.0f0, height = 108.0f0)
    begin_panel!(ui, "Solid Card"; weight = 1.0f0, padding = Edges(8.0f0), gap = 4.0f0)
    ui_label!(ui, "Standard surface fill"; size_px = preview_th.font_sm, color = preview_th.text_muted)
    end_container!(ui)

    ui_canvas!(ui, widget_id("sc_pg_elev_card"); width = 160.0f0, height = 104.0f0, weight = 1.0f0)

    gs0 = glass_style(preview_th)
    gs = GlassStyle(gs0.tint, pg.glass_blur, gs0.saturation, gs0.grain, gs0.radius,
                    gs0.border_hi, gs0.border_lo, gs0.border_width,
                    gs0.shadow_color, gs0.shadow_blur, gs0.shadow_dx, gs0.shadow_dy, gs0.shadow_spread,
                    gs0.glow_color, gs0.glow_blur, gs0.glow_spread,
                    gs0.fallback_alpha, gs0.blur_quality, gs0.reuse_backdrop)
    begin_glass_panel!(ui, gs; weight = 1.0f0, padding = Edges(8.0f0), gap = 4.0f0)
    ui_label!(ui, "Frosted Glass"; size_px = preview_th.font_md, color = preview_th.text, bold = true)
    ui_label!(ui, "Backdrop blur + tint"; size_px = preview_th.font_sm, color = preview_th.text_muted)
    end_container!(ui)
    end_container!(ui)

    ui_separator!(ui; label = "Controls & Feedback")
    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER)
    pg.preview_toggle = ui_toggle!(ui, widget_id("sc_pg_tog"), "Toggle", pg.preview_toggle)
    pg.preview_check = ui_checkbox!(ui, widget_id("sc_pg_chk"), "Check", pg.preview_check)
    pg.preview_seg = ui_segmented!(ui, widget_id("sc_pg_pseg"), pg.preview_seg_opts, pg.preview_seg; height = 28.0f0)
    if ui_button!(ui, widget_id("sc_pg_toast"), "Trigger Toast"; variant = VARIANT_SUBTLE, size = SIZE_SM)
        push_toast!(app.toasts, "Playground toast preview"; severity = TOAST_INFO)
    end
    end_container!(ui)

    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER)
    pg.preview_slider = ui_slider!(ui, widget_id("sc_pg_psld"), "Level", pg.preview_slider, 0.0f0, 1.0f0; weight = 1.0f0)
    ui_progress!(ui, pg.preview_slider; height = 16.0f0, weight = 1.0f0)
    end_container!(ui)

    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER)
    ui_badge!(ui, "Primary"; variant = VARIANT_PRIMARY)
    ui_badge!(ui, "Secondary"; variant = VARIANT_SECONDARY)
    ui_badge!(ui, "Outline"; variant = VARIANT_OUTLINE)
    ui_badge!(ui, "Subtle"; variant = VARIANT_SUBTLE)
    ui_badge!(ui, "Danger"; variant = VARIANT_DESTRUCTIVE)
    end_container!(ui)

    # P3-B: Chips, Button Groups & Cards
    ui_separator!(ui; label = "Chips, Button Groups & Cards")
    begin_wrap!(ui; gap = 6.0f0, row_gap = 6.0f0)
    any_closed = false
    for ci in 1:4
        if @inbounds pg.chip_visible[ci]
            ic = ci == 1 ? ICON_CODE : (ci == 2 ? ICON_GAUGE : ICON_NONE)
            clk, cls = ui_chip!(ui, widget_id("sc_pg_chip", widget_id(Int32(ci))),
                                (@inbounds pg.chip_labels[ci]);
                                selected = (@inbounds pg.chip_selected[ci]),
                                closable = (ci > 1), icon = ic)
            clk && (@inbounds pg.chip_selected[ci] = !pg.chip_selected[ci])
            cls && (@inbounds pg.chip_visible[ci] = false)
        else
            any_closed = true
        end
    end
    if any_closed && ui_button!(ui, widget_id("sc_pg_chip_rst"), "Reset Chips"; variant = VARIANT_GHOST, size = SIZE_XS)
        for ci in 1:4
            @inbounds pg.chip_visible[ci] = true
        end
    end
    end_wrap!(ui)

    begin_hstack!(ui; gap = 14.0f0, align = ALIGN_START)
    begin_button_group!(ui; id = widget_id("sc_pg_bgrp_h"))
    for bi in 1:3
        v = pg.bgrp_h_active == Int32(bi) ? VARIANT_PRIMARY : VARIANT_SECONDARY
        if ui_button!(ui, widget_id("sc_pg_bgh", widget_id(Int32(bi))), (@inbounds pg.bgrp_h_labels[bi]); variant = v, size = SIZE_SM)
            pg.bgrp_h_active = Int32(bi)
        end
    end
    end_button_group!(ui)

    begin_button_group!(ui; vertical = true, id = widget_id("sc_pg_bgrp_v"))
    for bi in 1:3
        v = pg.bgrp_v_active == Int32(bi) ? VARIANT_PRIMARY : VARIANT_SECONDARY
        if ui_button!(ui, widget_id("sc_pg_bgv", widget_id(Int32(bi))), (@inbounds pg.bgrp_v_labels[bi]); variant = v, size = SIZE_XS)
            pg.bgrp_v_active = Int32(bi)
        end
    end
    end_button_group!(ui)
    end_container!(ui)

    begin_hstack!(ui; gap = 12.0f0)
    begin_card!(ui; elevation = _pg_elevation(pg.shadow_idx), variant = VARIANT_SECONDARY, weight = 1.0f0, id = widget_id("sc_pg_card_elev"))
    ui_label!(ui, "Elevated Card"; size_px = preview_th.font_md, color = preview_th.text, bold = true)
    ui_label!(ui, "radius_lg + DropShadow"; size_px = preview_th.font_sm, color = preview_th.text_muted)
    end_card!(ui)
    begin_card!(ui; variant = VARIANT_OUTLINE, weight = 1.0f0, id = widget_id("sc_pg_card_out"))
    ui_label!(ui, "Outline Card"; size_px = preview_th.font_md, color = preview_th.text, bold = true)
    ui_label!(ui, "Border only, no shadow"; size_px = preview_th.font_sm, color = preview_th.text_muted)
    end_card!(ui)
    begin_card!(ui; elevation = _pg_elevation(pg.shadow_idx), variant = VARIANT_GLASS, weight = 1.0f0, id = widget_id("sc_pg_card_glass"))
    ui_label!(ui, "Glass Card"; size_px = preview_th.font_md, color = preview_th.text, bold = true)
    ui_label!(ui, "Backdrop blur surface"; size_px = preview_th.font_sm, color = preview_th.text_muted)
    end_card!(ui)
    end_container!(ui)

    end_scroll!(ui)
    end_container!(ui)
    pop_style!(ui)

    end_container!(ui)
    return nothing
end

function _sc_draw_playground_elev_card!(list::DrawList, app::ShowcaseAppState, ui::UIContext, r::Rect)::Nothing
    pg = app.playground
    th = _pg_effective_theme(pg)
    tk = pg.custom_tokens
    elev = _pg_elevation(pg.shadow_idx)
    Strata._emit_layered_shadow!(list, r, th.radius_md, tk, elev)
    rr = RoundedRect(r.x, r.y, r.w, r.h, th.radius_md)
    draw!(list, rr, Fill(tk.surface_elevated))
    draw!(list, rr, Stroke(th.border, th.border_width))
    draw_sdf_text!(list, ui.atlas, r.x + 12.0f0, r.y + 12.0f0, "Elevated Card", th.font_md, th.text; bold = true)
    draw_sdf_text!(list, ui.atlas, r.x + 12.0f0, r.y + 38.0f0, "Token shadow + blur", th.font_sm, th.text_muted)
    return nothing
end

function _sc_overlays!(app::ShowcaseAppState, ui::UIContext)::Nothing
    th = ui.theme
    shortcut_pressed(ui, KEY_K) && (app.palette_st.is_open = true)

    anchor = widget_rect(ui, widget_id("sc_pop_btn"))
    app.pop_open = begin_popover!(ui, widget_id("sc_popover"), anchor, app.pop_open; width = 240.0f0, height = 136.0f0)
    if app.pop_open
        ui_label!(ui, "Z_POPUP Popover"; size_px = th.font_sm, color = th.text, bold = true)
        ui_text_wrapped!(ui, "Anchored with layered shadow."; width = 216.0f0)
        ui_button!(ui, widget_id("sc_pop_ok"), "Close"; height = 28.0f0) && (app.pop_open = false)
        end_popover!(ui)
    end

    if app.show_about
        dis = begin_modal!(ui, widget_id("sc_abt_m"), "Strata Platform Showcase"; width = 460.0f0, height = 295.0f0)
        ui_text_wrapped!(ui, "Demonstrates Milestones 1–13: zero-alloc immediate layout, Plot v4, Table v2, D&D, CodeEditor, Markdown, 64+ icons, load_png, SpriteQuad, DockSpace, Dynamic UTF-8 SDF, and live HiDPI."; width = 420.0f0)
        ui_spacer!(ui; weight = 1.0f0)
        ok = ui_button!(ui, widget_id("sc_abt_ok"), "Close"; height = 32.0f0)
        end_modal!(ui)
        (dis || ok) && (app.show_about = false)
    end

    c_res = ui_confirm_dialog!(ui, widget_id("sc_cnf_dlg"), app.show_confirm, "Confirm Action", "Trigger sample action from Confirm Dialog?")
    if c_res != Int32(0)
        app.show_confirm = false
        push_toast!(app.toasts, c_res > Int32(0) ? "Confirmed!" : "Cancelled"; severity = c_res > Int32(0) ? TOAST_SUCCESS : TOAST_INFO)
    end

    i_res = ui_input_dialog!(ui, widget_id("sc_inp_dlg"), app.show_input_dlg, "Rename Session", "Enter session label:", app.dlg_input_buf)
    if i_res != Int32(0)
        app.show_input_dlg = false
        if i_res > Int32(0)
            app.dlg_name = text_buffer_string(app.dlg_input_buf)
            app.status_msg = app.dlg_name
            push_toast!(app.toasts, "Updated session label"; severity = TOAST_SUCCESS)
        end
    end

    cmd_id = ui_command_palette!(ui, widget_id("sc_pal"), app.palette_st, app.palette_items)
    if cmd_id >= Int32(1) && cmd_id <= Int32(7)
        @inbounds for k in 1:length(app.tab_order)
            if app.tab_order[k] == cmd_id
                app.active_tab = Int32(k)
                break
            end
        end
    elseif cmd_id >= Int32(10) && cmd_id <= Int32(13)
        app.theme_idx = cmd_id - Int32(9)
    elseif cmd_id == Int32(20)
        app.live_running = !app.live_running
    elseif cmd_id == Int32(21)
        app.show_confirm = true
    elseif cmd_id == Int32(22)
        app.show_input_dlg = true
    elseif cmd_id == Int32(23)
        open_file_dialog!(app.file_dlg, FILE_DIALOG_OPEN, pwd())
    end

    acc, _ = ui_file_dialog!(ui, widget_id("sc_fdlg"), app.file_dlg)
    acc && push_toast!(app.toasts, "File selected"; severity = TOAST_SUCCESS)

    step_toasts!(app.toasts, 0.016f0)
    ui_toasts!(ui, app.toasts)
    return nothing
end

function _sc_apply_headless_menu_smoke!(app::ShowcaseAppState, ui::UIContext, metrics::AppMetrics)::Nothing
    app.headless_menu_smoke || return nothing
    q = ui.overlays
    ch = q.bar_chain
    fc = metrics.frame_count
    if fc < Int64(6)
        q.menu_bar_open_id = Strata._scoped_id(ui, widget_id("sc_m_file"))
        @inbounds ch.open_sub_ids[1] = Strata._scoped_id(ui, widget_id("sc_sub_recent"))
        ch.sub_opened_by_kb = true
    elseif fc < Int64(12)
        q.menu_bar_open_id = Strata._scoped_id(ui, widget_id("sc_m_view"))
        Strata._menu_clear_submenus!(ch)
    elseif fc == Int64(12)
        q.menu_bar_open_id = WIDGET_ID_NONE
        Strata._menu_clear_submenus!(ch)
    end
    return nothing
end

function build_showcase_frame!(list::DrawList, app::ShowcaseAppState, ui::UIContext,
                              w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    reset!(list)
    demo_theme!(ui, _sc_base_theme(app.theme_idx), w, h, app.ui_scale)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    app.live_running && Strata.ui_request_frame!(ui)
    _sc_apply_headless_menu_smoke!(app, ui, metrics)

    begin_vstack!(ui; gap = 0.0f0, padding = Edges(0.0f0), weight = 1.0f0)
    _sc_menu_bar!(app, ui, metrics)

    begin_vstack!(ui; gap = 8.0f0, padding = Edges(10.0f0), weight = 1.0f0)
    _sc_header!(app, ui)
    app.active_tab = ui_tab_bar!(ui, widget_id("sc_tabs"), app.active_tab, app.tab_labels;
                                 height = 32.0f0, reorderable = true)
    s_from, s_to = ui_tab_reorder_swap(ui)
    if s_from > Int32(0) && s_to > Int32(0)
        ui_tab_reorder_apply!(app.tab_labels, s_from, s_to)
        ui_tab_reorder_apply!(app.tab_order, s_from, s_to)
    end

    active_tab_id = @inbounds app.tab_order[clamp(Int(app.active_tab), 1, length(app.tab_order))]
    if active_tab_id == Int32(1)
        _sc_tab1_controls!(app, ui)
    elseif active_tab_id == Int32(2)
        _sc_tab2_plots!(app, ui)
    elseif active_tab_id == Int32(3)
        _sc_tab3_data!(app, ui)
    elseif active_tab_id == Int32(4)
        _sc_tab4_canvas_icons!(app, ui)
    elseif active_tab_id == Int32(5)
        _sc_tab5_editor_unicode!(app, ui)
    elseif active_tab_id == Int32(6)
        _sc_tab6_dock!(app, ui, metrics)
    else
        _sc_tab7_playground!(app, ui)
    end
    end_container!(ui)

    begin_status_bar!(ui)
    ui_status_item!(ui, _sc_cursor_str(ui_cursor(ui)); mono = true)
    ui_status_item!(ui, app.status_msg; weight = 1.0f0)
    end_status_bar!(ui)
    end_container!(ui)

    _sc_overlays!(app, ui)
    end_base!(ui, list)
    if active_tab_id == Int32(4)
        cr, c_int = begin_canvas!(ui, list, widget_id("sc_canvas"))
        cr.w > 0.0f0 && cr.h > 0.0f0 && _sc_draw_canvas!(list, app, ui, cr, c_int)
        end_canvas!(ui, list)
    elseif active_tab_id == Int32(7)
        cr, _ = begin_canvas!(ui, list, widget_id("sc_pg_elev_card"))
        cr.w > 0.0f0 && cr.h > 0.0f0 && _sc_draw_playground_elev_card!(list, app, ui, cr)
        end_canvas!(ui, list)
    end
    end_overlays!(ui, list)
    return nothing
end
