include("../demo_theme.jl")

# Pure-Julia Vacuum Units & Gauge Range Utility (M3-S5)
# Zero external dependencies, 0 B/frame steady-state rendering, --trim=safe.

using Strata

const VTOOLS_UNIT_NAMES  = String["Torr", "mbar", "Pa", "atm", "psi", "mTorr"]
const VTOOLS_UNIT_PA     = Float64[133.322368421, 100.0, 1.0, 101325.0, 6894.757293168361, 0.133322368421]
const VTOOLS_UNIT_PA_STR = String["133.322", "100.0", "1.0", "101325.0", "6894.757", "0.133322"]
const VTOOLS_N_UNITS     = 6

function convert_pressure(value::Float64, from_idx::Int, to_idx::Int)::Float64
    (!isfinite(value) || value < 0.0) && return NaN
    (from_idx < 1 || from_idx > VTOOLS_N_UNITS || to_idx < 1 || to_idx > VTOOLS_N_UNITS) && return NaN
    from_idx == to_idx && return value
    @inbounds pa = value * VTOOLS_UNIT_PA[from_idx]
    @inbounds return pa / VTOOLS_UNIT_PA[to_idx]
end

function classify_vacuum_regime(p_torr::Float64)::Tuple{String, UInt8}
    (!isfinite(p_torr) || p_torr <= 0.0) && return ("Invalid", 0x00)
    p_torr >= 1.0e-3 && return ("Rough", 0x01)
    p_torr >= 1.0e-6 && return ("Medium", 0x02)
    p_torr >= 1.0e-9 && return ("HV", 0x03)
    return ("UHV", 0x04)
end

struct GaugeSpec
    name::String
    gtype::String
    min_torr::Float64
    max_torr::Float64
    min_str::String
    max_str::String
end

const STANDARD_GAUGES = GaugeSpec[
    GaugeSpec("Capacitance Manometer", "Diaphragm",   1.0e-4,  1000.0, "1.00e-04", "1.00e+03"),
    GaugeSpec("Pirani",                "Thermal",     1.0e-3,   100.0, "1.00e-03", "1.00e+02"),
    GaugeSpec("Convectron",            "Thermal",     1.0e-4,  1000.0, "1.00e-04", "1.00e+03"),
    GaugeSpec("Thermocouple",          "Thermal",     1.0e-3,    20.0, "1.00e-03", "2.00e+01"),
    GaugeSpec("Cold Cathode (Penning)","Ionization",  1.0e-9,  1.0e-2, "1.00e-09", "1.00e-02"),
    GaugeSpec("Bayard-Alpert IG",      "Hot Cathode", 1.0e-10, 1.0e-3, "1.00e-10", "1.00e-03"),
    GaugeSpec("Extractor IG",          "Hot Cathode", 1.0e-12, 1.0e-4, "1.00e-12", "1.00e-04"),
    GaugeSpec("Spinning Rotor",        "Viscosity",   1.0e-7,     1.0, "1.00e-07", "1.00e+00"),
]

function _fmt_sci(v::Float64)::String
    (!isfinite(v) || v < 0.0) && return "n/a"
    v == 0.0 && return "0.0"
    e = floor(Int, log10(v))
    m = v / (10.0 ^ e)
    if m >= 9.995
        m /= 10.0
        e += 1
    end
    scaled = round(Int, m * 100.0)
    d0 = div(scaled, 100)
    d1 = mod(div(scaled, 10), 10)
    d2 = mod(scaled, 10)
    esign = e < 0 ? "-" : "+"
    ae = abs(e)
    e1 = ae < 10 ? "0" * string(ae) : string(ae)
    return string(d0) * "." * string(d1) * string(d2) * "e" * esign * e1
end

