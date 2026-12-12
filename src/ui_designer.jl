# Pure-Core Visual UI Builder (`DesignScene`, Flow + Freeform Canvas, Edit/Play, Undo/Redo, `dev_slot!`, M10-S3).
# Zero I/O, zero ccall, zero Framebuffer — every method capped at CC <= 14 & 0 B/frame Play Mode.

@enum DesignWidgetKind::UInt8 begin
    DW_VSTACK      = 0x01
    DW_HSTACK      = 0x02
    DW_PANEL       = 0x03
    DW_GRID        = 0x04
    DW_FREE_CANVAS = 0x05
    DW_LABEL       = 0x06
    DW_BUTTON      = 0x07
    DW_SPACER      = 0x08
    DW_PROGRESS    = 0x09
    DW_METRIC      = 0x0a
    DW_CHECKBOX    = 0x0b
    DW_TOGGLE      = 0x0c
    DW_SLIDER      = 0x0d
    DW_TEXT_INPUT  = 0x0e
    DW_SPINBOX     = 0x0f
    DW_DROPDOWN    = 0x10
    DW_LED         = 0x11
    DW_GAUGE       = 0x12
    DW_PLOT        = 0x13
end
"""
    DesignWidgetKind
    DW_VSTACK
    DW_HSTACK
    DW_PANEL
    DW_GRID
    DW_FREE_CANVAS
    DW_LABEL
    DW_BUTTON
    DW_SPACER
    DW_PROGRESS
    DW_METRIC
    DW_CHECKBOX
    DW_TOGGLE
    DW_SLIDER
    DW_TEXT_INPUT
    DW_SPINBOX
    DW_DROPDOWN
    DW_LED
    DW_GAUGE
    DW_PLOT

Widget/container kind (`UInt8` enum) for [`DesignNode`](@ref) in [`DesignScene`](@ref).
"""
DesignWidgetKind, DW_VSTACK, DW_HSTACK, DW_PANEL, DW_GRID, DW_FREE_CANVAS,
DW_LABEL, DW_BUTTON, DW_SPACER, DW_PROGRESS, DW_METRIC, DW_CHECKBOX, DW_TOGGLE,
DW_SLIDER, DW_TEXT_INPUT, DW_SPINBOX, DW_DROPDOWN, DW_LED, DW_GAUGE, DW_PLOT

@enum PlacementMode::UInt8 begin
    PLACE_FLOW = 0x00
    PLACE_FREE = 0x01
end
"""
    PlacementMode
    PLACE_FLOW
    PLACE_FREE

Layout placement mode (`UInt8` enum) for [`DesignNode`](@ref) (`PLACE_FLOW` or `PLACE_FREE`).
"""
PlacementMode, PLACE_FLOW, PLACE_FREE

"""
    design_is_container(k::DesignWidgetKind) -> Bool

Return `true` if `k` is a container widget kind (`DW_VSTACK`, `DW_HSTACK`, `DW_PANEL`, `DW_GRID`, `DW_FREE_CANVAS`).
"""
@inline function design_is_container(k::DesignWidgetKind)::Bool
    return k == DW_VSTACK || k == DW_HSTACK || k == DW_PANEL || k == DW_GRID || k == DW_FREE_CANVAS
end

"""
    DesignNode

Concrete `isbits` widget/container node in a [`DesignScene`](@ref) visual builder tree.
"""
struct DesignNode
    id::Int32
    parent_id::Int32
    order::Int32
    kind::DesignWidgetKind
    place::PlacementMode
    align::Align
    rel_x::Float32
    rel_y::Float32
    w::Float32
    h::Float32
    weight::Float32
    gap::Float32
    padding::Edges
    min_val::Float32
    max_val::Float32
    default_val::Float32
    cols::Int32
    state_slot::Int32
    name_idx::Int32
    label_idx::Int32
end

