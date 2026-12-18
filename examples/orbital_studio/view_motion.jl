# Motion and type: ScalarTransition controls plus a typography specimen.

const TOG_NAME = ("GUIDANCE LOCK", "RANGE SAFETY", "CABIN LIGHTS")
const SEG_NAME = ("COAST", "BURN", "HOLD")
const METER_NAME = ("LOX", "CH4", "N2")
const METER_TARGET = (0.86f0, 0.47f0, 0.92f0)
const METER_COLOR = (C_SKY, C_AMBER, C_TEAL)
const EASE_NAME = ("LINEAR", "SMOOTHSTEP", "OUT CUBIC")
const EASE_KIND = (1, 2, 3)
const EASE_COLOR = (C_SOFT, C_CYAN, C_VIOLET)
const TRACK_VAL = (0.0f0, 2.0f0, 6.0f0, 12.0f0)
const TRACK_LABEL = ("0", "2", "6", "12")
const AG_SIZE = (20.0f0, 32.0f0, 46.0f0, 60.0f0)

struct MotionLay
    left::Rect
    right::Rect
    toggles::NTuple{3, Rect}
    segment::Rect
    seg_items::NTuple{3, Rect}
    meters::NTuple{3, Rect}
    ease::NTuple{3, Rect}
    cards::NTuple{3, Rect}
    replay::Rect
end

function motion_lay(g::Geom, enter::Float32)::MotionLay
    dy = (1.0f0 - enter) * 16.0f0
    c = g.content
    gap = 16.0f0
    rw = min(730.0f0, max(c.w * 0.42f0, 360.0f0))
    lw = max(c.w - rw - gap, 280.0f0)
    left = Rect(c.x, c.y + dy, lw, c.h)
    right = Rect(c.x + lw + gap, c.y + dy, rw, c.h)
    pad = 22.0f0
    ix = left.x + pad
    iw = left.w - 2.0f0 * pad
    y = left.y + 96.0f0
    th = 50.0f0
    tg = 8.0f0
    t1 = Rect(ix, y, iw, th)
    t2 = Rect(ix, y + th + tg, iw, th)
    t3 = Rect(ix, y + 2.0f0 * (th + tg), iw, th)
    y = t3.y + th + 28.0f0
    sw = min(460.0f0, iw)
    segment = Rect(ix, y, sw, 42.0f0)
    siw = sw / 3.0f0
    s1 = Rect(segment.x, segment.y, siw, segment.h)
    s2 = Rect(segment.x + siw, segment.y, siw, segment.h)
    s3 = Rect(segment.x + 2.0f0 * siw, segment.y, siw, segment.h)
    y = segment.y + segment.h + 36.0f0
    mh = 132.0f0
    mw = 54.0f0
    mg = 22.0f0
    m1 = Rect(ix, y, mw, mh)
    m2 = Rect(ix + mw + mg, y, mw, mh)
    m3 = Rect(ix + 2.0f0 * (mw + mg), y, mw, mh)
    # Names sit 20px under the tracks. The easing kicker needs a full line below that.
    y = y + mh + 84.0f0
    eh = 58.0f0
    eg = 8.0f0
    e1 = Rect(ix, y, iw, eh)
    e2 = Rect(ix, y + eh + eg, iw, eh)
    e3 = Rect(ix, y + 2.0f0 * (eh + eg), iw, eh)
    y = e3.y + eh + 28.0f0
    cg = 12.0f0
    cw = (iw - 2.0f0 * cg) / 3.0f0
    ch = left.y + left.h - pad - y
    ch = clamp(ch, 88.0f0, 248.0f0)
    c1 = Rect(ix, y, cw, ch)
    c2 = Rect(ix + cw + cg, y, cw, ch)
    c3 = Rect(ix + 2.0f0 * (cw + cg), y, cw, ch)
    replay = Rect(left.x + left.w - pad - 118.0f0, left.y + 28.0f0, 118.0f0, 34.0f0)
    return MotionLay(left, right, (t1, t2, t3), segment, (s1, s2, s3),
                     (m1, m2, m3), (e1, e2, e3), (c1, c2, c3), replay)
