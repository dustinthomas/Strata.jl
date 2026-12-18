# Vector studio: cubic and quadratic trajectories, radar wedge, convex emblem.

const VEC_PI = 3.1415927f0

function _quad_point(p0::Vec2, c::Vec2, p1::Vec2, t::Float32)::Vec2
    u = 1.0f0 - t
    return (u * u) * p0 + (2.0f0 * u * t) * c + (t * t) * p1
end

function _build_partial_quad!(path::VectorPath, p0::Vec2, c::Vec2, p1::Vec2,
                              t::Float32, segments::Int)::Nothing
    move_to!(path, p0)
    shown = clamp(t, 0.0f0, 1.0f0)
    if shown >= 0.999f0
        quadratic_to!(path, c, p1, segments)
        return nothing
    end
    n = max(shown > 0.02f0 ? 2 : 0, round(Int, segments * shown))
    for i in 1:n
        line_to!(path, _quad_point(p0, c, p1, shown * Float32(i) / Float32(n)))
    end
    return nothing
end

function _ell(cx::Float32, cy::Float32, rx::Float32, ry::Float32, a::Float32)::Vec2
    return Vec2(cx + rx * cos(a), cy + ry * sin(a))
end

function draw_vector!(list::DrawList, app::StudioApp, ui::UIContext, g::Geom, dy::Float32)::Nothing
    app.reveal = ui_transition!(ui, app.reveal, 1.0f0, 1.1f0, EASE_OUT_CUBIC)
    atlas = ui.atlas
    c = g.content
    gap = 14.0f0
    rw = min(430.0f0, c.w * 0.28f0)
    left = Rect(c.x, c.y + dy, max(c.w - rw - gap, 280.0f0), c.h)
    right = Rect(left.x + left.w + gap, c.y + dy, rw, c.h)
    radar_h = clamp(c.h * 0.40f0, 220.0f0, 460.0f0)
    wave_h = clamp(c.h * 0.26f0, 150.0f0, 300.0f0)
    radar = Rect(right.x, right.y, right.w, radar_h)
    wave = Rect(right.x, radar.y + radar.h + gap, right.w, wave_h)
    emblem = Rect(right.x, wave.y + wave.h + gap, right.w,
                  max(right.y + right.h - (wave.y + wave.h + gap), 80.0f0))
    _draw_plot!(list, app, atlas, left)
    _draw_radar!(list, app, atlas, radar)
    _draw_wave_panel!(list, app, atlas, wave)
    _draw_emblem!(list, app, atlas, emblem)
    return nothing
end

function _legend_item!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                       text::String, color::ColorRGBA)::Float32
    draw!(list, RoundedRect(x, y - 5.0f0, 18.0f0, 4.0f0, 2.0f0), Fill(color))
    return draw_kicker!(list, atlas, x + 26.0f0, y, text, C_SOFT; size = 12.0f0, tracking = 1.2f0)
end

