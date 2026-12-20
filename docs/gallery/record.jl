# Scripted CPU Framebuffer -> H.264 MP4 & WebP poster recorder for Strata Showcase Gallery.
# Run via: ./run.sh gallery-assets

using Strata

include(joinpath(@__DIR__, "..", "media_encode.jl"))

# ---------------------------------------------------------------------------
# Timeline & Keyframe Engine
# ---------------------------------------------------------------------------

@enum KeyframeKind::UInt8 begin
    KF_MOVE  = 1
    KF_CLICK = 2
    KF_DRAG  = 3
    KF_KEY   = 4
end

struct Keyframe
    kind::KeyframeKind
    f0::Int
    f1::Int
    target_a::Any   # nothing, (Float32, Float32), or ui -> (Float32, Float32)
    target_b::Any   # nothing, (Float32, Float32), or ui -> (Float32, Float32)
    key::Int32
    mod::UInt16
end

mutable struct Timeline
    keyframes::Vector{Keyframe}
    x::Float32
    y::Float32
    mouse_down::Bool
    mouse_clicked::Bool
    last_key::Int32
    key_mod::UInt16
    ripple_x::Float32
    ripple_y::Float32
    ripple_age::Int
    active_move_idx::Int
    move_start_x::Float32
    move_start_y::Float32
    active_drag_idx::Int
    drag_start_x::Float32
    drag_start_y::Float32
    drag_end_x::Float32
    drag_end_y::Float32
end

function Timeline(; x::Float32 = 480.0f0, y::Float32 = 270.0f0)
    return Timeline(
        Keyframe[], x, y, false, false, Int32(0), MOD_NONE,
        0.0f0, 0.0f0, -1,
        0, x, y,
        0, x, y, x, y,
    )
end

@inline function _tl_resolve(target, ui::UIContext, fx::Float32, fy::Float32)::Tuple{Float32, Float32}
    if target === nothing
        return (fx, fy)
    elseif target isa Tuple
        return (Float32(target[1]), Float32(target[2]))
    else
        pt = target(ui)
        return (Float32(pt[1]), Float32(pt[2]))
    end
end

@inline function _tl_smoothstep(t::Float32)::Float32
    u = clamp(t, 0.0f0, 1.0f0)
    return u * u * (3.0f0 - 2.0f0 * u)
end

function tl_move!(tl::Timeline, f0::Int, f1::Int, target)::Timeline
    push!(tl.keyframes, Keyframe(KF_MOVE, f0, max(f0, f1), target, nothing, Int32(0), MOD_NONE))
    return tl
end

function tl_move!(tl::Timeline, f0::Int, f1::Int, x::Real, y::Real)::Timeline
    return tl_move!(tl, f0, f1, (Float32(x), Float32(y)))
end

function tl_click!(tl::Timeline, frame::Int; x::Float32 = NaN32, y::Float32 = NaN32, target = nothing, hold::Int = 2)::Timeline
    t = target !== nothing ? target : (isnan(x) ? nothing : (x, y))
    push!(tl.keyframes, Keyframe(KF_CLICK, frame, frame + max(1, hold) - 1, t, nothing, Int32(0), MOD_NONE))
    return tl
end

function tl_move_click!(tl::Timeline, f_move0::Int, f_click::Int, target; hold::Int = 2)::Timeline
    if f_click > f_move0
        tl_move!(tl, f_move0, f_click - 1, target)
    end
    return tl_click!(tl, f_click; target = target, hold = hold)
end

function tl_drag!(tl::Timeline, f0::Int, f1::Int, src, dst)::Timeline
    push!(tl.keyframes, Keyframe(KF_DRAG, f0, max(f0 + 1, f1), src, dst, Int32(0), MOD_NONE))
    return tl
end

function tl_key!(tl::Timeline, frame::Int, key::Int32; mod::UInt16 = MOD_NONE)::Timeline
    push!(tl.keyframes, Keyframe(KF_KEY, frame, frame, nothing, nothing, key, mod))
    return tl
end

function apply_timeline!(tl::Timeline, inp::InputState, ui::UIContext, frame::Int)::Nothing
    tl.mouse_clicked = false
    tl.mouse_down = false
    tl.last_key = Int32(0)
    tl.key_mod = MOD_NONE

    if tl.ripple_age >= 0
        tl.ripple_age += 1
        if tl.ripple_age > 14
            tl.ripple_age = -1
        end
    end

    for (idx, kf) in enumerate(tl.keyframes)
        if kf.kind == KF_MOVE && kf.f0 <= frame <= kf.f1
            if tl.active_move_idx != idx
                tl.active_move_idx = idx
                tl.move_start_x = tl.x
                tl.move_start_y = tl.y
            end
            dx, dy = _tl_resolve(kf.target_a, ui, tl.x, tl.y)
            span = max(1, kf.f1 - kf.f0)
            s = kf.f1 == kf.f0 ? 1.0f0 : _tl_smoothstep(Float32(frame - kf.f0) / Float32(span))
            tl.x = tl.move_start_x + (dx - tl.move_start_x) * s
            tl.y = tl.move_start_y + (dy - tl.move_start_y) * s
        elseif kf.kind == KF_CLICK && kf.f0 <= frame <= kf.f1
            if frame == kf.f0
                px, py = _tl_resolve(kf.target_a, ui, tl.x, tl.y)
                tl.x = px
                tl.y = py
                tl.mouse_clicked = true
                tl.ripple_x = px
                tl.ripple_y = py
                tl.ripple_age = 0
            end
            tl.mouse_down = true
        elseif kf.kind == KF_DRAG && kf.f0 <= frame <= kf.f1
            if tl.active_drag_idx != idx || frame == kf.f0
                tl.active_drag_idx = idx
                sx, sy = _tl_resolve(kf.target_a, ui, tl.x, tl.y)
                ex, ey = _tl_resolve(kf.target_b, ui, sx, sy)
                tl.drag_start_x = sx
                tl.drag_start_y = sy
                tl.drag_end_x = ex
                tl.drag_end_y = ey
            end
            if frame == kf.f0
                tl.mouse_clicked = true
                tl.ripple_x = tl.drag_start_x
                tl.ripple_y = tl.drag_start_y
                tl.ripple_age = 0
            end
            tl.mouse_down = true
            span = max(1, kf.f1 - kf.f0)
            s = _tl_smoothstep(Float32(frame - kf.f0) / Float32(span))
            tl.x = tl.drag_start_x + (tl.drag_end_x - tl.drag_start_x) * s
            tl.y = tl.drag_start_y + (tl.drag_end_y - tl.drag_start_y) * s
        elseif kf.kind == KF_KEY && frame == kf.f0
            tl.last_key = kf.key
            tl.key_mod = kf.mod
        end
    end

    inp.mouse_x = tl.x
    inp.mouse_y = tl.y
    inp.mouse_down = tl.mouse_down
    inp.mouse_clicked = tl.mouse_clicked
    inp.last_key = tl.last_key
    inp.key_mod = tl.key_mod
    return nothing
