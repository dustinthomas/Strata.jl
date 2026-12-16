# Pure Core Workstation Chrome: Menu Bar, Status Bar, Collapsible Accordion Sections,
# Toast Notifications (Z_POPUP), and Keyboard Shortcut Helper.
# Zero I/O, zero C/FFI, zero Framebuffer — 0 B/frame & --trim=safe.

@enum ToastSeverity::UInt8 begin
    TOAST_INFO    = 0x00
    TOAST_SUCCESS = 0x01
    TOAST_WARN    = 0x02
    TOAST_ERROR   = 0x03
end
"""
    ToastSeverity
    TOAST_INFO
    TOAST_SUCCESS
    TOAST_WARN
    TOAST_ERROR

Severity level (`UInt8` enum) for [`ToastItem`](@ref) notifications in [`ToastQueue`](@ref).
"""
ToastSeverity, TOAST_INFO, TOAST_SUCCESS, TOAST_WARN, TOAST_ERROR

"""
    ToastItem(message::String, severity::ToastSeverity, remaining_s::Float32)

Single timed toast notification stored in [`ToastQueue`](@ref).

# Stable fields

`message`, `severity`, and `remaining_s` are the supported surface.

# Do not read or construct positionally

Construct with `ToastItem(message, severity, remaining_s)`.
"""
struct ToastItem
    message::String
    severity::ToastSeverity
    remaining_s::Float32
end

"""
    ToastQueue(cap::Int = 8)

Fixed-capacity queue of active toast notifications rendered on `Z_POPUP` via [`ui_toasts!`](@ref).

# Stable fields

None. Push with [`push_toast!`](@ref) and draw with [`ui_toasts!`](@ref).

# Do not read or construct positionally

`items` and `count` are the queue. Do not build a `ToastQueue` by field position.
"""
mutable struct ToastQueue
    items::Vector{ToastItem}
    count::Int32
    capacity::Int32
end

function ToastQueue(cap::Int = 8)
    c = max(cap, 2)
    return ToastQueue(fill(ToastItem("", TOAST_INFO, 0.0f0), c), Int32(0), Int32(c))
end

"""
    push_toast!(q::ToastQueue, msg::String; severity = TOAST_INFO, duration_s = 3.0f0)

Enqueue a toast notification with `msg`, `severity`, and `duration_s` lifetime.
"""
function push_toast!(q::ToastQueue, msg::String;
                     severity::ToastSeverity = TOAST_INFO,
                     duration_s::Float32 = 3.5f0)::Nothing
    cap = Int(q.capacity)
    cnt = Int(q.count)
    if cnt >= cap
        @inbounds for i in 1:(cap - 1)
            q.items[i] = q.items[i + 1]
        end
        @inbounds q.items[cap] = ToastItem(msg, severity, max(duration_s, 0.1f0))
    else
        cnt += 1
        @inbounds q.items[cnt] = ToastItem(msg, severity, max(duration_s, 0.1f0))
        q.count = Int32(cnt)
    end
    return nothing
end

"""
    step_toasts!(q::ToastQueue, dt::Float32)

Advance toast lifetimes in `q` by `dt` seconds and expire finished items (`0 B` allocation).
"""
function step_toasts!(q::ToastQueue, dt::Float32)::Nothing
    cnt = Int(q.count)
    cnt <= 0 && return nothing
    write_i = 0
    @inbounds for i in 1:cnt
        it = q.items[i]
        rem = it.remaining_s - dt
        if rem > 0.0f0
            write_i += 1
            q.items[write_i] = ToastItem(it.message, it.severity, rem)
        end
    end
    q.count = Int32(write_i)
    return nothing
end

