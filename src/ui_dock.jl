# Pure-Core Binary Split-Tree DockSpace (`M8-S2` & `M8-S3`).
# Zero I/O, zero ccall, zero Framebuffer — 0 B/frame steady state & --trim=safe.

@enum DockZone::UInt8 begin
    DOCK_NONE   = 0x00
    DOCK_CENTER = 0x01
    DOCK_LEFT   = 0x02
    DOCK_RIGHT  = 0x03
    DOCK_TOP    = 0x04
    DOCK_BOTTOM = 0x05
end
"""
    DockZone
    DOCK_NONE
    DOCK_CENTER
    DOCK_LEFT
    DOCK_RIGHT
    DOCK_TOP
    DOCK_BOTTOM

Drop-target compass zone (`UInt8` enum) used when dragging panes in [`DockSpace`](@ref).
"""
DockZone, DOCK_NONE, DOCK_CENTER, DOCK_LEFT, DOCK_RIGHT, DOCK_TOP, DOCK_BOTTOM

@enum DockNodeKind::UInt8 begin
    DOCK_NODE_EMPTY   = 0x00
    DOCK_NODE_LEAF    = 0x01
    DOCK_NODE_SPLIT_H = 0x02
    DOCK_NODE_SPLIT_V = 0x03
end
"""
    DockNodeKind
    DOCK_NODE_EMPTY
    DOCK_NODE_LEAF
    DOCK_NODE_SPLIT_H
    DOCK_NODE_SPLIT_V

Node type (`UInt8` enum) in a [`DockSpace`](@ref) binary split tree.
"""
DockNodeKind, DOCK_NODE_EMPTY, DOCK_NODE_LEAF, DOCK_NODE_SPLIT_H, DOCK_NODE_SPLIT_V

"""
    DockNode

Concrete `isbits` node in a [`DockSpace`](@ref) binary split tree.
"""
struct DockNode
    kind::DockNodeKind
    parent::Int32
    first_child::Int32
    second_child::Int32
    ratio::Float32
    active_tab::Int32
    rect::Rect
    content_rect::Rect
end

@inline function _empty_dock_node()::DockNode
    z = Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    return DockNode(DOCK_NODE_EMPTY, Int32(0), Int32(0), Int32(0), 0.5f0, Int32(1), z, z)
end

@inline function _with_dock_node(n::DockNode;
                                 kind::DockNodeKind = n.kind,
                                 parent::Int32 = n.parent,
                                 first_child::Int32 = n.first_child,
                                 second_child::Int32 = n.second_child,
                                 ratio::Float32 = n.ratio,
                                 active_tab::Int32 = n.active_tab,
                                 rect::Rect = n.rect,
                                 content_rect::Rect = n.content_rect)::DockNode
    return DockNode(kind, parent, first_child, second_child, ratio, active_tab, rect, content_rect)
end

"""
    DockPane

Descriptor for a dockable pane registered in [`DockSpace`](@ref).
"""
struct DockPane
    id::WidgetID
    node_idx::Int32
    order::Int32
    open::Bool
    floating::Bool
    closeable::Bool
    popout_enabled::Bool
end

@inline function _empty_dock_pane()::DockPane
    return DockPane(WIDGET_ID_NONE, Int32(0), Int32(0), false, false, true, true)
end

"""
    DockSpace(; node_cap = 32, pane_cap = 32)

Binary split-tree docking manager supporting tabbed leaves, draggable splitters,
drag-to-dock compass zones, pane close/reopen/popout, and INI layout serialization.

# Stable fields

`bounds` is the supported read. Add panes with `dock_add_pane!` and close the widget with `end_dock_space!` or the dock closers.

# Do not read or construct positionally

The node and pane vectors and the drag fields are dock encoding. Do not build a `DockSpace` by field position. New state belongs in an internal side table, not a new field.
"""
mutable struct DockSpace
    nodes::Vector{DockNode}
    node_count::Int32
    root_idx::Int32
    panes::Vector{DockPane}
    pane_titles::Vector{String}
    pane_count::Int32
    dragging_split::Int32
    dragging_pane::Int32
    drag_start_x::Float32
    drag_start_y::Float32
    drag_active::Bool
    hover_node::Int32
    hover_zone::DockZone
    popout_req_id::WidgetID
    redock_req_id::WidgetID
    tab_bar_h::Float32
    split_bar_px::Float32
    bounds::Rect
    leaf_pane_buf::Vector{Int32}
end

function DockSpace(; node_cap::Int = 32, pane_cap::Int = 32)
    nodes = [_empty_dock_node() for _ in 1:node_cap]
    nodes[1] = _with_dock_node(nodes[1]; kind = DOCK_NODE_LEAF, active_tab = Int32(1))
    panes = [_empty_dock_pane() for _ in 1:pane_cap]
    titles = fill("", pane_cap)
    return DockSpace(
        nodes, Int32(1), Int32(1),
        panes, titles, Int32(0),
        Int32(0), Int32(0), 0.0f0, 0.0f0, false,
        Int32(0), DOCK_NONE, WIDGET_ID_NONE, WIDGET_ID_NONE,
        28.0f0, 6.0f0, Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0),
        zeros(Int32, pane_cap)
    )
end

