# Interactive demo scenes exercising every primitive, composite widget,
# clipping, hit testing, and stress-test throughput at 0 allocations per frame.

struct Particle
    x::Float32
    y::Float32
    vx::Float32
    vy::Float32
    size::Float32
    angle::Float32
    spin::Float32
    color::ColorRGBA
    shape_kind::UInt8 # 0=circle, 1=rounded_rect, 2=triangle, 3=line
end

struct Ripple
    x::Float32
    y::Float32
    age::Float32
    active::Bool
    color::ColorRGBA
end

const TRAIL_LEN = 48
const MAX_RIPPLES = 24
const HISTORY_LEN = 120

mutable struct TelemetrySnap
    load_a::Float32
    load_b::Float32
    seq::UInt64
end

"""
    DemoState(width::Int, height::Int; scene = 1, stress_count = 1500)

Preallocated simulation, UI, and telemetry state for the 4-scene Strata demo app (`0 B/frame`).
Not exported. Call it as `Strata.DemoState`.
"""
mutable struct DemoState
    scene::Int32           # 1 = UI Showcase, 2 = Primitive Stress Test, 3 = Sandbox
    paused::Bool
    time::Float32
    frame_count::Int32
    stress_count::Int32
    particles::Vector{Particle}
    trail_x::Vector{Float32}
    trail_y::Vector{Float32}
    trail_head::Int32
    ripples::Vector{Ripple}
    ripple_head::Int32
    ft_history::Vector{Float32}
    ft_head::Int32
    last_render_ms::Float32
    last_fps::Float32
    last_alloc_bytes::Int32
    last_rss_mib::Float32
    rss_acc::Float32
    statm_buf::Vector{UInt8}
    click_counter::Int32
    slider_val::Float32
    dragging_slider::Bool
    name_buf::TextBuffer
    text_input_focused::Bool
    any_widget_focused::Bool
    active_tab::Int32
    check_grid::Bool
    toggle_live::Bool
    dropdown_idx::Int32
    tab_labels::Vector{String}
    dropdown_options::Vector{String}
    telemetry::SnapshotBridge{TelemetrySnap}
    plot_state::PlotState
    plot_xs::Vector{Float64}
    plot_y1::Vector{Float64}
    plot_y2::Vector{Float64}
    plot_series::Vector{PlotSeriesView}
    plot_config::PlotConfig
    log_buf::LogBuffer
    show_modal::Bool
    light_mode::Bool
    table_cols::Vector{TableColumn}
    table_state::TableState
    table_rows::Vector{Vector{String}}
    heatmap_state::HeatmapState
    heatmap_data::Matrix{Float64}
end

# Deterministic fast LCG so particle initialization needs no Random stdlib (trim-friendly!)
@inline function _lcg_next(seed::UInt32)::UInt32
    return seed * UInt32(1664525) + UInt32(1013904223)
end

@inline function _lcg_f32(seed::UInt32)::Float32
    return Float32(seed >> 8) * (1.0f0 / 16777216.0f0)
end

"""
    init_particles(count::Int, width::Float32, height::Float32) -> Vector{Particle}

Allocate and initialize `count` deterministic bouncing particles within `(width, height)`.
"""
function init_particles(count::Int, width::Float32, height::Float32)::Vector{Particle}
    parts = Vector{Particle}(undef, count)
    seed = UInt32(0x13579bdf)
    palette = (
        rgba(96, 165, 250, 210),  # blue
        rgba(52, 211, 153, 210),  # emerald
        rgba(251, 146, 60, 210),  # orange
        rgba(244, 114, 182, 210), # pink
        rgba(167, 139, 250, 210), # violet
        rgba(250, 204, 21, 210),  # amber
        rgba(34, 211, 238, 210),  # cyan
    )
    @inbounds for i in 1:count
        seed = _lcg_next(seed); x = 40.0f0 + _lcg_f32(seed) * max(width - 80.0f0, 100.0f0)
        seed = _lcg_next(seed); y = 70.0f0 + _lcg_f32(seed) * max(height - 110.0f0, 100.0f0)
        seed = _lcg_next(seed); vx = (_lcg_f32(seed) - 0.5f0) * 180.0f0
        seed = _lcg_next(seed); vy = (_lcg_f32(seed) - 0.5f0) * 180.0f0
        seed = _lcg_next(seed); sz = 6.0f0 + _lcg_f32(seed) * 16.0f0
        seed = _lcg_next(seed); ang = _lcg_f32(seed) * 6.2831853f0
        seed = _lcg_next(seed); spin = (_lcg_f32(seed) - 0.5f0) * 3.0f0
        seed = _lcg_next(seed); ci = Int(rem(seed >> 16, UInt32(7))) + 1
        kind = UInt8(rem(i - 1, 4))
        parts[i] = Particle(x, y, vx, vy, sz, ang, spin, palette[ci], kind)
    end
    return parts
end

