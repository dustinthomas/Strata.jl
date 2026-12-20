include("../demo_theme.jl")

# Glassmorphism Sci-Fi Starship Console (Flagship Showcase)
# Animated deep-space backdrop (parallax starfield, nebula wisps, orbiting ringed planet)
# with frosted GlassStyle panels (Dual Kawase blur on GL, translucent tint fallback on CPU),
# budget-constrained power allocation, tactical radar sweep, live waveforms, and 0 B/frame.

using Strata

const STARSHIP_STARS        = 260
const STARSHIP_CONTACTS     = 7
const STARSHIP_WAVE_LEN     = 128
const STARSHIP_POWER_BUDGET = 100.0f0

const STARSHIP_ALERT_GREEN  = Int32(1)
const STARSHIP_ALERT_YELLOW = Int32(2)
const STARSHIP_ALERT_RED    = Int32(3)

@inline _sc_lcg(s::UInt32)::UInt32 = s * UInt32(1664525) + UInt32(1013904223)
@inline _sc_f32(s::UInt32)::Float32 = Float32(s >> 8) * (1.0f0 / 16777216.0f0)

mutable struct StarshipConsoleState
    sim_time::Float32
    step_count::Int64
    alert_level::Int32
    alert_labels::Vector{String}
    warp_factor::Float32
    thruster_pct::Float32
    heading_deg::Float32
    power_shields::Float32
    power_reactor::Float32
    power_weapons::Float32
    power_engines::Float32
    star_x::Vector{Float32}
    star_y::Vector{Float32}
    star_z::Vector{Float32}
    star_phase::Vector{Float32}
    contact_angle::Vector{Float32}
    contact_dist::Vector{Float32}
    contact_ang_vel::Vector{Float32}
    contact_kind::Vector{UInt8}
    contact_ping::Vector{Float32}
    radar_angle::Float32
    wave_warp::Vector{Float32}
    wave_shield::Vector{Float32}
    wave_head::Int32
    wave_accum::Float32
    reactor_mw::Float32
    shield_integrity::Float32
    hull_integrity::Float32
    core_temp_k::Float32
    default_metrics::AppMetrics
end

function StarshipConsoleState()
    s = UInt32(0x7c913a5f)
    sx = Vector{Float32}(undef, STARSHIP_STARS)
    sy = Vector{Float32}(undef, STARSHIP_STARS)
    sz = Vector{Float32}(undef, STARSHIP_STARS)
    sp = Vector{Float32}(undef, STARSHIP_STARS)
    @inbounds for i in 1:STARSHIP_STARS
        s = _sc_lcg(s); sx[i] = _sc_f32(s)
        s = _sc_lcg(s); sy[i] = _sc_f32(s)
        s = _sc_lcg(s); sz[i] = 0.25f0 + 0.75f0 * _sc_f32(s)
        s = _sc_lcg(s); sp[i] = _sc_f32(s) * 6.283185f0
    end

    c_ang = Float32[0.45f0, 1.35f0, 2.25f0, 3.10f0, 4.05f0, 5.05f0, 5.80f0]
    c_dst = Float32[0.34f0, 0.72f0, 0.56f0, 0.84f0, 0.42f0, 0.66f0, 0.25f0]
    c_vel = Float32[0.09f0, -0.06f0, 0.14f0, -0.04f0, 0.11f0, -0.08f0, 0.16f0]
    c_knd = UInt8[1, 3, 2, 3, 1, 2, 1]
    c_png = Float32[0.8f0, 0.4f0, 0.5f0, 0.3f0, 0.7f0, 0.5f0, 0.9f0]

    ww = Vector{Float32}(undef, STARSHIP_WAVE_LEN)
    ws = Vector{Float32}(undef, STARSHIP_WAVE_LEN)
    @inbounds for i in 1:STARSHIP_WAVE_LEN
        t = Float32(i) * 0.16f0
        ww[i] = 0.50f0 + 0.32f0 * sin(t) + 0.10f0 * cos(2.3f0 * t)
        ws[i] = 0.55f0 + 0.25f0 * cos(0.9f0 * t) + 0.08f0 * sin(2.7f0 * t)
    end

    return StarshipConsoleState(
        0.0f0, Int64(0), STARSHIP_ALERT_GREEN, ["GREEN", "YELLOW", "RED"],
        4.2f0, 68.0f0, 142.5f0,
        28.0f0, 24.0f0, 22.0f0, 26.0f0,
        sx, sy, sz, sp,
        c_ang, c_dst, c_vel, c_knd, c_png,
        0.0f0, ww, ws, Int32(STARSHIP_WAVE_LEN), 0.0f0,
        412.0f0, 94.0f0, 98.5f0, 740.0f0,
        AppMetrics(),
    )
end

@inline function _sanitize_pct(v::Float32)::Float32
    return isfinite(v) ? clamp(v, 0.0f0, STARSHIP_POWER_BUDGET) : 0.0f0
end

function set_starship_power!(app::StarshipConsoleState, channel::Int, raw_val::Float32)::Nothing
    val = _sanitize_pct(raw_val)
    p1 = app.power_shields
    p2 = app.power_reactor
    p3 = app.power_weapons
    p4 = app.power_engines

    if channel == 1
        p1 = val
        rem = STARSHIP_POWER_BUDGET - p1
        other = p2 + p3 + p4
        if other > rem && other > 1.0f-5
            sc = rem / other
            p2 *= sc; p3 *= sc; p4 *= sc
        end
    elseif channel == 2
        p2 = val
        rem = STARSHIP_POWER_BUDGET - p2
        other = p1 + p3 + p4
        if other > rem && other > 1.0f-5
            sc = rem / other
            p1 *= sc; p3 *= sc; p4 *= sc
        end
    elseif channel == 3
        p3 = val
        rem = STARSHIP_POWER_BUDGET - p3
        other = p1 + p2 + p4
        if other > rem && other > 1.0f-5
            sc = rem / other
            p1 *= sc; p2 *= sc; p4 *= sc
        end
    else
        p4 = val
        rem = STARSHIP_POWER_BUDGET - p4
        other = p1 + p2 + p3
        if other > rem && other > 1.0f-5
            sc = rem / other
            p1 *= sc; p2 *= sc; p3 *= sc
        end
    end

    app.power_shields = clamp(p1, 0.0f0, STARSHIP_POWER_BUDGET)
    app.power_reactor = clamp(p2, 0.0f0, STARSHIP_POWER_BUDGET)
    app.power_weapons = clamp(p3, 0.0f0, STARSHIP_POWER_BUDGET)
    app.power_engines = clamp(p4, 0.0f0, STARSHIP_POWER_BUDGET)
    return nothing
end

