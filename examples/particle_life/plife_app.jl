# Strata ParticleLife 2D Interactive Simulation (M4-S4)
# Wait-free SnapshotBridge{PLifeSnapshot} + Core ui_heatmap! + Texture2D + export_png + 0 B/frame.

using Strata

const PLIFE_SPECIES = 6
const PLIFE_MIN_N   = 30
const PLIFE_MAX_N   = 600
const PLIFE_N       = 240
const PLIFE_GRID    = 24
const PLIFE_HIST    = 120
const PLIFE_W       = 600.0
const PLIFE_H       = 460.0

const PLIFE_COLORS = (
    rgba(56, 189, 248),  # cyan-blue
    rgba(52, 211, 153),  # emerald
    rgba(250, 204, 21),  # amber
    rgba(248, 113, 113), # rose
    rgba(167, 139, 250), # violet
    rgba(251, 146, 60),  # orange
)

@inline _pl_lcg(s::UInt32)::UInt32 = s * UInt32(1664525) + UInt32(1013904223)
@inline _pl_f64(s::UInt32)::Float64 = Float64(s >> 8) * (1.0 / 16777216.0)

mutable struct PLifeSnapshot
    xs::Vector{Float64}
    ys::Vector{Float64}
    species::Vector{UInt8}
    n_particles::Int32
    step_count::Int64
    ke_xs::Vector{Float64}
    ke_ys::Vector{Float64}
    ke_count::Int32
    density::Matrix{Float64}
    rules_snap::Matrix{Float64}
end

function PLifeSnapshot()
    kxs = Float64[Float64(i) for i in 1:PLIFE_HIST]
    kys = fill(NaN, PLIFE_HIST)
    return PLifeSnapshot(
        zeros(Float64, PLIFE_MAX_N), zeros(Float64, PLIFE_MAX_N), ones(UInt8, PLIFE_MAX_N),
        Int32(PLIFE_N), Int64(0), kxs, kys, Int32(0),
        zeros(Float64, PLIFE_GRID, PLIFE_GRID), zeros(Float64, PLIFE_SPECIES, PLIFE_SPECIES)
    )
end

mutable struct PLifeControl
    running::Threads.Atomic{Bool}
    paused::Threads.Atomic{Bool}
    pending_preset::Threads.Atomic{Int32}
    active_n::Threads.Atomic{Int32}
    friction::Threads.Atomic{Float64}
    force_scale::Threads.Atomic{Float64}
    radius::Threads.Atomic{Float64}
    rng_seed::UInt32
    xs::Vector{Float64}
    ys::Vector{Float64}
    vxs::Vector{Float64}
    vys::Vector{Float64}
    species::Vector{UInt8}
    rules::Matrix{Float64}
    ke_ys::Vector{Float64}
    ke_count::Int32
    step_count::Int64
    density::Matrix{Float64}
end

function _apply_plife_preset!(ctrl::PLifeControl, preset::Int32)::Nothing
    r = ctrl.rules
    if preset == Int32(1) # Symbiosis
        @inbounds for i in 1:PLIFE_SPECIES, j in 1:PLIFE_SPECIES
            r[i, j] = i == j ? 0.65 : (j == mod1(i + 1, PLIFE_SPECIES) ? 0.45 : -0.25)
        end
    elseif preset == Int32(2) # Chains
        @inbounds for i in 1:PLIFE_SPECIES, j in 1:PLIFE_SPECIES
            r[i, j] = i == j ? 0.25 : (j == mod1(i + 1, PLIFE_SPECIES) ? 0.85 : (j == mod1(i - 1, PLIFE_SPECIES) ? -0.45 : -0.10))
        end
    elseif preset == Int32(3) # Swarms
        @inbounds for i in 1:PLIFE_SPECIES, j in 1:PLIFE_SPECIES
            r[i, j] = i == j ? 0.90 : -0.35
        end
    elseif preset == Int32(5) # Scatter
        s = ctrl.rng_seed
        xs = ctrl.xs; ys = ctrl.ys; vxs = ctrl.vxs; vys = ctrl.vys
        @inbounds for i in 1:PLIFE_MAX_N
            s = _pl_lcg(s); xs[i] = _pl_f64(s) * PLIFE_W
            s = _pl_lcg(s); ys[i] = _pl_f64(s) * PLIFE_H
            vxs[i] = 0.0
            vys[i] = 0.0
        end
        ctrl.rng_seed = s
    else # Chaos / Randomize
        s = ctrl.rng_seed
        @inbounds for i in 1:PLIFE_SPECIES, j in 1:PLIFE_SPECIES
            s = _pl_lcg(s)
            r[i, j] = _pl_f64(s) * 2.0 - 1.0
        end
        ctrl.rng_seed = s
    end
    return nothing