function DemoState(width::Int, height::Int; scene::Int = 1, stress_count::Int = 1500)
    max_parts = max(stress_count, 5000)
    parts = init_particles(max_parts, Float32(width), Float32(height))
    tx = fill(Float32(width) * 0.5f0, TRAIL_LEN)
    ty = fill(Float32(height) * 0.5f0, TRAIL_LEN)
    ripples = [Ripple(0.0f0, 0.0f0, 0.0f0, false, rgba(96, 165, 250, 220)) for _ in 1:MAX_RIPPLES]
    hist = fill(1.0f0, HISTORY_LEN)
    pxs = Float64[Float64(i) for i in 1:HISTORY_LEN]
    py1 = Float64[0.5 + 0.45 * sin(Float64(i) * 0.08) for i in 1:HISTORY_LEN]
    py2 = Float64[0.5 + 0.45 * cos(Float64(i) * 0.06) for i in 1:HISTORY_LEN]
    pseries = PlotSeriesView[
        PlotSeriesView(pxs, py1, rgba(56, 189, 248); label = "CPU Load"),
        PlotSeriesView(pxs, py2, rgba(167, 139, 250); label = "GPU Load"),
    ]
    pcfg = PlotConfig(
        title = "Live SnapshotBridge Telemetry",
        x_label = "Frame",
        y_label = "Load",
        kind = PLOT_LINE,
        log_y = false,
        show_legend = true,
        default_domain = PlotDomain(1.0, Float64(HISTORY_LEN), 0.0, 1.05),
        markers = PlotMarker[PlotMarker(0x01, 0.85; color = rgba(250, 204, 21), label = "Budget")]
    )
    lbuf = LogBuffer(128)
    push_log_line!(lbuf, "[SYS] SnapshotBridge{TelemetrySnap} active")
    push_log_line!(lbuf, "[PLOT] Core ui_plot! 0 B/frame stream ready")
    tcols = TableColumn[
        TableColumn("Subsystem"; width = 130.0f0, weight = 1.0f0, align = ALIGN_START),
        TableColumn("Layer"; width = 80.0f0, align = ALIGN_START),
        TableColumn("Alloc"; width = 76.0f0, align = ALIGN_END, mono = true),
    ]
    trows = Vector{String}[
        String["Layout Engine", "Core", "0 B"],
        String["SnapshotBridge", "Core", "0 B"],
        String["SDF Dual Atlas", "Adapter", "0 B"],
        String["GL Tessellator", "Adapter", "0 B"],
    ]
    hmat = Float64[sin(0.25 * r) * cos(0.25 * c) + 0.35 * cos(0.15 * (r + c)) for r in 1:32, c in 1:32]
    hm_st = HeatmapState(32, 32; cmap = CMAP_VIRIDIS)
    update_heatmap!(hm_st, hmat)
    sbuf = zeros(UInt8, 64)
    return DemoState(
        Int32(scene), false, 0.0f0, Int32(0), Int32(stress_count),
        parts, tx, ty, Int32(1), ripples, Int32(1), hist, Int32(1),
        0.0f0, 60.0f0, Int32(0), app_sample_rss_mib!(sbuf), 0.0f0, sbuf, Int32(0), 0.65f0, false,
        TextBuffer("Strata Dashboard"), false, false,
        Int32(1), true, true, Int32(1),
        ["Live Plot", "Overview", "10k List", "Typography", "Heatmap"],
        ["60 FPS Target", "120 FPS Target", "144 FPS Target", "Unlimited"],
        SnapshotBridge(
            TelemetrySnap(0.5f0, 0.5f0, UInt64(0)),
            TelemetrySnap(0.5f0, 0.5f0, UInt64(0)),
            TelemetrySnap(0.5f0, 0.5f0, UInt64(0)),
        ),
        PlotState(PlotDomain(1.0, Float64(HISTORY_LEN), 0.0, 1.05)),
        pxs, py1, py2, pseries, pcfg, lbuf, false,
        false, tcols, TableState(), trows,
        hm_st, hmat
    )
end

"""
    record_frame_time!(st::DemoState, render_ms::Float32, frame_dt::Float32, alloc_bytes::Int32)

Record per-frame timing and allocation metrics into `st`'s telemetry ring (`0 B` allocation).
"""
function record_frame_time!(st::DemoState, render_ms::Float32, frame_dt::Float32, alloc_bytes::Int32)::Nothing
    st.last_render_ms = render_ms
    st.last_alloc_bytes = alloc_bytes
    if frame_dt > 1.0f-5
        inst_fps = 1.0f0 / frame_dt
        st.last_fps = st.last_fps * 0.9f0 + inst_fps * 0.1f0
    end
    st.rss_acc += frame_dt
    if st.rss_acc >= 0.5f0
        st.last_rss_mib = app_sample_rss_mib!(st.statm_buf)
        st.rss_acc = 0.0f0
    end
    @inbounds st.ft_history[st.ft_head] = render_ms
    st.ft_head = (st.ft_head == Int32(HISTORY_LEN)) ? Int32(1) : (st.ft_head + Int32(1))
    return nothing
end

"""
    step_demo!(st::DemoState, input::InputState, dt::Float32, w::Float32, h::Float32)

Advance `st` by `dt` seconds and process scene-switching/input state (`0 B` steady-state allocation).
"""
function step_demo!(st::DemoState, input::InputState, dt::Float32, w::Float32, h::Float32)::Nothing
    # Handle keyboard shortcuts (suppressed while a TextInput or Modal has focus)
    k = input.last_key
    if !st.text_input_focused && !st.show_modal
        if k == KEY_1
            st.scene = Int32(1)
        elseif k == KEY_2
            st.scene = Int32(2)
        elseif k == KEY_3
            st.scene = Int32(3)
        elseif k == KEY_4
            st.scene = Int32(4)
        elseif k == KEY_SPACE && !st.any_widget_focused
            st.paused = !st.paused
        elseif k == KEY_PLUS
            st.stress_count = min(st.stress_count + Int32(500), Int32(length(st.particles)))
        elseif k == KEY_MINUS
            st.stress_count = max(st.stress_count - Int32(500), Int32(250))
        elseif k == KEY_R
            st.click_counter = Int32(0)
            st.time = 0.0f0
        end
    end

    # Scene 1 button & slider interaction
    mp = Vec2(input.mouse_x, input.mouse_y)
    if st.scene == Int32(1)
        b1 = Rect(52.0f0, 148.0f0, 175.0f0, 44.0f0)
        b2 = Rect(240.0f0, 148.0f0, 175.0f0, 44.0f0)
        b3 = Rect(52.0f0, 206.0f0, 363.0f0, 44.0f0)
        slider_rect = Rect(52.0f0, 314.0f0, 363.0f0, 22.0f0)

        if input.mouse_clicked
            if hit_test(b1, mp)
                st.click_counter += Int32(1)
            elseif hit_test(b2, mp)
                st.paused = !st.paused
            elseif hit_test(b3, mp)
                st.scene = Int32(2)
            elseif hit_test(slider_rect, mp)
                st.dragging_slider = true
            end
        end
        if !input.mouse_down
            st.dragging_slider = false
        end
        if st.dragging_slider
            st.slider_val = clamp((mp.x - slider_rect.x) / slider_rect.w, 0.0f0, 1.0f0)
        end
    end

    # Sandbox cursor trail & click ripples
    if st.scene == Int32(3)
        @inbounds st.trail_x[st.trail_head] = mp.x
        @inbounds st.trail_y[st.trail_head] = mp.y
        st.trail_head = (st.trail_head == Int32(TRAIL_LEN)) ? Int32(1) : (st.trail_head + Int32(1))

        if input.mouse_clicked
            c_idx = rem(st.ripple_head, Int32(4))
            rc = c_idx == 0 ? rgba(56, 189, 248, 230) :
                 c_idx == 1 ? rgba(52, 211, 153, 230) :
                 c_idx == 2 ? rgba(244, 114, 182, 230) : rgba(250, 204, 21, 230)
            @inbounds st.ripples[st.ripple_head] = Ripple(mp.x, mp.y, 0.0f0, true, rc)
            st.ripple_head = (st.ripple_head == Int32(MAX_RIPPLES)) ? Int32(1) : (st.ripple_head + Int32(1))
        end
        @inbounds for i in 1:MAX_RIPPLES
            rp = st.ripples[i]
            if rp.active
                na = rp.age + dt
                st.ripples[i] = Ripple(rp.x, rp.y, na, na < 1.6f0, rp.color)
            end
        end
    end

    if !st.paused
        st.time += dt
        if st.scene == Int32(2)
            n = Int(st.stress_count)
            parts = st.particles
            min_y = 60.0f0
            @inbounds for i in 1:n
                p = parts[i]
                nx = p.x + p.vx * dt
                ny = p.y + p.vy * dt
                nvx = p.vx
                nvy = p.vy
                if nx < p.size
                    nx = p.size; nvx = abs(nvx)
                elseif nx > w - p.size
                    nx = w - p.size; nvx = -abs(nvx)
                end
                if ny < min_y + p.size
                    ny = min_y + p.size; nvy = abs(nvy)
                elseif ny > h - p.size
                    ny = h - p.size; nvy = -abs(nvy)
                end
                parts[i] = Particle(nx, ny, nvx, nvy, p.size, p.angle + p.spin * dt, p.spin, p.color, p.shape_kind)
            end
        end
    end
    la = 0.5f0 + 0.45f0 * sin(st.time * 1.2f0)
    lb = 0.5f0 + 0.45f0 * cos(st.time * 0.8f0)
    wbuf = writer_buffer(st.telemetry)
    wbuf.load_a = la
    wbuf.load_b = lb
    wbuf.seq = st.telemetry.prod_seq + UInt64(1)
    publish!(st.telemetry)
    @inbounds for i in 1:(HISTORY_LEN - 1)
        st.plot_y1[i] = st.plot_y1[i + 1]
        st.plot_y2[i] = st.plot_y2[i + 1]
    end
    @inbounds st.plot_y1[HISTORY_LEN] = Float64(la)
    @inbounds st.plot_y2[HISTORY_LEN] = Float64(lb)
    st.frame_count += Int32(1)
    return nothing
