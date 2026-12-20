include("../demo_theme.jl")

# Interactive, zero-allocation (0 B/frame), --trim=safe Strata Widget & Milestone 11 Gallery.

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
    preview_level::ScalarTransition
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
    emblem::VectorPath
end

function ThemePlaygroundState()
    th = dark_theme()
    tk = theme_tokens(th)
    cr_labels = [string(round(1.0 + 0.1 * i; digits = 1), ":1") for i in 0:200]
    return ThemePlaygroundState(
        Int32(1), Int32(1), ColorPickerState(th.accent), th, tk, false,
        1.0f0, th.radius_sm, th.radius_md, th.border_width, Int32(3), 10.0f0,
        true, true, 0.65f0, ScalarTransition(0.65f0), Int32(1), Int32(1), Int32(1),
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
        ["Top", "Mid", "Bot"], VectorPath(32)
    )
end

mutable struct GalleryAppState
    theme_idx::Int32
    ui_scale::Float32
    locked::Bool
    active_tab::Int32
    radio_sel::Int32
    plot_kind_idx::Int32
    show_err_band::Bool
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
    playing::Bool
    playback_rate::Int32
    dd_sel::Int32
    cb_st::ComboBoxState
    cb_sel::Int32
    pop_open::Bool
    show_about::Bool
    show_confirm::Bool
    picked_date::DateValue
    bc_parts::Vector{String}
    md_doc::String
    toasts::ToastQueue
    plot_state::PlotState
    series_err::Vector{PlotSeriesView}
    series_plain::Vector{PlotSeriesView}
    plot_cfgs::Vector{PlotConfig}
    g_temp::GaugeConfig
    g_speed::GaugeConfig
    g_power::GaugeConfig
    table_st::TableState
    table_cols::Vector{TableColumn}
    table_rows::Vector{Vector{String}}
    cp_st::ColorPickerState
    hm_st::HeatmapState
    hm_data::Matrix{Float64}
    tb_single::TextBuffer
    tb_find::TextBuffer
    find_case::Bool
    code_buf::CodeBuffer
    status_msg::String
    tab_labels::Vector{String}
    theme_labels::Vector{String}
    radio_opts::Vector{String}
    plot_kind_opts::Vector{String}
    dd_opts::Vector{String}
    cb_opts::Vector{String}
    playground::ThemePlaygroundState
    headless_menu_smoke::Bool
end

function GalleryAppState()
    xs = collect(0.0:0.5:10.0)
    n = length(xs)
    ys1 = [1.5 + 1.2 * sin(0.7 * x) + 0.15 * x for x in xs]
    ys2 = [0.9 + 0.8 * cos(0.55 * x) + 0.10 * x for x in xs]
    ys3 = [0.4 + 0.08 * x * x * 0.1 for x in xs]
    yerr = fill(0.32, n)

    series_err = [
        PlotSeriesView(xs, ys1, rgba(56, 189, 248); label = "Signal A (y ± σ)", y_err = yerr),
        PlotSeriesView(xs, ys2, rgba(52, 211, 153); label = "Reference B"),
        PlotSeriesView(xs, ys3, rgba(251, 191, 36); label = "Baseline C"),
    ]
    series_plain = [
        PlotSeriesView(xs, ys1, rgba(56, 189, 248); label = "Signal A"),
        PlotSeriesView(xs, ys2, rgba(52, 211, 153); label = "Reference B"),
        PlotSeriesView(xs, ys3, rgba(251, 191, 36); label = "Baseline C"),
    ]
    plot_cfgs = [
        PlotConfig(; title = "Plot v4 — Line Mode (Click Legend to Toggle Series)", x_label = "Time [s]", y_label = "Amplitude [V]", kind = PLOT_LINE),
        PlotConfig(; title = "Plot v4 — Area Mode (Click Legend to Toggle Series)", x_label = "Time [s]", y_label = "Amplitude [V]", kind = PLOT_AREA),
        PlotConfig(; title = "Plot v4 — Step Mode (Click Legend to Toggle Series)", x_label = "Time [s]", y_label = "Amplitude [V]", kind = PLOT_STEP),
        PlotConfig(; title = "Plot v4 — Bar Mode (Click Legend to Toggle Series)", x_label = "Time [s]", y_label = "Amplitude [V]", kind = PLOT_BAR),
        PlotConfig(; title = "Plot v4 — Scatter Mode (Click Legend to Toggle Series)", x_label = "Time [s]", y_label = "Amplitude [V]", kind = PLOT_SCATTER),
    ]

    table_cols = [
        TableColumn("Widget"; width = 170.0f0),
        TableColumn("Category"; width = 120.0f0),
        TableColumn("Status"; width = 110.0f0),
        TableColumn("Alloc"; width = 90.0f0, align = ALIGN_END, mono = true),
    ]
    table_rows = [
        ["ui_knob!", "Engineering", "Ready", "0 B"],
        ["ui_range_slider!", "Controls", "Ready", "0 B"],
        ["ui_radio_group!", "Controls", "Ready", "0 B"],
        ["begin_popover!", "Overlay", "Ready", "0 B"],
        ["ui_badge!", "Chrome", "Ready", "0 B"],
        ["ui_separator!", "Layout", "Ready", "0 B"],
        ["ui_text_wrapped!", "Typography", "Ready", "0 B"],
        ["PLOT_AREA / STEP", "Plot v4", "Ready", "0 B"],
        ["EditHistory", "Buffers", "Ready", "0 B"],
        ["2D ScrollArea", "Containers", "Ready", "0 B"],
    ]

    hm_data = [sin(0.25 * r) * cos(0.25 * c) + 0.1 * sin(0.6 * (r + c)) for r in 1:24, c in 1:32]
    hm_st = HeatmapState(; cmap = CMAP_VIRIDIS)
    update_heatmap!(hm_st, hm_data)

    sample_code = """# Strata Milestone 11 Showcase
function render_toolbar!(ui, state)
    ui_badge!(ui, "LIVE"; color = ui.theme.success)
    ui_separator!(ui; label = "Controls")
    begin_disabled!(ui, state.locked)
    state.gain = ui_knob!(ui, widget_id("gain"), state.gain, 0.0f0, 100.0f0; units = "%")
    end_disabled!(ui)
    return nothing
end"""

    return GalleryAppState(
        Int32(1), 1.0f0, false, Int32(1), Int32(2), Int32(2), true,
        true, true, 0.62f0, 50.0f0, 22.0f0, 78.0f0, 48.0f0, 60.0f0,
        SpinBoxState(25.0; scientific = false), 25.0, false, Int32(1),
        Int32(1), ComboBoxState(), Int32(2), false, false, false,
        DateValue(Int32(2026), Int32(11), Int32(26)),
        ["Strata", "Gallery", "M12 Qt Parity"],
        "## Markdown Viewer (`0 B/frame`)\n- **Bold**, `inline code`, and [Docs Link](https://strata.dev)",
        ToastQueue(), PlotState(), series_err, series_plain, plot_cfgs,
        GaugeConfig(0.0, 200.0, 140.0, 175.0, "°C", "Chamber Temp", false),
        GaugeConfig(0.0, 60.0, 48.0, 56.0, "kRPM", "Turbo Speed", false),
        GaugeConfig(0.0, 100.0, 75.0, 90.0, "%", "Heater Power", false),
        TableState(), table_cols, table_rows,
        ColorPickerState(rgba(59, 130, 246)), hm_st, hm_data,
        TextBuffer("Try typing here, then Ctrl+Z / Ctrl+Y"; capacity = 256),
        TextBuffer("ui_knob!"; capacity = 128), true,
        CodeBuffer(sample_code; capacity = 8192),
        "Ready — hover, drag knobs/ranges/dividers, click legend rows, or test Ctrl+Z/Y",
        ["Controls & Widgets", "Plot v4 & Gauges", "Data, Tree & 2D Scroll", "Code & Text Undo", "Theme Playground"],
        ["Dark", "Light", "Dense", "AAA"],
        ["Option Alpha", "Option Beta", "Option Gamma"],
        ["Line", "Area", "Step", "Bar", "Scatter"],
        ["Turbo Pump", "Roughing Pump", "Ion Gauge", "RGA Head"],
        ["Dark Cobalt", "Light Slate", "Compact Density", "High Contrast AAA", "Solarized"],
        ThemePlaygroundState(),
        false,
    )