@inline function DesignNode(id::Int32, parent_id::Int32, order::Int32, kind::DesignWidgetKind;
                            place::PlacementMode = PLACE_FLOW,
                            align::Align = ALIGN_STRETCH,
                            rel_x::Float32 = 0.0f0, rel_y::Float32 = 0.0f0,
                            w::Float32 = 160.0f0, h::Float32 = 34.0f0,
                            weight::Float32 = 0.0f0, gap::Float32 = 8.0f0,
                            padding::Edges = Edges(8.0f0),
                            min_val::Float32 = 0.0f0, max_val::Float32 = 1.0f0, default_val::Float32 = 0.5f0,
                            cols::Int32 = Int32(2), state_slot::Int32 = Int32(1),
                            name_idx::Int32 = Int32(1), label_idx::Int32 = Int32(1))::DesignNode
    return DesignNode(
        id, parent_id, order, kind, place, align,
        rel_x, rel_y, w, h, weight, gap, padding,
        min_val, max_val, default_val, cols, state_slot, name_idx, label_idx
    )
end

"""
    DesignRuntimePool()

Preallocated pool of widget states (`TextBuffer`, `SpinBoxState`, `PlotState`, etc.)
backing Play Mode inside [`render_design_scene!`](@ref) (`0 B/frame`).

# Stable fields

None. Play mode reads the pool through [`render_design_scene!`](@ref).

# Do not read or construct positionally

The vectors are preallocated widget slots. Do not build a `DesignRuntimePool` by field position.
"""
mutable struct DesignRuntimePool
    floats::Vector{Float32}
    bools::Vector{Bool}
    dd_sel::Vector{Int32}
    text_bufs::Vector{TextBuffer}
    spin_bufs::Vector{SpinBoxState}
    plot_states::Vector{PlotState}
    plot_xs::Vector{Float64}
    plot_y1::Vector{Float64}
    plot_series::Vector{PlotSeriesView}
    plot_cfg::PlotConfig
    gauge_cfg::GaugeConfig
    dd_opts::Vector{String}
end

function DesignRuntimePool()
    pxs = collect(Float64, 1:64)
    py1 = [0.5 + 0.4 * sin(0.2 * x) for x in pxs]
    pser = [PlotSeriesView(pxs, py1, rgba(56, 189, 248); label = "Signal")]
    pcfg = PlotConfig(; x_label = "t", y_label = "y", show_legend = false, show_grid = true)
    gcfg = GaugeConfig(; min_val = 0.0, max_val = 100.0, units = "%")
    tbs = [TextBuffer("Input $i") for i in 1:8]
    sbs = [SpinBoxState(25.0) for _ in 1:8]
    pss = [PlotState() for _ in 1:4]
    return DesignRuntimePool(
        fill(0.5f0, 32), fill(true, 32), fill(Int32(1), 16),
        tbs, sbs, pss, pxs, py1, pser, pcfg, gcfg,
        ["Option A", "Option B", "Option C"]
    )
end

struct DesignRenderOp
    node_idx::Int32
    op::UInt8 # 0 = enter/leaf, 1 = close container, 2 = close free item
end

mutable struct DesignSnapshot
    nodes::Vector{DesignNode}
    names::Vector{String}
    labels::Vector{String}
    next_id::Int32
    selected_id::Int32
end

