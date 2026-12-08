# Pure-Core Engineer Dev Mode: Input Masking, 2-Pass Overrides, Picking,
# Immediate-Mode Dev Knobs, Zero-Alloc Overlay & Separate Dev Inspector HUD (M10-S1).
# Zero I/O, zero ccall, zero Framebuffer — every method capped at CC <= 14.

const _DEV_KIND_NAMES = (
    "HSTACK", "VSTACK", "ZSTACK", "PANEL", "LABEL", "BUTTON", "PROGRESS", "RECT",
    "SPACER", "METRIC", "TEXT_IN", "SCROLL", "SPLIT", "CHECKBOX", "TOGGLE", "SLIDER",
    "DROPDOWN", "TAB_BAR", "PLOT", "MODAL", "IMAGE", "HEATMAP", "ICON", "ICON_BTN",
    "SPINBOX", "GAUGE", "LED", "SEGMENTED", "BAR", "SECTION", "GRID", "FORM",
    "TREE_ROW", "COLOR_PK", "CODE_ED", "DOCK_SP", "DOCK_PN", "FREE_CVS", "FREE_ITM"
)

@inline function _dev_kind_name(k::NodeKind)::String
    idx = Int(UInt8(k))
    return (idx >= 1 && idx <= length(_DEV_KIND_NAMES)) ? (@inbounds _DEV_KIND_NAMES[idx]) : "NODE"
end

@inline function dev_enable!(ui::UIContext, on::Bool)::Nothing
    dev_enable!(ui.dev, on)
    if on
        ui.focus.focused_id = WIDGET_ID_NONE
        ui.focus.requested_focus = WIDGET_ID_NONE
        ui.active_id = WIDGET_ID_NONE
    end
    return nothing
end

@inline function dev_set_override!(ui::UIContext, ov::DevOverride)::Nothing
    dev_set_override!(ui.dev.overrides, ov)
    ui.dev.dev_revision += UInt64(1)
    return nothing
end

@inline function dev_clear_override!(ui::UIContext, key::UInt64)::Bool
    ok = dev_clear_override!(ui.dev.overrides, key)
    ok && (ui.dev.dev_revision += UInt64(1))
    return ok
end

# ---------------------------------------------------------------------------
# Pre-Frame Input Intercept & Zero-Alloc Input Masking
# ---------------------------------------------------------------------------

function _dev_sync_masked_input!(m::InputState, real::InputState)::Nothing
    m.quit = false
    m.mouse_x = -1.0f6
    m.mouse_y = -1.0f6
    m.mouse_down = false
    m.mouse_clicked = false
    m.last_key = Int32(0)
    m.resized = real.resized
    m.new_width = real.new_width
    m.new_height = real.new_height
    m.key_mod = UInt16(0)
    m.wheel_x = 0.0f0
    m.wheel_y = 0.0f0
    m.text_len = Int32(0)
    m.mouse_right_down = false
    m.mouse_right_clicked = false
    m.mouse_double_clicked = false
    m.dropped_len = Int32(0)
    m.dpi_scale = real.dpi_scale
    m.close_requested = real.close_requested
    m.window_focused = real.window_focused
    m.window_visible = real.window_visible
    m.window_minimized = real.window_minimized
    m.window_exposed = real.window_exposed
    return nothing
end

"""
    dev_intercept_input!(ui::UIContext, real_input::InputState) -> InputState

Return a masked [`InputState`](@ref) when Dev Mode pick/masking is active so app widgets
do not react to inspector clicks (`0 B` allocation).
"""
function dev_intercept_input!(ui::UIContext, real_input::InputState)::InputState
    k = real_input.last_key
    ctrl_shift = (real_input.key_mod & (MOD_CTRL | MOD_SHIFT)) == (MOD_CTRL | MOD_SHIFT)
    if k == KEY_F12 || (k == KEY_I && ctrl_shift)
        dev_enable!(ui, !ui.dev.enabled)
        real_input.last_key = Int32(0)
    elseif ui.dev.enabled && k == KEY_ESCAPE
        real_input.quit = false
        if ui.dev.drag_mode != DEV_DRAG_NONE
            ui.dev.drag_mode = DEV_DRAG_NONE
        elseif ui.dev.selected_key != UInt64(0)
            ui.dev.selected_key = UInt64(0)
            ui.dev.selected_node_idx = Int32(0)
        else
            dev_enable!(ui, false)
        end
        real_input.last_key = Int32(0)
    end
    if ui.dev.enabled && ui.dev.pick_mode
        _dev_sync_masked_input!(ui.dev.masked_input, real_input)
        return ui.dev.masked_input
    end
    return real_input
end

# ---------------------------------------------------------------------------
# Key Assignment, 2-Pass Overrides & Descendant Translation
# ---------------------------------------------------------------------------

function _dev_ensure_node_vecs!(dev::DevState, cnt::Int)::Nothing
    if length(dev.node_keys) < cnt
        ncap = max(cnt, max(length(dev.node_keys) * 2, 256))
        resize!(dev.node_keys, ncap)
        resize!(dev.node_structural, ncap)
        resize!(dev.node_clipped_rects, ncap)
        resize!(dev.node_dx, ncap)
        resize!(dev.node_dy, ncap)
    end
    return nothing
end

@inline function _dev_structural_key(parent_key::UInt64, kind::NodeKind, text_hash::UInt64, ord::Int32)::UInt64
    h = _fnv_mix_u64(UInt64(UInt8(kind)), parent_key)
    h = _fnv_mix_u64(text_hash, h)
    h = _fnv_mix_u64(UInt64(UInt32(ord)), h)
    return h == UInt64(0) ? UInt64(1) : h
