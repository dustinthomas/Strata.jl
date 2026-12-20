include("../demo_theme.jl")

# Strata RGA Spectrum Analyzer & Leak-Check Workspace
# Upgraded for Milestone 2 (M2-S5):
#   - Core ui_plot! (Log10/Linear Y, wheel/box zoom, right-drag / Shift+drag pan, double-click reset, hover)
#   - M2-S2 native file/folder picker (native_open_file / native_open_folder) & SDL_DROPFILE drag-and-drop
#   - M2-S4 Z_MODAL Help shortcuts dialog (begin_modal!/end_modal!) & LogBuffer activity log (ui_text_area!)
#   - 0 B/frame steady-state rendering across CPU, Tiled CPU, and OpenGL 3.3 Core

using Strata
using Strata: NODE_RECT

include("rga_core.jl")
include("rga_plot.jl")

function _rga_default_dir()::String
    p1 = normpath(joinpath(@__DIR__, "..", "..", "..", "engineering-tool-suite", "data", "examples", "rga"))
    isdir(p1) && return p1
    p2 = normpath(joinpath(@__DIR__, "..", "..", "data", "examples", "rga"))
    isdir(p2) && return p2
    return pwd()
end

mutable struct RGAAppState
    dir_buf::TextBuffer
    dir_focused::Bool
    any_focused::Bool
    available_files::Vector{RGAFileEntry}
    available_names::Vector{String}
    selected_file_idx::Int32
    loaded_series::Vector{RGASeries}
    loaded_names::Vector{String}
    active_series_idx::Int32
    color_counter::Int
    leak_only::Bool
    log_y::Bool
    light_mode::Bool
    show_peaks_table::Bool
    show_ratios_table::Bool
    show_ratio_gauge::Bool
    show_vacuum_gauge::Bool
    show_log::Bool
    show_help_modal::Bool
    plot_state::PlotState
    series_views::Vector{PlotSeriesView}
    plot_markers::Vector{PlotMarker}
    plot_config::PlotConfig
    gauge_ticks::Vector{Float64}
    log_buf::LogBuffer
    plot_title::String
    status_msg::String
    error_msg::String
    empty_metrics::RGAMetrics
    peaks_cols::Vector{TableColumn}
    peaks_table_state::TableState
    peaks_rows::Vector{Vector{String}}
    peaks_order::Vector{Int}
    cached_peaks_idx::Int32
    cached_peaks_n::Int
    ratios_cols::Vector{TableColumn}
    ratios_table_state::TableState
    ratios_rows::Vector{Vector{String}}
    ratios_order::Vector{Int}
    cached_ratios_idx::Int32
    cached_ratios_n::Int
    default_metrics::AppMetrics
end

function _set_text_buffer!(tb::TextBuffer, s::String)::Nothing
    n = ncodeunits(s)
    if n > length(tb.bytes)
        resize!(tb.bytes, max(n, length(tb.bytes) * 2))
    end
    @inbounds for i in 1:n
        tb.bytes[i] = codeunit(s, i)
    end
    tb.len = Int32(n)
    tb.cursor = Int32(n)
    tb.sel_anchor = Int32(-1)
    return nothing
end

function _rga_sync_plot_views!(app::RGAAppState)::Nothing
    empty!(app.series_views)
    color_by_series = length(app.loaded_series) > 1
    @inbounds for i in 1:length(app.loaded_series)
        s = app.loaded_series[i]
        fill_rga_bar_colors!(s, color_by_series)
        xs = app.leak_only ? s.leak_masses : s.masses
        ys = app.leak_only ? s.leak_y_display : s.y_display
        cols = app.leak_only ? s.leak_bar_colors : s.bar_colors
        push!(app.series_views, PlotSeriesView(xs, ys, s.color; fillto = s.fillto, label = s.name, colors = cols))
    end
    def_dom = PlotDomain(app.leak_only ? 25.0 : -1.0, app.leak_only ? 45.0 : 51.0,
                         app.log_y ? 1e-15 : 0.0, 1e-9)
    app.plot_config = PlotConfig(
        title = app.plot_title,
        x_label = "Mass [amu]",
        y_label = app.log_y ? "I [A] log" : "I [A]",
        kind = PLOT_BAR,
        log_y = app.log_y,
        show_grid = true,
        show_hover = true,
        show_legend = true,
        auto_bounds = true,
        default_domain = def_dom,
        x_ticks_target = Int32(8),
        y_ticks_target = Int32(6),
        markers = app.plot_markers
    )
    return nothing
