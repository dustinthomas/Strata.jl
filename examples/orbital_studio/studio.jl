# Orbital Studio drawing core. Views are included below the helpers they call.

using Strata

const STUDIO_STARS = 128
const STUDIO_SPARK_N = 24

const C_INK = rgba(236, 244, 255)
const C_SOFT = rgba(198, 214, 232)
const C_MUTED = rgba(148, 172, 198)
const C_DIM = rgba(96, 118, 146)
const C_CYAN = rgba(103, 232, 249)
const C_SKY = rgba(56, 189, 248)
const C_TEAL = rgba(45, 212, 191)
const C_AMBER = rgba(251, 191, 36)
const C_VIOLET = rgba(167, 139, 250)
const C_ROSE = rgba(251, 113, 133)
const C_LINE = rgba(150, 190, 220, 36)

const TAB_NAMES = ("OVERVIEW", "SURFACES", "VECTOR", "MOTION")
const KPI_ICONS = (ICON_PACKAGE, ICON_FUEL, ICON_ROUTE, ICON_ROCKET)
const KPI_KICK = ("PAYLOAD", "PROPELLANT", "DELTA V", "WINDOW")
const KPI_VALUE = ("18 420", "62.40", "1.84", "00:42")
const KPI_UNIT = ("kg", "%", "km/s", "min")
const KPI_NOTE = (
    "Wet mass, fairing on",
    "Usable after TLI",
    "Left in the budget",
    "Until the next window",
)
const KPI_TOP = (
    rgba(26, 58, 92),
    rgba(78, 54, 22),
    rgba(18, 64, 70),
    rgba(52, 40, 96),
)
const KPI_BOT = (
    rgba(9, 18, 34),
    rgba(26, 16, 10),
    rgba(8, 22, 28),
    rgba(16, 12, 34),
)
const KPI_ACCENT = (C_CYAN, C_AMBER, C_TEAL, C_VIOLET)
const ELEV_NAMES = ("ELEV_NONE", "ELEV_SM", "ELEV_MD", "ELEV_LG")
const ELEVS = (ELEV_NONE, ELEV_SM, ELEV_MD, ELEV_LG)
const SURFACE_HEADER = 72.0f0
const SURFACE_LABEL_H = 26.0f0
const SURFACE_PAD = 20.0f0

struct Geom
    w::Float32
    h::Float32
    bar::Rect
    content::Rect
    tab_x::Float32
    tab_y::Float32
    tab_w::Float32
    tab_h::Float32
    tab_gap::Float32
end

mutable struct StudioApp
    backend::String
    view::Int
    view_drawn::Int
    time::Float32
    dt::Float32
    theme::Theme
    tokens::ThemeTokens
    enter::ScalarTransition
    tab_t::ScalarTransition
    tab_hover::Vector{ScalarTransition}
    hover_tab::Int
    seg::Int
    seg_t::ScalarTransition
    tog::Vector{Bool}
    tog_t::Vector{ScalarTransition}
    meter::Vector{ScalarTransition}
    ease_lin::ScalarTransition
    ease_sm::ScalarTransition
    ease_out::ScalarTransition
    card_h::Vector{ScalarTransition}
    card_p::Vector{ScalarTransition}
    reveal::ScalarTransition
    hover_card::Int
    path_orbit::VectorPath
    path_xfer::VectorPath
    path_quad::VectorPath
    path_wave::VectorPath
    path_wedge::VectorPath
    path_hex::VectorPath
    path_gem::VectorPath
    path_ring::VectorPath
    path_hero::VectorPath
    path_ease::VectorPath
    path_spark::VectorPath
    star_x::Vector{Float32}
    star_y::Vector{Float32}
    star_z::Vector{Float32}
    star_p::Vector{Float32}
    spark::Vector{Float32}
end