end

function _motion_name(h::Float32, p::Float32)::String
    p > 0.55f0 && return "PRESS"
    h > 0.55f0 && return "HOVER"
    return "REST"
end

function _motion_note(name::String)::String
    name == "PRESS" && return "Down 4 px, inset"
    name == "HOVER" && return "Lift 7 px, glow"
    return "Resting elevation"
end

function update_motion!(app::StudioApp, ui::UIContext, g::Geom)::Bool
    lay = motion_lay(g, app.enter.value)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    clicked = ui.input.mouse_clicked
    down = ui.input.mouse_down
    hand = false
    for i in 1:3
        if hit_test(lay.toggles[i], mp)
            hand = true
            clicked && (app.tog[i] = !app.tog[i])
        end
        target = app.tog[i] ? 1.0f0 : 0.0f0
        app.tog_t[i] = ui_transition!(ui, app.tog_t[i], target, 0.22f0, EASE_OUT_CUBIC)
    end
    for i in 1:3
        if hit_test(lay.seg_items[i], mp)
            hand = true
            clicked && (app.seg = i)
        end
    end
    app.seg_t = ui_transition!(ui, app.seg_t, Float32(app.seg - 1), 0.24f0, EASE_OUT_CUBIC)
    if hit_test(lay.replay, mp)
        hand = true
        if clicked
            app.meter[1] = ScalarTransition(0.0f0)
            app.meter[2] = ScalarTransition(0.0f0)
            app.meter[3] = ScalarTransition(0.0f0)
            app.ease_lin = ScalarTransition(0.0f0)
            app.ease_sm = ScalarTransition(0.0f0)
            app.ease_out = ScalarTransition(0.0f0)
        end
    end
    app.meter[1] = ui_transition!(ui, app.meter[1], METER_TARGET[1], 0.90f0, EASE_OUT_CUBIC)
    app.meter[2] = ui_transition!(ui, app.meter[2], METER_TARGET[2], 0.90f0, EASE_OUT_CUBIC)
    app.meter[3] = ui_transition!(ui, app.meter[3], METER_TARGET[3], 0.90f0, EASE_OUT_CUBIC)
    app.ease_lin = ui_transition!(ui, app.ease_lin, 1.0f0, 1.15f0, EASE_LINEAR)
    app.ease_sm = ui_transition!(ui, app.ease_sm, 1.0f0, 1.15f0, EASE_SMOOTHSTEP)
    app.ease_out = ui_transition!(ui, app.ease_out, 1.0f0, 1.15f0, EASE_OUT_CUBIC)
    for i in 1:3
        over = hit_test(lay.cards[i], mp)
        if over
            hand = true
            ht = 1.0f0
            pt = down ? 1.0f0 : 0.0f0
        else
            ht = i == 2 ? 1.0f0 : 0.0f0
            pt = i == 3 ? 1.0f0 : 0.0f0
        end
        app.card_h[i] = ui_transition!(ui, app.card_h[i], ht, 0.16f0, EASE_OUT_CUBIC)
        app.card_p[i] = ui_transition!(ui, app.card_p[i], pt, 0.10f0, EASE_OUT_CUBIC)
    end
    return hand
end

function draw_motion!(list::DrawList, app::StudioApp, ui::UIContext, g::Geom, dy::Float32)::Nothing
    lay = motion_lay(g, app.enter.value)
    atlas = ui.atlas
    _draw_motion_panel!(list, app, atlas, lay)
    _draw_type_panel!(list, atlas, app, lay.right)
    return nothing
end

