# A week of simulated photovoltaic generation, sampled every five minutes.
const SITES = ("All sites", "Copper Ridge", "Mesa East", "Palo Verde")
const CAPACITY = (1200, 540, 390, 270)
const DATES = ("Mon  08 Jun", "Tue  09 Jun", "Wed  10 Jun", "Thu  11 Jun", "Fri  12 Jun", "Sat  13 Jun", "Sun  14 Jun")
const SUNLIGHT = (0.92f0, 0.72f0, 0.86f0, 0.94f0, 0.76f0, 0.84f0, 0.97f0)
const WEATHER = (0.87f0, 0.79f0, 0.93f0, 0.90f0, 0.83f0, 0.81f0, 0.86f0)
const INTERVALS = 168 # 05:00–19:00 inclusive
const AXIS_TIMES = ("05:00", "07:00", "09:00", "11:00", "13:00", "15:00", "17:00", "19:00")
const KPI_NAMES = ("Energy generated", "Peak power", "Capacity factor", "Forecast yield")
const KPI_UNITS = ("kWh", "kW", "%", "kWh")
const KPI_ICONS = (ICON_SUN, ICON_CHART, ICON_GAUGE, ICON_LAYERS)

struct SolarDay
    power::Vector{Float32}
    forecast::Vector{Float32}
    values::NTuple{4, Int}
    labels::NTuple{4, String}
    comparison::String
end

function solar_day(site, day)
    power = zeros(Float32, INTERVALS + 1)
    forecast = zeros(Float32, INTERVALS + 1)
    for farm in 2:4
        (site == 1 || farm == site) || continue
        for t in 0:INTERVALS
            x = Float32(t) / INTERVALS
            sun = max(0f0, sinpi(x))^1.65f0
            clear = CAPACITY[farm] * sun * (0.98f0 + 0.045f0 * cospi(2f0 * x + farm))
            cloud = 0.38f0 * exp(-((x - 0.28f0 - 0.025f0 * farm) / 0.035f0)^2) +
                    0.22f0 * exp(-((x - 0.67f0 - 0.045f0 * sin(Float32(day))) / 0.055f0)^2)
            ripple = 0.022f0 * sin(Float32(t + day)) + 0.025f0 * cos(0.22f0 * t * farm)
            power[t+1] += min(Float32(CAPACITY[farm]), clear * SUNLIGHT[day] * (1f0 - cloud + ripple))
            forecast[t+1] += clear * WEATHER[day]
        end
    end
    energy = sum(power) / 12f0
    values = (round(Int, energy), round(Int, maximum(power)),
              round(Int, energy / (24 * CAPACITY[site]) * 100f0), round(Int, sum(forecast) / 12f0))
    delta = values[1] - values[4]
    comparison = string(abs(delta), delta < 0 ? " kWh below forecast" : " kWh above forecast")
    return SolarDay(power, forecast, values, ntuple(i -> string(values[i]), 4), comparison)
end

mutable struct Meridian
    data::Matrix{SolarDay}
    times::Vector{String}
    densities::Vector{String}
    density::UIDensity
    day::Int
    site::Int
    dark::Bool
    forecast::Bool
end

function Meridian()
    times = [string(5 + div(i, 12), ":", i % 12 < 2 ? "0" : "", i % 12 * 5) for i in 0:INTERVALS]
    Meridian([solar_day(s, d) for s in 1:4, d in 1:7], times,
             ["Compact", "Standard", "Comfortable", "Touch"], DENSITY_STANDARD, 7, 1, false, true)
end

function meridian_theme(dark)
    base = dark ? dark_theme() : light_theme()
    with_theme(base; bg = dark ? rgba(13, 26, 32) : rgba(242, 246, 245),
        surface = dark ? rgba(21, 40, 48) : rgba(255, 255, 255),
        surface_alt = dark ? rgba(34, 55, 64) : rgba(232, 240, 238),
        border = dark ? rgba(46, 70, 78) : rgba(211, 224, 221),
        text = dark ? rgba(233, 248, 247) : rgba(17, 48, 53),
        text_muted = dark ? rgba(166, 190, 194) : rgba(77, 105, 110),
        accent = dark ? rgba(65, 219, 187) : rgba(0, 115, 102),
        accent_hover = dark ? rgba(100, 235, 211) : rgba(0, 94, 84),
        accent_active = rgba(13, 131, 116), radius_sm = 7f0, radius_md = 11f0)