function apply_starship_power_preset!(app::StarshipConsoleState, preset::Int)::Nothing
    if preset == 1 # Balanced
        app.power_shields = 25.0f0
        app.power_reactor = 25.0f0
        app.power_weapons = 25.0f0
        app.power_engines = 25.0f0
    elseif preset == 2 # Combat
        app.power_shields = 36.0f0
        app.power_reactor = 14.0f0
        app.power_weapons = 36.0f0
        app.power_engines = 14.0f0
    else # Max Warp
        app.power_shields = 15.0f0
        app.power_reactor = 30.0f0
        app.power_weapons = 10.0f0
        app.power_engines = 45.0f0
    end
    return nothing
end

@inline function _alert_accent(level::Int32)::ColorRGBA
    if level == STARSHIP_ALERT_RED
        return rgba(248, 75, 95)
    elseif level == STARSHIP_ALERT_YELLOW
        return rgba(250, 196, 42)
    end
    return rgba(45, 212, 191)
end

@inline function _alert_secondary(level::Int32)::ColorRGBA
    if level == STARSHIP_ALERT_RED
        return rgba(251, 146, 60)
    elseif level == STARSHIP_ALERT_YELLOW
        return rgba(56, 189, 248)
    end
    return rgba(56, 189, 248)
end

function _starship_glass_style(alert_level::Int32, sim_time::Float32;
                               reuse_backdrop::Bool = false,
                               glow_scale::Float32 = 1.0f0)::GlassStyle
    acc = _alert_accent(alert_level)
    pulse = alert_level == STARSHIP_ALERT_RED ? (0.72f0 + 0.28f0 * sin(sim_time * 5.0f0)) : 0.78f0
    base_glow = alert_level == STARSHIP_ALERT_RED ? 118.0f0 : (alert_level == STARSHIP_ALERT_YELLOW ? 92.0f0 : 68.0f0)
    glow_a = unsafe_trunc(UInt8, clamp(round(Int, base_glow * pulse * glow_scale), 0, 255))
    tint_col = alert_level == STARSHIP_ALERT_RED ? rgba(58, 12, 20, 94) :
               (alert_level == STARSHIP_ALERT_YELLOW ? rgba(46, 32, 10, 86) : rgba(10, 22, 44, 74))
    fb_alpha = alert_level == STARSHIP_ALERT_RED ? 0x9a :
               (alert_level == STARSHIP_ALERT_YELLOW ? 0x94 : 0x8c)
    return GlassStyle(
        tint = tint_col,
        blur_radius = 22.0f0,
        saturation = 1.40f0,
        grain = 0.025f0,
        radius = 12.0f0,
        border_hi = with_alpha(acc, 0xe0),
        border_lo = with_alpha(acc, 0x3c),
        border_width = 1.5f0,
        shadow_color = rgba(0, 0, 0, 128),
        shadow_blur = 18.0f0,
        shadow_dx = 0.0f0,
        shadow_dy = 6.0f0,
        shadow_spread = 0.0f0,
        glow_color = with_alpha(acc, glow_a),
        glow_blur = glow_scale > 0.0f0 ? 18.0f0 : 0.0f0,
        glow_spread = 0.0f0,
        fallback_alpha = fb_alpha,
        blur_quality = 0x00,
        reuse_backdrop = reuse_backdrop,
    )
end

function step_starship_console!(app::StarshipConsoleState, input::InputState, dt::Float32,
                                w::Float32, h::Float32)::Nothing
    dt_c = clamp(dt, 0.004f0, 0.05f0)
    app.sim_time += dt_c
    app.step_count += Int64(1)

    if input.last_key == KEY_1
        app.alert_level = STARSHIP_ALERT_GREEN
    elseif input.last_key == KEY_2
        app.alert_level = STARSHIP_ALERT_YELLOW
    elseif input.last_key == KEY_3
        app.alert_level = STARSHIP_ALERT_RED
    end

    # Stream parallax starfield leftwards (speed scales with warp factor)
    speed_base = (0.018f0 + 0.022f0 * app.warp_factor) * dt_c
    sx = app.star_x; sy = app.star_y; sz = app.star_z
    @inbounds for i in 1:STARSHIP_STARS
        nx = sx[i] - speed_base * sz[i]
        if nx < 0.0f0
            nx += 1.0f0
        end
        sx[i] = nx
    end

    # Advance radar sweep and ping contacts
    prev_ang = app.radar_angle
    next_ang = prev_ang + 1.85f0 * dt_c
    wrapped = false
    if next_ang >= 6.283185f0
        next_ang -= 6.283185f0
        wrapped = true
    end
    app.radar_angle = next_ang

    ca = app.contact_angle; cv = app.contact_ang_vel; cp = app.contact_ping
    @inbounds for i in 1:STARSHIP_CONTACTS
        ang = ca[i] + cv[i] * dt_c
        ang < 0.0f0 && (ang += 6.283185f0)
        ang >= 6.283185f0 && (ang -= 6.283185f0)
        ca[i] = ang
        crossed = wrapped ? (ang >= prev_ang || ang <= next_ang) : (ang >= prev_ang && ang <= next_ang)
        if crossed
            cp[i] = 1.0f0
        else
            cp[i] = max(0.18f0, cp[i] - 0.55f0 * dt_c)
        end
    end

    # Update scrolling telemetry waveforms
    app.wave_accum += dt_c
    if app.wave_accum >= 0.035f0
        app.wave_accum = 0.0f0
        hd = Int(app.wave_head) + 1
        hd > STARSHIP_WAVE_LEN && (hd = 1)
        app.wave_head = Int32(hd)
        t = app.sim_time
        w_amp = 0.14f0 + 0.028f0 * app.warp_factor + 0.002f0 * app.power_engines
        s_amp = 0.12f0 + 0.003f0 * app.power_shields + (app.alert_level == STARSHIP_ALERT_RED ? 0.10f0 : 0.0f0)
        @inbounds app.wave_warp[hd] = clamp(0.50f0 + w_amp * sin(t * 4.4f0) + 0.08f0 * cos(t * 9.7f0), 0.06f0, 0.94f0)
        @inbounds app.wave_shield[hd] = clamp(0.50f0 + s_amp * cos(t * 3.1f0) + 0.07f0 * sin(t * 7.8f0), 0.06f0, 0.94f0)
    end

    # Derived live telemetry
    app.reactor_mw = clamp(120.0f0 + app.warp_factor * 52.0f0 + app.thruster_pct * 1.4f0 + app.power_reactor * 3.1f0, 50.0f0, 999.0f0)
    app.core_temp_k = clamp(520.0f0 + app.warp_factor * 38.0f0 + (app.alert_level == STARSHIP_ALERT_RED ? 95.0f0 : 0.0f0) - app.power_reactor * 1.2f0, 380.0f0, 1250.0f0)
    app.shield_integrity = clamp(58.0f0 + app.power_shields * 1.15f0 + 2.0f0 * sin(app.sim_time * 1.6f0), 0.0f0, 100.0f0)
    app.heading_deg = mod(142.5f0 + 6.0f0 * sin(app.sim_time * 0.25f0), 360.0f0)
    return nothing