function _dock_alloc_node!(ds::DockSpace, n::DockNode)::Int32
    @inbounds for i in 1:Int(ds.node_count)
        if ds.nodes[i].kind == DOCK_NODE_EMPTY
            ds.nodes[i] = n
            return Int32(i)
        end
    end
    idx = Int(ds.node_count) + 1
    if idx > length(ds.nodes)
        old_n = length(ds.nodes)
        resize!(ds.nodes, max(idx, old_n * 2))
        @inbounds for j in (old_n + 1):length(ds.nodes)
            ds.nodes[j] = _empty_dock_node()
        end
    end
    @inbounds ds.nodes[idx] = n
    ds.node_count = Int32(idx)
    return Int32(idx)
end

"""
    dock_find_pane(ds::DockSpace, id::WidgetID) -> Int32

Return the 1-based pane index in `ds` for `id`, or `Int32(0)` if not found (`0 B` allocation).
"""
function dock_find_pane(ds::DockSpace, id::WidgetID)::Int32
    @inbounds for i in 1:Int(ds.pane_count)
        if ds.panes[i].id == id
            return Int32(i)
        end
    end
    return Int32(0)
end

function _dock_leaf_panes!(ds::DockSpace, node_idx::Int32)::Int
    cnt = 0
    cap = length(ds.leaf_pane_buf)
    @inbounds for i in 1:Int(ds.pane_count)
        p = ds.panes[i]
        if p.node_idx == node_idx && p.open && !p.floating
            if cnt < cap
                cnt += 1
                ds.leaf_pane_buf[cnt] = Int32(i)
            end
        end
    end
    # Insertion sort by order (small N, 0 allocs)
    @inbounds for i in 2:cnt
        k = ds.leaf_pane_buf[i]
        ko = ds.panes[k].order
        j = i - 1
        while j >= 1 && ds.panes[ds.leaf_pane_buf[j]].order > ko
            ds.leaf_pane_buf[j + 1] = ds.leaf_pane_buf[j]
            j -= 1
        end
        ds.leaf_pane_buf[j + 1] = k
    end
    return cnt
end

function _dock_next_order(ds::DockSpace, node_idx::Int32)::Int32
    mx = Int32(0)
    @inbounds for i in 1:Int(ds.pane_count)
        p = ds.panes[i]
        if p.node_idx == node_idx && p.order > mx
            mx = p.order
        end
    end
    return mx + Int32(1)
end

function _dock_first_active_leaf(ds::DockSpace)::Int32
    @inbounds for i in 1:Int(ds.node_count)
        if ds.nodes[i].kind == DOCK_NODE_LEAF
            return Int32(i)
        end
    end
    return Int32(0)
end

"""
    dock_split_node!(ds::DockSpace, target_node::Int32, pane_idx::Int32, zone::DockZone; ratio = 0.5f0) -> Int32

Split `target_node` along `zone` to place `pane_idx` in a new leaf, returning the new leaf index.
"""
function dock_split_node!(ds::DockSpace, target_node::Int32, pane_idx::Int32,
                          zone::DockZone, ratio::Float32 = 0.5f0)::Int32
    (target_node < Int32(1) || target_node > ds.node_count) && return Int32(0)
    tn = @inbounds ds.nodes[target_node]
    tn.kind != DOCK_NODE_LEAF && return Int32(0)
    (zone == DOCK_NONE || zone == DOCK_CENTER) && return target_node

    r = clamp(ratio, 0.15f0, 0.85f0)
    is_h = (zone == DOCK_LEFT || zone == DOCK_RIGHT)
    new_first = (zone == DOCK_LEFT || zone == DOCK_TOP)
    skind = is_h ? DOCK_NODE_SPLIT_H : DOCK_NODE_SPLIT_V

    old_par = tn.parent
    new_leaf = _dock_alloc_node!(ds, _with_dock_node(_empty_dock_node(); kind = DOCK_NODE_LEAF, active_tab = Int32(1)))
    split_idx = _dock_alloc_node!(ds, _with_dock_node(_empty_dock_node(); kind = skind, parent = old_par, ratio = r))

    c1 = new_first ? new_leaf : target_node
    c2 = new_first ? target_node : new_leaf
    @inbounds ds.nodes[split_idx] = _with_dock_node(
        ds.nodes[split_idx]; kind = skind, parent = old_par,
        first_child = c1, second_child = c2, ratio = r, active_tab = Int32(1)
    )
    @inbounds ds.nodes[target_node] = _with_dock_node(tn; parent = split_idx)
    @inbounds ds.nodes[new_leaf] = _with_dock_node(
        ds.nodes[new_leaf]; kind = DOCK_NODE_LEAF, parent = split_idx, active_tab = Int32(1)
    )

    if old_par <= Int32(0)
        ds.root_idx = split_idx
    else
        pn = @inbounds ds.nodes[old_par]
        if pn.first_child == target_node
            @inbounds ds.nodes[old_par] = _with_dock_node(pn; first_child = split_idx)
        else
            @inbounds ds.nodes[old_par] = _with_dock_node(pn; second_child = split_idx)
        end
    end

    if pane_idx >= Int32(1) && pane_idx <= ds.pane_count
        p = @inbounds ds.panes[pane_idx]
        @inbounds ds.panes[pane_idx] = DockPane(p.id, new_leaf, Int32(1), p.open, false, p.closeable, p.popout_enabled)
    end
    return new_leaf
end