end

function _dev_assign_keys!(ui::UIContext)::Nothing
    buf = ui.layout
    cnt = Int(buf.count)
    _dev_ensure_node_vecs!(ui.dev, cnt)
    cnt <= 0 && return nothing
    keys = ui.dev.node_keys
    sflags = ui.dev.node_structural
    nodes = buf.nodes
    @inbounds for i in 1:cnt
        n = nodes[i]
        if n.id.raw != UInt64(0)
            keys[i] = n.id.raw
            sflags[i] = 0x00
        else
            pk = n.parent > Int32(0) ? keys[n.parent] : UInt64(0x9e3779b97f4a7c15)
            thash = n.text_idx > Int32(0) ? widget_id(_node_str(buf, n.text_idx)).raw : UInt64(0)
            ord = Int32(1)
            prev = i - 1
            while prev >= 1 && nodes[prev].parent == n.parent
                nodes[prev].kind == n.kind && (ord += Int32(1))
                prev -= 1
            end
            keys[i] = _dev_structural_key(pk, n.kind, thash, ord)
            sflags[i] = UInt8(1)
        end
    end
    return nothing
end

@inline function _dev_parent_constrained(pk::NodeKind)::Bool
    return pk == NODE_SPLIT || pk == NODE_GRID || pk == NODE_DOCK_SPACE
end

function _dev_apply_node_override(n::LayoutNode, ov::DevOverride, pk::NodeKind)::LayoutNode
    m = ov.mask
    pad = n._pad
    fw = n.fixed_w
    fh = n.fixed_h
    wt = n.weight
    if (m & DEV_OVR_W) != 0x0000
        fw = ov.fixed_w
        pad |= NODE_PAD_EXPLICIT_W
        (pk == NODE_HSTACK || pk == NODE_BAR) && !_dev_parent_constrained(pk) && (wt = 0.0f0)
    end
    if (m & DEV_OVR_H) != 0x0000
        fh = ov.fixed_h
        pad |= NODE_PAD_EXPLICIT_H
        (pk == NODE_VSTACK || pk == NODE_FORM || pk == NODE_DOCK_PANE) && !_dev_parent_constrained(pk) && (wt = 0.0f0)
    end
    (m & DEV_OVR_WEIGHT) != 0x0000 && (wt = ov.weight)
    ((m & DEV_OVR_HIDDEN) != 0x0000) && ((ov.flags & DEV_OVR_FLAG_HIDDEN) != 0x00) && (pad |= NODE_PAD_HIDDEN)
    ed = (m & DEV_OVR_PAD) != 0x0000 ? ov.padding : n.padding
    gp = (m & DEV_OVR_GAP) != 0x0000 ? ov.gap : n.gap
    al = (m & DEV_OVR_ALIGN) != 0x0000 ? ov.align : n.align
    bg = (m & DEV_OVR_BG) != 0x0000 ? ov.color_bg : n.color_bg
    return LayoutNode(
        n.kind, al, n.flags, pad, n.id,
        n.parent, n.first_child, n.last_child, n.next_sibling, n.child_count,
        n.min_w, n.min_h, fw, fh, wt, gp, ed,
        n.text_idx, n.tb_idx, n.font_size, n.radius, n.value, n.aux,
        bg, n.color_border, n.color_text, n.meas_w, n.meas_h, n.rect
    )
end

function _dev_apply_pre_overrides!(ui::UIContext)::Nothing
    tbl = ui.dev.overrides
    tbl.count <= Int32(0) && return nothing
    buf = ui.layout
    nodes = buf.nodes
    keys = ui.dev.node_keys
    @inbounds for i in 2:Int(buf.count)
        ok, ov = dev_get_override(tbl, keys[i])
        ok || continue
        n = nodes[i]
        pk = n.parent > Int32(0) ? nodes[n.parent].kind : NODE_ZSTACK
        nodes[i] = _dev_apply_node_override(n, ov, pk)
    end
    return nothing
end

@inline function _dev_rect_clip(a::Rect, b::Rect)::Rect
    x0 = max(a.x, b.x)
    y0 = max(a.y, b.y)
    x1 = min(a.x + a.w, b.x + b.w)
    y1 = min(a.y + a.h, b.y + b.h)
    return Rect(x0, y0, max(x1 - x0, 0.0f0), max(y1 - y0, 0.0f0))
end

@inline function _dev_node_delta(ui::UIContext, i::Int)::Tuple{Float32, Float32}
    ui.dev.overrides.count <= Int32(0) && return (0.0f0, 0.0f0)
    ok, ov = dev_get_override(ui.dev.overrides, (@inbounds ui.dev.node_keys[i]))
    ok || return (0.0f0, 0.0f0)
    dx = (ov.mask & DEV_OVR_DX) != 0x0000 ? ov.dx : 0.0f0
    dy = (ov.mask & DEV_OVR_DY) != 0x0000 ? ov.dy : 0.0f0
    return (dx, dy)
end