end

@inline function _gallery_cursor_label(c::CursorKind)::String
    c == CURSOR_HAND && return "CURSOR_HAND"
    c == CURSOR_IBEAM && return "CURSOR_IBEAM"
    c == CURSOR_HRESIZE && return "CURSOR_HRESIZE"
    c == CURSOR_VRESIZE && return "CURSOR_VRESIZE"
    c == CURSOR_CROSSHAIR && return "CURSOR_CROSSHAIR"
    c == CURSOR_NWSE && return "CURSOR_NWSE"
    c == CURSOR_NESW && return "CURSOR_NESW"
    return "CURSOR_ARROW"
end

function _gallery_base_theme(idx::Int32)::Theme
    idx == Int32(2) && return light_theme()
    idx == Int32(3) && return compact_theme()
    idx == Int32(4) && return high_contrast_theme()
    return dark_theme()
end

function _gallery_menu_bar!(app::GalleryAppState, ui::UIContext, metrics::AppMetrics)::Nothing
    th = ui.theme
    begin_menu_bar!(ui)
    if begin_menu!(ui, widget_id("gal_m_file"), "File")
        if ui_menu_item!(ui, widget_id("gal_mi_save_th"), "Save Theme INI")
            p = joinpath(platform_temp_dir(), "strata_gallery_theme.ini")
            ok = save_theme_ini(p, th)
            app.status_msg = ok ? "Saved theme INI to temp dir" : "Theme INI save failed"
            push_toast!(app.toasts, app.status_msg; severity = ok ? TOAST_SUCCESS : TOAST_ERROR)
        end
        if ui_menu_item!(ui, widget_id("gal_mi_load_th"), "Load Theme INI")
            p = joinpath(platform_temp_dir(), "strata_gallery_theme.ini")
            loaded = load_theme_ini(p; base = th)
            set_theme!(ui, loaded)
            app.status_msg = "Loaded theme INI (or base fallback)"
            push_toast!(app.toasts, app.status_msg; severity = TOAST_INFO)
        end
        if ui_menu_item!(ui, widget_id("gal_mi_exp_png"), "Export Plot PNG")
            p = joinpath(platform_temp_dir(), "strata_gallery_plot.png")
            svec = app.show_err_band ? app.series_err : app.series_plain
            cfg = @inbounds app.plot_cfgs[clamp(app.plot_kind_idx, Int32(1), Int32(5))]
            ok = export_plot_png(p, svec, cfg, app.plot_state, ui.atlas; width = 960, height = 540, theme = th)
            app.status_msg = ok ? "Exported Plot PNG to temp dir" : "Plot PNG export failed"
            push_toast!(app.toasts, app.status_msg; severity = ok ? TOAST_SUCCESS : TOAST_ERROR)
        end
        ui_menu_separator!(ui)
        if begin_submenu!(ui, widget_id("gal_sub_recent"), "Recent"; icon = ICON_FOLDER)
            if ui_menu_item!(ui, widget_id("gal_rec_1"), "gallery_dark.ini"; icon = ICON_FILE)
                app.status_msg = "Selected gallery_dark.ini"
                push_toast!(app.toasts, app.status_msg; severity = TOAST_INFO)
            end
            if ui_menu_item!(ui, widget_id("gal_rec_2"), "gallery_starship.ini"; icon = ICON_FILE)
                app.status_msg = "Selected gallery_starship.ini"
                push_toast!(app.toasts, app.status_msg; severity = TOAST_INFO)
            end
            ui_menu_separator!(ui)
            ui_menu_item!(ui, widget_id("gal_rec_clr"), "Clear Recent"; icon = ICON_TRASH, disabled = true)
            end_submenu!(ui)
        end
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("gal_m_view"), "Theme")
        ui_menu_item!(ui, widget_id("gal_mi_dark"), "Dark"; checkable = true, checked = (app.theme_idx == Int32(1))) && (app.theme_idx = Int32(1))
        ui_menu_item!(ui, widget_id("gal_mi_light"), "Light"; checkable = true, checked = (app.theme_idx == Int32(2))) && (app.theme_idx = Int32(2))
        ui_menu_item!(ui, widget_id("gal_mi_comp"), "Compact"; checkable = true, checked = (app.theme_idx == Int32(3))) && (app.theme_idx = Int32(3))
        ui_menu_item!(ui, widget_id("gal_mi_hc"), "High Contrast"; checkable = true, checked = (app.theme_idx == Int32(4))) && (app.theme_idx = Int32(4))
        ui_menu_separator!(ui)
        ui_menu_item!(ui, widget_id("gal_mi_rstz"), "Reset Zoom (100%)") && (app.ui_scale = 1.0f0)
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("gal_m_help"), "Help")
        ui_menu_item!(ui, widget_id("gal_mi_about"), "About Gallery") && (app.show_about = true)
        end_menu!(ui)
    end
    ui_spacer!(ui; weight = 1.0f0)
    ui_app_metrics!(ui, metrics; size_px = 13.5f0)
    end_menu_bar!(ui)
    return nothing