end

function PLifeControl()
    xs = Vector{Float64}(undef, PLIFE_MAX_N)
    ys = Vector{Float64}(undef, PLIFE_MAX_N)
    vxs = zeros(Float64, PLIFE_MAX_N)
    vys = zeros(Float64, PLIFE_MAX_N)
    sp = Vector{UInt8}(undef, PLIFE_MAX_N)
    seed = UInt32(0x2468ace1)
    @inbounds for i in 1:PLIFE_MAX_N
        seed = _pl_lcg(seed); xs[i] = _pl_f64(seed) * PLIFE_W
        seed = _pl_lcg(seed); ys[i] = _pl_f64(seed) * PLIFE_H
        sp[i] = UInt8(mod1(i, PLIFE_SPECIES))
    end
    ctrl = PLifeControl(
        Threads.Atomic{Bool}(true), Threads.Atomic{Bool}(false),
        Threads.Atomic{Int32}(0), Threads.Atomic{Int32}(Int32(PLIFE_N)),
        Threads.Atomic{Float64}(0.86), Threads.Atomic{Float64}(1.2), Threads.Atomic{Float64}(75.0),
        seed, xs, ys, vxs, vys, sp,
        zeros(Float64, PLIFE_SPECIES, PLIFE_SPECIES),
        fill(NaN, PLIFE_HIST), Int32(0), Int64(0),
        zeros(Float64, PLIFE_GRID, PLIFE_GRID)
    )
    _apply_plife_preset!(ctrl, Int32(1))
    return ctrl
end

function step_plife!(bridge::SnapshotBridge{PLifeSnapshot}, ctrl::PLifeControl, dt::Float64)::Int64
    pset = Threads.atomic_xchg!(ctrl.pending_preset, Int32(0))
    pset > Int32(0) && _apply_plife_preset!(ctrl, pset)
    n = clamp(Int(ctrl.active_n[]), PLIFE_MIN_N, PLIFE_MAX_N)

    if !ctrl.paused[]
        fric = ctrl.friction[]
        fscale = ctrl.force_scale[] * 32.0 * dt
        rmax = max(ctrl.radius[], 10.0)
        rmin = rmax * 0.25
        inv_rmax = 1.0 / rmax
        xs = ctrl.xs; ys = ctrl.ys; vxs = ctrl.vxs; vys = ctrl.vys; sp = ctrl.species
        rules = ctrl.rules

        @inbounds for i in 1:n
            xi = xs[i]; yi = ys[i]; si = Int(sp[i])
            fx = 0.0; fy = 0.0
            for j in 1:n
                i == j && continue
                dx = xs[j] - xi
                dy = ys[j] - yi
                dx >  PLIFE_W * 0.5 && (dx -= PLIFE_W)
                dx < -PLIFE_W * 0.5 && (dx += PLIFE_W)
                dy >  PLIFE_H * 0.5 && (dy -= PLIFE_H)
                dy < -PLIFE_H * 0.5 && (dy += PLIFE_H)
                d2 = dx * dx + dy * dy
                (d2 <= 1e-6 || d2 >= rmax * rmax) && continue
                d = sqrt(d2)
                f = if d < rmin
                    1.4 * ((d / rmin) - 1.0)
                else
                    att = rules[si, Int(sp[j])]
                    mid = (rmin + rmax) * 0.5
                    half = max((rmax - rmin) * 0.5, 1e-6)
                    att * (1.0 - abs(d - mid) / half)
                end
                inv_d = f / d
                fx += dx * inv_d
                fy += dy * inv_d
            end
            vx = vxs[i] * fric + fx * fscale
            vy = vys[i] * fric + fy * fscale
            v2 = vx * vx + vy * vy
            if v2 > 144.0
                s = 12.0 / sqrt(v2)
                vx *= s
                vy *= s
            end
            vxs[i] = vx
            vys[i] = vy
        end

        ke_sum = 0.0
        fill!(ctrl.density, 0.0)
        @inbounds for i in 1:n
            nx = xs[i] + vxs[i] * dt * 60.0
            ny = ys[i] + vys[i] * dt * 60.0
            nx < 0.0 && (nx += PLIFE_W); nx >= PLIFE_W && (nx -= PLIFE_W)
            ny < 0.0 && (ny += PLIFE_H); ny >= PLIFE_H && (ny -= PLIFE_H)
            xs[i] = nx; ys[i] = ny
            ke_sum += 0.5 * (vxs[i] * vxs[i] + vys[i] * vys[i])
            gx = clamp(unsafe_trunc(Int, floor((nx / PLIFE_W) * Float64(PLIFE_GRID))) + 1, 1, PLIFE_GRID)
            gy = clamp(unsafe_trunc(Int, floor((ny / PLIFE_H) * Float64(PLIFE_GRID))) + 1, 1, PLIFE_GRID)
            ctrl.density[gy, gx] += 1.0
        end

        mean_ke = ke_sum / Float64(n)
        kc = Int(ctrl.ke_count)
        if kc >= PLIFE_HIST
            @inbounds for i in 1:(PLIFE_HIST - 1)
                ctrl.ke_ys[i] = ctrl.ke_ys[i + 1]
            end
            ctrl.ke_ys[PLIFE_HIST] = mean_ke
        else
            kc += 1
            @inbounds ctrl.ke_ys[kc] = mean_ke
            ctrl.ke_count = Int32(kc)
        end
        ctrl.step_count += Int64(1)
    end

    dst = writer_buffer(bridge)
    @inbounds for i in 1:n
        dst.xs[i] = ctrl.xs[i]
        dst.ys[i] = ctrl.ys[i]
        dst.species[i] = ctrl.species[i]
    end
    @inbounds for i in 1:PLIFE_HIST
        dst.ke_ys[i] = ctrl.ke_ys[i]
    end
    @inbounds for i in eachindex(ctrl.density)
        dst.density[i] = ctrl.density[i]
    end
    @inbounds for i in eachindex(ctrl.rules)
        dst.rules_snap[i] = ctrl.rules[i]
    end
    dst.n_particles = Int32(n)
    dst.step_count = ctrl.step_count
    dst.ke_count = ctrl.ke_count
    return publish!(bridge)