function _dev_apply_post_pass!(ui::UIContext)::Nothing
    buf = ui.layout
    cnt = Int(buf.count)
    cnt <= 0 && return nothing
    nodes = buf.nodes
    crects = ui.dev.node_clipped_rects
    keys = ui.dev.node_keys
    dxs = ui.dev.node_dx
    dys = ui.dev.node_dy
    @inbounds begin
        crects[1] = nodes[1].rect
        dxs[1] = 0.0f0
        dys[1] = 0.0f0
    end
    ui.dev.selected_node_idx = Int32(0)
    ui.dev.hovered_node_idx = Int32(0)

    @inbounds for i in 2:cnt
        n = nodes[i]
        p = Int(n.parent)
        pdx = p > 0 ? dxs[p] : 0.0f0
        pdy = p > 0 ? dys[p] : 0.0f0
        anc_hid = p > 0 && _node_hidden(nodes[p])
        if anc_hid || _node_hidden(n)
            nodes[i] = _with_rect(_with_pad(n, n._pad | NODE_PAD_HIDDEN), Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0))
            crects[i] = Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
            dxs[i] = 0.0f0
            dys[i] = 0.0f0
            n.id.raw != UInt64(0) && state_update_rect!(ui.store, n.id, Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0), ui.frame_index)
            continue
        end
        ldx, ldy = _dev_node_delta(ui, i)
        cdx = pdx + ldx
        cdy = pdy + ldy
        dxs[i] = cdx
        dys[i] = cdy
        r = Rect(n.rect.x + cdx, n.rect.y + cdy, n.rect.w, n.rect.h)
        if cdx != 0.0f0 || cdy != 0.0f0
            nodes[i] = _with_rect(n, r)
        end
        pclip = p > 0 ? crects[p] : ui.viewport
        crects[i] = (n.kind == NODE_SCROLL || n.kind == NODE_DOCK_PANE || n.kind == NODE_MODAL) ?
            _dev_rect_clip(pclip, r) : pclip
        if keys[i] == ui.dev.selected_key && ui.dev.selected_key != UInt64(0)
            ui.dev.selected_node_idx = Int32(i)
        end
    end
    return nothing
end

"""
    resolve_layout_dev!(ui::UIContext)

Assign structural keys, apply [`DevOverride`](@ref)s, run [`resolve_layout!`](@ref),
and apply post-pass positional deltas (`0 B/frame`).
"""
function resolve_layout_dev!(ui::UIContext)::Nothing
    _dev_assign_keys!(ui)
    _dev_apply_pre_overrides!(ui)
    resolve_layout!(ui.layout, ui.viewport, ui.atlas, ui.theme)
    _dev_apply_post_pass!(ui)
    return nothing
end

# ---------------------------------------------------------------------------
# Picking, Drag Move, 8-Point Resize & Keyboard Nudging
# ---------------------------------------------------------------------------

"""
    dev_pick_node(ui::UIContext, mp::Vec2) -> Int32

Return the topmost layout node index in `ui.layout` containing `mp`, or `Int32(0)` (`0 B` allocation).
"""
function dev_pick_node(ui::UIContext, mp::Vec2)::Int32
    cnt = Int(ui.layout.count)
    cnt < 2 && return Int32(0)
    nodes = ui.layout.nodes
    crects = ui.dev.node_clipped_rects
    @inbounds for i in cnt:-1:2
        n = nodes[i]
        _node_hidden(n) && continue
        n.kind == NODE_SPACER && continue
        r = _dev_rect_clip(n.rect, crects[i])
        (r.w > 0.0f0 && r.h > 0.0f0 && hit_test(r, mp)) && return Int32(i)
    end
    return Int32(0)
end

function _dev_hit_handle(r::Rect, mp::Vec2)::DevDragMode
    (r.w <= 0.0f0 || r.h <= 0.0f0) && return DEV_DRAG_NONE
    rad = 6.0f0
    mx, my = mp.x, mp.y
    x0, x1, xm = r.x, r.x + r.w, r.x + r.w * 0.5f0
    y0, y1, ym = r.y, r.y + r.h, r.y + r.h * 0.5f0
    handles = (
        (x0, y0, DEV_DRAG_RESIZE_NW), (x1, y0, DEV_DRAG_RESIZE_NE),
        (x0, y1, DEV_DRAG_RESIZE_SW), (x1, y1, DEV_DRAG_RESIZE_SE),
        (xm, y0, DEV_DRAG_RESIZE_N),  (xm, y1, DEV_DRAG_RESIZE_S),
        (x0, ym, DEV_DRAG_RESIZE_W),  (x1, ym, DEV_DRAG_RESIZE_E),
    )
    for (hx, hy, mode) in handles
        (abs(mx - hx) <= rad && abs(my - hy) <= rad) && return mode
    end
    return hit_test(r, mp) ? DEV_DRAG_MOVE : DEV_DRAG_NONE
end

@inline function _dev_snap(v::Float32, step::Float32, on::Bool)::Float32
    (!on || step <= 1.0f0) && return v
    return round(v / step) * step
end

function _dev_merge_override(ui::UIContext, key::UInt64, is_struct::Bool)::DevOverride
    ok, ov = dev_get_override(ui.dev.overrides, key)
    ok && return ov
    return DevOverride(key; flags = is_struct ? DEV_OVR_FLAG_STRUCTURAL : UInt8(0))
end

@inline function _dev_resize_x_flags(dm::DevDragMode)::Tuple{Bool, Bool}
    e = dm == DEV_DRAG_RESIZE_E || dm == DEV_DRAG_RESIZE_NE || dm == DEV_DRAG_RESIZE_SE
    w = dm == DEV_DRAG_RESIZE_W || dm == DEV_DRAG_RESIZE_NW || dm == DEV_DRAG_RESIZE_SW
    return (e, w)
end

@inline function _dev_resize_y_flags(dm::DevDragMode)::Tuple{Bool, Bool}
    s = dm == DEV_DRAG_RESIZE_S || dm == DEV_DRAG_RESIZE_SE || dm == DEV_DRAG_RESIZE_SW
    n = dm == DEV_DRAG_RESIZE_N || dm == DEV_DRAG_RESIZE_NE || dm == DEV_DRAG_RESIZE_NW
    return (s, n)
end