end

function _gallery_header!(app::GalleryAppState, ui::UIContext)::Nothing
    th = ui.theme
    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER, height = 36.0f0)
    ui_icon!(ui, ICON_SETTINGS; size = 18.0f0, color = th.accent)
    ui_label!(ui, "Strata Widget Gallery"; size_px = th.font_md, color = th.text, bold = true)
    ui_badge!(ui, "M11"; color = th.accent)
    ui_badge!(ui, app.locked ? "LOCKED" : "INTERACTIVE"; color = app.locked ? th.warning : th.success)
    ui_spacer!(ui; weight = 1.0f0)
    app.theme_idx = ui_segmented!(ui, widget_id("gal_th_seg"), app.theme_labels, app.theme_idx; height = 28.0f0)
    if ui_button!(ui, widget_id("gal_zm_dn"), "-"; min_w = 32.0f0, height = 28.0f0)
        app.ui_scale = clamp(app.ui_scale - 0.1f0, 0.75f0, 1.5f0)
    end
    if ui_button!(ui, widget_id("gal_zm_up"), "+"; min_w = 32.0f0, height = 28.0f0)
        app.ui_scale = clamp(app.ui_scale + 0.1f0, 0.75f0, 1.5f0)
    end
    app.locked = ui_toggle!(ui, widget_id("gal_lock_tog"), "Disable Lock", app.locked)
    end_container!(ui)
    return nothing
end

function _gallery_playback!(app::GalleryAppState, ui::UIContext)
    fs = ui.theme.font_sm
    h = max(28f0, fs + 10f0)
    play_w = 36f0 + measure_text_width(ui.atlas, "Pause", fs)
    reset_w = 36f0 + measure_text_width(ui.atlas, "Reset", fs)
    begin_wrap!(ui; gap = 8f0, row_gap = 6f0)
    begin_button_group!(ui; id = widget_id("gal_transport"), height = h)
    icon = app.playing ? ICON_PAUSE : ICON_PLAY
    if ui_icon_button!(ui, widget_id("gal_toggle_play"), icon, app.playing ? "Pause" : "Play";
                       control_size = SIZE_SM, min_w = play_w, height = h)
        app.playing = !app.playing
    end
    rate = app.playback_rate
    if ui_button!(ui, widget_id("gal_speed"), rate == 1 ? "1x" : rate == 2 ? "2x" : "4x";
                  variant = VARIANT_SECONDARY, size = SIZE_SM, min_w = 44f0, height = h)
        app.playback_rate = rate == 4 ? Int32(1) : rate * Int32(2)
    end
    if ui_icon_button!(ui, widget_id("gal_rewind"), ICON_RESET, "Reset";
                       variant = VARIANT_SECONDARY, control_size = SIZE_SM, min_w = reset_w, height = h)
        app.spin_val = 0.0
        app.playing = false
    end
    end_button_group!(ui)
    if app.playing && !ui_is_disabled(ui)
        app.spin_val = mod(app.spin_val + app.playback_rate, 501.0)
        ui.animating = true
    end
    begin_disabled!(ui, app.playing)
    app.spin_val, _ = ui_spinbox!(ui, widget_id("gal_spin"), app.spin_st, app.spin_val,
                                   0.0, 500.0; horizontal = true, units = "frames",
                                   width = 2f0 * h + 7f0 * fs, height = h)
    end_disabled!(ui)
    end_wrap!(ui)
    begin_disabled!(ui, app.playing)
    seek = ui_slider!(ui, widget_id("gal_seek"), "Seek", Float32(app.spin_val), 0f0, 500f0;
                      step = 1f0, is_int = true, height = h + 8f0)
    seek != Float32(app.spin_val) && (app.spin_val = Float64(seek))
    end_disabled!(ui)
    return nothing
end