end

function RGAAppState(init_dir::String = _rga_default_dir())
    views = PlotSeriesView[]
    sizehint!(views, 16)
    markers = PlotMarker[
        PlotMarker(0x00, 28.0; color = rgba(96, 165, 250, 140), label = "N2"),
        PlotMarker(0x00, 32.0; color = rgba(248, 113, 113, 140), label = "O2"),
        PlotMarker(0x00, 40.0; color = rgba(250, 204, 21, 140), label = "Ar"),
    ]
    cfg = PlotConfig(
        title = "RGA spectrum - select a file",
        x_label = "Mass [amu]",
        y_label = "I [A] log",
        kind = PLOT_BAR,
        log_y = true,
        show_legend = true,
        default_domain = PlotDomain(-1.0, 51.0, 1e-15, 1e-9),
        markers = markers
    )
    em = empty_rga_metrics()
    np = length(em.peaks)
    nr = length(em.ratios)
    pcols = TableColumn[
        TableColumn("AMU"; width = 44.0f0, align = ALIGN_END, mono = true),
        TableColumn("Gas"; width = 62.0f0, weight = 1.0f0, align = ALIGN_START),
        TableColumn("Current"; width = 94.0f0, align = ALIGN_END, mono = true),
    ]
    rcols = TableColumn[
        TableColumn("Ratio"; width = 80.0f0, weight = 1.0f0, align = ALIGN_START),
        TableColumn("Meas"; width = 64.0f0, align = ALIGN_END, mono = true),
        TableColumn("Air"; width = 56.0f0, align = ALIGN_END, mono = true),
    ]
    prows = [String["", "", ""] for _ in 1:np]
    rrows = [String["", "", ""] for _ in 1:nr]
    app = RGAAppState(
        TextBuffer(init_dir; capacity = 512), false, false,
        RGAFileEntry[], String[], Int32(0),
        RGASeries[], String[], Int32(0), 0,
        false, true, false, true, true, true, true, true, false,
        PlotState(PlotDomain(-1.0, 51.0, 1e-15, 1e-9)),
        views, markers, cfg, Float64[], LogBuffer(128),
        "RGA spectrum - select a file",
        "Ready", "", em,
        pcols, TableState(), prows, collect(1:np), Int32(-1), -1,
        rcols, TableState(), rrows, collect(1:nr), Int32(-1), -1,
        AppMetrics()
    )
    push_log_line!(app.log_buf, "Initialized RGA Workspace")
    rga_scan_dir!(app, init_dir)
    if !isempty(app.available_files)
        t1 = findfirst(e -> e.name == "Test1.asc", app.available_files)
        idx = t1 === nothing ? 1 : t1
        app.selected_file_idx = Int32(idx)
        rga_add_file!(app, app.available_files[idx].path)
    end
    return app
end

function _rga_sync_title!(app::RGAAppState)::Nothing
    n = length(app.loaded_series)
    if n == 0
        app.plot_title = "RGA spectrum - select a file"
        app.active_series_idx = Int32(0)
    elseif n == 1
        s = app.loaded_series[1]
        app.plot_title = isempty(s.start_time) ? s.name : (s.name * "  |  " * s.start_time)
        app.active_series_idx = Int32(1)
    else
        app.plot_title = "RGA spectrum - " * string(n) * " series overlaid"
        app.active_series_idx = clamp(app.active_series_idx, Int32(1), Int32(n))
    end
    resize!(app.loaded_names, n)
    @inbounds for i in 1:n
        app.loaded_names[i] = app.loaded_series[i].name
    end
    _rga_sync_plot_views!(app)
    return nothing
end

function rga_scan_dir!(app::RGAAppState, dir::String)::Nothing
    d = strip(dir)
    if isempty(d) || !isdir(d)
        app.error_msg = "Folder not found: " * d
        app.status_msg = "Scan failed"
        push_log_line!(app.log_buf, "Scan failed: " * d)
        return nothing
    end
    app.available_files = discover_asc_files(String(d))
    n = length(app.available_files)
    resize!(app.available_names, n)
    @inbounds for i in 1:n
        app.available_names[i] = app.available_files[i].name
    end
    app.selected_file_idx = n > 0 ? Int32(1) : Int32(0)
    app.error_msg = ""
    app.status_msg = "Found " * string(n) * " .asc/.acs file(s)"
    push_log_line!(app.log_buf, "Scanned folder: " * string(n) * " file(s)")
    return nothing
