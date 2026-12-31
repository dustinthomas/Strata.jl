# Immediate-Mode Container & Core Widget Public API (0 closures, 0 allocs/frame).
# Pure Core: builds flat LayoutBuffer nodes and queries WidgetStateStore for
# cross-frame hit-testing and interaction without dynamic dispatch.

"""
    push_id!(ui::UIContext, key::String)
    push_id!(ui::UIContext, key::Int32)

Push a hierarchical ID scope onto `ui.id_stack` to disambiguate repeated widgets (`0 B` allocation).
Pair with [`pop_id!`](@ref).
"""
function push_id!(ui::UIContext, key::String)::Nothing
    d = Int(ui.id_depth) + 1
    if d > length(ui.id_stack)
        resize!(ui.id_stack, max(d, length(ui.id_stack) * 2))
    end
    parent = d > 1 ? (@inbounds ui.id_stack[d - 1]) : WIDGET_ID_NONE
    @inbounds ui.id_stack[d] = widget_id(key, parent)
    ui.id_depth = Int32(d)
    return nothing
end

function push_id!(ui::UIContext, key::Int32)::Nothing
    d = Int(ui.id_depth) + 1
    if d > length(ui.id_stack)
        resize!(ui.id_stack, max(d, length(ui.id_stack) * 2))
    end
    parent = d > 1 ? (@inbounds ui.id_stack[d - 1]) : WIDGET_ID_NONE
    @inbounds ui.id_stack[d] = widget_id(key, parent)
    ui.id_depth = Int32(d)
    return nothing
end

@inline push_id!(ui::UIContext, key::Int)::Nothing = push_id!(ui, Int32(key))

"""
    pop_id!(ui::UIContext)

Pop the current ID scope from `ui.id_stack` (`0 B` allocation).
"""
function pop_id!(ui::UIContext)::Nothing
    if ui.id_depth > Int32(0)
        ui.id_depth -= Int32(1)
    end
    return nothing
end

@inline function _scoped_id(ui::UIContext, id::WidgetID)::WidgetID
    ui.id_depth <= Int32(0) && return id
    parent = @inbounds ui.id_stack[ui.id_depth]
    h = _fnv_mix_u64(id.raw, parent.raw)
    return WidgetID(h == UInt64(0) ? UInt64(1) : h)
end

"""
    widget_rect(ui::UIContext, id::WidgetID) -> Rect

Return the previous frame's resolved [`Rect`](@ref) for `id` from `ui.store` (`0 B` allocation).
"""
function widget_rect(ui::UIContext, id::WidgetID)::Rect
    slot = state_find_slot(ui.store, id)
    slot <= Int32(0) && return Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    return @inbounds ui.store.entries[slot].last_rect
end

"""
    ui_breakpoint(ui::UIContext, id::WidgetID = WIDGET_ID_NONE; breakpoints::Breakpoints = Breakpoints()) -> Breakpoint

Classify the current viewport or an identified container in the current ID scope.
`BP_SMALL` covers widths below 960 logical pixels. `BP_MEDIUM`, `BP_LARGE` and
`BP_WIDE` start at 960, 1600 and 2240 respectively.

Query between `begin_frame!` and `end_frame!`. A container uses its previous
resolved outer width, falling back to `BP_SMALL` on first appearance. The UI
requests another frame when the resolved class changes. Give the container
a width determined by its parent so changing its children cannot flip it
between two classes. For same-frame reflow use [`begin_responsive_grid!`](@ref).
"""
function ui_breakpoint(ui::UIContext, id::WidgetID = WIDGET_ID_NONE; breakpoints::Breakpoints = Breakpoints())::Breakpoint
    id == WIDGET_ID_NONE && return width_class(ui.viewport.w, breakpoints)
    sid = _scoped_id(ui, id)
    slot = state_find_slot(ui.store, sid)
    bp = BP_SMALL
    if slot > 0
        @inbounds entry = ui.store.entries[slot]
        if ui.frame_index - entry.last_seen_frame <= UInt32(1)
            bp = width_class(entry.last_rect.w, breakpoints)
        end
    end
    push!(ui.layout.breakpoint_queries, (sid, bp, breakpoints))
    return bp
end

function _check_breakpoints!(ui::UIContext)::Nothing
    for (sid, previous, breakpoints) in ui.layout.breakpoint_queries
        slot = state_find_slot(ui.store, sid)
        slot > 0 || continue
        @inbounds entry = ui.store.entries[slot]
        if entry.last_seen_frame == ui.frame_index && width_class(entry.last_rect.w, breakpoints) != previous
            ui_request_frame!(ui)
            break
        end
    end
    return nothing
end

"""
    is_focused(ui::UIContext, id::WidgetID) -> Bool

Return `true` if `id` (under the current ID scope) currently holds keyboard focus (`0 B` allocation).
"""
@inline is_focused(ui::UIContext, id::WidgetID)::Bool =
    ui.focus.focused_id.raw != UInt64(0) && ui.focus.focused_id == _scoped_id(ui, id)

"""
    is_focus_visible(ui::UIContext, id::WidgetID) -> Bool

Return whether a control in the current ID scope should draw a keyboard focus ring.
Pointer clicks hide the ring. Keyboard input or a focus request restores it.
Use [`is_focused`](@ref) for editing and key handling.
"""
@inline is_focus_visible(ui::UIContext, id::WidgetID)::Bool =
    ui.focus.show_ring && _keys_allowed(ui) && is_focused(ui, id)

"""
    request_focus!(ui::UIContext, id::WidgetID)

Request keyboard focus for `id` (under the current ID scope) in `ui.focus` (`0 B` allocation).
"""
@inline function request_focus!(ui::UIContext, id::WidgetID)::Nothing
    ui.focus.requested_focus = _scoped_id(ui, id)
    return nothing
end

"""
    clear_focus!(ui::UIContext)

Clear active keyboard focus in `ui.focus` (`0 B` allocation).
"""
@inline function clear_focus!(ui::UIContext)::Nothing
    ui.focus.focused_id = WIDGET_ID_NONE
    ui.focus.requested_focus = WIDGET_ID_NONE
    return nothing
end

@inline function _register_focusable!(ui::UIContext, sid::WidgetID)::Nothing
    (ui.disabled_depth > Int32(0) || !_keys_allowed(ui)) && return nothing
    f = ui.focus
    idx = Int(f.focus_count) + 1
    if idx > length(f.focus_order)
        resize!(f.focus_order, max(idx, length(f.focus_order) * 2))
    end
    @inbounds f.focus_order[idx] = sid
    f.focus_count = Int32(idx)
    return nothing
end

function _step_tab_focus!(ui::UIContext)::Nothing
    f = ui.focus
    if f.requested_focus.raw != UInt64(0)
        f.show_ring = true
        f.focused_id = f.requested_focus
        f.requested_focus = WIDGET_ID_NONE
    end
    if ui.input.mouse_clicked
        f.show_ring = false
    elseif ui.input.last_key != 0
        f.show_ring = true
    end
    prev_n = Int(f.prev_focus_count)
    if prev_n > 0 && ui.input.last_key == KEY_TAB
        back = (ui.input.key_mod & MOD_SHIFT) != UInt16(0)
        cur_idx = 0
        @inbounds for i in 1:prev_n
            if f.prev_focus_order[i] == f.focused_id
                cur_idx = i
                break
            end
        end
        next_idx = if cur_idx == 0
            back ? prev_n : 1
        elseif back
            cur_idx == 1 ? prev_n : (cur_idx - 1)
        else
            cur_idx == prev_n ? 1 : (cur_idx + 1)
        end
        @inbounds f.focused_id = f.prev_focus_order[next_idx]
    end
    f.focus_count = Int32(0)
    f.clicked_any_focusable = false
    return nothing
end

@inline function _hit_visible(ui::UIContext, r::Rect, mp::Vec2)::Bool
    ui.disabled_depth > Int32(0) && return false
    if ui.overlays.modal_active
        ui.in_modal || return false
        _over_dropdown(ui.overlays, mp) && return false
    elseif overlay_pointer_captured(ui.overlays)
        return false
    end
    (r.w <= 0.0f0 || r.h <= 0.0f0) && return false
    if ui.input_clip_depth > Int32(0)
        hit_test((@inbounds ui.input_clip_stack[ui.input_clip_depth]), mp) || return false
    end
    return hit_test(r, mp)
end

@inline _keys_allowed(ui::UIContext)::Bool =
    ui.disabled_depth <= Int32(0) && (!ui.overlays.modal_active || ui.in_modal)

"""
    ui_cursor(ui::UIContext) -> CursorKind

Return the [`CursorKind`](@ref) requested by Core widgets during the current frame (`0 B` allocation).
"""
@inline ui_cursor(ui::UIContext)::CursorKind = ui.cursor

"""
    ui_set_cursor!(ui::UIContext, c::CursorKind)

Request OS mouse cursor `c` for the current frame (`0 B` allocation).
"""
@inline function ui_set_cursor!(ui::UIContext, c::CursorKind)::Nothing
    ui.cursor = c
    return nothing
end

"""
    ui_caret_rect(ui::UIContext) -> Tuple{Rect, Bool}

Return `(rect, focused)` for the currently focused text input in logical/window pixels (`0 B` allocation).
When no text input is focused in the current frame, returns `(Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0), false)`.
"""
@inline function ui_caret_rect(ui::UIContext)::Tuple{Rect, Bool}
    return (ui.caret_rect, ui.caret_focused)
end

@inline function _ui_clear_ime!(ui::UIContext)::Nothing
    ui.ime_len = Int32(0)
    ui.ime_cursor = Int32(0)
    ui.ime_sel_len = Int32(0)
    ui.ime_owner = WIDGET_ID_NONE
    return nothing
end

function _ui_apply_ime!(ui::UIContext, sid::WidgetID, input::InputState)::Nothing
    n = min(Int(input.text_edit_len), length(ui.ime_buf))
    if n < Int(input.text_edit_len)
        @inbounds while n > 0 && (input.text_edit_buf[n + 1] & 0xc0) == 0x80
            n -= 1
        end
    end
    @inbounds for i in 1:n
        ui.ime_buf[i] = input.text_edit_buf[i]
    end
    n32 = Int32(n)
    c = clamp(input.text_edit_cursor, Int32(0), n32)
    @inbounds while c > Int32(0) && c < n32 && (ui.ime_buf[Int(c) + 1] & 0xc0) == 0x80
        c -= Int32(1)
    end
    e = clamp(c + max(input.text_edit_sel_len, Int32(0)), c, n32)
    @inbounds while e > c && e < n32 && (ui.ime_buf[Int(e) + 1] & 0xc0) == 0x80
        e -= Int32(1)
    end
    ui.ime_len = n32
    ui.ime_cursor = c
    ui.ime_sel_len = e - c
    ui.ime_owner = n32 > Int32(0) ? sid : WIDGET_ID_NONE
    return nothing
end

"""
    ui_request_frame!(ui::UIContext)

Request an immediate next frame under `--idle-wait` (for example from a live-plot render path) (`0 B` allocation).
"""
@inline function ui_request_frame!(ui::UIContext)::Nothing
    idx = _ui_frame_req_slot!(_side_key(ui))
    @inbounds _UI_FRAME_REQ_TABLE.req_now[idx] = true
    return nothing
end

"""
    ui_request_frame_after!(ui::UIContext, ms::Integer)

Request another frame after at most `ms` milliseconds under `--idle-wait` (`0 B` allocation).
Multiple calls within a frame keep the minimum requested delay; values `<= 0` request an immediate frame.
"""
@inline function ui_request_frame_after!(ui::UIContext, ms::Integer)::Nothing
    clamped = ms <= 0 ? Int32(0) : (ms > Int(typemax(Int32)) ? typemax(Int32) : Int32(ms))
    idx = _ui_frame_req_slot!(_side_key(ui))
    t = _UI_FRAME_REQ_TABLE
    @inbounds begin
        cur = t.req_after_ms[idx]
        t.req_after_ms[idx] = (cur < Int32(0) || clamped < cur) ? clamped : cur
    end
    return nothing
end

"""
    ui_needs_redraw(ui::UIContext) -> Bool

Return `true` when active hover/press transitions, tooltip dwell timers, or frame requests require another frame
under `--idle-wait` (`0 B` allocation).
"""
@inline function ui_needs_redraw(ui::UIContext)::Bool
    return ui.animating || _ui_frame_req_now(ui) || _ui_frame_req_after_ms(ui) == Int32(0)
end