end

# ---------------------------------------------------------------------------
# Scene Renderers (100% concrete, 0 heap allocations)
# ---------------------------------------------------------------------------

function _render_hud!(list::DrawList, st::DemoState, w::Float32)::Nothing
    # Top translucent bar
    draw!(list, Rect(0.0f0, 0.0f0, w, 46.0f0), Fill(rgba(15, 23, 42, 235)))
    draw!(list, Line(Vec2(0.0f0, 46.0f0), Vec2(w, 46.0f0)), Stroke(rgba(51, 65, 85, 255), 1.0f0))

    draw_text!(list, 16.0f0, 16.0f0, "STRATA", 2.0f0, rgba(56, 189, 248))

    # Scene tabs indicator
    x = 132.0f0
    c1 = st.scene == Int32(1) ? rgba(248, 250, 252) : rgba(148, 163, 184)
    c2 = st.scene == Int32(2) ? rgba(248, 250, 252) : rgba(148, 163, 184)
    c3 = st.scene == Int32(3) ? rgba(248, 250, 252) : rgba(148, 163, 184)
    c4 = st.scene == Int32(4) ? rgba(248, 250, 252) : rgba(148, 163, 184)
    if st.scene == Int32(1)
        draw!(list, RoundedRect(x - 6.0f0, 9.0f0, 72.0f0, 28.0f0, 6.0f0), Fill(rgba(30, 64, 175, 200)))
    elseif st.scene == Int32(2)
        draw!(list, RoundedRect(x + 74.0f0, 9.0f0, 84.0f0, 28.0f0, 6.0f0), Fill(rgba(30, 64, 175, 200)))
    elseif st.scene == Int32(3)
        draw!(list, RoundedRect(x + 166.0f0, 9.0f0, 84.0f0, 28.0f0, 6.0f0), Fill(rgba(30, 64, 175, 200)))
    else
        draw!(list, RoundedRect(x + 258.0f0, 9.0f0, 84.0f0, 28.0f0, 6.0f0), Fill(rgba(30, 64, 175, 200)))
    end
    draw_text!(list, x, 16.0f0, "[1]UI", 2.0f0, c1)
    draw_text!(list, x + 80.0f0, 16.0f0, "[2]STR", 2.0f0, c2)
    draw_text!(list, x + 172.0f0, 16.0f0, "[3]SBX", 2.0f0, c3)
    draw_text!(list, x + 264.0f0, 16.0f0, "[4]LAY", 2.0f0, c4)

    # Right-aligned live telemetry (zero-alloc numeric drawing!)
    if w >= 1120.0f0
        rx = max(w - 590.0f0, 495.0f0)
        rx = draw_text!(list, rx, 17.0f0, "FPS:", 1.8f0, rgba(148, 163, 184))
        rx = draw_fixed2!(list, rx + 4.0f0, 17.0f0, st.last_fps, 1.8f0, rgba(52, 211, 153))
        rx = draw_text!(list, rx + 10.0f0, 17.0f0, "MS:", 1.8f0, rgba(148, 163, 184))
        rx = draw_fixed2!(list, rx + 4.0f0, 17.0f0, st.last_render_ms, 1.8f0, rgba(250, 204, 21))
        rx = draw_text!(list, rx + 10.0f0, 17.0f0, "RAM:", 1.8f0, rgba(148, 163, 184))
        rx = draw_fixed2!(list, rx + 4.0f0, 17.0f0, st.last_rss_mib, 1.8f0, rgba(56, 189, 248))
        rx = draw_text!(list, rx + 10.0f0, 17.0f0, "CMDS:", 1.8f0, rgba(148, 163, 184))
        rx = draw_int!(list, rx + 4.0f0, 17.0f0, list.count, 1.8f0, rgba(56, 189, 248))
        rx = draw_text!(list, rx + 10.0f0, 17.0f0, "ALLOC:", 1.8f0, rgba(148, 163, 184))
        draw_int!(list, rx + 4.0f0, 17.0f0, st.last_alloc_bytes, 1.8f0,
                  st.last_alloc_bytes == Int32(0) ? rgba(52, 211, 153) : rgba(248, 113, 113))
    else
        rx = max(w - 318.0f0, 488.0f0)
        rx = draw_text!(list, rx, 17.0f0, "FPS:", 1.8f0, rgba(148, 163, 184))
        rx = draw_fixed2!(list, rx + 4.0f0, 17.0f0, st.last_fps, 1.8f0, rgba(52, 211, 153))
        rx = draw_text!(list, rx + 10.0f0, 17.0f0, "MS:", 1.8f0, rgba(148, 163, 184))
        rx = draw_fixed2!(list, rx + 4.0f0, 17.0f0, st.last_render_ms, 1.8f0, rgba(250, 204, 21))
        rx = draw_text!(list, rx + 10.0f0, 17.0f0, "ALC:", 1.8f0, rgba(148, 163, 184))
        draw_int!(list, rx + 4.0f0, 17.0f0, st.last_alloc_bytes, 1.8f0,
                  st.last_alloc_bytes == Int32(0) ? rgba(52, 211, 153) : rgba(248, 113, 113))
    end
    return nothing