"""
    dock_add_pane!(ds::DockSpace, id::WidgetID, title::String; zone = DOCK_CENTER, target_id = WIDGET_ID_NONE, ratio = 0.5f0, closable = true) -> Int32

Register a new pane `(id, title)` in `ds` at `zone` relative to `target_id` (or root),
returning its 1-based pane index.
"""
function dock_add_pane!(ds::DockSpace, id::WidgetID, title::String;
                        target_node::Int32 = Int32(0),
                        zone::DockZone = DOCK_CENTER,
                        ratio::Float32 = 0.5f0,
                        closeable::Bool = true,
                        popout::Bool = true)::Int32
    existing = dock_find_pane(ds, id)
    existing > Int32(0) && return existing

    idx = Int(ds.pane_count) + 1
    if idx > length(ds.panes)
        old_n = length(ds.panes)
        resize!(ds.panes, max(idx, old_n * 2))
        resize!(ds.pane_titles, max(idx, old_n * 2))
        resize!(ds.leaf_pane_buf, max(idx, old_n * 2))
        @inbounds for j in (old_n + 1):length(ds.panes)
            ds.panes[j] = _empty_dock_pane()
            ds.pane_titles[j] = ""
        end
    end
    ds.pane_count = Int32(idx)
    @inbounds ds.pane_titles[idx] = title

    tgt = target_node > Int32(0) ? target_node : ds.root_idx
    if ds.root_idx <= Int32(0) || (@inbounds ds.nodes[ds.root_idx].kind == DOCK_NODE_EMPTY)
        ds.root_idx = _dock_alloc_node!(ds, _with_dock_node(_empty_dock_node(); kind = DOCK_NODE_LEAF, active_tab = Int32(1)))
        tgt = ds.root_idx
    end

    # If target leaf currently has no visible panes, place directly in it
    cur_cnt = (@inbounds ds.nodes[tgt].kind == DOCK_NODE_LEAF) ? _dock_leaf_panes!(ds, tgt) : 0
    if cur_cnt == 0 || zone == DOCK_CENTER || zone == DOCK_NONE
        ord = _dock_next_order(ds, tgt)
        @inbounds ds.panes[idx] = DockPane(id, tgt, ord, true, false, closeable, popout)
        return tgt
    else
        @inbounds ds.panes[idx] = DockPane(id, tgt, Int32(1), true, false, closeable, popout)
        return dock_split_node!(ds, tgt, Int32(idx), zone, ratio)
    end
end

function _dock_reparent_subtree!(ds::DockSpace, sub_idx::Int32, new_parent::Int32)::Nothing
    (sub_idx <= Int32(0) || sub_idx > ds.node_count) && return nothing
    n = @inbounds ds.nodes[sub_idx]
    @inbounds ds.nodes[sub_idx] = _with_dock_node(n; parent = new_parent)
    return nothing
end

"""
    dock_collapse_empty!(ds::DockSpace)

Collapse any empty leaf nodes and prune degenerate split parents in `ds`.
"""
function dock_collapse_empty!(ds::DockSpace)::Nothing
    changed = true
    while changed
        changed = false
        @inbounds for i in 1:Int(ds.node_count)
            n = ds.nodes[i]
            (n.kind != DOCK_NODE_SPLIT_H && n.kind != DOCK_NODE_SPLIT_V) && continue
            c1 = n.first_child
            c2 = n.second_child
            e1 = (c1 <= Int32(0)) || (ds.nodes[c1].kind == DOCK_NODE_LEAF && _dock_leaf_panes!(ds, c1) == 0)
            e2 = (c2 <= Int32(0)) || (ds.nodes[c2].kind == DOCK_NODE_LEAF && _dock_leaf_panes!(ds, c2) == 0)
            if e1 && e2
                ds.nodes[i] = _with_dock_node(_empty_dock_node(); kind = DOCK_NODE_LEAF, parent = n.parent)
                c1 > Int32(0) && (ds.nodes[c1] = _empty_dock_node())
                c2 > Int32(0) && (ds.nodes[c2] = _empty_dock_node())
                changed = true
                break
            elseif e1 || e2
                surv = e1 ? c2 : c1
                dead = e1 ? c1 : c2
                par = n.parent
                if par <= Int32(0)
                    ds.root_idx = surv
                    _dock_reparent_subtree!(ds, surv, Int32(0))
                else
                    pn = ds.nodes[par]
                    if pn.first_child == Int32(i)
                        ds.nodes[par] = _with_dock_node(pn; first_child = surv)
                    else
                        ds.nodes[par] = _with_dock_node(pn; second_child = surv)
                    end
                    _dock_reparent_subtree!(ds, surv, par)
                end
                ds.nodes[i] = _empty_dock_node()
                dead > Int32(0) && (ds.nodes[dead] = _empty_dock_node())
                changed = true
                break
            end
        end
    end
    return nothing
end

"""
    dock_move_pane!(ds::DockSpace, pane_idx::Int32, target_node::Int32, zone::DockZone; ratio = 0.5f0) -> Bool

Move `pane_idx` into `target_node` at `zone`, returning `true` on success.
"""
function dock_move_pane!(ds::DockSpace, pane_idx::Int32, target_node::Int32,
                         zone::DockZone; ratio::Float32 = 0.5f0)::Bool
    (pane_idx < Int32(1) || pane_idx > ds.pane_count) && return false
    (target_node < Int32(1) || target_node > ds.node_count) && return false
    (@inbounds ds.nodes[target_node].kind) != DOCK_NODE_LEAF && return false
    zone == DOCK_NONE && return false

    p = @inbounds ds.panes[pane_idx]
    if p.node_idx == target_node && zone == DOCK_CENTER
        return true
    end
    cnt_tgt = _dock_leaf_panes!(ds, target_node)
    if p.node_idx == target_node && cnt_tgt <= 1
        return false
    end

    if zone == DOCK_CENTER
        ord = _dock_next_order(ds, target_node)
        @inbounds ds.panes[pane_idx] = DockPane(p.id, target_node, ord, true, false, p.closeable, p.popout_enabled)
        new_cnt = _dock_leaf_panes!(ds, target_node)
        @inbounds ds.nodes[target_node] = _with_dock_node(ds.nodes[target_node]; active_tab = Int32(new_cnt))
    else
        @inbounds ds.panes[pane_idx] = DockPane(p.id, target_node, Int32(1), true, false, p.closeable, p.popout_enabled)
        dock_split_node!(ds, target_node, pane_idx, zone, ratio)
    end
    dock_collapse_empty!(ds)
    return true