function StudioApp(view::Int, backend::String = "OPENGL")
    th = starship_theme()
    tk = with_tokens(theme_tokens(th);
        shadow_color = rgba(0, 0, 0, 196),
        shadow_blur_sm = 8.0f0,
        shadow_blur_md = 16.0f0,
        shadow_blur_lg = 26.0f0,
        glow_color = rgba(56, 189, 248, 96),
        glow_blur = 16.0f0,
    )
    n = STUDIO_STARS
    sx = Vector{Float32}(undef, n)
    sy = Vector{Float32}(undef, n)
    sz = Vector{Float32}(undef, n)
    sp = Vector{Float32}(undef, n)
    s = UInt32(0x51eda713)
    for i in 1:n
        s = s * UInt32(1664525) + UInt32(1013904223)
        sx[i] = Float32(s >> 8) * (1.0f0 / 16777216.0f0)
        s = s * UInt32(1664525) + UInt32(1013904223)
        sy[i] = Float32(s >> 8) * (1.0f0 / 16777216.0f0)
        s = s * UInt32(1664525) + UInt32(1013904223)
        sz[i] = 0.25f0 + 0.75f0 * (Float32(s >> 8) * (1.0f0 / 16777216.0f0))
        s = s * UInt32(1664525) + UInt32(1013904223)
        sp[i] = Float32(s >> 8) * (1.0f0 / 16777216.0f0) * 6.2831855f0
    end
    spark = Vector{Float32}(undef, 4 * STUDIO_SPARK_N)
    for series in 0:3
        for i in 1:STUDIO_SPARK_N
            t = Float32(i) / Float32(STUDIO_SPARK_N)
            base = 0.28f0 + 0.55f0 * t
            wob = 0.10f0 * sin(t * (8.0f0 + Float32(series)) + Float32(series) * 1.3f0)
            spark[series * STUDIO_SPARK_N + i] = clamp(base + wob, 0.08f0, 0.96f0)
        end
    end
    v = clamp(view, 1, 4)
    return StudioApp(
        backend, v, v, 0.0f0, 0.016f0, th, tk,
        ScalarTransition(0.0f0),
        ScalarTransition(Float32(v - 1)),
        [ScalarTransition(0.0f0) for _ in 1:4],
        0,
        2,
        ScalarTransition(1.0f0),
        Bool[true, false, true],
        [ScalarTransition(1.0f0), ScalarTransition(0.0f0), ScalarTransition(1.0f0)],
        [ScalarTransition(0.0f0), ScalarTransition(0.0f0), ScalarTransition(0.0f0)],
        ScalarTransition(0.0f0),
        ScalarTransition(0.0f0),
        ScalarTransition(0.0f0),
        [ScalarTransition(0.0f0), ScalarTransition(1.0f0), ScalarTransition(0.0f0)],
        [ScalarTransition(0.0f0), ScalarTransition(0.0f0), ScalarTransition(1.0f0)],
        ScalarTransition(0.0f0),
        0,
        VectorPath(96), VectorPath(48), VectorPath(40), VectorPath(96),
        VectorPath(24), VectorPath(12), VectorPath(8), VectorPath(80),
        VectorPath(48), VectorPath(80), VectorPath(48),
        sx, sy, sz, sp, spark,
    )
end

@inline function mix_color(a::ColorRGBA, b::ColorRGBA, t::Float32)::ColorRGBA
    u = clamp(t, 0.0f0, 1.0f0)
    s = 1.0f0 - u
    return rgba(
        Int(round(Float32(color_r(a)) * s + Float32(color_r(b)) * u)),
        Int(round(Float32(color_g(a)) * s + Float32(color_g(b)) * u)),
        Int(round(Float32(color_b(a)) * s + Float32(color_b(b)) * u)),
        Int(round(Float32(color_a(a)) * s + Float32(color_a(b)) * u)),
    )
end

function make_geom(w::Float32, h::Float32)::Geom
    pad = w >= 1700.0f0 ? 24.0f0 : 16.0f0
    bar = Rect(pad, 16.0f0, max(w - 2.0f0 * pad, 64.0f0), 68.0f0)
    top = bar.y + bar.h + 16.0f0
    bottom = 36.0f0
    content = Rect(pad, top, bar.w, max(h - top - bottom, 80.0f0))
    tab_w = 138.0f0
    tab_h = 34.0f0
    tab_gap = 8.0f0
    tab_x = bar.x + 300.0f0
    tab_y = bar.y + (bar.h - tab_h) * 0.5f0
    return Geom(w, h, bar, content, tab_x, tab_y, tab_w, tab_h, tab_gap)