end

function _plife_producer_loop(bridge::SnapshotBridge{PLifeSnapshot}, ctrl::PLifeControl)::Nothing
    while ctrl.running[]
        step_plife!(bridge, ctrl, 0.016)
        Strata.platform_sleep_us(UInt32(16_000))
    end
    return nothing
end

mutable struct PLifeAppState
    bridge::SnapshotBridge{PLifeSnapshot}
    ctrl::PLifeControl
    light_mode::Bool
    show_density_hm::Bool
    count_s::Float32
    friction_s::Float32
    force_s::Float32
    radius_s::Float32
    status_msg::String
    density_hm::HeatmapState
    plot_state::PlotState
    series_views::Vector{PlotSeriesView}
    plot_config::PlotConfig
    default_metrics::AppMetrics
end

function PLifeAppState()
    bridge = SnapshotBridge(PLifeSnapshot(), PLifeSnapshot(), PLifeSnapshot())
    ctrl = PLifeControl()
    for _ in 1:20
        step_plife!(bridge, ctrl, 0.016)
        acquire_latest!(bridge)
    end
    snap, _, _ = acquire_latest!(bridge)
    dhm = HeatmapState(PLIFE_GRID, PLIFE_GRID; cmap = CMAP_INFERNO)
    update_heatmap!(dhm, snap.density; auto_range = true)
    sv = PlotSeriesView[PlotSeriesView(snap.ke_xs, snap.ke_ys, rgba(56, 189, 248); label = "Mean KE")]
    markers = PlotMarker[PlotMarker(0x01, 2.0; color = rgba(250, 204, 21), label = "Equilibrium")]
    pcfg = PlotConfig(
        title = "Mean Kinetic Energy",
        x_label = "Sample",
        y_label = "KE",
        kind = PLOT_LINE,
        log_y = false,
        show_legend = true,
        default_domain = PlotDomain(1.0, Float64(PLIFE_HIST), 0.0, 5.0),
        markers = markers
    )
    return PLifeAppState(
        bridge, ctrl, false, false,
        Float32(PLIFE_N), 0.86f0, 1.20f0, 75.0f0, "Ready",
        dhm, PlotState(pcfg.default_domain), sv, pcfg, AppMetrics()
    )
