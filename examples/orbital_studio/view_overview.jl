# Mission overview: elevated hero, baseline KPI row, glass transfer ring.

const HERO_STAT_KICK = ("RANGE", "COAST", "CREW")
const HERO_STAT_VALUE = ("1.42", "214", "4")
const HERO_STAT_UNIT = ("AU", "d", "crew")
const PHASE_NAME = ("LEO DEPARTURE", "TRANSLUNAR INJECTION", "TRANSFER COAST", "ORBIT CAPTURE")
const PHASE_STATE = ("DONE", "DONE", "ACTIVE", "QUEUED")
const PHASE_COLOR = (C_TEAL, C_TEAL, C_CYAN, C_DIM)

function _node_on_cubic(p0::Vec2, c1::Vec2, c2::Vec2, p1::Vec2, t::Float32)::Vec2
    return cubic_point(p0, c1, c2, p1, t)
end

function draw_overview!(list::DrawList, app::StudioApp, ui::UIContext, g::Geom, dy::Float32)::Nothing
    atlas = ui.atlas
    c = g.content
    gap = 16.0f0
    ow = min(508.0f0, c.w * 0.30f0)
    lw = max(c.w - ow - gap, 240.0f0)
    left = Rect(c.x, c.y + dy, lw, c.h)
    orbit = Rect(c.x + lw + gap, c.y + dy, ow, c.h)
    hero_h = clamp(c.h * 0.54f0, 340.0f0, 560.0f0)
    hero = Rect(left.x, left.y, left.w, hero_h)
    ky = hero.y + hero.h + gap
    kpi = Rect(left.x, ky, left.w, max(left.y + left.h - ky, 64.0f0))
    _draw_hero!(list, app, atlas, hero)
    _draw_kpis!(list, app, atlas, kpi)
    _draw_orbit!(list, app, atlas, orbit)
    return nothing
end

function _draw_hero!(list::DrawList, app::StudioApp, atlas::SDFFontAtlas, hero::Rect)::Nothing
    draw!(list, GlowRect(hero.x - 10.0f0, hero.y - 8.0f0, hero.w + 20.0f0, hero.h + 18.0f0,
                         26.0f0, 34.0f0, 4.0f0, false), Fill(rgba(56, 189, 248, 46)))
    paint_panel!(list, app, hero, ELEV_LG;
                 top = rgba(26, 58, 102), bot = rgba(7, 13, 26),
                 angle = 0.55f0, radius = 22.0f0, inset_a = 140,
                 border = rgba(186, 230, 255, 150), border2 = rgba(80, 140, 180, 40), bw = 1.25f0)
    h = hero.h
    kicker_b = hero.y + h * 0.075f0
    title_b = hero.y + h * 0.195f0
    sub_b = hero.y + h * 0.275f0
    status_b = hero.y + h * 0.345f0
    stat_k = hero.y + h * 0.435f0
    stat_v = hero.y + h * 0.515f0
    title_px = clamp(h * 0.092f0, 34.0f0, 54.0f0)
    draw_kicker!(list, atlas, hero.x + 32.0f0, kicker_b, "MISSION 13", C_CYAN; size = 12.0f0, tracking = 2.4f0)
    draw_run!(list, atlas, hero.x + 32.0f0, title_b, "Aurora", title_px, C_INK; bold = true)
    draw_run!(list, atlas, hero.x + 32.0f0, sub_b, "Kepler-186 f transfer coast", 16.0f0, C_SOFT)

    pill_w = 92.0f0
    pill_h = 24.0f0
    pill = Rect(hero.x + 32.0f0, status_b - 16.0f0, pill_w, pill_h)
    draw!(list, RoundedRect(pill.x, pill.y, pill.w, pill.h, 12.0f0), Fill(rgba(16, 185, 129, 36)))
    draw!(list, RoundedRect(pill.x, pill.y, pill.w, pill.h, 12.0f0), Stroke(rgba(45, 212, 191, 160), 1.0f0))
    draw_run_centered!(list, atlas, pill.x + pill.w * 0.5f0, status_b, "NOMINAL", 12.0f0, C_TEAL; bold = true, tracking = 1.1f0)
    draw_run!(list, atlas, pill.x + pill.w + 14.0f0, status_b, "Power, link, and thermal are stable.", 15.0f0, C_SOFT)

    stat_w = (hero.w - 64.0f0) / 3.0f0
    for i in 1:3
        sx = hero.x + 32.0f0 + Float32(i - 1) * stat_w
        draw_kicker!(list, atlas, sx, stat_k, HERO_STAT_KICK[i], C_DIM; size = 12.0f0, tracking = 1.8f0)
        draw_pair!(list, atlas, sx, stat_v, HERO_STAT_VALUE[i], HERO_STAT_UNIT[i], 30.0f0, 15.0f0, C_INK, C_MUTED)
    end

    ribbon_top = hero.y + h * 0.60f0
    ribbon = Rect(hero.x + 24.0f0, ribbon_top, hero.w - 48.0f0, max(hero.y + hero.h - 22.0f0 - ribbon_top, 48.0f0))
    _draw_ribbon!(list, app, atlas, ribbon)
    return nothing