end

function draw_cursor_overlay!(list::DrawList, tl::Timeline)::Nothing
    reset_clip!(list)

    # Expanding click ripple
    if 0 <= tl.ripple_age <= 14
        t = Float32(tl.ripple_age) / 14.0f0
        rad = 6.0f0 + 22.0f0 * t
        a_ring = round(Int, 215.0f0 * (1.0f0 - t))
        a_fill = round(Int, 65.0f0 * (1.0f0 - t))
        draw!(list, Circle(tl.ripple_x, tl.ripple_y, rad), Fill(rgba(56, 189, 248, a_fill)))
        draw!(list, Circle(tl.ripple_x, tl.ripple_y, rad), Stroke(rgba(56, 189, 248, a_ring), 2.0f0))
    end

    # Classic pointer cursor with drop shadow + dark outline + white fill
    cx, cy = tl.x, tl.y
    p0 = Vec2(cx, cy)
    p1 = Vec2(cx, cy + 17.0f0)
    p2 = Vec2(cx + 12.0f0, cy + 12.0f0)
    sh = Vec2(1.5f0, 1.5f0)
    draw!(list, Triangle(p0 + sh, p1 + sh, p2 + sh), Fill(rgba(0, 0, 0, 120)))
    draw!(list, Triangle(p0, p1, p2), Fill(rgba(250, 252, 255)))
    draw!(list, Triangle(p0, p1, p2), Stroke(rgba(15, 23, 42), 1.6f0))
    if tl.mouse_down
        draw!(list, Circle(cx + 4.5f0, cy + 10.5f0, 2.2f0), Fill(rgba(56, 189, 248)))
    end
    return nothing
end

function _gallery_atlas()::SDFFontAtlas
    fpath = default_system_font_path()
    return ncodeunits(fpath) > 0 ? load_sdf_font(fpath; base_px = 48, atlas_size = 2048) : empty_sdf_atlas()
end

@inline function _snap_rect_edge(v::Float32, s::Float32)::Float32
    return isfinite(v) ? round(v * s) : v
end