end

function _draw_particles!(list::DrawList, buf::LayoutBuffer, theme::Theme,
                          r::Rect, snap::PLifeSnapshot)::Nothing
    (r.w <= 4.0f0 || r.h <= 4.0f0) && return nothing
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_md), Fill(theme.surface))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_md), Stroke(theme.border, 1.0f0))
    Strata._push_clip!(list, buf, Rect(r.x + 2.0f0, r.y + 2.0f0, r.w - 4.0f0, r.h - 4.0f0))
    sx = r.w / Float32(PLIFE_W)
    sy = r.h / Float32(PLIFE_H)
    n = Int(snap.n_particles)
    @inbounds for i in 1:n
        px = r.x + Float32(snap.xs[i]) * sx
        py = r.y + Float32(snap.ys[i]) * sy
        col = PLIFE_COLORS[clamp(Int(snap.species[i]), 1, PLIFE_SPECIES)]
        draw!(list, Circle(px, py, 3.6f0), Fill(col))
    end
    Strata._pop_clip!(list, buf)
    return nothing
end

function _rule_cell_color(val::Float64, light_mode::Bool)::ColorRGBA
    v = clamp(val, -1.0, 1.0)
    av = abs(v)
    if av <= 0.01
        return light_mode ? rgba(226, 232, 240) : rgba(36, 42, 56)
    end
    t = 0.18 + 0.82 * av
    if v > 0.0
        base_r, base_g, base_b = light_mode ? (220.0, 235.0, 224.0) : (26.0, 34.0, 46.0)
        r = unsafe_trunc(UInt8, clamp(round(Int, base_r + (28.0 - base_r) * t), 0, 255))
        g = unsafe_trunc(UInt8, clamp(round(Int, base_g + (197.0 - base_g) * t), 0, 255))
        b = unsafe_trunc(UInt8, clamp(round(Int, base_b + (94.0 - base_b) * t), 0, 255))
        return rgba(r, g, b)
    else
        base_r, base_g, base_b = light_mode ? (238.0, 224.0, 226.0) : (38.0, 28.0, 38.0)
        r = unsafe_trunc(UInt8, clamp(round(Int, base_r + (235.0 - base_r) * t), 0, 255))
        g = unsafe_trunc(UInt8, clamp(round(Int, base_g + (64.0 - base_g) * t), 0, 255))
        b = unsafe_trunc(UInt8, clamp(round(Int, base_b + (72.0 - base_b) * t), 0, 255))
        return rgba(r, g, b)
    end
end

function _draw_rule_val!(list::DrawList, atlas::SDFFontAtlas, cx::Float32, cy::Float32,
                         val::Float64, size_px::Float32, col::ColorRGBA)::Nothing
    tenths = clamp(round(Int, val * 10.0), -10, 10)
    sc = max(floor(size_px / 8.0f0 + 0.5f0), 1.0f0)
    nchars = tenths == 0 ? 3 : (abs(tenths) == 10 ? 4 : 3)
    w_est = Float32(nchars) * size_px * 0.52f0
    x = cx - w_est * 0.5f0
    y = cy - size_px * 0.5f0
    by = atlas.loaded ? (y + atlas.ascent * (size_px / atlas.base_px)) : y
    if tenths == 0
        x = Strata._emit_sdf_byte!(list, atlas, x, y, by, size_px, sc, UInt8('0'), col)
        x = Strata._emit_sdf_byte!(list, atlas, x, y, by, size_px, sc, UInt8('.'), col)
        Strata._emit_sdf_byte!(list, atlas, x, y, by, size_px, sc, UInt8('0'), col)
    elseif abs(tenths) == 10
        x = Strata._emit_sdf_byte!(list, atlas, x, y, by, size_px, sc, tenths > 0 ? UInt8('+') : UInt8('-'), col)
        x = Strata._emit_sdf_byte!(list, atlas, x, y, by, size_px, sc, UInt8('1'), col)
        x = Strata._emit_sdf_byte!(list, atlas, x, y, by, size_px, sc, UInt8('.'), col)
        Strata._emit_sdf_byte!(list, atlas, x, y, by, size_px, sc, UInt8('0'), col)
    else
        x = Strata._emit_sdf_byte!(list, atlas, x, y, by, size_px, sc, tenths > 0 ? UInt8('+') : UInt8('-'), col)
        x = Strata._emit_sdf_byte!(list, atlas, x, y, by, size_px, sc, UInt8('.'), col)
        Strata._emit_sdf_byte!(list, atlas, x, y, by, size_px, sc, UInt8('0') + UInt8(abs(tenths)), col)
    end
    return nothing