end

function _draw_ribbon!(list::DrawList, app::StudioApp, atlas::SDFFontAtlas, well::Rect)::Nothing
    draw!(list, RoundedRect(well.x, well.y, well.w, well.h, 16.0f0), Fill(rgba(3, 8, 16, 168)))
    draw!(list, RoundedRect(well.x, well.y, well.w, well.h, 16.0f0), Stroke(rgba(150, 196, 224, 40), 1.0f0))
    for i in 1:3
        yy = well.y + well.h * Float32(i) / 4.0f0
        draw!(list, Line(well.x + 16.0f0, yy, well.x + well.w - 16.0f0, yy), Stroke(rgba(148, 184, 214, 22), 1.0f0))
    end
    p0 = Vec2(well.x + 36.0f0, well.y + well.h * 0.74f0)
    c1 = Vec2(well.x + well.w * 0.28f0, well.y + 18.0f0)
    c2 = Vec2(well.x + well.w * 0.64f0, well.y + well.h - 14.0f0)
    p1 = Vec2(well.x + well.w - 36.0f0, well.y + well.h * 0.32f0)
    shown = max(app.enter.value, 0.001f0)
    build_partial_cubic!(app.path_hero, p0, c1, c2, p1, shown, 18)
    draw_path!(list, app.path_hero, Stroke(rgba(103, 232, 249, 48), 8.0f0))
    draw_path!(list, app.path_hero, Stroke(C_CYAN, 2.1f0))
    labels = ("EARTH", "COAST", "ARRIVAL")
    ts = (0.0f0, 0.52f0, 1.0f0)
    for i in 1:3
        t = ts[i]
        t > shown + 0.02f0 && continue
        p = _node_on_cubic(p0, c1, c2, p1, t)
        draw!(list, Circle(p.x, p.y, 10.0f0), Fill(rgba(103, 232, 249, 36)))
        draw!(list, Circle(p.x, p.y, 4.5f0), Fill(i == 2 ? C_AMBER : C_INK))
        tw = measure_text_width(atlas, labels[i], 12.0f0; bold = true, tracking = 1.2f0)
        lx = clamp(p.x - tw * 0.5f0, well.x + 10.0f0, well.x + well.w - tw - 10.0f0)
        ly = p.y - 22.0f0
        ly < well.y + 18.0f0 && (ly = p.y + 26.0f0)
        draw_kicker!(list, atlas, lx, ly, labels[i], i == 2 ? C_AMBER : C_SOFT; size = 12.0f0, tracking = 1.2f0)
    end
    return nothing
end