end

"""
    dock_close_pane!(ds::DockSpace, pane_idx::Int32) -> Bool

Hide/close `pane_idx` and collapse empty leaves, returning `true` if closed.
"""
function dock_close_pane!(ds::DockSpace, pane_idx::Int32)::Bool
    (pane_idx < Int32(1) || pane_idx > ds.pane_count) && return false
    p = @inbounds ds.panes[pane_idx]
    p.closeable || return false
    @inbounds ds.panes[pane_idx] = DockPane(p.id, p.node_idx, p.order, false, false, p.closeable, p.popout_enabled)
    dock_collapse_empty!(ds)
    return true
end

"""
    dock_reopen_pane!(ds::DockSpace, pane_idx::Int32) -> Bool

Re-dock a previously closed or floating `pane_idx`, returning `true` if reopened.
"""
function dock_reopen_pane!(ds::DockSpace, pane_idx::Int32)::Bool
    (pane_idx < Int32(1) || pane_idx > ds.pane_count) && return false
    p = @inbounds ds.panes[pane_idx]
    tgt = p.node_idx
    if tgt <= Int32(0) || tgt > ds.node_count || (@inbounds ds.nodes[tgt].kind != DOCK_NODE_LEAF)
        tgt = _dock_first_active_leaf(ds)
        tgt <= Int32(0) && (tgt = ds.root_idx)
    end
    ord = _dock_next_order(ds, tgt)
    @inbounds ds.panes[pane_idx] = DockPane(p.id, tgt, ord, true, false, p.closeable, p.popout_enabled)
    cnt = _dock_leaf_panes!(ds, tgt)
    @inbounds ds.nodes[tgt] = _with_dock_node(ds.nodes[tgt]; active_tab = Int32(cnt))
    return true
end

"""
    dock_set_floating!(ds::DockSpace, pane_idx::Int32, floating::Bool) -> Bool

Mark `pane_idx` as floating (detached into a secondary OS window) or docked.
"""
function dock_set_floating!(ds::DockSpace, pane_idx::Int32, floating::Bool)::Bool
    (pane_idx < Int32(1) || pane_idx > ds.pane_count) && return false
    p = @inbounds ds.panes[pane_idx]
    if floating
        @inbounds ds.panes[pane_idx] = DockPane(p.id, p.node_idx, p.order, true, true, p.closeable, p.popout_enabled)
        dock_collapse_empty!(ds)
    else
        dock_reopen_pane!(ds, pane_idx)
    end
    return true
end

"""
    dock_popout_requested!(ds::DockSpace) -> WidgetID

Consume and return the [`WidgetID`](@ref) of a pane whose pop-out button was clicked,
or [`WIDGET_ID_NONE`](@ref).
"""
function dock_popout_requested!(ds::DockSpace)::WidgetID
    req = ds.popout_req_id
    ds.popout_req_id = WIDGET_ID_NONE
    return req
end

"""
    dock_pane_visible(ds::DockSpace, id::WidgetID) -> Bool

Return `true` if pane `id` is currently open, docked, and the active tab of its leaf (`0 B` allocation).
"""
function dock_pane_visible(ds::DockSpace, id::WidgetID)::Bool
    pi = dock_find_pane(ds, id)
    pi <= Int32(0) && return false
    p = @inbounds ds.panes[pi]
    (!p.open || p.floating) && return false
    (p.node_idx <= Int32(0) || p.node_idx > ds.node_count) && return false
    n = @inbounds ds.nodes[p.node_idx]
    n.kind != DOCK_NODE_LEAF && return false
    cnt = _dock_leaf_panes!(ds, p.node_idx)
    cnt <= 0 && return false
    act = clamp(Int(n.active_tab), 1, cnt)
    return @inbounds ds.leaf_pane_buf[act] == pi
end

"""
    dock_pane_rect(ds::DockSpace, id::WidgetID) -> Rect

Return the resolved content [`Rect`](@ref) for pane `id` (`0 B` allocation).
"""
function dock_pane_rect(ds::DockSpace, id::WidgetID)::Rect
    pi = dock_find_pane(ds, id)
    pi <= Int32(0) && return Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    p = @inbounds ds.panes[pi]
    (p.node_idx <= Int32(0) || p.node_idx > ds.node_count) && return Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    return @inbounds ds.nodes[p.node_idx].content_rect
end