end

function rga_add_file!(app::RGAAppState, path::String)::Bool
    isempty(path) && return false
    ab = abspath(path)
    for s in app.loaded_series
        if s.path == ab
            app.status_msg = s.base_name * " is already loaded."
            return false
        end
    end
    added = make_series_from_file(ab; log_y = app.log_y, color_start = app.color_counter + 1)
    if isempty(added)
        app.error_msg = "No valid RGA scans in " * basename(ab)
        app.status_msg = "Load failed"
        push_log_line!(app.log_buf, "Load failed: " * basename(ab))
        return false
    end
    app.color_counter += length(added)
    append!(app.loaded_series, added)
    app.active_series_idx = Int32(length(app.loaded_series))
    _rga_sync_title!(app)
    app.error_msg = ""
    app.status_msg = "Added " * basename(ab) * " (" * string(length(added)) * " scan(s))"
    push_log_line!(app.log_buf, "Loaded " * basename(ab))
    return true
end

function rga_remove_by_path!(app::RGAAppState, path::String)::Nothing
    isempty(path) && return nothing
    ab = abspath(path)
    before = length(app.loaded_series)
    filter!(s -> s.path != ab, app.loaded_series)
    _rga_sync_title!(app)
    app.status_msg = length(app.loaded_series) < before ? ("Removed " * basename(ab)) : "File not loaded"
    length(app.loaded_series) < before && push_log_line!(app.log_buf, "Removed " * basename(ab))
    return nothing
end

function rga_remove_at!(app::RGAAppState, idx::Int)::Nothing
    (idx < 1 || idx > length(app.loaded_series)) && return nothing
    nm = app.loaded_series[idx].name
    deleteat!(app.loaded_series, idx)
    _rga_sync_title!(app)
    app.status_msg = "Removed " * nm
    push_log_line!(app.log_buf, "Removed " * nm)
    return nothing
end

function rga_clear_all!(app::RGAAppState)::Nothing
    empty!(app.loaded_series)
    app.color_counter = 0
    app.error_msg = ""
    _rga_sync_title!(app)
    reset_plot_zoom!(app.plot_state)
    app.status_msg = "Cleared all series"
    push_log_line!(app.log_buf, "Cleared all series")
    return nothing
end

function _rga_recompute_all_display!(app::RGAAppState)::Nothing
    for s in app.loaded_series
        recompute_display!(s, app.log_y)
    end
    _rga_sync_plot_views!(app)
    reset_plot_zoom!(app.plot_state)
    return nothing
end

@inline function _active_metrics(app::RGAAppState)::RGAMetrics
    idx = Int(app.active_series_idx)
    if idx >= 1 && idx <= length(app.loaded_series)
        return @inbounds app.loaded_series[idx].metrics
    end
    return app.empty_metrics
end

function _rga_reserve_rect!(ui::UIContext, id::WidgetID; width::Float32 = 0.0f0,
                            height::Float32 = 0.0f0, weight::Float32 = 0.0f0)::Nothing
    push_node!(ui.layout, Strata._make_node(
        NODE_RECT; id = id, min_w = width, min_h = height,
        fixed_w = width, fixed_h = height, weight = weight,
        color_bg = ColorRGBA(0x00000000)
    ))
    return nothing
end

# ---------------------------------------------------------------------------
# Sidebar & Workspace UI (0 B/frame steady state)
# ---------------------------------------------------------------------------

function _rga_insertion_sort!(order::Vector{Int}, keys, asc::Bool)::Nothing
    n = length(order)
    @inbounds for i in 2:n
        idx = order[i]
        k = keys[idx]
        j = i - 1
        while j >= 1
            kj = keys[order[j]]
            swap = asc ? isless(k, kj) : isless(kj, k)
            swap || break
            order[j + 1] = order[j]
            j -= 1
        end
        order[j + 1] = idx
    end
    return nothing
end