end

@inline function tab_rect(g::Geom, i::Int)::Rect
    x = g.tab_x + Float32(i - 1) * (g.tab_w + g.tab_gap)
    return Rect(x, g.tab_y, g.tab_w, g.tab_h)
end

@inline function inset_rect(r::Rect, m::Float32)::Rect
    return Rect(r.x + m, r.y + m, max(r.w - 2.0f0 * m, 0.0f0), max(r.h - 2.0f0 * m, 0.0f0))
end

@inline function offset_rect(r::Rect, dy::Float32)::Rect
    return Rect(r.x, r.y + dy, r.w, r.h)
end

function paint_panel!(list::DrawList, app::StudioApp, r::Rect, elev::ElevationLevel;
                      top::ColorRGBA, bot::ColorRGBA,
                      angle::Float32 = 0.0f0,
                      border::ColorRGBA = rgba(176, 214, 240, 120),
                      border2::ColorRGBA = rgba(176, 214, 240, 28),
                      bw::Float32 = 1.15f0,
                      inset_a::Int = 96,
                      inset_w::Float32 = 1.2f0,
                      radius::Float32 = 16.0f0)::Nothing
    if r.w < 4.0f0 || r.h < 4.0f0
        return nothing
    end
    body = GradientFill(top, bot, angle, true)
    stroke = GradientStroke(border, border2, bw, angle)
    inset = GradientStroke(rgba(255, 255, 255, inset_a), rgba(255, 255, 255, 0), inset_w, 0.0f0)
    paint = PanelPaint(app.theme; tokens = app.tokens, elevation = elev,
                       body = body, border = stroke, inset = inset)
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, radius), paint)
    return nothing
end

function studio_glass(; blur::Float32 = 18.0f0, glow::Float32 = 0.0f0,
                      tint_a::Int = 78, radius::Float32 = 18.0f0,
                      reuse::Bool = false)::GlassStyle
    ga = glow > 0.0f0 ? 88 : 0
    return GlassStyle(;
        tint = rgba(8, 16, 32, tint_a),
        blur_radius = blur,
        saturation = 1.45f0,
        grain = 0.02f0,
        radius = radius,
        border_hi = rgba(226, 246, 255, 190),
        border_lo = rgba(120, 180, 210, 36),
        border_width = 1.25f0,
        shadow_color = rgba(0, 0, 0, 130),
        shadow_blur = 20.0f0,
        shadow_dx = 0.0f0,
        shadow_dy = 8.0f0,
        shadow_spread = 0.0f0,
        glow_color = rgba(56, 189, 248, ga),
        glow_blur = glow > 0.0f0 ? 18.0f0 : 0.0f0,
        glow_spread = 0.0f0,
        fallback_alpha = 0xcc,
        blur_quality = 0x00,
        reuse_backdrop = reuse,
    )
end

function draw_run!(list::DrawList, atlas::SDFFontAtlas, x::Float32, baseline::Float32,
                   text::String, size::Float32, color::ColorRGBA;
                   tracking::Float32 = 0.0f0, bold::Bool = false, mono::Bool = false)::Float32
    y = text_top_at_baseline(atlas, baseline, size)
    return draw_sdf_text!(list, atlas, x, y, text, size, color;
                          tracking = tracking, bold = bold, mono = mono)
end

function draw_run_centered!(list::DrawList, atlas::SDFFontAtlas, cx::Float32, baseline::Float32,
                            text::String, size::Float32, color::ColorRGBA;
                            tracking::Float32 = 0.0f0, bold::Bool = false, mono::Bool = false)::Float32
    tw = measure_text_width(atlas, text, size; tracking = tracking, bold = bold, mono = mono)
    return draw_run!(list, atlas, cx - 0.5f0 * tw, baseline, text, size, color;
                     tracking = tracking, bold = bold, mono = mono)
end

function draw_pair!(list::DrawList, atlas::SDFFontAtlas, x::Float32, baseline::Float32,
                    value::String, unit::String, vs::Float32, us::Float32,
                    vc::ColorRGBA, uc::ColorRGBA)::Float32
    x2 = draw_run!(list, atlas, x, baseline, value, vs, vc; bold = true)
    return draw_run!(list, atlas, x2 + 8.0f0, baseline, unit, us, uc)