function _dock_layout_node!(ds::DockSpace, idx::Int32, r::Rect, tbh::Float32 = ds.tab_bar_h)::Nothing
    (idx <= Int32(0) || idx > ds.node_count) && return nothing
    n = @inbounds ds.nodes[idx]
    if n.kind == DOCK_NODE_LEAF
        cr = Rect(r.x + 1.0f0, r.y + tbh + 1.0f0, max(r.w - 2.0f0, 0.0f0), max(r.h - tbh - 2.0f0, 0.0f0))
        cnt = _dock_leaf_panes!(ds, idx)
        act = cnt > 0 ? Int32(clamp(Int(n.active_tab), 1, cnt)) : Int32(1)
        @inbounds ds.nodes[idx] = _with_dock_node(n; rect = r, content_rect = cr, active_tab = act)
    elseif n.kind == DOCK_NODE_SPLIT_H
        bar = ds.split_bar_px
        avail = max(r.w - bar, 0.0f0)
        w1 = floor(avail * clamp(n.ratio, 0.15f0, 0.85f0))
        w2 = max(avail - w1, 0.0f0)
        @inbounds ds.nodes[idx] = _with_dock_node(n; rect = r, content_rect = r)
        _dock_layout_node!(ds, n.first_child, Rect(r.x, r.y, w1, r.h), tbh)
        _dock_layout_node!(ds, n.second_child, Rect(r.x + w1 + bar, r.y, w2, r.h), tbh)
    elseif n.kind == DOCK_NODE_SPLIT_V
        bar = ds.split_bar_px
        avail = max(r.h - bar, 0.0f0)
        h1 = floor(avail * clamp(n.ratio, 0.15f0, 0.85f0))
        h2 = max(avail - h1, 0.0f0)
        @inbounds ds.nodes[idx] = _with_dock_node(n; rect = r, content_rect = r)
        _dock_layout_node!(ds, n.first_child, Rect(r.x, r.y, r.w, h1), tbh)
        _dock_layout_node!(ds, n.second_child, Rect(r.x, r.y + h1 + bar, r.w, h2), tbh)
    end
    return nothing
end

"""
    dock_layout!(ds::DockSpace, bounds::Rect)

Compute leaf and content rectangles for all nodes in `ds` within `bounds` (`0 B` allocation).
"""
function dock_layout!(ds::DockSpace, bounds::Rect, tbh::Float32 = ds.tab_bar_h)::Nothing
    ds.bounds = bounds
    dock_collapse_empty!(ds)
    _dock_layout_node!(ds, ds.root_idx, bounds, tbh)
    return nothing
end

# ---------------------------------------------------------------------------
# Pure-Core DockSpace Interaction & Drag-to-Dock Compass
# ---------------------------------------------------------------------------

function _dock_split_bar_rect(ds::DockSpace, n::DockNode)::Rect
    r = n.rect
    bar = ds.split_bar_px
    if n.kind == DOCK_NODE_SPLIT_H
        w1 = floor(max(r.w - bar, 0.0f0) * clamp(n.ratio, 0.15f0, 0.85f0))
        return Rect(r.x + w1, r.y, bar, r.h)
    else
        h1 = floor(max(r.h - bar, 0.0f0) * clamp(n.ratio, 0.15f0, 0.85f0))
        return Rect(r.x, r.y + h1, r.w, bar)
    end
end

function _dock_handle_splits!(ds::DockSpace, mp::Vec2, clicked::Bool, down::Bool)::Bool
    if !down
        ds.dragging_split = Int32(0)
    end
    if ds.dragging_split > Int32(0) && down
        n = @inbounds ds.nodes[ds.dragging_split]
        r = n.rect
        bar = ds.split_bar_px
        if n.kind == DOCK_NODE_SPLIT_H
            avail = max(r.w - bar, 1.0f0)
            nr = clamp((mp.x - r.x) / avail, 0.15f0, 0.85f0)
            @inbounds ds.nodes[ds.dragging_split] = _with_dock_node(n; ratio = nr)
        elseif n.kind == DOCK_NODE_SPLIT_V
            avail = max(r.h - bar, 1.0f0)
            nr = clamp((mp.y - r.y) / avail, 0.15f0, 0.85f0)
            @inbounds ds.nodes[ds.dragging_split] = _with_dock_node(n; ratio = nr)
        end
        return true
    end
    clicked || return false
    @inbounds for i in 1:Int(ds.node_count)
        n = ds.nodes[i]
        (n.kind != DOCK_NODE_SPLIT_H && n.kind != DOCK_NODE_SPLIT_V) && continue
        if hit_test(_dock_split_bar_rect(ds, n), mp)
            ds.dragging_split = Int32(i)
            return true
        end
    end
    return false
end

function _dock_detect_zone(r::Rect, mp::Vec2)::DockZone
    hit_test(r, mp) || return DOCK_NONE
    ew = clamp(r.w * 0.24f0, 24.0f0, 90.0f0)
    eh = clamp(r.h * 0.24f0, 24.0f0, 90.0f0)
    mp.x < r.x + ew && return DOCK_LEFT
    mp.x > r.x + r.w - ew && return DOCK_RIGHT
    mp.y < r.y + eh && return DOCK_TOP
    mp.y > r.y + r.h - eh && return DOCK_BOTTOM
    return DOCK_CENTER
end

function _dock_zone_preview_rect(r::Rect, z::DockZone)::Rect
    z == DOCK_LEFT   && return Rect(r.x, r.y, r.w * 0.5f0, r.h)
    z == DOCK_RIGHT  && return Rect(r.x + r.w * 0.5f0, r.y, r.w * 0.5f0, r.h)
    z == DOCK_TOP    && return Rect(r.x, r.y, r.w, r.h * 0.5f0)
    z == DOCK_BOTTOM && return Rect(r.x, r.y + r.h * 0.5f0, r.w, r.h * 0.5f0)
    return r
end