end

function _draw_space_backdrop!(list::DrawList, app::StarshipConsoleState, w::Float32, h::Float32)::Nothing
    is_red = app.alert_level == STARSHIP_ALERT_RED
    is_yel = app.alert_level == STARSHIP_ALERT_YELLOW

    # Deep-space base gradient (alert-reactive)
    top_col = is_red ? rgba(26, 6, 18) : (is_yel ? rgba(16, 14, 24) : rgba(5, 10, 28))
    bot_col = is_red ? rgba(42, 10, 26) : (is_yel ? rgba(28, 22, 34) : rgba(12, 22, 54))
    draw!(list, RoundedRect(0.0f0, 0.0f0, w, h, 0.0f0), GradientFill(top_col, bot_col, 135.0f0, true))

    t = app.sim_time

    # 1. Left-side vivid teal/cyan nebula ribbon (passes behind PROPULSION & HELM glass panel)
    lx = w * (0.16f0 + 0.015f0 * sin(t * 0.18f0))
    ly = h * (0.44f0 + 0.020f0 * cos(t * 0.14f0))
    neb_l1 = is_red ? rgba(220, 38, 82, 64) : (is_yel ? rgba(217, 119, 6, 62) : rgba(14, 165, 233, 66))
    neb_l2 = is_red ? rgba(244, 63, 94, 52) : (is_yel ? rgba(245, 158, 11, 52) : rgba(45, 212, 191, 60))
    neb_l3 = is_red ? rgba(251, 113, 133, 42) : (is_yel ? rgba(56, 189, 248, 42) : rgba(103, 232, 249, 46))
    draw!(list, Circle(lx, ly, 235.0f0), Fill(neb_l1))
    draw!(list, Circle(lx + 45.0f0, ly - 90.0f0, 175.0f0), Fill(neb_l2))
    draw!(list, Circle(lx - 30.0f0, ly + 110.0f0, 155.0f0), Fill(neb_l3))

    # 2. Right-side vivid magenta/violet nebula plume (passes behind POWER ALLOCATION MATRIX glass panel)
    rx = w * (0.82f0 + 0.015f0 * cos(t * 0.15f0))
    ry = h * (0.50f0 + 0.020f0 * sin(t * 0.19f0))
    neb_r1 = is_red ? rgba(239, 68, 68, 76) : (is_yel ? rgba(234, 179, 8, 64) : rgba(168, 85, 247, 72))
    neb_r2 = is_red ? rgba(244, 63, 94, 62) : (is_yel ? rgba(249, 115, 22, 56) : rgba(236, 72, 153, 66))
    neb_r3 = is_red ? rgba(251, 146, 60, 44) : (is_yel ? rgba(168, 85, 247, 46) : rgba(99, 102, 241, 56))
    draw!(list, Circle(rx, ry, 255.0f0), Fill(neb_r1))
    draw!(list, Circle(rx - 55.0f0, ry - 95.0f0, 185.0f0), Fill(neb_r2))
    draw!(list, Circle(rx + 25.0f0, ry + 115.0f0, 165.0f0), Fill(neb_r3))

    # 3. Center-lower bridge nebula (passes behind Tactical Radar & Waveforms glass panels)
    cx_n = w * (0.50f0 + 0.012f0 * sin(t * 0.12f0))
    cy_n = h * 0.68f0
    neb_c1 = is_red ? rgba(190, 24, 93, 56) : (is_yel ? rgba(180, 83, 9, 48) : rgba(56, 189, 248, 48))
    neb_c2 = is_red ? rgba(225, 29, 72, 42) : (is_yel ? rgba(217, 119, 6, 40) : rgba(139, 92, 246, 46))
    draw!(list, Circle(cx_n - 70.0f0, cy_n, 200.0f0), Fill(neb_c1))
    draw!(list, Circle(cx_n + 85.0f0, cy_n + 40.0f0, 180.0f0), Fill(neb_c2))

    # 4. Parallax starfield + bright twinkling hero stars + warp streaks
    streak = app.warp_factor * 2.8f0
    sx = app.star_x; sy = app.star_y; sz = app.star_z; sp = app.star_phase
    @inbounds for i in 1:STARSHIP_STARS
        px = sx[i] * w
        py = sy[i] * h
        depth = sz[i]
        twinkle = 0.65f0 + 0.35f0 * sin(t * 2.8f0 + sp[i])
        alpha = clamp(round(Int, (125.0f0 + 130.0f0 * depth) * twinkle), 40, 255)
        col = (i % 5 == 0) ? rgba(147, 224, 255, alpha) :
              ((i % 9 == 0) ? rgba(253, 224, 171, alpha) :
              ((i % 13 == 0) ? rgba(244, 180, 255, alpha) : rgba(244, 248, 255, alpha)))
        if streak > 3.0f0 && depth > 0.50f0
            len = streak * depth
            draw!(list, Line(Vec2(px, py), Vec2(px + len, py)), Stroke(with_alpha(col, UInt8(div(alpha, 2))), 1.3f0))
        end
        if i % 21 == 0
            # Twinkling bright hero star with soft halo & 4-point flare
            flare = 5.0f0 + 4.5f0 * twinkle
            draw!(list, Circle(px, py, 6.5f0), Fill(with_alpha(col, UInt8(div(alpha, 4)))))
            draw!(list, Line(Vec2(px - flare, py), Vec2(px + flare, py)), Stroke(with_alpha(col, UInt8(div(alpha * 3, 4))), 1.2f0))
            draw!(list, Line(Vec2(px, py - flare), Vec2(px, py + flare)), Stroke(with_alpha(col, UInt8(div(alpha * 3, 4))), 1.2f0))
            draw!(list, Circle(px, py, 2.5f0), Fill(rgba(255, 255, 255, alpha)))
        else
            draw!(list, Circle(px, py, 0.9f0 + 1.5f0 * depth), Fill(col))
        end
    end

    # 5. Large ringed planet positioned so its lower limb & rings pass behind the Radar & Right panels
    pcx = w * 0.56f0
    pcy = h * 0.30f0
    pr = 112.0f0

    # Atmospheric outer glow
    atmo_col = is_red ? rgba(244, 63, 94, 34) : (is_yel ? rgba(251, 191, 36, 30) : rgba(56, 189, 248, 36))
    draw!(list, Circle(pcx, pcy, pr + 30.0f0), Fill(with_alpha(atmo_col, 0x18)))
    draw!(list, Circle(pcx, pcy, pr + 14.0f0), Fill(atmo_col))

    # Back ring arcs (multi-band tilted ellipse)
    @inbounds for k in 0:35
        a0 = Float32(pi) + Float32(k) * (Float32(pi) / 36.0f0)
        a1 = Float32(pi) + Float32(k + 1) * (Float32(pi) / 36.0f0)
        ca0, sa0 = cos(a0), sin(a0)
        ca1, sa1 = cos(a1), sin(a1)
        x0 = pcx + ca0 * 214.0f0; y0 = pcy + sa0 * 44.0f0 - ca0 * 28.0f0
        x1 = pcx + ca1 * 214.0f0; y1 = pcy + sa1 * 44.0f0 - ca1 * 28.0f0
        draw!(list, Line(Vec2(x0, y0), Vec2(x1, y1)), Stroke(rgba(125, 211, 252, 95), 5.0f0))
        ix0 = pcx + ca0 * 176.0f0; iy0 = pcy + sa0 * 35.0f0 - ca0 * 23.0f0
        ix1 = pcx + ca1 * 176.0f0; iy1 = pcy + sa1 * 35.0f0 - ca1 * 23.0f0
        draw!(list, Line(Vec2(ix0, iy0), Vec2(ix1, iy1)), Stroke(rgba(224, 242, 254, 70), 3.0f0))
    end

    # Planet night-side sphere base
    night_col = is_red ? rgba(24, 10, 26) : rgba(9, 18, 44)
    draw!(list, Circle(pcx, pcy, pr), Fill(night_col))

    # Inscribed horizontal scan-chords for smooth spherical day/night terminator + latitude bands
    n_bands = 46
    chord_step = (2.0f0 * (pr - 1.5f0)) / Float32(n_bands)
    @inbounds for b in 0:n_bands
        dy = -(pr - 1.5f0) + Float32(b) * chord_step
        r_sq = (pr - 1.0f0)^2 - dy * dy
        r_sq <= 4.0f0 && continue
        hw = sqrt(r_sq)
        lat = dy / pr
        # Curved terminator shifted toward upper-left illumination
        x_term = hw * (0.28f0 - 0.24f0 * lat)
        x_left = pcx - hw
        x_right = pcx + x_term
        x_right <= x_left + 2.0f0 && continue
        band_wave = 0.5f0 + 0.5f0 * sin(lat * 11.0f0)
        if is_red
            day_col = rgba(
                round(Int, 180.0f0 + 45.0f0 * band_wave),
                round(Int, 70.0f0 + 35.0f0 * band_wave),
                round(Int, 105.0f0 + 35.0f0 * band_wave),
            )
            mid_col = rgba(115, 38, 72)
        elseif is_yel
            day_col = rgba(
                round(Int, 175.0f0 + 50.0f0 * band_wave),
                round(Int, 145.0f0 + 45.0f0 * band_wave),
                round(Int, 85.0f0 + 30.0f0 * band_wave),
            )
            mid_col = rgba(96, 78, 56)
        else
            day_col = rgba(
                round(Int, 42.0f0 + 46.0f0 * band_wave),
                round(Int, 148.0f0 + 62.0f0 * band_wave),
                round(Int, 212.0f0 + 36.0f0 * band_wave),
            )
            mid_col = rgba(28, 78, 146)
        end
        x_mid = x_left + (x_right - x_left) * 0.62f0
        draw!(list, Line(Vec2(x_left, pcy + dy), Vec2(x_mid, pcy + dy)), Stroke(day_col, chord_step + 1.2f0))
        draw!(list, Line(Vec2(x_mid, pcy + dy), Vec2(x_right, pcy + dy)), Stroke(mid_col, chord_step + 1.2f0))
    end

    # Crisp sunlit atmospheric rim
    rim_col = is_red ? rgba(251, 113, 133, 140) : (is_yel ? rgba(253, 224, 71, 130) : rgba(125, 211, 252, 150))
    draw!(list, Circle(pcx, pcy, pr), Stroke(rim_col, 1.8f0))

    # Front ring arcs
    @inbounds for k in 0:35
        a0 = Float32(k) * (Float32(pi) / 36.0f0)
        a1 = Float32(k + 1) * (Float32(pi) / 36.0f0)
        ca0, sa0 = cos(a0), sin(a0)
        ca1, sa1 = cos(a1), sin(a1)
        x0 = pcx + ca0 * 214.0f0; y0 = pcy + sa0 * 44.0f0 - ca0 * 28.0f0
        x1 = pcx + ca1 * 214.0f0; y1 = pcy + sa1 * 44.0f0 - ca1 * 28.0f0
        draw!(list, Line(Vec2(x0, y0), Vec2(x1, y1)), Stroke(rgba(186, 230, 253, 185), 5.5f0))
        ix0 = pcx + ca0 * 176.0f0; iy0 = pcy + sa0 * 35.0f0 - ca0 * 23.0f0
        ix1 = pcx + ca1 * 176.0f0; iy1 = pcy + sa1 * 35.0f0 - ca1 * 23.0f0
        draw!(list, Line(Vec2(ix0, iy0), Vec2(ix1, iy1)), Stroke(rgba(240, 249, 255, 135), 3.2f0))
    end

    # Orbiting moon
    moon_ang = t * 0.55f0
    mx = pcx + cos(moon_ang) * 242.0f0
    my = pcy + sin(moon_ang) * 52.0f0 - cos(moon_ang) * 28.0f0
    draw!(list, Circle(mx, my, 14.0f0), Fill(rgba(167, 139, 250, 44)))
    draw!(list, Circle(mx, my, 7.2f0), Fill(rgba(226, 232, 240)))
    return nothing