end

function draw_pair_centered!(list::DrawList, atlas::SDFFontAtlas, cx::Float32, baseline::Float32,
                             value::String, unit::String, vs::Float32, us::Float32,
                             vc::ColorRGBA, uc::ColorRGBA)::Nothing
    w1 = measure_text_width(atlas, value, vs; bold = true)
    w2 = measure_text_width(atlas, unit, us)
    x = cx - 0.5f0 * (w1 + 8.0f0 + w2)
    draw_pair!(list, atlas, x, baseline, value, unit, vs, us, vc, uc)
    return nothing
end

function draw_kicker!(list::DrawList, atlas::SDFFontAtlas, x::Float32, baseline::Float32,
                      text::String, color::ColorRGBA; size::Float32 = 12.0f0,
                      tracking::Float32 = 2.1f0)::Float32
    return draw_run!(list, atlas, x, baseline, text, size, color; tracking = tracking, bold = true)
end

function draw_int_at!(list::DrawList, atlas::SDFFontAtlas, x::Float32, baseline::Float32,
                      val::Int32, size::Float32, color::ColorRGBA)::Float32
    y = text_top_at_baseline(atlas, baseline, size)
    return draw_sdf_int!(list, atlas, x, y, val, size, color)
end

function draw_fixed_at!(list::DrawList, atlas::SDFFontAtlas, x::Float32, baseline::Float32,
                        val::Float32, size::Float32, color::ColorRGBA)::Float32
    y = text_top_at_baseline(atlas, baseline, size)
    return draw_sdf_fixed2!(list, atlas, x, y, val, size, color)
end

function cubic_point(p0::Vec2, c1::Vec2, c2::Vec2, p1::Vec2, t::Float32)::Vec2
    u = 1.0f0 - t
    uu = u * u
    tt = t * t
    return (uu * u) * p0 + (3.0f0 * uu * t) * c1 + (3.0f0 * u * tt) * c2 + (tt * t) * p1
end

function build_partial_cubic!(path::VectorPath, p0::Vec2, c1::Vec2, c2::Vec2, p1::Vec2,
                              t::Float32, segments::Int)::Nothing
    move_to!(path, p0)
    shown = clamp(t, 0.0f0, 1.0f0)
    if shown >= 0.999f0
        cubic_to!(path, c1, c2, p1, segments)
        return nothing
    end
    n = max(shown > 0.02f0 ? 2 : 0, round(Int, segments * shown))
    for i in 1:n
        line_to!(path, cubic_point(p0, c1, c2, p1, shown * Float32(i) / Float32(n)))
    end
    return nothing
end

const KAPPA = 0.5522848f0

function build_ellipse!(path::VectorPath, cx::Float32, cy::Float32, rx::Float32, ry::Float32,
                        segments::Int)::Nothing
    move_to!(path, Vec2(cx + rx, cy))
    cubic_to!(path, Vec2(cx + rx, cy + ry * KAPPA), Vec2(cx + rx * KAPPA, cy + ry), Vec2(cx, cy + ry), segments)
    cubic_to!(path, Vec2(cx - rx * KAPPA, cy + ry), Vec2(cx - rx, cy + ry * KAPPA), Vec2(cx - rx, cy), segments)
    cubic_to!(path, Vec2(cx - rx, cy - ry * KAPPA), Vec2(cx - rx * KAPPA, cy - ry), Vec2(cx, cy - ry), segments)
    cubic_to!(path, Vec2(cx + rx * KAPPA, cy - ry), Vec2(cx + rx, cy - ry * KAPPA), Vec2(cx + rx, cy), segments)
    close_path!(path)
    return nothing
end

function build_wedge!(path::VectorPath, cx::Float32, cy::Float32, radius::Float32,
                      a0::Float32, a1::Float32, segs::Int)::Nothing
    move_to!(path, Vec2(cx, cy))
    for i in 0:segs
        a = a0 + (a1 - a0) * Float32(i) / Float32(segs)
        line_to!(path, Vec2(cx + radius * cos(a), cy + radius * sin(a)))
    end
    close_path!(path)
    return nothing