function _dock_tab_rect(r::Rect, tbh::Float32, idx::Int, cnt::Int)::Rect
    act_w = max(r.w - 48.0f0, 40.0f0)
    tw = clamp(act_w / Float32(max(cnt, 1)), 56.0f0, 150.0f0)
    return Rect(r.x + 2.0f0 + Float32(idx - 1) * (tw + 2.0f0), r.y + 2.0f0, tw, tbh - 3.0f0)
end

function _dock_handle_leaf_click!(ds::DockSpace, node_idx::Int32, mp::Vec2, tbh::Float32 = ds.tab_bar_h)::Bool
    n = @inbounds ds.nodes[node_idx]
    r = n.rect
    bar_r = Rect(r.x, r.y, r.w, tbh)
    hit_test(bar_r, mp) || return false
    cnt = _dock_leaf_panes!(ds, node_idx)
    cnt <= 0 && return false

    act_idx = clamp(Int(n.active_tab), 1, cnt)
    act_pi = @inbounds ds.leaf_pane_buf[act_idx]
    act_p = @inbounds ds.panes[act_pi]

    # Close button (far right 20px) & Pop-out button (next left 20px)
    close_r = Rect(r.x + r.w - 22.0f0, r.y + 4.0f0, 18.0f0, tbh - 8.0f0)
    pop_r = Rect(r.x + r.w - 42.0f0, r.y + 4.0f0, 18.0f0, tbh - 8.0f0)
    if act_p.closeable && hit_test(close_r, mp)
        dock_close_pane!(ds, act_pi)
        return true
    elseif act_p.popout_enabled && hit_test(pop_r, mp)
        ds.popout_req_id = act_p.id
        return true
    end

    for ti in 1:cnt
        tr = _dock_tab_rect(r, tbh, ti, cnt)
        if hit_test(tr, mp)
            @inbounds ds.nodes[node_idx] = _with_dock_node(n; active_tab = Int32(ti))
            ds.dragging_pane = @inbounds ds.leaf_pane_buf[ti]
            ds.drag_start_x = mp.x
            ds.drag_start_y = mp.y
            ds.drag_active = false
            return true
        end
    end
    return false
end

function _dock_update_drag!(ds::DockSpace, mp::Vec2, down::Bool, tbh::Float32 = ds.tab_bar_h)::Nothing
    if ds.dragging_pane <= Int32(0)
        ds.drag_active = false
        ds.hover_node = Int32(0)
        ds.hover_zone = DOCK_NONE
        return nothing
    end
    if down
        if !ds.drag_active && (abs(mp.x - ds.drag_start_x) > 8.0f0 || abs(mp.y - ds.drag_start_y) > 8.0f0)
            ds.drag_active = true
        end
        if ds.drag_active
            ds.hover_node = Int32(0)
            ds.hover_zone = DOCK_NONE
            @inbounds for i in 1:Int(ds.node_count)
                n = ds.nodes[i]
                n.kind == DOCK_NODE_LEAF || continue
                z = _dock_detect_zone(n.rect, mp)
                if z != DOCK_NONE
                    ds.hover_node = Int32(i)
                    ds.hover_zone = z
                    break
                end
            end
        end
    else
        if ds.drag_active && ds.hover_node > Int32(0) && ds.hover_zone != DOCK_NONE
            dock_move_pane!(ds, ds.dragging_pane, ds.hover_node, ds.hover_zone)
            dock_layout!(ds, ds.bounds, tbh)
        end
        ds.dragging_pane = Int32(0)
        ds.drag_active = false
        ds.hover_node = Int32(0)
        ds.hover_zone = DOCK_NONE
    end
    return nothing
end

function _dock_update_interaction!(ui, ds::DockSpace, tbh::Float32 = ds.tab_bar_h)::Nothing
    ui.overlays.modal_active && return nothing
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    clicked = ui.input.mouse_clicked
    down = ui.input.mouse_down
    _dock_handle_splits!(ds, mp, clicked, down) && return nothing
    if clicked
        @inbounds for i in 1:Int(ds.node_count)
            ds.nodes[i].kind == DOCK_NODE_LEAF || continue
            _dock_handle_leaf_click!(ds, Int32(i), mp, tbh) && break
        end
    end
    _dock_update_drag!(ds, mp, down, tbh)
    return nothing
end

# ---------------------------------------------------------------------------
# DrawList Emission for DockSpace Chrome & Drop Compass
# ---------------------------------------------------------------------------