end

@inline function _matrix_cell_geometry(r::Rect)
    pad = 8.0f0
    side = min(r.w - 2.0f0 * pad, r.h - 2.0f0 * pad)
    ox = r.x + (r.w - side) * 0.5f0
    oy = r.y + (r.h - side) * 0.5f0
    hdr = max(floor(side * 0.13f0), 18.0f0)
    grid_side = side - hdr
    cell = grid_side / Float32(PLIFE_SPECIES)
    gap = 3.0f0
    block = max(cell - gap, 6.0f0)
    return (ox, oy, hdr, ox + hdr, oy + hdr, cell, gap, block)
end

function _draw_and_handle_rules_matrix!(list::DrawList, ui::UIContext, app::PLifeAppState,
                                        r::Rect, snap::PLifeSnapshot, can_interact::Bool)::Nothing
    (r.w <= 40.0f0 || r.h <= 40.0f0) && return nothing
    th = ui.theme
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, th.radius_md), Fill(th.surface))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, th.radius_md), Stroke(th.border, 1.0f0))

    ox, oy, hdr, gx, gy, cell, gap, block = _matrix_cell_geometry(r)
    inp = ui.input
    hov_i = 0
    hov_j = 0
    if can_interact && inp.mouse_x >= gx && inp.mouse_x < gx + cell * Float32(PLIFE_SPECIES) &&
       inp.mouse_y >= gy && inp.mouse_y < gy + cell * Float32(PLIFE_SPECIES)
        j = clamp(unsafe_trunc(Int, floor((inp.mouse_x - gx) / cell)) + 1, 1, PLIFE_SPECIES)
        i = clamp(unsafe_trunc(Int, floor((inp.mouse_y - gy) / cell)) + 1, 1, PLIFE_SPECIES)
        bx = gx + Float32(j - 1) * cell + gap * 0.5f0
        by = gy + Float32(i - 1) * cell + gap * 0.5f0
        if inp.mouse_x >= bx && inp.mouse_x <= bx + block && inp.mouse_y >= by && inp.mouse_y <= by + block
            hov_i = i
            hov_j = j
            cur = app.ctrl.rules[i, j]
            nxt = cur
            changed_cell = false
            if inp.mouse_clicked
                nxt = round((cur + 0.25) * 20.0) / 20.0
                nxt > 1.001 && (nxt = -1.0)
                changed_cell = true
            elseif inp.mouse_right_clicked
                nxt = round((cur - 0.25) * 20.0) / 20.0
                nxt < -1.001 && (nxt = 1.0)
                changed_cell = true
            elseif inp.wheel_y != 0.0f0
                delta = inp.wheel_y > 0.0f0 ? 0.10 : -0.10
                nxt = clamp(round((cur + delta) * 20.0) / 20.0, -1.0, 1.0)
                changed_cell = true
            end
            if changed_cell
                app.ctrl.rules[i, j] = nxt
                snap.rules_snap[i, j] = nxt
            end
        end
    end

    dot_r = clamp(hdr * 0.34f0, 4.5f0, 8.5f0)
    @inbounds for k in 1:PLIFE_SPECIES
        ck = PLIFE_COLORS[k]
        cx = gx + (Float32(k) - 0.5f0) * cell
        cy = oy + hdr * 0.5f0
        if k == hov_j
            draw!(list, Circle(cx, cy, dot_r + 2.2f0), Stroke(th.text, 1.5f0))
        end
        draw!(list, Circle(cx, cy, dot_r), Fill(ck))

        lx = ox + hdr * 0.5f0
        ly = gy + (Float32(k) - 0.5f0) * cell
        if k == hov_i
            draw!(list, Circle(lx, ly, dot_r + 2.2f0), Stroke(th.text, 1.5f0))
        end
        draw!(list, Circle(lx, ly, dot_r), Fill(ck))
    end

    @inbounds for i in 1:PLIFE_SPECIES, j in 1:PLIFE_SPECIES
        bx = gx + Float32(j - 1) * cell + gap * 0.5f0
        by = gy + Float32(i - 1) * cell + gap * 0.5f0
        val = snap.rules_snap[i, j]
        bg = _rule_cell_color(val, app.light_mode)
        draw!(list, RoundedRect(bx, by, block, block, 4.0f0), Fill(bg))
        if i == hov_i && j == hov_j
            draw!(list, RoundedRect(bx, by, block, block, 4.0f0), Stroke(th.text, 2.0f0))
        else
            draw!(list, RoundedRect(bx, by, block, block, 4.0f0), Stroke(th.border, 1.0f0))
        end
        if block >= 22.0f0
            tcol = (app.light_mode && abs(val) < 0.45) ? th.text : rgba(248, 250, 252)
            _draw_rule_val!(list, ui.atlas, bx + block * 0.5f0, by + block * 0.5f0, val, 10.0f0, tcol)
        end
    end
    return nothing