end

function build_hex!(path::VectorPath, cx::Float32, cy::Float32, radius::Float32)::Nothing
    a0 = -1.5707963f0
    move_to!(path, Vec2(cx + radius * cos(a0), cy + radius * sin(a0)))
    for i in 1:5
        a = a0 + Float32(i) * 1.0471976f0
        line_to!(path, Vec2(cx + radius * cos(a), cy + radius * sin(a)))
    end
    close_path!(path)
    return nothing
end

function build_diamond!(path::VectorPath, cx::Float32, cy::Float32, rx::Float32, ry::Float32)::Nothing
    move_to!(path, Vec2(cx, cy - ry))
    line_to!(path, Vec2(cx + rx, cy))
    line_to!(path, Vec2(cx, cy + ry))
    line_to!(path, Vec2(cx - rx, cy))
    close_path!(path)
    return nothing
end

function build_arc!(path::VectorPath, cx::Float32, cy::Float32, radius::Float32,
                    a0::Float32, a1::Float32, segs::Int)::Nothing
    move_to!(path, Vec2(cx + radius * cos(a0), cy + radius * sin(a0)))
    for i in 1:segs
        a = a0 + (a1 - a0) * Float32(i) / Float32(segs)
        line_to!(path, Vec2(cx + radius * cos(a), cy + radius * sin(a)))
    end
    return nothing
end

function build_wave!(path::VectorPath, x::Float32, y::Float32, w::Float32, h::Float32,
                     time::Float32, n::Int)::Nothing
    for i in 0:n-1
        u = Float32(i) / Float32(max(n - 1, 1))
        s = 0.50f0 + 0.30f0 * sin(u * 16.0f0 + time * 1.35f0) + 0.10f0 * sin(u * 37.0f0 - time * 2.1f0)
        p = Vec2(x + u * w, y + clamp(s, 0.06f0, 0.94f0) * h)
        i == 0 ? move_to!(path, p) : line_to!(path, p)
    end
    return nothing
end

function build_spark!(path::VectorPath, samples::Vector{Float32}, series::Int,
                      x::Float32, y::Float32, w::Float32, h::Float32)::Nothing
    n = STUDIO_SPARK_N
    base = series * n
    y0 = y + h - (1.0f0 - samples[base + 1]) * h
    move_to!(path, Vec2(x, y0))
    for i in 2:n
        u = Float32(i - 1) / Float32(n - 1)
        yy = y + h - (1.0f0 - samples[base + i]) * h
        line_to!(path, Vec2(x + u * w, yy))
    end
    return nothing
end

function ease_sample(kind::Int, t::Float32)::Float32
    u = clamp(t, 0.0f0, 1.0f0)
    if kind == 1
        return u
    elseif kind == 3
        return 1.0f0 - (1.0f0 - u) * (1.0f0 - u) * (1.0f0 - u)
    end
    return u * u * (3.0f0 - 2.0f0 * u)
end

function build_ease!(path::VectorPath, kind::Int, x::Float32, y::Float32, w::Float32, h::Float32)::Nothing
    move_to!(path, Vec2(x, y + h - ease_sample(kind, 0.0f0) * h))
    n = 32
    for i in 1:n
        t = Float32(i) / Float32(n)
        line_to!(path, Vec2(x + t * w, y + h - ease_sample(kind, t) * h))
    end
    return nothing
end

function row_of(g::Geom, index::Int, header_h::Float32)::Rect
    gap = 14.0f0
    body_y = g.content.y + header_h
    body_h = g.content.h - header_h
    row_h = (body_h - 2.0f0 * gap) / 3.0f0
    y = body_y + Float32(index) * (row_h + gap)
    return Rect(g.content.x, y, g.content.w, row_h)
end

function cell_of(row::Rect, n::Int, i::Int, label_h::Float32, pad::Float32)::Rect
    plate = plate_of(row, label_h)
    cw = (plate.w - pad * Float32(n + 1)) / Float32(n)
    ch = max(plate.h - 2.0f0 * pad, 8.0f0)
    x = plate.x + pad + Float32(i) * (cw + pad)
    return Rect(x, plate.y + pad, max(cw, 4.0f0), ch)