"""
    DesignScene(name::String = "untitled"; grid_px = 16.0f0)

Pure-Core visual UI builder scene holding [`DesignNode`](@ref)s, undo/redo history,
Edit/Play mode state, and [`DesignRuntimePool`](@ref).

# Stable fields

`name`, `theme_name`, `grid_px`, `snap_grid`, `play_mode`, and `selected_id` are the supported surface. Mutate the scene with `design_*` and `sgui_*`.

# Do not read or construct positionally

Node vectors, undo history, and drag scratch are builder encoding. Do not read them and do not build a `DesignScene` by field position. New state belongs in an internal side table, not a new field.
"""
mutable struct DesignScene
    name::String
    theme_name::String
    grid_px::Float32
    snap_grid::Bool
    play_mode::Bool
    nodes::Vector{DesignNode}
    names::Vector{String}
    labels::Vector{String}
    next_id::Int32
    selected_id::Int32
    revision::UInt64
    ops_revision::UInt64
    render_ops::Vector{DesignRenderOp}
    node_rects::Vector{Rect}
    pool::DesignRuntimePool
    undo_stack::Vector{DesignSnapshot}
    redo_stack::Vector{DesignSnapshot}
    drag_mode::DevDragMode
    drag_start_x::Float32
    drag_start_y::Float32
    drag_orig_x::Float32
    drag_orig_y::Float32
    drag_orig_w::Float32
    drag_orig_h::Float32
    guide_x::Float32
    guide_y::Float32
end

function DesignScene(name::String = "untitled"; grid_px::Float32 = 16.0f0)
    root = DesignNode(Int32(1), Int32(0), Int32(1), DW_VSTACK;
                      w = 600.0f0, h = 400.0f0, weight = 1.0f0, gap = 8.0f0,
                      padding = Edges(12.0f0), name_idx = Int32(1), label_idx = Int32(1))
    return DesignScene(
        name, "dark", grid_px, true, false,
        [root], ["root"], ["Root"],
        Int32(2), Int32(1), UInt64(1), UInt64(0),
        DesignRenderOp[], [Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)],
        DesignRuntimePool(),
        DesignSnapshot[], DesignSnapshot[],
        DEV_DRAG_NONE, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, -1.0f0, -1.0f0
    )
end

"""
    design_find_node(scene::DesignScene, id::Int32) -> Int32

Return the 1-based index of node `id` in `scene.nodes`, or `Int32(0)` (`0 B` allocation).
"""
function design_find_node(scene::DesignScene, id::Int32)::Int32
    @inbounds for i in 1:length(scene.nodes)
        scene.nodes[i].id == id && return Int32(i)
    end
    return Int32(0)
end

function _design_push_undo!(scene::DesignScene)::Nothing
    push!(scene.undo_stack, DesignSnapshot(copy(scene.nodes), copy(scene.names), copy(scene.labels), scene.next_id, scene.selected_id))
    length(scene.undo_stack) > 40 && popfirst!(scene.undo_stack)
    empty!(scene.redo_stack)
    return nothing
end

function _design_restore!(scene::DesignScene, snap::DesignSnapshot)::Nothing
    scene.nodes = copy(snap.nodes)
    scene.names = copy(snap.names)
    scene.labels = copy(snap.labels)
    scene.next_id = snap.next_id
    scene.selected_id = snap.selected_id
    scene.revision += UInt64(1)
    return nothing
end

"""
    design_undo!(scene::DesignScene) -> Bool

Restore the previous undo snapshot in `scene`, returning `true` if undone.
"""
function design_undo!(scene::DesignScene)::Bool
    isempty(scene.undo_stack) && return false
    push!(scene.redo_stack, DesignSnapshot(copy(scene.nodes), copy(scene.names), copy(scene.labels), scene.next_id, scene.selected_id))
    _design_restore!(scene, pop!(scene.undo_stack))
    return true
end

"""
    design_redo!(scene::DesignScene) -> Bool

Re-apply the next redo snapshot in `scene`, returning `true` if redone.
"""
function design_redo!(scene::DesignScene)::Bool
    isempty(scene.redo_stack) && return false
    push!(scene.undo_stack, DesignSnapshot(copy(scene.nodes), copy(scene.names), copy(scene.labels), scene.next_id, scene.selected_id))
    _design_restore!(scene, pop!(scene.redo_stack))
    return true
end

function _design_next_order(scene::DesignScene, parent_id::Int32)::Int32
    mx = Int32(0)
    @inbounds for nd in scene.nodes
        nd.parent_id == parent_id && nd.order > mx && (mx = nd.order)
    end
    return mx + Int32(1)
end