function _draw_plot!(list::DrawList, app::StudioApp, atlas::SDFFontAtlas, panel::Rect)::Nothing
    paint_panel!(list, app, panel, ELEV_MD;
                 top = rgba(12, 22, 40), bot = rgba(6, 10, 20),
                 angle = 0.2f0, radius = 22.0f0, inset_a = 80,
                 border = rgba(170, 206, 230, 80), border2 = rgba(170, 206, 230, 20))
    draw_kicker!(list, atlas, panel.x + 28.0f0, panel.y + 32.0f0, "VECTOR STUDIO", C_CYAN; size = 12.0f0, tracking = 2.2f0)
    draw_run!(list, atlas, panel.x + 28.0f0, panel.y + 60.0f0, "Transfer geometry", 22.0f0, C_INK; bold = true)
    lx = panel.x + 280.0f0
    ly = panel.y + 36.0f0
    lx = _legend_item!(list, atlas, lx, ly, "ELLIPSE", rgba(214, 228, 242, 200)) + 22.0f0
    lx = _legend_item!(list, atlas, lx, ly, "CUBIC", C_CYAN) + 22.0f0
    _legend_item!(list, atlas, lx, ly, "QUADRATIC", C_TEAL)

    plot = Rect(panel.x + 24.0f0, panel.y + 84.0f0, panel.w - 48.0f0, panel.h - 108.0f0)
    step_x = 96.0f0
    step_y = 80.0f0
    gx = plot.x
    while gx <= plot.x + plot.w
        draw!(list, Line(gx, plot.y, gx, plot.y + plot.h), Stroke(rgba(148, 180, 210, 18), 1.0f0))
        gx += step_x
    end
    gy = plot.y
    while gy <= plot.y + plot.h
        draw!(list, Line(plot.x, gy, plot.x + plot.w, gy), Stroke(rgba(148, 180, 210, 18), 1.0f0))
        gy += step_y
    end

    cx = plot.x + plot.w * 0.50f0
    cy = plot.y + plot.h * 0.54f0
    rx = plot.w * 0.30f0
    ry = plot.h * 0.34f0
    build_ellipse!(app.path_orbit, cx, cy, rx, ry, 14)
    draw_path!(list, app.path_orbit, Stroke(rgba(214, 228, 242, 36), 7.0f0))
    draw_path!(list, app.path_orbit, Stroke(rgba(232, 240, 248, 170), 1.45f0))

    p0 = _ell(cx, cy, rx * 0.42f0, ry * 0.42f0, 2.15f0)
    p1 = _ell(cx, cy, rx * 1.02f0, ry * 1.02f0, 5.35f0)
    c1 = Vec2(cx - rx * 0.15f0, cy - ry * 1.05f0)
    c2 = Vec2(cx + rx * 1.15f0, cy - ry * 0.05f0)
    shown = max(app.reveal.value, 0.001f0)
    build_partial_cubic!(app.path_xfer, p0, c1, c2, p1, shown, 16)
    draw_path!(list, app.path_xfer, Stroke(rgba(103, 232, 249, 42), 8.0f0))
    draw_path!(list, app.path_xfer, Stroke(C_CYAN, 2.15f0))

    q0 = _ell(cx, cy, rx, ry, 0.35f0)
    q1 = _ell(cx, cy, rx, ry, 1.85f0)
    qc = Vec2(cx + rx * 0.15f0, cy + ry * 1.28f0)
    _build_partial_quad!(app.path_quad, q0, qc, q1, shown, 14)
    draw_path!(list, app.path_quad, Stroke(rgba(45, 212, 191, 40), 7.0f0))
    draw_path!(list, app.path_quad, Stroke(C_TEAL, 2.05f0))

    _body!(list, atlas, p0, "EARTH", C_SOFT, -78.0f0, -6.0f0, plot)
    ship = cubic_point(p0, c1, c2, p1, clamp(0.35f0 + 0.45f0 * (0.5f0 + 0.5f0 * sin(app.time * 0.33f0)), 0.0f0, shown))
    draw!(list, Circle(ship.x, ship.y, 11.0f0), Fill(rgba(103, 232, 249, 46)))
    draw!(list, Circle(ship.x, ship.y, 4.0f0), Fill(C_INK))
    draw_icon!(list, ICON_ROCKET, ship.x + 10.0f0, ship.y - 18.0f0, 16.0f0, C_CYAN)
    _body!(list, atlas, p1, "KEPLER", C_AMBER, 12.0f0, -8.0f0, plot)
    midq = _quad_point(q0, qc, q1, 0.5f0)
    _body!(list, atlas, q0, "Q0", C_TEAL, -28.0f0, 18.0f0, plot)
    _body!(list, atlas, q1, "Q1", C_TEAL, 8.0f0, 16.0f0, plot)
    draw!(list, Circle(midq.x, midq.y, 3.0f0), Fill(C_TEAL))

    draw_icon!(list, ICON_ROUTE, plot.x + 8.0f0, plot.y + plot.h - 58.0f0, 18.0f0, C_SKY)
    draw_kicker!(list, atlas, plot.x + 32.0f0, plot.y + plot.h - 42.0f0, "SMA  1.18 AU", C_DIM; size = 12.0f0, tracking = 1.2f0)
    draw_run!(list, atlas, plot.x + 8.0f0, plot.y + plot.h - 16.0f0, "ECC 0.21    INC 1.8 DEG", 13.0f0, C_MUTED; mono = true)
    return nothing