function _draw_motion_panel!(list::DrawList, app::StudioApp, atlas::SDFFontAtlas, lay::MotionLay)::Nothing
    panel = lay.left
    paint_panel!(list, app, panel, ELEV_MD;
                 top = rgba(14, 24, 42), bot = rgba(7, 12, 24),
                 angle = 0.25f0, radius = 22.0f0, inset_a = 90,
                 border = rgba(176, 210, 236, 90), border2 = rgba(176, 210, 236, 20))
    draw_kicker!(list, atlas, panel.x + 24.0f0, panel.y + 32.0f0, "MOTION LAB", C_CYAN; size = 12.0f0, tracking = 2.2f0)
    draw_run!(list, atlas, panel.x + 24.0f0, panel.y + 66.0f0, "Scalar transitions", 24.0f0, C_INK; bold = true)
    draw!(list, RoundedRect(lay.replay.x, lay.replay.y, lay.replay.w, lay.replay.h, 12.0f0),
          GradientFill(rgba(186, 240, 255), rgba(56, 189, 248), 1.1f0, true))
    rb = text_baseline_at_center(atlas, lay.replay.y + lay.replay.h * 0.5f0, 13.0f0; bold = true)
    draw_run_centered!(list, atlas, lay.replay.x + lay.replay.w * 0.5f0, rb, "REPLAY", 13.0f0, rgba(8, 18, 32); bold = true, tracking = 1.3f0)

    for i in 1:3
        r = lay.toggles[i]
        t = app.tog_t[i].value
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 12.0f0), Fill(rgba(8, 14, 26, 150)))
        base = text_baseline_at_center(atlas, r.y + r.h * 0.5f0, 15.0f0; bold = true)
        draw_run!(list, atlas, r.x + 16.0f0, base, TOG_NAME[i], 15.0f0, C_INK; bold = true)
        sw = Rect(r.x + r.w - 74.0f0, r.y + (r.h - 28.0f0) * 0.5f0, 54.0f0, 28.0f0)
        track = mix_color(rgba(36, 48, 68), C_CYAN, t)
        draw!(list, RoundedRect(sw.x, sw.y, sw.w, sw.h, 14.0f0), Fill(track))
        kx = sw.x + 4.0f0 + t * (sw.w - sw.h)
        draw!(list, Circle(kx + 10.0f0, sw.y + sw.h * 0.5f0, 10.0f0), Fill(C_INK))
    end

    draw_kicker!(list, atlas, lay.segment.x, lay.segment.y - 16.0f0, "SEGMENT", C_DIM; size = 12.0f0, tracking = 1.6f0)
    draw!(list, RoundedRect(lay.segment.x, lay.segment.y, lay.segment.w, lay.segment.h, 14.0f0), Fill(rgba(8, 14, 26, 180)))
    item_w = lay.segment.w / 3.0f0
    px = lay.segment.x + app.seg_t.value * item_w
    pill = Rect(px + 3.0f0, lay.segment.y + 3.0f0, item_w - 6.0f0, lay.segment.h - 6.0f0)
    draw!(list, RoundedRect(pill.x, pill.y, pill.w, pill.h, 11.0f0),
          GradientFill(rgba(186, 240, 255), rgba(56, 189, 248), 1.0f0, true))
    for i in 1:3
        item = lay.seg_items[i]
        dist = abs(app.seg_t.value - Float32(i - 1))
        hot_t = 1.0f0 - min(dist, 1.0f0)
        col = mix_color(C_SOFT, rgba(8, 18, 32), hot_t)
        ib = text_baseline_at_center(atlas, item.y + item.h * 0.5f0, 13.0f0; bold = true)
        draw_run_centered!(list, atlas, item.x + item.w * 0.5f0, ib, SEG_NAME[i], 13.0f0, col; bold = true, tracking = 1.2f0)
    end

    draw_kicker!(list, atlas, lay.meters[1].x, lay.meters[1].y - 16.0f0, "PROPELLANT", C_DIM; size = 12.0f0, tracking = 1.6f0)
    draw_icon!(list, ICON_FUEL, lay.meters[1].x + 108.0f0, lay.meters[1].y - 28.0f0, 16.0f0, C_AMBER)
    for i in 1:3
        r = lay.meters[i]
        col = METER_COLOR[i]
        v = app.meter[i].value
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 12.0f0), Fill(rgba(8, 14, 26, 170)))
        fill_h = max(v * (r.h - 8.0f0), 0.0f0)
        fy = r.y + r.h - 4.0f0 - fill_h
        fill_h > 2.0f0 && draw!(list, RoundedRect(r.x + 4.0f0, fy, r.w - 8.0f0, fill_h, 8.0f0), Fill(with_alpha(col, 0xb0)))
        draw_fixed_at!(list, atlas, r.x + 6.0f0, r.y + 20.0f0, v * 100.0f0, 13.0f0, C_INK)
        nb = r.y + r.h + 20.0f0
        draw_run_centered!(list, atlas, r.x + r.w * 0.5f0, nb, METER_NAME[i], 12.0f0, C_SOFT; bold = true, tracking = 1.0f0)
    end

    ease_vals = (app.ease_lin.value, app.ease_sm.value, app.ease_out.value)
    draw_kicker!(list, atlas, lay.ease[1].x, lay.ease[1].y - 22.0f0, "EASING  ·  MARKER AT T = 0.25", C_DIM; size = 12.0f0, tracking = 1.4f0)
    for i in 1:3
        r = lay.ease[i]
        kind = EASE_KIND[i]
        col = EASE_COLOR[i]
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 10.0f0), Fill(rgba(8, 14, 26, 140)))
        draw_run!(list, atlas, r.x + 12.0f0, r.y + 22.0f0, EASE_NAME[i], 13.0f0, col; bold = true, tracking = 0.6f0)
        plot = Rect(r.x + 148.0f0, r.y + 8.0f0, min(300.0f0, r.w * 0.34f0), r.h - 16.0f0)
        build_ease!(app.path_ease, kind, plot.x, plot.y, plot.w, plot.h)
        draw_path!(list, app.path_ease, Stroke(with_alpha(col, 0x40), 4.0f0))
        draw_path!(list, app.path_ease, Stroke(col, 1.7f0))
        sample = ease_sample(kind, 0.25f0)
        mx = plot.x + 0.25f0 * plot.w
        my = plot.y + plot.h - sample * plot.h
        draw!(list, Line(mx, plot.y, mx, plot.y + plot.h), Stroke(rgba(255, 255, 255, 36), 1.0f0))
        draw!(list, Circle(mx, my, 3.4f0), Fill(C_INK))
        draw_fixed_at!(list, atlas, plot.x + plot.w + 12.0f0, r.y + 24.0f0, sample, 16.0f0, col)
        bar = Rect(plot.x + plot.w + 84.0f0, r.y + 16.0f0, max(r.x + r.w - (plot.x + plot.w + 100.0f0), 40.0f0), 14.0f0)
        draw!(list, RoundedRect(bar.x, bar.y, bar.w, bar.h, 7.0f0), Fill(rgba(20, 30, 48, 200)))
        fw = max(ease_vals[i] * bar.w, 0.0f0)
        fw > 1.0f0 && draw!(list, RoundedRect(bar.x, bar.y, fw, bar.h, 7.0f0), Fill(with_alpha(col, 0xcc)))
        draw_fixed_at!(list, atlas, bar.x, r.y + 46.0f0, ease_vals[i], 12.0f0, C_DIM)
    end

    for i in 1:3
        r = lay.cards[i]
        hov = app.card_h[i].value
        prs = app.card_p[i].value
        lift = hov * 7.0f0 - prs * 4.0f0
        shrink = prs * 6.0f0
        card = Rect(r.x, r.y - lift, r.w, max(r.h - shrink, 48.0f0))
        glow_a = round(Int, 28.0f0 + 70.0f0 * hov)
        glow_a = clamp(glow_a, 0, 255)
        draw!(list, GlowRect(card.x - 4.0f0, card.y - 2.0f0, card.w + 8.0f0, card.h + 12.0f0,
                             16.0f0, 8.0f0 + 14.0f0 * hov, 1.0f0, false),
              Fill(rgba(56, 189, 248, glow_a)))
        elev = hov > 0.5f0 ? ELEV_LG : ELEV_SM
        border_a = round(Int, 50.0f0 + 140.0f0 * hov)
        paint_panel!(list, app, card, elev;
                     top = mix_color(rgba(18, 30, 52), rgba(28, 58, 92), hov),
                     bot = rgba(8, 14, 26),
                     angle = 0.3f0, radius = 14.0f0,
                     inset_a = round(Int, 40.0f0 + 140.0f0 * prs),
                     inset_w = 1.1f0 + prs * 1.4f0,
                     border = rgba(186, 230, 255, clamp(border_a, 0, 255)),
                     border2 = rgba(186, 230, 255, 24))
        name = _motion_name(hov, prs)
        draw_kicker!(list, atlas, card.x + 16.0f0, card.y + 32.0f0, name, hov > 0.55f0 ? C_CYAN : C_MUTED;
                     size = 13.0f0, tracking = 1.6f0)
        note_b = card.y + min(64.0f0, card.h - 28.0f0)
        note_b > card.y + 40.0f0 && draw_run!(list, atlas, card.x + 16.0f0, note_b, _motion_note(name), 13.0f0, C_SOFT)
        if card.h > 110.0f0
            bar = Rect(card.x + 16.0f0, card.y + card.h - 28.0f0, card.w - 32.0f0, 8.0f0)
            draw!(list, RoundedRect(bar.x, bar.y, bar.w, bar.h, 4.0f0), Fill(rgba(20, 32, 52, 220)))
            fw = max((0.25f0 + 0.7f0 * hov) * bar.w, 4.0f0)
            draw!(list, RoundedRect(bar.x, bar.y, fw, bar.h, 4.0f0), Fill(hov > 0.55f0 ? C_CYAN : C_DIM))
        end
    end
    return nothing