end

function _render_scene_ui!(list::DrawList, st::DemoState, input::InputState, w::Float32, h::Float32)::Nothing
    panel_style = DrawPanelStyle(
        rgba(30, 41, 59, 235),
        rgba(71, 85, 105, 255),
        rgba(226, 232, 240),
        1.5f0,
        12.0f0
    )
    btn_style = DrawButtonStyle(
        rgba(37, 99, 235, 230),
        rgba(59, 130, 246, 255),
        rgba(29, 78, 216, 255),
        rgba(147, 197, 253, 190),
        rgba(248, 250, 252),
        8.0f0
    )
    pb_blue = DrawProgressBarStyle(rgba(15, 23, 42, 255), rgba(56, 189, 248, 255), rgba(71, 85, 105, 220), 7.0f0)
    pb_green = DrawProgressBarStyle(rgba(15, 23, 42, 255), rgba(52, 211, 153, 255), rgba(71, 85, 105, 220), 7.0f0)
    pb_pink = DrawProgressBarStyle(rgba(15, 23, 42, 255), rgba(244, 114, 182, 255), rgba(71, 85, 105, 220), 7.0f0)

    mp = Vec2(input.mouse_x, input.mouse_y)

    # Left panel: Interactive Controls
    draw!(list, DrawPanel(Rect(28.0f0, 72.0f0, 412.0f0, 390.0f0), "INTERACTIVE WIDGETS (DISPATCH)"), panel_style)

    draw_text!(list, 52.0f0, 120.0f0, "CLICKS:", 2.0f0, rgba(148, 163, 184))
    draw_int!(list, 144.0f0, 120.0f0, st.click_counter, 2.0f0, rgba(52, 211, 153))

    b1 = Rect(52.0f0, 148.0f0, 175.0f0, 44.0f0)
    b2 = Rect(240.0f0, 148.0f0, 175.0f0, 44.0f0)
    b3 = Rect(52.0f0, 206.0f0, 363.0f0, 44.0f0)

    draw!(list, DrawButton(b1, "INCREMENT", hit_test(b1, mp), input.mouse_down && hit_test(b1, mp)), btn_style)
    draw!(list, DrawButton(b2, st.paused ? "RESUME" : "PAUSE", hit_test(b2, mp), input.mouse_down && hit_test(b2, mp)), btn_style)
    draw!(list, DrawButton(b3, "LAUNCH STRESS TEST", hit_test(b3, mp), input.mouse_down && hit_test(b3, mp)), btn_style)

    # Interactive slider
    draw_text!(list, 52.0f0, 282.0f0, "SLIDER VALUE:", 2.0f0, rgba(148, 163, 184))
    draw_fixed2!(list, 220.0f0, 282.0f0, st.slider_val, 2.0f0, rgba(56, 189, 248))
    draw!(list, DrawProgressBar(Rect(52.0f0, 314.0f0, 363.0f0, 22.0f0), st.slider_val), pb_blue)
    knob_x = 52.0f0 + 363.0f0 * st.slider_val
    draw!(list, Circle(knob_x, 325.0f0, 13.0f0), Fill(rgba(248, 250, 252)))
    draw!(list, Circle(knob_x, 325.0f0, 13.0f0), Stroke(rgba(56, 189, 248), 2.5f0))

    # Animated progress bars
    p1 = 0.5f0 + 0.45f0 * sin(st.time * 1.4f0)
    p2 = 0.5f0 + 0.45f0 * cos(st.time * 0.9f0)
    draw_text!(list, 52.0f0, 362.0f0, "FRAME BUDGET", 1.0f0, rgba(148, 163, 184))
    draw!(list, DrawProgressBar(Rect(52.0f0, 378.0f0, 363.0f0, 18.0f0), p1), pb_green)
    draw_text!(list, 52.0f0, 414.0f0, "DISPATCH COVERAGE (100% AOT)", 1.0f0, rgba(148, 163, 184))
    draw!(list, DrawProgressBar(Rect(52.0f0, 430.0f0, 363.0f0, 18.0f0), p2), pb_pink)

    # Right top panel: Anti-Aliased Primitives + Scissor Clipping Demo
    rx = 468.0f0
    rw = max(w - rx - 28.0f0, 400.0f0)
    draw!(list, DrawPanel(Rect(rx, 72.0f0, rw, 390.0f0), "PRIMITIVES + SDF AA + SCISSOR CLIPPING"), panel_style)

    # Scissor-clip inside the panel canvas
    set_clip!(list, rx + 14.0f0, 114.0f0, rw - 28.0f0, 332.0f0)

    # Subtle background grid
    gx = rx + 24.0f0
    while gx < rx + rw - 14.0f0
        draw!(list, Line(Vec2(gx, 114.0f0), Vec2(gx, 446.0f0)), Stroke(rgba(51, 65, 85, 90), 1.0f0))
        gx += 36.0f0
    end
    gy = 124.0f0
    while gy < 446.0f0
        draw!(list, Line(Vec2(rx + 14.0f0, gy), Vec2(rx + rw - 14.0f0, gy)), Stroke(rgba(51, 65, 85, 90), 1.0f0))
        gy += 36.0f0
    end

    # Orbiting translucent circles (tests smooth AA + SWAR alpha blending)
    cx = rx + rw * 0.30f0
    cy = 278.0f0
    t = st.time
    orbit_r = 44.0f0 + 26.0f0 * st.slider_val
    draw!(list, Circle(cx + cos(t) * orbit_r, cy + sin(t) * orbit_r, 52.0f0), Fill(rgba(56, 189, 248, 175)))
    draw!(list, Circle(cx + cos(t + 2.094f0) * orbit_r, cy + sin(t + 2.094f0) * orbit_r, 52.0f0), Fill(rgba(244, 114, 182, 175)))
    draw!(list, Circle(cx + cos(t + 4.188f0) * orbit_r, cy + sin(t + 4.188f0) * orbit_r, 52.0f0), Fill(rgba(52, 211, 153, 175)))
    draw!(list, Circle(cx, cy, orbit_r + 52.0f0), Stroke(rgba(148, 163, 184, 140), 1.5f0))

    # Rotating anti-aliased triangle
    tx = rx + rw * 0.72f0
    ty = 265.0f0
    tr = 74.0f0
    a0 = t * 0.8f0
    a1 = a0 + 2.0943951f0
    a2 = a1 + 2.0943951f0
    tri = Triangle(
        Vec2(tx + cos(a0) * tr, ty + sin(a0) * tr),
        Vec2(tx + cos(a1) * tr, ty + sin(a1) * tr),
        Vec2(tx + cos(a2) * tr, ty + sin(a2) * tr)
    )
    draw!(list, tri, Fill(rgba(167, 139, 250, 200)))
    draw!(list, tri, Stroke(rgba(248, 250, 252, 230), 2.5f0))

    # Rounded pill overlapping clip boundary to prove scissor clipping works
    pill_x = rx + rw - 110.0f0 + sin(t * 1.3f0) * 65.0f0
    draw!(list, RoundedRect(pill_x, 382.0f0, 160.0f0, 44.0f0, 22.0f0), Fill(rgba(251, 146, 60, 215)))
    draw!(list, RoundedRect(pill_x, 382.0f0, 160.0f0, 44.0f0, 22.0f0), Stroke(rgba(255, 255, 255, 220), 2.0f0))

    reset_clip!(list)

    # Bottom panel: Live Render-Time Sparkline Graph
    by = 486.0f0
    bh = max(h - by - 24.0f0, 160.0f0)
    bw = w - 56.0f0
    draw!(list, DrawPanel(Rect(28.0f0, by, bw, bh), "FRAME RENDER TIME SPARKLINE (MS, 0 ALLOCATIONS/FRAME)"), panel_style)

    gx0 = 48.0f0
    gy0 = by + 48.0f0
    gw = bw - 40.0f0
    gh = bh - 68.0f0

    # 16.67ms (60 FPS) reference budget line
    max_ms = 20.0f0
    y60 = gy0 + gh - (16.67f0 / max_ms) * gh
    draw!(list, Line(Vec2(gx0, y60), Vec2(gx0 + gw, y60)), Stroke(rgba(248, 113, 113, 140), 1.2f0))
    draw_text!(list, gx0 + 4.0f0, y60 - 12.0f0, "16.67 MS (60 FPS BUDGET)", 1.0f0, rgba(248, 113, 113, 210))

    step_x = gw / Float32(HISTORY_LEN - 1)
    prev_x = gx0
    prev_y = gy0 + gh
    @inbounds for i in 0:(HISTORY_LEN - 1)
        idx = rem(Int(st.ft_head) - 1 + i, HISTORY_LEN) + 1
        ms = clamp(st.ft_history[idx], 0.0f0, max_ms)
        px = gx0 + Float32(i) * step_x
        py = gy0 + gh - (ms / max_ms) * gh
        if i > 0
            draw!(list, Line(Vec2(prev_x, prev_y), Vec2(px, py)), Stroke(rgba(56, 189, 248, 255), 2.2f0))
        end
        prev_x = px
        prev_y = py
    end
    return nothing