end

function _body!(list::DrawList, atlas::SDFFontAtlas, p::Vec2, text::String, color::ColorRGBA,
                dx::Float32, dy::Float32, plot::Rect)::Nothing
    draw!(list, Circle(p.x, p.y, 5.0f0), Fill(color))
    tw = measure_text_width(atlas, text, 12.0f0; bold = true, tracking = 1.1f0)
    lx = clamp(p.x + dx, plot.x + 4.0f0, plot.x + plot.w - tw - 4.0f0)
    ly = clamp(p.y + dy, plot.y + 16.0f0, plot.y + plot.h - 8.0f0)
    draw_kicker!(list, atlas, lx, ly, text, color; size = 12.0f0, tracking = 1.1f0)
    return nothing
end

function _draw_radar!(list::DrawList, app::StudioApp, atlas::SDFFontAtlas, panel::Rect)::Nothing
    paint_panel!(list, app, panel, ELEV_MD;
                 top = rgba(10, 28, 32), bot = rgba(6, 12, 18),
                 angle = 0.0f0, radius = 18.0f0, inset_a = 70,
                 border = rgba(45, 212, 191, 80), border2 = rgba(45, 212, 191, 18))
    draw_kicker!(list, atlas, panel.x + 18.0f0, panel.y + 28.0f0, "RADAR", C_TEAL; size = 12.0f0, tracking = 1.8f0)
    cx = panel.x + panel.w * 0.5f0
    cy = panel.y + 46.0f0 + (panel.h - 58.0f0) * 0.52f0
    R = min(panel.w * 0.36f0, (panel.h - 70.0f0) * 0.42f0)
    for s in (0.38f0, 0.66f0, 1.0f0)
        draw!(list, Circle(cx, cy, R * s), Stroke(rgba(45, 212, 191, s == 1.0f0 ? 70 : 36), 1.1f0))
    end
    draw!(list, Line(cx - R, cy, cx + R, cy), Stroke(rgba(45, 212, 191, 28), 1.0f0))
    draw!(list, Line(cx, cy - R, cx, cy + R), Stroke(rgba(45, 212, 191, 28), 1.0f0))
    ang = -0.95f0 + 0.18f0 * sin(app.time * 0.45f0)
    width = 0.62f0
    build_wedge!(app.path_wedge, cx, cy, R * 0.98f0, ang, ang + width, 7)
    draw_path!(list, app.path_wedge, Fill(rgba(45, 212, 191, 54)))
    draw_path!(list, app.path_wedge, Stroke(C_TEAL, 1.4f0))
    blip_a = (-2.4f0, -0.7f0, 0.4f0, 1.8f0)
    blip_r = (0.42f0, 0.78f0, 0.55f0, 0.88f0)
    for i in 1:4
        bx = cx + R * blip_r[i] * cos(blip_a[i])
        by = cy + R * blip_r[i] * sin(blip_a[i])
        hot = i == 2
        draw!(list, Circle(bx, by, hot ? 5.0f0 : 3.2f0), Fill(hot ? C_AMBER : rgba(226, 240, 248, 200)))
    end
    draw_run!(list, atlas, panel.x + 18.0f0, panel.y + panel.h - 18.0f0, "CONVEX SWEEP", 12.0f0, C_DIM; bold = true, tracking = 1.3f0)
    return nothing