end

function _draw_arc_gauge!(list::DrawList, atlas::SDFFontAtlas, cx::Float32, cy::Float32, rad::Float32,
                          frac::Float32, col::ColorRGBA, label::String, val::Float32)::Nothing
    a_start = Float32(0.75 * pi)
    a_span = Float32(1.50 * pi)
    n_seg = 24
    # Background track arc
    @inbounds for k in 0:(n_seg - 1)
        t0 = Float32(k) / Float32(n_seg)
        t1 = Float32(k + 1) / Float32(n_seg)
        ang0 = a_start + t0 * a_span
        ang1 = a_start + t1 * a_span
        p0 = Vec2(cx + cos(ang0) * rad, cy + sin(ang0) * rad)
        p1 = Vec2(cx + cos(ang1) * rad, cy + sin(ang1) * rad)
        draw!(list, Line(p0, p1), Stroke(rgba(148, 163, 184, 52), 6.0f0))
    end
    # Active glowing arc
    f_c = clamp(frac, 0.0f0, 1.0f0)
    n_act = round(Int, f_c * Float32(n_seg))
    @inbounds for k in 0:(n_act - 1)
        t0 = Float32(k) / Float32(n_seg)
        t1 = Float32(k + 1) / Float32(n_seg)
        ang0 = a_start + t0 * a_span
        ang1 = a_start + t1 * a_span
        p0 = Vec2(cx + cos(ang0) * rad, cy + sin(ang0) * rad)
        p1 = Vec2(cx + cos(ang1) * rad, cy + sin(ang1) * rad)
        draw!(list, Line(p0, p1), Stroke(with_alpha(col, 0x44), 10.0f0))
        draw!(list, Line(p0, p1), Stroke(col, 5.0f0))
    end
    draw_sdf_int!(list, atlas, cx - 18.0f0, cy - 10.0f0, unsafe_trunc(Int32, round(Int, val)), 16.0f0, rgba(241, 245, 249))
    lw = measure_text_width(atlas, label, 11.0f0)
    draw_sdf_text!(list, atlas, cx - lw * 0.5f0, cy + rad * 0.56f0, label, 11.0f0, rgba(148, 163, 184))
    return nothing
