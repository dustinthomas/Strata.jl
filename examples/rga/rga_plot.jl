# RGA Domain Engineering Gauges (Air-Ratio & Vacuum Regime) using Core PlotDomain & Ticks.

function draw_air_ratio_gauge!(list::DrawList, atlas::SDFFontAtlas, theme::Theme,
                               rect::Rect, metrics::RGAMetrics, ticks::Vector{Float64})::Nothing
    (rect.w < 140.0f0 || rect.h < 80.0f0) && return nothing
    rr = RoundedRect(rect.x, rect.y, rect.w, rect.h, theme.radius_sm)
    draw!(list, rr, Fill(theme.surface))
    draw!(list, rr, Stroke(theme.border, 1.0f0))
    draw_sdf_text!(list, atlas, rect.x + 10.0f0, rect.y + 6.0f0, "Air-ratio indicator (meas vs air)", 13.0f0, theme.accent_hover)

    inner = Rect(rect.x + 68.0f0, rect.y + 26.0f0, max(rect.w - 86.0f0, 40.0f0), max(rect.h - 52.0f0, 24.0f0))
    draw!(list, inner, Fill(theme.surface_alt))

    xmax = 1.0
    @inbounds for rt in metrics.ratios
        isfinite(rt.air)  && (xmax = max(xmax, rt.air * 1.4))
        isfinite(rt.meas) && (xmax = max(xmax, rt.meas * 1.15))
    end
    xmax = min(xmax, 200.0)
    dom = PlotDomain(0.0, xmax, 0.0, 1.0)

    fill_nice_linear_ticks!(ticks, 0.0, xmax, 5)
    @inbounds for tx in ticks
        px = inner.x + Strata.plot_data_to_px_x(tx, dom, inner.w)
        draw!(list, Line(Vec2(px, inner.y), Vec2(px, inner.y + inner.h)), Stroke(with_alpha(theme.border, 0x60), 1.0f0))
        iv = Int32(round(tx))
        iw = measure_int_width(atlas, iv, 11.5f0)
        draw_sdf_int!(list, atlas, px - iw * 0.5f0, inner.y + inner.h + 4.0f0, iv, 11.5f0, theme.text_muted)
    end

    n = length(metrics.ratios)
    step_y = inner.h / Float32(max(1, n))
    @inbounds for idx in 1:n
        rt = metrics.ratios[idx]
        cy = inner.y + step_y * (Float32(idx) - 0.5f0)
        bx0 = inner.x + Strata.plot_data_to_px_x(rt.band_lo, dom, inner.w)
        bx1 = inner.x + Strata.plot_data_to_px_x(min(rt.band_hi, xmax), dom, inner.w)
        draw!(list, Rect(bx0, cy - 7.0f0, max(2.0f0, bx1 - bx0), 14.0f0), Fill(rgba(51, 179, 89, 70)))
        if isfinite(rt.meas) && rt.meas > 0.0
            mw = max(2.0f0, Strata.plot_data_to_px_x(min(rt.meas, xmax), dom, inner.w))
            draw!(list, Rect(inner.x, cy - 5.0f0, mw, 10.0f0), Fill(with_alpha(rt.status_color, 0xe0)))
        end
        if isfinite(rt.air) && rt.air <= xmax
            ax = inner.x + Strata.plot_data_to_px_x(rt.air, dom, inner.w)
            draw!(list, Line(Vec2(ax, cy - 9.0f0), Vec2(ax, cy + 9.0f0)), Stroke(theme.text, 2.0f0))
        end
        draw_sdf_text!(list, atlas, rect.x + 8.0f0, cy - 6.0f0, rt.name, 11.0f0, theme.text)
    end
    return nothing
end

function draw_vacuum_regime_gauge!(list::DrawList, atlas::SDFFontAtlas, theme::Theme,
                                   rect::Rect, metrics::RGAMetrics)::Nothing
    (rect.w < 140.0f0 || rect.h < 76.0f0) && return nothing
    rr = RoundedRect(rect.x, rect.y, rect.w, rect.h, theme.radius_sm)
    draw!(list, rr, Fill(theme.surface))
    draw!(list, rr, Stroke(theme.border, 1.0f0))
    draw_sdf_text!(list, atlas, rect.x + 10.0f0, rect.y + 6.0f0, "Vacuum regime (Sum I Faraday)", 13.0f0, theme.accent_hover)

    inner = Rect(rect.x + 68.0f0, rect.y + 26.0f0, max(rect.w - 86.0f0, 40.0f0), max(rect.h - 50.0f0, 22.0f0))
    draw!(list, inner, Fill(theme.surface_alt))

    dom = PlotDomain(-15.2, -4.5, 0.0, 1.0)
    for t in (-15, -13, -11, -9, -7, -5)
        px = inner.x + Strata.plot_data_to_px_x(Float64(t), dom, inner.w)
        draw!(list, Line(Vec2(px, inner.y), Vec2(px, inner.y + inner.h)), Stroke(with_alpha(theme.border, 0x60), 1.0f0))
        iw = measure_int_width(atlas, Int32(t), 11.5f0)
        draw_sdf_int!(list, atlas, px - iw * 0.5f0, inner.y + inner.h + 4.0f0, Int32(t), 11.5f0, theme.text_muted)
    end

    bands = (
        (-15.0, -12.69897, rgba(89, 140, 102, 100), "UHV"),
        (-12.69897, -9.69897, rgba(64, 140, 217, 100), "HV"),
        (-9.69897, -6.69897, rgba(230, 166, 38, 100), "med"),
        (-6.69897, -4.69897, rgba(217, 89, 64, 100), "rough"),
    )
    by = inner.y + inner.h * 0.40f0
    bh = inner.h * 0.46f0
    for (lo, hi, col, lbl) in bands
        x0 = inner.x + Strata.plot_data_to_px_x(lo, dom, inner.w)
        x1 = inner.x + Strata.plot_data_to_px_x(hi, dom, inner.w)
        draw!(list, Rect(x0, by, max(2.0f0, x1 - x0), bh), Fill(col))
        lw = measure_text_width(atlas, lbl, 11.0f0)
        draw_sdf_text!(list, atlas, (x0 + x1 - lw) * 0.5f0, inner.y + 2.0f0, lbl, 11.0f0, with_alpha(col, 0xff))
    end

    if metrics.I_sum > 0.0
        lv = clamp(log10(metrics.I_sum), dom.x_min, dom.x_max)
        nx = inner.x + Strata.plot_data_to_px_x(lv, dom, inner.w)
        draw!(list, Line(Vec2(nx, by - 2.0f0), Vec2(nx, by + bh + 2.0f0)), Stroke(theme.text, 2.5f0))
        draw!(list, Circle(nx, by + bh * 0.5f0, 4.5f0), Fill(theme.text))
        draw_sdf_text!(list, atlas, rect.x + rect.w - 180.0f0, rect.y + 6.0f0, metrics.p_est_str, 12.0f0, theme.success)
    end
    return nothing
end