end

function plate_of(row::Rect, label_h::Float32)::Rect
    return Rect(row.x, row.y + label_h, row.w, max(row.h - label_h, 8.0f0))
end

function latch_view!(app::StudioApp)::Nothing
    if app.view == app.view_drawn
        return nothing
    end
    app.view_drawn = app.view
    app.enter = ScalarTransition(0.0f0)
    if app.view == 3
        app.reveal = ScalarTransition(0.0f0)
    elseif app.view == 4
        app.meter[1] = ScalarTransition(0.0f0)
        app.meter[2] = ScalarTransition(0.0f0)
        app.meter[3] = ScalarTransition(0.0f0)
        app.ease_lin = ScalarTransition(0.0f0)
        app.ease_sm = ScalarTransition(0.0f0)
        app.ease_out = ScalarTransition(0.0f0)
    end
    return nothing
end

function step_studio!(app::StudioApp, input::InputState, dt::Float32, ::Float32, ::Float32)::Nothing
    app.dt = clamp(dt, 0.0f0, 0.05f0)
    app.time += app.dt
    k = input.last_key
    if k == KEY_1
        app.view = 1
    elseif k == KEY_2
        app.view = 2
    elseif k == KEY_3
        app.view = 3
    elseif k == KEY_4
        app.view = 4
    end
    return nothing
end

function draw_backdrop!(list::DrawList, app::StudioApp, g::Geom)::Nothing
    w = g.w
    h = g.h
    draw!(list, RoundedRect(0.0f0, 0.0f0, w, h, 0.0f0),
          GradientFill(rgba(12, 20, 38), rgba(4, 7, 14), 0.42f0, true))
    ox = w * (0.18f0 + 0.02f0 * sin(app.time * 0.17f0))
    oy = h * (0.28f0 + 0.015f0 * cos(app.time * 0.13f0))
    draw!(list, GlowRect(ox - 260.0f0, oy - 180.0f0, 520.0f0, 360.0f0, 160.0f0, 70.0f0, 10.0f0, false),
          Fill(rgba(16, 84, 140, 42)))
    vx = w * (0.78f0 + 0.015f0 * cos(app.time * 0.11f0))
    vy = h * (0.72f0 + 0.02f0 * sin(app.time * 0.09f0))
    draw!(list, GlowRect(vx - 240.0f0, vy - 160.0f0, 460.0f0, 300.0f0, 140.0f0, 64.0f0, 8.0f0, false),
          Fill(rgba(88, 42, 140, 34)))
    draw!(list, GlowRect(-80.0f0, h - 200.0f0, w + 160.0f0, 240.0f0, 80.0f0, 36.0f0, 0.0f0, false),
          Fill(rgba(10, 36, 64, 28)))
    if app.view == 2
        band = plate_of(row_of(g, 2, SURFACE_HEADER), SURFACE_LABEL_H)
        draw!(list, RoundedRect(band.x, band.y, band.w, band.h, 18.0f0),
              GradientFill(rgba(236, 72, 153), rgba(34, 211, 238), 1.5707963f0, true))
        draw!(list, Circle(band.x + band.w * 0.22f0, band.y + band.h * 0.45f0, 70.0f0),
              Fill(rgba(251, 191, 36, 150)))
        draw!(list, Circle(band.x + band.w * 0.62f0, band.y + band.h * 0.62f0, 90.0f0),
              Fill(rgba(99, 102, 241, 130)))
        draw!(list, Circle(band.x + band.w * 0.84f0, band.y + band.h * 0.30f0, 54.0f0),
              Fill(rgba(255, 255, 255, 90)))
    end
    for i in 1:STUDIO_STARS
        z = app.star_z[i]
        x = mod(app.star_x[i] + app.time * (0.004f0 + 0.012f0 * z), 1.0f0) * w
        y = mod(app.star_y[i] + app.time * 0.0016f0 * z, 1.0f0) * h
        tw = 0.62f0 + 0.38f0 * sin(app.time * (0.8f0 + z) + app.star_p[i])
        a = clamp(round(Int, (90.0f0 + 150.0f0 * z) * tw), 0, 255)
        rad = 0.6f0 + 1.35f0 * z
        col = z > 0.8f0 ? rgba(236, 246, 255, a) : rgba(186, 210, 235, a)
        draw!(list, Circle(x, y, rad), Fill(col))
        if z > 0.93f0
            draw!(list, Rect(x - 3.0f0, y - 0.5f0, 6.0f0, 1.0f0), Fill(rgba(255, 255, 255, min(a, 180))))
            draw!(list, Rect(x - 0.5f0, y - 3.0f0, 1.0f0, 6.0f0), Fill(rgba(255, 255, 255, min(a, 180))))
        end
    end
    return nothing