function _dev_apply_drag!(ui::UIContext, mp::Vec2)::Nothing
    d = ui.dev
    idx = Int(d.selected_node_idx)
    (idx < 2 || idx > Int(ui.layout.count)) && (d.drag_mode = DEV_DRAG_NONE; return nothing)
    n = @inbounds ui.layout.nodes[idx]
    pk = n.parent > Int32(0) ? (@inbounds ui.layout.nodes[n.parent].kind) : NODE_ZSTACK
    ov = _dev_merge_override(ui, d.selected_key, (@inbounds d.node_structural[idx]) != 0x00)
    ddx, ddy = mp.x - d.drag_start_x, mp.y - d.drag_start_y
    if d.drag_mode == DEV_DRAG_MOVE
        ndx = _dev_snap(d.drag_orig_dx + ddx, d.grid_px, d.snap_grid)
        ndy = _dev_snap(d.drag_orig_dy + ddy, d.grid_px, d.snap_grid)
        dev_set_override!(ui, DevOverride(ov.key, ov.mask | DEV_OVR_DX | DEV_OVR_DY, ov.flags, ov.align,
                                          ndx, ndy, ov.fixed_w, ov.fixed_h, ov.padding, ov.gap, ov.weight, ov.color_bg))
        return nothing
    end
    _dev_parent_constrained(pk) && return nothing
    nw, nh = d.drag_orig_w, d.drag_orig_h
    ndx, ndy = d.drag_orig_dx, d.drag_orig_dy
    east, west = _dev_resize_x_flags(d.drag_mode)
    south, north = _dev_resize_y_flags(d.drag_mode)
    east && (nw = max(12.0f0, _dev_snap(d.drag_orig_w + ddx, d.grid_px, d.snap_grid)))
    west && (nw = max(12.0f0, _dev_snap(d.drag_orig_w - ddx, d.grid_px, d.snap_grid)); ndx = d.drag_orig_dx + (d.drag_orig_w - nw))
    south && (nh = max(12.0f0, _dev_snap(d.drag_orig_h + ddy, d.grid_px, d.snap_grid)))
    north && (nh = max(12.0f0, _dev_snap(d.drag_orig_h - ddy, d.grid_px, d.snap_grid)); ndy = d.drag_orig_dy + (d.drag_orig_h - nh))
    dev_set_override!(ui, DevOverride(ov.key, ov.mask | DEV_OVR_DX | DEV_OVR_DY | DEV_OVR_W | DEV_OVR_H, ov.flags, ov.align,
                                      ndx, ndy, nw, nh, ov.padding, ov.gap, ov.weight, ov.color_bg))
    return nothing
end

function _dev_nudge_selected!(ui::UIContext, k::Int32, step::Float32)::Nothing
    d = ui.dev
    is_struct = d.selected_node_idx > Int32(0) && (@inbounds d.node_structural[d.selected_node_idx]) != 0x00
    ov = _dev_merge_override(ui, d.selected_key, is_struct)
    dx = ov.dx + (k == KEY_RIGHT ? step : (k == KEY_LEFT ? -step : 0.0f0))
    dy = ov.dy + (k == KEY_DOWN ? step : (k == KEY_UP ? -step : 0.0f0))
    dev_set_override!(ui, DevOverride(ov.key, ov.mask | DEV_OVR_DX | DEV_OVR_DY, ov.flags, ov.align,
                                      dx, dy, ov.fixed_w, ov.fixed_h, ov.padding, ov.gap, ov.weight, ov.color_bg))
    return nothing
end

function _dev_handle_keys!(ui::UIContext, real_input::InputState)::Nothing
    d = ui.dev
    k = real_input.last_key
    k == Int32(0) && return nothing
    k == KEY_G && (d.show_grid = !d.show_grid; return nothing)
    k == KEY_R && (d.show_rulers = !d.show_rulers; return nothing)
    d.selected_key == UInt64(0) && return nothing
    if k == KEY_LEFT || k == KEY_RIGHT || k == KEY_UP || k == KEY_DOWN
        step = (real_input.key_mod & MOD_SHIFT) != UInt16(0) ? 10.0f0 : 1.0f0
        _dev_nudge_selected!(ui, k, step)
    elseif k == KEY_DELETE
        is_struct = d.selected_node_idx > Int32(0) && (@inbounds d.node_structural[d.selected_node_idx]) != 0x00
        ov = _dev_merge_override(ui, d.selected_key, is_struct)
        dev_set_override!(ui, DevOverride(ov.key, ov.mask | DEV_OVR_HIDDEN, ov.flags | DEV_OVR_FLAG_HIDDEN,
                                          ov.align, ov.dx, ov.dy, ov.fixed_w, ov.fixed_h, ov.padding, ov.gap, ov.weight, ov.color_bg))
    end
    return nothing
end

function _dev_begin_click!(ui::UIContext, mp::Vec2)::Nothing
    d = ui.dev
    if d.selected_node_idx >= Int32(2) && d.selected_node_idx <= ui.layout.count
        sr = @inbounds ui.layout.nodes[d.selected_node_idx].rect
        dm = _dev_hit_handle(sr, mp)
        if dm != DEV_DRAG_NONE
            d.drag_mode = dm
            d.drag_start_x = mp.x
            d.drag_start_y = mp.y
            ok, ov = dev_get_override(d.overrides, d.selected_key)
            d.drag_orig_dx = ok ? ov.dx : 0.0f0
            d.drag_orig_dy = ok ? ov.dy : 0.0f0
            d.drag_orig_w = sr.w
            d.drag_orig_h = sr.h
            return nothing
        end
    end
    picked = dev_pick_node(ui, mp)
    d.selected_node_idx = picked
    d.selected_key = picked > Int32(0) ? (@inbounds d.node_keys[picked]) : UInt64(0)
    d.drag_mode = DEV_DRAG_NONE
    return nothing