end

function meridian_header!(ui, app, w)
    begin_hstack!(ui; align = ALIGN_CENTER, gap = 10f0)
    ui_icon!(ui, ICON_SUN; size = 32f0, color = rgba(238, 157, 36))
    w >= 380f0 && ui_label!(ui, "Meridian"; size_px = w < 440f0 ? 18f0 : 25f0, bold = true)
    w >= 740f0 && ui_badge!(ui, "SIMULATION"; variant = VARIANT_SUBTLE, size_px = 12f0)
    ui_spacer!(ui; weight = 1f0)
    w >= 680f0 && ui_label!(ui, "Density"; size_px = 15f0, color = ui.theme.text_muted)
    selected = Int32(app.density) + Int32(1)
    next = ui_dropdown!(ui, widget_id("density"), selected, app.densities; width = 164f0)
    if next != selected
        app.density = UIDensity(next - Int32(1))
        Strata.ui_request_frame!(ui)
    end
    if ui_icon_button!(ui, widget_id("theme"), app.dark ? ICON_SUN : ICON_MOON; variant = VARIANT_OUTLINE)
        app.dark = !app.dark
        Strata.ui_request_frame!(ui)
    end
    end_container!(ui)
end

function meridian_period!(ui, app, w)
    wide = w >= 1240f0
    if wide
        begin_hstack!(ui; align = ALIGN_CENTER)
    else
        begin_vstack!(ui)
    end
    begin_vstack!(ui; gap = 3f0, weight = wide ? 1f0 : 0f0)
    ui_label!(ui, "Solar production"; bold = true, size_px = w < 600f0 ? 26f0 : 32f0)
    begin_hstack!(ui; gap = 10f0)
    ui_label!(ui, SITES[app.site]; color = ui.theme.text_muted, size_px = 16f0)
    if !wide
        ui_label!(ui, DATES[app.day]; color = ui.theme.accent, size_px = 16f0)
    end
    end_container!(ui)
    end_container!(ui)
    begin_hstack!(ui; gap = 5f0, align = ALIGN_CENTER)
    for d in 1:7
        short = !wide
        label = short ? ("08", "09", "10", "11", "12", "13", "14")[d] : DATES[d]
        if ui_button!(ui, widget_id(d, widget_id("date")), label;
                      variant = app.day == d ? VARIANT_PRIMARY : VARIANT_GHOST,
                      font_size = short ? 14f0 : 15f0, min_w = 0f0, weight = short ? 1f0 : 0f0)
            app.day = d
        end
    end
    end_container!(ui)
    end_container!(ui)
end

function meridian_metrics!(ui, app, gap)
    data = app.data[app.site, app.day]
    begin_responsive_grid!(ui; min_column_width = 196f0, max_columns = 4, gap)
    for k in 1:4
        begin_card!(ui; id = widget_id(k, widget_id("metric")), padding = Edges(16f0), gap = 9f0, elevation = ELEV_NONE)
        begin_hstack!(ui; gap = 8f0, align = ALIGN_CENTER)
        ui_icon!(ui, KPI_ICONS[k]; size = 17f0, color = ui.theme.accent)
        ui_label!(ui, KPI_NAMES[k]; color = ui.theme.text_muted, size_px = 15f0)
        end_container!(ui)
        begin_hstack!(ui; gap = 6f0, align = ALIGN_CENTER)
        ui_label!(ui, data.labels[k]; size_px = 32f0, bold = true)
        ui_label!(ui, KPI_UNITS[k]; size_px = 16f0, color = ui.theme.text_muted)
        end_container!(ui)
        ui_canvas!(ui, widget_id(k, widget_id("week")); width = 0f0, height = 30f0, weight = 0f0)
        end_card!(ui)
    end
    end_container!(ui)
end