"""
    ui_is_disabled(ui::UIContext) -> Bool

Return `true` if `ui` is currently inside a [`begin_disabled!`](@ref) scope (`0 B` allocation).
"""
@inline ui_is_disabled(ui::UIContext)::Bool = ui.disabled_depth > Int32(0)

"""
    begin_disabled!(ui::UIContext, disabled::Bool = true)

Begin a scoped disabled region; widgets emitted before [`end_disabled!`](@ref) render dimmed
and ignore pointer/keyboard input and focus (`0 B` allocation).
"""
function begin_disabled!(ui::UIContext, disabled::Bool = true)::Nothing
    d = Int(ui.disabled_len) + 1
    if d > length(ui.disabled_stack)
        resize!(ui.disabled_stack, max(d, length(ui.disabled_stack) * 2))
    end
    @inbounds ui.disabled_stack[d] = disabled
    ui.disabled_len = Int32(d)
    disabled && (ui.disabled_depth += Int32(1))
    ui.layout.disabled_active = ui.disabled_depth > Int32(0)
    return nothing
end

"""
    end_disabled!(ui::UIContext)

Close the matching [`begin_disabled!`](@ref) scope (`0 B` allocation).
"""
function end_disabled!(ui::UIContext)::Nothing
    d = Int(ui.disabled_len)
    d <= 0 && return nothing
    was_dis = @inbounds ui.disabled_stack[d]
    ui.disabled_len = Int32(d - 1)
    was_dis && ui.disabled_depth > Int32(0) && (ui.disabled_depth -= Int32(1))
    ui.layout.disabled_active = ui.disabled_depth > Int32(0)
    return nothing
end

@inline function _push_input_clip!(ui::UIContext, r::Rect, root::Bool = false)::Nothing
    d = Int(ui.input_clip_depth)
    eff = !root && d > 0 ? _intersect_rect((@inbounds ui.input_clip_stack[d]), r) : r
    nd = d + 1
    if nd > length(ui.input_clip_stack)
        resize!(ui.input_clip_stack, max(nd, length(ui.input_clip_stack) * 2))
    end
    @inbounds ui.input_clip_stack[nd] = eff
    ui.input_clip_depth = Int32(nd)
    return nothing
end

@inline function _pop_input_clip!(ui::UIContext)::Nothing
    if ui.input_clip_depth > Int32(0)
        ui.input_clip_depth -= Int32(1)
    end
    return nothing
end

const _MAX_UI_DT = 1.0f0

@inline function _sanitize_dt(dt::Float32)::Float32
    (isfinite(dt) && dt > 0.0f0) || return 0.0f0
    return dt > _MAX_UI_DT ? _MAX_UI_DT : dt
end

@inline function _advance_time_s(t::Float64, dt::Float32)::Float64
    (isfinite(dt) && dt > 0.0f0) || return t
    return (isfinite(t) ? t : 0.0) + Float64(dt)
end

function _overlay_hits_ctx_target(ui::UIContext, mp::Vec2)::Bool
    q = ui.overlays
    n = Int(q.prev_ctx_target_count)
    @inbounds for i in 1:n
        r = widget_rect(ui, q.prev_ctx_target_ids[i])
        if r.w > 0.0f0 && hit_test(r, mp)
            return true
        end
    end
    return false
end

"""
    begin_frame!(ui::UIContext, viewport::Rect, dt::Float32)

Begin an immediate-mode UI frame in `ui` over `viewport` with delta time `dt` seconds (`0 B/frame`).
Non-finite or negative `dt` is clamped to `0.0f0`, and large `dt` is capped at `1.0f0`.
Pair with [`end_frame!`](@ref) (or [`end_base!`](@ref) + [`end_overlays!`](@ref)).
"""
function begin_frame!(ui::UIContext, viewport::Rect, dt::Float32)::Nothing
    reset_layout_buffer!(ui.layout)
    ui.id_depth = Int32(0)
    ui.input_clip_depth = Int32(0)
    ui.in_modal = false
    ui.style_depth = Int32(0)
    ui.form_depth = Int32(0)
    ui.tree_depth = Int32(0)
    ui.cursor = CURSOR_ARROW
    ui.caret_focused = false
    ui.caret_rect = Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    ui.disabled_len = Int32(0)
    ui.disabled_depth = Int32(0)
    ui.animating = false
    _ui_frame_req_reset!(ui)
    ui.frame_index += UInt32(1)
    sdt = _sanitize_dt(dt)
    ui.dt = sdt
    ui.time_s = _advance_time_s(ui.time_s, sdt)
    ui.tab_closed_idx = Int32(0)
    ui.tab_swap_from = Int32(0)
    ui.tab_swap_to = Int32(0)
    ui.viewport = viewport
    ui.hot_id = WIDGET_ID_NONE
    if !ui.input.mouse_down
        ui.active_id = WIDGET_ID_NONE
    end
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    overlay_begin_frame!(ui.overlays, mp)
    # Early-latch key capture from the previous frame's recorded context targets.
    # Limitation: can disagree with `opened_now` for one frame when a target is first
    # added/removed, disabled depth toggles, or `ui_code_editor!` toggles its find bar.
    if !ui.overlays.modal_active && ui.input.mouse_right_clicked && _overlay_hits_ctx_target(ui, mp)
        ui.overlays.menu_keys_captured = true
        ui.overlays.ctx_menu_prev_active = true
    end
    _step_tab_focus!(ui)
    if ui.ime_owner != WIDGET_ID_NONE && ui.focus.focused_id != ui.ime_owner
        _ui_clear_ime!(ui)
    end
    root = _make_node(NODE_ZSTACK)
    idx = push_node!(ui.layout, root)
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    end_base!(ui::UIContext, list::DrawList)

Resolve the layout tree and emit base-layer [`DrawCommand`](@ref)s into `list` without yet emitting
overlays (`0 B/frame`). Call [`end_overlays!`](@ref) after any custom base-layer drawing.
"""
function end_base!(ui::UIContext, list::DrawList)::Nothing
    _pop_parent!(ui.layout)
    f = ui.focus
    q = ui.overlays
    if q.popover_owner != WIDGET_ID_NONE && q.popover_frame != ui.frame_index
        f.focused_id = q.popover_return
        f.clicked_any_focusable = true
        q.popover_owner = WIDGET_ID_NONE
    end
    if ui.input.mouse_clicked && !f.clicked_any_focusable && f.requested_focus == WIDGET_ID_NONE
        f.focused_id = WIDGET_ID_NONE
    end
    if ui.ime_owner != WIDGET_ID_NONE && f.focused_id != ui.ime_owner
        _ui_clear_ime!(ui)
    end
    cnt = Int(f.focus_count)
    if cnt > length(f.prev_focus_order)
        resize!(f.prev_focus_order, max(cnt, length(f.prev_focus_order) * 2))
    end
    @inbounds for i in 1:cnt
        f.prev_focus_order[i] = f.focus_order[i]
    end
    f.prev_focus_count = f.focus_count
    ui.dev.enabled ? resolve_layout_dev!(ui) : resolve_layout!(ui.layout, ui.viewport, ui.atlas, ui.theme)
    emit_layout!(list, ui)
    ui.layout.reveal_invalid && _reveal_invalid!(ui)
    _check_breakpoints!(ui)
    return nothing
end

"""
    end_overlays!(ui::UIContext, list::DrawList)

Emit `Z_POPUP` and `Z_MODAL` overlay items (plus Dev Mode overlay if enabled) into `list` (`0 B/frame`).
"""
function end_overlays!(ui::UIContext, list::DrawList)::Nothing
    if ui.drag.active && ui.drag.dragging && ui.input.mouse_down && !isempty(ui.drag_preview)
        th = ui.theme
        pw = max(measure_text_width(ui.atlas, ui.drag_preview, th.font_sm) + 16.0f0, 48.0f0)
        pr = Rect(ui.input.mouse_x + 12.0f0, ui.input.mouse_y + 12.0f0, pw, 26.0f0)
        overlay_push_tooltip!(ui.overlays, ui.drag.source_id, pr, ui.drag_preview, th.font_sm, with_alpha(th.surface, 0xe8), th.text)
    end
    emit_overlays!(list, ui.overlays, ui.atlas, ui.theme, ui.tokens)
    overlay_end_frame_sync!(ui.overlays)
    if ui.drag.active && !ui.input.mouse_down
        ui.drag = _empty_drag_payload()
        ui.drag_preview = ""
    end
    return nothing
end

"""
    end_frame!(ui::UIContext, list::DrawList)

Finish the immediate-mode UI frame by calling [`end_base!`](@ref) followed by [`end_overlays!`](@ref) (`0 B/frame`).
"""
function end_frame!(ui::UIContext, list::DrawList)::Nothing
    end_base!(ui, list)
    end_overlays!(ui, list)
    return nothing
end

@inline _opt_scoped_id(ui::UIContext, id::WidgetID)::WidgetID =
    id.raw == UInt64(0) ? WIDGET_ID_NONE : _scoped_id(ui, id)

"""
    begin_hstack!(ui::UIContext; gap = 8.0f0, padding = Edges(0.0f0), align = ALIGN_STRETCH, weight = 0.0f0, width = 0.0f0, height = 0.0f0, bg = ColorRGBA(0x00000000), border = ColorRGBA(0x00000000))