function _draw_kpis!(list::DrawList, app::StudioApp, atlas::SDFFontAtlas, kpi::Rect)::Nothing
    gap = 14.0f0
    cw = (kpi.w - 3.0f0 * gap) / 4.0f0
    ch = kpi.h
    for i in 0:3
        r = Rect(kpi.x + Float32(i) * (cw + gap), kpi.y, cw, ch)
        accent = KPI_ACCENT[i + 1]
        draw!(list, GlowRect(r.x - 4.0f0, r.y - 2.0f0, r.w + 8.0f0, r.h + 10.0f0,
                             18.0f0, 18.0f0, 1.0f0, false), Fill(with_alpha(accent, 0x28)))
        paint_panel!(list, app, r, ELEV_MD;
                     top = KPI_TOP[i + 1], bot = KPI_BOT[i + 1],
                     angle = 0.15f0, radius = 18.0f0, inset_a = 90,
                     border = with_alpha(accent, 0x90), border2 = with_alpha(accent, 0x22))
        draw_icon!(list, KPI_ICONS[i + 1], r.x + 18.0f0, r.y + 18.0f0, 22.0f0, accent)
        draw_kicker!(list, atlas, r.x + 50.0f0, r.y + 34.0f0, KPI_KICK[i + 1], accent; size = 12.0f0, tracking = 1.7f0)
        value_b = r.y + min(118.0f0, r.h * 0.34f0)
        draw_pair!(list, atlas, r.x + 20.0f0, value_b, KPI_VALUE[i + 1], KPI_UNIT[i + 1],
                   36.0f0, 15.0f0, C_INK, C_MUTED)
        note_b = value_b + 32.0f0
        draw_run!(list, atlas, r.x + 20.0f0, note_b, KPI_NOTE[i + 1], 14.0f0, C_SOFT)
        well_top = note_b + 22.0f0
        well = Rect(r.x + 16.0f0, well_top, r.w - 32.0f0, max(r.y + r.h - 18.0f0 - well_top, 36.0f0))
        draw!(list, RoundedRect(well.x, well.y, well.w, well.h, 12.0f0), Fill(rgba(2, 6, 14, 120)))
        for g in 1:2
            yy = well.y + well.h * Float32(g) / 3.0f0
            draw!(list, Line(well.x + 8.0f0, yy, well.x + well.w - 8.0f0, yy), Stroke(rgba(160, 190, 220, 24), 1.0f0))
        end
        plot = inset_rect(well, 12.0f0)
        build_spark!(app.path_spark, app.spark, i, plot.x, plot.y, plot.w, plot.h)
        draw_path!(list, app.path_spark, Stroke(with_alpha(accent, 0x50), 5.0f0))
        draw_path!(list, app.path_spark, Stroke(accent, 2.0f0))
        last = app.spark[i * STUDIO_SPARK_N + STUDIO_SPARK_N]
        dot_x = plot.x + plot.w
        dot_y = plot.y + plot.h - (1.0f0 - last) * plot.h
        draw!(list, Circle(dot_x, dot_y, 3.5f0), Fill(C_INK))
    end
    return nothing
end