function _gallery_tab_controls!(app::GalleryAppState, ui::UIContext)::Nothing
    th = ui.theme
    begin_hstack!(ui; gap = 12.0f0, weight = 1.0f0)

    begin_panel!(ui, "Buttons, Selection & Disabled Scope"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)
    begin_hstack!(ui; gap = 8.0f0, height = 34.0f0)
    if ui_button!(ui, widget_id("gal_tip_btn"), "Hover for Dwell Tooltip"; height = 32.0f0, weight = 1.0f0)
        app.status_msg = "Clicked hover-animated primary button"
    end
    ui_tooltip!(ui, widget_id("gal_tip_btn"), "Shown after 0.35s hover dwell with layered shadow"; delay_s = 0.35f0)
    if ui_icon_button!(ui, widget_id("gal_play_btn"), ICON_PLAY, "Trigger"; height = 32.0f0)
        push_toast!(app.toasts, "Action triggered from IconButton"; severity = TOAST_INFO)
    end
    end_container!(ui)

    ui_separator!(ui; label = "begin_disabled! Scope")
    begin_disabled!(ui, app.locked)
    begin_hstack!(ui; gap = 10.0f0, height = 30.0f0)
    app.chk_val = ui_checkbox!(ui, widget_id("gal_chk"), "Interlock Ready", app.chk_val)
    app.tog_val = ui_toggle!(ui, widget_id("gal_tog"), "Auto-Animate", app.tog_val)
    end_container!(ui)
    ui_separator!(ui; label = "Radio Group (Click or Arrows)")
    app.radio_sel = ui_radio_group!(ui, widget_id("gal_radio"), app.radio_opts, app.radio_sel; horizontal = true)
    begin_hstack!(ui; gap = 10.0f0, height = 38.0f0)
    app.dd_sel = ui_dropdown!(ui, widget_id("gal_dd"), app.dd_sel, app.dd_opts; width = 180.0f0)
    app.cb_sel = ui_combobox!(ui, widget_id("gal_cb"), app.cb_st, app.cb_opts, app.cb_sel; width = 200.0f0)
    end_container!(ui)
    end_disabled!(ui)

    ui_separator!(ui; label = "M12 Wrap, Spinner & Markdown (0 B)")
    begin_wrap!(ui; gap = 6.0f0, row_gap = 4.0f0)
    ui_spinner!(ui; size = 18.0f0)
    ui_breadcrumbs!(ui, widget_id("gal_bc"), app.bc_parts; height = 24.0f0)
    ui_badge!(ui, "64+ Icons"; color = th.accent)
    ui_badge!(ui, "load_png"; color = th.accent_alt)
    end_wrap!(ui)
    clicked_md = ui_markdown!(ui, widget_id("gal_md"), app.md_doc; width = 460.0f0)
    !isempty(clicked_md) && (app.status_msg = "Clicked Markdown link")
    end_container!(ui)

    begin_panel!(ui, "Knobs, Range Slider, Badges & Popover"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)
    begin_disabled!(ui, app.locked)
    begin_hstack!(ui; gap = 12.0f0, align = ALIGN_START)
    begin_vstack!(ui; gap = 8.0f0, weight = 1.0f0)
    app.slider_val = ui_slider!(ui, widget_id("gal_sld"), "Scalar Gain", app.slider_val, 0.0f0, 1.0f0; step = 0.1f0, ticks = Int32(11))
    app.range_lo, app.range_hi = ui_range_slider!(ui, widget_id("gal_rng"), app.range_lo, app.range_hi, 0.0f0, 100.0f0; label = "Dual-Thumb Band [0..100]", step = 10.0f0, ticks = Int32(11))
    end_container!(ui)
    app.vslider_val = ui_slider!(ui, widget_id("gal_vsld"), "Trim", app.vslider_val, 0.0f0, 100.0f0; height = 120.0f0, is_int = true, step = 10.0f0, ticks = Int32(11), vertical = true)
    end_container!(ui)
    begin_hstack!(ui; gap = 22.0f0, align = ALIGN_START)
    app.knob_gain = ui_knob!(ui, widget_id("gal_k1"), app.knob_gain, 0.0f0, 100.0f0; label = "Gain", units = "%", size = 64.0f0, color = th.accent)
    app.knob_freq = ui_knob!(ui, widget_id("gal_k2"), app.knob_freq, 10.0f0, 200.0f0; label = "Frequency", units = "Hz", size = 64.0f0, color = th.accent_alt)
    begin_vstack!(ui; gap = 6.0f0, weight = 1.0f0)
    _gallery_playback!(app, ui)
    end_container!(ui)
    end_container!(ui)
    end_disabled!(ui)

    ui_separator!(ui; label = "LEDs & Status Badges")
    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER, height = 28.0f0)
    ui_led!(ui, "Online", STATUS_OK)
    ui_led!(ui, "Warmup", STATUS_WARN)
    ui_led!(ui, app.locked ? "Locked" : "Standby", app.locked ? STATUS_LOCKED : STATUS_OFF)
    ui_badge!(ui, "OK"; color = th.success)
    ui_badge!(ui, "WARN"; color = th.warning)
    ui_badge!(ui, "CRIT"; color = th.danger)
    end_container!(ui)

    begin_hstack!(ui; gap = 10.0f0, height = 34.0f0)
    if ui_button!(ui, widget_id("gal_pop_btn"), "Open Popover"; height = 32.0f0, weight = 1.0f0)
        app.pop_open = !app.pop_open
    end
    if ui_button!(ui, widget_id("gal_toast_btn"), "Confirm Modal"; height = 32.0f0, weight = 1.0f0)
        app.show_confirm = true
    end
    end_container!(ui)
    end_container!(ui)

    end_container!(ui)
    return nothing
end

function _gallery_tab_plots!(app::GalleryAppState, ui::UIContext)::Nothing
    th = ui.theme
    begin_vstack!(ui; gap = 8.0f0, weight = 1.0f0)
    begin_hstack!(ui; gap = 10.0f0, height = 112.0f0)
    ui_gauge!(ui, widget_id("gal_g1"), 118.4, app.g_temp; weight = 1.0f0, height = 110.0f0)
    ui_gauge!(ui, widget_id("gal_g2"), 42.6, app.g_speed; weight = 1.0f0, height = 110.0f0)
    ui_gauge!(ui, widget_id("gal_g3"), Float64(app.knob_gain), app.g_power; weight = 1.0f0, height = 110.0f0)
    end_container!(ui)

    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER, height = 32.0f0)
    ui_label!(ui, "Plot Mode:"; size_px = th.font_sm, color = th.text_muted)
    app.plot_kind_idx = ui_segmented!(ui, widget_id("gal_pk_seg"), app.plot_kind_opts, app.plot_kind_idx; height = 28.0f0)
    app.show_err_band = ui_checkbox!(ui, widget_id("gal_err_chk"), "Error Band (y ± σ)", app.show_err_band)
    ui_spacer!(ui; weight = 1.0f0)
    ui_button!(ui, widget_id("gal_plt_rst"), "Reset Zoom"; height = 28.0f0) && reset_plot_zoom!(app.plot_state)
    end_container!(ui)

    svec = app.show_err_band ? app.series_err : app.series_plain
    cfg = @inbounds app.plot_cfgs[clamp(app.plot_kind_idx, Int32(1), Int32(5))]
    ui_plot!(ui, widget_id("gal_plot"), app.plot_state, svec, cfg; weight = 1.0f0, height = 320.0f0)
    end_container!(ui)
    return nothing
end