"""
    design_add_node!(scene::DesignScene, parent_id::Int32, kind::DesignWidgetKind, name::String, label::String; ...) -> Int32

Add a new [`DesignNode`](@ref) of `kind` under `parent_id` in `scene` (pushing an undo snapshot)
and return its assigned node ID.
"""
function design_add_node!(scene::DesignScene, parent_id::Int32, kind::DesignWidgetKind, name::String, label::String;
                          place::PlacementMode = PLACE_FLOW,
                          rel_x::Float32 = 16.0f0, rel_y::Float32 = 16.0f0,
                          w::Float32 = 180.0f0, h::Float32 = 34.0f0,
                          weight::Float32 = 0.0f0, gap::Float32 = 8.0f0,
                          padding::Edges = Edges(8.0f0),
                          min_val::Float32 = 0.0f0, max_val::Float32 = 1.0f0, default_val::Float32 = 0.5f0,
                          cols::Int32 = Int32(2))::Int32
    design_find_node(scene, parent_id) > Int32(0) || return Int32(0)
    _design_push_undo!(scene)
    nid = scene.next_id
    scene.next_id += Int32(1)
    push!(scene.names, name)
    push!(scene.labels, label)
    nidx = Int32(length(scene.names))
    lidx = Int32(length(scene.labels))
    slot = Int32(mod1(Int(nid), 32))
    ord = _design_next_order(scene, parent_id)
    nd = DesignNode(nid, parent_id, ord, kind; place = place, rel_x = rel_x, rel_y = rel_y,
                    w = w, h = h, weight = weight, gap = gap, padding = padding,
                    min_val = min_val, max_val = max_val, default_val = default_val,
                    cols = cols, state_slot = slot, name_idx = nidx, label_idx = lidx)
    push!(scene.nodes, nd)
    push!(scene.node_rects, Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0))
    scene.selected_id = nid
    scene.revision += UInt64(1)
    return nid
end

"""
    design_move_node!(scene::DesignScene, id::Int32, rel_x::Float32, rel_y::Float32, w::Float32, h::Float32) -> Bool

Update the freeform position `(rel_x, rel_y)` and size `(w, h)` of node `id` in `scene`.
"""
function design_move_node!(scene::DesignScene, id::Int32, rel_x::Float32, rel_y::Float32, w::Float32, h::Float32)::Bool
    idx = design_find_node(scene, id)
    idx <= Int32(0) && return false
    nd = @inbounds scene.nodes[idx]
    @inbounds scene.nodes[idx] = DesignNode(
        nd.id, nd.parent_id, nd.order, nd.kind, nd.place, nd.align,
        rel_x, rel_y, max(w, 12.0f0), max(h, 12.0f0), nd.weight, nd.gap, nd.padding,
        nd.min_val, nd.max_val, nd.default_val, nd.cols, nd.state_slot, nd.name_idx, nd.label_idx
    )
    scene.revision += UInt64(1)
    return true
end

function _design_is_descendant(scene::DesignScene, cand_parent::Int32, node_id::Int32)::Bool
    cur = cand_parent
    steps = 0
    while cur > Int32(0) && steps <= length(scene.nodes)
        cur == node_id && return true
        idx = design_find_node(scene, cur)
        idx <= Int32(0) && break
        cur = @inbounds scene.nodes[idx].parent_id
        steps += 1
    end
    return false
end