function _sync_rga_peak_rows!(app::RGAAppState, m::RGAMetrics)::Nothing
    n = length(m.peaks)
    if length(app.peaks_order) != n
        resize!(app.peaks_order, n)
    end
    @inbounds for i in 1:n; app.peaks_order[i] = i; end
    sc = Int(app.peaks_table_state.sort_col)
    asc = app.peaks_table_state.sort_asc
    if sc == 1
        _rga_insertion_sort!(app.peaks_order, [p.amu for p in m.peaks], asc)
    elseif sc == 2
        _rga_insertion_sort!(app.peaks_order, [p.gas for p in m.peaks], asc)
    elseif sc == 3
        _rga_insertion_sort!(app.peaks_order, [p.current for p in m.peaks], asc)
    end
    @inbounds for r in 1:n
        pk = m.peaks[app.peaks_order[r]]
        row = app.peaks_rows[r]
        row[1] = pk.amu_str
        row[2] = pk.gas
        row[3] = pk.formatted
    end
    app.cached_peaks_idx = app.active_series_idx
    app.cached_peaks_n = length(app.loaded_series)
    return nothing
end

function _sync_rga_ratio_rows!(app::RGAAppState, m::RGAMetrics)::Nothing
    n = length(m.ratios)
    if length(app.ratios_order) != n
        resize!(app.ratios_order, n)
    end
    @inbounds for i in 1:n; app.ratios_order[i] = i; end
    sc = Int(app.ratios_table_state.sort_col)
    asc = app.ratios_table_state.sort_asc
    if sc == 1
        _rga_insertion_sort!(app.ratios_order, [r.name for r in m.ratios], asc)
    elseif sc == 2
        _rga_insertion_sort!(app.ratios_order, [r.meas for r in m.ratios], asc)
    elseif sc == 3
        _rga_insertion_sort!(app.ratios_order, [r.air for r in m.ratios], asc)
    end
    @inbounds for r in 1:n
        rt = m.ratios[app.ratios_order[r]]
        row = app.ratios_rows[r]
        row[1] = rt.name
        row[2] = rt.meas_str
        row[3] = rt.air_str
    end
    app.cached_ratios_idx = app.active_series_idx
    app.cached_ratios_n = length(app.loaded_series)
    return nothing
end

function _render_rga_tables!(app::RGAAppState, ui::UIContext, m::RGAMetrics)::Nothing
    th = ui.theme
    n_ser = length(app.loaded_series)
    if app.show_peaks_table
        if app.cached_peaks_idx != app.active_series_idx || app.cached_peaks_n != n_ser || app.peaks_table_state.sort_changed
            _sync_rga_peak_rows!(app, m)
        end
        ui_label!(ui, "ATM peaks (Faraday)"; size_px = 13.0f0, color = th.accent_hover)
        np = length(app.peaks_rows)
        vis_p = begin_table!(ui, widget_id("rga_peaks_tbl"), app.peaks_table_state, app.peaks_cols, np;
                             row_h = 22.0f0, header_h = 26.0f0, height = 148.0f0, weight = 0.0f0)
        @inbounds for r in vis_p
            table_row!(ui, widget_id("rga_peaks_tbl"), app.peaks_table_state, r, app.peaks_rows[r], app.peaks_cols;
                       row_h = 22.0f0, font_size = 12.0f0)
        end
        end_table!(ui, np, vis_p; row_h = 22.0f0)
    end
    if app.show_ratios_table
        if app.cached_ratios_idx != app.active_series_idx || app.cached_ratios_n != n_ser || app.ratios_table_state.sort_changed
            _sync_rga_ratio_rows!(app, m)
        end
        ui_label!(ui, "Ratios (meas vs air)"; size_px = 13.0f0, color = th.accent_hover)
        nr = length(app.ratios_rows)
        vis_r = begin_table!(ui, widget_id("rga_ratios_tbl"), app.ratios_table_state, app.ratios_cols, nr;
                             row_h = 22.0f0, header_h = 26.0f0, height = 114.0f0, weight = 0.0f0)
        @inbounds for r in vis_r
            table_row!(ui, widget_id("rga_ratios_tbl"), app.ratios_table_state, r, app.ratios_rows[r], app.ratios_cols;
                       row_h = 22.0f0, font_size = 12.0f0)
        end
        end_table!(ui, nr, vis_r; row_h = 22.0f0)
    end
    return nothing
end