function _gallery_tab_data!(app::GalleryAppState, ui::UIContext)::Nothing
    th = ui.theme
    begin_hstack!(ui; gap = 12.0f0, weight = 1.0f0)
    begin_panel!(ui, "Resizable Table & Keyboard Tree"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)
    vis = begin_table!(ui, widget_id("gal_tbl"), app.table_st, app.table_cols, length(app.table_rows); height = 250.0f0)
    @inbounds for r in vis
        table_row!(ui, widget_id("gal_tbl"), app.table_st, r, app.table_rows[r], app.table_cols; editable = true)
    end
    end_table!(ui, length(app.table_rows), vis)

    ui_separator!(ui; label = "Tree (Arrow Keys / Enter)")
    op1, _ = begin_tree_node!(ui, widget_id("gal_tr1"), "Strata Core"; default_open = true, icon = ICON_FOLDER)
    if op1
        ui_tree_leaf!(ui, widget_id("gal_trl1"), "layout_engine.jl"; icon = ICON_SETTINGS)
        ui_tree_leaf!(ui, widget_id("gal_trl2"), "ui_plots.jl"; icon = ICON_GAUGE)
        end_tree_node!(ui)
    end
    end_container!(ui)

    begin_panel!(ui, "2D ScrollArea, Color Picker & Heatmap"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)
    begin_scroll!(ui, widget_id("gal_s2d"); height = 160.0f0, content_height = 300.0f0, content_width = 760.0f0, horizontal = true)
    ui_label!(ui, "Wide 2D Scrollable Content (Shift+Wheel or drag bottom/right scrollbars)"; size_px = th.font_sm, color = th.text)
    ui_badge!(ui, "760px wide × 300px tall"; color = th.accent)
    ui_spacer!(ui; min_px = 120.0f0)
    ui_label!(ui, "Bottom of 2D ScrollArea"; size_px = th.font_sm, color = th.text_muted)
    end_scroll!(ui)

    begin_hstack!(ui; gap = 10.0f0, weight = 1.0f0)
    ui_color_picker!(ui, widget_id("gal_cp"), app.cp_st; width = 200.0f0, height = 180.0f0)
    ui_heatmap!(ui, widget_id("gal_hm"), app.hm_st, app.hm_data; title = "2D Field", width = 240.0f0, height = 180.0f0, weight = 1.0f0)
    end_container!(ui)
    end_container!(ui)
    end_container!(ui)
    return nothing
end

function _gallery_tab_editor!(app::GalleryAppState, ui::UIContext)::Nothing
    th = ui.theme
    begin_panel!(ui, "Zero-Alloc EditHistory (Ctrl+Z / Ctrl+Y) & Code Search"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)
    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER, height = 34.0f0)
    ui_label!(ui, "Single-Line:"; size_px = th.font_sm, color = th.text_muted)
    ui_text_input!(ui, widget_id("gal_tb_s"), app.tb_single; weight = 1.0f0)
    ui_button!(ui, widget_id("gal_tb_u"), "Undo"; height = 30.0f0) && text_buffer_undo!(app.tb_single)
    ui_button!(ui, widget_id("gal_tb_r"), "Redo"; height = 30.0f0) && text_buffer_redo!(app.tb_single)
    end_container!(ui)

    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER, height = 34.0f0)
    ui_label!(ui, "Find in Code:"; size_px = th.font_sm, color = th.text_muted)
    ui_text_input!(ui, widget_id("gal_tb_f"), app.tb_find; width = 240.0f0)
    app.find_case = ui_checkbox!(ui, widget_id("gal_fcase"), "Match Case", app.find_case)
    if ui_button!(ui, widget_id("gal_fnext"), "Find Next"; height = 30.0f0)
        needle = text_buffer_string(app.tb_find)
        ok = code_buffer_find_next!(app.code_buf, needle; case_sensitive = app.find_case)
        app.status_msg = ok ? "Matched query in CodeBuffer" : "No match found"
    end
    ui_spacer!(ui; weight = 1.0f0)
    ui_button!(ui, widget_id("gal_cb_u"), "Code Undo"; height = 30.0f0) && code_buffer_undo!(app.code_buf)
    ui_button!(ui, widget_id("gal_cb_r"), "Code Redo"; height = 30.0f0) && code_buffer_redo!(app.code_buf)
    end_container!(ui)

    ui_code_editor!(ui, widget_id("gal_code"), app.code_buf; syntax = SYNTAX_JULIA, weight = 1.0f0)
    end_container!(ui)
    return nothing
end

@inline function _gal_pg_preset_theme(idx::Int32)::Theme
    idx == Int32(2) && return light_theme()
    idx == Int32(3) && return compact_theme()
    idx == Int32(4) && return high_contrast_theme()
    idx == Int32(5) && return starship_theme()
    return dark_theme()
end

@inline function _gal_pg_target_color(th::Theme, idx::Int32)::ColorRGBA
    idx == Int32(2) && return th.bg
    idx == Int32(3) && return th.surface
    idx == Int32(4) && return th.danger
    return th.accent
end

@inline function _gal_pg_apply_target_color(th::Theme, idx::Int32, col::ColorRGBA)::Theme
    idx == Int32(2) && return with_theme(th; bg = col)
    idx == Int32(3) && return with_theme(th; surface = col)
    idx == Int32(4) && return with_theme(th; danger = col)
    return with_theme(th; accent = col)
end

@inline function _gal_pg_elevation(idx::Int32)::ElevationLevel
    idx == Int32(1) && return ELEV_NONE
    idx == Int32(2) && return ELEV_SM
    idx == Int32(4) && return ELEV_LG
    return ELEV_MD
end

@inline function _gal_pg_set_cp_color!(cp::ColorPickerState, col::ColorRGBA)::Nothing
    h, s, v = rgba_to_hsv(col)
    cp.h = h
    cp.s = s
    cp.v = v
    cp.alpha = color_a(col)
    return nothing
end

function _gal_pg_sync_preset!(pg::ThemePlaygroundState, idx::Int32)::Nothing
    pg.preset_idx = idx
    th = _gal_pg_preset_theme(idx)
    pg.custom_theme = th
    pg.custom_tokens = theme_tokens(th)
    pg.ui_scale = 1.0f0
    pg.radius_sm = th.radius_sm
    pg.radius_md = th.radius_md
    pg.border_w = th.border_width
    _gal_pg_set_cp_color!(pg.cp_state, _gal_pg_target_color(th, pg.target_color_idx))
    return nothing
end

@inline function _gal_pg_effective_theme(pg::ThemePlaygroundState)::Theme
    base = with_theme(pg.custom_theme; radius_sm = pg.radius_sm, radius_md = pg.radius_md, border_width = pg.border_w)
    return scale_theme(base, pg.ui_scale)
end

@inline function _gal_pg_contrast_str(pg::ThemePlaygroundState, a::ColorRGBA, b::ColorRGBA)::String
    cr = wcag_contrast_ratio(a, b)
    idx = clamp(unsafe_trunc(Int, (cr - 1.0f0) * 10.0f0 + 0.5f0) + 1, 1, length(pg.cr_labels))
    return @inbounds pg.cr_labels[idx]