"""
    design_reparent_node!(scene::DesignScene, id::Int32, new_parent_id::Int32) -> Bool

Move node `id` under container `new_parent_id` in `scene` (rejecting cycles), returning `true` on success.
"""
function design_reparent_node!(scene::DesignScene, id::Int32, new_parent_id::Int32)::Bool
    id <= Int32(1) && return false
    idx = design_find_node(scene, id)
    pidx = design_find_node(scene, new_parent_id)
    (idx <= Int32(0) || pidx <= Int32(0)) && return false
    _design_is_descendant(scene, new_parent_id, id) && return false
    _design_push_undo!(scene)
    nd = @inbounds scene.nodes[idx]
    pnd = @inbounds scene.nodes[pidx]
    pl = pnd.kind == DW_FREE_CANVAS ? PLACE_FREE : PLACE_FLOW
    ord = _design_next_order(scene, new_parent_id)
    @inbounds scene.nodes[idx] = DesignNode(
        nd.id, new_parent_id, ord, nd.kind, pl, nd.align,
        nd.rel_x, nd.rel_y, nd.w, nd.h, nd.weight, nd.gap, nd.padding,
        nd.min_val, nd.max_val, nd.default_val, nd.cols, nd.state_slot, nd.name_idx, nd.label_idx
    )
    scene.revision += UInt64(1)
    return true
end

"""
    design_delete_node!(scene::DesignScene, id::Int32) -> Bool

Delete node `id` and its descendants from `scene`, returning `true` if removed.
"""
function design_delete_node!(scene::DesignScene, id::Int32)::Bool
    id <= Int32(1) && return false
    design_find_node(scene, id) <= Int32(0) && return false
    _design_push_undo!(scene)
    kept = DesignNode[]
    @inbounds for nd in scene.nodes
        (nd.id == id || _design_is_descendant(scene, nd.parent_id, id)) && continue
        push!(kept, nd)
    end
    scene.nodes = kept
    resize!(scene.node_rects, length(kept))
    scene.selected_id == id && (scene.selected_id = Int32(1))
    scene.revision += UInt64(1)
    return true
end

# ---------------------------------------------------------------------------
# Precomputed Flat Render-Ops (0 B/frame in Play Mode)
# ---------------------------------------------------------------------------

function _design_append_ops!(scene::DesignScene, parent_id::Int32, depth::Int)::Nothing
    depth > 64 && return nothing
    n = length(scene.nodes)
    # Emit children sorted by `order` without allocating per-frame (runs only on revision change)
    idxs = Int32[]
    @inbounds for i in 1:n
        scene.nodes[i].parent_id == parent_id && push!(idxs, Int32(i))
    end
    sort!(idxs; by = i -> (@inbounds scene.nodes[i].order))
    for i in idxs
        nd = @inbounds scene.nodes[i]
        push!(scene.render_ops, DesignRenderOp(i, UInt8(0)))
        if design_is_container(nd.kind)
            _design_append_ops!(scene, nd.id, depth + 1)
            push!(scene.render_ops, DesignRenderOp(i, UInt8(1)))
        end
        nd.place == PLACE_FREE && push!(scene.render_ops, DesignRenderOp(i, UInt8(2)))
    end
    return nothing
end

function _design_sync_ops!(scene::DesignScene)::Nothing
    scene.ops_revision == scene.revision && return nothing
    empty!(scene.render_ops)
    if length(scene.node_rects) != length(scene.nodes)
        resize!(scene.node_rects, length(scene.nodes))
    end
    _design_append_ops!(scene, Int32(0), 0)
    scene.ops_revision = scene.revision
    return nothing
end

# ---------------------------------------------------------------------------
# Widget-Family Decomposed Emitters (CC <= 12, 0 B/frame)
# ---------------------------------------------------------------------------

function _design_emit_container_open!(ui::UIContext, nd::DesignNode, lbl::String, sid::WidgetID)::Nothing
    if nd.kind == DW_VSTACK
        begin_vstack!(ui; id = sid, gap = nd.gap, padding = nd.padding, align = nd.align, weight = nd.weight)
    elseif nd.kind == DW_HSTACK
        begin_hstack!(ui; id = sid, gap = nd.gap, padding = nd.padding, align = nd.align, weight = nd.weight)
    elseif nd.kind == DW_PANEL
        begin_panel!(ui, lbl; id = sid, gap = nd.gap, padding = nd.padding, weight = nd.weight, width = nd.w, height = nd.h)
    elseif nd.kind == DW_GRID
        begin_grid!(ui, Int(nd.cols); id = sid, gap = nd.gap, padding = nd.padding, weight = nd.weight, width = nd.w, height = nd.h)
    else
        begin_free_canvas!(ui; id = sid, padding = nd.padding, width = nd.w, height = nd.h, weight = nd.weight)
    end
    return nothing
