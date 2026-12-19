# Pure Core Phase B Desktop Widgets:
#   - Hierarchical Tree View (`begin_tree_node!`, `end_tree_node!`, `ui_tree_leaf!`)
#   - Searchable ComboBox (`ui_combobox!`)
#   - Interactive HSV Color Picker (`ui_color_picker!`)
#   - Ctrl+K Fuzzy Command Palette (`ui_command_palette!`)
# Zero I/O, zero C/FFI, zero Framebuffer — 0 B/frame & --trim=safe.

# ---------------------------------------------------------------------------
# Hierarchical Tree View
# ---------------------------------------------------------------------------

function _emit_tree_row!(list::DrawList, n::LayoutNode, label::String, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    (r.w <= 4.0f0 || r.h <= 4.0f0) && return nothing
    depth = max(Int(round(n.aux)), 0)
    hov = (n.flags & NODE_FLAG_HOVERED) != 0x00
    sel = (n.flags & NODE_FLAG_CHECKED) != 0x00
    foc = (n.flags & NODE_FLAG_FOCUSED) != 0x00
    is_open = (n.flags & NODE_FLAG_OPEN) != 0x00
    has_children = (n.flags & NODE_FLAG_HAS_BORDER) != 0x00

    if sel
        draw!(list, RoundedRect(r.x, r.y + 1.0f0, r.w, max(r.h - 2.0f0, 2.0f0), 4.0f0),
              Fill(with_alpha(theme.accent, 0x55)))
    elseif color_a(n.color_bg) > 0x00
        draw!(list, RoundedRect(r.x, r.y + 1.0f0, r.w, max(r.h - 2.0f0, 2.0f0), 4.0f0),
              Fill(n.color_bg))
    elseif hov
        draw!(list, RoundedRect(r.x, r.y + 1.0f0, r.w, max(r.h - 2.0f0, 2.0f0), 4.0f0),
              Fill(with_alpha(theme.surface_alt, 0xd0)))
    end
    foc && draw!(list, RoundedRect(r.x, r.y + 1.0f0, r.w, max(r.h - 2.0f0, 2.0f0), 4.0f0),
                 Stroke(theme.border_focus, 1.0f0))

    indent = 16.0f0
    guide_col = with_alpha(theme.border, 0x60)
    for d in 0:(depth - 1)
        gx = r.x + 10.0f0 + Float32(d) * indent
        draw!(list, Line(gx, r.y, gx, r.y + r.h), Stroke(guide_col, 1.0f0))
    end

    bx = r.x + 6.0f0 + Float32(depth) * indent
    cy = r.y + r.h * 0.5f0
    if has_children
        cx = bx + 6.0f0
        if is_open
            draw!(list, Triangle(Vec2(cx - 4.0f0, cy - 2.5f0), Vec2(cx + 4.0f0, cy - 2.5f0), Vec2(cx, cy + 3.5f0)), Fill(theme.text_muted))
        else
            draw!(list, Triangle(Vec2(cx - 2.5f0, cy - 4.0f0), Vec2(cx + 3.5f0, cy), Vec2(cx - 2.5f0, cy + 4.0f0)), Fill(theme.text_muted))
        end
    end
    icon_x = bx + 16.0f0
    draw_icon!(list, IconKind(UInt8(n.tb_idx)), icon_x, cy - 7.0f0, 14.0f0, sel ? theme.accent_hover : theme.text_muted)
    ty = r.y + (r.h - n.font_size * 1.15f0) * 0.5f0
    draw_sdf_text!(list, atlas, icon_x + 19.0f0, ty, label, n.font_size, sel ? theme.text : n.color_text)
    return nothing
end

"""
    begin_tree_node!(ui::UIContext, id::WidgetID, label::String; default_open = false, selected = false) -> Tuple{Bool, Bool}

Emit a hierarchical tree node with disclosure triangle and return `(is_open, clicked)`.
When `is_open == true`, emit child nodes and close with [`end_tree_node!`](@ref).
"""
function begin_tree_node!(ui::UIContext, id::WidgetID, label::String;
                          default_open::Bool = false, selected::Bool = false,
                          icon::IconKind = ICON_FOLDER)::Tuple{Bool, Bool}
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    slot = state_get_or_insert!(ui.store, sid, ui.frame_index)
    e = @inbounds ui.store.entries[slot]
    init_done = (e.flags & ENTRY_FLAG_TREE_INIT) != UInt32(0)
    is_open = init_done ? ((e.flags & ENTRY_FLAG_OPEN) != UInt32(0)) : default_open
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    prev = e.last_rect
    hov = _hit_visible(ui, prev, mp)
    clicked = false
    if hov
        ui.hot_id = sid
        if ui.input.mouse_clicked
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
            clicked = true
            chev_x = prev.x + 6.0f0 + Float32(ui.tree_depth) * 16.0f0 + 18.0f0
            if ui.input.mouse_double_clicked || mp.x <= chev_x
                is_open = !is_open
            end
        end
    end
    foc = (ui.focus.focused_id == sid) && _keys_allowed(ui)
    if foc
        ui.input.last_key == KEY_RIGHT && (is_open = true)
        ui.input.last_key == KEY_LEFT && (is_open = false)
        if ui.input.last_key == KEY_RETURN || ui.input.last_key == KEY_SPACE
            is_open = !is_open
            clicked = true
        end
    end

    new_flags = e.flags | ENTRY_FLAG_TREE_INIT
    new_flags = is_open ? (new_flags | ENTRY_FLAG_OPEN) : (new_flags & ~ENTRY_FLAG_OPEN)
    state_update_flags!(ui.store, sid, new_flags, ui.frame_index)

    ht, _, moving = state_step_anim!(ui.store, sid, hov, selected, ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    th = ui.theme
    tidx = push_str!(ui.layout, label)
    nflags = NODE_FLAG_HAS_BORDER |
             (hov ? NODE_FLAG_HOVERED : 0x00) |
             (selected ? NODE_FLAG_CHECKED : 0x00) |
             (foc ? NODE_FLAG_FOCUSED : 0x00) |
             (is_open ? NODE_FLAG_OPEN : 0x00)
    push_node!(ui.layout, _make_node(
        NODE_TREE_ROW; flags = nflags, id = sid, min_h = _row_height(ui, 26f0), fixed_h = _row_height(ui, 26f0),
        text_idx = tidx, tb_idx = Int32(UInt8(icon)), font_size = max(th.font_sm - 2.0f0, 14.0f0),
        aux = Float32(ui.tree_depth),
        color_bg = _lerp_rgba(ColorRGBA(0x00000000), with_alpha(th.surface_alt, 0xd0), ht),
        color_text = th.text_muted
    ))
    if is_open
        ui.tree_depth += Int32(1)
        return (true, clicked)
    end
    return (false, clicked)
end

"""
    end_tree_node!(ui::UIContext)

Close an expanded [`begin_tree_node!`](@ref) indentation level (`0 B` allocation).
"""
@inline function end_tree_node!(ui::UIContext)::Nothing
    ui.tree_depth > Int32(0) && (ui.tree_depth -= Int32(1))
    return nothing
end

"""
    ui_tree_leaf!(ui::UIContext, id::WidgetID, label::String; selected = false, height = 24.0f0) -> Bool

Emit a leaf row in a [`begin_tree_node!`](@ref) tree and return `true` on click (`0 B/frame`).
"""
function ui_tree_leaf!(ui::UIContext, id::WidgetID, label::String;
                       selected::Bool = false, icon::IconKind = ICON_SETTINGS)::Bool
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = _hit_visible(ui, prev, mp)
    clicked = false
    if hov
        ui.hot_id = sid
        if ui.input.mouse_clicked
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
            clicked = true
        end
    end
    foc = (ui.focus.focused_id == sid) && _keys_allowed(ui)
    if foc && (ui.input.last_key == KEY_RETURN || ui.input.last_key == KEY_SPACE)
        clicked = true
    end
    ht, _, moving = state_step_anim!(ui.store, sid, hov, selected, ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    th = ui.theme
    tidx = push_str!(ui.layout, label)
    nflags = (hov ? NODE_FLAG_HOVERED : 0x00) |
             (selected ? NODE_FLAG_CHECKED : 0x00) |
             (foc ? NODE_FLAG_FOCUSED : 0x00)
    push_node!(ui.layout, _make_node(
        NODE_TREE_ROW; flags = nflags, id = sid, min_h = _row_height(ui, 26f0), fixed_h = _row_height(ui, 26f0),
        text_idx = tidx, tb_idx = Int32(UInt8(icon)), font_size = max(th.font_sm - 2.0f0, 14.0f0),
        aux = Float32(ui.tree_depth),
        color_bg = _lerp_rgba(ColorRGBA(0x00000000), with_alpha(th.surface_alt, 0xd0), ht),
        color_text = th.text_muted
    ))
    return clicked
end

# ---------------------------------------------------------------------------
# Zero-Alloc ASCII Case-Insensitive Substring Matcher & Searchable ComboBox
# ---------------------------------------------------------------------------

@inline function _ascii_lower(b::UInt8)::UInt8
    return (b >= UInt8('A') && b <= UInt8('Z')) ? (b + UInt8(32)) : b
end

function _contains_ci_bytes(haystack::String, needle::Vector{UInt8}, nlen::Int)::Bool
    nlen <= 0 && return true
    hlen = ncodeunits(haystack)
    nlen > hlen && return false
    limit = hlen - nlen + 1
    @inbounds for i in 1:limit
        ok = true
        for j in 1:nlen
            if _ascii_lower(codeunit(haystack, i + j - 1)) != _ascii_lower(needle[j])
                ok = false
                break
            end
        end
        ok && return true
    end
    return false
end

@inline function _tb_reset_empty!(tb::TextBuffer)::Nothing
    tb.len = Int32(0)
    tb.cursor = Int32(0)
    tb.sel_anchor = Int32(-1)
    edit_history_clear!(tb.history)
    return nothing
end

function _combobox_filter!(st::ComboBoxState, options::Vector{String})::Nothing
    cap = length(st.matched_idx)
    n = length(options)
    if n > cap
        resize!(st.matched_idx, n)
        old = length(st.matched_labels)
        resize!(st.matched_labels, n)
        @inbounds for k in (old + 1):n
            st.matched_labels[k] = ""
        end
    end
    qlen = Int(st.filter.len)
    cnt = 0
    @inbounds for i in 1:n
        opt = options[i]
        if _contains_ci_bytes(opt, st.filter.bytes, qlen)
            cnt += 1
            st.matched_idx[cnt] = Int32(i)
            st.matched_labels[cnt] = opt
        end
    end
    st.match_count = Int32(cnt)
    return nothing
end

function _combobox_popup!(ui::UIContext, sid::WidgetID, prev::Rect, st::ComboBoxState,
                          options::Vector{String}, sel::Int32, width::Float32, was_open::Bool)::Int32
    _combobox_filter!(st, options)
    cnt = Int(st.match_count)
    item_h = density_metrics(ui).row_h
    list_h = Float32(max(cnt, 1)) * item_h + 8.0f0
    pop_w = max(prev.w, width)
    px = clamp(prev.x, ui.viewport.x + 4.0f0, max(ui.viewport.x + ui.viewport.w - pop_w - 4.0f0, ui.viewport.x + 4.0f0))
    py = prev.y + prev.h + 4.0f0
    if py + list_h > ui.viewport.y + ui.viewport.h - 4.0f0
        py = max(prev.y - list_h - 4.0f0, ui.viewport.y + 4.0f0)
    end
    list_r = Rect(px, py, pop_w, list_h)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov_row = Int32(0)
    if was_open && hit_test(list_r, mp) && cnt > 0
        if mp.y >= list_r.y + 4.0f0 && mp.y < list_r.y + list_r.h - 4.0f0
            hov_row = clamp(unsafe_trunc(Int32, floor((mp.y - (list_r.y + 4.0f0)) / item_h)) + Int32(1), Int32(1), Int32(cnt))
        end
        if ui.input.mouse_clicked && hov_row >= Int32(1)
            sel = @inbounds st.matched_idx[hov_row]
            st.is_open = false
            _tb_reset_empty!(st.filter)
        end
    elseif was_open && ui.input.mouse_clicked && !hit_test(prev, mp)
        st.is_open = false
    end

    if st.is_open
        _overlay_push_item!(ui.overlays, OverlayItem(
            OVERLAY_MODAL_CAPTURE, Z_POPUP, sid, ui.viewport,
            Int32(0), Int32(0), Int32(0), Int32(0),
            0.0f0, 15.0f0, ColorRGBA(0x00000000), ColorRGBA(0x00000000)
        ))
        start_idx = Int32(Int(ui.overlays.str_count) + 1)
        if cnt > 0
            @inbounds for i in 1:cnt
                _overlay_push_str!(ui.overlays, st.matched_labels[i], "")
            end
        else
            _overlay_push_str!(ui.overlays, "(No matches)", "")
        end
        _overlay_push_item!(ui.overlays, OverlayItem(
            OVERLAY_DROPDOWN, Z_POPUP, sid, list_r,
            start_idx, Int32(max(cnt, 1)), Int32(0), hov_row,
            item_h, ui.theme.font_sm, ui.tokens.surface_elevated, ui.theme.border_focus
        ))
    end
    return sel
end

function _combobox_handle_keys!(ui::UIContext, st::ComboBoxState, sel::Int32)::Int32
    ui.overlays.menu_keys_captured && return sel
    if ui.input.last_key == KEY_ESCAPE && st.is_open
        st.is_open = false
        ui.input.quit = false
    elseif ui.input.text_len > Int32(0) || ui.input.last_key == KEY_BACKSPACE || ui.input.last_key == KEY_DELETE
        st.is_open = true
        text_buffer_handle_input!(st.filter, ui.input)
    elseif ui.input.last_key == KEY_RETURN && st.is_open && st.match_count > Int32(0)
        sel = @inbounds st.matched_idx[1]
        st.is_open = false
        _tb_reset_empty!(st.filter)
    end
    return sel
end

"""
    ui_combobox!(ui::UIContext, id::WidgetID, st::ComboBoxState, options::Vector{String}, selected::Int32; placeholder = "Filter...", width = 220.0f0, height = 30.0f0, weight = 0.0f0, text_align = TEXT_START) -> Int32

Emit a searchable dropdown combobox backed by [`ComboBoxState`](@ref) and return the selected 1-based index (`0 B/frame`).

`options` comes before `selected`. That order is the opposite of [`ui_dropdown!`](@ref).
"""
function ui_combobox!(ui::UIContext, id::WidgetID, st::ComboBoxState,
                      options::Vector{String}, selected::Int32;
                      placeholder::String = "Filter...",
                      width::Float32 = 220.0f0, height::Float32 = _control_height(ui, 30f0),
                      weight::Float32 = 0.0f0,
                      text_align::TextAlign = TEXT_START)::Int32
    n = length(options)
    sel = n > 0 ? clamp(selected, Int32(1), Int32(n)) : Int32(0)
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    was_open = st.is_open
    hov = _hit_visible(ui, prev, mp) ||
          (was_open && !ui.overlays.modal_active && ui.overlays.pointer_hit_id == sid && prev.w > 0.0f0 && hit_test(prev, mp))
    if hov
        ui.hot_id = sid
        if ui.input.mouse_clicked
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
            st.is_open = !st.is_open
        end
    end
    foc = (ui.focus.focused_id == sid) && _keys_allowed(ui)
    foc && (sel = _combobox_handle_keys!(ui, st, sel))

    if st.is_open && prev.w > 0.0f0
        sel = _combobox_popup!(ui, sid, prev, st, options, sel, width, was_open)
    end

    disp = if st.is_open && st.filter.len > Int32(0)
        text_buffer_string(st.filter)
    elseif st.is_open
        placeholder
    elseif sel >= Int32(1) && sel <= Int32(n)
        @inbounds options[sel]
    else
        placeholder
    end
    tidx = push_str!(ui.layout, disp)
    th = ui.theme
    ht, at, moving = state_step_anim!(ui.store, sid, hov, st.is_open, ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    nflags = (hov ? NODE_FLAG_HOVERED : 0x00) | (foc ? NODE_FLAG_FOCUSED : 0x00) | (st.is_open ? NODE_FLAG_OPEN : 0x00)
    push_node!(ui.layout, _make_node(
        NODE_DROPDOWN; fixed_h = _compact_height(ui, height), flags = nflags, text_align = _pack_text_align(text_align),
        id = sid, min_w = width, min_h = height,
        weight = weight, text_idx = tidx, font_size = th.font_sm, radius = th.radius_sm,
        color_bg = _lerp_rgba(th.surface_alt, th.surface, ht * 0.6f0),
        color_border = _lerp_rgba(th.border, th.border_focus, max(ht * 0.5f0, at)),
        color_text = (st.is_open && st.filter.len == Int32(0)) ? th.text_muted : th.text
    ))
    return sel
end

# ---------------------------------------------------------------------------
# Interactive HSV Color Picker (`ui_color_picker!`)
# ---------------------------------------------------------------------------

function _refresh_color_picker_textures!(st::ColorPickerState)::Nothing
    if st.hue_tex.version == UInt64(1)
        w = Int(st.hue_tex.width)
        h = Int(st.hue_tex.height)
        @inbounds for y in 1:h
            hv = Float32(y - 1) / Float32(max(h - 1, 1))
            c = hsv_to_rgba(hv, 1.0f0, 1.0f0)
            for x in 1:w
                texture_set_pixel!(st.hue_tex, x, y, c)
            end
        end
        texture_mark_dirty!(st.hue_tex)
    end
    if abs(st.h - st.cached_h) > 1.0f-4
        w = Int(st.sv_tex.width)
        h = Int(st.sv_tex.height)
        @inbounds for y in 1:h
            vv = 1.0f0 - Float32(y - 1) / Float32(max(h - 1, 1))
            for x in 1:w
                sv = Float32(x - 1) / Float32(max(w - 1, 1))
                texture_set_pixel!(st.sv_tex, x, y, hsv_to_rgba(st.h, sv, vv))
            end
        end
        texture_mark_dirty!(st.sv_tex)
        st.cached_h = st.h
    end
    return nothing
end

@inline function _cp_rects(r::Rect)
    hue_w = 20.0f0
    foot_h = 26.0f0
    gap = 8.0f0
    sv_w = max(r.w - hue_w - gap, 20.0f0)
    sv_h = max(r.h - foot_h - gap, 20.0f0)
    sv_r = Rect(r.x, r.y, sv_w, sv_h)
    hue_r = Rect(r.x + sv_w + gap, r.y, hue_w, sv_h)
    sw_r = Rect(r.x, r.y + sv_h + gap, 32.0f0, foot_h - 4.0f0)
    return (sv_r, hue_r, sw_r)
end

function _emit_color_picker!(list::DrawList, r::Rect, st::ColorPickerState, atlas::SDFFontAtlas, theme::Theme)::Nothing
    (r.w <= 40.0f0 || r.h <= 40.0f0) && return nothing
    _refresh_color_picker_textures!(st)
    sv_r, hue_r, sw_r = _cp_rects(r)
    draw!(list, sv_r, st.sv_tex)
    draw!(list, sv_r, Stroke(theme.border, 1.0f0))
    draw!(list, hue_r, st.hue_tex)
    draw!(list, hue_r, Stroke(theme.border, 1.0f0))

    sx = sv_r.x + st.s * sv_r.w
    sy = sv_r.y + (1.0f0 - st.v) * sv_r.h
    draw!(list, Circle(sx, sy, 5.0f0), Stroke(rgba(255, 255, 255), 1.5f0))
    hy = hue_r.y + st.h * hue_r.h
    draw!(list, Line(hue_r.x - 1.0f0, hy, hue_r.x + hue_r.w + 1.0f0, hy), Stroke(rgba(255, 255, 255), 2.0f0))

    col = hsv_to_rgba(st.h, st.s, st.v, st.alpha)
    draw!(list, RoundedRect(sw_r.x, sw_r.y, sw_r.w, sw_r.h, 4.0f0), Fill(col))
    draw!(list, RoundedRect(sw_r.x, sw_r.y, sw_r.w, sw_r.h, 4.0f0), Stroke(theme.border, 1.0f0))
    tx = sw_r.x + sw_r.w + 8.0f0
    ty = sw_r.y + 3.0f0
    cx = draw_sdf_text!(list, atlas, tx, ty, "RGB(", 13.0f0, theme.text_muted)
    cx = draw_sdf_int!(list, atlas, cx + 1.0f0, ty, Int32(color_r(col)), 13.0f0, theme.text)
    cx = draw_sdf_text!(list, atlas, cx + 1.0f0, ty, ",", 13.0f0, theme.text_muted)
    cx = draw_sdf_int!(list, atlas, cx + 2.0f0, ty, Int32(color_g(col)), 13.0f0, theme.text)
    cx = draw_sdf_text!(list, atlas, cx + 1.0f0, ty, ",", 13.0f0, theme.text_muted)
    cx = draw_sdf_int!(list, atlas, cx + 2.0f0, ty, Int32(color_b(col)), 13.0f0, theme.text)
    draw_sdf_text!(list, atlas, cx + 1.0f0, ty, ")", 13.0f0, theme.text_muted)
    return nothing
end

"""
    ui_color_picker!(ui::UIContext, id::WidgetID, st::ColorPickerState; width = 220.0f0, height = 160.0f0, weight = 0.0f0) -> ColorRGBA

Emit an interactive HSV color picker backed by [`ColorPickerState`](@ref) and return the selected [`ColorRGBA`](@ref).
"""
function ui_color_picker!(ui::UIContext, id::WidgetID, st::ColorPickerState;
                          width::Float32 = 220.0f0, height::Float32 = 170.0f0,
                          weight::Float32 = 0.0f0)::Tuple{ColorRGBA, Bool}
    sid = _scoped_id(ui, id)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    changed = false
    if prev.w > 40.0f0 && prev.h > 40.0f0
        sv_r, hue_r, _ = _cp_rects(prev)
        if ui.input.mouse_clicked
            st.dragging_sv = false
            st.dragging_hue = false
            if _hit_visible(ui, sv_r, mp)
                st.dragging_sv = true
                ui.active_id = sid
            elseif _hit_visible(ui, hue_r, mp)
                st.dragging_hue = true
                ui.active_id = sid
            end
        end
        if st.dragging_sv
            if ui.input.mouse_down
                st.s = clamp((mp.x - sv_r.x) / max(sv_r.w, 1.0f0), 0.0f0, 1.0f0)
                st.v = clamp(1.0f0 - (mp.y - sv_r.y) / max(sv_r.h, 1.0f0), 0.0f0, 1.0f0)
                changed = true
            else
                st.dragging_sv = false
            end
        elseif st.dragging_hue
            if ui.input.mouse_down
                st.h = clamp((mp.y - hue_r.y) / max(hue_r.h, 1.0f0), 0.0f0, 1.0f0)
                changed = true
            else
                st.dragging_hue = false
            end
        end
    end
    idx = push_color_picker!(ui.layout, st)
    push_node!(ui.layout, _make_node(
        NODE_COLOR_PICKER; id = sid, min_w = width, min_h = height,
        fixed_w = width, fixed_h = height, weight = weight, tb_idx = idx
    ))
    return (hsv_to_rgba(st.h, st.s, st.v, st.alpha), changed)
end

# ---------------------------------------------------------------------------
# Ctrl+K Fuzzy Command Palette (`Z_MODAL`)
# ---------------------------------------------------------------------------

"""
    open_command_palette!(st::CommandPaletteState)

Open the [`CommandPaletteState`](@ref) modal overlay and reset its query buffer.
"""
function open_command_palette!(st::CommandPaletteState)::Nothing
    st.is_open = true
    _tb_reset_empty!(st.query)
    st.selected_idx = Int32(1)
    return nothing
end

"""
    close_command_palette!(st::CommandPaletteState)

Close the [`CommandPaletteState`](@ref) modal overlay (`0 B` allocation).
"""
@inline function close_command_palette!(st::CommandPaletteState)::Nothing
    st.is_open = false
    return nothing
end

function _palette_filter!(st::CommandPaletteState, items::Vector{CommandItem})::Nothing
    n = length(items)
    if n > length(st.matched_idx)
        resize!(st.matched_idx, n)
    end
    qlen = Int(st.query.len)
    cnt = 0
    @inbounds for i in 1:n
        it = items[i]
        if _contains_ci_bytes(it.label, st.query.bytes, qlen) ||
           _contains_ci_bytes(it.category, st.query.bytes, qlen)
            cnt += 1
            st.matched_idx[cnt] = Int32(i)
        end
    end
    st.match_count = Int32(cnt)
    if cnt > 0
        st.selected_idx = clamp(st.selected_idx, Int32(1), Int32(cnt))
    else
        st.selected_idx = Int32(0)
    end
    return nothing
end

"""
    ui_command_palette!(ui::UIContext, id::WidgetID, st::CommandPaletteState, items::Vector{CommandItem}; width = 480.0f0, height = 340.0f0) -> Int32

Emit the `Ctrl+K` modal command palette when `st.is_open` is `true`, returning the triggered
[`CommandItem`](@ref) `.id` or `Int32(0)`.
"""
function ui_command_palette!(ui::UIContext, id::WidgetID, st::CommandPaletteState,
                              items::Vector{CommandItem};
                              width::Float32 = 520.0f0, height::Float32 = 340.0f0)::Int32
    st.is_open || return Int32(0)
    was_open = ui.overlays.modal_active
    executed = Int32(0)
    close_req = begin_modal!(ui, id, "Command Palette (Esc to close)"; width = width, height = height, padding = Edges(12.0f0), gap = 8.0f0)
    in_id = widget_id("cp_query", id)
    request_focus!(ui, in_id)
    ui_text_input!(ui, in_id, st.query; placeholder = "Type a command...", height = _control_height(ui, 34f0))

    _palette_filter!(st, items)
    cnt = Int(st.match_count)
    if ui.input.last_key == KEY_DOWN && cnt > 0
        st.selected_idx = st.selected_idx >= Int32(cnt) ? Int32(1) : (st.selected_idx + Int32(1))
    elseif ui.input.last_key == KEY_UP && cnt > 0
        st.selected_idx = st.selected_idx <= Int32(1) ? Int32(cnt) : (st.selected_idx - Int32(1))
    elseif was_open && ui.input.last_key == KEY_RETURN && cnt > 0 && st.selected_idx >= Int32(1)
        @inbounds executed = items[st.matched_idx[st.selected_idx]].id
        st.is_open = false
    end

    th = ui.theme
    begin_scroll!(ui, widget_id("cp_list", id); weight = 1.0f0, gap = 4.0f0, padding = Edges(4.0f0))
    vis = min(cnt, 10)
    @inbounds for r in 1:vis
        it = items[st.matched_idx[r]]
        is_sel = Int32(r) == st.selected_idx
        push_style!(ui; accent = is_sel ? th.accent : th.surface_alt,
                    accent_hover = th.accent_hover, radius_sm = 4.0f0)
        if ui_button!(ui, widget_id(Int32(r), id), it.label; height = _row_height(ui, 28f0)) && was_open
            executed = it.id
            st.is_open = false
        end
        pop_style!(ui)
    end
    cnt == 0 && ui_label!(ui, "No matching commands"; size_px = 13.0f0, color = th.text_muted)
    end_scroll!(ui)
    end_modal!(ui)
    close_req && (st.is_open = false)
    !st.is_open && overlay_clear_modal_capture!(ui.overlays, _scoped_id(ui, id))
    return executed
end
