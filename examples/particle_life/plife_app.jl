include("../demo_theme.jl")

# Strata ParticleLife 2D Interactive Simulation (Flagship Showcase)
# Uniform spatial grid cell-lists, 6-species attraction/repulsion matrix,
# preallocated fading trail ring buffer, cosmic glow rendering, and 0 B/frame.

using Strata

const PLIFE_SPECIES   = 6
const PLIFE_MIN_N     = 30
const PLIFE_MAX_N     = 2400
const PLIFE_N         = 1500
const PLIFE_GRID      = 24
const PLIFE_HIST      = 120
const PLIFE_TRAIL_LEN = 4
const PLIFE_CELL_MAX  = 64
const PLIFE_W         = 900.0
const PLIFE_H         = 720.0

const PLIFE_COLORS = (
    rgba(34, 211, 238),   # 1: Electric Cyan
    rgba(52, 211, 153),   # 2: Neon Emerald
    rgba(250, 204, 21),   # 3: Solar Gold
    rgba(244, 63, 94),    # 4: Plasma Rose
    rgba(168, 85, 247),   # 5: Ultraviolet
    rgba(251, 146, 60),   # 6: Comet Amber
)

const PLIFE_PRESET_NAMES = (
    "Symbiosis",
    "Chains",
    "Clusters",
    "Chaos",
    "Reset",
    "Snakes",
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
    trail_x::Matrix{Float32}
    trail_y::Matrix{Float32}
    trail_head::Int32
    step_ms::Float32
    active_preset::Int32
end

function PLifeSnapshot()
    kxs = Float64[Float64(i) for i in 1:PLIFE_HIST]
    kys = fill(NaN, PLIFE_HIST)
    return PLifeSnapshot(
        zeros(Float64, PLIFE_MAX_N), zeros(Float64, PLIFE_MAX_N), ones(UInt8, PLIFE_MAX_N),
        Int32(PLIFE_N), Int64(0), kxs, kys, Int32(0),
        zeros(Float64, PLIFE_GRID, PLIFE_GRID), zeros(Float64, PLIFE_SPECIES, PLIFE_SPECIES),
        zeros(Float32, PLIFE_TRAIL_LEN, PLIFE_MAX_N), zeros(Float32, PLIFE_TRAIL_LEN, PLIFE_MAX_N),
        Int32(1), 0.0f0, Int32(1),
    )
end

mutable struct PLifeControl
    running::Threads.Atomic{Bool}
    paused::Threads.Atomic{Bool}
    step_once::Threads.Atomic{Bool}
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
    trail_x::Matrix{Float32}
    trail_y::Matrix{Float32}
    trail_head::Int32
    cell_head::Vector{Int32}
    cell_next::Vector{Int32}
    step_ms::Float32
    active_preset::Int32
end

function _reset_trails!(ctrl::PLifeControl)::Nothing
    tx = ctrl.trail_x; ty = ctrl.trail_y
    xs = ctrl.xs; ys = ctrl.ys
    @inbounds for i in 1:PLIFE_MAX_N
        fx = Float32(xs[i]); fy = Float32(ys[i])
        for k in 1:PLIFE_TRAIL_LEN
            tx[k, i] = fx
            ty[k, i] = fy
        end
    end
    ctrl.trail_head = Int32(1)
    return nothing
end

function _apply_plife_preset!(ctrl::PLifeControl, preset::Int32)::Nothing
    r = ctrl.rules
    if preset == Int32(1) # Symbiosis
        @inbounds for i in 1:PLIFE_SPECIES, j in 1:PLIFE_SPECIES
            if i == j
                r[i, j] = 0.65
            elseif j == mod1(i + 1, PLIFE_SPECIES)
                r[i, j] = 0.50
            elseif j == mod1(i + 2, PLIFE_SPECIES)
                r[i, j] = -0.20
            else
                r[i, j] = -0.35
            end
        end
        ctrl.active_preset = Int32(1)
    elseif preset == Int32(2) # Chains
        @inbounds for i in 1:PLIFE_SPECIES, j in 1:PLIFE_SPECIES
            if i == j
                r[i, j] = 0.25
            elseif j == mod1(i + 1, PLIFE_SPECIES)
                r[i, j] = 0.85
            elseif j == mod1(i - 1, PLIFE_SPECIES)
                r[i, j] = -0.45
            else
                r[i, j] = -0.10
            end
        end
        ctrl.active_preset = Int32(2)
    elseif preset == Int32(3) # Clusters (galaxies)
        @inbounds for i in 1:PLIFE_SPECIES, j in 1:PLIFE_SPECIES
            if i == j
                r[i, j] = 0.90
            elseif mod1(i + j, 2) == 1
                r[i, j] = -0.45
            else
                r[i, j] = 0.15
            end
        end
        ctrl.active_preset = Int32(3)
    elseif preset == Int32(6) # Snakes
        @inbounds for i in 1:PLIFE_SPECIES, j in 1:PLIFE_SPECIES
            if i == j
                r[i, j] = 0.90
            elseif j == mod1(i + 1, PLIFE_SPECIES)
                r[i, j] = 0.60
            elseif j == mod1(i - 1, PLIFE_SPECIES)
                r[i, j] = -0.35
            else
                r[i, j] = -0.15
            end
        end
        ctrl.active_preset = Int32(6)
    elseif preset == Int32(5) # Reset / Scatter
        s = ctrl.rng_seed
        xs = ctrl.xs; ys = ctrl.ys; vxs = ctrl.vxs; vys = ctrl.vys
        @inbounds for i in 1:PLIFE_MAX_N
            s = _pl_lcg(s); xs[i] = _pl_f64(s) * PLIFE_W
            s = _pl_lcg(s); ys[i] = _pl_f64(s) * PLIFE_H
            vxs[i] = 0.0
            vys[i] = 0.0
        end
        ctrl.rng_seed = s
        _reset_trails!(ctrl)
    else # Chaos / Randomize (4)
        s = ctrl.rng_seed
        @inbounds for i in 1:PLIFE_SPECIES, j in 1:PLIFE_SPECIES
            s = _pl_lcg(s)
            r[i, j] = round((_pl_f64(s) * 2.0 - 1.0) * 20.0) / 20.0
        end
        ctrl.rng_seed = s
        ctrl.active_preset = Int32(4)
    end
    return nothing
end

function PLifeControl(; seed::UInt32 = UInt32(0x2468ace1))
    xs = Vector{Float64}(undef, PLIFE_MAX_N)
    ys = Vector{Float64}(undef, PLIFE_MAX_N)
    vxs = zeros(Float64, PLIFE_MAX_N)
    vys = zeros(Float64, PLIFE_MAX_N)
    sp = Vector{UInt8}(undef, PLIFE_MAX_N)
    s = seed
    @inbounds for i in 1:PLIFE_MAX_N
        s = _pl_lcg(s); xs[i] = _pl_f64(s) * PLIFE_W
        s = _pl_lcg(s); ys[i] = _pl_f64(s) * PLIFE_H
        sp[i] = UInt8(mod1(i, PLIFE_SPECIES))
    end
    ctrl = PLifeControl(
        Threads.Atomic{Bool}(true), Threads.Atomic{Bool}(false), Threads.Atomic{Bool}(false),
        Threads.Atomic{Int32}(0), Threads.Atomic{Int32}(Int32(PLIFE_N)),
        Threads.Atomic{Float64}(0.84), Threads.Atomic{Float64}(1.25), Threads.Atomic{Float64}(75.0),
        s, xs, ys, vxs, vys, sp,
        zeros(Float64, PLIFE_SPECIES, PLIFE_SPECIES),
        fill(NaN, PLIFE_HIST), Int32(0), Int64(0),
        zeros(Float64, PLIFE_GRID, PLIFE_GRID),
        zeros(Float32, PLIFE_TRAIL_LEN, PLIFE_MAX_N),
        zeros(Float32, PLIFE_TRAIL_LEN, PLIFE_MAX_N),
        Int32(1),
        zeros(Int32, PLIFE_CELL_MAX * PLIFE_CELL_MAX),
        zeros(Int32, PLIFE_MAX_N),
        0.0f0, Int32(1),
    )
    _reset_trails!(ctrl)
    _apply_plife_preset!(ctrl, Int32(1))
    return ctrl
end

@inline function _wrap_coord(v::Float64, span::Float64)::Float64
    if v < 0.0
        v += span
        v < 0.0 && (v = mod(v, span))
    elseif v >= span
        v -= span
        v >= span && (v = mod(v, span))
    end
    return v
end

function step_plife!(bridge::SnapshotBridge{PLifeSnapshot}, ctrl::PLifeControl, dt::Float64)::Int64
    pset = Threads.atomic_xchg!(ctrl.pending_preset, Int32(0))
    pset > Int32(0) && _apply_plife_preset!(ctrl, pset)
    n = clamp(Int(ctrl.active_n[]), PLIFE_MIN_N, PLIFE_MAX_N)
    do_step = !ctrl.paused[] || Threads.atomic_xchg!(ctrl.step_once, false)

    if do_step
        t0 = time_ns()
        fric = ctrl.friction[]
        fscale = ctrl.force_scale[] * 32.0 * dt
        rmax = max(ctrl.radius[], 10.0)
        rmax2 = rmax * rmax
        rmin = rmax * 0.24
        mid = (rmin + rmax) * 0.5
        inv_half = 1.0 / max((rmax - rmin) * 0.5, 1e-6)
        inv_rmin = 1.0 / max(rmin, 1e-6)

        xs = ctrl.xs; ys = ctrl.ys; vxs = ctrl.vxs; vys = ctrl.vys; sp = ctrl.species
        rules = ctrl.rules

        # Uniform spatial grid cell-list (cell size >= rmax so 3x3 covers all neighbors)
        nx_c = clamp(unsafe_trunc(Int, floor(PLIFE_W / rmax)), 3, PLIFE_CELL_MAX)
        ny_c = clamp(unsafe_trunc(Int, floor(PLIFE_H / rmax)), 3, PLIFE_CELL_MAX)
        inv_cw = Float64(nx_c) / PLIFE_W
        inv_ch = Float64(ny_c) / PLIFE_H
        n_cells = nx_c * ny_c
        chead = ctrl.cell_head
        cnext = ctrl.cell_next

        @inbounds for c in 1:n_cells
            chead[c] = Int32(0)
        end
        @inbounds for i in 1:n
            cx = clamp(unsafe_trunc(Int, floor(xs[i] * inv_cw)), 0, nx_c - 1)
            cy = clamp(unsafe_trunc(Int, floor(ys[i] * inv_ch)), 0, ny_c - 1)
            cid = cy * nx_c + cx + 1
            cnext[i] = chead[cid]
            chead[cid] = Int32(i)
        end

        hw = PLIFE_W * 0.5
        hh = PLIFE_H * 0.5
        @inbounds for i in 1:n
            xi = xs[i]; yi = ys[i]; si = Int(sp[i])
            cxi = clamp(unsafe_trunc(Int, floor(xi * inv_cw)), 0, nx_c - 1)
            cyi = clamp(unsafe_trunc(Int, floor(yi * inv_ch)), 0, ny_c - 1)
            fx = 0.0; fy = 0.0

            for oy in -1:1
                ny_idx = cyi + oy
                ny_idx < 0 && (ny_idx += ny_c)
                ny_idx >= ny_c && (ny_idx -= ny_c)
                row_off = ny_idx * nx_c
                for ox in -1:1
                    nx_idx = cxi + ox
                    nx_idx < 0 && (nx_idx += nx_c)
                    nx_idx >= nx_c && (nx_idx -= nx_c)
                    j = Int(chead[row_off + nx_idx + 1])
                    while j != 0
                        if j != i
                            dx = xs[j] - xi
                            dy = ys[j] - yi
                            dx >  hw && (dx -= PLIFE_W)
                            dx < -hw && (dx += PLIFE_W)
                            dy >  hh && (dy -= PLIFE_H)
                            dy < -hh && (dy += PLIFE_H)
                            d2 = dx * dx + dy * dy
                            if d2 > 1e-6 && d2 < rmax2
                                d = sqrt(d2)
                                f = if d < rmin
                                    1.6 * (d * inv_rmin - 1.0)
                                else
                                    att = rules[si, Int(sp[j])]
                                    att * (1.0 - abs(d - mid) * inv_half)
                                end
                                inv_d = f / d
                                fx += dx * inv_d
                                fy += dy * inv_d
                            end
                        end
                        j = Int(cnext[j])
                    end
                end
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

        head = Int(ctrl.trail_head) + 1
        head > PLIFE_TRAIL_LEN && (head = 1)
        ctrl.trail_head = Int32(head)
        tx = ctrl.trail_x; ty = ctrl.trail_y

        ke_sum = 0.0
        fill!(ctrl.density, 0.0)
        @inbounds for i in 1:n
            nx = _wrap_coord(xs[i] + vxs[i] * dt * 60.0, PLIFE_W)
            ny = _wrap_coord(ys[i] + vys[i] * dt * 60.0, PLIFE_H)
            xs[i] = nx; ys[i] = ny
            tx[head, i] = Float32(nx)
            ty[head, i] = Float32(ny)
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
        ctrl.step_ms = Float32(time_ns() - t0) * 1.0f-6
    end

    dst = writer_buffer(bridge)
    @inbounds for i in 1:n
        dst.xs[i] = ctrl.xs[i]
        dst.ys[i] = ctrl.ys[i]
        dst.species[i] = ctrl.species[i]
        for k in 1:PLIFE_TRAIL_LEN
            dst.trail_x[k, i] = ctrl.trail_x[k, i]
            dst.trail_y[k, i] = ctrl.trail_y[k, i]
        end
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
    dst.trail_head = ctrl.trail_head
    dst.step_ms = ctrl.step_ms
    dst.active_preset = ctrl.active_preset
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
    show_trails::Bool
    show_ke_plot::Bool
    count_s::Float32
    friction_s::Float32
    force_s::Float32
    radius_s::Float32
    dragging_matrix::Bool
    drag_paint_val::Float64
    last_drag_i::Int
    last_drag_j::Int
    status_msg::String
    density_hm::HeatmapState
    plot_state::PlotState
    series_views::Vector{PlotSeriesView}
    plot_config::PlotConfig
    default_metrics::AppMetrics
end

function PLifeAppState(; seed::UInt32 = UInt32(0x2468ace1))
    bridge = SnapshotBridge(PLifeSnapshot(), PLifeSnapshot(), PLifeSnapshot())
    ctrl = PLifeControl(; seed = seed)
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
        markers = markers,
    )
    return PLifeAppState(
        bridge, ctrl, false, false, true, false,
        Float32(PLIFE_N), 0.84f0, 1.25f0, 75.0f0,
        false, 0.0, 0, 0,
        "Spatial Grid 0 B/step",
        dhm, PlotState(pcfg.default_domain), sv, pcfg, AppMetrics(),
    )