end

function _gallery_tab_playground!(app::GalleryAppState, ui::UIContext)::Nothing
    pg = app.playground
    begin_hstack!(ui; gap = 12.0f0, weight = 1.0f0)

    begin_panel!(ui, "Theme Controls"; width = 340.0f0, padding = Edges(10.0f0), gap = 6.0f0)
    begin_scroll!(ui, widget_id("gal_pg_scroll"); weight = 1.0f0, gap = 6.0f0, padding = Edges(4.0f0))
    new_preset = ui_segmented!(ui, widget_id("gal_pg_preset"), pg.preset_labels, pg.preset_idx; height = 28.0f0)
    if new_preset != pg.preset_idx
        _gal_pg_sync_preset!(pg, new_preset)
    end

    new_tgt = ui_segmented!(ui, widget_id("gal_pg_target"), pg.target_labels, pg.target_color_idx; height = 26.0f0)
    if new_tgt != pg.target_color_idx
        pg.target_color_idx = new_tgt
        _gal_pg_set_cp_color!(pg.cp_state, _gal_pg_target_color(pg.custom_theme, new_tgt))
    end

    begin_vstack!(ui; align = ALIGN_START, gap = 4.0f0)
    picked_col, cp_changed = ui_color_picker!(ui, widget_id("gal_pg_cp"), pg.cp_state)
    if cp_changed
        pg.custom_theme = _gal_pg_apply_target_color(pg.custom_theme, pg.target_color_idx, picked_col)
        pg.custom_tokens = theme_tokens(pg.custom_theme)
    end
    end_container!(ui)

    if ui_button!(ui, widget_id("gal_pg_seed"), "Derive from Accent"; variant = VARIANT_SUBTLE, icon = ICON_SLIDERS, height = 30.0f0)
        is_dark = pg.preset_idx != Int32(2)
        is_cmp = pg.preset_idx == Int32(3)
        pg.custom_theme = theme_from_seed(pg.custom_theme.accent; dark = is_dark, compact = is_cmp)
        pg.custom_tokens = theme_tokens(pg.custom_theme)
        pg.radius_sm = pg.custom_theme.radius_sm
        pg.radius_md = pg.custom_theme.radius_md
        pg.border_w = pg.custom_theme.border_width
        _gal_pg_set_cp_color!(pg.cp_state, _gal_pg_target_color(pg.custom_theme, pg.target_color_idx))
    end

    pg.ui_scale = ui_slider!(ui, widget_id("gal_pg_scale"), "UI Scale", pg.ui_scale, 0.75f0, 1.5f0)
    pg.radius_sm = ui_slider!(ui, widget_id("gal_pg_rsm"), "Radius SM", pg.radius_sm, 0.0f0, 16.0f0)
    pg.radius_md = ui_slider!(ui, widget_id("gal_pg_rmd"), "Radius MD", pg.radius_md, 0.0f0, 24.0f0)
    pg.border_w = ui_slider!(ui, widget_id("gal_pg_bw"), "Border W", pg.border_w, 0.5f0, 4.0f0)
    pg.glass_blur = ui_slider!(ui, widget_id("gal_pg_blur"), "Glass Blur", pg.glass_blur, 2.0f0, 24.0f0)

    ui_label!(ui, "Elevation Level"; size_px = ui.theme.font_sm, color = ui.theme.text_muted)
    pg.shadow_idx = ui_segmented!(ui, widget_id("gal_pg_elev"), pg.elev_labels, pg.shadow_idx; height = 26.0f0)

    preview_th = _gal_pg_effective_theme(pg)
    preview_tk = pg.custom_tokens
    ui_separator!(ui; label = "WCAG Contrast")
    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER)
    ui_label!(ui, "Text/Surf:"; size_px = ui.theme.font_sm, color = ui.theme.text_muted)
    ui_badge!(ui, _gal_pg_contrast_str(pg, preview_th.text, preview_th.surface);
              variant = wcag_contrast_ratio(preview_th.text, preview_th.surface) >= 4.5f0 ? VARIANT_SUBTLE : VARIANT_DESTRUCTIVE)
    ui_label!(ui, "OnAccent:"; size_px = ui.theme.font_sm, color = ui.theme.text_muted)
    ui_badge!(ui, _gal_pg_contrast_str(pg, preview_tk.on_accent, preview_th.accent);
              variant = wcag_contrast_ratio(preview_tk.on_accent, preview_th.accent) >= 4.5f0 ? VARIANT_SUBTLE : VARIANT_DESTRUCTIVE)
    end_container!(ui)

    begin_hstack!(ui; gap = 8.0f0)
    if ui_button!(ui, widget_id("gal_pg_save"), "Save INI"; icon = ICON_SAVE, height = 30.0f0, weight = 1.0f0)
        p = joinpath(platform_temp_dir(), "strata_gallery_playground_theme.ini")
        ok = save_theme_ini(p, preview_th, preview_tk)
        push_toast!(app.toasts, ok ? "Saved playground INI" : "Save failed"; severity = ok ? TOAST_SUCCESS : TOAST_ERROR)
    end
    if ui_button!(ui, widget_id("gal_pg_reset"), "Reset"; variant = VARIANT_OUTLINE, icon = ICON_RESET, height = 30.0f0, weight = 1.0f0)
        _gal_pg_sync_preset!(pg, Int32(1))
        pg.shadow_idx = Int32(3)
        pg.glass_blur = 10.0f0
    end
    end_container!(ui)
    end_scroll!(ui)
    end_container!(ui)

    push_theme!(ui, preview_th, preview_tk)
    begin_panel!(ui, "Live Preview Canvas"; weight = 1.0f0, padding = Edges(12.0f0), gap = 10.0f0)
    begin_scroll!(ui, widget_id("gal_pg_prev_scroll"); weight = 1.0f0, gap = 10.0f0, padding = Edges(4.0f0))

    ui_separator!(ui; label = "Button Variants x Sizes")
    for (vi, v) in ((1, VARIANT_PRIMARY), (2, VARIANT_SECONDARY), (3, VARIANT_OUTLINE),
                    (4, VARIANT_GHOST), (5, VARIANT_DESTRUCTIVE), (6, VARIANT_SUBTLE))
        lbl = @inbounds pg.variant_labels[vi]
        begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER)
        ui_label!(ui, lbl; size_px = preview_th.font_sm, color = preview_th.text_muted, weight = 0.0f0)
        ui_button!(ui, widget_id("gal_pg_bsm", widget_id(Int32(vi))), lbl; variant = v, size = SIZE_SM)
        ui_button!(ui, widget_id("gal_pg_bmd", widget_id(Int32(vi))), lbl; variant = v, size = SIZE_MD)
        ui_button!(ui, widget_id("gal_pg_blg", widget_id(Int32(vi))), lbl; variant = v, size = SIZE_LG)
        end_container!(ui)
    end

    begin_disabled!(ui, true)
    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER)
    ui_label!(ui, "Disabled"; size_px = preview_th.font_sm, color = preview_th.text_muted)
    ui_button!(ui, widget_id("gal_pg_dis1"), "Primary"; variant = VARIANT_PRIMARY, size = SIZE_SM)
    ui_button!(ui, widget_id("gal_pg_dis2"), "Outline"; variant = VARIANT_OUTLINE, size = SIZE_SM)
    ui_button!(ui, widget_id("gal_pg_dis3"), "Danger"; variant = VARIANT_DESTRUCTIVE, size = SIZE_SM)
    end_container!(ui)
    end_disabled!(ui)

    ui_separator!(ui; label = "Surfaces & Glass")
    begin_hstack!(ui; gap = 12.0f0, height = 108.0f0)
    begin_panel!(ui, "Solid Card"; weight = 1.0f0, padding = Edges(8.0f0), gap = 4.0f0)
    ui_label!(ui, "Standard surface fill"; size_px = preview_th.font_sm, color = preview_th.text_muted)
    end_container!(ui)

    ui_canvas!(ui, widget_id("gal_pg_elev_card"); width = 160.0f0, height = 104.0f0, weight = 1.0f0)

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
    pg.preview_toggle = ui_toggle!(ui, widget_id("gal_pg_tog"), "Toggle", pg.preview_toggle)
    pg.preview_check = ui_checkbox!(ui, widget_id("gal_pg_chk"), "Check", pg.preview_check)
    pg.preview_seg = ui_segmented!(ui, widget_id("gal_pg_pseg"), pg.preview_seg_opts, pg.preview_seg; height = 28.0f0)
    if ui_button!(ui, widget_id("gal_pg_toast"), "Trigger Toast"; variant = VARIANT_SUBTLE, size = SIZE_SM)
        push_toast!(app.toasts, "Gallery playground toast"; severity = TOAST_INFO)
    end
    end_container!(ui)

    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER)
    pg.preview_slider = ui_slider!(ui, widget_id("gal_pg_psld"), "Level", pg.preview_slider, 0.0f0, 1.0f0; weight = 1.0f0)
    pg.preview_level = ui_transition!(ui, pg.preview_level, pg.preview_slider, 0.18f0, EASE_OUT_CUBIC)
    ui_progress!(ui, pg.preview_level.value; height = 16.0f0, weight = 1.0f0)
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
            clk, cls = ui_chip!(ui, widget_id("gal_pg_chip", widget_id(Int32(ci))),
                                (@inbounds pg.chip_labels[ci]);
                                selected = (@inbounds pg.chip_selected[ci]),
                                closable = (ci > 1), icon = ic)
            clk && (@inbounds pg.chip_selected[ci] = !pg.chip_selected[ci])
            cls && (@inbounds pg.chip_visible[ci] = false)
        else
            any_closed = true
        end
    end
    if any_closed && ui_button!(ui, widget_id("gal_pg_chip_rst"), "Reset Chips"; variant = VARIANT_GHOST, size = SIZE_XS)
        for ci in 1:4
            @inbounds pg.chip_visible[ci] = true
        end
    end
    end_wrap!(ui)

    begin_hstack!(ui; gap = 14.0f0, align = ALIGN_START)
    begin_button_group!(ui; id = widget_id("gal_pg_bgrp_h"))
    for bi in 1:3
        v = pg.bgrp_h_active == Int32(bi) ? VARIANT_PRIMARY : VARIANT_SECONDARY
        if ui_button!(ui, widget_id("gal_pg_bgh", widget_id(Int32(bi))), (@inbounds pg.bgrp_h_labels[bi]); variant = v, size = SIZE_SM)
            pg.bgrp_h_active = Int32(bi)
        end
    end
    end_button_group!(ui)

    begin_button_group!(ui; vertical = true, id = widget_id("gal_pg_bgrp_v"))
    for bi in 1:3
        v = pg.bgrp_v_active == Int32(bi) ? VARIANT_PRIMARY : VARIANT_SECONDARY
        if ui_button!(ui, widget_id("gal_pg_bgv", widget_id(Int32(bi))), (@inbounds pg.bgrp_v_labels[bi]); variant = v, size = SIZE_XS)
            pg.bgrp_v_active = Int32(bi)
        end
    end
    end_button_group!(ui)
    end_container!(ui)

    begin_hstack!(ui; gap = 12.0f0)
    begin_card!(ui; elevation = _gal_pg_elevation(pg.shadow_idx), variant = VARIANT_SECONDARY, weight = 1.0f0, id = widget_id("gal_pg_card_elev"))
    ui_label!(ui, "Elevated Card"; size_px = preview_th.font_md, color = preview_th.text, bold = true)
    ui_label!(ui, "radius_lg + DropShadow"; size_px = preview_th.font_sm, color = preview_th.text_muted)
    end_card!(ui)
    begin_card!(ui; variant = VARIANT_OUTLINE, weight = 1.0f0, id = widget_id("gal_pg_card_out"))
    ui_label!(ui, "Outline Card"; size_px = preview_th.font_md, color = preview_th.text, bold = true)
    ui_label!(ui, "Border only, no shadow"; size_px = preview_th.font_sm, color = preview_th.text_muted)
    end_card!(ui)
    begin_card!(ui; elevation = _gal_pg_elevation(pg.shadow_idx), variant = VARIANT_GLASS, weight = 1.0f0, id = widget_id("gal_pg_card_glass"))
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