end

function _draw_helm_gauges!(list::DrawList, atlas::SDFFontAtlas, app::StarshipConsoleState, r::Rect)::Nothing
    (r.w <= 40.0f0 || r.h <= 40.0f0) && return nothing
    acc = _alert_accent(app.alert_level)
    sec = _alert_secondary(app.alert_level)
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 8.0f0), Fill(rgba(6, 12, 26, 36)))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 8.0f0), Stroke(with_alpha(acc, 0x48), 1.0f0))

    rad = clamp(min(r.w * 0.18f0, r.h * 0.37f0), 22.0f0, 42.0f0)
    cy = r.y + r.h * 0.49f0
    _draw_arc_gauge!(list, atlas, r.x + r.w * 0.27f0, cy, rad, app.reactor_mw / 900.0f0, acc, "CORE MW", app.reactor_mw)
    _draw_arc_gauge!(list, atlas, r.x + r.w * 0.73f0, cy, rad, (app.core_temp_k - 350.0f0) / 900.0f0, sec, "TEMP K", app.core_temp_k)
    return nothing
end

function _draw_propulsion_telemetry!(list::DrawList, atlas::SDFFontAtlas, app::StarshipConsoleState, r::Rect)::Nothing
    (r.w <= 40.0f0 || r.h <= 60.0f0) && return nothing
    acc = _alert_accent(app.alert_level)
    sec = _alert_secondary(app.alert_level)
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 8.0f0), Fill(rgba(6, 12, 26, 36)))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 8.0f0), Stroke(with_alpha(acc, 0x48), 1.0f0))

    bx = r.x + 10.0f0; bw = r.w - 20.0f0
    draw_sdf_text!(list, atlas, bx, r.y + 6.0f0, "NACELLE & THRUSTER LOAD", 11.0f0, rgba(203, 213, 225))

    w_norm = clamp(app.warp_factor / 9.9f0, 0.0f0, 1.0f0)
    t_norm = clamp(app.thruster_pct / 100.0f0, 0.0f0, 1.0f0)
    e_norm = clamp(app.power_engines / 100.0f0, 0.0f0, 1.0f0)
    osc = 0.03f0 * sin(app.sim_time * 3.8f0)

    bars = (
        clamp(0.18f0 + 0.62f0 * w_norm + 0.22f0 * e_norm + osc, 0.05f0, 1.0f0),
        clamp(0.18f0 + 0.62f0 * w_norm + 0.22f0 * e_norm - osc, 0.05f0, 1.0f0),
        clamp(0.10f0 + 0.85f0 * t_norm, 0.05f0, 1.0f0),
        clamp(0.22f0 + 0.45f0 * w_norm + 0.35f0 * e_norm, 0.05f0, 1.0f0),
    )
    bnames = ("PORT NAC", "STBD NAC", "IMPULSE", "INJECTOR")
    bcols = (acc, acc, sec, rgba(167, 139, 250))

    bar_x = bx + 68.0f0
    bar_w = max(bw - 102.0f0, 40.0f0)
    row_y0 = r.y + 26.0f0
    row_h = min(22.0f0, max((r.h - 86.0f0) / 4.0f0, 16.0f0))
    @inbounds for i in 1:4
        ry = row_y0 + Float32(i - 1) * row_h
        draw_sdf_text!(list, atlas, bx, ry + 1.0f0, bnames[i], 10.5f0, rgba(148, 163, 184))
        draw!(list, RoundedRect(bar_x, ry + 3.0f0, bar_w, 8.0f0, 3.0f0), Fill(rgba(15, 23, 42, 165)))
        fw = bar_w * bars[i]
        draw!(list, RoundedRect(bar_x, ry + 3.0f0, fw, 8.0f0, 3.0f0), Fill(bcols[i]))
        pct = unsafe_trunc(Int32, round(Int, bars[i] * 100.0f0))
        draw_sdf_int!(list, atlas, bar_x + bar_w + 6.0f0, ry + 1.0f0, pct, 10.5f0, bcols[i])
    end

    # 2x2 Mini Readout Grid
    gy0 = row_y0 + 4.0f0 * row_h + 6.0f0
    if r.y + r.h - gy0 >= 44.0f0
        col_w = bw * 0.5f0 - 4.0f0
        vel_c = max(1.0f0, app.warp_factor * app.warp_factor * 1.4f0)
        fld_eff = clamp(72.0f0 + app.power_engines * 0.55f0 - app.warp_factor * 1.1f0, 40.0f0, 99.9f0)
        inj_mw = round(Int32, app.reactor_mw * 0.64f0)
        fuel_pct = clamp(96.4f0 - 0.02f0 * mod(app.sim_time, 60.0f0), 50.0f0, 99.9f0)

        # Cell (1,1): VEL (c)
        draw!(list, RoundedRect(bx, gy0, col_w, 22.0f0, 4.0f0), Fill(rgba(15, 23, 42, 110)))
        draw_sdf_text!(list, atlas, bx + 6.0f0, gy0 + 4.0f0, "VEL c", 10.5f0, rgba(148, 163, 184))
        draw_sdf_fixed2!(list, atlas, bx + col_w - 46.0f0, gy0 + 4.0f0, vel_c, 11.0f0, acc)

        # Cell (1,2): INJ MW
        cx2 = bx + col_w + 8.0f0
        draw!(list, RoundedRect(cx2, gy0, col_w, 22.0f0, 4.0f0), Fill(rgba(15, 23, 42, 110)))
        draw_sdf_text!(list, atlas, cx2 + 6.0f0, gy0 + 4.0f0, "INJ MW", 10.5f0, rgba(148, 163, 184))
        draw_sdf_int!(list, atlas, cx2 + col_w - 34.0f0, gy0 + 4.0f0, inj_mw, 11.0f0, sec)

        # Cell (2,1): FLD EFF
        gy1 = gy0 + 26.0f0
        draw!(list, RoundedRect(bx, gy1, col_w, 22.0f0, 4.0f0), Fill(rgba(15, 23, 42, 110)))
        draw_sdf_text!(list, atlas, bx + 6.0f0, gy1 + 4.0f0, "FLD %", 10.5f0, rgba(148, 163, 184))
        draw_sdf_fixed2!(list, atlas, bx + col_w - 44.0f0, gy1 + 4.0f0, fld_eff, 11.0f0, rgba(52, 211, 153))

        # Cell (2,2): FUEL %
        draw!(list, RoundedRect(cx2, gy1, col_w, 22.0f0, 4.0f0), Fill(rgba(15, 23, 42, 110)))
        draw_sdf_text!(list, atlas, cx2 + 6.0f0, gy1 + 4.0f0, "DEUT %", 10.5f0, rgba(148, 163, 184))
        draw_sdf_fixed2!(list, atlas, cx2 + col_w - 44.0f0, gy1 + 4.0f0, fuel_pct, 11.0f0, rgba(250, 204, 21))
    end
    return nothing