mutable struct VToolsAppState
    tab_idx::Int32
    tab_labels::Vector{String}
    light_mode::Bool
    input_buf::TextBuffer
    unit_idx::Int32
    pressure_torr::Float64
    regime_name::String
    regime_code::UInt8
    last_input_str::String
    last_unit_idx::Int32
    status_msg::String
    # Unit conversion table
    unit_cols::Vector{TableColumn}
    unit_table_state::TableState
    unit_rows::Vector{Vector{String}}
    unit_order::Vector{Int}
    # Gauge range table
    gauge_cols::Vector{TableColumn}
    gauge_table_state::TableState
    gauge_rows::Vector{Vector{String}}
    gauge_order::Vector{Int}
    # Plots
    regime_plot_state::PlotState
    regime_views::Vector{PlotSeriesView}
    regime_markers::Vector{PlotMarker}
    regime_plot_cfg::PlotConfig
    gauge_plot_state::PlotState
    gauge_views::Vector{PlotSeriesView}
    gauge_markers::Vector{PlotMarker}
    gauge_plot_cfg::PlotConfig
    default_metrics::AppMetrics
end

function _vtools_set_input!(app::VToolsAppState, txt::String)::Nothing
    tb = app.input_buf
    n = ncodeunits(txt)
    if n > length(tb.bytes)
        resize!(tb.bytes, max(n, length(tb.bytes) * 2))
    end
    @inbounds for i in 1:n
        tb.bytes[i] = codeunit(txt, i)
    end
    tb.len = Int32(n)
    tb.cursor = Int32(n)
    tb.sel_anchor = Int32(-1)
    return nothing
end

@inline function _text_buf_equals(tb::TextBuffer, s::String)::Bool
    n = Int(tb.len)
    ncodeunits(s) == n || return false
    @inbounds for i in 1:n
        tb.bytes[i] == codeunit(s, i) || return false
    end
    return true
end

function _vt_insertion_sort!(order::Vector{Int}, keys, asc::Bool)::Nothing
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

function _vtools_recompute!(app::VToolsAppState)::Nothing
    raw_s = text_buffer_string(app.input_buf)
    s = strip(raw_s)
    val = tryparse(Float64, String(s))
    uid = Int(app.unit_idx)
    if val === nothing || !isfinite(val) || val < 0.0
        app.pressure_torr = NaN
        app.regime_name = "Invalid"
        app.regime_code = 0x00
    else
        app.pressure_torr = convert_pressure(val, uid, 1)
        rname, rcode = classify_vacuum_regime(app.pressure_torr)
        app.regime_name = rname
        app.regime_code = rcode
    end
    app.last_input_str = raw_s
    app.last_unit_idx = app.unit_idx

    # Sort & fill unit rows
    @inbounds for i in 1:VTOOLS_N_UNITS; app.unit_order[i] = i; end
    sc_u = Int(app.unit_table_state.sort_col)
    asc_u = app.unit_table_state.sort_asc
    if sc_u == 1
        _vt_insertion_sort!(app.unit_order, VTOOLS_UNIT_NAMES, asc_u)
    elseif sc_u == 2
        _vt_insertion_sort!(app.unit_order, [convert_pressure(app.pressure_torr, 1, i) for i in 1:VTOOLS_N_UNITS], asc_u)
    elseif sc_u == 3
        _vt_insertion_sort!(app.unit_order, VTOOLS_UNIT_PA, asc_u)
    end
    @inbounds for r in 1:VTOOLS_N_UNITS
        ui_idx = app.unit_order[r]
        cv = convert_pressure(app.pressure_torr, 1, ui_idx)
        row = app.unit_rows[r]
        row[1] = VTOOLS_UNIT_NAMES[ui_idx]
        row[2] = _fmt_sci(cv)
        row[3] = VTOOLS_UNIT_PA_STR[ui_idx]
        row[4] = app.regime_name
    end

    # Sort & fill gauge rows
    sc_g = Int(app.gauge_table_state.sort_col)
    asc_g = app.gauge_table_state.sort_asc
    ng = length(STANDARD_GAUGES)
    @inbounds for i in 1:ng; app.gauge_order[i] = i; end
    if sc_g == 1
        _vt_insertion_sort!(app.gauge_order, [g.name for g in STANDARD_GAUGES], asc_g)
    elseif sc_g == 2
        _vt_insertion_sort!(app.gauge_order, [g.gtype for g in STANDARD_GAUGES], asc_g)
    elseif sc_g == 3
        _vt_insertion_sort!(app.gauge_order, [g.min_torr for g in STANDARD_GAUGES], asc_g)
    elseif sc_g == 4
        _vt_insertion_sort!(app.gauge_order, [g.max_torr for g in STANDARD_GAUGES], asc_g)
    elseif sc_g == 5
        _vt_insertion_sort!(app.gauge_order, [(isfinite(app.pressure_torr) &&
              app.pressure_torr >= g.min_torr && app.pressure_torr <= g.max_torr) ? 1 : 0 for g in STANDARD_GAUGES], asc_g)
    end
    @inbounds for r in 1:ng
        g = STANDARD_GAUGES[app.gauge_order[r]]
        in_rng = isfinite(app.pressure_torr) && app.pressure_torr >= g.min_torr && app.pressure_torr <= g.max_torr
        row = app.gauge_rows[r]
        row[1] = g.name
        row[2] = g.gtype
        row[3] = g.min_str
        row[4] = g.max_str
        row[5] = in_rng ? "IN RANGE" : "out"
    end

    # Update PlotMarker for current pressure
    pm_val = (isfinite(app.pressure_torr) && app.pressure_torr > 0.0) ? app.pressure_torr : 1.0e-6
    @inbounds app.regime_markers[4] = PlotMarker(0x01, pm_val; color = rgba(56, 189, 248), label = "Current")
    @inbounds app.gauge_markers[1]  = PlotMarker(0x01, pm_val; color = rgba(56, 189, 248), label = "Current")
    return nothing