"""
    ui_toasts!(ui::UIContext, q::ToastQueue)

Emit active toast notifications from `q` onto the `Z_POPUP` overlay layer (`0 B/frame`).
"""
function ui_toasts!(ui::UIContext, q::ToastQueue)::Nothing
    cnt = Int(q.count)
    cnt <= 0 && return nothing
    ui.animating = true
    th = ui.theme
    fs = th.font_sm
    y = ui.viewport.y + 42.0f0
    @inbounds for i in 1:cnt
        it = q.items[i]
        tw = measure_text_width(ui.atlas, it.message, fs) + 28.0f0
        w = clamp(tw, 160.0f0, max(ui.viewport.w - 24.0f0, 160.0f0))
        h = max(fs * 1.35f0 + 12.0f0, 34.0f0)
        x = max(ui.viewport.x + ui.viewport.w - w - 12.0f0, ui.viewport.x + 8.0f0)
        bcol = if it.severity == TOAST_SUCCESS
            th.success
        elseif it.severity == TOAST_WARN
            th.warning
        elseif it.severity == TOAST_ERROR
            th.danger
        else
            th.accent_hover
        end
        overlay_push_toast!(ui.overlays, widget_id(Int32(9000 + i)), Rect(x, y, w, h),
                            it.message, fs, with_alpha(th.surface, 0xf2), bcol)
        y += h + 6.0f0
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Keyboard Shortcut Helper
# ---------------------------------------------------------------------------

@inline function _mod_match(actual::UInt16, expected::UInt16, mask::UInt16)::Bool
    return ((actual & mask) != UInt16(0)) == ((expected & mask) != UInt16(0))
end

"""
    shortcut_pressed(ui::UIContext, key::Int32, mods::UInt16 = MOD_NONE) -> Bool

Return `true` if `key` was pressed this frame with modifier mask `mods` (`0 B` allocation).
"""
function shortcut_pressed(ui::UIContext, key::Int32, mods::UInt16 = MOD_NONE)::Bool
    _keys_allowed(ui) || return false
    ui.input.last_key == key || return false
    if mods == MOD_NONE
        ui.focus.focused_id != WIDGET_ID_NONE && return false
        return (ui.input.key_mod & (MOD_CTRL | MOD_ALT)) == UInt16(0)
    end
    actual = ui.input.key_mod
    return _mod_match(actual, mods, MOD_CTRL) &&
           _mod_match(actual, mods, MOD_SHIFT) &&
           _mod_match(actual, mods, MOD_ALT)
end

# ---------------------------------------------------------------------------
# Menu Bar & Status Bar
# ---------------------------------------------------------------------------