end

function _draw_tactical_radar!(list::DrawList, atlas::SDFFontAtlas, app::StarshipConsoleState, r::Rect)::Nothing
    (r.w <= 40.0f0 || r.h <= 40.0f0) && return nothing
    acc = _alert_accent(app.alert_level)
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 8.0f0), Fill(rgba(6, 12, 26, 36)))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 8.0f0), Stroke(with_alpha(acc, 0x55), 1.0f0))

    cx = r.x + r.w * 0.5f0
    cy = r.y + r.h * 0.52f0
    rad = clamp(min(r.w, r.h) * 0.40f0, 30.0f0, 145.0f0)

    # Concentric range rings & crosshairs
    for frac in (0.33f0, 0.66f0, 1.0f0)
        draw!(list, Circle(cx, cy, rad * frac), Stroke(with_alpha(acc, 0x45), 1.0f0))
    end
    draw!(list, Line(Vec2(cx - rad, cy), Vec2(cx + rad, cy)), Stroke(with_alpha(acc, 0x35), 1.0f0))
    draw!(list, Line(Vec2(cx, cy - rad), Vec2(cx, cy + rad)), Stroke(with_alpha(acc, 0x35), 1.0f0))

    # Sweeping radar wedge (layered translucent triangles)
    ang = app.radar_angle
    @inbounds for k in 0:5
        a0 = ang - Float32(k) * 0.09f0
        a1 = ang - Float32(k + 1) * 0.09f0
        alpha = unsafe_trunc(UInt8, max(8, 72 - k * 11))
        p0 = Vec2(cx, cy)
        p1 = Vec2(cx + cos(a0) * rad, cy + sin(a0) * rad)
        p2 = Vec2(cx + cos(a1) * rad, cy + sin(a1) * rad)
        draw!(list, Triangle(p0, p1, p2), Fill(with_alpha(acc, alpha)))
    end
    draw!(list, Line(Vec2(cx, cy), Vec2(cx + cos(ang) * rad, cy + sin(ang) * rad)), Stroke(acc, 2.0f0))

    # Contacts
    ca = app.contact_angle; cd = app.contact_dist; ck = app.contact_kind; cp = app.contact_ping
    @inbounds for i in 1:STARSHIP_CONTACTS
        px = cx + cos(ca[i]) * rad * cd[i]
        py = cy + sin(ca[i]) * rad * cd[i]
        ccol = ck[i] == 0x01 ? rgba(52, 211, 153) : (ck[i] == 0x02 ? rgba(250, 204, 21) : rgba(248, 75, 95))
        ping = cp[i]
        if ping > 0.25f0
            ga = unsafe_trunc(UInt8, clamp(round(Int, ping * 120.0f0), 0, 255))
            draw!(list, Circle(px, py, 4.0f0 + 6.0f0 * ping), Fill(with_alpha(ccol, div(ga, UInt8(2)))))
            draw!(list, Circle(px, py, 4.0f0 + 6.0f0 * ping), Stroke(with_alpha(ccol, ga), 1.2f0))
        end
        draw!(list, Circle(px, py, 3.6f0), Fill(ccol))
    end

    # Own ship center marker
    draw!(list, Circle(cx, cy, 4.2f0), Fill(rgba(241, 245, 249)))
    draw_sdf_text!(list, atlas, r.x + 12.0f0, r.y + 8.0f0, "SHORT-RANGE TACTICAL RADAR", 12.0f0, rgba(203, 213, 225))
    draw_sdf_text!(list, atlas, r.x + r.w - 86.0f0, r.y + 8.0f0, "7 CONTACTS", 12.0f0, acc)
    return nothing
end

function _draw_telemetry_waves!(list::DrawList, atlas::SDFFontAtlas, app::StarshipConsoleState, r::Rect)::Nothing
    (r.w <= 40.0f0 || r.h <= 30.0f0) && return nothing
    acc = _alert_accent(app.alert_level)
    sec = _alert_secondary(app.alert_level)
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 8.0f0), Fill(rgba(6, 12, 26, 36)))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 8.0f0), Stroke(with_alpha(acc, 0x48), 1.0f0))

    gx = r.x + 10.0f0; gy = r.y + 24.0f0
    gw = r.w - 20.0f0; gh = r.h - 32.0f0
    (gw <= 20.0f0 || gh <= 16.0f0) && return nothing

    # Subtle oscilloscope grid
    for k in 1:3
        yy = gy + gh * (Float32(k) / 4.0f0)
        draw!(list, Line(Vec2(gx, yy), Vec2(gx + gw, yy)), Stroke(rgba(148, 163, 184, 30), 1.0f0))
    end
    for k in 1:7
        xx = gx + gw * (Float32(k) / 8.0f0)
        draw!(list, Line(Vec2(xx, gy), Vec2(xx, gy + gh)), Stroke(rgba(148, 163, 184, 24), 1.0f0))
    end

    head = Int(app.wave_head)
    dx = gw / Float32(STARSHIP_WAVE_LEN - 1)
    ww = app.wave_warp; ws = app.wave_shield
    @inbounds for k in 1:(STARSHIP_WAVE_LEN - 1)
        i0 = mod1(head + k, STARSHIP_WAVE_LEN)
        i1 = mod1(head + k + 1, STARSHIP_WAVE_LEN)
        x0 = gx + Float32(k - 1) * dx
        x1 = gx + Float32(k) * dx
        wy0 = gy + gh * (1.0f0 - ww[i0]); wy1 = gy + gh * (1.0f0 - ww[i1])
        sy0 = gy + gh * (1.0f0 - ws[i0]); sy1 = gy + gh * (1.0f0 - ws[i1])
        draw!(list, Line(Vec2(x0, wy0), Vec2(x1, wy1)), Stroke(sec, 2.0f0))
        draw!(list, Line(Vec2(x0, sy0), Vec2(x1, sy1)), Stroke(acc, 2.0f0))
    end

    draw_sdf_text!(list, atlas, r.x + 12.0f0, r.y + 6.0f0, "SUBSPACE HARMONICS & SHIELD RESONANCE", 11.0f0, rgba(203, 213, 225))
    return nothing