function _emit_dock_leaf!(list::DrawList, ds::DockSpace, node_idx::Int32,
                          atlas::SDFFontAtlas, theme::Theme, tbh::Float32 = ds.tab_bar_h)::Nothing
    n = @inbounds ds.nodes[node_idx]
    r = n.rect
    (r.w <= 4.0f0 || r.h <= 4.0f0) && return nothing

    draw!(list, r, Fill(theme.surface))
    draw!(list, Rect(r.x, r.y, r.w, tbh), Fill(theme.surface_alt))
    draw!(list, r, Stroke(theme.border, 1.0f0))
    draw!(list, Line(Vec2(r.x, r.y + tbh), Vec2(r.x + r.w, r.y + tbh)), Stroke(theme.border, 1.0f0))

    cnt = _dock_leaf_panes!(ds, node_idx)
    act_idx = cnt > 0 ? clamp(Int(n.active_tab), 1, cnt) : 0
    for ti in 1:cnt
        pi = @inbounds ds.leaf_pane_buf[ti]
        title = @inbounds ds.pane_titles[pi]
        tr = _dock_tab_rect(r, tbh, ti, cnt)
        is_act = (ti == act_idx)
        draw!(list, RoundedRect(tr.x, tr.y, tr.w, tr.h, 4.0f0), Fill(is_act ? theme.surface : theme.surface_alt))
        if is_act
            draw!(list, Rect(tr.x + 2.0f0, tr.y + tr.h - 2.0f0, max(tr.w - 4.0f0, 0.0f0), 2.0f0), Fill(theme.accent))
        end
        draw_sdf_text!(list, atlas, tr.x + 8.0f0, tr.y + (tbh - 18f0) * 0.5f0, title, 12.0f0, is_act ? theme.text : theme.text_muted)
    end

    if act_idx > 0
        act_pi = @inbounds ds.leaf_pane_buf[act_idx]
        act_p = @inbounds ds.panes[act_pi]
        if act_p.popout_enabled
            pr = Rect(r.x + r.w - 42.0f0, r.y + 5.0f0, 16.0f0, tbh - 10.0f0)
            draw!(list, RoundedRect(pr.x, pr.y, pr.w, pr.h, 3.0f0), Fill(theme.surface))
            draw_sdf_text!(list, atlas, pr.x + 4.0f0, pr.y + 1.0f0, "^", 12.0f0, theme.text_muted)
        end
        if act_p.closeable
            cr = Rect(r.x + r.w - 22.0f0, r.y + 5.0f0, 16.0f0, tbh - 10.0f0)
            draw!(list, RoundedRect(cr.x, cr.y, cr.w, cr.h, 3.0f0), Fill(theme.surface))
            draw_icon!(list, ICON_CLOSE, cr.x + 3.0f0, cr.y + 3.0f0, 10.0f0, theme.text_muted)
        end
    end
    return nothing
end

function _emit_dock_space!(list::DrawList, r::Rect, ds::DockSpace, atlas::SDFFontAtlas, theme::Theme, tbh::Float32 = ds.tab_bar_h)::Nothing
    (r.w <= 4.0f0 || r.h <= 4.0f0) && return nothing
    @inbounds for i in 1:Int(ds.node_count)
        n = ds.nodes[i]
        if n.kind == DOCK_NODE_LEAF
            _emit_dock_leaf!(list, ds, Int32(i), atlas, theme, tbh)
        elseif n.kind == DOCK_NODE_SPLIT_H || n.kind == DOCK_NODE_SPLIT_V
            sr = _dock_split_bar_rect(ds, n)
            col = (ds.dragging_split == Int32(i)) ? theme.accent : theme.border
            draw!(list, sr, Fill(with_alpha(col, 0x90)))
        end
    end
    return nothing
end

function _emit_dock_drag_overlay!(list::DrawList, r::Rect, ds::DockSpace, atlas::SDFFontAtlas, theme::Theme)::Nothing
    (ds.drag_active && ds.hover_node > Int32(0) && ds.hover_zone != DOCK_NONE) || return nothing
    hr = @inbounds ds.nodes[ds.hover_node].rect
    pr = _dock_zone_preview_rect(hr, ds.hover_zone)
    draw!(list, pr, Fill(with_alpha(theme.accent, 0x48)))
    draw!(list, pr, Stroke(theme.accent_hover, 2.0f0))

    # 5-zone compass indicator at center of hovered leaf
    cx = hr.x + hr.w * 0.5f0
    cy = hr.y + hr.h * 0.5f0
    draw!(list, RoundedRect(cx - 14.0f0, cy - 14.0f0, 28.0f0, 28.0f0, 4.0f0), Fill(with_alpha(theme.surface, 0xe0)))
    draw!(list, RoundedRect(cx - 14.0f0, cy - 14.0f0, 28.0f0, 28.0f0, 4.0f0), Stroke(theme.border_focus, 1.5f0))
    draw_sdf_text!(list, atlas, cx - 4.0f0, cy - 7.0f0, "+", 14.0f0, theme.text)
    return nothing
end

# ---------------------------------------------------------------------------
# Pure-Core Layout Serialization / Deserialization (`M8-S3`)
# ---------------------------------------------------------------------------

"""
    dock_serialize_layout(ds::DockSpace) -> String

Serialize `ds`'s split tree and pane states to a compact string for persistence.
"""
function dock_serialize_layout(ds::DockSpace)::String
    parts = String[]
    push!(parts, "DOCK1;R=" * string(ds.root_idx) * ";N=")
    first_n = true
    @inbounds for i in 1:Int(ds.node_count)
        n = ds.nodes[i]
        n.kind == DOCK_NODE_EMPTY && continue
        first_n || push!(parts, ",")
        first_n = false
        if n.kind == DOCK_NODE_LEAF
            push!(parts, string(i) * ":L:" * string(n.parent) * ":" * string(n.active_tab))
        else
            kc = n.kind == DOCK_NODE_SPLIT_H ? "H" : "V"
            r_int = round(Int, clamp(n.ratio, 0.15f0, 0.85f0) * 1000.0f0)
            push!(parts, string(i) * ":" * kc * ":" * string(n.parent) * ":" *
                         string(n.first_child) * ":" * string(n.second_child) * ":" * string(r_int))
        end
    end
    push!(parts, ";P=")
    first_p = true
    @inbounds for i in 1:Int(ds.pane_count)
        p = ds.panes[i]
        first_p || push!(parts, ",")
        first_p = false
        push!(parts, string(p.id.raw) * ":" * string(p.node_idx) * ":" * string(p.order) * ":" *
                     (p.open ? "1" : "0") * ":" * (p.floating ? "1" : "0"))
    end
    return join(parts)
