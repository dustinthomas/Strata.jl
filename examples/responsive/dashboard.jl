# Simulated telemetry. Each plot retains its zoom when moving to a different row.
const RELAY_CHANNELS = (
    ("Supply pressure", "bar", 4.2, 0.34), ("Return pressure", "bar", 2.8, 0.23),
    ("Flow rate", "L/min", 88.0, 7.5), ("Pump speed", "rpm", 1430.0, 45.0),
    ("Inlet temperature", "°C", 18.0, 1.6), ("Outlet temperature", "°C", 26.0, 2.1),
    ("Heat transfer", "kW", 49.0, 4.5), ("Fan speed", "rpm", 830.0, 53.0)
)
const RELAY_GROUPS = ("All channels", "Hydraulics", "Thermal")
const RELAY_COLORS = (rgba(61, 207, 184), rgba(99, 175, 255), rgba(193, 153, 255), rgba(250, 178, 88))

mutable struct RelayDashboard
    traces::Vector{Vector{PlotSeriesView}}
    plots::Vector{PlotState}
    config::PlotConfig
    time::Float64
    paused::Bool
    group::Int
    selected::Int
    show_menu::Bool
    show_details::Bool
    density::UIDensity
    density_labels::Vector{String}
end

function RelayDashboard()
    times = collect(-30.0:0.25:0.0)
    traces = [[PlotSeriesView(times, zeros(length(times)), RELAY_COLORS[mod1(i, 4)])]
              for i in eachindex(RELAY_CHANNELS)]
    config = PlotConfig(; show_legend = false, x_ticks_target = Int32(4), y_ticks_target = Int32(3))
    return RelayDashboard(traces, [PlotState() for _ in traces], config, 0.0, false, 1, 1, false, false,
                          DENSITY_STANDARD, ["Compact", "Standard", "Comfortable", "Touch"])
end

function step_relay!(app::RelayDashboard, ::InputState, dt::Float32, ::Float32, ::Float32)
    app.paused && return nothing
    app.time += dt
    for i in eachindex(app.traces)
        trace = app.traces[i][1]
        _, _, base, amplitude = RELAY_CHANNELS[i]
        for j in eachindex(trace.xs)
            t = (trace.xs[j] + app.time) * (0.38 + 0.08i)
            trace.ys[j] = base + amplitude * (sin(t + i) + 0.21sin(3.2t) + 0.07cos(7t + i))
        end
    end
    return nothing
end

function relay_navigation!(ui, app, compact)
    begin_card!(ui; width = compact ? 0f0 : 200f0, padding = Edges(16f0), gap = 2f0 + density_metrics(ui).spacing, elevation = ELEV_NONE)
    ui_label!(ui, "SYSTEMS"; size_px = 13f0, mono = true, color = ui.theme.text_muted)
    for i in eachindex(RELAY_GROUPS)
        variant = app.group == i ? VARIANT_PRIMARY : VARIANT_GHOST
        if ui_button!(ui, widget_id(RELAY_GROUPS[i]), RELAY_GROUPS[i]; variant)
            app.group = i
            app.selected = i == 3 ? 5 : 1
            app.show_menu = false
        end
    end
    ui_label!(ui, "DENSITY"; size_px = 13f0, mono = true, color = ui.theme.text_muted)
    selected = Int32(app.density) + Int32(1)
    next = ui_dropdown!(ui, widget_id("density"), selected, app.density_labels; width = 152f0)
    if next != selected
        app.density = UIDensity(next - Int32(1))
        Strata.ui_request_frame!(ui)
    end
    end_card!(ui)
end

function relay_details!(ui, app, compact)
    i = app.selected
    trace = app.traces[i][1]
    name, unit, _, _ = RELAY_CHANNELS[i]
    begin_card!(ui; width = compact ? 0f0 : 260f0, padding = Edges(18f0), gap = 12f0, elevation = ELEV_NONE)
    begin_hstack!(ui; align = ALIGN_CENTER)
    ui_label!(ui, "INSPECTOR"; mono = true, size_px = 13f0, color = ui.theme.text_muted, weight = 1f0)
    if compact && ui_button!(ui, widget_id("close"), "Close"; variant = VARIANT_GHOST)
        app.show_details = false
    end
    end_container!(ui)
    ui_label!(ui, name; size_px = 18f0, bold = true)
    ui_label!(ui, unit; mono = true, color = trace.color)
    ui_metric!(ui, "Current", Float32(last(trace.ys)); value_color = trace.color)
    ui_metric!(ui, "Low", Float32(minimum(trace.ys)); value_color = ui.theme.text)
    ui_metric!(ui, "High", Float32(maximum(trace.ys)); value_color = ui.theme.text)
    ui_button!(ui, widget_id("reset"), "Reset zoom"; variant = VARIANT_OUTLINE) && reset_plot_zoom!(app.plots[i])
    end_card!(ui)