end

function handle_tabs!(app::StudioApp, ui::UIContext, g::Geom)::Nothing
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    app.hover_tab = 0
    for i in 1:4
        if hit_test(tab_rect(g, i), mp)
            app.hover_tab = i
            ui.input.mouse_clicked && (app.view = i)
        end
    end
    return nothing
end

function draw_topbar!(list::DrawList, app::StudioApp, ui::UIContext, g::Geom)::Nothing
    atlas = ui.atlas
    bar = g.bar
    paint_panel!(list, app, bar, ELEV_MD;
                 top = rgba(18, 30, 52), bot = rgba(8, 14, 26),
                 angle = 0.2f0, radius = 18.0f0, inset_a = 110)
    iy = bar.y + (bar.h - 22.0f0) * 0.5f0
    draw_icon!(list, ICON_ROCKET, bar.x + 18.0f0, iy, 22.0f0, C_CYAN)
    base = text_baseline_at_center(atlas, bar.y + bar.h * 0.5f0, 18.0f0; bold = true)
    draw_run!(list, atlas, bar.x + 48.0f0, base, "AURORA", 18.0f0, C_INK; bold = true, tracking = 1.2f0)
    sub_base = text_baseline_at_center(atlas, bar.y + bar.h * 0.5f0 + 1.0f0, 12.0f0; bold = true)
    draw_kicker!(list, atlas, bar.x + 156.0f0, sub_base, "ORBITAL STUDIO", C_MUTED; size = 12.0f0, tracking = 1.4f0)

    pill = Rect(g.tab_x + app.tab_t.value * (g.tab_w + g.tab_gap), g.tab_y, g.tab_w, g.tab_h)
    draw!(list, RoundedRect(pill.x, pill.y, pill.w, pill.h, 12.0f0),
          GradientFill(rgba(186, 240, 255), rgba(56, 189, 248), 1.2f0, true))
    for i in 1:4
        tr = tab_rect(g, i)
        hot = app.tab_hover[i].value
        selected = i == app.view
        col = selected ? rgba(8, 18, 32) : mix_color(C_MUTED, C_INK, hot)
        cy = tr.y + tr.h * 0.5f0
        tb = text_baseline_at_center(atlas, cy, 12.5f0; bold = true)
        draw_run_centered!(list, atlas, tr.x + tr.w * 0.5f0, tb, TAB_NAMES[i], 12.5f0, col;
                           tracking = 1.35f0, bold = true)
    end

    right = bar.x + bar.w - 18.0f0
    gpu = app.backend
    gw = measure_text_width(atlas, gpu, 12.0f0; bold = true, tracking = 1.1f0) + 36.0f0
    gh = 26.0f0
    gx = right - gw
    gy = bar.y + (bar.h - gh) * 0.5f0
    draw!(list, RoundedRect(gx, gy, gw, gh, 13.0f0), Fill(rgba(14, 165, 233, 36)))
    draw!(list, RoundedRect(gx, gy, gw, gh, 13.0f0), Stroke(rgba(103, 232, 249, 140), 1.0f0))
    gb = text_baseline_at_center(atlas, gy + gh * 0.5f0, 12.0f0; bold = true)
    draw_run_centered!(list, atlas, gx + gw * 0.5f0, gb, gpu, 12.0f0, C_CYAN; bold = true, tracking = 1.1f0)
    right = gx - 16.0f0

    ver = "STRATA UI"
    vw = measure_text_width(atlas, ver, 12.0f0; bold = true, tracking = 1.6f0)
    vb = text_baseline_at_center(atlas, bar.y + bar.h * 0.5f0, 12.0f0; bold = true)
    draw_kicker!(list, atlas, right - vw, vb, ver, C_SOFT; size = 12.0f0, tracking = 1.6f0)
    right = right - vw - 22.0f0

    clock = "T+ 04:18:22"
    cw = measure_text_width(atlas, clock, 15.0f0; mono = true)
    cb = text_baseline_at_center(atlas, bar.y + bar.h * 0.5f0, 15.0f0; mono = true)
    draw_run!(list, atlas, right - cw, cb, clock, 15.0f0, C_INK; mono = true)
    tabs_end = g.tab_x + 4.0f0 * g.tab_w + 3.0f0 * g.tab_gap
    crumb = "KEPLER-186 F   ·   TRANSFER COAST"
    if right - cw - 24.0f0 - tabs_end > 280.0f0
        mid = (tabs_end + (right - cw - 24.0f0)) * 0.5f0
        kb = text_baseline_at_center(atlas, bar.y + bar.h * 0.5f0, 12.0f0; bold = true)
        draw_run_centered!(list, atlas, mid, kb, crumb, 12.0f0, C_DIM; tracking = 1.5f0, bold = true)
    end
    return nothing