Open a horizontal stack layout container. Must be closed with [`end_container!`](@ref).
"""
function begin_hstack!(ui::UIContext; gap::Float32 = density_metrics(ui).spacing, padding::Edges = Edges(0.0f0),
                       align::Align = ALIGN_STRETCH, weight::Float32 = 0.0f0,
                       width::Float32 = 0.0f0, height::Float32 = 0.0f0,
                       id::WidgetID = WIDGET_ID_NONE)::Nothing
    idx = push_node!(ui.layout, _make_node(
        NODE_HSTACK; align = align, gap = gap, padding = padding,
        id = _opt_scoped_id(ui, id), weight = weight, fixed_w = width, fixed_h = height
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    begin_vstack!(ui::UIContext; gap = 8.0f0, padding = Edges(0.0f0), align = ALIGN_STRETCH, weight = 0.0f0, width = 0.0f0, height = 0.0f0, bg = ColorRGBA(0x00000000), border = ColorRGBA(0x00000000))

Open a vertical stack layout container. Must be closed with [`end_container!`](@ref).
"""
function begin_vstack!(ui::UIContext; gap::Float32 = density_metrics(ui).spacing, padding::Edges = Edges(0.0f0),
                       align::Align = ALIGN_STRETCH, weight::Float32 = 0.0f0,
                       width::Float32 = 0.0f0, height::Float32 = 0.0f0,
                       id::WidgetID = WIDGET_ID_NONE)::Nothing
    idx = push_node!(ui.layout, _make_node(
        NODE_VSTACK; align = align, gap = gap, padding = padding,
        id = _opt_scoped_id(ui, id), weight = weight, fixed_w = width, fixed_h = height
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    begin_wrap!(ui::UIContext; gap = 6.0f0, row_gap = 6.0f0, padding = Edges(0.0f0), weight = 0.0f0, width = 0.0f0)

Open a flow-wrapping layout container (`NODE_WRAP`) that wraps children onto new rows when width is exceeded (`0 B/frame`).
Must be closed with [`end_wrap!`](@ref).
"""
function begin_wrap!(ui::UIContext; gap::Float32 = ui.tokens.space_sm, row_gap::Float32 = ui.tokens.space_sm,
                     padding::Edges = Edges(0.0f0), weight::Float32 = 0.0f0,
                     width::Float32 = 0.0f0, id::WidgetID = WIDGET_ID_NONE)::Nothing
    idx = push_node!(ui.layout, _make_node(
        NODE_WRAP; gap = gap, padding = padding, id = _opt_scoped_id(ui, id),
        weight = weight, fixed_w = width, aux = row_gap
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    end_wrap!(ui::UIContext)

Close the open [`begin_wrap!`](@ref) container by calling [`end_container!`](@ref) (`0 B` allocation).
"""
@inline end_wrap!(ui::UIContext)::Nothing = end_container!(ui)

"""
    begin_zstack!(ui::UIContext; padding = Edges(0.0f0), weight = 0.0f0, width = 0.0f0, height = 0.0f0)

Open an overlapping Z-stack layout container. Must be closed with [`end_container!`](@ref).
"""
function begin_zstack!(ui::UIContext; padding::Edges = Edges(0.0f0), weight::Float32 = 0.0f0,
                       width::Float32 = 0.0f0, height::Float32 = 0.0f0,
                       id::WidgetID = WIDGET_ID_NONE)::Nothing
    idx = push_node!(ui.layout, _make_node(
        NODE_ZSTACK; padding = padding, id = _opt_scoped_id(ui, id),
        weight = weight, fixed_w = width, fixed_h = height
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    begin_page!(ui, id; overflow=PAGE_CLIP, gap=density_metrics(ui).spacing, ...)

Open a root page with the sizing keywords of [`page_geometry`](@ref) and return
its geometry. Children form a vertical stack. Select `PAGE_SCROLL` for a
vertically scrolling body. Close with [`end_page!`](@ref) before drawing
persistent navigation or opening overlays.
"""
function begin_page!(ui::UIContext, id::WidgetID; overflow::PageOverflow = PAGE_CLIP,
                     gap::Float32 = density_metrics(ui).spacing, reserved::Edges = Edges(0f0),
                     padding::Union{Edges,NTuple{4,Edges}} = Edges(0f0),
                     breakpoints::Breakpoints = Breakpoints(), limits::SizeLimits = SizeLimits(),
                     width::Float32 = ui.viewport.w, height::Float32 = ui.viewport.h)
    ui.layout.stack_depth == 1 || throw(ArgumentError("begin_page! requires the frame root"))
    v = ui.viewport
    page = page_geometry(v; reserved, padding, breakpoints, limits, width, height)
    r = page.bounds
    left, top = r.x - v.x, r.y - v.y
    begin_zstack!(ui; padding = Edges(top, v.w - left - r.w, v.h - top - r.h, left))
    if overflow == PAGE_SCROLL
        _begin_scroll!(ui, id, r; padding = Edges(0f0), gap)
    else
        idx = push_node!(ui.layout, _make_node(NODE_VSTACK; flags = NODE_FLAG_CLIP,
                                              id = _opt_scoped_id(ui, id), gap))
        _push_parent!(ui.layout, idx)
        _push_input_clip!(ui, r)
    end
    return page
end

"""Close the clipped or scrolling body and its page positioning stack."""
function end_page!(ui::UIContext)::Nothing
    _pop_input_clip!(ui)
    end_container!(ui)
    end_container!(ui)
    return nothing
end

"""
    begin_free_canvas!(ui::UIContext; padding = Edges(0.0f0), weight = 1.0f0, width = 0.0f0, height = 0.0f0, bg = ColorRGBA(0x00000000), border = ColorRGBA(0x00000000))

Open a free-positioning canvas container whose children are placed via [`begin_free_item!`](@ref).
Must be closed with [`end_container!`](@ref).
"""
function begin_free_canvas!(ui::UIContext; padding::Edges = Edges(0.0f0),
                            width::Float32 = 300.0f0, height::Float32 = 200.0f0,
                            weight::Float32 = 1.0f0, id::WidgetID = WIDGET_ID_NONE)::Nothing
    idx = push_node!(ui.layout, _make_node(
        NODE_FREE_CANVAS; padding = padding, id = _opt_scoped_id(ui, id),
        min_w = width, min_h = height, weight = weight
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    begin_free_item!(ui::UIContext, rel_x::Float32, rel_y::Float32, w::Float32, h::Float32)

Position a child container at `(rel_x, rel_y)` with size `(w, h)` inside a [`begin_free_canvas!`](@ref).
Must be closed with [`end_container!`](@ref).
"""
function begin_free_item!(ui::UIContext, rel_x::Float32, rel_y::Float32,
                          w::Float32, h::Float32; id::WidgetID = WIDGET_ID_NONE)::Nothing
    idx = push_node!(ui.layout, _make_node(
        NODE_FREE_ITEM; id = _opt_scoped_id(ui, id),
        fixed_w = max(w, 0.0f0), fixed_h = max(h, 0.0f0),
        value = rel_x, aux = rel_y
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    begin_panel!(ui::UIContext, title::String; padding = Edges(14.0f0), gap = 8.0f0, weight = 0.0f0, width = 0.0f0, height = 0.0f0, bg = ui.theme.surface, border = ui.theme.border)

Open a titled surface panel container. Must be closed with [`end_container!`](@ref).
"""
function begin_panel!(ui::UIContext, title::String; padding::Edges = Edges(ui.tokens.space_lg),
                      gap::Float32 = 10.0f0, weight::Float32 = 0.0f0,
                      width::Float32 = 0.0f0, height::Float32 = 0.0f0,
                      id::WidgetID = WIDGET_ID_NONE)::Nothing
    tidx = push_str!(ui.layout, title)
    th = ui.theme
    idx = push_node!(ui.layout, _make_node(
        NODE_PANEL; gap = gap, padding = padding, id = _opt_scoped_id(ui, id), weight = weight,
        fixed_w = width, fixed_h = height, text_idx = tidx,
        radius = th.radius_md, color_bg = th.surface,
        color_border = th.border, color_text = th.text
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    end_container!(ui::UIContext)

Close the innermost open layout container (`0 B` allocation).
"""
@inline function end_container!(ui::UIContext)::Nothing
    if ui.layout.stack_depth > Int32(0)
        pidx = @inbounds ui.layout.parent_stack[ui.layout.stack_depth]
        if pidx > Int32(0) && (@inbounds ui.layout.nodes[pidx].kind) == NODE_FORM
            ui.form_depth > Int32(0) && (ui.form_depth -= Int32(1))
        end
    end
    _pop_parent!(ui.layout)
    return nothing
end

"""
    begin_grid!(ui::UIContext, cols::Int; gap = 8.0f0, padding = Edges(0.0f0), row_height = 0.0f0, weight = 0.0f0, width = 0.0f0, height = 0.0f0, id = WIDGET_ID_NONE)

Open a uniform `cols`-column grid layout container. Must be closed with [`end_container!`](@ref).
There is no `bg` or `border` keyword. `row_height` and `id` are keywords. `cols` is positional.
"""
function begin_grid!(ui::UIContext, cols::Int; gap::Float32 = density_metrics(ui).spacing, padding::Edges = Edges(0.0f0),
                     row_height::Float32 = 0.0f0, weight::Float32 = 0.0f0,
                     width::Float32 = 0.0f0, height::Float32 = 0.0f0,
                     id::WidgetID = WIDGET_ID_NONE)::Nothing
    idx = push_node!(ui.layout, _make_node(
        NODE_GRID; gap = gap, padding = padding, id = _opt_scoped_id(ui, id), weight = weight,
        fixed_w = width, fixed_h = height, tb_idx = Int32(max(cols, 1)), aux = row_height
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    begin_responsive_grid!(ui::UIContext; min_column_width, max_columns = typemax(Int32), gap = density_metrics(ui).spacing, padding = Edges(0f0), row_height = 0f0, weight = 0f0, width = 0f0, height = 0f0, id = WIDGET_ID_NONE)

Open an equal-width grid. Close it with [`end_container!`](@ref). The assigned
width after padding determines how many columns fit, including the gaps.
Widths are logical pixels. A narrow container gets one shrinking column.
The last row keeps the same cell width as a full row. Rows use their tallest
child unless a positive `row_height` is supplied. Use `weight = 1f0` to take
the remaining width of a horizontal stack.

A nonpositive or nonfinite minimum selects one column. Use [`begin_grid!`](@ref)
when the column count must stay fixed.
"""
function begin_responsive_grid!(ui::UIContext; min_column_width::Float32,
                                max_columns::Int = Int(typemax(Int32)),
                                gap::Float32 = density_metrics(ui).spacing, padding::Edges = Edges(0f0),
                                row_height::Float32 = 0f0, weight::Float32 = 0f0,
                                width::Float32 = 0f0, height::Float32 = 0f0,
                                id::WidgetID = WIDGET_ID_NONE)::Nothing
    minimum = _wrap_nonneg(min_column_width)
    limit = minimum > 0f0 ? clamp(max_columns, 1, Int(typemax(Int32))) : 1
    idx = push_node!(ui.layout, _make_node(
        NODE_GRID; value = minimum, tb_idx = Int32(limit), aux = _wrap_nonneg(row_height),
        gap = _wrap_nonneg(gap), padding = padding, id = _opt_scoped_id(ui, id),
        weight = weight, fixed_w = width, fixed_h = height
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    begin_grid_cell!(ui; span=1, id=WIDGET_ID_NONE, gap, padding)

Open a vertical stack occupying consecutive tracks of the parent grid.
A cell that cannot fit starts a new row. A span larger than the grid fills
one row. Close with [`end_container!`](@ref).
"""
function begin_grid_cell!(ui::UIContext; span::Int = 1, id::WidgetID = WIDGET_ID_NONE,
                          gap::Float32 = density_metrics(ui).spacing, padding::Edges = Edges(0f0))::Nothing
    idx = push_node!(ui.layout, _make_node(NODE_VSTACK; id = _opt_scoped_id(ui, id),
        gap = _wrap_nonneg(gap), padding, tb_idx = Int32(clamp(span, 1, Int(typemax(Int32))))))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    begin_reflow!(ui; stack_below, gap, padding, align=ALIGN_STRETCH, weight=0f0, id=WIDGET_ID_NONE)

Open a row that becomes a column below the specified inner width, in the
current frame. Child weights distribute horizontal room in the row. Stacked
children use their measured heights. Close with [`end_container!`](@ref).
"""
function begin_reflow!(ui::UIContext; stack_below::Float32, gap::Float32 = density_metrics(ui).spacing,
                       padding::Edges = Edges(0f0), align::Align = ALIGN_STRETCH,
                       weight::Float32 = 0f0, id::WidgetID = WIDGET_ID_NONE)::Nothing
    idx = push_node!(ui.layout, _make_node(NODE_HSTACK; value = _wrap_nonneg(stack_below),
        id = _opt_scoped_id(ui, id), gap = _wrap_nonneg(gap), padding, align, weight))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    begin_form!(ui::UIContext; label_width = 130.0f0, gap = 6.0f0, padding = Edges(4.0f0), weight = 0.0f0, id = WIDGET_ID_NONE)

Open a two-column key/value form container with fixed `label_width`. Must be closed with [`end_form!`](@ref).
There is no `width` or `height` keyword. `id` is a keyword. `padding` defaults to `Edges(4.0f0)`.
"""
function begin_form!(ui::UIContext; label_width::Float32 = 130.0f0, gap::Float32 = ui.tokens.space_sm,
                     padding::Edges = Edges(ui.tokens.space_xs), weight::Float32 = 0.0f0,
                     id::WidgetID = WIDGET_ID_NONE)::Nothing
    d = Int(ui.form_depth) + 1
    if d > length(ui.form_label_stack)
        resize!(ui.form_label_stack, max(d, length(ui.form_label_stack) * 2))
    end
    @inbounds ui.form_label_stack[d] = label_width
    ui.form_depth = Int32(d)
    idx = push_node!(ui.layout, _make_node(
        NODE_FORM; align = ALIGN_STRETCH, gap = gap, padding = padding,
        id = _opt_scoped_id(ui, id), weight = weight
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    end_form!(ui::UIContext)

Close the open [`begin_form!`](@ref) container (`0 B` allocation).
"""
@inline function end_form!(ui::UIContext)::Nothing
    end_container!(ui)
    return nothing
end

"""
    begin_form_row!(ui::UIContext, label::String; height = 0.0f0, label_align = ui.tokens.form_label_align)

Open a labeled row inside [`begin_form!`](@ref). Must be closed with [`end_form_row!`](@ref).
"""
function begin_form_row!(ui::UIContext, label::String; height::Float32 = 0.0f0,
                         label_align::TextAlign = ui.tokens.form_label_align)::Nothing
    lw = ui.form_depth > Int32(0) ? (@inbounds ui.form_label_stack[ui.form_depth]) : 130.0f0
    begin_hstack!(ui; gap = density_metrics(ui).spacing, align = ALIGN_CENTER, height = height)
    tidx = push_str!(ui.layout, label)
    push_node!(ui.layout, _make_node(
        NODE_LABEL; fixed_w = lw, min_w = lw, text_idx = tidx,
        text_align = _pack_text_align(label_align),
        font_size = ui.theme.font_sm, color_text = ui.theme.text_muted
    ))
    return nothing
end

"""
    end_form_row!(ui::UIContext)

Close the open [`begin_form_row!`](@ref) row (`0 B` allocation).
"""
@inline function end_form_row!(ui::UIContext)::Nothing
    end_container!(ui)
    return nothing
end

"""
    begin_field!(ui, label; gap = ui.tokens.space_xs)

Open a stacked field. Emit the control after its label, then call
[`end_field!`](@ref). The first enabled tab stop in the field receives focus
when navigating to an error.
"""
function begin_field!(ui::UIContext, label::String; gap::Float32 = ui.tokens.space_xs)::Nothing
    # Save the start of this field's slice of the scoped tab order.
    idx = push_node!(ui.layout, _make_node(
        NODE_VSTACK; flags = NODE_FLAG_FIELD, align = ALIGN_STRETCH, gap, tb_idx = ui.focus.focus_count
    ))
    _push_parent!(ui.layout, idx)
    ui_label!(ui, label; bold = true)
    return nothing
end

"""
    end_field!(ui; hint = "", error = "", message_width = 240f0)

Close a [`begin_field!`](@ref) group. A nonempty error replaces the hint.
Supply a wrapping width no wider than the available content area.
"""
function end_field!(ui::UIContext; hint::String = "", error::String = "",
                    message_width::Float32 = 240f0)::Nothing
    buf = ui.layout
    idx = buf.parent_stack[buf.stack_depth]
    invalid = !isempty(error)
    if invalid
        field = buf.nodes[idx]
        buf.nodes[idx] = _with_meas_and_value(field, field.meas_w, field.meas_h, 1f0)
    end
    if invalid && buf.first_invalid == 0 && ui.focus.focus_count > buf.nodes[idx].tb_idx
        buf.first_invalid = idx
    end
    message = invalid ? error : hint
    if !isempty(message)
        ui_text_wrapped!(ui, message; width = message_width,
                         color = invalid ? ui.theme.danger : ui.theme.text_muted)
    end
    end_container!(ui)
    return nothing
end

"""
    focus_first_invalid!(ui) -> Bool

Call once on submission after closing the fields. Queue keyboard focus and
vertical scroll reveal for the first invalid field with an enabled tab stop
in this frame. Return false if there is no such field.
"""
function focus_first_invalid!(ui::UIContext)::Bool
    buf = ui.layout
    idx = buf.first_invalid
    idx == 0 && return false
    ui.focus.requested_focus = ui.focus.focus_order[buf.nodes[idx].tb_idx + 1]
    buf.reveal_invalid = true
    ui_request_frame!(ui)
    return true
end

function _reveal_in_scroll!(ui::UIContext, n::LayoutNode, target::Rect)::Rect
    slot = state_find_slot(ui.store, n.id)
    slot <= 0 && return target
    e = ui.store.entries[slot]
    view = _inset_rect(n.rect, n.padding)
    # Prefer the label when the entire field cannot fit.
    dy = if target.y < view.y || target.h > view.h
        target.y - view.y
    else
        max(0f0, target.y + target.h - (view.y + view.h))
    end
    sy = clamp(n.aux + dy, 0f0, max(0f0, n.value - n.rect.h))
    state_update_scroll!(ui.store, n.id, e.scroll_x, sy, e.drag_offset, e.flags, ui.frame_index)
    moved = Rect(target.x, target.y + n.aux - sy, target.w, target.h)
    return _intersect_rect(moved, view)
end

function _reveal_invalid!(ui::UIContext)::Nothing
    nodes = ui.layout.nodes
    field = nodes[ui.layout.first_invalid]
    target = field.rect
    idx = field.parent
    while idx > 0
        n = nodes[idx]
        if n.kind == NODE_SCROLL
            target = _reveal_in_scroll!(ui, n, target)
        end
        idx = n.parent
    end
    return nothing
end

@inline function _refresh_tokens_for_style(old_th::Theme, new_th::Theme, old_tk::ThemeTokens)::ThemeTokens
    od = theme_tokens(old_th)
    nd = theme_tokens(new_th)
    return ThemeTokens(
        old_tk.surface_elevated == od.surface_elevated ? nd.surface_elevated : old_tk.surface_elevated,
        old_tk.surface_overlay == od.surface_overlay ? nd.surface_overlay : old_tk.surface_overlay,
        old_tk.accent_subtle == od.accent_subtle ? nd.accent_subtle : old_tk.accent_subtle,
        old_tk.danger_hover == od.danger_hover ? nd.danger_hover : old_tk.danger_hover,
        old_tk.danger_active == od.danger_active ? nd.danger_active : old_tk.danger_active,
        old_tk.on_accent == od.on_accent ? nd.on_accent : old_tk.on_accent,
        old_tk.on_danger == od.on_danger ? nd.on_danger : old_tk.on_danger,
        old_tk.space_xs, old_tk.space_sm, old_tk.space_md, old_tk.space_lg,
        old_tk.radius_lg == od.radius_lg ? nd.radius_lg : old_tk.radius_lg,
        old_tk.shadow_color, old_tk.shadow_blur_sm, old_tk.shadow_blur_md, old_tk.shadow_blur_lg,
        old_tk.glow_color == od.glow_color ? nd.glow_color : old_tk.glow_color,
        old_tk.glow_blur,
        old_tk.focus_ring_width,
        old_tk.anim_speed, old_tk.button_text_align, old_tk.form_label_align, old_tk.density
    )
end

@inline function _push_style_raw!(ui::UIContext, th::Theme)::Nothing
    d = Int(ui.style_depth) + 1
    if d > length(ui.style_stack)
        old = length(ui.style_stack)
        resize!(ui.style_stack, max(d, old * 2))
        @inbounds for k in (old + 1):length(ui.style_stack)
            ui.style_stack[k] = ui.theme
        end
    end
    if d > length(ui.tokens_stack)
        old = length(ui.tokens_stack)
        resize!(ui.tokens_stack, max(d, old * 2))
        @inbounds for k in (old + 1):length(ui.tokens_stack)
            ui.tokens_stack[k] = ui.tokens
        end
    end
    old_th = ui.theme
    @inbounds ui.style_stack[d] = old_th
    @inbounds ui.tokens_stack[d] = ui.tokens
    ui.style_depth = Int32(d)
    ui.theme = th
    ui.tokens = _refresh_tokens_for_style(old_th, th, ui.tokens)
    return nothing
end

"""
    push_style!(ui::UIContext; bg = ..., surface = ..., border = ..., accent = ..., text = ..., font_sm = ..., font_md = ..., font_lg = ...)

Temporarily override selected [`Theme`](@ref) fields on `ui`'s style stack.
Must be paired with [`pop_style!`](@ref).
"""
function push_style!(ui::UIContext;
                     bg::ColorRGBA = ui.theme.bg,
                     surface::ColorRGBA = ui.theme.surface,
                     surface_alt::ColorRGBA = ui.theme.surface_alt,
                     border::ColorRGBA = ui.theme.border,
                     border_focus::ColorRGBA = ui.theme.border_focus,
                     accent::ColorRGBA = ui.theme.accent,
                     accent_hover::ColorRGBA = ui.theme.accent_hover,
                     accent_active::ColorRGBA = ui.theme.accent_active,
                     accent_alt::ColorRGBA = ui.theme.accent_alt,
                     accent_alt_hover::ColorRGBA = ui.theme.accent_alt_hover,
                     accent_alt_active::ColorRGBA = ui.theme.accent_alt_active,
                     text::ColorRGBA = ui.theme.text,
                     text_muted::ColorRGBA = ui.theme.text_muted,
                     success::ColorRGBA = ui.theme.success,
                     warning::ColorRGBA = ui.theme.warning,
                     danger::ColorRGBA = ui.theme.danger,
                     radius_sm::Float32 = ui.theme.radius_sm,
                     radius_md::Float32 = ui.theme.radius_md,
                     border_width::Float32 = ui.theme.border_width,
                     font_sm::Float32 = ui.theme.font_sm,
                     font_md::Float32 = ui.theme.font_md,
                     font_lg::Float32 = ui.theme.font_lg,
                     panel_header_h::Float32 = ui.theme.panel_header_h)::Nothing
    return _push_style_raw!(ui, Theme(
        bg, surface, surface_alt, border, border_focus,
        accent, accent_hover, accent_active,
        accent_alt, accent_alt_hover, accent_alt_active,
        text, text_muted, success, warning, danger,
        radius_sm, radius_md, border_width,
        font_sm, font_md, font_lg, panel_header_h
    ))
end

"""
    push_theme!(ui::UIContext, th::Theme)
    push_theme!(ui::UIContext, th::Theme, tk::ThemeTokens)

Push the current [`Theme`](@ref) and [`ThemeTokens`](@ref) onto `ui`'s style stack and activate `th` with `theme_tokens(th)` (or explicit `tk`).
Must be paired with [`pop_style!`](@ref) (`0 B` steady-state allocation).
"""
function push_theme!(ui::UIContext, th::Theme, tk::ThemeTokens)::Nothing
    d = Int(ui.style_depth) + 1
    if d > length(ui.style_stack)
        old = length(ui.style_stack)
        resize!(ui.style_stack, max(d, old * 2))
        @inbounds for k in (old + 1):length(ui.style_stack)
            ui.style_stack[k] = ui.theme
        end
    end
    if d > length(ui.tokens_stack)
        old = length(ui.tokens_stack)
        resize!(ui.tokens_stack, max(d, old * 2))
        @inbounds for k in (old + 1):length(ui.tokens_stack)
            ui.tokens_stack[k] = ui.tokens
        end
    end
    @inbounds ui.style_stack[d] = ui.theme
    @inbounds ui.tokens_stack[d] = ui.tokens
    ui.style_depth = Int32(d)
    ui.theme = th
    ui.tokens = tk
    return nothing
end

@inline push_theme!(ui::UIContext, th::Theme)::Nothing = push_theme!(ui, th, with_tokens(theme_tokens(th); density = ui.tokens.density))

"""
    pop_style!(ui::UIContext)

Restore the previous [`Theme`](@ref) and [`ThemeTokens`](@ref) pushed by [`push_style!`](@ref) or [`push_theme!`](@ref) (`0 B` allocation).
"""
function pop_style!(ui::UIContext)::Nothing
    if ui.style_depth > Int32(0)
        @inbounds ui.theme = ui.style_stack[ui.style_depth]
        @inbounds ui.tokens = ui.tokens_stack[ui.style_depth]
        ui.style_depth -= Int32(1)
    end
    return nothing
end

"""
    with_style!(f::F, ui::UIContext; kwargs...) where {F}
    with_style!(f::F, ui::UIContext, overrides::NamedTuple) where {F}

Execute `f()` with temporary [`Theme`](@ref) overrides via [`push_style!`](@ref),
guaranteed to restore via [`pop_style!`](@ref) even on early return or exception (`0 B` single, nested, and early return).
For closures that mutate local variables (`hits += 1`, which Julia lowers to `Core.Box` across `try ... finally`),
prefer [`@with_style`](@ref) or [`push_style!`](@ref)/[`pop_style!`](@ref) for `0 B`.
"""
@inline function with_style!(f::F, ui::UIContext;
                             bg::ColorRGBA = ui.theme.bg,
                             surface::ColorRGBA = ui.theme.surface,
                             surface_alt::ColorRGBA = ui.theme.surface_alt,
                             border::ColorRGBA = ui.theme.border,
                             border_focus::ColorRGBA = ui.theme.border_focus,
                             accent::ColorRGBA = ui.theme.accent,
                             accent_hover::ColorRGBA = ui.theme.accent_hover,
                             accent_active::ColorRGBA = ui.theme.accent_active,
                             accent_alt::ColorRGBA = ui.theme.accent_alt,
                             accent_alt_hover::ColorRGBA = ui.theme.accent_alt_hover,
                             accent_alt_active::ColorRGBA = ui.theme.accent_alt_active,
                             text::ColorRGBA = ui.theme.text,
                             text_muted::ColorRGBA = ui.theme.text_muted,
                             success::ColorRGBA = ui.theme.success,
                             warning::ColorRGBA = ui.theme.warning,
                             danger::ColorRGBA = ui.theme.danger,
                             radius_sm::Float32 = ui.theme.radius_sm,
                             radius_md::Float32 = ui.theme.radius_md,
                             border_width::Float32 = ui.theme.border_width,
                             font_sm::Float32 = ui.theme.font_sm,
                             font_md::Float32 = ui.theme.font_md,
                             font_lg::Float32 = ui.theme.font_lg,
                             panel_header_h::Float32 = ui.theme.panel_header_h) where {F}
    _push_style_raw!(ui, Theme(
        bg, surface, surface_alt, border, border_focus,
        accent, accent_hover, accent_active,
        accent_alt, accent_alt_hover, accent_alt_active,
        text, text_muted, success, warning, danger,
        radius_sm, radius_md, border_width,
        font_sm, font_md, font_lg, panel_header_h
    ))
    try
        return f()
    finally
        pop_style!(ui)
    end
end

@inline function with_style!(f::F, ui::UIContext, overrides::NamedTuple) where {F}
    push_style!(ui; overrides...)
    try
        return f()
    finally
        pop_style!(ui)
    end
end

"""
    @with_style ui key=val ... body

Execute `body` with temporary [`Theme`](@ref) overrides via [`push_style!`](@ref) and [`pop_style!`](@ref)
in a `try ... finally` block without creating a closure (`0 B` even with nested blocks, mutated locals, and early `return`).
"""
macro with_style(ui, args...)
    isempty(args) && error("@with_style requires a body expression")
    blk = args[end]
    kws = args[1:(end - 1)]
    kw_exprs = Expr[]
    for kw in kws
        if kw isa Expr && (kw.head === :(=) || kw.head === :kw) && kw.args[1] isa Symbol
            push!(kw_exprs, Expr(:kw, kw.args[1], esc(kw.args[2])))
        else
            error("@with_style expects `key = value` overrides before the body, got: $kw")
        end
    end
    u_sym = gensym(:ui)
    return quote
        local $u_sym = $(esc(ui))
        push_style!($u_sym; $(kw_exprs...))
        try
            $(esc(blk))
        finally
            pop_style!($u_sym)
        end
    end
end

@inline density_metrics(ui::UIContext) = density_metrics(ui.theme, ui.tokens)

"""
    set_density!(ui::UIContext, density::UIDensity)

Change the density for this context and request a frame when it changes.
Call before building the view to use the same sizes throughout a frame.
"""
@inline function set_density!(ui::UIContext, density::UIDensity)::Nothing
    if ui.tokens.density != density
        ui.tokens = with_tokens(ui.tokens; density)
        ui_request_frame!(ui)
    end
    return nothing
end

"""
    set_theme!(ui::UIContext, th::Theme)

Replace `ui.theme` with `th` and refresh `ui.tokens` via [`theme_tokens`](@ref) while preserving density (`0 B` allocation).
"""
@inline function set_theme!(ui::UIContext, th::Theme)::Nothing
    ui.theme = th
    ui.tokens = with_tokens(theme_tokens(th); density = ui.tokens.density)
    return nothing
end

"""
    set_tokens!(ui::UIContext, tk::ThemeTokens)

Replace `ui.tokens` with `tk` (`0 B` allocation).
"""
@inline function set_tokens!(ui::UIContext, tk::ThemeTokens)::Nothing
    ui.tokens = tk
    return nothing
end

"""
    ui_label!(ui::UIContext, text::String; size_px = density_metrics(ui).body_font, color = ui.theme.text, weight = 0.0f0, mono = false, bold = false, text_align = TEXT_TOP_START)

Emit a text label leaf node (`0 B/frame`).
"""
function ui_label!(ui::UIContext, text::String; size_px::Float32 = density_metrics(ui).body_font,
                   color::ColorRGBA = ui.theme.text, weight::Float32 = 0.0f0,
                   mono::Bool = false, bold::Bool = false,
                   text_align::TextAlign = TEXT_TOP_START)::Nothing
    tidx = push_str!(ui.layout, text)
    flags = (mono ? NODE_FLAG_MONO : 0x00) | (bold ? NODE_FLAG_BOLD : 0x00)
    push_node!(ui.layout, _make_node(
        NODE_LABEL; flags = flags, text_align = _pack_text_align(text_align),
        weight = weight, text_idx = tidx, font_size = size_px, color_text = color
    ))
    return nothing
end

function ui_label!(ui::UIContext, text::String, style::TextStyle;
                   color::ColorRGBA = ui.theme.text, weight::Float32 = 0f0)::Nothing
    flags = style.font == FONT_MONO ? NODE_FLAG_MONO : style.font == FONT_BOLD ? NODE_FLAG_BOLD : 0x00
    push_node!(ui.layout, _make_node(
        NODE_LABEL; flags, text_align = _pack_text_align(style.align),
        weight, text_idx = push_str!(ui.layout, text), font_size = style.size_px,
        gap = style.tracking, value = style.line_height, color_text = color
    ))
    return nothing
end

# Compact controls may be shorter than the legacy layout minimum.
@inline _compact_height(ui::UIContext, height::Float32) =
    ui.tokens.density == DENSITY_COMPACT ? height : 0f0

# Keep each widget's historical dimensions at Standard. The other presets
# share two rhythms, one for rows and one for standalone controls.
@inline _control_height(ui::UIContext, standard::Float32) =
    ui.tokens.density == DENSITY_STANDARD ? standard : density_metrics(ui).button_h
@inline _row_height(ui::UIContext, standard::Float32) =
    ui.tokens.density == DENSITY_STANDARD ? standard : density_metrics(ui).row_h

@inline function _resolve_control_metrics(ui::UIContext, sz::ControlSize)
    sz == SIZE_MD || return _resolve_control_metrics(ui.theme, sz)
    m = density_metrics(ui)
    return (m.button_h, 96f0, m.body_font, ui.theme.radius_sm)
end

@inline function _resolve_control_metrics(th::Theme, sz::ControlSize)::Tuple{Float32, Float32, Float32, Float32}
    # returns (height, min_w, font_size, radius)
    if sz == SIZE_XS
        return (24.0f0, 64.0f0, max(th.font_sm - 2.0f0, 11.0f0), max(th.radius_sm * 0.75f0, 3.0f0))
    elseif sz == SIZE_SM
        return (28.0f0, 80.0f0, th.font_sm, th.radius_sm)
    elseif sz == SIZE_LG
        return (44.0f0, 116.0f0, th.font_lg * 0.8f0, th.radius_md * 0.85f0)
    end
    return (36.0f0, 96.0f0, th.font_md, th.radius_sm)
end

@inline function _resolve_button_colors(th::Theme, tk::ThemeTokens, v::ControlVariant)::Tuple{ColorRGBA, ColorRGBA, ColorRGBA, ColorRGBA, ColorRGBA}
    # returns (bg, bg_hover, bg_active, border, text_color)
    if v == VARIANT_SECONDARY
        return (th.surface_alt, th.surface, th.border, th.border, th.text)
    elseif v == VARIANT_OUTLINE
        return (ColorRGBA(0x00000000), with_alpha(th.surface_alt, 0xb0), th.surface_alt, th.border, th.text)
    elseif v == VARIANT_GHOST
        return (ColorRGBA(0x00000000), with_alpha(th.surface_alt, 0x90), th.surface_alt, ColorRGBA(0x00000000), th.text)
    elseif v == VARIANT_DESTRUCTIVE
        return (th.danger, tk.danger_hover, tk.danger_active, th.danger, tk.on_danger)
    elseif v == VARIANT_SUBTLE
        return (tk.accent_subtle, with_alpha(th.accent, 0x48), with_alpha(th.accent, 0x64),
                with_alpha(th.accent, 0x60), th.accent_hover)
    elseif v == VARIANT_GLASS
        return (with_alpha(th.surface, 0x98), with_alpha(th.surface, 0xc8), with_alpha(th.surface_alt, 0xe0),
                with_alpha(th.text, 0x48), th.text)
    end
    return (th.accent, th.accent_hover, th.accent_active, th.border_focus, tk.on_accent)
end

@inline _resolve_button_colors(th::Theme, v::ControlVariant) = _resolve_button_colors(th, theme_tokens(th), v)

# Both button layouts use the same activation, animation and state precedence.
function _button_input!(ui::UIContext, sid::WidgetID, blocked::Bool)
    blocked || _register_focusable!(ui, sid)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = !blocked && _hit_visible(ui, prev, mp)
    if hov
        ui.hot_id = sid
        ui_set_cursor!(ui, CURSOR_HAND)
        if ui.input.mouse_clicked
            ui.active_id = sid
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
        end
    end
    foc = !blocked && ui.focus.focused_id == sid && _keys_allowed(ui)
    pressed = hov && ui.input.mouse_down && (ui.active_id == sid || ui.active_id == WIDGET_ID_NONE)
    key_act = foc && !ui.overlays.menu_keys_captured && (ui.input.last_key == KEY_RETURN || ui.input.last_key == KEY_SPACE)
    pressed |= key_act
    clicked = (hov && ui.input.mouse_clicked) || key_act
    ht, at, moving = state_step_anim!(ui.store, sid, hov, pressed, ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    flags = (hov ? NODE_FLAG_HOVERED : 0x00) |
            (pressed ? NODE_FLAG_PRESSED : 0x00) |
            (foc && ui.focus.show_ring ? NODE_FLAG_FOCUSED : 0x00)

    return clicked, flags, ht, at
end

function _button_state!(ui::UIContext, sid::WidgetID, icon::IconKind,
                        bg::ColorRGBA, bg_hover::ColorRGBA, bg_active::ColorRGBA,
                        border::ColorRGBA, selected::Bool, invalid::Bool,
                        disabled::Bool, loading::Bool)
    blocked = disabled || loading || ui_is_disabled(ui)
    clicked, flags, ht, at = _button_input!(ui, sid, blocked)
    if selected
        bg = _lerp_rgba(bg, bg_active, 0.65f0)
        border = ui.theme.accent
    end
    invalid && (border = ui.theme.danger)
    fill = _lerp_rgba(_lerp_rgba(bg, bg_hover, ht), bg_active, at)
    glyph = loading ? ICON_MORE : invalid ? ICON_WARNING : icon
    return clicked, flags, fill, border, glyph, ht
end

@inline function _push_button!(buf::LayoutBuffer, node::LayoutNode, blocked::Bool)
    push_node!(buf, blocked ? _with_pad(node, node._pad | NODE_PAD_DISABLED) : node)
end

"""
    ui_button!(ui::UIContext, id::WidgetID, label::String; selected = false, invalid = false, disabled = false, loading = false, variant = VARIANT_PRIMARY, size = SIZE_MD, icon = ICON_NONE, min_w = ..., fixed_w = 0.0f0, height = ..., weight = 0.0f0, font_size = ..., bg = ..., bg_hover = ..., bg_active = ..., border = ..., text_color = ...) -> Bool

Emit an interactive push button identified by `id` and return `true` on click (`0 B/frame`).
Selection persists independently of the focus ring. Invalid actions show a warning.
Disabled and loading actions skip activation and tab traversal. Loading takes
precedence over the warning glyph and shows an ellipsis.
"""
function ui_button!(ui::UIContext, id::WidgetID, label::String;
                    selected::Bool = false, invalid::Bool = false,
                    disabled::Bool = false, loading::Bool = false,
                    variant::ControlVariant = VARIANT_PRIMARY,
                    size::ControlSize = SIZE_MD,
                    icon::IconKind = ICON_NONE,
                    min_w::Float32 = _resolve_control_metrics(ui, size)[2],
                    fixed_w::Float32 = 0.0f0,
                    height::Float32 = _resolve_control_metrics(ui, size)[1],
                    weight::Float32 = 0.0f0,
                    font_size::Float32 = _resolve_control_metrics(ui, size)[3],
                    bg::ColorRGBA = _resolve_button_colors(ui.theme, ui.tokens, variant)[1],
                    bg_hover::ColorRGBA = _resolve_button_colors(ui.theme, ui.tokens, variant)[2],
                    bg_active::ColorRGBA = _resolve_button_colors(ui.theme, ui.tokens, variant)[3],
                    border::ColorRGBA = _resolve_button_colors(ui.theme, ui.tokens, variant)[4],
                    text_color::ColorRGBA = color_a(bg) >= 0x80 ? _contrast_on(bg, _resolve_button_colors(ui.theme, ui.tokens, variant)[5]) : _resolve_button_colors(ui.theme, ui.tokens, variant)[5],
                    text_align::TextAlign = ui.tokens.button_text_align)::Bool
    sid = _scoped_id(ui, id)
    clicked, flags, fill, border, icon, _ = _button_state!(
        ui, sid, icon, bg, bg_hover, bg_active, border, selected, invalid, disabled, loading)
    rad = _resolve_control_metrics(ui, size)[4]
    tidx = push_str!(ui.layout, label)
    _push_button!(ui.layout, _make_node(
        NODE_BUTTON; flags = flags, text_align = _pack_text_align(text_align),
        id = sid, min_w = min_w, fixed_w = fixed_w, min_h = height,
        weight = weight, text_idx = tidx, tb_idx = Int32(UInt8(icon)), font_size = font_size,
        radius = rad, color_bg = fill, color_border = border, color_text = text_color
    ), disabled || loading)
    return clicked
end

"""
    ui_spacer!(ui::UIContext; weight = 1.0f0, min_px = 0.0f0)

Emit a flexible empty spacer node inside a stack container (`0 B` allocation).
"""
function ui_spacer!(ui::UIContext; weight::Float32 = 1.0f0, min_px::Float32 = 0.0f0)::Nothing
    push_node!(ui.layout, _make_node(NODE_SPACER; min_w = min_px, min_h = min_px, weight = weight))
    return nothing
end

"""
    ui_progress!(ui::UIContext, value::Float32; height = 20.0f0, fill_color = ui.theme.accent, weight = 0.0f0)

Emit a progress bar (`value` clamped to `0.0f0..1.0f0`, `0 B` allocation).
"""
function ui_progress!(ui::UIContext, value::Float32; height::Float32 = 20.0f0,
                      fill_color::ColorRGBA = ui.theme.accent, weight::Float32 = 0.0f0)::Nothing
    th = ui.theme
    push_node!(ui.layout, _make_node(
        NODE_PROGRESS; min_w = 80.0f0, min_h = height, weight = weight,
        radius = th.radius_sm, value = value, color_bg = th.surface_alt,
        color_border = th.border, color_text = fill_color
    ))
    return nothing
end

"""
    ui_rect!(ui::UIContext, color::ColorRGBA; border = rgba(0, 0, 0, 0), width = 0.0f0, height = 0.0f0, weight = 0.0f0, radius = 0.0f0)

Emit a solid or bordered rectangle leaf node (`0 B` allocation).
"""
function ui_rect!(ui::UIContext, color::ColorRGBA; border::ColorRGBA = rgba(0, 0, 0, 0),
                  radius::Float32 = 8.0f0, width::Float32 = 0.0f0, height::Float32 = 42.0f0,
                  weight::Float32 = 0.0f0)::Nothing
    flags = color_a(border) > 0x00000000 ? NODE_FLAG_HAS_BORDER : 0x00
    push_node!(ui.layout, _make_node(
        NODE_RECT; flags = flags, min_w = width, min_h = height,
        fixed_w = width, fixed_h = height, weight = weight,
        radius = radius, color_bg = color, color_border = border
    ))
    return nothing
end

"""
    ui_metric!(ui::UIContext, label::String, value::Float32; is_int = false, size_px = ui.theme.font_md, color = ui.theme.accent, width = 0.0f0, height = 0.0f0, weight = 0.0f0)

Emit a zero-allocation `"label: value"` numeric readout (`0 B/frame`).
"""
function ui_metric!(ui::UIContext, label::String, value::Float32; is_int::Bool = false,
                    size_px::Float32 = 18.0f0, label_color::ColorRGBA = ui.theme.text_muted,
                    value_color::ColorRGBA = ui.theme.success, weight::Float32 = 0.0f0)::Nothing
    tidx = push_str!(ui.layout, label)
    flags = is_int ? NODE_FLAG_IS_INT : 0x00
    push_node!(ui.layout, _make_node(
        NODE_METRIC; flags = flags, weight = weight, text_idx = tidx,
        font_size = size_px, value = value,
        color_border = label_color, color_text = value_color
    ))
    return nothing
end

# ---------------------------------------------------------------------------
# ScrollArea & 10k-Row Virtualization Helpers (M1-S4)
# ---------------------------------------------------------------------------

"""
    scroll_visible_range(ui::UIContext, id::WidgetID, total_items::Int, item_h::Float32) -> UnitRange{Int}

Compute the visible 1-based item index range for virtualizing large lists inside [`begin_scroll!`](@ref)
with `0 B` allocation.
"""
function scroll_visible_range(ui::UIContext, id::WidgetID, total_items::Int, item_h::Float32)::UnitRange{Int}
    total_items <= 0 && return 1:0
    sid = _scoped_id(ui, id)
    slot = state_find_slot(ui.store, sid)
    sy = slot > Int32(0) ? (@inbounds ui.store.entries[slot].scroll_y) : 0.0f0
    vh = (slot > Int32(0) && (@inbounds ui.store.entries[slot].last_rect.h) > 0.0f0) ?
         (@inbounds ui.store.entries[slot].last_rect.h) : 300.0f0
    ih = max(item_h, 1.0f0)
    first_i = max(1, unsafe_trunc(Int, floor(sy / ih)) - 1)
    last_i = min(total_items, unsafe_trunc(Int, ceil((sy + vh) / ih)) + 2)
    return first_i:last_i
end

function _scroll_handle_interaction!(ui::UIContext, sid::WidgetID, prev::Rect,
                                     content_h::Float32, scroll_y::Float32, target_y::Float32,
                                     drag_off::Float32, flags::UInt32, smooth::Bool,
                                     wheel::Float32 = ui.input.wheel_y)::Tuple{Float32, Float32, Float32, UInt32, Bool, Bool}
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    max_scroll = max(content_h - prev.h, 0.0f0)
    hov_view = _hit_visible(ui, prev, mp)
    target_y = clamp(target_y, 0.0f0, max_scroll)
    if hov_view && wheel != 0.0f0
        target_y = clamp(target_y - wheel * 36.0f0, 0.0f0, max_scroll)
    end

    track_x = prev.x + prev.w - 14.0f0
    track_y = prev.y + 4.0f0
    track_h = max(prev.h - 8.0f0, 8.0f0)
    sb_rect = Rect(track_x, prev.y, 14.0f0, prev.h)
    hov_sb = max_scroll > 0.5f0 && _hit_visible(ui, sb_rect, mp)

    ratio = clamp(prev.h / max(content_h, 1.0f0), 0.08f0, 1.0f0)
    thumb_h = max(24.0f0, track_h * ratio)
    avail_track = max(track_h - thumb_h, 1.0f0)
    thumb_y = track_y + clamp(scroll_y / max(max_scroll, 1.0f0), 0.0f0, 1.0f0) * avail_track
    dragging = (flags & ENTRY_FLAG_DRAGGING) != UInt32(0)

    if hov_sb && ui.input.mouse_clicked
        ui.active_id = sid
        dragging = true
        if mp.y >= thumb_y && mp.y <= thumb_y + thumb_h
            drag_off = mp.y - thumb_y
        else
            drag_off = thumb_h * 0.5f0
            frac = clamp((mp.y - drag_off - track_y) / avail_track, 0.0f0, 1.0f0)
            scroll_y = frac * max_scroll
            target_y = scroll_y
        end
    end

    if dragging
        if ui.input.mouse_down && max_scroll > 0.5f0
            frac = clamp((mp.y - drag_off - track_y) / avail_track, 0.0f0, 1.0f0)
            scroll_y = frac * max_scroll
            target_y = scroll_y
        else
            dragging = false
        end
    elseif smooth && !ui.store.motion.reduced
        diff = target_y - scroll_y
        if abs(diff) > 0.5f0
            step = clamp(ui.dt * 14.0f0, 0.05f0, 1.0f0)
            scroll_y += diff * step
            ui.animating = true
        else
            scroll_y = target_y
        end
    else
        scroll_y = target_y
    end

    new_flags = dragging ? (flags | ENTRY_FLAG_DRAGGING) : (flags & ~ENTRY_FLAG_DRAGGING)
    scroll_y = clamp(scroll_y, 0.0f0, max_scroll)
    return (scroll_y, target_y, drag_off, new_flags, hov_sb, dragging)
end

"""
    begin_scroll!(ui::UIContext, id::WidgetID; height = 0.0f0, width = 0.0f0, weight = 1.0f0, gap = 4.0f0, padding = Edges(4.0f0), bg = ColorRGBA(0x00000000), border = ColorRGBA(0x00000000))

Open a clipped vertical scroll container backed by retained scroll state in `ui.store`.
Must be closed with [`end_scroll!`](@ref).
"""
function _scroll_handle_horiz(ui::UIContext, sid::WidgetID, prev::Rect,
                              content_w::Float32, scroll_x::Float32,
                              flags::UInt32)::Tuple{Float32, UInt32, Bool, Bool}
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    max_sx = max(content_w - prev.w, 0.0f0)
    hov_view = _hit_visible(ui, prev, mp)
    if hov_view && ui.input.wheel_y != 0.0f0 && (ui.input.key_mod & MOD_SHIFT) != UInt16(0)
        scroll_x -= ui.input.wheel_y * 36.0f0
    end
    track_x = prev.x + 4.0f0
    track_w = max(prev.w - 20.0f0, 8.0f0)
    hb_rect = Rect(prev.x, prev.y + prev.h - 14.0f0, prev.w, 14.0f0)
    hov_hb = max_sx > 0.5f0 && _hit_visible(ui, hb_rect, mp)
    ratio = clamp(prev.w / max(content_w, 1.0f0), 0.08f0, 1.0f0)
    thumb_w = max(24.0f0, track_w * ratio)
    avail = max(track_w - thumb_w, 1.0f0)
    dragging_h = (flags & ENTRY_FLAG_DRAGGING_H) != UInt32(0)
    if hov_hb && ui.input.mouse_clicked
        ui.active_id = sid
        dragging_h = true
        frac = clamp((mp.x - thumb_w * 0.5f0 - track_x) / avail, 0.0f0, 1.0f0)
        scroll_x = frac * max_sx
    elseif dragging_h
        if ui.input.mouse_down && max_sx > 0.5f0
            frac = clamp((mp.x - thumb_w * 0.5f0 - track_x) / avail, 0.0f0, 1.0f0)
            scroll_x = frac * max_sx
        else
            dragging_h = false
        end
    end
    nf = dragging_h ? (flags | ENTRY_FLAG_DRAGGING_H) : (flags & ~ENTRY_FLAG_DRAGGING_H)
    return (clamp(scroll_x, 0.0f0, max_sx), nf, hov_hb, dragging_h)
end

"""
    begin_scroll!(ui::UIContext, id::WidgetID; height = 0.0f0, width = 0.0f0, weight = 1.0f0, gap = ui.tokens.space_xs, padding = Edges(ui.tokens.space_sm), content_height = 0.0f0, content_width = 0.0f0, horizontal = false, smooth = false, bordered = true)

Open a clipped 1D/2D scroll container backed by retained scroll state in `ui.store`.
Pass `bordered = false` to omit the outer frame fill and border while preserving clipping,
wheel/drag scrolling, and scrollbar rendering/hit-testing.
Must be closed with [`end_scroll!`](@ref).
"""
function begin_scroll!(ui::UIContext, id::WidgetID; height::Float32 = 0.0f0, width::Float32 = 0.0f0,
                       weight::Float32 = 1.0f0, gap::Float32 = ui.tokens.space_xs,
                       padding::Edges = Edges(ui.tokens.space_sm), content_height::Float32 = 0.0f0,
                       content_width::Float32 = 0.0f0, horizontal::Bool = false,
                       smooth::Bool = false, bordered::Bool = true)::Nothing
    _begin_scroll!(ui, id, nothing; height, width, weight, gap, padding, content_height, content_width, horizontal, smooth, bordered)
end

function _begin_scroll!(ui::UIContext, id::WidgetID, viewport::Union{Nothing,Rect}; height::Float32 = 0.0f0, width::Float32 = 0.0f0,
                       weight::Float32 = 1.0f0, gap::Float32 = ui.tokens.space_xs,
                       padding::Edges = Edges(ui.tokens.space_sm), content_height::Float32 = 0.0f0,
                       content_width::Float32 = 0.0f0, horizontal::Bool = false,
                       smooth::Bool = false, bordered::Bool = true)::Nothing
    sid = _scoped_id(ui, id)
    slot = state_get_or_insert!(ui.store, sid, ui.frame_index)
    e = @inbounds ui.store.entries[slot]
    view = viewport === nothing ? e.last_rect : viewport
    eff_content = max(content_height, e.content_h)
    scroll_y, target_y, drag_off, new_flags, hov_sb, dragging = _scroll_handle_interaction!(
        ui, sid, view, eff_content, e.scroll_y, e.scroll_target_y, e.drag_offset, e.flags, smooth
    )
    scroll_x = e.scroll_x
    if horizontal
        scroll_x, new_flags, hov_hb, dragging_h = _scroll_handle_horiz(ui, sid, view, content_width, scroll_x, new_flags)
        hov_sb = hov_sb || hov_hb
        dragging = dragging || dragging_h
    end
    state_update_scroll!(ui.store, sid, scroll_x, scroll_y, drag_off, new_flags, ui.frame_index; target_y = target_y)

    nflags = (hov_sb ? NODE_FLAG_HOVERED : 0x00) |
             (dragging ? NODE_FLAG_PRESSED : 0x00) |
             (bordered ? NODE_FLAG_HAS_BORDER : 0x00)
    th = ui.theme
    cw_i = horizontal ? Int32(max(round(content_width), 0.0f0)) : Int32(0)
    idx = push_node!(ui.layout, _make_node(
        NODE_SCROLL; flags = nflags, id = sid, gap = gap, padding = padding,
        weight = weight, fixed_w = width, fixed_h = height, tb_idx = cw_i,
        font_size = scroll_x, value = content_height, aux = scroll_y, radius = th.radius_sm,
        color_bg = bordered ? with_alpha(th.surface_alt, 0x90) : ColorRGBA(0x00000000),
        color_border = bordered ? th.border : ColorRGBA(0x00000000)
    ))
    _push_parent!(ui.layout, idx)
    clip_r = (e.last_rect.w > 0.0f0 && e.last_rect.h > 0.0f0) ? e.last_rect : ui.viewport
    _push_input_clip!(ui, viewport === nothing ? clip_r : viewport)
    return nothing
end

"""
    end_scroll!(ui::UIContext)

Close the open [`begin_scroll!`](@ref) container and pop its input clip (`0 B` allocation).
"""
@inline function end_scroll!(ui::UIContext)::Nothing
    _pop_input_clip!(ui)
    _pop_parent!(ui.layout)
    return nothing
end

# ---------------------------------------------------------------------------
# Internal Widget Drag-and-Drop (M12-S2, 0 B/frame)
# ---------------------------------------------------------------------------

"""
    begin_drag_source!(ui::UIContext, id::WidgetID, kind::UInt16, index::Int32; preview = "") -> Bool

Mark the widget identified by `id` as a drag source carrying `(kind, index)`.
Returns `true` while an active drag originating from `id` is in flight (`0 B/frame`).
"""
function begin_drag_source!(ui::UIContext, id::WidgetID, kind::UInt16, index::Int32;
                            preview::String = "")::Bool
    ui.disabled_depth > Int32(0) && return false
    sid = _scoped_id(ui, id)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    if !ui.drag.active && ui.input.mouse_clicked && _hit_visible(ui, prev, mp)
        ui.drag = DragPayload(true, false, kind, sid, index, mp.x, mp.y)
        ui.drag_preview = preview
    elseif ui.drag.active && ui.drag.source_id == sid && ui.input.mouse_down
        dx = mp.x - ui.drag.start_x
        dy = mp.y - ui.drag.start_y
        if !ui.drag.dragging && (dx * dx + dy * dy) >= 16.0f0
            ui.drag = DragPayload(true, true, ui.drag.kind, sid, ui.drag.index, ui.drag.start_x, ui.drag.start_y)
        end
        ui.drag.dragging && ui_set_cursor!(ui, CURSOR_HAND)
        return ui.drag.dragging
    end
    return false
end

"""
    begin_drop_target!(ui::UIContext, id::WidgetID, accepted_kind::UInt16) -> Tuple{Bool, Int32}

Check whether an active [`DragPayload`](@ref) of `accepted_kind` is hovering or dropped onto `id`.
Returns `(dropped, payload_index)` (`0 B/frame`).
"""
function begin_drop_target!(ui::UIContext, id::WidgetID, accepted_kind::UInt16)::Tuple{Bool, Int32}
    ui.disabled_depth > Int32(0) && return (false, Int32(0))
    d = ui.drag
    (d.active && d.dragging && d.kind == accepted_kind) || return (false, Int32(0))
    sid = _scoped_id(ui, id)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    (!ui.overlays.modal_active && prev.w > 0.0f0 && prev.h > 0.0f0 && hit_test(prev, mp)) || return (false, Int32(0))
    if ui.input.mouse_down
        return (false, Int32(0))
    end
    return (true, d.index)
end

# ---------------------------------------------------------------------------
# Draggable SplitPane (M1-S4)
# ---------------------------------------------------------------------------

function _split_handle_drag!(ui::UIContext, sid::WidgetID, prev::Rect, ratio::Float32,
                            flags::UInt32, vertical::Bool, min_px::Float32,
                            default_ratio::Float32 = 0.35f0)::Tuple{Float32, UInt32, Bool, Bool}
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    dragging = (flags & ENTRY_FLAG_DRAGGING) != UInt32(0)
    hov = false
    if prev.w > 0.0f0 && prev.h > 0.0f0
        avail = max((vertical ? prev.h : prev.w) - SPLIT_BAR_PX, 1.0f0)
        lo = min(min_px, avail * 0.5f0)
        hi = max(avail - lo, lo)
        pos1 = clamp(avail * ratio, lo, hi)
        bar_r = vertical ?
            Rect(prev.x, prev.y + pos1 - 2.0f0, prev.w, SPLIT_BAR_PX + 4.0f0) :
            Rect(prev.x + pos1 - 2.0f0, prev.y, SPLIT_BAR_PX + 4.0f0, prev.h)
        hov = _hit_visible(ui, bar_r, mp)
        if hov && ui.input.mouse_double_clicked
            ratio = clamp(default_ratio, 0.05f0, 0.95f0)
            dragging = false
        elseif hov && ui.input.mouse_clicked
            ui.active_id = sid
            dragging = true
        end
        if dragging
            if ui.input.mouse_down
                raw_pos = vertical ? (mp.y - prev.y - SPLIT_BAR_PX * 0.5f0) : (mp.x - prev.x - SPLIT_BAR_PX * 0.5f0)
                ratio = clamp(raw_pos, lo, hi) / avail
            else
                dragging = false
            end
        end
    else
        dragging = false
    end
    new_flags = dragging ? (flags | ENTRY_FLAG_DRAGGING) : (flags & ~ENTRY_FLAG_DRAGGING)
    (hov || dragging) && ui_set_cursor!(ui, vertical ? CURSOR_VRESIZE : CURSOR_HRESIZE)
    return (ratio, new_flags, hov, dragging)
end

"""
    begin_split!(ui::UIContext, id::WidgetID; vertical = false, initial_ratio = 0.5f0, min_ratio = 0.15f0, max_ratio = 0.85f0, weight = 1.0f0, width = 0.0f0, height = 0.0f0)

Open a draggable two-pane split container. Emit the first pane's children, call [`split_second!`](@ref),
emit the second pane's children, and close with [`end_split!`](@ref).
"""
function begin_split!(ui::UIContext, id::WidgetID; vertical::Bool = false,
                      default_ratio::Float32 = 0.35f0, min_px::Float32 = 120.0f0,
                      weight::Float32 = 1.0f0, width::Float32 = 0.0f0, height::Float32 = 0.0f0)::Nothing
    sid = _scoped_id(ui, id)
    slot = state_get_or_insert!(ui.store, sid, ui.frame_index)
    e = @inbounds ui.store.entries[slot]
    init_done = (e.flags & ENTRY_FLAG_SPLIT_INIT) != UInt32(0)
    ratio = init_done ? e.split_ratio : clamp(default_ratio, 0.05f0, 0.95f0)
    base_flags = e.flags | ENTRY_FLAG_SPLIT_INIT

    ratio, new_flags, hov, dragging = _split_handle_drag!(ui, sid, e.last_rect, ratio, base_flags, vertical, min_px, default_ratio)
    state_update_split!(ui.store, sid, ratio, new_flags, ui.frame_index)

    nflags = (vertical ? NODE_FLAG_VERTICAL : 0x00) |
             (hov ? NODE_FLAG_HOVERED : 0x00) |
             (dragging ? NODE_FLAG_PRESSED : 0x00)
    sidx = push_node!(ui.layout, _make_node(
        NODE_SPLIT; flags = nflags, id = sid, weight = weight,
        fixed_w = width, fixed_h = height, value = ratio, aux = min_px
    ))
    _push_parent!(ui.layout, sidx)
    p1 = push_node!(ui.layout, _make_node(NODE_VSTACK; gap = 8.0f0, weight = 1.0f0))
    _push_parent!(ui.layout, p1)
    return nothing
end

"""
    split_second!(ui::UIContext)

Switch from the first pane to the second pane inside [`begin_split!`](@ref) (`0 B` allocation).
"""
function split_second!(ui::UIContext)::Nothing
    _pop_parent!(ui.layout)
    p2 = push_node!(ui.layout, _make_node(NODE_VSTACK; gap = 8.0f0, weight = 1.0f0))
    _push_parent!(ui.layout, p2)
    return nothing
end

"""
    end_split!(ui::UIContext)

Close the open [`begin_split!`](@ref) container (`0 B` allocation).
"""
function end_split!(ui::UIContext)::Nothing
    _pop_parent!(ui.layout)
    _pop_parent!(ui.layout)
    return nothing
end

"""
    begin_modal!(ui::UIContext, id::WidgetID, title::String; width = 460.0f0, height = 280.0f0, padding = Edges(16.0f0), gap = 10.0f0) -> Bool

Open a centered `Z_MODAL` dialog window that captures background pointer input.
Returns `true` if the user clicked outside or pressed `Escape`. Must be closed with [`end_modal!`](@ref).
"""
function begin_modal!(ui::UIContext, id::WidgetID, title::String;
                      width::Float32 = 460.0f0, height::Float32 = 280.0f0,
                      padding::Edges = Edges(16.0f0), gap::Float32 = 10.0f0)::Bool
    sid = _scoped_id(ui, id)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    outside_click = ui.overlays.modal_active && ui.input.mouse_clicked && prev.w > 0.0f0 && !hit_test(prev, mp)
    esc = ui.input.last_key == KEY_ESCAPE
    esc && (ui.input.quit = false)

    overlay_push_modal_capture!(ui.overlays, sid, ui.viewport)
    ui.in_modal = true

    tidx = push_str!(ui.layout, title)
    th = ui.theme
    idx = push_root_node!(ui.layout, _make_node(
        NODE_MODAL; id = sid, gap = gap, padding = padding,
        fixed_w = width, fixed_h = height, text_idx = tidx,
        radius = th.radius_md, color_bg = ui.tokens.surface_overlay,
        color_border = th.border_focus, color_text = th.text
    ))
    _push_parent!(ui.layout, idx)
    return outside_click || esc
end

"""
    end_modal!(ui::UIContext)

Close the open [`begin_modal!`](@ref) dialog (`0 B` allocation).
"""
function end_modal!(ui::UIContext)::Nothing
    _pop_parent!(ui.layout)
    ui.in_modal = false
    return nothing
end

# Root overlays live in logical viewport coordinates even inside a scroll area.
function _anchored_popup(vp::Rect, anchor::Rect, width::Float32, height::Float32)
    mx, my = min(4f0, vp.w * 0.25f0), min(4f0, vp.h * 0.25f0)
    w = clamp(width, 0f0, vp.w - 2mx)
    h = clamp(height, 0f0, vp.h - 2my)
    x = clamp(anchor.x, vp.x + mx, vp.x + vp.w - mx - w)
    bottom = vp.y + vp.h - my
    below = anchor.y + anchor.h + 4f0
    y = below + h <= bottom ? below : anchor.y - h - 4f0
    return Rect(x, clamp(y, vp.y + my, bottom - h), w, h)
end

@inline function _over_dropdown(q::OverlayQueue, mp::Vec2)
    @inbounds for i in 1:Int(q.prev_count)
        item = q.prev_items[i]
        item.kind == OVERLAY_DROPDOWN && hit_test(item.rect, mp) && return true
    end
    return false
end

function _dismiss_popover(ui::UIContext, prev::Rect, anchor::Rect)
    q = ui.overlays
    if ui.input.last_key == KEY_ESCAPE
        q.menu_keys_captured && return false
        q.dropdown_owner != WIDGET_ID_NONE && ui.frame_index - q.dropdown_frame == UInt32(1) && return false
        ui.input.quit = false
        return true
    end
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    return ui.input.mouse_clicked && prev.w > 0f0 && !hit_test(prev, mp) &&
           !hit_test(anchor, mp) && !_over_dropdown(q, mp)
end

"""
    begin_popover!(ui::UIContext, id::WidgetID, anchor::Rect, open::Bool; width = 240.0f0, height = 180.0f0, padding = Edges(10.0f0), gap = 6.0f0) -> Bool

Open a floating popover anchored near `anchor` and clamped to the viewport.
Tab cycles through its controls. Closing restores the previously focused widget.
Escape dismisses a child dropdown before the popover.
Returns `true` while open (caller must call [`end_popover!`](@ref)), or `false` if closed or dismissed by outside click / `Escape` (`0 B`).
"""
function begin_popover!(ui::UIContext, id::WidgetID, anchor::Rect, open::Bool;
                        width::Float32 = 240.0f0, height::Float32 = 180.0f0,
                        padding::Edges = Edges(10.0f0), gap::Float32 = ui.tokens.space_sm)::Bool
    open || return false
    sid = _scoped_id(ui, id)
    q = ui.overlays
    opening = q.popover_owner != sid
    !opening && _dismiss_popover(ui, widget_rect(ui, sid), anchor) && return false
    r = _anchored_popup(ui.viewport, anchor, width, height)
    (r.w <= 0f0 || r.h <= 0f0) && return false
    if opening
        q.popover_return = ui.focus.focused_id
        q.popover_owner = sid
        ui.focus.focused_id = WIDGET_ID_NONE
        ui.focus.focus_count = Int32(0)
    end
    q.popover_frame = ui.frame_index
    overlay_push_modal_capture!(q, sid, ui.viewport)
    q.modal_active = true
    ui.in_modal = true
    _push_input_clip!(ui, r, true)

    th = ui.theme
    idx = push_root_node!(ui.layout, _make_node(
        NODE_POPOVER; id = sid, gap = gap, padding = padding,
        fixed_w = r.w, fixed_h = r.h, value = r.x, aux = r.y,
        radius = th.radius_md, color_bg = ui.tokens.surface_overlay,
        color_border = th.border_focus, color_text = th.text
    ))
    _push_parent!(ui.layout, idx)
    return true
end

"""
    end_popover!(ui::UIContext)

Close the open [`begin_popover!`](@ref) container (`0 B` allocation).
"""
function end_popover!(ui::UIContext)::Nothing
    f = ui.focus
    if f.focused_id == WIDGET_ID_NONE && f.focus_count > 0
        f.focused_id = @inbounds f.focus_order[1]
    end
    f.clicked_any_focusable = true
    _pop_input_clip!(ui)
    _pop_parent!(ui.layout)
    ui.in_modal = false
    return nothing
end

"""
    begin_dock_space!(ui::UIContext, id::WidgetID, ds::DockSpace; weight = 1.0f0, min_w = 200.0f0, min_h = 160.0f0)

Open a binary split-tree [`DockSpace`](@ref) container. Emit panes with [`begin_dock_pane!`](@ref)
and close with [`end_dock_space!`](@ref).
"""
function begin_dock_space!(ui::UIContext, id::WidgetID, ds::DockSpace;
                           weight::Float32 = 1.0f0, min_w::Float32 = 200.0f0,
                           min_h::Float32 = 160.0f0)::Nothing
    sid = _scoped_id(ui, id)
    # Pass the same logical height through placement, input and drawing.
    tbh = ds.tab_bar_h == 28f0 ? density_metrics(ui).row_h : ds.tab_bar_h
    prev = widget_rect(ui, sid)
    if prev.w > 0.0f0 && prev.h > 0.0f0
        dock_layout!(ds, prev, tbh)
        _dock_update_interaction!(ui, ds, tbh)
    else
        dock_layout!(ds, ds.bounds.w > 0.0f0 ? ds.bounds : ui.viewport, tbh)
    end
    didx = push_dock_space!(ui.layout, ds)
    idx = push_node!(ui.layout, _make_node(
        NODE_DOCK_SPACE; id = sid, tb_idx = didx, value = tbh,
        min_w = min_w, min_h = min_h, weight = weight
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    begin_dock_pane!(ui::UIContext, ds::DockSpace, id::WidgetID; padding = Edges(6.0f0), gap = 6.0f0) -> Bool

Open a docked pane for `id` inside [`begin_dock_space!`](@ref). Returns `true` if the pane is
currently visible (active tab and not closed/floating); when `true`, must be paired with [`end_dock_pane!`](@ref).
"""
function begin_dock_pane!(ui::UIContext, ds::DockSpace, id::WidgetID;
                          padding::Edges = Edges(6.0f0), gap::Float32 = 6.0f0)::Bool
    dock_pane_visible(ds, id) || return false
    cr = dock_pane_rect(ds, id)
    idx = push_node!(ui.layout, _make_node(
        NODE_DOCK_PANE; id = _scoped_id(ui, id),
        fixed_w = cr.w, fixed_h = cr.h, value = cr.x, aux = cr.y,
        padding = padding, gap = gap
    ))
    _push_parent!(ui.layout, idx)
    _push_input_clip!(ui, cr)
    return true
end

"""
    end_dock_pane!(ui::UIContext)

Close an open visible [`begin_dock_pane!`](@ref) container (`0 B` allocation).
"""
@inline function end_dock_pane!(ui::UIContext)::Nothing
    _pop_input_clip!(ui)
    end_container!(ui)
    return nothing
end

"""
    end_dock_space!(ui::UIContext)

Close the open [`begin_dock_space!`](@ref) container (`0 B` allocation).
"""
@inline function end_dock_space!(ui::UIContext)::Nothing
    end_container!(ui)
    return nothing
end


# ---------------------------------------------------------------------------
# P3-B: Connected Button Groups & Elevation Cards
# ---------------------------------------------------------------------------

"""
    begin_button_group!(ui::UIContext; vertical = false, gap = 0.0f0, align = ALIGN_STRETCH, weight = 0.0f0, width = 0.0f0, height = 0.0f0, id = WIDGET_ID_NONE)

Open a connected button group container (`0 B/frame`). When `gap == 0.0f0`, adjacent child
buttons or chips collapse their inner corner radii, omit double borders, share a single 1px
divider, and share an outer rounded border. When `gap > 0.0f0`, children render as separate
controls with `gap` spacing. Must be closed with [`end_button_group!`](@ref).
"""
function begin_button_group!(ui::UIContext; vertical::Bool = false, gap::Float32 = 0.0f0,
                             align::Align = ALIGN_STRETCH, weight::Float32 = 0.0f0,
                             width::Float32 = 0.0f0, height::Float32 = 0.0f0,
                             id::WidgetID = WIDGET_ID_NONE)::Nothing
    g = (isfinite(gap) && gap > 0.0f0) ? gap : 0.0f0
    flags = vertical ? NODE_FLAG_VERTICAL : 0x00
    idx = push_node!(ui.layout, _make_node(
        NODE_BUTTON_GROUP; align = align, flags = flags, gap = g,
        id = _opt_scoped_id(ui, id), weight = weight, fixed_w = width, fixed_h = height
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    end_button_group!(ui::UIContext)

Close the matching [`begin_button_group!`](@ref) container (`0 B` allocation). Safe no-op if
no button group is currently on top of the container stack.
"""
@inline function end_button_group!(ui::UIContext)::Nothing
    if ui.layout.stack_depth > Int32(0)
        pidx = @inbounds ui.layout.parent_stack[ui.layout.stack_depth]
        if pidx > Int32(0) && (@inbounds ui.layout.nodes[pidx].kind) == NODE_BUTTON_GROUP
            end_container!(ui)
        end
    end
    return nothing
end

@inline function _resolve_card_colors(th::Theme, tk::ThemeTokens, v::ControlVariant,
                                      elev::ElevationLevel)::Tuple{ColorRGBA, ColorRGBA}
    if v == VARIANT_OUTLINE
        return (ColorRGBA(0x00000000), th.border)
    elseif v == VARIANT_GHOST
        return (ColorRGBA(0x00000000), ColorRGBA(0x00000000))
    elseif v == VARIANT_PRIMARY
        return (elev == ELEV_NONE ? th.surface : tk.surface_elevated, th.accent)
    elseif v == VARIANT_SUBTLE
        return (tk.accent_subtle, with_alpha(th.accent, 0x60))
    elseif v == VARIANT_DESTRUCTIVE
        return (with_alpha(th.danger, 0x24), th.danger)
    end
    return (elev == ELEV_NONE ? th.surface : tk.surface_elevated, th.border)
end

"""
    begin_card!(ui::UIContext; elevation = ELEV_SM, variant = VARIANT_SECONDARY, padding = Edges(ui.tokens.space_lg), gap = density_metrics(ui).spacing, align = ALIGN_STRETCH, width = 0.0f0, height = 0.0f0, weight = 0.0f0, id = WIDGET_ID_NONE)

Open a vertical card surface container styled with [`ThemeTokens`](@ref) `radius_lg`,
`surface`/`surface_elevated` fill, and [`ElevationLevel`](@ref) drop shadow (`0 B/frame`).
`VARIANT_OUTLINE` draws border only with no shadow; `VARIANT_GLASS` renders a frosted glass
card via [`draw_glass!`](@ref); `ELEV_NONE` omits the drop shadow. Must be closed with
[`end_card!`](@ref).
"""
function begin_card!(ui::UIContext;
                     elevation::ElevationLevel = ELEV_SM,
                     variant::ControlVariant = VARIANT_SECONDARY,
                     padding::Edges = Edges(ui.tokens.space_lg),
                     gap::Float32 = density_metrics(ui).spacing,
                     align::Align = ALIGN_STRETCH,
                     width::Float32 = 0.0f0,
                     height::Float32 = 0.0f0,
                     weight::Float32 = 0.0f0,
                     id::WidgetID = WIDGET_ID_NONE)::Nothing
    th = ui.theme
    tk = ui.tokens
    rad = tk.radius_lg
    gidx = Int32(0)
    bg = ColorRGBA(0x00000000)
    bdr = ColorRGBA(0x00000000)
    if variant == VARIANT_GLASS
        gs0 = glass_style(th)
        scol, sblur, sdy = elevation_shadow(tk, elevation)
        gs = GlassStyle(
            tint = gs0.tint,
            blur_radius = gs0.blur_radius,
            saturation = gs0.saturation,
            grain = gs0.grain,
            radius = rad,
            border_hi = gs0.border_hi,
            border_lo = gs0.border_lo,
            border_width = gs0.border_width,
            shadow_color = elevation == ELEV_NONE ? ColorRGBA(0x00000000) : scol,
            shadow_blur = elevation == ELEV_NONE ? 0.0f0 : sblur,
            shadow_dx = 0.0f0,
            shadow_dy = elevation == ELEV_NONE ? 0.0f0 : sdy,
            shadow_spread = 0.0f0,
            glow_color = gs0.glow_color,
            glow_blur = gs0.glow_blur,
            glow_spread = gs0.glow_spread,
            fallback_alpha = gs0.fallback_alpha,
            blur_quality = gs0.blur_quality,
            reuse_backdrop = gs0.reuse_backdrop,
        )
        gidx = _push_glass_style!(ui.layout, gs)
    else
        bg, bdr = _resolve_card_colors(th, tk, variant, elevation)
    end
    idx = push_node!(ui.layout, _make_node(
        NODE_CARD; align = align, flags = UInt8(0), gap = gap, padding = padding,
        id = _opt_scoped_id(ui, id), weight = weight, fixed_w = width, fixed_h = height,
        tb_idx = gidx, radius = rad,
        value = Float32(UInt8(variant)), aux = Float32(UInt8(elevation)),
        color_bg = bg, color_border = bdr
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    end_card!(ui::UIContext)

Close the matching [`begin_card!`](@ref) container (`0 B` allocation). Safe no-op if no card
is currently on top of the container stack.
"""
@inline function end_card!(ui::UIContext)::Nothing
    if ui.layout.stack_depth > Int32(0)
        pidx = @inbounds ui.layout.parent_stack[ui.layout.stack_depth]
        if pidx > Int32(0) && (@inbounds ui.layout.nodes[pidx].kind) == NODE_CARD
            end_container!(ui)
        end
    end
    return nothing
end

"""Get the current context's [`MotionSettings`](@ref)."""
@inline motion_settings(ui::UIContext) = ui.store.motion

"""Apply [`MotionSettings`](@ref) to subsequent widgets and transitions in this context."""
@inline function set_motion!(ui::UIContext, settings::MotionSettings)::Nothing
    ui.store.motion = settings
    return nothing
end

"""
    ui_transition!(ui, state, target, duration, curve = EASE_SMOOTHSTEP; delay = 0f0)

Advance caller-owned state once during a UI frame using `ui.dt` and request
redraw until it settles. Keep the returned state for the next frame.

```julia
app.level = ui_transition!(ui, app.level, level, 0.18f0, EASE_OUT_CUBIC)
ui_progress!(ui, app.level.value)
```
"""
@inline function ui_transition!(ui::UIContext, state::Union{ScalarTransition,MotionTransition},
                                target::Union{Float32,MotionValue}, duration::Float32,
                                curve::Union{EasingCurve,CubicBezier} = EASE_SMOOTHSTEP;
                                delay::Float32 = 0f0)
    next = step_transition(state, target, ui.dt, motion_settings(ui).reduced ? 0f0 : duration, curve; delay)
    # An overshooting curve can cross the target before the leg ends.
    next.start != next.target && (ui.animating = true)
    return next
end