end

function _render_scene_stress!(list::DrawList, st::DemoState, w::Float32, h::Float32)::Nothing
    n = Int(st.stress_count)
    parts = st.particles
    @inbounds for i in 1:n
        p = parts[i]
        k = p.shape_kind
        if k == 0x00
            draw!(list, Circle(p.x, p.y, p.size * 0.75f0), Fill(p.color))
        elseif k == 0x01
            s = p.size * 1.4f0
            draw!(list, RoundedRect(p.x - s * 0.5f0, p.y - s * 0.5f0, s, s * 0.75f0, p.size * 0.28f0), Fill(p.color))
        elseif k == 0x02
            r = p.size * 0.95f0
            a0 = p.angle
            a1 = a0 + 2.0943951f0
            a2 = a1 + 2.0943951f0
            draw!(list, Triangle(
                Vec2(p.x + cos(a0) * r, p.y + sin(a0) * r),
                Vec2(p.x + cos(a1) * r, p.y + sin(a1) * r),
                Vec2(p.x + cos(a2) * r, p.y + sin(a2) * r)
            ), Fill(p.color))
        else
            dx = cos(p.angle) * p.size
            dy = sin(p.angle) * p.size
            draw!(list, Line(Vec2(p.x - dx, p.y - dy), Vec2(p.x + dx, p.y + dy)), Stroke(p.color, 2.2f0))
        end
    end

    # Info badge
    draw!(list, RoundedRect(16.0f0, h - 46.0f0, 440.0f0, 32.0f0, 8.0f0), Fill(rgba(15, 23, 42, 220)))
    x = draw_text!(list, 28.0f0, h - 36.0f0, "PRIMITIVES:", 2.0f0, rgba(148, 163, 184))
    x = draw_int!(list, x + 6.0f0, h - 36.0f0, st.stress_count, 2.0f0, rgba(52, 211, 153))
    draw_text!(list, x + 16.0f0, h - 36.0f0, "(+/- TO SCALE)", 1.5f0, rgba(148, 163, 184))
    return nothing
end