end

function _draw_particles!(list::DrawList, buf::LayoutBuffer, atlas::SDFFontAtlas, theme::Theme,
                          r::Rect, snap::PLifeSnapshot, light_mode::Bool, show_trails::Bool)::Nothing
    (r.w <= 4.0f0 || r.h <= 4.0f0) && return nothing

    if light_mode
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_md), Fill(theme.surface))
    else
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_md),
              GradientFill(rgba(6, 10, 22), rgba(13, 21, 42), 90.0f0, true))
    end
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_md), Stroke(theme.border, 1.0f0))

    Strata._push_clip!(list, buf, Rect(r.x + 2.0f0, r.y + 2.0f0, r.w - 4.0f0, r.h - 4.0f0))

    # Subtle cosmic coordinate grid
    grid_col = light_mode ? rgba(15, 23, 42, 16) : rgba(56, 189, 248, 13)
    for k in 1:5
        gx = r.x + r.w * (Float32(k) / 6.0f0)
        draw!(list, Line(Vec2(gx, r.y), Vec2(gx, r.y + r.h)), Stroke(grid_col, 1.0f0))
    end
    for k in 1:4
        gy = r.y + r.h * (Float32(k) / 5.0f0)
        draw!(list, Line(Vec2(r.x, gy), Vec2(r.x + r.w, gy)), Stroke(grid_col, 1.0f0))
    end

    sx = r.w / Float32(PLIFE_W)
    sy = r.h / Float32(PLIFE_H)
    n = Int(snap.n_particles)
    head = clamp(Int(snap.trail_head), 1, PLIFE_TRAIL_LEN)
    prev1 = head == 1 ? PLIFE_TRAIL_LEN : head - 1
    prev2 = prev1 == 1 ? PLIFE_TRAIL_LEN : prev1 - 1
    jump_x = Float32(PLIFE_W * 0.4)
    jump_y = Float32(PLIFE_H * 0.4)
    tx = snap.trail_x; ty = snap.trail_y

    @inbounds for i in 1:n
        col = PLIFE_COLORS[clamp(Int(snap.species[i]), 1, PLIFE_SPECIES)]
        x0 = Float32(snap.xs[i])
        y0 = Float32(snap.ys[i])
        px = r.x + x0 * sx
        py = r.y + y0 * sy

        if show_trails
            x1 = tx[prev1, i]; y1 = ty[prev1, i]
            if abs(x0 - x1) < jump_x && abs(y0 - y1) < jump_y
                px1 = r.x + x1 * sx; py1 = r.y + y1 * sy
                draw!(list, Line(Vec2(px1, py1), Vec2(px, py)), Stroke(with_alpha(col, 0x68), 1.6f0))
                x2 = tx[prev2, i]; y2 = ty[prev2, i]
                if abs(x1 - x2) < jump_x && abs(y1 - y2) < jump_y
                    px2 = r.x + x2 * sx; py2 = r.y + y2 * sy
                    draw!(list, Line(Vec2(px2, py2), Vec2(px1, py1)), Stroke(with_alpha(col, 0x2c), 1.2f0))
                end
            end
        end

        if !light_mode
            draw!(list, Circle(px, py, 6.2f0), Fill(with_alpha(col, 0x1a)))
        end
        draw!(list, Circle(px, py, 2.3f0), Fill(col))
    end

    # Compact translucent HUD pill in top-left of canvas
    pill_w = 248.0f0
    pill_h = 26.0f0
    pill_x = r.x + 12.0f0
    pill_y = r.y + 10.0f0
    pill_bg = light_mode ? rgba(248, 250, 252, 220) : rgba(12, 19, 34, 210)
    pill_bd = light_mode ? rgba(148, 163, 184, 140) : rgba(56, 189, 248, 90)
    draw!(list, RoundedRect(pill_x, pill_y, pill_w, pill_h, 6.0f0), Fill(pill_bg))
    draw!(list, RoundedRect(pill_x, pill_y, pill_w, pill_h, 6.0f0), Stroke(pill_bd, 1.0f0))

    pset_idx = clamp(Int(snap.active_preset), 1, length(PLIFE_PRESET_NAMES))
    draw_sdf_text!(list, atlas, pill_x + 10.0f0, pill_y + 5.0f0,
                   PLIFE_PRESET_NAMES[pset_idx], 13.0f0, theme.text)
    @inbounds for s_idx in 1:PLIFE_SPECIES
        dot_x = pill_x + 148.0f0 + Float32(s_idx - 1) * 15.0f0
        dot_y = pill_y + pill_h * 0.5f0
        draw!(list, Circle(dot_x, dot_y, 4.2f0), Fill(PLIFE_COLORS[s_idx]))
    end

    Strata._pop_clip!(list, buf)
    return nothing