function _render_rga_sidebar!(app::RGAAppState, ui::UIContext)::Nothing
    th = ui.theme
    m = _active_metrics(app)
    begin_panel!(ui, "RGA Controls"; weight = 1.0f0, padding = Edges(10.0f0), gap = 6.0f0)
    begin_scroll!(ui, widget_id("rga_sidebar_scroll"); weight = 1.0f0, gap = 6.0f0)

    if !isempty(app.error_msg)
        ui_label!(ui, app.error_msg; size_px = 12.0f0, color = th.danger)
    end

    ui_label!(ui, "Scan Folder (.asc / .acs)"; size_px = 12.0f0, color = th.text_muted)
    begin_hstack!(ui; gap = 6.0f0)
    dir_id = widget_id("rga_dir_input")
    ui_text_input!(ui, dir_id, app.dir_buf; placeholder = "Folder path...", width = 130.0f0, height = 32.0f0, weight = 1.0f0)
    app.dir_focused = is_focused(ui, dir_id)
    if ui_button!(ui, widget_id("btn_scan"), "Scan"; min_w = 54.0f0, height = 32.0f0)
        rga_scan_dir!(app, text_buffer_string(app.dir_buf))
    end
    end_container!(ui)

    begin_hstack!(ui; gap = 6.0f0)
    if ui_button!(ui, widget_id("btn_open_file"), "Open File..."; min_w = 90.0f0, height = 28.0f0, weight = 1.0f0,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        sel = native_open_file(; title = "Open RGA Scan", start_dir = text_buffer_string(app.dir_buf), filter_ext = "asc")
        !isempty(sel) && rga_add_file!(app, sel)
    end
    if ui_button!(ui, widget_id("btn_open_dir"), "Folder..."; min_w = 80.0f0, height = 28.0f0, weight = 1.0f0,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        sel = native_open_folder(; title = "Select RGA Folder", start_dir = text_buffer_string(app.dir_buf))
        if !isempty(sel)
            _set_text_buffer!(app.dir_buf, sel)
            rga_scan_dir!(app, sel)
        end
    end
    end_container!(ui)

    if !isempty(app.available_names)
        app.selected_file_idx = ui_dropdown!(ui, widget_id("dd_files"), app.selected_file_idx, app.available_names; width = 200.0f0, height = 32.0f0)
    else
        ui_label!(ui, "(no .asc files)"; size_px = 12.0f0, color = th.text_muted)
    end

    begin_hstack!(ui; gap = 6.0f0)
    if ui_button!(ui, widget_id("btn_add"), "Add"; min_w = 60.0f0, height = 30.0f0, weight = 1.0f0)
        idx = Int(app.selected_file_idx)
        if idx >= 1 && idx <= length(app.available_files)
            rga_add_file!(app, app.available_files[idx].path)
        end
    end
    if ui_button!(ui, widget_id("btn_rem"), "Remove"; min_w = 72.0f0, height = 30.0f0, weight = 1.0f0,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        idx = Int(app.selected_file_idx)
        if idx >= 1 && idx <= length(app.available_files)
            rga_remove_by_path!(app, app.available_files[idx].path)
        end
    end
    if ui_button!(ui, widget_id("btn_clr"), "Clear"; min_w = 56.0f0, height = 30.0f0, weight = 1.0f0,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        rga_clear_all!(app)
    end
    end_container!(ui)

    # Loaded series chips
    ui_label!(ui, "Loaded Series:"; size_px = 12.0f0, color = th.text_muted)
    remove_idx = 0
    for i in 1:length(app.loaded_series)
        s = @inbounds app.loaded_series[i]
        push_id!(ui, i)
        begin_hstack!(ui; gap = 6.0f0, align = ALIGN_CENTER, height = 24.0f0)
        ui_rect!(ui, s.color; radius = 3.0f0, width = 10.0f0, height = 10.0f0)
        ui_label!(ui, s.name; size_px = 13.0f0, color = th.text, weight = 1.0f0)
        if ui_button!(ui, widget_id("chip_x"), "x"; min_w = 24.0f0, height = 22.0f0,
                      bg = th.surface_alt, bg_hover = th.danger, bg_active = th.danger)
            remove_idx = i
        end
        end_container!(ui)
        pop_id!(ui)
    end
    remove_idx > 0 && rga_remove_at!(app, remove_idx)

    # Display toggles
    ui_label!(ui, "Display"; size_px = 12.0f0, color = th.text_muted)
    new_leak = ui_toggle!(ui, widget_id("tog_leak"), "Leak only (28/32/40)", app.leak_only; height = 24.0f0)
    if new_leak != app.leak_only
        app.leak_only = new_leak
        _rga_sync_plot_views!(app)
        reset_plot_zoom!(app.plot_state)
    end
    new_logy = ui_toggle!(ui, widget_id("tog_logy"), "Log10 Y scale", app.log_y; height = 24.0f0)
    if new_logy != app.log_y
        app.log_y = new_logy
        _rga_recompute_all_display!(app)
    end

    # Active leak check series
    ui_label!(ui, "Leak check series"; size_px = 12.0f0, color = th.text_muted)
    if !isempty(app.loaded_names)
        app.active_series_idx = ui_dropdown!(ui, widget_id("dd_active"), app.active_series_idx, app.loaded_names; width = 200.0f0, height = 32.0f0)
    end
    ui_label!(ui, m.summary; size_px = 12.0f0, color = th.success)

    # Panel visibility toggles
    ui_label!(ui, "Show panels"; size_px = 12.0f0, color = th.text_muted)
    app.show_peaks_table  = ui_checkbox!(ui, widget_id("chk_peaks"), "ATM peaks table", app.show_peaks_table; height = 24.0f0)
    app.show_ratios_table = ui_checkbox!(ui, widget_id("chk_ratios"), "Ratios table", app.show_ratios_table; height = 24.0f0)
    app.show_ratio_gauge  = ui_checkbox!(ui, widget_id("chk_rgauge"), "Air-ratio gauge", app.show_ratio_gauge; height = 24.0f0)
    app.show_vacuum_gauge = ui_checkbox!(ui, widget_id("chk_vgauge"), "Vacuum gauge", app.show_vacuum_gauge; height = 24.0f0)
    app.show_log          = ui_checkbox!(ui, widget_id("chk_rlog"), "Activity log", app.show_log; height = 24.0f0)

    _render_rga_tables!(app, ui, m)
    if app.show_log
        ui_label!(ui, "Activity Log"; size_px = 12.0f0, color = th.text_muted)
        ui_text_area!(ui, widget_id("rga_log_area"), app.log_buf; height = 110.0f0, font_size = 12.0f0, mono = true)
    end

    end_scroll!(ui)
    end_container!(ui)
    return nothing
end

function _handle_rga_drop!(app::RGAAppState, input::InputState)::Nothing
    input_has_dropped_file(input) || return nothing
    p = input_dropped_path(input)
    input.dropped_len = Int32(0)
    isempty(p) && return nothing
    if isdir(p)
        _set_text_buffer!(app.dir_buf, p)
        rga_scan_dir!(app, p)
        push_log_line!(app.log_buf, "Dropped folder: " * basename(p))
    else
        rga_add_file!(app, p)
    end
    return nothing
end

function build_rga_frame!(list::DrawList, app::RGAAppState, ui::UIContext, w::Float32, h::Float32,
                          metrics::AppMetrics)::Nothing
    reset!(list)
    demo_theme!(ui, app.light_mode ? light_theme() : dark_theme(), w, h)
    th = ui.theme
    _handle_rga_drop!(app, ui.input)
    if !app.dir_focused && !app.show_help_modal && ui.input.last_key == KEY_R
        reset_plot_zoom!(app.plot_state)
    end

    spec_id   = widget_id("rga_spectrum_canvas")
    rgauge_id = widget_id("rga_ratio_gauge")
    vgauge_id = widget_id("rga_vacuum_gauge")

    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 10.0f0, padding = Edges(10.0f0), weight = 1.0f0)

    # Top toolbar
    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER, height = 34.0f0)
    ui_label!(ui, "RGA Spectrum Analyzer"; size_px = 20.0f0, color = th.text)
    ui_label!(ui, app.status_msg; size_px = 13.0f0, color = th.text_muted, weight = 1.0f0)
    if app.plot_state.is_zoomed
        rz_id = widget_id("btn_reset_zoom")
        if ui_button!(ui, rz_id, "Reset Zoom"; min_w = 96.0f0, height = 30.0f0)
            reset_plot_zoom!(app.plot_state)
        end
        ui_tooltip!(ui, rz_id, "Reset plot zoom (R)")
    end
    th_id = widget_id("btn_rga_theme")
    if ui_button!(ui, th_id, app.light_mode ? "Dark" : "Light"; min_w = 64.0f0, height = 30.0f0,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        app.light_mode = !app.light_mode
    end
    ui_tooltip!(ui, th_id, "Toggle Light / Dark theme")
    hlp_id = widget_id("btn_rga_help")
    if ui_button!(ui, hlp_id, "Help"; min_w = 64.0f0, height = 30.0f0,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        app.show_help_modal = true
    end
    ui_tooltip!(ui, hlp_id, "Keyboard & mouse shortcuts")
    ui_app_metrics!(ui, metrics; size_px = 13.0f0)
    end_container!(ui)

    # Main SplitPane: Sidebar | Core ui_plot! + Gauges
    begin_split!(ui, widget_id("rga_main_split"); vertical = false, default_ratio = 0.27f0, min_px = 270.0f0, weight = 1.0f0)
    _render_rga_sidebar!(app, ui)
    split_second!(ui)
    ui_plot!(ui, spec_id, app.plot_state, app.series_views, app.plot_config; width = 300.0f0, height = 240.0f0, weight = 1.0f0)
    if app.show_ratio_gauge
        _rga_reserve_rect!(ui, rgauge_id; width = 300.0f0, height = 122.0f0)
    end
    if app.show_vacuum_gauge
        _rga_reserve_rect!(ui, vgauge_id; width = 300.0f0, height = 96.0f0)
    end
    end_split!(ui)

    app.any_focused = ui.focus.focused_id != WIDGET_ID_NONE
    end_container!(ui)

    # Right-click context menu on Plot v2
    if begin_context_menu!(ui, widget_id("rga_plot_ctx"), spec_id; width = 176.0f0)
        if ui_menu_item!(ui, widget_id("rga_ctx_reset"), "Reset Zoom")
            reset_plot_zoom!(app.plot_state)
        end
        if ui_menu_item!(ui, widget_id("rga_ctx_logy"), app.log_y ? "Linear Y Scale" : "Log10 Y Scale")
            app.log_y = !app.log_y
            _rga_recompute_all_display!(app)
        end
        if ui_menu_item!(ui, widget_id("rga_ctx_csv"), "Export CSV")
            ok = export_plot_csv("rga_export.csv", app.series_views)
            app.status_msg = ok ? "Exported rga_export.csv" : "CSV export failed"
            push_log_line!(app.log_buf, app.status_msg)
        end
        if ui_menu_item!(ui, widget_id("rga_ctx_png"), "Export PNG")
            p = joinpath(platform_temp_dir(), "rga_plot.png")
            ok = export_plot_png(p, app.series_views, app.plot_cfg, app.plot_state, ui.atlas; theme = th)
            app.status_msg = ok ? "Exported rga_plot.png" : "PNG export failed"
            push_log_line!(app.log_buf, app.status_msg)
        end
        end_context_menu!(ui)
    end

    # Modal Help Dialog on Z_MODAL
    if app.show_help_modal
        close_req = begin_modal!(ui, widget_id("rga_help_modal"), "RGA Controls & Shortcuts"; width = 480.0f0, height = 250.0f0)
        ui_label!(ui, "Plot: Drag = Box Zoom | Wheel = Zoom | R = Reset"; size_px = 13.0f0, color = th.text)
        ui_label!(ui, "Pan: Right-Drag or Shift+Drag | Double-Click = Reset"; size_px = 13.0f0, color = th.text)
        ui_label!(ui, "Context Menu: Right-Click plot for Export CSV / Scale"; size_px = 13.0f0, color = th.text_muted)
        ui_spacer!(ui; weight = 1.0f0)
        begin_hstack!(ui; gap = 8.0f0)
        ui_spacer!(ui; weight = 1.0f0)
        btn_close = ui_button!(ui, widget_id("btn_help_close"), "Close"; min_w = 90.0f0, height = 32.0f0)
        end_container!(ui)
        end_modal!(ui)
        (close_req || btn_close) && (app.show_help_modal = false)
    end

    end_frame!(ui, list)

    # Render domain gauges when modal is closed (without duplicate emit_overlays!)
    if !app.show_help_modal
        m = _active_metrics(app)
        if app.show_ratio_gauge
            draw_air_ratio_gauge!(list, ui.atlas, th, widget_rect(ui, rgauge_id), m, app.gauge_ticks)
        end
        if app.show_vacuum_gauge
            draw_vacuum_regime_gauge!(list, ui.atlas, th, widget_rect(ui, vgauge_id), m)
        end
    end
    return nothing
end

build_rga_frame!(list::DrawList, app::RGAAppState, ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_rga_frame!(list, app, ui, w, h, app.default_metrics)