function meridian_sites!(ui, app, side, panel_h)
    begin_card!(ui; width = side ? 326f0 : 0f0, height = panel_h, gap = 12f0,
                padding = Edges(20f0), elevation = ELEV_NONE)
    ui_label!(ui, "Sites"; size_px = 21f0, bold = true)
    ui_label!(ui, "Share of daily energy"; size_px = 15f0, color = ui.theme.text_muted)
    for s in 1:4
        begin_vstack!(ui; gap = 6f0, weight = 1f0)
        begin_hstack!(ui; align = ALIGN_CENTER, gap = 6f0)
        if ui_button!(ui, widget_id(s, widget_id("site")), SITES[s]; min_w = 0f0, weight = 1f0,
                      text_align = TEXT_START, font_size = 16f0,
                      variant = app.site == s ? VARIANT_SUBTLE : VARIANT_GHOST)
            app.site = s
            Strata.ui_request_frame!(ui)
        end
        ui_label!(ui, app.data[s, app.day].labels[1]; size_px = 16f0, mono = true)
        ui_label!(ui, "kWh"; size_px = 14f0, color = ui.theme.text_muted)
        end_container!(ui)
        ui_progress!(ui, Float32(app.data[s, app.day].values[1] / app.data[1, app.day].values[1]); height = 6f0)
        end_container!(ui)
    end
    if panel_h > 410f0 + 4f0 * (density_metrics(ui).button_h - 36f0)
        ui_separator!(ui)
        ui_label!(ui, app.data[app.site, app.day].comparison; size_px = 16f0, bold = true)
    end
    end_card!(ui)
end

function meridian_graph!(ui, app, side, panel_h)
    begin_card!(ui; weight = side ? 1f0 : 0f0, height = panel_h, padding = Edges(20f0),
                gap = 12f0, elevation = ELEV_NONE)
    begin_hstack!(ui; align = ALIGN_CENTER)
    ui_label!(ui, "Power"; size_px = 21f0, bold = true, weight = 1f0)
    app.forecast = ui_toggle!(ui, widget_id("forecast"), "Forecast", app.forecast)
    end_container!(ui)
    begin_hstack!(ui; gap = 10f0)
    ui_label!(ui, "Actual  /  kW"; size_px = 15f0, color = ui.theme.accent)
    app.forecast && ui_label!(ui, "Forecast  /  kW"; size_px = 15f0, color = app.dark ? rgba(255, 190, 81) : rgba(166, 91, 4))
    end_container!(ui)
    ui_canvas!(ui, widget_id("power"); width = 0f0, height = 200f0, weight = 1f0)
    end_card!(ui)
end

function meridian_week!(list, app, th, k, r)
    high = 1
    for d in 1:7
        high = max(high, app.data[app.site, d].values[k])
    end
    step = r.w / 7f0
    for d in 1:7
        h = r.h * app.data[app.site, d].values[k] / high
        color = app.day == d ? th.accent : with_alpha(th.accent, 0x43)
        draw!(list, RoundedRect(r.x + (d - 1) * step, r.y + r.h - h, step - 4f0, h, 3f0), Fill(color))
    end
end