function _gal_draw_playground_elev_card!(list::DrawList, app::GalleryAppState, ui::UIContext, r::Rect)::Nothing
    pg = app.playground
    th = _gal_pg_effective_theme(pg)
    tk = pg.custom_tokens
    elev = _gal_pg_elevation(pg.shadow_idx)
    paint = PanelPaint(th; tokens = tk, elevation = elev)
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, th.radius_md), paint)
    title_y = text_baseline_at_center(ui.atlas, r.y + 23f0, th.font_md; bold = true)
    draw_sdf_text!(list, ui.atlas, r.x + 12.0f0, text_top_at_baseline(ui.atlas, title_y, th.font_md),
                   "Elevated Card", th.font_md, th.text; bold = true, tracking = 0.35f0)
    draw_sdf_text!(list, ui.atlas, r.x + 12.0f0, r.y + 38.0f0, "Gradient + inset", th.font_sm, th.text_muted)
    if r.w >= 96f0 && r.h >= 92f0
        path = pg.emblem
        cx, cy = r.x + r.w * .5f0, r.y + r.h - 19f0
        move_to!(path, Vec2(cx - 32f0, cy + 4f0))
        cubic_to!(path, Vec2(cx - 8f0, cy - 18f0), Vec2(cx + 12f0, cy + 16f0), Vec2(cx + 32f0, cy - 4f0))
        draw_path!(list, path, Stroke(th.accent, 2f0))
        move_to!(path, Vec2(cx + 32f0, cy - 4f0))
        line_to!(path, Vec2(cx + 21f0, cy - 3f0))
        line_to!(path, Vec2(cx + 26f0, cy + 4f0))
        close_path!(path)
        draw_path!(list, path, Fill(th.text))
    end
    return nothing