end

function _draw_power_bars!(list::DrawList, atlas::SDFFontAtlas, app::StarshipConsoleState, r::Rect)::Nothing
    (r.w <= 40.0f0 || r.h <= 24.0f0) && return nothing
    acc = _alert_accent(app.alert_level)
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 8.0f0), Fill(rgba(6, 12, 26, 36)))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 8.0f0), Stroke(with_alpha(acc, 0x48), 1.0f0))

    bx = r.x + 10.0f0; bw = r.w - 20.0f0
    by = r.y + 24.0f0; bh = 16.0f0
    draw!(list, RoundedRect(bx, by, bw, bh, 4.0f0), Fill(rgba(15, 23, 42, 200)))

    total = app.power_shields + app.power_reactor + app.power_weapons + app.power_engines
    draw_sdf_text!(list, atlas, bx, r.y + 6.0f0, "ALLOCATED BUS:", 11.0f0, rgba(148, 163, 184))
    draw_sdf_int!(list, atlas, bx + 102.0f0, r.y + 6.0f0, unsafe_trunc(Int32, round(Int, total)), 12.0f0, rgba(241, 245, 249))
    draw_sdf_text!(list, atlas, bx + 128.0f0, r.y + 6.0f0, "/ 100%", 11.0f0, rgba(148, 163, 184))

    cols = (rgba(56, 189, 248), rgba(52, 211, 153), rgba(248, 75, 95), rgba(250, 204, 21))
    vals = (app.power_shields, app.power_reactor, app.power_weapons, app.power_engines)
    names = ("SHD", "RCT", "WPN", "ENG")
    cx = bx
    @inbounds for i in 1:4
        seg_w = bw * clamp(vals[i] / STARSHIP_POWER_BUDGET, 0.0f0, 1.0f0)
        if seg_w > 1.5f0
            draw!(list, RoundedRect(cx, by + 1.0f0, seg_w, bh - 2.0f0, 3.0f0), Fill(cols[i]))
            cx += seg_w
        end
    end

    # Per-channel mini bars
    if r.h >= 84.0f0
        row_y = by + bh + 12.0f0
        row_h = max((r.h - (row_y - r.y) - 8.0f0) / 4.0f0, 14.0f0)
        bar_x = bx + 38.0f0
        bar_w = max(bw - 76.0f0, 40.0f0)
        @inbounds for i in 1:4
            ry = row_y + Float32(i - 1) * row_h
            draw_sdf_text!(list, atlas, bx, ry + 1.0f0, names[i], 11.0f0, rgba(203, 213, 225))
            draw!(list, RoundedRect(bar_x, ry + 3.0f0, bar_w, 8.0f0, 3.0f0), Fill(rgba(15, 23, 42, 180)))
            fw = bar_w * clamp(vals[i] / STARSHIP_POWER_BUDGET, 0.0f0, 1.0f0)
            if fw > 1.5f0
                draw!(list, RoundedRect(bar_x, ry + 3.0f0, fw, 8.0f0, 3.0f0), Fill(cols[i]))
            end
            draw_sdf_int!(list, atlas, bar_x + bar_w + 8.0f0, ry + 1.0f0, unsafe_trunc(Int32, round(Int, vals[i])), 11.0f0, cols[i])
        end
    end
    return nothing
end