function _draw_orbit!(list::DrawList, app::StudioApp, atlas::SDFFontAtlas, orbit::Rect)::Nothing
    draw_glass!(list, orbit, studio_glass(; blur = 20.0f0, glow = 12.0f0, tint_a = 92, radius = 22.0f0))
    draw_kicker!(list, atlas, orbit.x + 24.0f0, orbit.y + 36.0f0, "TRANSFER", C_CYAN; size = 12.0f0, tracking = 2.2f0)
    draw_run!(list, atlas, orbit.x + 24.0f0, orbit.y + 68.0f0, "Coast arc", 22.0f0, C_INK; bold = true)
    draw_run!(list, atlas, orbit.x + 24.0f0, orbit.y + 96.0f0, "68 percent of the window", 14.0f0, C_SOFT)

    cx = orbit.x + orbit.w * 0.5f0
    ring_top = orbit.y + 118.0f0
    phase_top = orbit.y + orbit.h - 292.0f0
    avail = max(phase_top - ring_top - 12.0f0, 80.0f0)
    R = min(orbit.w * 0.36f0, avail * 0.46f0)
    cy = ring_top + avail * 0.50f0
    draw!(list, GlowRect(cx - R - 8.0f0, cy - R - 8.0f0, (R + 8.0f0) * 2.0f0, (R + 8.0f0) * 2.0f0,
                         R, 26.0f0, 0.0f0, false), Fill(rgba(56, 189, 248, 40)))
    draw!(list, Circle(cx, cy, R), Stroke(rgba(186, 214, 235, 46), 1.15f0))
    draw!(list, Circle(cx, cy, R * 0.72f0), Stroke(rgba(186, 214, 235, 26), 1.0f0))
    a0 = -1.5707963f0
    sweep = 0.68f0 * 6.2831855f0
    build_arc!(app.path_ring, cx, cy, R, a0, a0 + sweep, 42)
    draw_path!(list, app.path_ring, Stroke(rgba(103, 232, 249, 50), 8.0f0))
    draw_path!(list, app.path_ring, Stroke(C_CYAN, 2.2f0))
    for i in 0:7
        a = a0 + Float32(i) * 0.7853982f0
        draw!(list, Line(cx + (R - 8.0f0) * cos(a), cy + (R - 8.0f0) * sin(a),
                         cx + (R + 5.0f0) * cos(a), cy + (R + 5.0f0) * sin(a)),
              Stroke(rgba(198, 220, 236, 70), 1.2f0))
    end
    ex = cx + R * cos(a0)
    ey = cy + R * sin(a0)
    tx = cx + R * cos(a0 + sweep)
    ty = cy + R * sin(a0 + sweep)
    draw!(list, Circle(ex, ey, 5.0f0), Fill(C_SOFT))
    draw!(list, Circle(tx, ty, 5.0f0), Fill(C_AMBER))
    ship_a = a0 + sweep * (0.93f0 + 0.03f0 * sin(app.time * 0.55f0))
    sx = cx + R * cos(ship_a)
    sy = cy + R * sin(ship_a)
    draw!(list, Circle(sx, sy, 11.0f0), Fill(rgba(103, 232, 249, 50)))
    draw!(list, Circle(sx, sy, 4.2f0), Fill(C_INK))
    draw_pair_centered!(list, atlas, cx, cy - 4.0f0, "68", "%", 36.0f0, 16.0f0, C_INK, C_CYAN)
    draw_run_centered!(list, atlas, cx, cy + 28.0f0, "COAST", 12.0f0, C_MUTED; bold = true, tracking = 1.8f0)

    area = Rect(orbit.x + 18.0f0, phase_top, orbit.w - 36.0f0, min(276.0f0, orbit.y + orbit.h - 18.0f0 - phase_top))
    gap = 8.0f0
    rh = (area.h - 3.0f0 * gap) / 4.0f0
    for i in 1:4
        r = Rect(area.x, area.y + Float32(i - 1) * (rh + gap), area.w, rh)
        col = PHASE_COLOR[i]
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 12.0f0), Fill(rgba(6, 12, 24, 150)))
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 12.0f0), Stroke(with_alpha(col, 0x55), 1.0f0))
        draw!(list, Rect(r.x + 10.0f0, r.y + 12.0f0, 3.0f0, max(r.h - 24.0f0, 8.0f0)), Fill(col))
        base = text_baseline_at_center(atlas, r.y + r.h * 0.5f0, 14.0f0; bold = true)
        draw_run!(list, atlas, r.x + 22.0f0, base, PHASE_NAME[i], 14.0f0, C_INK; bold = true)
        pw = 78.0f0
        ph = 22.0f0
        px = r.x + r.w - pw - 12.0f0
        py = r.y + (r.h - ph) * 0.5f0
        draw!(list, RoundedRect(px, py, pw, ph, 11.0f0), Fill(with_alpha(col, 0x24)))
        pb = text_baseline_at_center(atlas, py + ph * 0.5f0, 12.0f0; bold = true)
        draw_run_centered!(list, atlas, px + pw * 0.5f0, pb, PHASE_STATE[i], 12.0f0, col; bold = true, tracking = 0.8f0)
    end
    return nothing
end