end

function _design_emit_basic!(ui::UIContext, nd::DesignNode, lbl::String, sid::WidgetID)::Nothing
    if nd.kind == DW_LABEL
        ui_label!(ui, lbl; size_px = 14.0f0, color = ui.theme.text)
    elseif nd.kind == DW_BUTTON
        ui_button!(ui, sid, lbl; min_w = nd.w, height = nd.h, weight = nd.weight)
    elseif nd.kind == DW_SPACER
        ui_spacer!(ui; weight = max(nd.weight, 1.0f0), min_px = nd.w)
    elseif nd.kind == DW_PROGRESS
        ui_progress!(ui, nd.default_val; width = nd.w, height = min(nd.h, 24.0f0), weight = nd.weight)
    else
        ui_metric!(ui, lbl, nd.default_val; size_px = 14.0f0, value_color = ui.theme.accent_hover)
    end
    return nothing
end

function _design_emit_controls!(ui::UIContext, pool::DesignRuntimePool, nd::DesignNode, lbl::String, sid::WidgetID)::Nothing
    s = clamp(Int(nd.state_slot), 1, 32)
    if nd.kind == DW_CHECKBOX
        @inbounds pool.bools[s] = ui_checkbox!(ui, sid, lbl, pool.bools[s]; height = nd.h)
    elseif nd.kind == DW_TOGGLE
        @inbounds pool.bools[s] = ui_toggle!(ui, sid, lbl, pool.bools[s]; height = nd.h)
    elseif nd.kind == DW_SLIDER
        @inbounds pool.floats[s] = ui_slider!(ui, sid, lbl, pool.floats[s], nd.min_val, nd.max_val; width = nd.w)
    elseif nd.kind == DW_TEXT_INPUT
        ts = clamp(s, 1, length(pool.text_bufs))
        ui_text_input!(ui, sid, (@inbounds pool.text_bufs[ts]); width = nd.w, height = nd.h, weight = nd.weight)
    elseif nd.kind == DW_SPINBOX
        ss = clamp(s, 1, length(pool.spin_bufs))
        sb = @inbounds pool.spin_bufs[ss]
        nv, _ = ui_spinbox!(ui, sid, sb, sb.last_val, Float64(nd.min_val), Float64(nd.max_val); width = nd.w, height = nd.h)
        sb.last_val = nv
    else
        ds = clamp(s, 1, length(pool.dd_sel))
        @inbounds pool.dd_sel[ds] = ui_dropdown!(ui, sid, pool.dd_sel[ds], pool.dd_opts; width = nd.w, height = nd.h)
    end
    return nothing
end

function _design_emit_instruments!(ui::UIContext, pool::DesignRuntimePool, nd::DesignNode, lbl::String, sid::WidgetID)::Nothing
    if nd.kind == DW_LED
        ui_led!(ui, lbl, STATUS_OK)
    elseif nd.kind == DW_GAUGE
        s = clamp(Int(nd.state_slot), 1, 32)
        ui_gauge!(ui, sid, Float64(pool.floats[s]) * 100.0, pool.gauge_cfg; width = nd.w, height = nd.h, weight = nd.weight)
    else
        ps = clamp(Int(nd.state_slot), 1, length(pool.plot_states))
        ui_plot!(ui, sid, (@inbounds pool.plot_states[ps]), pool.plot_series, pool.plot_cfg;
                 width = nd.w, height = nd.h, weight = nd.weight)
    end
    return nothing
end