function _render_scene_sandbox!(list::DrawList, st::DemoState, input::InputState, w::Float32, h::Float32)::Nothing
    # Background subtle coordinate grid
    gx = 40.0f0
    while gx < w
        draw!(list, Line(Vec2(gx, 46.0f0), Vec2(gx, h)), Stroke(rgba(30, 41, 59, 180), 1.0f0))
        gx += 40.0f0
    end
    gy = 80.0f0
    while gy < h
        draw!(list, Line(Vec2(0.0f0, gy), Vec2(w, gy)), Stroke(rgba(30, 41, 59, 180), 1.0f0))
        gy += 40.0f0
    end

    # Click ripples
    @inbounds for i in 1:MAX_RIPPLES
        rp = st.ripples[i]
        if rp.active
            prog = rp.age / 1.6f0
            rad = 10.0f0 + prog * 180.0f0
            alpha = UInt8(clamp(unsafe_trunc(Int32, (1.0f0 - prog) * 230.0f0), Int32(0), Int32(255)))
            draw!(list, Circle(rp.x, rp.y, rad), Stroke(with_alpha(rp.color, alpha), 3.0f0 * (1.0f0 - prog * 0.6f0)))
        end
    end

    # Smooth cursor trail
    @inbounds for i in 1:(TRAIL_LEN - 1)
        i0 = rem(Int(st.trail_head) - 1 + i - 1, TRAIL_LEN) + 1
        i1 = rem(Int(st.trail_head) - 1 + i, TRAIL_LEN) + 1
        frac = Float32(i) / Float32(TRAIL_LEN)
        a = UInt8(clamp(unsafe_trunc(Int32, frac * 220.0f0), Int32(0), Int32(255)))
        draw!(list, Line(Vec2(st.trail_x[i0], st.trail_y[i0]), Vec2(st.trail_x[i1], st.trail_y[i1])),
              Stroke(rgba(56, 189, 248, Int(a)), 1.5f0 + frac * 6.0f0))
    end

    # Composite Crosshair widget at cursor
    draw!(list, DrawCrosshair(Vec2(input.mouse_x, input.mouse_y), 26.0f0, 8.0f0), Stroke(rgba(248, 250, 252, 230), 2.0f0))

    draw!(list, RoundedRect(16.0f0, h - 46.0f0, 420.0f0, 32.0f0, 8.0f0), Fill(rgba(15, 23, 42, 220)))
    draw_text!(list, 28.0f0, h - 36.0f0, "MOVE CURSOR & CLICK FOR RIPPLES", 1.5f0, rgba(226, 232, 240))
    return nothing
end

function _render_scene4_controls!(st::DemoState, ui::UIContext)::Nothing
    th = ui.theme
    begin_panel!(ui, "Controls (Scroll + Overlay)"; weight = 1.0f0)
    begin_scroll!(ui, widget_id("ctrl_scroll"); weight = 1.0f0)
    ui_label!(ui, "Interactive Hit-Tested Buttons:"; size_px = 15.0f0, color = rgba(203, 213, 225))
    begin_hstack!(ui; gap = 8.0f0)
    if ui_button!(ui, widget_id("btn_inc"), "+1 Counter"; min_w = 100.0f0, height = 38.0f0, weight = 1.0f0)
        st.click_counter += Int32(1)
        push_log_line!(st.log_buf, "[UI] Counter incremented")
    end
    if ui_button!(ui, widget_id("btn_reset"), "Reset"; min_w = 80.0f0, height = 38.0f0, weight = 1.0f0,
                  bg = th.accent_alt, bg_hover = th.accent_alt_hover, bg_active = th.accent_alt_active)
        st.click_counter = Int32(0)
        push_log_line!(st.log_buf, "[UI] Counter reset")
    end
    end_container!(ui)
    begin_hstack!(ui; gap = 8.0f0)
    with_style!(ui; radius_sm = th.radius_sm) do
        if ui_button!(ui, widget_id("btn_pause"), st.paused ? "Resume Anim" : "Pause Anim"; min_w = 110.0f0, height = 38.0f0, weight = 1.0f0)
            st.paused = !st.paused
        end
    end
    @with_style ui radius_sm = th.radius_sm begin
        if ui_button!(ui, widget_id("btn_stress"), "Stress Scene"; min_w = 110.0f0, height = 38.0f0, weight = 1.0f0,
                      bg = th.accent_alt, bg_hover = th.accent_alt_hover, bg_active = th.accent_alt_active)
            st.scene = Int32(2)
        end
    end
    end_container!(ui)
    with_style!(ui, (radius_sm = th.radius_sm,)) do
        if ui_button!(ui, widget_id("btn_modal"), "Inspect Modal"; min_w = 140.0f0, height = 34.0f0,
                      variant = VARIANT_SECONDARY)
            st.show_modal = true
            push_log_line!(st.log_buf, "[MODAL] Opened inspector dialog")
        end
    end
    ui_tooltip!(ui, widget_id("btn_modal"), "Open Z_MODAL telemetry inspector")

    ui_label!(ui, "Editable Title (Tab/Shift+Tab, Ctrl+A/C/V/X):"; size_px = 14.0f0, color = th.text_muted)
    txt_id = widget_id("txt_name")
    ui_text_input!(ui, txt_id, st.name_buf; placeholder = "Enter title...", height = 36.0f0)
    st.text_input_focused = is_focused(ui, txt_id)

    st.check_grid = ui_checkbox!(ui, widget_id("chk_grid"), "Show Telemetry Grid", st.check_grid)
    live_next = ui_toggle!(ui, widget_id("tog_live"), "Live Animation", !st.paused)
    st.paused = !live_next
    st.light_mode = ui_toggle!(ui, widget_id("tog_theme"), "Light Theme", st.light_mode)
    st.slider_val = ui_slider!(ui, widget_id("sld_target"), "Flex Target", st.slider_val, 0.0f0, 1.0f0)

    ui_label!(ui, "Frame Budget Preset (Z_POPUP escapes clip):"; size_px = 14.0f0, color = th.text_muted)
    st.dropdown_idx = ui_dropdown!(ui, widget_id("dd_fps"), st.dropdown_idx, st.dropdown_options; width = 210.0f0)
    end_scroll!(ui)
    end_container!(ui)
    return nothing
end

function _render_scene4_vlist!(ui::UIContext, id::WidgetID)::Nothing
    th = ui.theme
    row_h = 26.0f0
    total_rows = 10_000
    gap_px = 4.0f0
    stride = row_h + gap_px
    content_h = Float32(total_rows) * stride
    vis = scroll_visible_range(ui, id, total_rows, stride)
    top_pad = Float32(max(first(vis) - 1, 0)) * stride
    begin_scroll!(ui, id; weight = 1.0f0, gap = gap_px, content_height = content_h)
    top_pad > 0.0f0 && ui_spacer!(ui; weight = 0.0f0, min_px = top_pad)
    for row in vis
        push_id!(ui, row)
        begin_hstack!(ui; gap = 8.0f0, height = row_h)
        ui_metric!(ui, "Row #", Float32(row); is_int = true, size_px = 15.0f0,
                   label_color = th.text_muted, value_color = th.accent_hover, weight = 1.0f0)
        ui_metric!(ui, "Load:", 0.15f0 + 0.8f0 * Float32(rem(row * 17, 100)) * 0.01f0;
                   is_int = false, size_px = 15.0f0, label_color = th.text_muted, value_color = th.success)
        end_container!(ui)
        pop_id!(ui)
    end
    end_scroll!(ui)
    return nothing