end

function VToolsAppState()
    ucols = TableColumn[
        TableColumn("Unit"; width = 80.0f0, align = ALIGN_START),
        TableColumn("Converted Value"; width = 160.0f0, weight = 1.0f0, align = ALIGN_END, mono = true),
        TableColumn("Factor [Pa]"; width = 110.0f0, align = ALIGN_END, mono = true),
        TableColumn("Regime"; width = 90.0f0, align = ALIGN_CENTER),
    ]
    gcols = TableColumn[
        TableColumn("Gauge"; width = 200.0f0, weight = 1.0f0, align = ALIGN_START),
        TableColumn("Type"; width = 110.0f0, align = ALIGN_START),
        TableColumn("Min [Torr]"; width = 110.0f0, align = ALIGN_END, mono = true),
        TableColumn("Max [Torr]"; width = 110.0f0, align = ALIGN_END, mono = true),
        TableColumn("Status"; width = 96.0f0, align = ALIGN_CENTER, mono = true),
    ]
    urows = [String["", "", "", ""] for _ in 1:VTOOLS_N_UNITS]
    ng = length(STANDARD_GAUGES)
    grows = [String["", "", "", "", ""] for _ in 1:ng]

    reg_xs = Float64[1.0, 2.0, 3.0, 4.0, 5.0]
    reg_ys = Float64[1.0e-12, 1.0e-9, 1.0e-6, 1.0e-3, 760.0]
    rviews = PlotSeriesView[PlotSeriesView(reg_xs, reg_ys, rgba(52, 195, 115); fillto = 1.0e-12, label = "Regime Scale")]
    rmarkers = PlotMarker[
        PlotMarker(0x01, 1.0e-9; color = rgba(167, 139, 250), label = "UHV/HV"),
        PlotMarker(0x01, 1.0e-6; color = rgba(96, 165, 250),  label = "HV/Med"),
        PlotMarker(0x01, 1.0e-3; color = rgba(250, 204, 21),  label = "Med/Rough"),
        PlotMarker(0x01, 1.0e-6; color = rgba(56, 189, 248),  label = "Current"),
    ]
    rcfg = PlotConfig(
        title = "Vacuum Pressure Regimes (Torr)",
        x_label = "Regime Band",
        y_label = "Pressure [Torr]",
        kind = PLOT_LINE,
        log_y = true,
        show_grid = true,
        show_hover = true,
        show_legend = true,
        auto_bounds = true,
        default_domain = PlotDomain(0.5, 5.5, 1.0e-13, 1.0e3),
        markers = rmarkers
    )

    g_xs = Float64[Float64(i) for i in 1:ng]
    g_mins = Float64[STANDARD_GAUGES[i].min_torr for i in 1:ng]
    g_maxs = Float64[STANDARD_GAUGES[i].max_torr for i in 1:ng]
    gviews = PlotSeriesView[
        PlotSeriesView(g_xs, g_mins, rgba(96, 165, 250); label = "Min Torr"),
        PlotSeriesView(g_xs, g_maxs, rgba(250, 204, 21); label = "Max Torr"),
    ]
    gmarkers = PlotMarker[PlotMarker(0x01, 1.0e-6; color = rgba(56, 189, 248), label = "Current")]
    gcfg = PlotConfig(
        title = "Gauge Operating Ranges (Torr)",
        x_label = "Gauge Index (1..8)",
        y_label = "Pressure [Torr]",
        kind = PLOT_SCATTER,
        log_y = true,
        show_grid = true,
        show_hover = true,
        show_legend = true,
        auto_bounds = true,
        default_domain = PlotDomain(0.5, 8.5, 1.0e-13, 1.0e4),
        markers = gmarkers
    )

    app = VToolsAppState(
        Int32(1), ["Unit Converter", "Gauge Ranges"], false,
        TextBuffer("1.0e-6"; capacity = 64), Int32(1), 1.0e-6, "Medium", 0x02,
        "", Int32(0), "Ready",
        ucols, TableState(), urows, collect(1:VTOOLS_N_UNITS),
        gcols, TableState(), grows, collect(1:ng),
        PlotState(PlotDomain(0.5, 5.5, 1.0e-13, 1.0e3)),
        rviews, rmarkers, rcfg,
        PlotState(PlotDomain(0.5, 8.5, 1.0e-13, 1.0e4)),
        gviews, gmarkers, gcfg,
        AppMetrics()
    )
    _vtools_recompute!(app)
    return app