function _design_emit_leaf!(ui::UIContext, pool::DesignRuntimePool, nd::DesignNode, lbl::String, sid::WidgetID)::Nothing
    k = nd.kind
    if k <= DW_METRIC
        _design_emit_basic!(ui, nd, lbl, sid)
    elseif k <= DW_DROPDOWN
        _design_emit_controls!(ui, pool, nd, lbl, sid)
    else
        _design_emit_instruments!(ui, pool, nd, lbl, sid)
    end
    return nothing
end

"""
    render_design_scene!(ui::UIContext, scene::DesignScene; play_mode = scene.play_mode)

Emit `scene` into `ui` (`0 B/frame` in Play Mode).
"""
function render_design_scene!(ui::UIContext, scene::DesignScene; play_mode::Bool = scene.play_mode)::Nothing
    _design_sync_ops!(scene)
    ops = scene.render_ops
    nodes = scene.nodes
    @inbounds for k in 1:length(ops)
        op = ops[k]
        nd = nodes[op.node_idx]
        if op.op == UInt8(0)
            sid = widget_id(Int32(nd.id))
            lbl = scene.labels[nd.label_idx]
            if nd.place == PLACE_FREE
                begin_free_item!(ui, nd.rel_x, nd.rel_y, nd.w, nd.h; id = widget_id(Int32(nd.id + Int32(100_000))))
            end
            if design_is_container(nd.kind)
                _design_emit_container_open!(ui, nd, lbl, sid)
            else
                _design_emit_leaf!(ui, scene.pool, nd, lbl, sid)
            end
        else
            end_container!(ui)
        end
    end
    return nothing
end

function _design_sync_rects!(ui::UIContext, scene::DesignScene)::Nothing
    @inbounds for i in 1:length(scene.nodes)
        nd = scene.nodes[i]
        sid = _scoped_id(ui, widget_id(Int32(nd.id)))
        r = widget_rect(ui, sid)
        if nd.place == PLACE_FREE && r.w <= 0.0f0
            r = widget_rect(ui, _scoped_id(ui, widget_id(Int32(nd.id + Int32(100_000)))))
        end
        scene.node_rects[i] = r
    end
    return nothing
end

function _design_pick_at(scene::DesignScene, mp::Vec2)::Int32
    @inbounds for i in length(scene.nodes):-1:1
        r = scene.node_rects[i]
        (r.w > 0.0f0 && r.h > 0.0f0 && hit_test(r, mp)) && return scene.nodes[i].id
    end
    return Int32(0)
end

function _design_begin_edit_drag!(scene::DesignScene, sidx::Int32, mp::Vec2)::Bool
    sidx <= Int32(0) && return false
    dm = _dev_hit_handle((@inbounds scene.node_rects[sidx]), mp)
    dm == DEV_DRAG_NONE && return false
    nd = @inbounds scene.nodes[sidx]
    scene.drag_mode = dm
    scene.drag_start_x = mp.x; scene.drag_start_y = mp.y
    scene.drag_orig_x = nd.rel_x; scene.drag_orig_y = nd.rel_y
    scene.drag_orig_w = nd.w; scene.drag_orig_h = nd.h
    return true
end

function _design_step_edit_drag!(scene::DesignScene, mp::Vec2)::Nothing
    ddx = mp.x - scene.drag_start_x
    ddy = mp.y - scene.drag_start_y
    nx = _dev_snap(scene.drag_orig_x + ddx, scene.grid_px, scene.snap_grid)
    ny = _dev_snap(scene.drag_orig_y + ddy, scene.grid_px, scene.snap_grid)
    nw = scene.drag_mode == DEV_DRAG_MOVE ? scene.drag_orig_w : max(24.0f0, _dev_snap(scene.drag_orig_w + ddx, scene.grid_px, scene.snap_grid))
    nh = scene.drag_mode == DEV_DRAG_MOVE ? scene.drag_orig_h : max(20.0f0, _dev_snap(scene.drag_orig_h + ddy, scene.grid_px, scene.snap_grid))
    design_move_node!(scene, scene.selected_id, nx, ny, nw, nh)
    return nothing