end

function build_plife_frame!(list::DrawList, app::PLifeAppState, ui::UIContext, w::Float32, h::Float32,
                            metrics::AppMetrics)::Nothing
    reset!(list)
    set_theme!(ui, app.light_mode ? light_theme() : dark_theme())
    th = ui.theme

    snap, _, changed = acquire_latest!(app.bridge)
    if changed
        update_heatmap!(app.density_hm, snap.density; auto_range = true)
        @inbounds app.series_views[1] = PlotSeriesView(snap.ke_xs, snap.ke_ys, rgba(56, 189, 248); label = "Mean KE")
    end

    canvas_id = widget_id("plife_canvas")
    plot_id = widget_id("plife_plot")
    matrix_id = widget_id("pl_rules_mat")

    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    !app.ctrl.paused[] && ui_request_frame!(ui)
    begin_vstack!(ui; gap = 10.0f0, padding = Edges(10.0f0), weight = 1.0f0)

    # Toolbar
    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER, height = 34.0f0)
    ui_label!(ui, "ParticleLife 2D Simulation"; size_px = 20.0f0, color = th.text)
    ui_label!(ui, app.status_msg; size_px = 13.0f0, color = th.text_muted, weight = 1.0f0)
    th_id = widget_id("plife_theme")
    if ui_button!(ui, th_id, app.light_mode ? "Dark" : "Light"; min_w = 64.0f0, height = 30.0f0,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        app.light_mode = !app.light_mode
    end
    ui_tooltip!(ui, th_id, "Toggle Light / Dark theme")
    ui_metric!(ui, "Steps:", Float32(snap.step_count); is_int = true, size_px = 14.0f0, label_color = th.text_muted, value_color = th.accent_hover)
    ui_app_metrics!(ui, metrics; size_px = 13.0f0)
    end_container!(ui)

    begin_split!(ui, widget_id("plife_split"); vertical = false, default_ratio = 0.29f0, min_px = 290.0f0, weight = 1.0f0)
    begin_panel!(ui, "Simulation Controls"; weight = 1.0f0, padding = Edges(10.0f0), gap = 6.0f0)

    is_paused = app.ctrl.paused[]
    begin_hstack!(ui; gap = 6.0f0)
    if ui_button!(ui, widget_id("pl_pause"), is_paused ? "Resume" : "Pause"; min_w = 100.0f0, height = 30.0f0, weight = 1.0f0)
        app.ctrl.paused[] = !is_paused
    end
    if ui_button!(ui, widget_id("pl_scatter"), "Scatter"; min_w = 100.0f0, height = 30.0f0, weight = 1.0f0)
        app.ctrl.pending_preset[] = Int32(5)
    end
    end_container!(ui)

    ui_label!(ui, "Rule Presets"; size_px = 12.0f0, color = th.text_muted)
    begin_hstack!(ui; gap = 6.0f0)
    if ui_button!(ui, widget_id("pl_p1"), "Sym"; min_w = 54.0f0, height = 26.0f0, weight = 1.0f0)
        app.ctrl.pending_preset[] = Int32(1)
    end
    if ui_button!(ui, widget_id("pl_p2"), "Chain"; min_w = 54.0f0, height = 26.0f0, weight = 1.0f0)
        app.ctrl.pending_preset[] = Int32(2)
    end
    if ui_button!(ui, widget_id("pl_p3"), "Swarm"; min_w = 54.0f0, height = 26.0f0, weight = 1.0f0)
        app.ctrl.pending_preset[] = Int32(3)
    end
    if ui_button!(ui, widget_id("pl_p4"), "Rand"; min_w = 54.0f0, height = 26.0f0, weight = 1.0f0)
        app.ctrl.pending_preset[] = Int32(4)
    end
    end_container!(ui)

    new_n = ui_slider!(ui, widget_id("pl_count"), "Particles", app.count_s, Float32(PLIFE_MIN_N), Float32(PLIFE_MAX_N); width = 200.0f0)
    if new_n != app.count_s
        app.count_s = new_n
        app.ctrl.active_n[] = Int32(clamp(round(Int, new_n), PLIFE_MIN_N, PLIFE_MAX_N))
    end
    new_f = ui_slider!(ui, widget_id("pl_fric"), "Friction", app.friction_s, 0.50f0, 0.98f0; width = 200.0f0)
    if new_f != app.friction_s
        app.friction_s = new_f; app.ctrl.friction[] = Float64(new_f)
    end
    new_fs = ui_slider!(ui, widget_id("pl_force"), "Force", app.force_s, 0.2f0, 3.0f0; width = 200.0f0)
    if new_fs != app.force_s
        app.force_s = new_fs; app.ctrl.force_scale[] = Float64(new_fs)
    end
    new_r = ui_slider!(ui, widget_id("pl_rad"), "Radius", app.radius_s, 25.0f0, 140.0f0; width = 200.0f0)
    if new_r != app.radius_s
        app.radius_s = new_r; app.ctrl.radius[] = Float64(new_r)
    end

    app.show_density_hm = ui_toggle!(ui, widget_id("pl_hm_tog"), "Spatial Density Heatmap", app.show_density_hm; height = 24.0f0)
    ui_label!(ui, "Force Matrix (L/R click, Scroll)"; size_px = 12.0f0, color = th.text_muted)
    ui_canvas!(ui, matrix_id; width = 240.0f0, height = 220.0f0, weight = 1.0f0)
    end_container!(ui)

    split_second!(ui)
    begin_split!(ui, widget_id("plife_right"); vertical = true, default_ratio = 0.66f0, min_px = 140.0f0, weight = 1.0f0)
    if app.show_density_hm
        ui_heatmap!(ui, canvas_id, app.density_hm, snap.density;
                    title = "Spatial Density Heatmap", show_colorbar = true, width = 360.0f0, height = 240.0f0, weight = 1.0f0)
    else
        ui_canvas!(ui, canvas_id; width = 360.0f0, height = 240.0f0, weight = 1.0f0)
    end
    split_second!(ui)
    ui_plot!(ui, plot_id, app.plot_state, app.series_views, app.plot_config;
             width = 360.0f0, height = 130.0f0, weight = 1.0f0)
    end_split!(ui)
    end_split!(ui)

    end_container!(ui)

    if begin_context_menu!(ui, widget_id("plife_ctx"), plot_id; width = 168.0f0)
        if ui_menu_item!(ui, widget_id("pl_ctx_reset"), "Reset Zoom")
            reset_plot_zoom!(app.plot_state)
        end
        if ui_menu_item!(ui, widget_id("pl_ctx_csv"), "Export CSV")
            ok = export_plot_csv("plife_export.csv", app.series_views)
            app.status_msg = ok ? "Exported plife_export.csv" : "CSV export failed"
        end
        if ui_menu_item!(ui, widget_id("pl_ctx_png"), "Export Heatmap PNG")
            ok = export_png("plife_heatmap.png", app.density_hm.tex)
            app.status_msg = ok ? "Exported plife_heatmap.png" : "PNG export failed"
        end
        end_context_menu!(ui)
    end

    end_base!(ui, list)
    mr, m_interact = begin_canvas!(ui, list, matrix_id)
    _draw_and_handle_rules_matrix!(list, ui, app, mr, snap, m_interact)
    end_canvas!(ui, list)
    if !app.show_density_hm
        cr, _ = begin_canvas!(ui, list, canvas_id)
        _draw_particles!(list, ui.layout, th, cr, snap)
        end_canvas!(ui, list)
    end
    end_overlays!(ui, list)
    return nothing
end

build_plife_frame!(list::DrawList, app::PLifeAppState, ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_plife_frame!(list, app, ui, w, h, app.default_metrics)