end

"""
    dev_update_interaction!(ui::UIContext, real_input::InputState; allow_hotkeys = true)

Handle `F12`/`Ctrl+Shift+D` toggles, node selection, grid snapping, drag-move/resize,
and keyboard nudging for Engineer Dev Mode (`0 B/frame`).
"""
function dev_update_interaction!(ui::UIContext, real_input::InputState;
                                 hud_rect::Rect = Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0),
                                 dev_ui_focused::Bool = false)::Nothing
    d = ui.dev
    (d.enabled && d.pick_mode) || return nothing
    mp = Vec2(real_input.mouse_x, real_input.mouse_y)
    in_hud = hud_rect.w > 0.0f0 && hit_test(hud_rect, mp)
    if !in_hud && real_input.mouse_clicked
        _dev_begin_click!(ui, mp)
        return nothing
    elseif d.drag_mode != DEV_DRAG_NONE
        real_input.mouse_down ? _dev_apply_drag!(ui, mp) : (d.drag_mode = DEV_DRAG_NONE)
    else
        d.hovered_node_idx = in_hud ? Int32(0) : dev_pick_node(ui, mp)
    end
    !dev_ui_focused && _dev_handle_keys!(ui, real_input)
    return nothing
end

# ---------------------------------------------------------------------------
# Immediate-Mode Dev Knobs (0 B/frame, Zero Closures, Zero Ref)
# ---------------------------------------------------------------------------

function _dev_find_or_insert_knob!(ui::UIContext, name::String, kind::KnobKind,
                                   vf::Float64, minf::Float64, maxf::Float64,
                                   vi::Int32, mini::Int32, maxi::Int32, vb::Bool)::Int
    tbl = ui.dev.knobs
    h = widget_id(name).raw
    cnt = Int(tbl.count)
    @inbounds for i in 1:cnt
        if tbl.entries[i].hash == h
            return i
        end
    end
    push!(tbl.names, name)
    idx = Int32(length(tbl.names))
    push!(tbl.entries, DevKnobEntry(
        h, kind, false, false, 0x00, idx, ui.frame_index,
        vf, minf, maxf, vi, mini, maxi, vb, 0x00, 0x0000
    ))
    tbl.count = idx
    return Int(idx)
end

"""
    dev_knob!(ui::UIContext, name::String, val::Float32; min = 0.0f0, max = 1.0f0) -> Float32
    dev_knob!(ui::UIContext, name::String, val::Float64; min = 0.0, max = 1.0) -> Float64
    dev_knob!(ui::UIContext, name::String, val::Int32; min = Int32(0), max = Int32(100)) -> Int32
    dev_knob!(ui::UIContext, name::String, val::Bool) -> Bool

Register a live-tunable parameter in `ui.dev.knobs` and return the current (possibly remotely
or interactively overridden) value (`0 B/frame`).
"""
function dev_knob!(ui::UIContext, name::String, val::Float32;
                   min_v::Float32 = 0.0f0, max_v::Float32 = 1.0f0)::Float32
    idx = _dev_find_or_insert_knob!(ui, name, KNOB_F32, Float64(val), Float64(min_v), Float64(max_v),
                                    Int32(0), Int32(0), Int32(0), false)
    @inbounds e = ui.dev.knobs.entries[idx]
    out = e.dirty_from_dev ? Float32(e.val_f64) : val
    vf = e.dirty_from_dev ? e.val_f64 : Float64(val)
    @inbounds ui.dev.knobs.entries[idx] = DevKnobEntry(
        e.hash, e.kind, e.dirty_from_dev, e.triggered, 0x00, e.name_idx, ui.frame_index,
        vf, Float64(min_v), Float64(max_v), e.val_i32, e.min_i32, e.max_i32, e.val_bool, 0x00, 0x0000
    )
    return out
end

function dev_knob!(ui::UIContext, name::String, val::Float64;
                   min_v::Float64 = 0.0, max_v::Float64 = 1.0)::Float64
    idx = _dev_find_or_insert_knob!(ui, name, KNOB_F64, val, min_v, max_v,
                                    Int32(0), Int32(0), Int32(0), false)
    @inbounds e = ui.dev.knobs.entries[idx]
    out = e.dirty_from_dev ? e.val_f64 : val
    vf = e.dirty_from_dev ? e.val_f64 : val
    @inbounds ui.dev.knobs.entries[idx] = DevKnobEntry(
        e.hash, e.kind, e.dirty_from_dev, e.triggered, 0x00, e.name_idx, ui.frame_index,
        vf, min_v, max_v, e.val_i32, e.min_i32, e.max_i32, e.val_bool, 0x00, 0x0000
    )
    return out
end

function dev_knob!(ui::UIContext, name::String, val::Int32;
                   min_v::Int32 = Int32(0), max_v::Int32 = Int32(100))::Int32
    idx = _dev_find_or_insert_knob!(ui, name, KNOB_I32, 0.0, 0.0, 0.0, val, min_v, max_v, false)
    @inbounds e = ui.dev.knobs.entries[idx]
    out = e.dirty_from_dev ? e.val_i32 : val
    vi = e.dirty_from_dev ? e.val_i32 : val
    @inbounds ui.dev.knobs.entries[idx] = DevKnobEntry(
        e.hash, e.kind, e.dirty_from_dev, e.triggered, 0x00, e.name_idx, ui.frame_index,
        e.val_f64, e.min_f64, e.max_f64, vi, min_v, max_v, e.val_bool, 0x00, 0x0000
    )
    return out