function build_starship_frame!(list::DrawList, app::StarshipConsoleState, ui::UIContext,
                               w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    reset!(list)
    demo_theme!(ui, dark_theme(), w, h)

    # 1. Animated space backdrop emitted BEFORE glass panels so OpenGL Dual Kawase blurs it
    _draw_space_backdrop!(list, app, w, h)

    acc = _alert_accent(app.alert_level)
    glass_hdr = _starship_glass_style(app.alert_level, app.sim_time; glow_scale = 0.7f0)
    glass_main = _starship_glass_style(app.alert_level, app.sim_time; glow_scale = 1.0f0)
    glass_sub = _starship_glass_style(app.alert_level, app.sim_time; reuse_backdrop = true, glow_scale = 0.8f0)

    gauges_id = widget_id("sc_gauges_cvs")
    prop_id = widget_id("sc_prop_cvs")
    radar_id = widget_id("sc_radar_cvs")
    wave_id = widget_id("sc_wave_cvs")
    pbars_id = widget_id("sc_pwr_bars_cvs")

    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 10.0f0, padding = Edges(12.0f0), weight = 1.0f0)

    # Top Glass Header Bar
    begin_glass_panel!(ui, glass_hdr; padding = Edges(14.0f0, 8.0f0, 14.0f0, 8.0f0), height = 50.0f0)
    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER)
    ui_label!(ui, "USS STRATA  NCC-2026"; size_px = 18.0f0, color = rgba(241, 245, 249), bold = true)
    ui_label!(ui, "BRIDGE"; size_px = 12.0f0, color = acc)
    ui_spacer!(ui; weight = 1.0f0)
    ui_led!(ui, "CORE", app.alert_level == STARSHIP_ALERT_RED ? STATUS_WARN : STATUS_OK; size = 12.0f0)
    ui_spacer!(ui; min_px = 36.0f0)
    ui_led!(ui, "SHIELDS", app.shield_integrity > 70.0f0 ? STATUS_OK : STATUS_WARN; size = 12.0f0)
    ui_spacer!(ui; min_px = 48.0f0)
    ui_label!(ui, "ALERT:"; size_px = 12.0f0, color = rgba(148, 163, 184))
    app.alert_level = ui_segmented!(ui, widget_id("sc_alert_seg"), app.alert_labels, app.alert_level; height = 28.0f0)
    ui_metric!(ui, "HDG:", app.heading_deg; is_int = false, size_px = 13.0f0, label_color = rgba(148, 163, 184), value_color = acc)
    ui_app_metrics!(ui, metrics; size_px = 12.0f0)
    end_container!(ui)
    end_container!(ui)

    # Main 3-Column Bridge Deck
    begin_hstack!(ui; gap = 12.0f0, weight = 1.0f0)

    # Left Glass Panel: Propulsion & Helm
    begin_glass_panel!(ui, glass_main; gap = 8.0f0, padding = Edges(14.0f0), width = 308.0f0)
    ui_label!(ui, "PROPULSION & HELM"; size_px = 14.0f0, color = acc, bold = true)
    app.warp_factor = ui_slider!(ui, widget_id("sc_warp_sld"), "Warp Factor", app.warp_factor, 0.0f0, 9.9f0; width = 260.0f0, height = 38.0f0)
    app.thruster_pct = ui_slider!(ui, widget_id("sc_thrust_sld"), "Impulse Thrusters (%)", app.thruster_pct, 0.0f0, 100.0f0; width = 260.0f0, height = 38.0f0)
    ui_canvas!(ui, gauges_id; width = 260.0f0, height = 136.0f0)
    ui_canvas!(ui, prop_id; width = 260.0f0, height = 176.0f0, weight = 1.0f0)

    begin_hstack!(ui; gap = 10.0f0)
    ui_metric!(ui, "SHIELD %", app.shield_integrity; is_int = false, size_px = 13.0f0, label_color = rgba(148, 163, 184), value_color = rgba(56, 189, 248), weight = 1.0f0)
    ui_metric!(ui, "HULL %", app.hull_integrity; is_int = false, size_px = 13.0f0, label_color = rgba(148, 163, 184), value_color = rgba(52, 211, 153), weight = 1.0f0)
    end_container!(ui)

    begin_hstack!(ui; gap = 10.0f0)
    ui_led!(ui, "NAV LOCK", STATUS_OK; size = 12.0f0)
    ui_led!(ui, "WARP COIL", app.warp_factor > 7.5f0 ? STATUS_WARN : STATUS_OK; size = 12.0f0)
    end_container!(ui)
    end_container!(ui)

    # Center Column: Panoramic Space Viewport + Tactical Radar + Waveforms
    begin_vstack!(ui; gap = 10.0f0, weight = 1.0f0)
    # Open space viewport (no glass panel here so planet & stars shine cleanly)
    begin_vstack!(ui; padding = Edges(8.0f0), height = 172.0f0)
    begin_hstack!(ui; gap = 8.0f0, align = ALIGN_CENTER)
    ui_label!(ui, "SECTOR 047  //  KEPLER-186 ORBITAL APPROACH"; size_px = 12.0f0, color = rgba(186, 230, 253, 210), weight = 1.0f0)
    alert_str = app.alert_level == STARSHIP_ALERT_RED ? "RED ALERT" :
                (app.alert_level == STARSHIP_ALERT_YELLOW ? "YELLOW ALERT" : "CONDITION GREEN")
    ui_badge!(ui, alert_str; color = acc, text_color = rgba(10, 14, 24))
    end_container!(ui)
    ui_spacer!(ui; weight = 1.0f0)
    end_container!(ui)

    # Tactical Radar Glass Panel
    begin_glass_panel!(ui, glass_main; gap = 6.0f0, padding = Edges(10.0f0), weight = 1.0f0)
    ui_canvas!(ui, radar_id; width = 280.0f0, height = 220.0f0, weight = 1.0f0)
    end_container!(ui)

    # Telemetry Waveforms Glass Panel (reuses backdrop blur)
    begin_glass_panel!(ui, glass_sub; gap = 4.0f0, padding = Edges(10.0f0), height = 148.0f0)
    ui_canvas!(ui, wave_id; width = 280.0f0, height = 120.0f0, weight = 1.0f0)
    end_container!(ui)
    end_container!(ui)

    # Right Glass Panel: Budget-Constrained Power Allocation
    begin_glass_panel!(ui, glass_main; gap = 8.0f0, padding = Edges(14.0f0), width = 326.0f0)
    ui_label!(ui, "POWER ALLOCATION MATRIX"; size_px = 14.0f0, color = acc, bold = true)

    begin_hstack!(ui; gap = 6.0f0)
    if ui_button!(ui, widget_id("sc_pwr_bal"), "Balanced"; min_w = 72.0f0, height = 26.0f0, weight = 1.0f0)
        apply_starship_power_preset!(app, 1)
    end
    if ui_button!(ui, widget_id("sc_pwr_cbt"), "Combat"; min_w = 72.0f0, height = 26.0f0, weight = 1.0f0)
        apply_starship_power_preset!(app, 2)
    end
    if ui_button!(ui, widget_id("sc_pwr_wrp"), "Max Warp"; min_w = 72.0f0, height = 26.0f0, weight = 1.0f0)
        apply_starship_power_preset!(app, 3)
    end
    end_container!(ui)

    ns = ui_slider!(ui, widget_id("sc_pwr_shields"), "Deflector Shields (%)", app.power_shields, 0.0f0, 100.0f0; width = 270.0f0, height = 36.0f0)
    ns != app.power_shields && set_starship_power!(app, 1, ns)

    nr = ui_slider!(ui, widget_id("sc_pwr_reactor"), "Reactor Cooling (%)", app.power_reactor, 0.0f0, 100.0f0; width = 270.0f0, height = 36.0f0)
    nr != app.power_reactor && set_starship_power!(app, 2, nr)

    nw = ui_slider!(ui, widget_id("sc_pwr_weapons"), "Phaser Array (%)", app.power_weapons, 0.0f0, 100.0f0; width = 270.0f0, height = 36.0f0)
    nw != app.power_weapons && set_starship_power!(app, 3, nw)

    ne = ui_slider!(ui, widget_id("sc_pwr_engines"), "Warp Engines (%)", app.power_engines, 0.0f0, 100.0f0; width = 270.0f0, height = 36.0f0)
    ne != app.power_engines && set_starship_power!(app, 4, ne)

    ui_canvas!(ui, pbars_id; width = 270.0f0, height = 112.0f0, weight = 1.0f0)

    ui_spacer!(ui; weight = 1.0f0)
    begin_hstack!(ui; gap = 10.0f0)
    ui_led!(ui, "DEFLECTOR", app.power_shields >= 15.0f0 ? STATUS_OK : STATUS_WARN; size = 12.0f0)
    ui_led!(ui, "PHASERS", app.power_weapons >= 25.0f0 ? STATUS_FAULT : STATUS_OK; size = 12.0f0)
    end_container!(ui)
    end_container!(ui)

    end_container!(ui)
    end_container!(ui)

    end_base!(ui, list)

    gr, _ = begin_canvas!(ui, list, gauges_id)
    _draw_helm_gauges!(list, ui.atlas, app, gr)
    end_canvas!(ui, list)

    ppr, _ = begin_canvas!(ui, list, prop_id)
    _draw_propulsion_telemetry!(list, ui.atlas, app, ppr)
    end_canvas!(ui, list)

    rr, _ = begin_canvas!(ui, list, radar_id)
    _draw_tactical_radar!(list, ui.atlas, app, rr)
    end_canvas!(ui, list)

    wr, _ = begin_canvas!(ui, list, wave_id)
    _draw_telemetry_waves!(list, ui.atlas, app, wr)
    end_canvas!(ui, list)

    pr, _ = begin_canvas!(ui, list, pbars_id)
    _draw_power_bars!(list, ui.atlas, app, pr)
    end_canvas!(ui, list)

    end_overlays!(ui, list)
    return nothing
end

build_starship_frame!(list::DrawList, app::StarshipConsoleState, ui::UIContext,
                      w::Float32, h::Float32)::Nothing =
    build_starship_frame!(list, app, ui, w, h, app.default_metrics)