end

function _gallery_overlays!(app::GalleryAppState, ui::UIContext)::Nothing
    th = ui.theme
    anchor = widget_rect(ui, widget_id("gal_pop_btn"))
    app.pop_open = begin_popover!(ui, widget_id("gal_popover"), anchor, app.pop_open; width = 250.0f0, height = 128.0f0)
    if app.pop_open
        ui_label!(ui, "Floating Z_POPUP Popover"; size_px = th.font_sm, color = th.text, bold = true)
        ui_separator!(ui)
        ui_text_wrapped!(ui, "Click outside or press Esc to dismiss."; width = 224.0f0)
        if ui_button!(ui, widget_id("gal_pop_close"), "Close"; height = 28.0f0)
            app.pop_open = false
        end
        end_popover!(ui)
    end

    if app.show_about
        dismiss = begin_modal!(ui, widget_id("gal_about_modal"), "Strata Widget Gallery"; width = 440.0f0, height = 210.0f0)
        ui_text_wrapped!(ui, "Showcasing Milestone 11 desktop polish: OS cursors, disabled scopes, animations, shadows, themes, desktop widgets, Plot v4, EditHistory undo/redo, 2D scroll, and resizable tables."; width = 400.0f0)
        ui_spacer!(ui; weight = 1.0f0)
        close_btn = ui_button!(ui, widget_id("gal_about_ok"), "Close"; height = 32.0f0)
        end_modal!(ui)
        (dismiss || close_btn) && (app.show_about = false)
    end

    dlg_res = ui_confirm_dialog!(ui, widget_id("gal_confirm_dlg"), app.show_confirm,
                                 "Confirm Action", "Milestone 12 modal dialog with Esc/Return shortcuts."; danger = false)
    if dlg_res != Int32(0)
        app.show_confirm = false
        push_toast!(app.toasts, dlg_res > Int32(0) ? "Confirmed!" : "Cancelled"; severity = dlg_res > Int32(0) ? TOAST_SUCCESS : TOAST_INFO)
    end

    step_toasts!(app.toasts, 0.016f0)
    ui_toasts!(ui, app.toasts)
    return nothing
end

function _gallery_apply_headless_menu_smoke!(app::GalleryAppState, ui::UIContext, metrics::AppMetrics)::Nothing
    app.headless_menu_smoke || return nothing
    q = ui.overlays
    ch = q.bar_chain
    fc = metrics.frame_count
    if fc < Int64(6)
        q.menu_bar_open_id = Strata._scoped_id(ui, widget_id("gal_m_file"))
        @inbounds ch.open_sub_ids[1] = Strata._scoped_id(ui, widget_id("gal_sub_recent"))
        ch.sub_opened_by_kb = true
    elseif fc < Int64(12)
        q.menu_bar_open_id = Strata._scoped_id(ui, widget_id("gal_m_view"))
        Strata._menu_clear_submenus!(ch)
    elseif fc == Int64(12)
        q.menu_bar_open_id = WIDGET_ID_NONE
        Strata._menu_clear_submenus!(ch)
    end
    return nothing
end

function build_gallery_frame!(list::DrawList, app::GalleryAppState, ui::UIContext,
                              w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    reset!(list)
    demo_theme!(ui, _gallery_base_theme(app.theme_idx), w, h, app.ui_scale)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    _gallery_apply_headless_menu_smoke!(app, ui, metrics)

    begin_vstack!(ui; gap = 0.0f0, padding = Edges(0.0f0), weight = 1.0f0)
    _gallery_menu_bar!(app, ui, metrics)

    begin_vstack!(ui; gap = 8.0f0, padding = Edges(10.0f0), weight = 1.0f0)
    _gallery_header!(app, ui)
    app.active_tab = ui_tab_bar!(ui, widget_id("gal_tabs"), app.active_tab, app.tab_labels; height = 32.0f0)

    if app.active_tab == Int32(1)
        _gallery_tab_controls!(app, ui)
    elseif app.active_tab == Int32(2)
        _gallery_tab_plots!(app, ui)
    elseif app.active_tab == Int32(3)
        _gallery_tab_data!(app, ui)
    elseif app.active_tab == Int32(4)
        _gallery_tab_editor!(app, ui)
    else
        _gallery_tab_playground!(app, ui)
    end
    end_container!(ui)

    begin_status_bar!(ui)
    ui_status_item!(ui, _gallery_cursor_label(ui_cursor(ui)); mono = true)
    ui_status_item!(ui, app.status_msg; weight = 1.0f0)
    end_status_bar!(ui)
    end_container!(ui)

    _gallery_overlays!(app, ui)
    end_base!(ui, list)
    if app.active_tab == Int32(5)
        cr, _ = begin_canvas!(ui, list, widget_id("gal_pg_elev_card"))
        cr.w > 0.0f0 && cr.h > 0.0f0 && _gal_draw_playground_elev_card!(list, app, ui, cr)
        end_canvas!(ui, list)
    end
    end_overlays!(ui, list)
    return nothing
end