end

function dev_knob!(ui::UIContext, name::String, val::Bool)::Bool
    idx = _dev_find_or_insert_knob!(ui, name, KNOB_BOOL, 0.0, 0.0, 0.0, Int32(0), Int32(0), Int32(0), val)
    @inbounds e = ui.dev.knobs.entries[idx]
    out = e.dirty_from_dev ? e.val_bool : val
    vb = e.dirty_from_dev ? e.val_bool : val
    @inbounds ui.dev.knobs.entries[idx] = DevKnobEntry(
        e.hash, e.kind, e.dirty_from_dev, e.triggered, 0x00, e.name_idx, ui.frame_index,
        e.val_f64, e.min_f64, e.max_f64, e.val_i32, e.min_i32, e.max_i32, vb, 0x00, 0x0000
    )
    return out
end

"""
    dev_command!(ui::UIContext, name::String) -> Bool

Register a triggerable command button in `ui.dev.knobs` and return `true` on the frame it is triggered (`0 B/frame`).
"""
function dev_command!(ui::UIContext, name::String)::Bool
    idx = _dev_find_or_insert_knob!(ui, name, KNOB_CMD, 0.0, 0.0, 0.0, Int32(0), Int32(0), Int32(0), false)
    @inbounds e = ui.dev.knobs.entries[idx]
    fired = e.triggered
    @inbounds ui.dev.knobs.entries[idx] = DevKnobEntry(
        e.hash, e.kind, false, false, 0x00, e.name_idx, ui.frame_index,
        e.val_f64, e.min_f64, e.max_f64, e.val_i32, e.min_i32, e.max_i32, false, 0x00, 0x0000
    )
    return fired
end

# ---------------------------------------------------------------------------
# Zero-Alloc Overlay (Grid, Rulers, Box-Model, 8 Handles, Badge)
# ---------------------------------------------------------------------------

function _dev_emit_grid_and_rulers!(list::DrawList, ui::UIContext)::Nothing
    d = ui.dev
    vp = ui.viewport
    step = max(d.grid_px, 4.0f0)
    if d.show_grid
        gcol = rgba(56, 189, 248, 28)
        x = vp.x + step
        while x < vp.x + vp.w
            draw!(list, Line(Vec2(x, vp.y), Vec2(x, vp.y + vp.h)), Stroke(gcol, 1.0f0))
            x += step
        end
        y = vp.y + step
        while y < vp.y + vp.h
            draw!(list, Line(Vec2(vp.x, y), Vec2(vp.x + vp.w, y)), Stroke(gcol, 1.0f0))
            y += step
        end
    end
    if d.show_rulers
        rbg = rgba(15, 23, 42, 200)
        rtxt = rgba(148, 163, 184, 220)
        draw!(list, Rect(vp.x, vp.y, vp.w, 16.0f0), Fill(rbg))
        draw!(list, Rect(vp.x, vp.y, 26.0f0, vp.h), Fill(rbg))
        tx = 80.0f0
        while tx < vp.w - 40.0f0
            draw!(list, Line(Vec2(vp.x + tx, vp.y + 10.0f0), Vec2(vp.x + tx, vp.y + 16.0f0)), Stroke(rtxt, 1.0f0))
            draw_sdf_int!(list, ui.atlas, vp.x + tx + 2.0f0, vp.y + 2.0f0, unsafe_trunc(Int32, tx), 10.0f0, rtxt)
            tx += 80.0f0
        end
        ty = 80.0f0
        while ty < vp.h - 20.0f0
            draw!(list, Line(Vec2(vp.x + 18.0f0, vp.y + ty), Vec2(vp.x + 26.0f0, vp.y + ty)), Stroke(rtxt, 1.0f0))
            draw_sdf_int!(list, ui.atlas, vp.x + 2.0f0, vp.y + ty + 2.0f0, unsafe_trunc(Int32, ty), 9.0f0, rtxt)
            ty += 80.0f0
        end
    end
    return nothing
end