end

function _design_update_edit!(ui::UIContext, scene::DesignScene, canvas_r::Rect)::Nothing
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    in_cvs = canvas_r.w > 0.0f0 && hit_test(canvas_r, mp)
    sidx = design_find_node(scene, scene.selected_id)
    if in_cvs && sidx > Int32(0)
        hov_dm = _dev_hit_handle((@inbounds scene.node_rects[sidx]), mp)
        if hov_dm == DEV_DRAG_MOVE
            ui_set_cursor!(ui, CURSOR_HAND)
        elseif hov_dm != DEV_DRAG_NONE
            ui_set_cursor!(ui, CURSOR_NWSE)
        end
    end
    if in_cvs && ui.input.mouse_clicked
        _design_begin_edit_drag!(scene, sidx, mp) && return nothing
        picked = _design_pick_at(scene, mp)
        picked > Int32(0) && (scene.selected_id = picked)
    elseif scene.drag_mode != DEV_DRAG_NONE && ui.input.mouse_down && sidx > Int32(0)
        ui_set_cursor!(ui, scene.drag_mode == DEV_DRAG_MOVE ? CURSOR_HAND : CURSOR_NWSE)
        _design_step_edit_drag!(scene, mp)
    elseif !ui.input.mouse_down
        scene.drag_mode = DEV_DRAG_NONE
    end
    return nothing
end

"""
    ui_design_canvas!(ui::UIContext, list::DrawList, id::WidgetID, scene::DesignScene; width = 420.0f0, height = 320.0f0, weight = 1.0f0) -> Nothing

Render an interactive [`DesignScene`](@ref) canvas (Edit Mode selection/drag/grid or Play Mode live UI).
Returns `nothing`. The selected id stays on `scene.selected_id`.
"""
function ui_design_canvas!(ui::UIContext, list::DrawList, id::WidgetID, scene::DesignScene;
                           width::Float32 = 420.0f0, height::Float32 = 320.0f0, weight::Float32 = 1.0f0)::Nothing
    push_id!(ui, "design_cvs")
    sid = _scoped_id(ui, id)
    prev = widget_rect(ui, sid)
    _design_sync_rects!(ui, scene)
    !scene.play_mode && _design_update_edit!(ui, scene, prev)

    begin_panel!(ui, scene.play_mode ? "Design Preview (Play)" : "Design Canvas (Edit)";
                 id = id, width = width, height = height, weight = weight, padding = Edges(8.0f0), gap = 6.0f0)
    render_design_scene!(ui, scene; play_mode = scene.play_mode)
    end_container!(ui)
    pop_id!(ui)

    if !scene.play_mode && prev.w > 0.0f0
        sidx = design_find_node(scene, scene.selected_id)
        if sidx > Int32(0)
            sr = @inbounds scene.node_rects[sidx]
            if sr.w > 0.0f0 && sr.h > 0.0f0
                draw!(list, sr, Stroke(rgba(250, 204, 21, 230), 2.0f0))
                hs = 6.0f0
                draw!(list, Rect(sr.x + sr.w - hs * 0.5f0, sr.y + sr.h - hs * 0.5f0, hs, hs), Fill(rgba(250, 204, 21, 255)))
            end
        end
    end
    return nothing
end

"""
    dev_slot!(ui::UIContext, slot_name::String, scene::Union{Nothing, DesignScene})

Render a live-replaceable [`DesignScene`](@ref) inside a named application slot `slot_name` (`0 B/frame` when `nothing`).
"""
function dev_slot!(ui::UIContext, slot_name::String, scene::Union{Nothing, DesignScene})::Nothing
    scene === nothing && return nothing
    (!ui.dev.enabled && length(scene.nodes) <= 1) && return nothing
    push_id!(ui, slot_name)
    render_design_scene!(ui, scene; play_mode = true)
    pop_id!(ui)
    return nothing
end