end

function _draw_type_panel!(list::DrawList, atlas::SDFFontAtlas, app::StudioApp, panel::Rect)::Nothing
    paint_panel!(list, app, panel, ELEV_LG;
                 top = rgba(16, 22, 40), bot = rgba(7, 10, 20),
                 angle = 0.15f0, radius = 22.0f0, inset_a = 100,
                 border = rgba(196, 210, 230, 90), border2 = rgba(196, 210, 230, 18))
    x = panel.x + 28.0f0
    inner = panel.w - 56.0f0
    draw_kicker!(list, atlas, x, panel.y + 34.0f0, "TYPE SPECIMEN", C_CYAN; size = 12.0f0, tracking = 2.2f0)
    draw_run!(list, atlas, x, panel.y + 70.0f0, "Tracking and baselines", 24.0f0, C_INK; bold = true)

    draw_kicker!(list, atlas, x, panel.y + 112.0f0, "TRACKING", C_DIM; size = 12.0f0, tracking = 1.6f0)
    for i in 1:4
        base = panel.y + 146.0f0 + Float32(i - 1) * 36.0f0
        tr = TRACK_VAL[i]
        draw_run!(list, atlas, x, base, TRACK_LABEL[i], 13.0f0, C_DIM; mono = true)
        draw_run!(list, atlas, x + 36.0f0, base, "ORBITAL", 22.0f0, C_INK; tracking = tr, bold = true)
        width_px = round(Int32, measure_text_width(atlas, "ORBITAL", 22.0f0; tracking = tr, bold = true))
        nx = x + inner - 72.0f0
        draw_int_at!(list, atlas, nx, base, width_px, 14.0f0, C_MUTED)
        draw_run!(list, atlas, nx + measure_int_width(atlas, width_px, 14.0f0) + 4.0f0, base, "px", 12.0f0, C_DIM)
    end

    rule = panel.y + 392.0f0
    draw_kicker!(list, atlas, x, rule - 78.0f0, "SHARED BASELINE", C_DIM; size = 12.0f0, tracking = 1.6f0)
    draw!(list, Line(x, rule, x + inner, rule), Stroke(rgba(103, 232, 249, 120), 1.0f0))
    pen = x
    for i in 1:4
        sz = AG_SIZE[i]
        draw_run!(list, atlas, pen, rule, "Ag", sz, i == 4 ? C_INK : C_SOFT; bold = i >= 3)
        pen += measure_text_width(atlas, "Ag", sz; bold = i >= 3) + 22.0f0
    end
    draw_run!(list, atlas, x, rule + 36.0f0, "text_top_at_baseline", 13.0f0, C_DIM)

    center = panel.y + 530.0f0
    draw_kicker!(list, atlas, x, center - 48.0f0, "CAPITAL HEIGHT", C_DIM; size = 12.0f0, tracking = 1.6f0)
    draw!(list, Line(x, center, x + inner, center), Stroke(rgba(251, 191, 36, 110), 1.0f0))
    cap = 32.0f0
    b_bold = text_baseline_at_center(atlas, center, cap; bold = true)
    b_reg = text_baseline_at_center(atlas, center, cap; bold = false)
    draw_run!(list, atlas, x, b_bold, "HOTEL", cap, C_INK; bold = true)
    draw_run!(list, atlas, x + 190.0f0, b_reg, "hotel", cap, C_SOFT)
    draw_run!(list, atlas, x + 360.0f0, b_bold, "Hy", cap, C_CYAN; bold = true)
    draw_run!(list, atlas, x, center + 40.0f0, "text_baseline_at_center", 13.0f0, C_DIM)

    pair_b = panel.y + 620.0f0
    draw_kicker!(list, atlas, x, pair_b, "VALUE AND UNIT", C_DIM; size = 12.0f0, tracking = 1.6f0)
    row1 = pair_b + 48.0f0
    row2 = pair_b + 108.0f0
    draw!(list, Line(x, row1, x + inner * 0.72f0, row1), Stroke(rgba(255, 255, 255, 28), 1.0f0))
    draw!(list, Line(x, row2, x + inner * 0.72f0, row2), Stroke(rgba(255, 255, 255, 28), 1.0f0))
    draw_pair!(list, atlas, x, row1, "18 420", "kg", 36.0f0, 16.0f0, C_INK, C_CYAN)
    draw_pair!(list, atlas, x + 250.0f0, row1, "62.40", "%", 36.0f0, 16.0f0, C_INK, C_AMBER)
    draw_pair!(list, atlas, x, row2, "1.84", "km/s", 36.0f0, 16.0f0, C_INK, C_TEAL)
    draw_pair!(list, atlas, x + 250.0f0, row2, "00:42", "min", 36.0f0, 16.0f0, C_INK, C_VIOLET)

    word_b = panel.y + panel.h - 86.0f0
    if word_b > row2 + 96.0f0
        draw_kicker!(list, atlas, x, word_b - 72.0f0, "DISPLAY TRACKING 14", C_DIM; size = 12.0f0, tracking = 1.6f0)
        draw_run_centered!(list, atlas, panel.x + panel.w * 0.5f0, word_b, "KEPLER", 56.0f0, C_INK;
                           bold = true, tracking = 12.0f0)
    end
    foot = panel.y + panel.h - 24.0f0
    draw_run!(list, atlas, x, foot, "Proportional", 13.0f0, C_DIM)
    mono_w = measure_text_width(atlas, "Monospace", 13.0f0; mono = true)
    draw_run!(list, atlas, x + inner - mono_w, foot, "Monospace", 13.0f0, C_MUTED; mono = true)
    return nothing
end