end

function _render_scene4_telemetry!(st::DemoState, ui::UIContext)::Nothing
    th = ui.theme
    snap, _, _ = acquire_latest!(st.telemetry)
    p1 = clamp(snap.load_a, 0.0f0, 1.0f0)
    p2 = clamp(snap.load_b, 0.0f0, 1.0f0)
    p3 = clamp(st.slider_val, 0.0f0, 1.0f0)
    begin_hstack!(ui; gap = 12.0f0)
    ui_metric!(ui, "Render (ms):", st.last_render_ms; is_int = false, size_px = 17.0f0,
               label_color = th.text_muted, value_color = th.warning, weight = 1.0f0)
    ui_metric!(ui, "FPS:", st.last_fps; is_int = false, size_px = 17.0f0,
               label_color = th.text_muted, value_color = th.success, weight = 1.0f0)
    ui_metric!(ui, "Alloc (B):", Float32(st.last_alloc_bytes); is_int = true, size_px = 17.0f0,
               label_color = th.text_muted, value_color = th.success, weight = 1.0f0)
    ui_metric!(ui, "Preset #:", Float32(st.dropdown_idx); is_int = true, size_px = 17.0f0,
               label_color = th.text_muted, value_color = th.accent_hover)
    end_container!(ui)
    ui_label!(ui, "CPU / GPU Shared DrawList Utilization"; size_px = 14.0f0, color = th.text_muted)
    ui_progress!(ui, p1; height = 18.0f0, fill_color = rgba(56, 189, 248))
    ui_label!(ui, "2-Pass Flat Buffer Solver (0 Dynamic Dispatch)"; size_px = 14.0f0, color = th.text_muted)
    ui_progress!(ui, p2; height = 18.0f0, fill_color = rgba(167, 139, 250))
    ui_label!(ui, "Responsive Flex Target"; size_px = 14.0f0, color = th.text_muted)
    ui_progress!(ui, p3; height = 18.0f0, fill_color = rgba(251, 191, 36))
    if st.check_grid
        begin_hstack!(ui; gap = 8.0f0)
        for idx in 1:4
            push_id!(ui, idx)
            sw_col = idx == 1 ? rgba(56, 189, 248, 190) :
                     idx == 2 ? rgba(167, 139, 250, 190) :
                     idx == 3 ? rgba(52, 211, 153, 190) : rgba(251, 146, 60, 190)
            ui_rect!(ui, sw_col; radius = 6.0f0, height = 14.0f0, weight = 1.0f0)
            pop_id!(ui)
        end
        end_container!(ui)
    end
    return nothing
end

function _render_scene4_typography!(ui::UIContext)::Nothing
    th = ui.theme
    ui_label!(ui, "TrueType SDF Scales (One 1024x1024 Atlas):"; size_px = 15.0f0, color = th.text_muted)
    begin_hstack!(ui; gap = 14.0f0, align = ALIGN_END)
    ui_label!(ui, "13px Small"; size_px = 13.0f0, color = rgba(203, 213, 225))
    ui_label!(ui, "18px Body"; size_px = 18.0f0, color = rgba(56, 189, 248))
    ui_label!(ui, "26px Title"; size_px = 26.0f0, color = rgba(167, 139, 250))
    end_container!(ui)
    ui_spacer!(ui; weight = 1.0f0)
    begin_hstack!(ui; gap = 10.0f0)
    for idx in 1:4
        push_id!(ui, idx)
        sw_col = idx == 1 ? rgba(56, 189, 248, 200) :
                 idx == 2 ? rgba(167, 139, 250, 200) :
                 idx == 3 ? rgba(52, 211, 153, 200) : rgba(251, 146, 60, 200)
        sw_bdr = idx == 1 ? rgba(186, 230, 253, 220) :
                 idx == 2 ? rgba(221, 214, 254, 220) :
                 idx == 3 ? rgba(167, 243, 208, 220) : rgba(254, 215, 170, 220)
        sw_w = idx == 2 ? 2.0f0 : 1.0f0
        ui_rect!(ui, sw_col; border = sw_bdr, radius = 8.0f0, height = 42.0f0, weight = sw_w)
        pop_id!(ui)
    end
    end_container!(ui)
    return nothing
end

function _render_scene4_live_plot!(st::DemoState, ui::UIContext)::Nothing
    th = ui.theme
    acquire_latest!(st.telemetry)
    begin_split!(ui, widget_id("live_plot_split"); vertical = true, default_ratio = 0.65f0, min_px = 110.0f0, weight = 1.0f0)
    ui_plot!(ui, widget_id("scene4_plot"), st.plot_state, st.plot_series, st.plot_config;
             width = 320.0f0, height = 180.0f0, weight = 1.0f0)
    split_second!(ui)
    ui_label!(ui, "Live Telemetry Event Log"; size_px = 13.0f0, color = th.accent_hover)
    ui_text_area!(ui, widget_id("scene4_log"), st.log_buf; height = 100.0f0, weight = 1.0f0, font_size = 12.0f0, mono = true)
    end_split!(ui)
    return nothing
end