end

function relay_channel!(ui, app, i, plot_height)
    trace = app.traces[i][1]
    name, unit, _, _ = RELAY_CHANNELS[i]
    begin_card!(ui; id = widget_id(i), padding = Edges(16f0), gap = 2f0 + density_metrics(ui).spacing, elevation = ELEV_NONE)
    begin_hstack!(ui; align = ALIGN_CENTER)
    ui_label!(ui, name; bold = true, size_px = 17f0, weight = 1f0)
    ui_label!(ui, unit; mono = true, size_px = 14f0, color = ui.theme.text_muted)
    end_container!(ui)
    ui_metric!(ui, "", Float32(last(trace.ys)); size_px = 26f0, value_color = trace.color)
    ui_plot!(ui, widget_id(i, widget_id("trace")), app.plots[i], app.traces[i], app.config; height = plot_height)
    if ui_button!(ui, widget_id(i, widget_id("inspect")), "Inspect";
                  height = app.density == DENSITY_STANDARD ? 32f0 : density_metrics(ui).button_h,
                  variant = app.selected == i ? VARIANT_PRIMARY : VARIANT_OUTLINE)
        app.selected = i
        app.show_menu = false
        app.show_details = true
    end
    end_card!(ui)
end

function build_relay!(list::DrawList, app::RelayDashboard, ui::UIContext,
                      w::Float32, h::Float32, ::AppMetrics)
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, w, h), 0.016f0)
    set_density!(ui, app.density)
    bp = ui_breakpoint(ui)
    begin_vstack!(ui; padding = Edges(18f0), gap = 16f0)
    begin_hstack!(ui; align = ALIGN_CENTER, gap = 12f0)
    if bp == BP_SMALL && ui_button!(ui, widget_id("menu"), "Systems"; variant = VARIANT_OUTLINE)
        app.show_menu = !app.show_menu
        app.show_details = false
    end
    ui_label!(ui, w < 460f0 ? "Loop" : "Cooling loop"; size_px = 24f0, bold = true, weight = 1f0)
    if w >= 640f0
        ui_led!(ui, app.paused ? "Paused" : "Simulation", app.paused ? STATUS_OFF : STATUS_OK)
    end
    if ui_button!(ui, widget_id("pause"), app.paused ? "Resume" : "Pause"; variant = VARIANT_SECONDARY)
        app.paused = !app.paused
    end
    end_container!(ui)
    begin_hstack!(ui; gap = 16f0, weight = 1f0)
    bp >= BP_MEDIUM && relay_navigation!(ui, app, false)
    begin_vstack!(ui; weight = 1f0, gap = 12f0)
    bp == BP_SMALL && app.show_menu && relay_navigation!(ui, app, true)
    bp < BP_LARGE && app.show_details && !(bp == BP_SMALL && app.show_menu) && relay_details!(ui, app, true)
    ui_label!(ui, "Last 30 seconds"; color = ui.theme.text_muted, size_px = 15f0)
    begin_scroll!(ui, widget_id("history"); padding = Edges(0f0))
    begin_responsive_grid!(ui; min_column_width = 432f0, max_columns = 4, gap = 16f0)
    # Give traces extra vertical detail on a tall workstation display.
    plot_height = bp == BP_WIDE ? clamp(0.5f0 * h - 224f0, 168f0, 500f0) : 168f0
    for i in eachindex(RELAY_CHANNELS)
        if app.group == 1 || (app.group == 2 ? i <= 4 : i > 4)
            relay_channel!(ui, app, i, plot_height)
        end
    end
    end_container!(ui)
    end_scroll!(ui)
    end_container!(ui)
    bp >= BP_LARGE && relay_details!(ui, app, false)
    end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)
end