"""
    begin_menu_bar!(ui::UIContext; height = 34.0f0)

Open a top-level horizontal menu bar container. Must be closed with [`end_menu_bar!`](@ref).
"""
function begin_menu_bar!(ui::UIContext; height::Float32 = 34.0f0)::Nothing
    th = ui.theme
    idx = push_node!(ui.layout, _make_node(
        NODE_BAR; align = ALIGN_CENTER, gap = 6.0f0, padding = Edges(3.0f0, 10.0f0),
        fixed_h = height, color_bg = th.surface, color_border = th.border
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    end_menu_bar!(ui::UIContext)

Close the open [`begin_menu_bar!`](@ref) container (`0 B` allocation).
"""
function end_menu_bar!(ui::UIContext)::Nothing
    _pop_parent!(ui.layout)
    q = ui.overlays
    ch = q.bar_chain
    if q.menu_bar_open_id != WIDGET_ID_NONE
        if ui.input.last_key == KEY_ESCAPE && !ch.esc_consumed && !q.ctx_menu_prev_active
            q.menu_bar_open_id = WIDGET_ID_NONE
            ui.input.quit = false
            _menu_clear_submenus!(ch)
        elseif ui.input.mouse_clicked && q.menu_bar_hovered_id == WIDGET_ID_NONE &&
               !_menu_chain_contains_id(q, q.pointer_hit_id)
            q.menu_bar_open_id = WIDGET_ID_NONE
            _menu_clear_submenus!(ch)
        end
    end
    return nothing
end

"""
    begin_menu!(ui::UIContext, id::WidgetID, label::String; width = 190.0f0) -> Bool

Emit a menu bar button `label` and open its `Z_POPUP` dropdown when active.
When `true`, emit items with [`ui_menu_item!`](@ref), [`ui_menu_separator!`](@ref),
or [`begin_submenu!`](@ref) and close with [`end_menu!`](@ref).
"""
function begin_menu!(ui::UIContext, id::WidgetID, label::String; width::Float32 = 190.0f0)::Bool
    sid = _scoped_id(ui, id)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = !ui.overlays.modal_active && prev.w > 0.0f0 && hit_test(prev, mp)
    q = ui.overlays
    ch = q.bar_chain
    if hov
        q.menu_bar_hovered_id = sid
        if ui.input.mouse_clicked
            old = q.menu_bar_open_id
            q.menu_bar_open_id = (old == sid) ? WIDGET_ID_NONE : sid
            old != q.menu_bar_open_id && _menu_clear_submenus!(ch)
        elseif q.menu_bar_open_id != WIDGET_ID_NONE && q.menu_bar_open_id != sid
            q.menu_bar_open_id = sid
            _menu_clear_submenus!(ch)
        end
    end

    is_open = q.menu_bar_open_id == sid
    th = ui.theme
    ht, at, moving = state_step_anim!(ui.store, sid, hov, is_open, ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    tidx = push_str!(ui.layout, label)
    tw = measure_text_width(ui.atlas, label, th.font_sm) + 22.0f0
    bg = _lerp_rgba(_lerp_rgba(ColorRGBA(0x00000000), th.surface_alt, ht), th.accent, at)
    bdr = _lerp_rgba(ColorRGBA(0x00000000), th.border_focus, at)
    flags = (hov ? NODE_FLAG_HOVERED : 0x00) | (is_open ? NODE_FLAG_OPEN : 0x00)
    push_node!(ui.layout, _make_node(
        NODE_BUTTON; flags = flags, text_align = _pack_text_align(TEXT_CENTER),
        id = sid, min_w = max(tw, 54.0f0), min_h = 26.0f0,
        text_idx = tidx, font_size = th.font_sm, radius = 4.0f0,
        color_bg = bg, color_border = bdr,
        color_text = th.text
    ))

    is_open || return false
    if ch.sub_opened_by_kb && (abs(mp.x - ch.last_menu_mouse_x) > 1.0f0 || abs(mp.y - ch.last_menu_mouse_y) > 1.0f0)
        ch.sub_opened_by_kb = false
    end
    if !q.ctx_menu_prev_active && ui.input.last_key == KEY_ESCAPE && _menu_open_sub_count(ch) == Int32(0)
        q.menu_bar_open_id = WIDGET_ID_NONE
        ch.esc_consumed = true
        ui.input.quit = false
        _menu_clear_submenus!(ch)
        return false
    end
    _menu_reset_stack_emit!(q)
    drop_id = _scoped_id(ui, widget_id(Int32(77), sid))
    drop_slot = state_get_or_insert!(ui.store, drop_id, ui.frame_index)
    de = drop_slot > Int32(0) ? (@inbounds ui.store.entries[drop_slot]) : _empty_widget_entry()
    kb_idx = Int32(round(de.drag_offset))
    drop_r = de.last_rect
    ch.open_sub_rects[1] = drop_r
    lvl = @inbounds q.menu_stack[1]
    _menu_level_reset!(lvl, sid, drop_id, prev.x, prev.y + prev.h + 2.0f0, prev.x, width, drop_r, kb_idx)
    lvl.kb_want_first = false
    q.menu_depth = Int32(1)
    q.menu_is_context = false
    q.ctx_menu_id = sid
    q.ctx_menu_x = prev.x
    q.ctx_menu_y = prev.y + prev.h + 2.0f0
    q.ctx_menu_w = width
    q.ctx_menu_str_start = q.str_count + Int32(1)
    q.ctx_menu_item_count = Int32(0)
    q.ctx_menu_hovered = Int32(0)
    q.ctx_menu_clicked_item = Int32(0)
    return true
end

"""
    end_menu!(ui::UIContext)

Close an open [`begin_menu!`](@ref) popup (`0 B` allocation).
"""
function end_menu!(ui::UIContext)::Nothing
    q = ui.overlays
    ch = q.bar_chain
    if q.menu_depth > Int32(1)
        _menu_clear_submenus!(ch)
        q.menu_depth = Int32(0)
        _menu_reset_stack_emit!(q)
        error("end_menu! called with unclosed submenu(s)")
    end
    if q.menu_depth == Int32(1)
        lvl = @inbounds q.menu_stack[1]
        if _menu_open_sub_count(ch) > Int32(0) && !ch.sub_touched_this_frame && !ch.sub_opened_by_kb && !ch.chain_closed_this_frame
            ch.sub_close_s += ui.dt
            ui.animating = true
            if ch.sub_close_s >= SUBMENU_HOVER_DELAY_S
                mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
                hit_lvl = _menu_chain_hit_level(ch, mp)
                close_from = hit_lvl >= Int32(1) ? hit_lvl : Int32(1)
                _menu_clear_submenus_from!(ch, close_from)
                @inbounds for k in (Int(close_from) + 1):Int(MENU_STACK_CAP)
                    q.menu_stack[k].emit_ready = false
                end
            end
        end

        if !ch.chain_closed_this_frame && _menu_click_in_padding(ch, lvl, Int32(1), ui)
            ch.chain_closed_this_frame = true
            q.menu_bar_open_id = WIDGET_ID_NONE
            _menu_clear_submenus!(ch)
        end
        if !ch.chain_closed_this_frame && q.menu_bar_open_id == lvl.id && lvl.item_count > Int32(0)
            active_kb_depth = Int32(1) + _menu_open_sub_count(ch)
            _menu_finalize_level_kb!(ui, lvl, Int32(1), active_kb_depth)
            menu_h = lvl.total_h + 8.0f0
            menu_w = _menu_level_required_width(lvl, ui.atlas, ui.theme.font_sm, lvl.min_w)
            px = clamp(lvl.x, ui.viewport.x + 4.0f0,
                       max(ui.viewport.x + ui.viewport.w - menu_w - 4.0f0, ui.viewport.x + 4.0f0))
            py = clamp(lvl.y, ui.viewport.y + 4.0f0,
                       max(ui.viewport.y + ui.viewport.h - menu_h - 4.0f0, ui.viewport.y + 4.0f0))
            menu_r = Rect(px, py, menu_w, menu_h)
            lvl.final_rect = menu_r
            lvl.emit_ready = true
            state_update_rect!(ui.store, lvl.drop_id, menu_r, ui.frame_index)
            @inbounds ch.open_sub_rects[1] = menu_r
            _menu_flush_chain!(q, false, ui.viewport, ui.theme.font_sm,
                               ui.tokens.surface_elevated, ui.theme.border_focus)
        end
    end
    _menu_reset_stack_emit!(q)
    q.menu_depth = Int32(0)
    q.ctx_menu_id = WIDGET_ID_NONE
    q.ctx_menu_item_count = Int32(0)
    q.ctx_menu_clicked_item = Int32(0)
    return nothing
end

"""
    begin_status_bar!(ui::UIContext; height = 28.0f0)

Open a bottom status bar container. Emit items with [`ui_status_item!`](@ref)
and close with [`end_status_bar!`](@ref).
"""
function begin_status_bar!(ui::UIContext; height::Float32 = 28.0f0)::Nothing
    th = ui.theme
    idx = push_node!(ui.layout, _make_node(
        NODE_BAR; align = ALIGN_CENTER, flags = NODE_FLAG_VERTICAL,
        gap = 12.0f0, padding = Edges(2.0f0, 10.0f0),
        fixed_h = height, color_bg = th.surface, color_border = th.border
    ))
    _push_parent!(ui.layout, idx)
    return nothing
end

"""
    ui_status_item!(ui::UIContext, text::String; color = ui.theme.text_muted, mono = false)

Emit a status bar text item inside [`begin_status_bar!`](@ref) (`0 B/frame`).
"""
@inline function ui_status_item!(ui::UIContext, text::String;
                                 color::ColorRGBA = ui.theme.text_muted,
                                 mono::Bool = false, weight::Float32 = 0.0f0)::Nothing
    ui_label!(ui, text; size_px = max(ui.theme.font_sm - 2.0f0, 14.0f0), color = color, weight = weight, mono = mono)
    return nothing
end

"""
    end_status_bar!(ui::UIContext)

Close the open [`begin_status_bar!`](@ref) container (`0 B` allocation).
"""
@inline function end_status_bar!(ui::UIContext)::Nothing
    _pop_parent!(ui.layout)
    return nothing
end

# ---------------------------------------------------------------------------
# Collapsible Accordion Section
# ---------------------------------------------------------------------------

function _emit_section_hdr!(list::DrawList, n::LayoutNode, title::String, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    (r.w <= 4.0f0 || r.h <= 4.0f0) && return nothing
    hov = (n.flags & NODE_FLAG_HOVERED) != 0x00
    is_open = (n.flags & NODE_FLAG_OPEN) != 0x00
    bg = color_a(n.color_bg) > 0x00 ? n.color_bg : (hov ? theme.surface : theme.surface_alt)
    bcol = color_a(n.color_border) > 0x00 ? n.color_border : (hov ? theme.border_focus : theme.border)
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 5.0f0), Fill(bg))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 5.0f0), Stroke(bcol, 1.0f0))
    cx = r.x + 12.0f0
    cy = r.y + r.h * 0.5f0
    if is_open
        draw!(list, Triangle(Vec2(cx - 4.0f0, cy - 3.0f0), Vec2(cx + 4.0f0, cy - 3.0f0), Vec2(cx, cy + 4.0f0)), Fill(theme.accent_hover))
    else
        draw!(list, Triangle(Vec2(cx - 3.0f0, cy - 4.0f0), Vec2(cx + 4.0f0, cy), Vec2(cx - 3.0f0, cy + 4.0f0)), Fill(theme.text_muted))
    end
    ty = r.y + (r.h - n.font_size * 1.15f0) * 0.5f0
    draw_sdf_text!(list, atlas, r.x + 24.0f0, ty, title, n.font_size, theme.text; bold = true)
    return nothing
end

"""
    begin_section!(ui::UIContext, id::WidgetID, title::String; default_open = true, gap = 6.0f0, padding = Edges(6.0f0)) -> Bool

Emit a collapsible accordion section header. When `true` (expanded), emit body widgets
and close with [`end_section!`](@ref).
"""
function begin_section!(ui::UIContext, id::WidgetID, title::String;
                        default_open::Bool = true, gap::Float32 = 6.0f0,
                        padding::Edges = Edges(6.0f0))::Bool
    sid = _scoped_id(ui, id)
    slot = state_get_or_insert!(ui.store, sid, ui.frame_index)
    e = @inbounds ui.store.entries[slot]
    init_done = (e.flags & ENTRY_FLAG_SECTION_INIT) != UInt32(0)
    is_open = init_done ? ((e.flags & ENTRY_FLAG_OPEN) != UInt32(0)) : default_open
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = _hit_visible(ui, e.last_rect, mp)
    if hov && ui.input.mouse_clicked
        is_open = !is_open
    end
    new_flags = (e.flags | ENTRY_FLAG_SECTION_INIT)
    new_flags = is_open ? (new_flags | ENTRY_FLAG_OPEN) : (new_flags & ~ENTRY_FLAG_OPEN)
    state_update_flags!(ui.store, sid, new_flags, ui.frame_index)

    ht, _, moving = state_step_anim!(ui.store, sid, hov, is_open, ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    th = ui.theme
    tidx = push_str!(ui.layout, title)
    nflags = (hov ? NODE_FLAG_HOVERED : 0x00) | (is_open ? NODE_FLAG_OPEN : 0x00)
    push_node!(ui.layout, _make_node(
        NODE_SECTION_HDR; flags = nflags, id = sid, min_h = 30.0f0, fixed_h = 30.0f0,
        text_idx = tidx, font_size = max(th.font_sm - 1.0f0, 14.0f0),
        color_bg = _lerp_rgba(th.surface_alt, th.surface, ht),
        color_border = _lerp_rgba(th.border, th.border_focus, ht)
    ))
    is_open || return false
    begin_vstack!(ui; gap = gap, padding = padding)
    return true
end

"""
    end_section!(ui::UIContext)

Close an expanded [`begin_section!`](@ref) container (`0 B` allocation).
"""
@inline function end_section!(ui::UIContext)::Nothing
    end_container!(ui)
    return nothing
end