end

function _dock_parse_nodes!(new_nodes::Vector{DockNode}, node_str::SubString{String})::Int32
    max_idx = Int32(0)
    isempty(node_str) && return Int32(0)
    for tok in eachsplit(node_str, ',')
        fields = split(tok, ':')
        length(fields) < 4 && return Int32(-1)
        idx = tryparse(Int32, fields[1])
        (idx === nothing || idx < Int32(1) || idx > Int32(length(new_nodes))) && return Int32(-1)
        par = tryparse(Int32, fields[3])
        par === nothing && return Int32(-1)
        kc = fields[2]
        if kc == "L"
            act = tryparse(Int32, fields[4])
            act === nothing && return Int32(-1)
            @inbounds new_nodes[idx] = _with_dock_node(_empty_dock_node(); kind = DOCK_NODE_LEAF, parent = par, active_tab = act)
        elseif kc == "H" || kc == "V"
            length(fields) < 6 && return Int32(-1)
            c1 = tryparse(Int32, fields[4])
            c2 = tryparse(Int32, fields[5])
            ri = tryparse(Int32, fields[6])
            (c1 === nothing || c2 === nothing || ri === nothing) && return Int32(-1)
            sk = kc == "H" ? DOCK_NODE_SPLIT_H : DOCK_NODE_SPLIT_V
            @inbounds new_nodes[idx] = _with_dock_node(_empty_dock_node(); kind = sk, parent = par,
                                                      first_child = c1, second_child = c2,
                                                      ratio = clamp(Float32(ri) / 1000.0f0, 0.15f0, 0.85f0))
        else
            return Int32(-1)
        end
        idx > max_idx && (max_idx = idx)
    end
    return max_idx
end

function _dock_validate_tree(nodes::Vector{DockNode}, max_idx::Int32, root_i::Int32)::Bool
    (root_i < Int32(1) || root_i > max_idx) && return false
    (@inbounds nodes[root_i].kind) == DOCK_NODE_EMPTY && return false
    visited = falses(Int(max_idx))
    stack = Int32[root_i]
    while !isempty(stack)
        cur = pop!(stack)
        @inbounds visited[cur] && return false
        @inbounds visited[cur] = true
        n = @inbounds nodes[cur]
        if n.kind == DOCK_NODE_SPLIT_H || n.kind == DOCK_NODE_SPLIT_V
            c1 = n.first_child
            c2 = n.second_child
            (c1 < Int32(1) || c1 > max_idx || c2 < Int32(1) || c2 > max_idx || c1 == c2) && return false
            (@inbounds nodes[c1].kind == DOCK_NODE_EMPTY || @inbounds nodes[c2].kind == DOCK_NODE_EMPTY) && return false
            push!(stack, c1)
            push!(stack, c2)
        elseif n.kind != DOCK_NODE_LEAF
            return false
        end
    end
    return true
end

"""
    dock_deserialize_layout!(ds::DockSpace, raw::String) -> Bool

Restore `ds`'s split tree and pane states from `raw` (produced by [`dock_serialize_layout`](@ref)),
returning `true` if valid.
"""
function dock_deserialize_layout!(ds::DockSpace, raw::String)::Bool
    startswith(raw, "DOCK1;") || return false
    secs = split(raw, ';')
    length(secs) == 4 || return false
    startswith(secs[2], "R=") || return false
    startswith(secs[3], "N=") || return false
    startswith(secs[4], "P=") || return false

    root_i = tryparse(Int32, SubString(secs[2], 3))
    (root_i === nothing || root_i < Int32(1)) && return false

    cap = max(length(ds.nodes), 32)
    new_nodes = [_empty_dock_node() for _ in 1:cap]
    max_idx = _dock_parse_nodes!(new_nodes, SubString(secs[3], 3))
    _dock_validate_tree(new_nodes, max_idx, root_i) || return false

    new_panes = copy(ds.panes)
    pane_str = SubString(secs[4], 3)
    if !isempty(pane_str)
        for tok in eachsplit(pane_str, ',')
            fields = split(tok, ':')
            length(fields) == 5 || return false
            rid = tryparse(UInt64, fields[1])
            nidx = tryparse(Int32, fields[2])
            ord = tryparse(Int32, fields[3])
            (rid === nothing || nidx === nothing || ord === nothing) && return false
            (nidx < Int32(1) || nidx > max_idx || new_nodes[nidx].kind != DOCK_NODE_LEAF) && return false
            op = fields[4] == "1"
            fl = fields[5] == "1"
            pi = dock_find_pane(ds, WidgetID(rid))
            if pi > Int32(0)
                old_p = @inbounds new_panes[pi]
                @inbounds new_panes[pi] = DockPane(old_p.id, nidx, ord, op, fl, old_p.closeable, old_p.popout_enabled)
            end
        end
    end

    if length(ds.nodes) < length(new_nodes)
        resize!(ds.nodes, length(new_nodes))
    end
    @inbounds for i in 1:length(ds.nodes)
        ds.nodes[i] = i <= length(new_nodes) ? new_nodes[i] : _empty_dock_node()
    end
    ds.node_count = max_idx
    ds.root_idx = root_i
    @inbounds for i in 1:Int(ds.pane_count)
        ds.panes[i] = new_panes[i]
    end
    dock_collapse_empty!(ds)
    return true
end