end

function build_vtools_frame!(list::DrawList, app::VToolsAppState, ui::UIContext, w::Float32, h::Float32,
                             metrics::AppMetrics)::Nothing
    reset!(list)
    demo_theme!(ui, app.light_mode ? light_theme() : dark_theme(), w, h)
    th = ui.theme

    in_id = widget_id("vtools_in")
    if !is_focused(ui, in_id) && ui.input.last_key == KEY_R
        reset_plot_zoom!(app.tab_idx == Int32(1) ? app.regime_plot_state : app.gauge_plot_state)
    end

    # Sync only on input / unit / sort change (0 B/frame in steady state)
    if !_text_buf_equals(app.input_buf, app.last_input_str) || app.unit_idx != app.last_unit_idx ||
       app.unit_table_state.sort_changed || app.gauge_table_state.sort_changed
        _vtools_recompute!(app)
    end

    plot_id = widget_id("vtools_plot")
    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 10.0f0, padding = Edges(12.0f0), weight = 1.0f0)

    # Top Toolbar
    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER, height = 34.0f0)
    ui_label!(ui, "Vacuum Units & Gauge Utility"; size_px = 20.0f0, color = th.text)
    reg_col = app.regime_code == 0x04 ? th.success : (app.regime_code == 0x01 ? th.warning : th.accent_hover)
    ui_label!(ui, app.regime_name; size_px = 14.0f0, color = reg_col, weight = 1.0f0)
    th_id = widget_id("vtools_theme_btn")
    if ui_button!(ui, th_id, app.light_mode ? "Dark" : "Light"; min_w = 64.0f0, height = 30.0f0,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        app.light_mode = !app.light_mode
    end
    ui_tooltip!(ui, th_id, "Toggle Light / Dark theme")
    ui_app_metrics!(ui, metrics; size_px = 13.0f0)
    end_container!(ui)

    # Tabs
    app.tab_idx = ui_tab_bar!(ui, widget_id("vtools_tabs"), app.tab_idx, app.tab_labels; height = 34.0f0)

    # Input bar shared across tabs
    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER, height = 34.0f0)
    ui_label!(ui, "Pressure:"; size_px = 13.0f0, color = th.text_muted)
    ui_text_input!(ui, widget_id("vtools_in"), app.input_buf; placeholder = "e.g. 1e-6", width = 180.0f0, height = 32.0f0)
    app.unit_idx = ui_dropdown!(ui, widget_id("vtools_unit_dd"), app.unit_idx, VTOOLS_UNIT_NAMES; width = 100.0f0, height = 32.0f0)
    if ui_button!(ui, widget_id("vt_pre_uhv"), "1e-9"; min_w = 60.0f0, height = 28.0f0, bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        _vtools_set_input!(app, "1e-9")
    end
    if ui_button!(ui, widget_id("vt_pre_hv"), "1e-6"; min_w = 60.0f0, height = 28.0f0, bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        _vtools_set_input!(app, "1e-6")
    end
    if ui_button!(ui, widget_id("vt_pre_med"), "1e-3"; min_w = 60.0f0, height = 28.0f0, bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        _vtools_set_input!(app, "1e-3")
    end
    if ui_button!(ui, widget_id("vt_pre_atm"), "760"; min_w = 60.0f0, height = 28.0f0, bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        _vtools_set_input!(app, "760")
    end
    ui_label!(ui, app.status_msg; size_px = 12.0f0, color = th.text_muted, weight = 1.0f0)
    end_container!(ui)

    if app.tab_idx == Int32(1)
        nu = length(app.unit_rows)
        vis_u = begin_table!(ui, widget_id("vtools_unit_tbl"), app.unit_table_state, app.unit_cols, nu;
                             row_h = 24.0f0, header_h = 28.0f0, height = 180.0f0, weight = 0.0f0)
        @inbounds for r in vis_u
            table_row!(ui, widget_id("vtools_unit_tbl"), app.unit_table_state, r, app.unit_rows[r], app.unit_cols;
                       row_h = 24.0f0, font_size = 13.0f0)
        end
        end_table!(ui, nu, vis_u; row_h = 24.0f0)
        ui_plot!(ui, plot_id, app.regime_plot_state, app.regime_views, app.regime_plot_cfg;
                 width = 400.0f0, height = 220.0f0, weight = 1.0f0)
    else
        ng = length(app.gauge_rows)
        vis_g = begin_table!(ui, widget_id("vtools_gauge_tbl"), app.gauge_table_state, app.gauge_cols, ng;
                             row_h = 24.0f0, header_h = 28.0f0, height = 230.0f0, weight = 0.0f0)
        @inbounds for r in vis_g
            table_row!(ui, widget_id("vtools_gauge_tbl"), app.gauge_table_state, r, app.gauge_rows[r], app.gauge_cols;
                       row_h = 24.0f0, font_size = 12.0f0)
        end
        end_table!(ui, ng, vis_g; row_h = 24.0f0)
        ui_plot!(ui, plot_id, app.gauge_plot_state, app.gauge_views, app.gauge_plot_cfg;
                 width = 400.0f0, height = 220.0f0, weight = 1.0f0)
    end

    end_container!(ui)

    if begin_context_menu!(ui, widget_id("vtools_plot_ctx"), plot_id; width = 168.0f0)
        if ui_menu_item!(ui, widget_id("vt_ctx_reset"), "Reset Zoom")
            reset_plot_zoom!(app.tab_idx == Int32(1) ? app.regime_plot_state : app.gauge_plot_state)
        end
        if ui_menu_item!(ui, widget_id("vt_ctx_csv"), "Export CSV")
            sv = app.tab_idx == Int32(1) ? app.regime_views : app.gauge_views
            ok = export_plot_csv("vtools_export.csv", sv)
            app.status_msg = ok ? "Exported vtools_export.csv" : "CSV export failed"
        end
        end_context_menu!(ui)
    end

    end_frame!(ui, list)
    return nothing
end

build_vtools_frame!(list::DrawList, app::VToolsAppState, ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_vtools_frame!(list, app, ui, w, h, app.default_metrics)