end

include("view_overview.jl")
include("view_surfaces.jl")
include("view_vector.jl")
include("view_motion.jl")

function build_studio_frame!(list::DrawList, app::StudioApp, ui::UIContext,
                             w::Float32, h::Float32, ::AppMetrics)::Nothing
    reset!(list)
    set_theme!(ui, app.theme)
    set_tokens!(ui, app.tokens)
    g = make_geom(w, h)
    # Backdrop is recorded before layout so glass blur samples the starfield and the color band.
    draw_backdrop!(list, app, g)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), app.dt)
    handle_tabs!(app, ui, g)
    latch_view!(app)
    app.enter = ui_transition!(ui, app.enter, 1.0f0, 0.62f0, EASE_OUT_CUBIC)
    app.tab_t = ui_transition!(ui, app.tab_t, Float32(app.view - 1), 0.26f0, EASE_OUT_CUBIC)
    for i in 1:4
        hot = app.hover_tab == i ? 1.0f0 : 0.0f0
        app.tab_hover[i] = ui_transition!(ui, app.tab_hover[i], hot, 0.14f0, EASE_OUT_CUBIC)
    end
    hand = app.hover_tab != 0
    dy = (1.0f0 - app.enter.value) * 16.0f0
    if app.view == 2
        place_surface_glass!(ui, g, dy)
    elseif app.view == 4
        hand = update_motion!(app, ui, g) || hand
    end
    hand && ui_set_cursor!(ui, CURSOR_HAND)
    end_base!(ui, list)
    draw_topbar!(list, app, ui, g)
    if app.view == 1
        draw_overview!(list, app, ui, g, dy)
    elseif app.view == 2
        draw_surfaces!(list, app, ui, g, dy)
    elseif app.view == 3
        draw_vector!(list, app, ui, g, dy)
    else
        draw_motion!(list, app, ui, g, dy)
    end
    end_overlays!(ui, list)
    return nothing
end

# Desktop windows can be smaller than the four instrument panels. Lay them
# out at their minimum size, then fit the commands before backend DPI scaling.
function desktop_studio_frame!(list::DrawList, app::StudioApp, ui::UIContext,
                               w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    s = min(1f0, w / 1680f0, h / 1020f0)
    if s <= 0f0
        reset!(list)
        return nothing
    end
    x, y = ui.input.mouse_x, ui.input.mouse_y
    ui.input.mouse_x, ui.input.mouse_y = x / s, y / s
    build_studio_frame!(list, app, ui, w / s, h / s, metrics)
    ui.input.mouse_x, ui.input.mouse_y = x, y
    if s < 1f0
        @inbounds for i in 1:Int(list.count)
            list.commands[i] = Strata._scale_cmd(list.commands[i], s, s)
        end
    end
    return nothing
end