end

function _rule_cell_color(val::Float64, light_mode::Bool)::ColorRGBA
    v = clamp(val, -1.0, 1.0)
    av = abs(v)
    if av <= 0.01
        return light_mode ? rgba(226, 232, 240) : rgba(32, 39, 54)
    end
    t = 0.20 + 0.80 * av
    if v > 0.0
        base_r, base_g, base_b = light_mode ? (220.0, 235.0, 224.0) : (20.0, 34, 44.0)
        r = unsafe_trunc(UInt8, clamp(round(Int, base_r + (22.0 - base_r) * t), 0, 255))
        g = unsafe_trunc(UInt8, clamp(round(Int, base_g + (197.0 - base_g) * t), 0, 255))
        b = unsafe_trunc(UInt8, clamp(round(Int, base_b + (94.0 - base_b) * t), 0, 255))
        return rgba(r, g, b)
    else
        base_r, base_g, base_b = light_mode ? (238.0, 224.0, 226.0) : (40.0, 24.0, 38.0)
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
    pad = 6.0f0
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
    if !inp.mouse_down
        app.dragging_matrix = false
        app.last_drag_i = 0
        app.last_drag_j = 0
    end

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
                if inp.mouse_down
                    app.dragging_matrix = true
                    app.drag_paint_val = nxt
                    app.last_drag_i = i
                    app.last_drag_j = j
                end
            elseif app.dragging_matrix && inp.mouse_down && (i != app.last_drag_i || j != app.last_drag_j)
                nxt = app.drag_paint_val
                changed_cell = true
                app.last_drag_i = i
                app.last_drag_j = j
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
    demo_theme!(ui, app.light_mode ? light_theme() : dark_theme(), w, h)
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
    begin_vstack!(ui; gap = 8.0f0, padding = Edges(10.0f0), weight = 1.0f0)

    # Top Telemetry Toolbar
    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER, height = 34.0f0)
    ui_label!(ui, "Particle Life"; size_px = 20.0f0, color = th.text, bold = true)
    ui_label!(ui, app.status_msg; size_px = 13.0f0, color = th.text_muted, weight = 1.0f0)
    ui_metric!(ui, "N:", Float32(snap.n_particles); is_int = true, size_px = 13.0f0, label_color = th.text_muted, value_color = th.text)
    ui_metric!(ui, "Step ms:", snap.step_ms; is_int = false, size_px = 13.0f0, label_color = th.text_muted, value_color = th.accent_hover)
    ui_metric!(ui, "Steps:", Float32(snap.step_count); is_int = true, size_px = 13.0f0, label_color = th.text_muted, value_color = th.accent_hover)
    th_id = widget_id("plife_theme")
    if ui_button!(ui, th_id, app.light_mode ? "Dark" : "Light"; min_w = 58.0f0, height = 28.0f0,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border)
        app.light_mode = !app.light_mode
    end
    ui_tooltip!(ui, th_id, "Toggle Light / Dark theme")
    ui_app_metrics!(ui, metrics; size_px = 13.0f0)
    end_container!(ui)

    begin_split!(ui, widget_id("plife_split"); vertical = false, default_ratio = 0.27f0, min_px = 310.0f0, weight = 1.0f0)
    begin_panel!(ui, "Simulation Controls"; weight = 1.0f0, padding = Edges(10.0f0), gap = 6.0f0)

    # Playback controls
    is_paused = app.ctrl.paused[]
    begin_hstack!(ui; gap = 6.0f0)
    if ui_button!(ui, widget_id("pl_pause"), is_paused ? "Play" : "Pause"; min_w = 72.0f0, height = 28.0f0, weight = 1.0f0)
        app.ctrl.paused[] = !is_paused
    end
    if ui_button!(ui, widget_id("pl_step"), "Step"; min_w = 64.0f0, height = 28.0f0, weight = 1.0f0)
        app.ctrl.paused[] = true
        app.ctrl.step_once[] = true
    end
    if ui_button!(ui, widget_id("pl_scatter"), "Reset"; min_w = 64.0f0, height = 28.0f0, weight = 1.0f0)
        app.ctrl.pending_preset[] = Int32(5)
    end
    end_container!(ui)

    # Named presets (2 clean rows of 3)
    ui_label!(ui, "Rule Presets"; size_px = 12.0f0, color = th.text_muted)
    begin_hstack!(ui; gap = 6.0f0)
    if ui_button!(ui, widget_id("pl_p1"), "Symbiosis"; min_w = 64.0f0, height = 26.0f0, weight = 1.0f0)
        app.ctrl.pending_preset[] = Int32(1)
    end
    if ui_button!(ui, widget_id("pl_p2"), "Chains"; min_w = 64.0f0, height = 26.0f0, weight = 1.0f0)
        app.ctrl.pending_preset[] = Int32(2)
    end
    if ui_button!(ui, widget_id("pl_p3"), "Clusters"; min_w = 64.0f0, height = 26.0f0, weight = 1.0f0)
        app.ctrl.pending_preset[] = Int32(3)
    end
    end_container!(ui)

    begin_hstack!(ui; gap = 6.0f0)
    if ui_button!(ui, widget_id("pl_p6"), "Snakes"; min_w = 64.0f0, height = 26.0f0, weight = 1.0f0)
        app.ctrl.pending_preset[] = Int32(6)
    end
    if ui_button!(ui, widget_id("pl_p4"), "Chaos"; min_w = 64.0f0, height = 26.0f0, weight = 1.0f0)
        app.ctrl.pending_preset[] = Int32(4)
    end
    if ui_button!(ui, widget_id("pl_rand"), "Randomize"; min_w = 64.0f0, height = 26.0f0, weight = 1.0f0)
        app.ctrl.pending_preset[] = Int32(4)
    end
    end_container!(ui)

    # Sliders
    new_n = ui_slider!(ui, widget_id("pl_count"), "Particles", app.count_s, Float32(PLIFE_MIN_N), Float32(PLIFE_MAX_N); width = 200.0f0, height = 34.0f0, is_int = true)
    if new_n != app.count_s
        app.count_s = new_n
        app.ctrl.active_n[] = Int32(clamp(round(Int, new_n), PLIFE_MIN_N, PLIFE_MAX_N))
    end
    new_f = ui_slider!(ui, widget_id("pl_fric"), "Friction", app.friction_s, 0.50f0, 0.98f0; width = 200.0f0, height = 34.0f0)
    if new_f != app.friction_s
        app.friction_s = new_f; app.ctrl.friction[] = Float64(new_f)
    end
    new_fs = ui_slider!(ui, widget_id("pl_force"), "Force", app.force_s, 0.2f0, 3.0f0; width = 200.0f0, height = 34.0f0)
    if new_fs != app.force_s
        app.force_s = new_fs; app.ctrl.force_scale[] = Float64(new_fs)
    end
    new_r = ui_slider!(ui, widget_id("pl_rad"), "Radius", app.radius_s, 25.0f0, 140.0f0; width = 200.0f0, height = 34.0f0)
    if new_r != app.radius_s
        app.radius_s = new_r; app.ctrl.radius[] = Float64(new_r)
    end

    begin_hstack!(ui; gap = 6.0f0)
    app.show_trails = ui_toggle!(ui, widget_id("pl_trails_tog"), "Trails", app.show_trails; height = 24.0f0, weight = 1.0f0)
    app.show_density_hm = ui_toggle!(ui, widget_id("pl_hm_tog"), "Map", app.show_density_hm; height = 24.0f0, weight = 1.0f0)
    app.show_ke_plot = ui_toggle!(ui, widget_id("pl_ke_tog"), "KE", app.show_ke_plot; height = 24.0f0, weight = 1.0f0)
    end_container!(ui)

    ui_label!(ui, "Force Matrix (Click/Drag, R-Click, Scroll)"; size_px = 12.0f0, color = th.text_muted)
    ui_canvas!(ui, matrix_id; width = 240.0f0, height = 210.0f0, weight = 1.0f0)
    end_container!(ui)

    split_second!(ui)
    if app.show_ke_plot
        begin_split!(ui, widget_id("plife_right"); vertical = true, default_ratio = 0.72f0, min_px = 140.0f0, weight = 1.0f0)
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
    else
        if app.show_density_hm
            ui_heatmap!(ui, canvas_id, app.density_hm, snap.density;
                        title = "Spatial Density Heatmap", show_colorbar = true, width = 360.0f0, height = 240.0f0, weight = 1.0f0)
        else
            ui_canvas!(ui, canvas_id; width = 360.0f0, height = 240.0f0, weight = 1.0f0)
        end
    end
    end_split!(ui)

    end_container!(ui)

    if app.show_ke_plot && begin_context_menu!(ui, widget_id("plife_ctx"), plot_id; width = 168.0f0)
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
        _draw_particles!(list, ui.layout, ui.atlas, th, cr, snap, app.light_mode, app.show_trails)
        end_canvas!(ui, list)
    end
    end_overlays!(ui, list)
    return nothing
end

build_plife_frame!(list::DrawList, app::PLifeAppState, ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_plife_frame!(list, app, ui, w, h, app.default_metrics)