function _dev_emit_box_model!(list::DrawList, ui::UIContext, idx::Int32, is_sel::Bool)::Nothing
    (idx < Int32(2) || idx > ui.layout.count) && return nothing
    n = @inbounds ui.layout.nodes[idx]
    r = n.rect
    (r.w <= 0.0f0 || r.h <= 0.0f0) && return nothing
    col = is_sel ? rgba(250, 204, 21, 240) : rgba(56, 189, 248, 190)
    if ui.dev.show_box_model && (n.padding.left > 0.0f0 || n.padding.top > 0.0f0 || n.padding.right > 0.0f0 || n.padding.bottom > 0.0f0)
        pcol = rgba(52, 211, 153, 52)
        draw!(list, Rect(r.x, r.y, r.w, n.padding.top), Fill(pcol))
        draw!(list, Rect(r.x, r.y + r.h - n.padding.bottom, r.w, n.padding.bottom), Fill(pcol))
        draw!(list, Rect(r.x, r.y + n.padding.top, n.padding.left, max(r.h - n.padding.top - n.padding.bottom, 0.0f0)), Fill(pcol))
        draw!(list, Rect(r.x + r.w - n.padding.right, r.y + n.padding.top, n.padding.right, max(r.h - n.padding.top - n.padding.bottom, 0.0f0)), Fill(pcol))
    end
    draw!(list, r, Stroke(col, is_sel ? 2.0f0 : 1.5f0))
    is_sel || return nothing

    # 8 resize handles
    xm, ym = r.x + r.w * 0.5f0, r.y + r.h * 0.5f0
    x1, y1 = r.x + r.w, r.y + r.h
    hs = 6.0f0
    hbg = rgba(250, 204, 21, 255)
    for (hx, hy) in ((r.x, r.y), (xm, r.y), (x1, r.y), (r.x, ym), (x1, ym), (r.x, y1), (xm, y1), (x1, y1))
        draw!(list, Rect(hx - hs * 0.5f0, hy - hs * 0.5f0, hs, hs), Fill(hbg))
    end

    # Zero-alloc badge above/below selection
    by = r.y >= 24.0f0 ? (r.y - 20.0f0) : (r.y + r.h + 4.0f0)
    bx = clamp(r.x, ui.viewport.x + 4.0f0, max(ui.viewport.x + ui.viewport.w - 310.0f0, ui.viewport.x + 4.0f0))
    draw!(list, RoundedRect(bx, by, 304.0f0, 18.0f0, 4.0f0), Fill(rgba(15, 23, 42, 235)))
    cx = draw_sdf_text!(list, ui.atlas, bx + 6.0f0, by + 3.0f0, _dev_kind_name(n.kind), 11.0f0, rgba(250, 204, 21); bold = true)
    cx = draw_sdf_hex64!(list, ui.atlas, cx + 6.0f0, by + 3.0f0, (@inbounds ui.dev.node_keys[idx]), 10.0f0, rgba(148, 163, 184))
    cx = draw_sdf_int!(list, ui.atlas, cx + 6.0f0, by + 3.0f0, unsafe_trunc(Int32, round(r.w)), 11.0f0, rgba(52, 211, 153))
    cx = draw_sdf_text!(list, ui.atlas, cx + 1.0f0, by + 3.0f0, "x", 11.0f0, rgba(148, 163, 184))
    draw_sdf_int!(list, ui.atlas, cx + 1.0f0, by + 3.0f0, unsafe_trunc(Int32, round(r.h)), 11.0f0, rgba(52, 211, 153))
    return nothing
end

"""
    emit_dev_overlay!(list::DrawList, ui::UIContext)

Emit grid lines, pixel rulers, selection box-model highlights, and resize handles into `list` (`0 B/frame`).
"""
function emit_dev_overlay!(list::DrawList, ui::UIContext)::Nothing
    ui.dev.enabled || return nothing
    reset_clip!(list)
    _dev_emit_grid_and_rulers!(list, ui)
    hidx = ui.dev.hovered_node_idx
    sidx = ui.dev.selected_node_idx
    hidx > Int32(0) && hidx != sidx && _dev_emit_box_model!(list, ui, hidx, false)
    sidx > Int32(0) && _dev_emit_box_model!(list, ui, sidx, true)
    return nothing
end

# ---------------------------------------------------------------------------
# Separate Dev Inspector HUD (Never Touches app_ui.layout or frame_index)
# ---------------------------------------------------------------------------

function _dev_hud_selected!(app_ui::UIContext, dev_ui::UIContext)::Nothing
    d = app_ui.dev
    th = dev_ui.theme
    sidx = d.selected_node_idx
    if sidx < Int32(2) || sidx > app_ui.layout.count
        ui_label!(dev_ui, "Click any widget to inspect"; size_px = 12.0f0, color = th.text_muted)
        return nothing
    end
    n = @inbounds app_ui.layout.nodes[sidx]
    is_struct = (@inbounds d.node_structural[sidx]) != 0x00
    ui_label!(dev_ui, _dev_kind_name(n.kind); size_px = 13.0f0, color = th.accent_hover, bold = true)
    ui_metric!(dev_ui, "Node #", Float32(sidx); is_int = true, size_px = 12.0f0, value_color = th.text)
    ui_metric!(dev_ui, "W:", n.rect.w; is_int = true, size_px = 12.0f0, value_color = th.success)
    ui_metric!(dev_ui, "H:", n.rect.h; is_int = true, size_px = 12.0f0, value_color = th.success)
    ov = _dev_merge_override(app_ui, d.selected_key, is_struct)
    begin_hstack!(dev_ui; gap = 4.0f0, height = 26.0f0)
    if ui_button!(dev_ui, widget_id("dev_nxm"), "-X"; weight = 1.0f0, height = 24.0f0)
        dev_set_override!(app_ui, DevOverride(ov.key, ov.mask | DEV_OVR_DX, ov.flags, ov.align, ov.dx - 4.0f0, ov.dy, ov.fixed_w, ov.fixed_h, ov.padding, ov.gap, ov.weight, ov.color_bg))
    end
    if ui_button!(dev_ui, widget_id("dev_nxp"), "+X"; weight = 1.0f0, height = 24.0f0)
        dev_set_override!(app_ui, DevOverride(ov.key, ov.mask | DEV_OVR_DX, ov.flags, ov.align, ov.dx + 4.0f0, ov.dy, ov.fixed_w, ov.fixed_h, ov.padding, ov.gap, ov.weight, ov.color_bg))
    end
    if ui_button!(dev_ui, widget_id("dev_nym"), "-Y"; weight = 1.0f0, height = 24.0f0)
        dev_set_override!(app_ui, DevOverride(ov.key, ov.mask | DEV_OVR_DY, ov.flags, ov.align, ov.dx, ov.dy - 4.0f0, ov.fixed_w, ov.fixed_h, ov.padding, ov.gap, ov.weight, ov.color_bg))
    end
    if ui_button!(dev_ui, widget_id("dev_nyp"), "+Y"; weight = 1.0f0, height = 24.0f0)
        dev_set_override!(app_ui, DevOverride(ov.key, ov.mask | DEV_OVR_DY, ov.flags, ov.align, ov.dx, ov.dy + 4.0f0, ov.fixed_w, ov.fixed_h, ov.padding, ov.gap, ov.weight, ov.color_bg))
    end
    end_container!(dev_ui)
    begin_hstack!(dev_ui; gap = 4.0f0, height = 26.0f0)
    if ui_button!(dev_ui, widget_id("dev_clr1"), "Reset Node"; weight = 1.0f0, height = 24.0f0)
        dev_clear_override!(app_ui, d.selected_key)
    end
    if ui_button!(dev_ui, widget_id("dev_clra"), "Reset All"; weight = 1.0f0, height = 24.0f0)
        dev_clear_all_overrides!(d.overrides)
        d.dev_revision += UInt64(1)
    end
    end_container!(dev_ui)
    return nothing