function meridian_curve!(list, app, ui, r)
    th = ui.theme
    data = app.data[app.site, app.day]
    top = Float32(cld(CAPACITY[app.site], 100) * 100)
    x0, y0 = r.x + 48f0, r.y + r.h - 34f0
    width, height = r.w - 70f0, r.h - 48f0
    width > 0 && height > 0 || return
    for i in 0:4
        y = y0 - height * i / 4f0
        draw!(list, Line(Vec2(x0, y), Vec2(x0 + width, y)), Stroke(th.border, 1f0))
        draw_sdf_int!(list, ui.atlas, r.x, y - 8f0, Int32(top * i / 4f0), 14f0, th.text_muted)
    end
    for i in 1:8
        width < 400f0 && iseven(i) && continue
        x = x0 + width * (i - 1) / 7f0
        draw_sdf_text!(list, ui.atlas, x - 19f0, y0 + 11f0, AXIS_TIMES[i], 14f0, th.text_muted)
    end
    prev = prev_f = Vec2(x0, y0)
    for i in 1:INTERVALS
        x = x0 + width * i / INTERVALS
        pt = Vec2(x, y0 - height * data.power[i+1] / top)
        f = Vec2(x, y0 - height * data.forecast[i+1] / top)
        a, b = Vec2(prev.x, y0), Vec2(x, y0)
        tint = Fill(with_alpha(th.accent, 0x22))
        draw!(list, Triangle(a, prev, pt), tint)
        draw!(list, Triangle(a, pt, b), tint)
        draw!(list, Line(prev, pt), Stroke(th.accent, 2.6f0))
        if app.forecast && i % 4 < 2
            draw!(list, Line(prev_f, f), Stroke(rgba(228, 149, 35), 2.2f0))
        end
        prev, prev_f = pt, f
    end
    mx, my = ui.input.mouse_x, ui.input.mouse_y
    body = widget_rect(ui, widget_id("body"))
    if x0 <= mx <= x0 + width && y0 - height <= my <= y0 &&
       body.y <= my <= body.y + body.h && !Strata.overlay_pointer_captured(ui.overlays)
        i = clamp(round(Int, (mx - x0) * INTERVALS / width), 0, INTERVALS)
        x = x0 + width * i / INTERVALS
        val = data.power[i+1]
        y = y0 - height * val / top
        draw!(list, Line(Vec2(x, y0 - height), Vec2(x, y0)), Stroke(th.text_muted, 1f0))
        draw!(list, Circle(x, y, 6f0), Fill(th.surface))
        draw!(list, Circle(x, y, 4f0), Fill(th.accent))
        tx = clamp(x - 74f0, r.x, r.x + r.w - 148f0)
        ty = y < r.y + 48f0 ? y + 12f0 : y - 46f0
        draw!(list, RoundedRect(tx, ty, 148f0, 34f0, 7f0), Fill(th.text))
        draw_sdf_text!(list, ui.atlas, tx + 10f0, ty + 8f0, app.times[i+1], 15f0, th.surface)
        stop = draw_sdf_int!(list, ui.atlas, tx + 65f0, ty + 8f0, round(Int32, val), 15f0, th.surface)
        draw_sdf_text!(list, ui.atlas, stop + 4f0, ty + 8f0, "kW", 15f0, th.surface)
    end
end

function build_meridian!(list::DrawList, app::Meridian, ui::UIContext,
                         w::Float32, h::Float32, ::AppMetrics)
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, w, h), 0.016f0)
    set_density!(ui, app.density)
    set_theme!(ui, scale_theme(meridian_theme(app.dark), ui.ui_scale))
    gap = 8f0 + density_metrics(ui).spacing
    page = begin_page!(ui, widget_id("page"); gap = 12f0,
                       breakpoints = Breakpoints(980f0, 1600f0, 2240f0),
                       padding = (Edges(14f0, 12f0), Edges(16f0, 32f0),
                                  Edges(18f0, 48f0), Edges(20f0, 64f0)),
                       limits = SizeLimits(; max_width = 1860f0))
    side = page.breakpoint >= BP_MEDIUM
    panel_h = max(350f0 + 4f0 * (density_metrics(ui).button_h - 28f0), min(h - 440f0, 720f0))
    meridian_header!(ui, app, w)
    ui_separator!(ui)
    begin_scroll!(ui, widget_id("body"); padding = Edges(6f0), gap)
    meridian_period!(ui, app, w)
    meridian_metrics!(ui, app, gap)
    side && begin_hstack!(ui; gap)
    meridian_graph!(ui, app, side, panel_h)
    meridian_sites!(ui, app, side, panel_h)
    side && end_container!(ui)
    ui_label!(ui, w < 590f0 ? "Simulated data   /   June 2026   /   5 min" : "Simulated solar data   /   June 2026   /   Local time   /   5 min intervals";
              size_px = 14f0, color = ui.theme.text_muted)
    end_scroll!(ui)
    end_page!(ui)
    end_base!(ui, list)
    # Custom plots share the scrolled viewport, including partially visible cards.
    body = widget_rect(ui, widget_id("body"))
    set_clip!(list, body.x, body.y, body.w, body.h)
    for k in 1:4
        r = widget_rect(ui, widget_id(k, widget_id("week")))
        meridian_week!(list, app, ui.theme, k, r)
    end
    meridian_curve!(list, app, ui, widget_rect(ui, widget_id("power")))
    reset_clip!(list)
    end_overlays!(ui, list)
    return nothing
end