function scale_draw_list!(list::DrawList, s::Float32)::Nothing
    (s == 1.0f0 || !isfinite(s) || s <= 0.0f0) && return nothing
    n = Int(list.count)
    cmds = list.commands
    @inbounds for i in 1:n
        cmd = cmds[i]
        k = cmd.kind
        if k == Strata.CMD_FILL_RECT || k == Strata.CMD_STROKE_RECT
            x0 = _snap_rect_edge(cmd.p0, s)
            y0 = _snap_rect_edge(cmd.p1, s)
            x1 = _snap_rect_edge(cmd.p0 + cmd.p2, s)
            y1 = _snap_rect_edge(cmd.p1 + cmd.p3, s)
            w = cmd.p2 > 0.0f0 ? max(x1 - x0, 1.0f0) : 0.0f0
            h = cmd.p3 > 0.0f0 ? max(y1 - y0, 1.0f0) : 0.0f0
            aux = k == Strata.CMD_STROKE_RECT ? (cmd.aux > 0.0f0 ? max(round(cmd.aux * s), 1.0f0) : 0.0f0) : cmd.aux
            cmds[i] = DrawCommand(x0, y0, w, h, cmd.p4, cmd.p5, aux, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
        elseif k == Strata.CMD_SDF_GLYPH
            cmds[i] = DrawCommand(round(cmd.p0 * s), round(cmd.p1 * s), cmd.p2, cmd.p3, cmd.p4, cmd.p5,
                                  cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
        elseif k == Strata.CMD_FILL_ROUNDED_RECT || k == Strata.CMD_STROKE_ROUNDED_RECT
            cmds[i] = DrawCommand(cmd.p0 * s, cmd.p1 * s, cmd.p2 * s, cmd.p3 * s, cmd.p4 * s, cmd.p5,
                                  cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
        elseif k == Strata.CMD_FILL_CIRCLE || k == Strata.CMD_STROKE_CIRCLE
            cmds[i] = DrawCommand(cmd.p0 * s, cmd.p1 * s, cmd.p2 * s, cmd.p3, cmd.p4, cmd.p5,
                                  k == Strata.CMD_STROKE_CIRCLE ? cmd.aux * s : cmd.aux, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
        elseif k == Strata.CMD_STROKE_LINE
            cmds[i] = DrawCommand(cmd.p0 * s, cmd.p1 * s, cmd.p2 * s, cmd.p3 * s, cmd.p4, cmd.p5,
                                  cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
        elseif k == Strata.CMD_FILL_TRIANGLE || k == Strata.CMD_STROKE_TRIANGLE
            cmds[i] = DrawCommand(cmd.p0 * s, cmd.p1 * s, cmd.p2 * s, cmd.p3 * s, cmd.p4 * s, cmd.p5 * s,
                                  k == Strata.CMD_STROKE_TRIANGLE ? cmd.aux * s : cmd.aux, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
        elseif k == Strata.CMD_GLYPH
            cmds[i] = DrawCommand(round(cmd.p0 * s), round(cmd.p1 * s), cmd.p2, cmd.p3, cmd.p4, cmd.p5,
                                  cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
        elseif k == Strata.CMD_SET_CLIP || k == CMD_IMAGE_QUAD || k == CMD_SPRITE_QUAD
            # For CMD_SPRITE_QUAD, p4/p5 hold packed UVs and aux holds rotation angle — leave untouched.
            cmds[i] = DrawCommand(cmd.p0 * s, cmd.p1 * s, cmd.p2 * s, cmd.p3 * s, cmd.p4, cmd.p5,
                                  cmd.aux, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
        elseif k == Strata.CMD_FILL_GRADIENT_RECT || k == Strata.CMD_STROKE_GRADIENT_ROUNDED_RECT
            # p5 holds packed end color bits — leave untouched.
            cmds[i] = DrawCommand(cmd.p0 * s, cmd.p1 * s, cmd.p2 * s, cmd.p3 * s, cmd.p4 * s, cmd.p5,
                                  k == Strata.CMD_STROKE_GRADIENT_ROUNDED_RECT ? cmd.aux * s : cmd.aux,
                                  cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
        elseif k == Strata.CMD_DROP_SHADOW
            dx_b = Strata._pack_i8_px(Strata._unpack_i8_px(cmd._pad1) * s)
            dy_b = Strata._pack_i8_px(Strata._unpack_i8_px(cmd._pad2) * s)
            cmds[i] = DrawCommand(cmd.p0 * s, cmd.p1 * s, cmd.p2 * s, cmd.p3 * s, cmd.p4 * s, cmd.p5 * s,
                                  cmd.aux * s, cmd.color, k, cmd.extra, dx_b, dy_b)
        elseif k == Strata.CMD_GLOW_RECT
            cmds[i] = DrawCommand(cmd.p0 * s, cmd.p1 * s, cmd.p2 * s, cmd.p3 * s, cmd.p4 * s, cmd.p5 * s,
                                  cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
        elseif k == Strata.CMD_BLUR_BACKDROP
            # p5 holds grain amount, _pad1/_pad2 hold packed saturation & fallback alpha — leave untouched.
            cmds[i] = DrawCommand(cmd.p0 * s, cmd.p1 * s, cmd.p2 * s, cmd.p3 * s, cmd.p4 * s, cmd.p5,
                                  cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
        elseif k == Strata.CMD_SET_ROUNDED_CLIP
            cmds[i] = DrawCommand(cmd.p0 * s, cmd.p1 * s, cmd.p2 * s, cmd.p3 * s, cmd.p4, cmd.p5,
                                  cmd.aux * s, cmd.color, k, cmd.extra, cmd._pad1, cmd._pad2)
        end
    end
    return nothing
end

function record_scene(
    path::String,
    w::Int,
    h::Int,
    fps::Int,
    frames::Int,
    build!,
    script::Timeline;
    atlas = nothing,
    scale::Float32 = 1.5f0,
    poster_path::Union{Nothing, String} = nothing,
    poster_frame::Int = max(1, div(frames, 2)),
    crf::Int = 18,
    preset::String = "slow",
    poster_quality::Int = 90,
    bg_fn = nothing,
)::Nothing
    pw = round(Int, Float32(w) * scale)
    ph = round(Int, Float32(h) * scale)
    @assert iseven(pw) && iseven(ph) "Scaled gallery dimensions $(pw)x$(ph) must be even for yuv420p"

    resolved_atlas = atlas === nothing ? _gallery_atlas() : atlas
    resolved_poster = poster_path === nothing ? (splitext(path)[1] * ".webp") : poster_path
    inp = InputState()
    inp.dpi_scale = scale
    ui = UIContext(resolved_atlas, inp)
    dt = Float32(1.0 / fps)
    tile_work_ref = Ref{Union{Nothing, TileWork}}(nothing)

    record_mp4!(
        path,
        pw,
        ph,
        frames,
        (fb, list, fi) -> begin
            inp.dpi_scale = scale
            apply_timeline!(script, inp, ui, fi)
            build!(list, ui, fi, dt)
            draw_cursor_overlay!(list, script)
            scale_draw_list!(list, scale)
            bg = bg_fn !== nothing ? bg_fn(ui) : ui.theme.bg
            clear!(fb, bg)
            if Threads.nthreads() > 1
                tw = tile_work_ref[]
                if tw === nothing
                    tw = TileWork(fb; ntiles = max(Threads.nthreads() * 2, 16))
                    tile_work_ref[] = tw
                end
                execute_tiled!(fb, list, resolved_atlas, tw)
            else
                execute!(fb, list, resolved_atlas)
            end
        end;
        fps = fps,
        crf = crf,
        preset = preset,
        poster_path = resolved_poster,
        poster_frame = poster_frame,
        poster_quality = poster_quality,
    )
    return nothing
end

# ---------------------------------------------------------------------------
# Isolated Example Submodules (Zero-Drift: calls real functions in examples/*)
# ---------------------------------------------------------------------------

module _GalPelagic
    include(joinpath(@__DIR__, "..", "..", "examples", "pelagic", "view.jl"))
end

module _GalFlux
    include(joinpath(@__DIR__, "..", "..", "examples", "flux", "view.jl"))
end

module _GalOrbitalStudio
    using Strata
    include(joinpath(@__DIR__, "..", "..", "examples", "orbital_studio", "studio.jl"))
end

module _GalFab
    using Strata
    include(joinpath(@__DIR__, "..", "..", "examples", "fab", "tables.jl"))
end

module _GalMeridian
    using Strata
    include(joinpath(@__DIR__, "..", "..", "examples", "meridian", "dashboard.jl"))
end

module _GalElementViewer
    using Strata
    include(joinpath(@__DIR__, "..", "..", "examples", "element_viewer", "element_viewer_app.jl"))
end

module _GalWidgetGallery
    using Strata
    include(joinpath(@__DIR__, "..", "..", "examples", "gallery", "gallery_app.jl"))
end

module _GalVacuum
    using Strata
    include(joinpath(@__DIR__, "..", "..", "examples", "vacuum", "vacuum_app.jl"))
end

module _GalShowcase
    using Strata
    include(joinpath(@__DIR__, "..", "..", "examples", "showcase", "showcase_app.jl"))
end

module _GalVTools
    using Strata
    include(joinpath(@__DIR__, "..", "..", "examples", "vacuum_tools", "vtools_app.jl"))
end

module _GalHMI
    using Strata
    include(joinpath(@__DIR__, "..", "..", "examples", "process_hmi", "hmi_app.jl"))
end

module _GalParticleLife
    using Strata
    include(joinpath(@__DIR__, "..", "..", "examples", "particle_life", "plife_app.jl"))
end

module _GalStarshipConsole
    using Strata
    include(joinpath(@__DIR__, "..", "..", "examples", "starship_console", "console_app.jl"))
end

# ---------------------------------------------------------------------------
# Widget Geometry Helpers for Scripted Timelines
# ---------------------------------------------------------------------------

function _wcenter(ui::UIContext, id::WidgetID)::Tuple{Float32, Float32}
    r = widget_rect(ui, id)
    return (r.x + r.w * 0.5f0, r.y + r.h * 0.5f0)
end

function _wpoint(ui::UIContext, id::WidgetID, fx::Float32, fy::Float32)::Tuple{Float32, Float32}
    r = widget_rect(ui, id)
    return (r.x + r.w * fx, r.y + r.h * fy)
end

function _tab_center(ui::UIContext, id::WidgetID, labels::Vector{String}, idx::Int)::Tuple{Float32, Float32}
    r = widget_rect(ui, id)
    cx = r.x
    for i in 1:idx
        tw = measure_text_width(ui.atlas, labels[i], ui.theme.font_sm) + 24.0f0
        if i == idx
            return (cx + tw * 0.5f0, r.y + r.h * 0.5f0)
        end
        cx += tw + 6.0f0
    end
    return (r.x + 30.0f0, r.y + r.h * 0.5f0)
end

# ---------------------------------------------------------------------------
# Gallery scenes
# ---------------------------------------------------------------------------

const GALLERY_ASSET_DIR = joinpath(@__DIR__, "..", "src", "assets", "gallery")
const GAL_FPS = 24
const GAL_HIDPI_SCALE = 1.5f0

function record_pelagic!(atlas::SDFFontAtlas)::Nothing
    app = _GalPelagic.Survey()
    metrics = AppMetrics()
    tl = Timeline(; x = 365f0, y = 320f0)
    tl_move_click!(tl, 20, 30, (40f0, 20f0))
    tl_move!(tl, 34, 43, (120f0, 55f0))
    tl_move_click!(tl, 60, 74, (288f0, 87f0))
    tl_move_click!(tl, 95, 110, (590f0, 310f0))
    tl_move_click!(tl, 137, 152, (1110f0, 510f0))
    record_scene(
        joinpath(GALLERY_ASSET_DIR, "pelagic.mp4"),
        1320, 820, GAL_FPS, 180,
        (list, ui, fi, dt) -> begin
            _GalPelagic.advance!(app, ui.input, dt, 1320f0, 820f0)
            _GalPelagic.render!(list, app, ui, 1320f0, 820f0, metrics)
        end,
        tl; atlas = atlas, scale = GAL_HIDPI_SCALE, poster_frame = 56, crf = 20,
    )
    return nothing
end

function record_flux!(atlas::SDFFontAtlas)::Nothing
    app = _GalFlux.Pack()
    metrics = AppMetrics()
    tl = Timeline(; x = 570f0, y = 285f0)
    tl_move_click!(tl, 10, 19, (645f0, 210f0))
    tl_move_click!(tl, 24, 34, (1050f0, 416f0))
    tl_move_click!(tl, 38, 50, (1140f0, 42f0))
    tl_move_click!(tl, 98, 110, (1050f0, 476f0))
    tl_move_click!(tl, 140, 155, (785f0, 126f0))
    record_scene(
        joinpath(GALLERY_ASSET_DIR, "flux.mp4"),
        1320, 820, GAL_FPS, 180,
        (list, ui, fi, dt) -> begin
            _GalFlux.advance!(app, ui.input, dt, 1320f0, 820f0)
            _GalFlux.render!(list, app, ui, 1320f0, 820f0, metrics)
        end,
        tl; atlas = atlas, scale = GAL_HIDPI_SCALE, poster_frame = 95, crf = 21,
    )
    return nothing
end

function record_orbital_studio!(atlas::SDFFontAtlas)::Nothing
    app = _GalOrbitalStudio.StudioApp(1, "CPU")
    metrics = AppMetrics()
    tl = Timeline(; x = 385f0, y = 50f0)
    for (i, frame) in enumerate((42, 84, 126))
        tl_move_click!(tl, frame - 10, frame, (385f0 + 146f0 * i, 50f0))
    end
    record_scene(
        joinpath(GALLERY_ASSET_DIR, "orbital_studio.mp4"),
        1680, 1020, GAL_FPS, 174,
        (list, ui, fi, dt) -> begin
            _GalOrbitalStudio.step_studio!(app, ui.input, dt, 1680f0, 1020f0)
            _GalOrbitalStudio.build_studio_frame!(list, app, ui, 1680f0, 1020f0, metrics)
        end,
        tl; atlas = atlas, scale = GAL_HIDPI_SCALE, poster_frame = 30, crf = 21,
    )
    return nothing
end

function record_fab!()::Nothing
    app = _GalFab.FabApp()
    metrics = AppMetrics()
    function cell_center(t, row, column)
        r = table_cell_rect(t, row, column)
        return (r.x + r.w/2, r.y + r.h/2)
    end
    tl = Timeline(; x = 90f0, y = 72f0)
    tl_move_click!(tl, 6, 26, ui -> cell_center(app.equipment, 3, 1))
    tl_move_click!(tl, 36, 53, ui -> cell_center(app.equipment, 1, 0))
    tl_move_click!(tl, 73, 81, ui -> cell_center(app.equipment, 1, 0))
    tl_move_click!(tl, 99, 126, ui -> cell_center(app.lots, 2, 6))
    tl_move_click!(tl, 141, 165, ui -> _wcenter(ui, widget_id("select")))
    tl_move!(tl, 175, 208, ui -> cell_center(app.lots, 4, 5))
    record_scene(
        joinpath(GALLERY_ASSET_DIR, "fab.mp4"),
        1440, 900, GAL_FPS, 224,
        (list, ui, fi, dt) -> _GalFab.build_fab!(list, app, ui, 1440f0, 900f0, metrics),
        tl; atlas = Strata._load_app_atlas(AppConfig()), scale = GAL_HIDPI_SCALE, poster_frame = 32,
    )
    @assert app.equipment.rows[1].expanded
    @assert app.equipment.state.selected_row == 3 && app.lots.state.selected_row == 2
    return nothing
end

function record_meridian!()::Nothing
    app = _GalMeridian.Meridian()
    metrics = AppMetrics()
    tl = Timeline(; x = 220f0, y = 630f0)
    tl_move!(tl, 5, 47, ui -> _wpoint(ui, widget_id("power"), 0.72f0, 0.54f0))
    tl_move_click!(tl, 55, 70, ui -> _wcenter(ui, widget_id(3, widget_id("site"))))
    tl_move_click!(tl, 86, 103, ui -> _wcenter(ui, widget_id(4, widget_id("date"))))
    tl_move_click!(tl, 120, 136, ui -> _wcenter(ui, widget_id("theme")))
    tl_move!(tl, 145, 170, ui -> _wpoint(ui, widget_id("power"), 0.38f0, 0.52f0))
    tl_move!(tl, 177, 210, ui -> _wpoint(ui, widget_id("power"), 0.65f0, 0.52f0))
    record_scene(
        joinpath(GALLERY_ASSET_DIR, "meridian.mp4"),
        1440, 900, GAL_FPS, 228,
        (list, ui, fi, dt) -> _GalMeridian.build_meridian!(list, app, ui, 1440f0, 900f0, metrics),
        tl; atlas = Strata._load_app_atlas(AppConfig()), scale = GAL_HIDPI_SCALE, poster_frame = 32,
    )
    @assert app.site == 3 && app.day == 4 && app.dark
    return nothing
end

function record_element_viewer!(atlas::SDFFontAtlas)::Nothing
    w, h = 1440, 900
    wf, hf = Float32(w), Float32(h)
    ev = _GalElementViewer.ElementViewerState()
    tl = Timeline(; x = 720.0f0, y = 450.0f0)

    # Click Mercury (Z=80, liquid at room temp)
    tl_move_click!(tl, 6, 16, _GalElementViewer.ev_tile_center(wf, hf, 80))
    # Click 77 K Liquid N2 preset
    tl_move_click!(tl, 26, 36, _GalElementViewer.ev_preset_center(wf, hf, 1))
    # Drag temperature slider from 77 K to 1811 K (Iron melts)
    p_lo = _GalElementViewer.ev_slider_point(wf, hf, 77.36)
    p_hi = _GalElementViewer.ev_slider_point(wf, hf, 1811.0)
    tl_move!(tl, 46, 56, p_lo)
    tl_drag!(tl, 58, 80, p_lo, p_hi)
    # Click Iron tile (Z=26)
    tl_move_click!(tl, 82, 92, _GalElementViewer.ev_tile_center(wf, hf, 26))
    # Tap KEY_RIGHT twice to step temperature
    tl_key!(tl, 98, KEY_RIGHT)
    tl_key!(tl, 102, KEY_RIGHT)
    # Click Uranium (Z=92, f-block actinide)
    tl_move_click!(tl, 106, 114, _GalElementViewer.ev_tile_center(wf, hf, 92))
    # Click 25000 K Plasma preset
    tl_move_click!(tl, 118, 128, _GalElementViewer.ev_preset_center(wf, hf, 5))
    # Pause and resume via Space
    tl_key!(tl, 140, KEY_SPACE)
    tl_key!(tl, 150, KEY_SPACE)

    record_scene(
        joinpath(GALLERY_ASSET_DIR, "element_viewer.mp4"),
        w, h, GAL_FPS, 156,
        (list, ui, fi, dt) -> begin
            _GalElementViewer.step_element_viewer!(ev, ui.input, dt, wf, hf)
            _GalElementViewer.build_element_viewer_frame!(list, ev, ui, wf, hf)
        end,
        tl;
        atlas = atlas,
        scale = GAL_HIDPI_SCALE,
        poster_frame = 88,
        bg_fn = _ -> _GalElementViewer.EV_BG,
    )
    return nothing
end

function record_interactive_widgets!(atlas::SDFFontAtlas)::Nothing
    w, h = 1280, 800
    wf, hf = Float32(w), Float32(h)
    app = _GalWidgetGallery.GalleryAppState()
    metrics = AppMetrics()
    metrics.dpi_scale = GAL_HIDPI_SCALE
    tl = Timeline(; x = 280.0f0, y = 200.0f0)

    # Hover dwell tooltip button
    tl_move!(tl, 4, 14, ui -> _wcenter(ui, widget_id("gal_tip_btn")))
    # Click checkbox and toggle
    tl_move_click!(tl, 28, 36, ui -> _wcenter(ui, widget_id("gal_chk")))
    tl_move_click!(tl, 42, 48, ui -> _wcenter(ui, widget_id("gal_tog")))
    # Click Option Gamma in radio group
    tl_move_click!(tl, 52, 60, ui -> _wpoint(ui, widget_id("gal_radio"), 0.82f0, 0.50f0))
    # Drag scalar gain slider
    tl_move!(tl, 64, 70, ui -> _wpoint(ui, widget_id("gal_sld"), 0.62f0, 0.72f0))
    tl_drag!(tl, 72, 86, ui -> _wpoint(ui, widget_id("gal_sld"), 0.62f0, 0.72f0),
                        ui -> _wpoint(ui, widget_id("gal_sld"), 0.90f0, 0.72f0))
    # Vertically drag Gain knob up
    tl_move!(tl, 88, 94, ui -> _wcenter(ui, widget_id("gal_k1")))
    tl_drag!(tl, 96, 108, ui -> _wcenter(ui, widget_id("gal_k1")),
                          ui -> begin
                              pt = _wcenter(ui, widget_id("gal_k1"))
                              (pt[1], pt[2] - 42.0f0)
                          end)
    # Open Popover
    tl_move_click!(tl, 110, 118, ui -> _wcenter(ui, widget_id("gal_pop_btn")))

    record_scene(
        joinpath(GALLERY_ASSET_DIR, "interactive_widgets.mp4"),
        w, h, GAL_FPS, 132,
        (list, ui, fi, dt) -> begin
            _GalWidgetGallery.build_gallery_frame!(list, app, ui, wf, hf, metrics)
        end,
        tl;
        atlas = atlas,
        scale = GAL_HIDPI_SCALE,
        poster_frame = 122,
    )
    return nothing
end

function record_live_streaming_plot!(atlas::SDFFontAtlas)::Nothing
    w, h = 1400, 860
    wf, hf = Float32(w), Float32(h)
    vac = _GalVacuum.VacuumAppState()
    for _ in 1:40
        _GalVacuum.step_vacuum_sample!(vac.bridge, vac.ctrl, 0.05)
        _GalVacuum.step_vacuum_interactive!(vac, 0.016f0)
    end
    tl = Timeline(; x = 700.0f0, y = 360.0f0)

    # Inject gas burst
    tl_move_click!(tl, 10, 22, ui -> _wcenter(ui, widget_id("vac_burst_btn")))
    # Sweep across plot to show live crosshair
    tl_move!(tl, 32, 62, ui -> _wpoint(ui, widget_id("vac_plot"), 0.75f0, 0.45f0))
    # Toggle Log10 Y scale off and back on
    tl_move_click!(tl, 68, 78, ui -> _wcenter(ui, widget_id("vac_logy")))
    tl_click!(tl, 96; target = ui -> _wcenter(ui, widget_id("vac_logy")))
    # Stop pump to show pressure rise
    tl_move_click!(tl, 104, 114, ui -> _wcenter(ui, widget_id("vac_pump_btn")))

    record_scene(
        joinpath(GALLERY_ASSET_DIR, "live_streaming_plot.mp4"),
        w, h, GAL_FPS, 132,
        (list, ui, fi, dt) -> begin
            _GalVacuum.step_vacuum_sample!(vac.bridge, vac.ctrl, 0.05)
            _GalVacuum.step_vacuum_interactive!(vac, dt)
            _GalVacuum.build_vacuum_frame!(list, vac, ui, wf, hf)
        end,
        tl;
        atlas = atlas,
        scale = GAL_HIDPI_SCALE,
        poster_frame = 52,
    )
    return nothing
end

function record_docking_tabs!(atlas::SDFFontAtlas)::Nothing
    w, h = 1280, 800
    wf, hf = Float32(w), Float32(h)
    sc = _GalShowcase.ShowcaseAppState()
    sc.active_tab = Int32(6) # Start on Tab 6: Dock & Logs
    metrics = AppMetrics()
    metrics.dpi_scale = GAL_HIDPI_SCALE
    tl = Timeline(; x = 640.0f0, y = 400.0f0)

    # Drag DockSpace vertical split divider left then right
    tl_move!(tl, 6, 16, ui -> _wpoint(ui, widget_id("sc_dock"), 0.45f0, 0.50f0))
    tl_drag!(tl, 18, 40, ui -> _wpoint(ui, widget_id("sc_dock"), 0.45f0, 0.50f0),
                         ui -> _wpoint(ui, widget_id("sc_dock"), 0.30f0, 0.50f0))
    tl_drag!(tl, 44, 64, ui -> _wpoint(ui, widget_id("sc_dock"), 0.30f0, 0.50f0),
                         ui -> _wpoint(ui, widget_id("sc_dock"), 0.56f0, 0.50f0))
    # Switch tabs via top tab bar
    tl_move_click!(tl, 68, 78, ui -> _tab_center(ui, widget_id("sc_tabs"), sc.tab_labels, 2))
    tl_move_click!(tl, 90, 100, ui -> _tab_center(ui, widget_id("sc_tabs"), sc.tab_labels, 4))
    tl_move_click!(tl, 112, 122, ui -> _tab_center(ui, widget_id("sc_tabs"), sc.tab_labels, 6))

    record_scene(
        joinpath(GALLERY_ASSET_DIR, "docking_tabs.mp4"),
        w, h, GAL_FPS, 132,
        (list, ui, fi, dt) -> begin
            _GalShowcase.step_showcase!(sc, ui.input, dt, wf, hf)
            _GalShowcase.build_showcase_frame!(list, sc, ui, wf, hf, metrics)
        end,
        tl;
        atlas = atlas,
        scale = GAL_HIDPI_SCALE,
        poster_frame = 36,
    )
    return nothing
end

function record_sortable_table!(atlas::SDFFontAtlas)::Nothing
    w, h = 1280, 800
    wf, hf = Float32(w), Float32(h)
    vt = _GalVTools.VToolsAppState()
    tl = Timeline(; x = 480.0f0, y = 200.0f0)

    # Click pressure presets
    tl_move_click!(tl, 6, 14, ui -> _wcenter(ui, widget_id("vt_pre_uhv")))
    tl_move_click!(tl, 20, 28, ui -> _wcenter(ui, widget_id("vt_pre_atm")))
    # Click table column header to sort
    tl_move_click!(tl, 34, 44, ui -> begin
        r = widget_rect(ui, widget_id("vtools_unit_tbl"))
        (r.x + r.w * 0.12f0, r.y + 14.0f0)
    end)
    tl_click!(tl, 56; target = ui -> begin
        r = widget_rect(ui, widget_id("vtools_unit_tbl"))
        (r.x + r.w * 0.45f0, r.y + 14.0f0)
    end)
    # Switch to Gauge Ranges tab
    tl_move_click!(tl, 64, 74, ui -> _tab_center(ui, widget_id("vtools_tabs"), vt.tab_labels, 2))
    # Sort gauge table and select a row
    tl_move_click!(tl, 82, 92, ui -> begin
        r = widget_rect(ui, widget_id("vtools_gauge_tbl"))
        (r.x + r.w * 0.25f0, r.y + 14.0f0)
    end)
    tl_move_click!(tl, 98, 106, ui -> begin
        r = widget_rect(ui, widget_id("vtools_gauge_tbl"))
        (r.x + r.w * 0.35f0, r.y + 64.0f0)
    end)

    record_scene(
        joinpath(GALLERY_ASSET_DIR, "sortable_table.mp4"),
        w, h, GAL_FPS, 120,
        (list, ui, fi, dt) -> begin
            _GalVTools.build_vtools_frame!(list, vt, ui, wf, hf)
        end,
        tl;
        atlas = atlas,
        scale = GAL_HIDPI_SCALE,
        poster_frame = 96,
    )
    return nothing
end

function record_theme_toggle!(atlas::SDFFontAtlas)::Nothing
    w, h = 1280, 800
    wf, hf = Float32(w), Float32(h)
    app = _GalWidgetGallery.GalleryAppState()
    metrics = AppMetrics()
    metrics.dpi_scale = GAL_HIDPI_SCALE
    tl = Timeline(; x = 720.0f0, y = 90.0f0)

    # Cycle Dark -> Light -> Dense -> AAA -> Dark
    tl_move_click!(tl, 8, 18, ui -> _wpoint(ui, widget_id("gal_th_seg"), 0.375f0, 0.50f0))  # Light
    tl_move_click!(tl, 32, 42, ui -> _wpoint(ui, widget_id("gal_th_seg"), 0.625f0, 0.50f0)) # Dense
    tl_move_click!(tl, 54, 64, ui -> _wpoint(ui, widget_id("gal_th_seg"), 0.875f0, 0.50f0)) # AAA
    tl_move_click!(tl, 76, 84, ui -> _wpoint(ui, widget_id("gal_th_seg"), 0.125f0, 0.50f0)) # Dark
    # Scale UI up and back down
    tl_move_click!(tl, 88, 96, ui -> _wcenter(ui, widget_id("gal_zm_up")))
    tl_move_click!(tl, 102, 108, ui -> _wcenter(ui, widget_id("gal_zm_dn")))
    # Toggle Disable Lock
    tl_move_click!(tl, 110, 116, ui -> _wcenter(ui, widget_id("gal_lock_tog")))

    record_scene(
        joinpath(GALLERY_ASSET_DIR, "theme_toggle.mp4"),
        w, h, GAL_FPS, 120,
        (list, ui, fi, dt) -> begin
            _GalWidgetGallery.build_gallery_frame!(list, app, ui, wf, hf, metrics)
        end,
        tl;
        atlas = atlas,
        scale = GAL_HIDPI_SCALE,
        poster_frame = 26,
    )
    return nothing
end

function record_process_hmi!(atlas::SDFFontAtlas)::Nothing
    w, h = 1380, 880
    wf, hf = Float32(w), Float32(h)
    hmi = _GalHMI.ProcessHMIAppState()
    for _ in 1:30
        _GalHMI.step_hmi!(hmi.bridge, hmi.ctrl, 0.05)
    end
    tl = Timeline(; x = 220.0f0, y = 160.0f0)

    # Switch mode to MANUAL
    tl_move_click!(tl, 8, 18, ui -> _wpoint(ui, widget_id("hmi_mode"), 0.167f0, 0.50f0))
    # Click V1 and V2 valves on P&ID canvas
    tl_move_click!(tl, 24, 34, ui -> begin
        v1, _, _ = _GalHMI._pid_valve_rects(widget_rect(ui, widget_id("hmi_pid")))
        (v1.x + v1.w * 0.5f0, v1.y + v1.h * 0.5f0)
    end)
    tl_move_click!(tl, 42, 52, ui -> begin
        _, v2, _ = _GalHMI._pid_valve_rects(widget_rect(ui, widget_id("hmi_pid")))
        (v2.x + v2.w * 0.5f0, v2.y + v2.h * 0.5f0)
    end)
    # Switch back to AUTO
    tl_move_click!(tl, 58, 68, ui -> _wpoint(ui, widget_id("hmi_mode"), 0.50f0, 0.50f0))
    # Toggle Light theme briefly then back to Dark
    tl_move_click!(tl, 74, 84, ui -> _wcenter(ui, widget_id("hmi_th")))
    tl_click!(tl, 98; target = ui -> _wcenter(ui, widget_id("hmi_th")))
    # Open Live Telemetry & Cursors section and toggle C1/C2 cursors
    tl_move_click!(tl, 104, 114, ui -> begin
        r = widget_rect(ui, widget_id("sec_io"))
        (r.x + r.w * 0.5f0, r.y + 14.0f0)
    end)
    tl_move_click!(tl, 120, 128, ui -> _wcenter(ui, widget_id("hmi_cur_btn")))

    record_scene(
        joinpath(GALLERY_ASSET_DIR, "process_hmi.mp4"),
        w, h, GAL_FPS, 144,
        (list, ui, fi, dt) -> begin
            _GalHMI.step_hmi!(hmi.bridge, hmi.ctrl, 0.05)
            _GalHMI.build_hmi_frame!(list, hmi, ui, wf, hf)
        end,
        tl;
        atlas = atlas,
        scale = GAL_HIDPI_SCALE,
        poster_frame = 134,
    )
    return nothing
end

const GAL_HD_W = 1280
const GAL_HD_H = 800
const GAL_HD_WF = Float32(GAL_HD_W)
const GAL_HD_HF = Float32(GAL_HD_H)

function record_particle_life!(atlas::SDFFontAtlas)::Nothing
    app = _GalParticleLife.PLifeAppState()
    app.ctrl.active_n[] = Int32(900)
    app.count_s = 900.0f0
    for _ in 1:35
        _GalParticleLife.step_plife!(app.bridge, app.ctrl, 0.016)
    end
    metrics = AppMetrics()
    tl = Timeline(; x = 640.0f0, y = 400.0f0)

    # Switch to Snakes preset
    tl_move_click!(tl, 8, 18, ui -> _wcenter(ui, widget_id("pl_p6")))
    # Drag across 3 cells of the 6x6 force matrix
    tl_move!(tl, 32, 40, ui -> _wpoint(ui, widget_id("pl_rules_mat"), 0.30f0, 0.35f0))
    tl_drag!(tl, 42, 58,
             ui -> _wpoint(ui, widget_id("pl_rules_mat"), 0.30f0, 0.35f0),
             ui -> _wpoint(ui, widget_id("pl_rules_mat"), 0.72f0, 0.58f0))
    # Drag Force slider
    tl_move!(tl, 64, 70, ui -> _wpoint(ui, widget_id("pl_force"), 0.45f0, 0.72f0))
    tl_drag!(tl, 72, 84,
             ui -> _wpoint(ui, widget_id("pl_force"), 0.45f0, 0.72f0),
             ui -> _wpoint(ui, widget_id("pl_force"), 0.85f0, 0.72f0))
    # Switch to Clusters preset
    tl_move_click!(tl, 88, 96, ui -> _wcenter(ui, widget_id("pl_p3")))
    # Click Randomize
    tl_move_click!(tl, 104, 112, ui -> _wcenter(ui, widget_id("pl_rand")))

    record_scene(
        joinpath(GALLERY_ASSET_DIR, "particle_life.mp4"),
        GAL_HD_W, GAL_HD_H, GAL_FPS, 120,
        (list, ui, fi, dt) -> begin
            if fi == 1
                for _ in 1:25
                    _GalParticleLife.build_plife_frame!(list, app, ui, GAL_HD_WF, GAL_HD_HF, metrics)
                end
            end
            _GalParticleLife.step_plife!(app.bridge, app.ctrl, Float64(dt))
            _GalParticleLife.build_plife_frame!(list, app, ui, GAL_HD_WF, GAL_HD_HF, metrics)
        end,
        tl;
        atlas = atlas,
        scale = GAL_HIDPI_SCALE,
        poster_frame = 32,
        crf = 29,
    )
    return nothing
end

function record_starship_console!(atlas::SDFFontAtlas)::Nothing
    app = _GalStarshipConsole.StarshipConsoleState()
    metrics = AppMetrics()
    inp = InputState()
    for _ in 1:40
        _GalStarshipConsole.step_starship_console!(app, inp, 0.04f0, GAL_HD_WF, GAL_HD_HF)
    end
    tl = Timeline(; x = 640.0f0, y = 400.0f0)

    # Drag Warp Factor slider up
    tl_move!(tl, 10, 20, ui -> _wpoint(ui, widget_id("sc_warp_sld"), 0.42f0, 0.72f0))
    tl_drag!(tl, 22, 42,
             ui -> _wpoint(ui, widget_id("sc_warp_sld"), 0.42f0, 0.72f0),
             ui -> _wpoint(ui, widget_id("sc_warp_sld"), 0.88f0, 0.72f0))
    # Drag Phaser power slider up (budget-rebalances other channels)
    tl_move!(tl, 48, 58, ui -> _wpoint(ui, widget_id("sc_pwr_weapons"), 0.22f0, 0.72f0))
    tl_drag!(tl, 60, 78,
             ui -> _wpoint(ui, widget_id("sc_pwr_weapons"), 0.22f0, 0.72f0),
             ui -> _wpoint(ui, widget_id("sc_pwr_weapons"), 0.56f0, 0.72f0))
    # Switch Alert to YELLOW then RED (hold RED through Combat preset)
    tl_move_click!(tl, 80, 90, ui -> _wpoint(ui, widget_id("sc_alert_seg"), 0.50f0, 0.50f0))
    tl_move_click!(tl, 98, 108, ui -> _wpoint(ui, widget_id("sc_alert_seg"), 0.84f0, 0.50f0))
    # Click Combat power preset while in RED alert
    tl_move_click!(tl, 120, 130, ui -> _wcenter(ui, widget_id("sc_pwr_cbt")))
    # Return to GREEN alert
    tl_move_click!(tl, 146, 156, ui -> _wpoint(ui, widget_id("sc_alert_seg"), 0.16f0, 0.50f0))

    record_scene(
        joinpath(GALLERY_ASSET_DIR, "starship_console.mp4"),
        GAL_HD_W, GAL_HD_H, GAL_FPS, 168,
        (list, ui, fi, dt) -> begin
            _GalStarshipConsole.step_starship_console!(app, ui.input, dt, GAL_HD_WF, GAL_HD_HF)
            _GalStarshipConsole.build_starship_frame!(list, app, ui, GAL_HD_WF, GAL_HD_HF, metrics)
        end,
        tl;
        atlas = atlas,
        scale = GAL_HIDPI_SCALE,
        poster_frame = 120,
    )
    return nothing
end

function main()::Cint
    mkpath(GALLERY_ASSET_DIR)
    atlas = _gallery_atlas()
    println("Generating Strata Showcase Gallery assets into: ", GALLERY_ASSET_DIR)
    record_element_viewer!(atlas)
    record_pelagic!(atlas)
    record_flux!(atlas)
    record_orbital_studio!(atlas)
    record_meridian!()
    record_fab!()
    record_interactive_widgets!(atlas)
    record_live_streaming_plot!(atlas)
    record_docking_tabs!(atlas)
    record_sortable_table!(atlas)
    record_theme_toggle!(atlas)
    record_process_hmi!(atlas)
    record_particle_life!(atlas)
    record_starship_console!(atlas)
    println("All Showcase Gallery scenes generated successfully.")
    return Cint(0)
end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(Int(main()))
end