end

function _dev_hud_knob_row!(tbl::DevKnobTable, dev_ui::UIContext, i::Int)::Nothing
    @inbounds e = tbl.entries[i]
    @inbounds nm = tbl.names[e.name_idx]
    push_id!(dev_ui, i)
    if e.kind == KNOB_F32 || e.kind == KNOB_F64
        nv = ui_slider!(dev_ui, widget_id("dk_s"), nm, Float32(e.val_f64), Float32(e.min_f64), Float32(e.max_f64); height = 22.0f0)
        if abs(Float64(nv) - e.val_f64) > 1e-4
            @inbounds tbl.entries[i] = DevKnobEntry(e.hash, e.kind, true, e.triggered, 0x00, e.name_idx, e.last_seen_frame,
                                                    Float64(nv), e.min_f64, e.max_f64, e.val_i32, e.min_i32, e.max_i32, e.val_bool, 0x00, 0x0000)
        end
    elseif e.kind == KNOB_I32
        nv = ui_slider!(dev_ui, widget_id("dk_i"), nm, Float32(e.val_i32), Float32(e.min_i32), Float32(e.max_i32); height = 22.0f0)
        iv = unsafe_trunc(Int32, round(nv))
        if iv != e.val_i32
            @inbounds tbl.entries[i] = DevKnobEntry(e.hash, e.kind, true, e.triggered, 0x00, e.name_idx, e.last_seen_frame,
                                                    e.val_f64, e.min_f64, e.max_f64, iv, e.min_i32, e.max_i32, e.val_bool, 0x00, 0x0000)
        end
    elseif e.kind == KNOB_BOOL
        nb = ui_checkbox!(dev_ui, widget_id("dk_b"), nm, e.val_bool; height = 22.0f0)
        if nb != e.val_bool
            @inbounds tbl.entries[i] = DevKnobEntry(e.hash, e.kind, true, e.triggered, 0x00, e.name_idx, e.last_seen_frame,
                                                    e.val_f64, e.min_f64, e.max_f64, e.val_i32, e.min_i32, e.max_i32, nb, 0x00, 0x0000)
        end
    else
        if ui_button!(dev_ui, widget_id("dk_c"), nm; height = 24.0f0)
            @inbounds tbl.entries[i] = DevKnobEntry(e.hash, e.kind, false, true, 0x00, e.name_idx, e.last_seen_frame,
                                                    e.val_f64, e.min_f64, e.max_f64, e.val_i32, e.min_i32, e.max_i32, false, 0x00, 0x0000)
        end
    end
    pop_id!(dev_ui)
    return nothing
end

"""
    emit_dev_hud!(list::DrawList, app_ui::UIContext, dev_ui::UIContext) -> Rect

Render the in-app Engineer Dev Mode inspector HUD for `app_ui` using `dev_ui` into `list`.
"""
function emit_dev_hud!(list::DrawList, app_ui::UIContext, dev_ui::UIContext)::Rect
    d = app_ui.dev
    (d.enabled && d.show_hud) || return Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    vp = app_ui.viewport
    hud_w = min(276.0f0, max(vp.w * 0.35f0, 200.0f0))
    hud_r = Rect(vp.x + vp.w - hud_w - 8.0f0, vp.y + 18.0f0, hud_w, max(vp.h - 26.0f0, 120.0f0))
    set_theme!(dev_ui, app_ui.theme)
    begin_frame!(dev_ui, hud_r, app_ui.dt > 0.0f0 ? app_ui.dt : 0.016f0)
    begin_panel!(dev_ui, "Engineer Dev Mode (F12)"; weight = 1.0f0, padding = Edges(10.0f0), gap = 6.0f0)
    d.pick_mode = ui_checkbox!(dev_ui, widget_id("dev_pick"), "Pick / Mask App Input", d.pick_mode; height = 22.0f0)
    d.show_grid = ui_checkbox!(dev_ui, widget_id("dev_grid"), "Grid Overlay (G)", d.show_grid; height = 22.0f0)
    d.show_rulers = ui_checkbox!(dev_ui, widget_id("dev_rul"), "Pixel Rulers (R)", d.show_rulers; height = 22.0f0)
    d.show_box_model = ui_checkbox!(dev_ui, widget_id("dev_box"), "Box Model Padding", d.show_box_model; height = 22.0f0)
    d.snap_grid = ui_checkbox!(dev_ui, widget_id("dev_snap"), "Snap Drag to Grid", d.snap_grid; height = 22.0f0)
    _dev_hud_selected!(app_ui, dev_ui)
    if d.knobs.count > Int32(0)
        ui_label!(dev_ui, "Live Dev Knobs"; size_px = 12.0f0, color = dev_ui.theme.accent_hover, bold = true)
        for i in 1:Int(d.knobs.count)
            _dev_hud_knob_row!(d.knobs, dev_ui, i)
        end
    end
    ui_spacer!(dev_ui; weight = 1.0f0)
    end_container!(dev_ui)
    end_frame!(dev_ui, list)
    return hud_r
end