end

function _draw_wave_panel!(list::DrawList, app::StudioApp, atlas::SDFFontAtlas, panel::Rect)::Nothing
    paint_panel!(list, app, panel, ELEV_SM;
                 top = rgba(16, 24, 44), bot = rgba(8, 12, 24),
                 angle = 0.0f0, radius = 18.0f0, inset_a = 60,
                 border = rgba(167, 139, 250, 70), border2 = rgba(167, 139, 250, 16))
    draw_kicker!(list, atlas, panel.x + 18.0f0, panel.y + 28.0f0, "WAVEFORM", C_VIOLET; size = 12.0f0, tracking = 1.8f0)
    draw_run!(list, atlas, panel.x + panel.w - 118.0f0, panel.y + 28.0f0, "-86.40 dB", 13.0f0, C_SOFT; mono = true)
    plot = Rect(panel.x + 16.0f0, panel.y + 46.0f0, panel.w - 32.0f0, max(panel.h - 64.0f0, 36.0f0))
    mid = plot.y + plot.h * 0.5f0
    draw!(list, Line(plot.x, mid, plot.x + plot.w, mid), Stroke(rgba(167, 139, 250, 36), 1.0f0))
    build_wave!(app.path_wave, plot.x, plot.y, plot.w, plot.h, app.time, 48)
    draw_path!(list, app.path_wave, Stroke(rgba(167, 139, 250, 40), 5.0f0))
    draw_path!(list, app.path_wave, Stroke(C_VIOLET, 1.8f0))
    build_wave!(app.path_wave, plot.x, plot.y, plot.w, plot.h, app.time + 1.7f0, 40)
    draw_path!(list, app.path_wave, Stroke(rgba(103, 232, 249, 180), 1.35f0))
    return nothing
end

function _draw_emblem!(list::DrawList, app::StudioApp, atlas::SDFFontAtlas, panel::Rect)::Nothing
    paint_panel!(list, app, panel, ELEV_LG;
                 top = rgba(28, 22, 52), bot = rgba(10, 8, 22),
                 angle = 0.4f0, radius = 18.0f0, inset_a = 90,
                 border = rgba(196, 181, 253, 110), border2 = rgba(196, 181, 253, 24))
    draw_kicker!(list, atlas, panel.x + 18.0f0, panel.y + 28.0f0, "EMBLEM", C_VIOLET; size = 12.0f0, tracking = 1.8f0)
    cx = panel.x + panel.w * 0.5f0
    cy = panel.y + 36.0f0 + (panel.h - 78.0f0) * 0.48f0
    rad = min(panel.w * 0.28f0, (panel.h - 80.0f0) * 0.36f0)
    draw!(list, GlowRect(cx - rad, cy - rad, rad * 2.0f0, rad * 2.0f0, rad, 22.0f0, 2.0f0, false),
          Fill(rgba(167, 139, 250, 48)))
    build_hex!(app.path_hex, cx, cy, rad)
    draw_path!(list, app.path_hex, Fill(rgba(88, 62, 168, 210)))
    draw_path!(list, app.path_hex, Stroke(rgba(216, 204, 255, 210), 1.6f0))
    build_diamond!(app.path_gem, cx, cy, rad * 0.34f0, rad * 0.46f0)
    draw_path!(list, app.path_gem, Fill(rgba(12, 10, 28, 230)))
    draw_path!(list, app.path_gem, Stroke(C_CYAN, 1.3f0))
    icon = 22.0f0
    draw_icon!(list, ICON_ROCKET, cx - icon * 0.5f0, cy - icon * 0.5f0, icon, C_CYAN)
    draw_run_centered!(list, atlas, cx, panel.y + panel.h - 22.0f0, "CONVEX FILL", 12.0f0, C_SOFT; bold = true, tracking = 1.6f0)
    return nothing
end