function _render_scene_layout!(list::DrawList, st::DemoState, ui::UIContext, w::Float32, h::Float32)::Nothing
    set_theme!(ui, st.light_mode ? light_theme() : dark_theme())
    th = ui.theme
    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 14.0f0, padding = Edges(64.0f0, 24.0f0, 20.0f0, 24.0f0), weight = 1.0f0)

    # Top Hero Banner
    begin_panel!(ui, "Flat 2-Pass Immediate-Mode Layout + Retained WidgetID Store")
    begin_hstack!(ui; gap = 12.0f0, align = ALIGN_CENTER)
    ui_label!(ui, "Zero-Alloc Dynamic UI"; size_px = 30.0f0, color = th.text)
    ui_spacer!(ui; weight = 1.0f0)
    ui_metric!(ui, "Clicks:", Float32(st.click_counter); is_int = true, size_px = 22.0f0,
               label_color = th.text_muted, value_color = th.success)
    end_container!(ui)
    ui_label!(ui, "SplitPane + ScrollArea (10k virtual rows) + OverlayQueue Dropdown + Form Controls - 0 B/frame.";
              size_px = 15.0f0, color = th.text_muted)
    end_container!(ui)

    # Main Horizontal SplitPane
    begin_split!(ui, widget_id("main_split"); vertical = false, default_ratio = 0.38f0, min_px = 220.0f0, weight = 1.0f0)
    _render_scene4_controls!(st, ui)
    split_second!(ui)
    begin_panel!(ui, "Dashboard Workspace"; weight = 1.0f0)
    st.active_tab = ui_tab_bar!(ui, widget_id("main_tabs"), st.active_tab, st.tab_labels)
    if st.active_tab == Int32(1)
        _render_scene4_live_plot!(st, ui)
    elseif st.active_tab == Int32(2)
        begin_split!(ui, widget_id("right_split"); vertical = true, default_ratio = 0.56f0, min_px = 120.0f0, weight = 1.0f0)
        _render_scene4_telemetry!(st, ui)
        split_second!(ui)
        nr = length(st.table_rows)
        vis_t = begin_table!(ui, widget_id("scene4_tbl"), st.table_state, st.table_cols, nr;
                             row_h = 24.0f0, header_h = 28.0f0, height = 130.0f0, weight = 1.0f0,
                             filter = "")
        @inbounds for r in vis_t
            table_row!(ui, widget_id("scene4_tbl"), st.table_state, r, st.table_rows[r], st.table_cols;
                       row_h = 24.0f0, font_size = 12.0f0)
        end
        end_table!(ui, nr, vis_t; row_h = 24.0f0)
        end_split!(ui)
    elseif st.active_tab == Int32(3)
        _render_scene4_vlist!(ui, widget_id("vlist_full"))
    elseif st.active_tab == Int32(4)
        _render_scene4_typography!(ui)
    else
        ui_heatmap!(ui, widget_id("scene4_hm"), st.heatmap_state, st.heatmap_data;
                    title = "2D Wave Interference (Viridis)", show_colorbar = true,
                    width = 320.0f0, height = 220.0f0, weight = 1.0f0)
    end
    end_container!(ui)
    end_split!(ui)

    st.any_widget_focused = ui.focus.focused_id != WIDGET_ID_NONE
    end_container!(ui) # Outer VStack

    if st.active_tab == Int32(1) && begin_context_menu!(ui, widget_id("scene4_plot_ctx"), widget_id("scene4_plot"); width = 164.0f0)
        if ui_menu_item!(ui, widget_id("s4_ctx_reset"), "Reset Zoom")
            reset_plot_zoom!(st.plot_state)
        end
        if ui_menu_item!(ui, widget_id("s4_ctx_theme"), st.light_mode ? "Dark Theme" : "Light Theme")
            st.light_mode = !st.light_mode
        end
        end_context_menu!(ui)
    end

    if st.show_modal
        close_req = begin_modal!(ui, widget_id("scene4_modal"), "Milestone 2 Inspector"; width = 440.0f0, height = 220.0f0)
        ui_metric!(ui, "Clicks:", Float32(st.click_counter); is_int = true, size_px = 15.0f0,
                   label_color = th.text_muted, value_color = th.success)
        ui_metric!(ui, "Render (ms):", st.last_render_ms; is_int = false, size_px = 15.0f0,
                   label_color = th.text_muted, value_color = th.warning)
        ui_metric!(ui, "FPS:", st.last_fps; is_int = false, size_px = 15.0f0,
                   label_color = th.text_muted, value_color = th.success)
        ui_spacer!(ui; weight = 1.0f0)
        begin_hstack!(ui; gap = 8.0f0)
        ui_spacer!(ui; weight = 1.0f0)
        closed = ui_button!(ui, widget_id("btn_modal_close"), "Close"; min_w = 90.0f0, height = 32.0f0)
        end_container!(ui)
        end_modal!(ui)
        (close_req || closed) && (st.show_modal = false)
    end

    end_frame!(ui, list)
    return nothing
end

"""
    build_demo_list!(list::DrawList, st::DemoState, input::InputState, ui::UIContext, w::Float32, h::Float32)

Populate `list` with [`DrawCommand`](@ref)s for the active demo scene (`0 B/frame`).
"""
function build_demo_list!(list::DrawList, st::DemoState, input::InputState,
                          ui::UIContext, w::Float32, h::Float32)::Nothing
    reset!(list)
    if st.scene == Int32(1)
        _render_scene_ui!(list, st, input, w, h)
    elseif st.scene == Int32(2)
        _render_scene_stress!(list, st, w, h)
    elseif st.scene == Int32(3)
        _render_scene_sandbox!(list, st, input, w, h)
    else
        _render_scene_layout!(list, st, ui, w, h)
    end
    _render_hud!(list, st, w)
    return nothing
end

"""
    render_demo!(fb::Framebuffer, list::DrawList, st::DemoState, input::InputState, ui::UIContext)
    render_demo!(fb::Framebuffer, list::DrawList, st::DemoState, input::InputState)

Build the demo [`DrawList`](@ref) via [`Strata.build_demo_list!`](@ref) and execute it on `fb` (`0 B/frame`).
"""
function render_demo!(fb::Framebuffer, list::DrawList, st::DemoState, input::InputState, ui::UIContext)::Nothing
    w = Float32(fb.width)
    h = Float32(fb.height)
    clear!(fb, rgba(11, 17, 32))
    build_demo_list!(list, st, input, ui, w, h)
    execute!(fb, list, ui.atlas)
    return nothing
end

function render_demo!(fb::Framebuffer, list::DrawList, st::DemoState, input::InputState)::Nothing
    w = Float32(fb.width)
    h = Float32(fb.height)
    clear!(fb, rgba(11, 17, 32))
    reset!(list)
    if st.scene == Int32(1)
        _render_scene_ui!(list, st, input, w, h)
    elseif st.scene == Int32(2)
        _render_scene_stress!(list, st, w, h)
    else
        _render_scene_sandbox!(list, st, input, w, h)
    end
    _render_hud!(list, st, w)
    execute!(fb, list)
    return nothing
end

"""
    render_demo_tiled!(fb::Framebuffer, list::DrawList, st::DemoState, input::InputState, ui::UIContext, work::TileWork)

Build the demo [`DrawList`](@ref) and execute it on `fb` using multi-threaded [`execute_tiled!`](@ref) (`0 B/frame`).
"""
function render_demo_tiled!(fb::Framebuffer, list::DrawList, st::DemoState,
                            input::InputState, ui::UIContext, work::TileWork)::Nothing
    w = Float32(fb.width)
    h = Float32(fb.height)
    clear!(fb, rgba(11, 17, 32))
    build_demo_list!(list, st, input, ui, w, h)
    execute_tiled!(fb, list, ui.atlas, work)
    return nothing
end
