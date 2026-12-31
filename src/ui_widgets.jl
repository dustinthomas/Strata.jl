# Pure Core Interactive Widgets & Zero-Alloc TextBuffer Editing.
# Zero I/O, zero C/FFI, zero Framebuffer — 100% concrete and --trim=safe.

@inline function _utf8_prev_boundary(bytes::Vector{UInt8}, pos::Int32)::Int32
    pos <= Int32(0) && return Int32(0)
    p = Int(pos) - 1
    @inbounds while p > 0 && (bytes[p + 1] & 0xc0) == 0x80
        p -= 1
    end
    return Int32(p)
end

@inline function _utf8_next_boundary(bytes::Vector{UInt8}, len::Int32, pos::Int32)::Int32
    pos >= len && return len
    p = Int(pos) + 1
    n = Int(len)
    @inbounds while p < n && (bytes[p + 1] & 0xc0) == 0x80
        p += 1
    end
    return Int32(p)
end

@inline function _utf8_snap_boundary(bytes::Vector{UInt8}, len::Int32, pos::Int32)::Int32
    p = clamp(Int(pos), 0, Int(len))
    n = Int(len)
    @inbounds while p > 0 && p < n && (bytes[p + 1] & 0xc0) == 0x80
        p -= 1
    end
    return Int32(p)
end

@inline function _decode_char_at(bytes::Vector{UInt8}, i::Int, hi::Int)::Tuple{Char, Int}
    @inbounds begin
        b0 = bytes[i]
        avail = hi - i + 1
        b1 = avail >= 2 ? bytes[i + 1] : 0x00
        b2 = avail >= 3 ? bytes[i + 2] : 0x00
        b3 = avail >= 4 ? bytes[i + 3] : 0x00
        cp, step = _decode_utf8_cp(b0, b1, b2, b3, avail)
        return (Char(cp), step)
    end
end

function _grapheme_next_boundary(bytes::Vector{UInt8}, len::Int32, pos::Int32)::Int32
    n = Int(len)
    p = clamp(Int(pos), 0, n)
    p >= n && return len
    @inbounds begin
        b0 = bytes[p + 1]
        if b0 < 0x80
            if p + 1 >= n
                return len
            end
            b1 = bytes[p + 2]
            if b1 < 0x80 && !(b0 == 0x0d && b1 == 0x0a)
                return Int32(p + 1)
            end
        end
    end
    i = p + 1
    c1, step1 = _decode_char_at(bytes, i, n)
    i += step1
    i > n && return Int32(n)
    st = Ref{Int32}(0)
    while i <= n
        c2, step2 = _decode_char_at(bytes, i, n)
        Base.Unicode.isgraphemebreak!(st, c1, c2) && return Int32(i - 1)
        c1 = c2
        i += step2
    end
    return Int32(n)
end

function _grapheme_prev_boundary(bytes::Vector{UInt8}, pos::Int32)::Int32
    p = Int(pos)
    p <= 0 && return Int32(0)
    @inbounds begin
        b_prev = bytes[p]
        if b_prev < 0x80 && !(p >= 2 && b_prev == 0x0a && bytes[p - 1] == 0x0d)
            return Int32(p - 1)
        end
    end
    start = p - 1
    @inbounds while start > 0 && (bytes[start] >= 0x80 || bytes[start] == 0x0d || bytes[start] == 0x0a)
        start -= 1
    end
    if start > 0
        # Include the preceding ASCII base byte so combining marks attach to it
        start -= 1
    end
    i = start + 1
    c1, step1 = _decode_char_at(bytes, i, p)
    i += step1
    last_break = start
    st = Ref{Int32}(0)
    while i <= p
        c2, step2 = _decode_char_at(bytes, i, p)
        if Base.Unicode.isgraphemebreak!(st, c1, c2)
            last_break = i - 1
        end
        c1 = c2
        i += step2
    end
    return Int32(last_break)
end

"""
    text_buffer_has_selection(tb::TextBuffer) -> Bool

Return `true` if `tb` currently has a non-empty text selection (`0 B` allocation).
"""
@inline text_buffer_has_selection(tb::TextBuffer)::Bool =
    tb.sel_anchor >= Int32(0) && tb.sel_anchor != tb.cursor

"""
    text_buffer_selection_range(tb::TextBuffer) -> Tuple{Int32, Int32}

Return the ordered `(start_byte, end_byte)` selection range in `tb` (`0 B` allocation).
"""
@inline function text_buffer_selection_range(tb::TextBuffer)::Tuple{Int32, Int32}
    tb.sel_anchor < Int32(0) && return (tb.cursor, tb.cursor)
    return tb.sel_anchor <= tb.cursor ? (tb.sel_anchor, tb.cursor) : (tb.cursor, tb.sel_anchor)
end

"""
    text_buffer_delete_selection!(tb::TextBuffer) -> Bool

Delete the active selection in `tb` if non-empty, returning `true` if modified (`0 B` allocation).
"""
function text_buffer_delete_selection!(tb::TextBuffer; record::Bool = true)::Bool
    # an empty selection (anchor == cursor) is left behind by a plain click; drop it so a later
    # Backspace/Delete/typing cannot leave a stale anchor past the end of the text
    tb.sel_anchor == tb.cursor && (tb.sel_anchor = Int32(-1))
    text_buffer_has_selection(tb) || return false
    s0, s1 = text_buffer_selection_range(tb)
    del_n = Int(s1 - s0)
    cb_cur = tb.cursor
    record && edit_history_record!(tb.history, 0x02, s0, tb.bytes, Int(s0), del_n, cb_cur, s0)
    tail_n = Int(tb.len - s1)
    @inbounds for i in 1:tail_n
        tb.bytes[Int(s0) + i] = tb.bytes[Int(s1) + i]
    end
    tb.len -= Int32(del_n)
    tb.cursor = s0
    tb.sel_anchor = Int32(-1)
    tb.blink_t = 0.0f0
    return true
end

"""
    text_buffer_insert_bytes!(tb::TextBuffer, src::Vector{UInt8}, n::Int32; record::Bool = true) -> Bool

Insert `min(n, length(src))` bytes from `src` at `tb.cursor`, replacing a selection first.
Returns `true` when the buffer changes. `record = false` skips the undo slab.
"""
function text_buffer_insert_bytes!(tb::TextBuffer, src::Vector{UInt8}, n::Int32; record::Bool = true)::Bool
    cnt = min(Int(n), length(src))
    cnt <= 0 && return false
    text_buffer_delete_selection!(tb; record = record)
    cb_cur = tb.cursor
    new_len = Int(tb.len) + cnt
    if new_len > length(tb.bytes)
        resize!(tb.bytes, max(new_len, length(tb.bytes) * 2))
    end
    cur = Int(tb.cursor)
    old_len = Int(tb.len)
    @inbounds for i in old_len:-1:(cur + 1)
        tb.bytes[i + cnt] = tb.bytes[i]
    end
    @inbounds for i in 1:cnt
        tb.bytes[cur + i] = src[i]
    end
    tb.len = Int32(new_len)
    tb.cursor = Int32(cur + cnt)
    tb.sel_anchor = Int32(-1)
    tb.blink_t = 0.0f0
    record && edit_history_record!(tb.history, 0x01, Int32(cur), src, 0, cnt, cb_cur, tb.cursor)
    return true
end

"""
    text_buffer_backspace!(tb::TextBuffer; record::Bool = true) -> Bool

Delete the active selection, or the UTF-8 codepoint before the cursor when there is no selection.
Returns `true` when the buffer changes. `record = false` skips the undo slab.
"""
function text_buffer_backspace!(tb::TextBuffer; record::Bool = true)::Bool
    text_buffer_delete_selection!(tb; record = record) && return true
    tb.cursor <= Int32(0) && return false
    cb_cur = tb.cursor
    prev = _grapheme_prev_boundary(tb.bytes, tb.cursor)
    del_n = Int(tb.cursor - prev)
    record && edit_history_record!(tb.history, 0x02, prev, tb.bytes, Int(prev), del_n, cb_cur, prev)
    tail_n = Int(tb.len - tb.cursor)
    @inbounds for i in 1:tail_n
        tb.bytes[Int(prev) + i] = tb.bytes[Int(tb.cursor) + i]
    end
    tb.len -= Int32(del_n)
    tb.cursor = prev
    tb.blink_t = 0.0f0
    return true
end

"""
    text_buffer_delete!(tb::TextBuffer; record::Bool = true) -> Bool

Delete the active selection, or the UTF-8 codepoint after the cursor when there is no selection.
Returns `true` when the buffer changes. `record = false` skips the undo slab.
"""
function text_buffer_delete!(tb::TextBuffer; record::Bool = true)::Bool
    text_buffer_delete_selection!(tb; record = record) && return true
    tb.cursor >= tb.len && return false
    cb_cur = tb.cursor
    nxt = _grapheme_next_boundary(tb.bytes, tb.len, tb.cursor)
    del_n = Int(nxt - tb.cursor)
    record && edit_history_record!(tb.history, 0x02, tb.cursor, tb.bytes, Int(tb.cursor), del_n, cb_cur, tb.cursor)
    tail_n = Int(tb.len - nxt)
    @inbounds for i in 1:tail_n
        tb.bytes[Int(tb.cursor) + i] = tb.bytes[Int(nxt) + i]
    end
    tb.len -= Int32(del_n)
    tb.blink_t = 0.0f0
    return true
end

function _raw_buf_apply!(bytes::Vector{UInt8}, cur_len::Int32, op_insert::Bool,
                         pos::Int32, slab::Vector{UInt8}, slab_off::Int32, len::Int32)::Int32
    p = Int(pos)
    cnt = Int(len)
    n = Int(cur_len)
    if op_insert
        need = n + cnt
        need > length(bytes) && resize!(bytes, max(need, length(bytes) * 2))
        @inbounds for i in n:-1:(p + 1)
            bytes[i + cnt] = bytes[i]
        end
        @inbounds for i in 1:cnt
            bytes[p + i] = slab[Int(slab_off) + i]
        end
        return Int32(need)
    else
        tail = n - (p + cnt)
        @inbounds for i in 1:tail
            bytes[p + i] = bytes[p + cnt + i]
        end
        return Int32(max(n - cnt, 0))
    end
end

"""
    text_buffer_undo!(tb::TextBuffer) -> Bool

Undo the most recent edit in `tb` using its preallocated [`EditHistory`](@ref) (`0 B` allocation).
"""
function text_buffer_undo!(tb::TextBuffer)::Bool
    edit_history_can_undo(tb.history) || return false
    h = tb.history
    while h.cursor > Int32(0)
        op = @inbounds h.ops[h.cursor]
        h.cursor -= Int32(1)
        tb.len = _raw_buf_apply!(tb.bytes, tb.len, (op.kind & EDIT_OP_MASK) == EDIT_OP_DELETE, op.pos, h.slab, op.slab_off, op.len)
        tb.cursor = clamp(op.cursor_before, Int32(0), tb.len)
        (op.kind & EDIT_OP_CONT) == 0x00 && break
    end
    tb.sel_anchor = Int32(-1)
    tb.blink_t = 0.0f0
    return true
end

"""
    text_buffer_redo!(tb::TextBuffer) -> Bool

Redo the next undone edit in `tb` using its preallocated [`EditHistory`](@ref) (`0 B` allocation).
"""
function text_buffer_redo!(tb::TextBuffer)::Bool
    edit_history_can_redo(tb.history) || return false
    h = tb.history
    while h.cursor < h.count
        h.cursor += Int32(1)
        op = @inbounds h.ops[h.cursor]
        tb.len = _raw_buf_apply!(tb.bytes, tb.len, (op.kind & EDIT_OP_MASK) == EDIT_OP_INSERT, op.pos, h.slab, op.slab_off, op.len)
        tb.cursor = clamp(op.cursor_after, Int32(0), tb.len)
        (h.cursor < h.count && ((@inbounds h.ops[h.cursor + 1].kind) & EDIT_OP_CONT) != 0x00) || break
    end
    tb.sel_anchor = Int32(-1)
    tb.blink_t = 0.0f0
    return true
end

"""
    text_buffer_move_cursor!(tb::TextBuffer, target::Int32, extend_sel::Bool)

Move `tb.cursor` to byte offset `target`, extending or clearing the selection per `extend_sel`.
"""
function text_buffer_move_cursor!(tb::TextBuffer, target::Int32, extend_sel::Bool)::Nothing
    clamped = _utf8_snap_boundary(tb.bytes, tb.len, target)
    if extend_sel
        if tb.sel_anchor < Int32(0)
            tb.sel_anchor = tb.cursor
        end
    else
        tb.sel_anchor = Int32(-1)
    end
    tb.cursor = clamped
    tb.blink_t = 0.0f0
    return nothing
end

"""
    text_buffer_select_all!(tb::TextBuffer)

Select all bytes in `tb` (`0 B` allocation).
"""
@inline function text_buffer_select_all!(tb::TextBuffer)::Nothing
    tb.sel_anchor = Int32(0)
    tb.cursor = tb.len
    tb.blink_t = 0.0f0
    return nothing
end

"""
    text_buffer_copy_selection!(tb::TextBuffer, input::InputState) -> Int32

Copy the active selection in `tb` to `input.clipboard_buf` and return the byte count copied.
"""
function text_buffer_copy_selection!(tb::TextBuffer, input::InputState)::Int32
    text_buffer_has_selection(tb) || return Int32(0)
    s0, s1 = text_buffer_selection_range(tb)
    cnt = Int(s1 - s0)
    if cnt > length(input.clipboard_buf)
        resize!(input.clipboard_buf, max(cnt, length(input.clipboard_buf) * 2))
    end
    @inbounds for i in 1:cnt
        input.clipboard_buf[i] = tb.bytes[Int(s0) + i]
    end
    input.clipboard_len = Int32(cnt)
    input.clipboard_dirty = true
    return Int32(cnt)
end

function _tb_delete_word!(tb::TextBuffer, forward::Bool)::Bool
    text_buffer_has_selection(tb) && return text_buffer_delete_selection!(tb)
    cur = tb.cursor
    if !forward && cur > Int32(0)
        tgt = _word_prev_boundary(tb.bytes, cur)
        del = Int(cur - tgt)
        del <= 0 && return false
        edit_history_record!(tb.history, 0x02, tgt, tb.bytes, Int(tgt), del, cur, tgt)
        n = Int(tb.len)
        @inbounds for i in (Int(cur) + 1):n
            tb.bytes[i - del] = tb.bytes[i]
        end
        tb.len = Int32(n - del)
        tb.cursor = tgt
        tb.sel_anchor = Int32(-1)
        tb.blink_t = 0.0f0
        return true
    elseif forward && cur < tb.len
        tgt = _word_next_boundary(tb.bytes, tb.len, cur)
        del = Int(tgt - cur)
        del <= 0 && return false
        edit_history_record!(tb.history, 0x02, cur, tb.bytes, Int(cur), del, cur, cur)
        n = Int(tb.len)
        @inbounds for i in (Int(tgt) + 1):n
            tb.bytes[i - del] = tb.bytes[i]
        end
        tb.len = Int32(n - del)
        tb.sel_anchor = Int32(-1)
        tb.blink_t = 0.0f0
        return true
    end
    return false
end

function _tb_handle_ctrl!(tb::TextBuffer, k::Int32, input::InputState, shift::Bool)::Bool
    if k == KEY_A
        text_buffer_select_all!(tb)
    elseif k == KEY_C
        text_buffer_copy_selection!(tb, input)
    elseif k == KEY_X
        text_buffer_copy_selection!(tb, input)
        return text_buffer_delete_selection!(tb)
    elseif k == KEY_V
        return text_buffer_insert_bytes!(tb, input.clipboard_buf, input.clipboard_len)
    elseif k == KEY_Z
        return shift ? text_buffer_redo!(tb) : text_buffer_undo!(tb)
    elseif k == KEY_Y
        return text_buffer_redo!(tb)
    elseif k == KEY_LEFT
        text_buffer_move_cursor!(tb, _word_prev_boundary(tb.bytes, tb.cursor), shift)
    elseif k == KEY_RIGHT
        text_buffer_move_cursor!(tb, _word_next_boundary(tb.bytes, tb.len, tb.cursor), shift)
    elseif k == KEY_BACKSPACE
        return _tb_delete_word!(tb, false)
    elseif k == KEY_DELETE
        return _tb_delete_word!(tb, true)
    end
    return false
end

function _tb_handle_nav!(tb::TextBuffer, k::Int32, shift::Bool)::Nothing
    if k == KEY_LEFT
        tgt = _grapheme_prev_boundary(tb.bytes, tb.cursor)
        text_buffer_move_cursor!(tb, tgt, shift)
    elseif k == KEY_RIGHT
        tgt = _grapheme_next_boundary(tb.bytes, tb.len, tb.cursor)
        text_buffer_move_cursor!(tb, tgt, shift)
    elseif k == KEY_HOME
        text_buffer_move_cursor!(tb, Int32(0), shift)
    elseif k == KEY_END
        text_buffer_move_cursor!(tb, tb.len, shift)
    end
    return nothing
end

"""
    text_buffer_handle_input!(tb::TextBuffer, input::InputState) -> Bool

Apply keyboard navigation, word navigation/deletion, clipboard shortcuts, and UTF-8 text input from `input` to `tb`,
returning `true` if `tb`'s text changed (`0 B` steady-state allocation).
"""
function text_buffer_handle_input!(tb::TextBuffer, input::InputState)::Bool
    changed = false
    k = input.last_key
    ctrl = (input.key_mod & MOD_CTRL) != UInt16(0)
    shift = (input.key_mod & MOD_SHIFT) != UInt16(0)

    if ctrl && k != Int32(0)
        changed |= _tb_handle_ctrl!(tb, k, input, shift)
    elseif k == KEY_BACKSPACE
        changed |= text_buffer_backspace!(tb)
    elseif k == KEY_DELETE
        changed |= text_buffer_delete!(tb)
    elseif k == KEY_LEFT || k == KEY_RIGHT || k == KEY_HOME || k == KEY_END
        _tb_handle_nav!(tb, k, shift)
    end

    if input.text_len > Int32(0) && !ctrl
        changed |= text_buffer_insert_bytes!(tb, input.text_buf, input.text_len)
    end
    return changed
end

"""
    text_buffer_string(tb::TextBuffer) -> String

Return the current contents of `tb` as a `String`.
"""
function text_buffer_string(tb::TextBuffer)::String
    n = Int(tb.len)
    n <= 0 && return ""
    out = Vector{UInt8}(undef, n)
    @inbounds for i in 1:n
        out[i] = tb.bytes[i]
    end
    return String(out)
end

function _cursor_offset_from_x(atlas::SDFFontAtlas, tb::TextBuffer, rel_x::Float32, font_size::Float32)::Int32
    rel_x <= 0.0f0 && return Int32(0)
    pos = Int32(0)
    prev_w = 0.0f0
    while pos < tb.len
        nxt = _grapheme_next_boundary(tb.bytes, tb.len, pos)
        w = measure_bytes_width(atlas, tb.bytes, nxt, font_size)
        if rel_x < (prev_w + w) * 0.5f0
            return pos
        end
        prev_w = w
        pos = nxt
    end
    return tb.len
end

function _tb_context_menu!(ui::UIContext, id::WidgetID, tb::TextBuffer)::Bool
    ui.disabled_depth > Int32(0) && return false
    changed = false
    if begin_context_menu!(ui, widget_id("tb_ctx", id), id)
        has_sel = text_buffer_has_selection(tb)
        if has_sel && ui_menu_item!(ui, widget_id("tb_cut"), "Cut"; shortcut = "Ctrl+X")
            text_buffer_copy_selection!(tb, ui.input)
            changed = text_buffer_delete_selection!(tb)
        end
        if has_sel && ui_menu_item!(ui, widget_id("tb_copy"), "Copy"; shortcut = "Ctrl+C")
            text_buffer_copy_selection!(tb, ui.input)
        end
        if ui.input.clipboard_len > Int32(0) && ui_menu_item!(ui, widget_id("tb_paste"), "Paste"; shortcut = "Ctrl+V")
            changed = text_buffer_insert_bytes!(tb, ui.input.clipboard_buf, ui.input.clipboard_len)
        end
        if ui_menu_item!(ui, widget_id("tb_selall"), "Select All"; shortcut = "Ctrl+A")
            text_buffer_select_all!(tb)
        end
        end_context_menu!(ui)
    end
    return changed
end

"""
    ui_text_input!(ui::UIContext, id::WidgetID, tb::TextBuffer; width = 200.0f0, height = 30.0f0, weight = 0.0f0, placeholder = "", text_align = TEXT_START) -> Bool

Emit a single-line editable text input backed by `tb`, returning `true` when the text changed (`0 B/frame`).
"""
function ui_text_input!(ui::UIContext, id::WidgetID, tb::TextBuffer;
                        placeholder::String = "", width::Float32 = 220.0f0,
                        height::Float32 = _control_height(ui, 38f0), weight::Float32 = 0.0f0,
                        text_align::TextAlign = TEXT_START)::Bool
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = _hit_visible(ui, prev, mp)
    clip_w = max(prev.w - 20.0f0, 0.0f0)
    dx = _text_input_dx(ui.atlas, tb, placeholder, clip_w, density_metrics(ui).body_font, text_align.h)

    if hov
        ui.hot_id = sid
        ui_set_cursor!(ui, CURSOR_IBEAM)
        if ui.input.mouse_clicked
            ui.active_id = sid
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
            cpos = _cursor_offset_from_x(ui.atlas, tb, mp.x - (prev.x + 10.0f0 + dx), density_metrics(ui).body_font)
            if ui.input.mouse_triple_clicked
                text_buffer_select_all!(tb)
                tb.dragging_sel = false
            elseif ui.input.mouse_double_clicked
                w0, w1 = _word_bounds_at(tb.bytes, tb.len, cpos)
                tb.sel_anchor = w0
                tb.cursor = w1
                tb.blink_t = 0.0f0
                tb.dragging_sel = false
            else
                text_buffer_move_cursor!(tb, cpos, (ui.input.key_mod & MOD_SHIFT) != UInt16(0))
                tb.dragging_sel = true
            end
        end
    end
    if !ui.input.mouse_down
        tb.dragging_sel = false
    elseif tb.dragging_sel
        cpos = _cursor_offset_from_x(ui.atlas, tb, mp.x - (prev.x + 10.0f0 + dx), density_metrics(ui).body_font)
        text_buffer_move_cursor!(tb, cpos, true)
    end

    foc = (ui.focus.focused_id == sid) && _keys_allowed(ui)
    changed = false
    if foc
        tb.blink_t += ui.dt
        if !ui.overlays.menu_keys_captured && ui.input.last_key == KEY_ESCAPE
            ui.focus.focused_id = WIDGET_ID_NONE
            ui.input.quit = false
            _ui_clear_ime!(ui)
            foc = false
        else
            if ui.input.mouse_clicked || (ui.input.text_len > Int32(0) && (ui.input.key_mod & MOD_CTRL) == UInt16(0))
                _ui_clear_ime!(ui)
            end
            if !ui.overlays.menu_keys_captured
                changed = text_buffer_handle_input!(tb, ui.input)
            end
            if ui.input.text_edit_updated
                _ui_apply_ime!(ui, sid, ui.input)
                tb.blink_t = 0.0f0
            end
        end
    elseif ui.ime_owner == sid
        _ui_clear_ime!(ui)
    end
    changed |= _tb_context_menu!(ui, id, tb)

    flags = (hov ? NODE_FLAG_HOVERED : 0x00) | (foc ? NODE_FLAG_FOCUSED : 0x00)
    pidx = push_str!(ui.layout, placeholder)
    tbidx = push_text_buffer!(ui.layout, tb)
    th = ui.theme
    push_node!(ui.layout, _make_node(
        NODE_TEXT_INPUT; flags = flags, text_align = _pack_text_align(text_align),
        id = sid, min_w = width, min_h = height,
        weight = weight, text_idx = pidx, tb_idx = tbidx, font_size = density_metrics(ui).body_font,
        radius = th.radius_sm, color_bg = th.surface_alt, color_border = th.border,
        color_text = th.text
    ))
    return changed
end

# ---------------------------------------------------------------------------
# Form Controls & Overlay Dropdown (M1-S5)
# ---------------------------------------------------------------------------

function _bool_widget!(ui::UIContext, kind::NodeKind, id::WidgetID, label::String,
                       state_val::Bool, height::Float32, weight::Float32)::Bool
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = _hit_visible(ui, prev, mp)
    toggled = false
    if hov
        ui.hot_id = sid
        ui_set_cursor!(ui, CURSOR_HAND)
        if ui.input.mouse_clicked
            ui.active_id = sid
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
            toggled = true
        end
    end
    foc = (ui.focus.focused_id == sid) && _keys_allowed(ui)
    if foc && !ui.overlays.menu_keys_captured && (ui.input.last_key == KEY_RETURN || ui.input.last_key == KEY_SPACE)
        toggled = true
    end
    new_val = toggled ? !state_val : state_val
    ht, at, moving = state_step_anim!(ui.store, sid, hov, new_val, ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    flags = (hov ? NODE_FLAG_HOVERED : 0x00) |
            (foc && ui.focus.show_ring ? NODE_FLAG_FOCUSED : 0x00) |
            (new_val ? NODE_FLAG_CHECKED : 0x00)
    tidx = push_str!(ui.layout, label)
    th = ui.theme
    push_node!(ui.layout, _make_node(
        kind; flags = flags, id = sid, min_h = height, weight = weight,
        fixed_h = _compact_height(ui, height),
        text_idx = tidx, font_size = th.font_sm, value = at, aux = ht, color_text = th.text
    ))
    return new_val
end

"""
    ui_checkbox!(ui::UIContext, id::WidgetID, label::String, checked::Bool; height = 28.0f0, weight = 0.0f0) -> Bool

Emit a checkbox with `label` and return the updated `checked` state (`0 B/frame`).
"""
@inline ui_checkbox!(ui::UIContext, id::WidgetID, label::String, checked::Bool;
                     height::Float32 = _row_height(ui, 28f0), weight::Float32 = 0.0f0)::Bool =
    _bool_widget!(ui, NODE_CHECKBOX, id, label, checked, height, weight)

"""
    ui_toggle!(ui::UIContext, id::WidgetID, label::String, on::Bool; height = 28.0f0, weight = 0.0f0) -> Bool

Emit a toggle switch with `label` and return the updated `on` state (`0 B/frame`).
"""
@inline ui_toggle!(ui::UIContext, id::WidgetID, label::String, on::Bool;
                   height::Float32 = _row_height(ui, 28f0), weight::Float32 = 0.0f0)::Bool =
    _bool_widget!(ui, NODE_TOGGLE, id, label, on, height, weight)

@inline _slider_step_valid(step::Float32)::Bool = isfinite(step) && step > 0.0f0

@inline function _snap_slider_value(v::Float32, min_v::Float32, max_v::Float32, step::Float32)::Float32
    vc = clamp(v, min_v, max_v)
    (_slider_step_valid(step) && isfinite(vc) && isfinite(min_v) && isfinite(max_v) && max_v > min_v) || return vc
    min64 = Float64(min_v)
    max64 = Float64(max_v)
    step64 = Float64(step)
    k_max = floor((max64 - min64) / step64)
    k = clamp(round((Float64(vc) - min64) / step64), 0.0, k_max)
    grid_v = min64 + k * step64
    isfinite(grid_v) || return vc
    snapped = abs(max64 - Float64(vc)) <= abs(Float64(vc) - grid_v) ? max64 : grid_v
    return clamp(Float32(snapped), min_v, max_v)
end

@inline _slider_near_grid(v::Float32, near32::Float32)::Bool =
    near32 == v || near32 == nextfloat(v) || near32 == prevfloat(v)

@inline function _step_slider_walk(v::Float32, dir::Int32, min_v::Float32, max_v::Float32,
                                   min64::Float64, step64::Float64, k_max::Float64)::Float32
    rel = (Float64(v) - min64) / step64
    k_near = clamp(round(rel), 0.0, k_max)
    near32 = clamp(Float32(min64 + k_near * step64), min_v, max_v)
    on_grid = _slider_near_grid(v, near32)
    if dir < Int32(0)
        if on_grid
            k_near <= 0.0 && return min_v
            k = k_near - 1.0
        else
            k = min(ceil(rel), k_max)
        end
        for _ in 1:64
            cand32 = clamp(Float32(min64 + k * step64), min_v, max_v)
            cand32 < v && return cand32
            k <= 0.0 && return min_v
            k -= 1.0
        end
        return max(prevfloat(v), min_v)
    else
        if on_grid
            k_near >= k_max && return max_v
            k = k_near + 1.0
        else
            k = max(floor(rel), 0.0)
        end
        for _ in 1:64
            cand32 = clamp(Float32(min64 + k * step64), min_v, max_v)
            cand32 > v && return cand32
            k >= k_max && return max_v
            k += 1.0
        end
        return min(nextfloat(v), max_v)
    end
end

@inline function _step_slider_key(v::Float32, dir::Int32, min_v::Float32, max_v::Float32, span::Float32, step::Float32)::Float32
    if _slider_step_valid(step) && isfinite(v) && isfinite(min_v) && isfinite(max_v) && max_v > min_v
        dir < Int32(0) && v <= min_v && return min_v
        dir > Int32(0) && v >= max_v && return max_v
        min64 = Float64(min_v)
        max64 = Float64(max_v)
        step64 = Float64(step)
        k_max = floor((max64 - min64) / step64)
        if isfinite(k_max) && k_max >= 0.0
            return _step_slider_walk(v, dir, min_v, max_v, min64, step64, k_max)
        end
        cand = clamp(Float32(Float64(v) + Float64(dir) * step64), min_v, max_v)
        return _snap_slider_value(cand, min_v, max_v, step)
    else
        kb_step = span * 0.05f0
        return dir < Int32(0) ? clamp(v - kb_step, min_v, max_v) : clamp(v + kb_step, min_v, max_v)
    end
end

@inline function _slider_drag_value(ui::UIContext, prev::Rect, mp::Vec2, has_label::Bool,
                                    vertical::Bool, v::Float32, min_v::Float32, max_v::Float32,
                                    span::Float32, step::Float32, has_step::Bool)::Float32
    if vertical
        track_top, track_bot = _vslider_track_bounds(prev, ui.theme.font_sm, has_label)
        track_len = track_bot - track_top
        track_len > 1.0f0 || return v
        ui_set_cursor!(ui, CURSOR_HAND)
        frac = clamp((track_bot - mp.y) / track_len, 0.0f0, 1.0f0)
        raw_v = min_v + frac * span
        return has_step ? _snap_slider_value(raw_v, min_v, max_v, step) : raw_v
    elseif prev.w > 1.0f0
        ui_set_cursor!(ui, CURSOR_HAND)
        frac = clamp((mp.x - prev.x) / prev.w, 0.0f0, 1.0f0)
        raw_v = min_v + frac * span
        return has_step ? _snap_slider_value(raw_v, min_v, max_v, step) : raw_v
    end
    return v
end

@inline function _slider_key_value(k::Int32, vertical::Bool, v::Float32,
                                   min_v::Float32, max_v::Float32, span::Float32, step::Float32)::Float32
    if k == KEY_HOME
        return min_v
    elseif k == KEY_END
        return max_v
    elseif k == KEY_LEFT || (vertical && k == KEY_DOWN)
        return _step_slider_key(v, Int32(-1), min_v, max_v, span, step)
    elseif k == KEY_RIGHT || (vertical && k == KEY_UP)
        return _step_slider_key(v, Int32(1), min_v, max_v, span, step)
    end
    return v
end

@inline _slider_node_flags(hov::Bool, foc::Bool, is_int::Bool, vertical::Bool)::UInt8 =
    (hov ? NODE_FLAG_HOVERED : 0x00) |
    (foc ? NODE_FLAG_FOCUSED : 0x00) |
    (is_int ? NODE_FLAG_IS_INT : 0x00) |
    (vertical ? NODE_FLAG_VERTICAL : 0x00)

"""
    ui_slider!(ui::UIContext, id::WidgetID, label::String, value::Float32, min_v::Float32, max_v::Float32; vertical = false, width = vertical ? 56.0f0 : 180.0f0, height = vertical ? 180.0f0 : 40.0f0, weight = 0.0f0, is_int = false, step = 0.0f0, ticks = Int32(0)) -> Float32

Emit a horizontal or vertical slider for `value` in `[min_v, max_v]` and return the updated value (`0 B/frame`).

- `is_int = true` displays the readout rounded as an integer instead of two decimals.
- `step > 0` (finite): mouse drag/click snaps to `min_v + k * step` (`k` integer), clamped to `[min_v, max_v]` (with `max_v` reachable as an endpoint even when `max_v - min_v` is not a multiple of `step`); values exactly halfway between two grid marks snap using half-to-even rounding on the step index `k`. Keyboard steps move to the adjacent grid mark (or endpoint) in the pressed direction. Incoming `value` is not re-snapped on frames without user interaction. `step <= 0`, `NaN`, or `Inf` disables snapping and uses 5% of span for keyboard steps.
- `ticks`: draws `ticks` evenly spaced tick marks along the track including both endpoints (`ticks >= 2`, clamped to `101`; `<= 1` draws none). Visual only; independent of `step` and does not affect hit testing.
- `vertical = true`: draws a vertical track with `min_v` at the bottom and `max_v` at the top (default `56×180`), maps pointer `y`, and supports `Up`/`Down` (as well as `Right`/`Left`) and `Home`/`End` keys.
"""
function ui_slider!(ui::UIContext, id::WidgetID, label::String, value::Float32,
                    min_v::Float32, max_v::Float32;
                    vertical::Bool = false,
                    width::Float32 = vertical ? 56.0f0 : 180.0f0,
                    height::Float32 = vertical ? 180.0f0 : max(_control_height(ui, 40f0), 36f0),
                    weight::Float32 = 0.0f0,
                    is_int::Bool = false,
                    step::Float32 = 0.0f0,
                    ticks::Int32 = Int32(0))::Float32
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = _hit_visible(ui, prev, mp)
    span = max(max_v - min_v, 1.0f-5)
    v = clamp(value, min_v, max_v)
    has_step = _slider_step_valid(step)

    if hov
        ui.hot_id = sid
        ui_set_cursor!(ui, CURSOR_HAND)
        if ui.input.mouse_clicked
            ui.active_id = sid
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
        end
    end
    if ui.active_id == sid && (ui.input.mouse_down || (hov && ui.input.mouse_clicked)) && !ui_is_disabled(ui)
        v = _slider_drag_value(ui, prev, mp, ncodeunits(label) > 0, vertical, v, min_v, max_v, span, step, has_step)
    end
    foc = (ui.focus.focused_id == sid) && _keys_allowed(ui)
    if foc && !ui.overlays.menu_keys_captured
        v = _slider_key_value(ui.input.last_key, vertical, v, min_v, max_v, span, step)
    end

    frac_out = clamp((v - min_v) / span, 0.0f0, 1.0f0)
    dragging = (ui.active_id == sid && ui.input.mouse_down)
    ht, at, moving = state_step_anim!(ui.store, sid, hov || foc, dragging, ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    flags = _slider_node_flags(hov, foc && ui.focus.show_ring, is_int, vertical)
    tidx = push_str!(ui.layout, label)
    th = ui.theme
    anim_t = max(ht, at)
    thumb_r = 7.0f0 + anim_t * 1.0f0
    bcol = foc && ui.focus.show_ring ? th.border_focus : th.accent
    push_node!(ui.layout, _make_node(
        NODE_SLIDER; flags = flags, id = sid, min_w = width, min_h = height,
        weight = weight, text_idx = tidx, tb_idx = _clamp_slider_ticks(ticks), font_size = th.font_sm,
        radius = thumb_r, value = frac_out, aux = v, color_border = bcol, color_text = th.text
    ))
    return v
end

"""
    ui_tab_closed_index(ui::UIContext) -> Int32

Return the 1-based tab index whose close button was clicked in the most recent [`ui_tab_bar!`](@ref)
call, or `Int32(0)`. Reset at the start of every `ui_tab_bar!` call, so query it immediately
after the bar you are inspecting.
"""
@inline ui_tab_closed_index(ui::UIContext)::Int32 = ui.tab_closed_idx

"""
    ui_tab_reorder_swap(ui::UIContext) -> Tuple{Int32, Int32}

Return `(from_idx, to_idx)` when a reorderable [`ui_tab_bar!`](@ref) tab was dragged onto another slot
in the most recent `ui_tab_bar!` call, or `(Int32(0), Int32(0))`. Reset at the start of every
`ui_tab_bar!` call, so query it immediately after the bar and apply with [`ui_tab_reorder_apply!`](@ref).
"""
@inline ui_tab_reorder_swap(ui::UIContext)::Tuple{Int32, Int32} = (ui.tab_swap_from, ui.tab_swap_to)

"""
    ui_tab_reorder_apply!(items::AbstractVector, from::Int32, to::Int32) -> Bool

Move `items[from]` to slot `to` (shifting intermediate elements by 1) and return `true` if `items`
was modified (`0 B` allocation). Matches the move semantics used by [`ui_tab_bar!`](@ref).
"""
function ui_tab_reorder_apply!(items::AbstractVector, from::Int32, to::Int32)::Bool
    n = Int32(length(items))
    (from <= Int32(0) || to <= Int32(0) || from > n || to > n || from == to) && return false
    fi = Int(from)
    ti = Int(to)
    @inbounds begin
        moved = items[fi]
        if fi < ti
            for k in fi:(ti - 1)
                items[k] = items[k + 1]
            end
        else
            for k in fi:-1:(ti + 1)
                items[k] = items[k - 1]
            end
        end
        items[ti] = moved
    end
    return true
end

function _tab_bar_hit!(ui::UIContext, sid::WidgetID, prev::Rect, labels::Vector{String},
                       pad_w::Float32, closable::Bool, reorderable::Bool,
                       act::Int32, drag_tab::Int32)::Tuple{Int32, Int32, Int32}
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov_tab = Int32(0)
    new_drag = drag_tab
    x = prev.x
    @inbounds for i in 1:length(labels)
        tw = measure_text_width(ui.atlas, labels[i], ui.theme.font_sm) + pad_w
        if mp.x >= x && mp.x <= x + tw
            hov_tab = Int32(i)
            if ui.input.mouse_clicked
                ui.active_id = sid
                ui.focus.focused_id = sid
                ui.focus.clicked_any_focusable = true
                if closable && mp.x >= x + tw - 22.0f0
                    ui.tab_closed_idx = Int32(i)
                else
                    act = Int32(i)
                    reorderable && (new_drag = Int32(i))
                end
            elseif reorderable && drag_tab > Int32(0) && drag_tab != Int32(i) && ui.input.mouse_down
                ui.tab_swap_from = drag_tab
                ui.tab_swap_to = Int32(i)
                new_drag = Int32(i)
                if act == drag_tab
                    act = Int32(i)
                elseif drag_tab < Int32(i) && act > drag_tab && act <= Int32(i)
                    act -= Int32(1)
                elseif drag_tab > Int32(i) && act >= Int32(i) && act < drag_tab
                    act += Int32(1)
                end
            end
            break
        end
        x += tw + 6.0f0
    end
    return (act, hov_tab, new_drag)
end

function _tab_bar_push_labels!(layout::LayoutBuffer, labels::Vector{String}, n::Int, sf::Int, st::Int)::Bool
    if sf > 0 && st > 0 && sf <= n && st <= n && sf != st
        @inbounds for i in 1:n
            src = if i == st
                sf
            elseif sf < st && i >= sf && i < st
                i + 1
            elseif sf > st && i > st && i <= sf
                i - 1
            else
                i
            end
            push_str!(layout, labels[src])
        end
        return true
    end
    @inbounds for i in 1:n
        push_str!(layout, labels[i])
    end
    return false
end

@inline function _tab_label_sig(lbl::String)::Tuple{Float32, Float32}
    h = widget_id(lbl).raw
    return (Float32(h & UInt64(0x00ffffff)), Float32((h >> 24) & UInt64(0x00ffffff)))
end

# Dragged tab slot carried over from the previous frame; 0 when not dragging or when the
# tab count or dragged slot's label changed so a stale index cannot swap the wrong tab.
@inline function _tab_bar_drag_slot(e::WidgetEntry, reorderable::Bool, labels::Vector{String})::Int32
    (!reorderable || (e.flags & ENTRY_FLAG_DRAGGING) == UInt32(0)) && return Int32(0)
    n = length(labels)
    d = Int32(round(e.drag_offset))
    (d < Int32(1) || d > Int32(n) || e.scroll_x != Float32(n)) && return Int32(0)
    hlo, hhi = _tab_label_sig(@inbounds labels[Int(d)])
    return (e.scroll_y == hlo && e.scroll_target_y == hhi) ? d : Int32(0)
end

@inline function _tab_bar_clear_drag!(ui::UIContext, sid::WidgetID)::Nothing
    slot = state_find_slot(ui.store, sid)
    if slot > Int32(0)
        e = @inbounds ui.store.entries[slot]
        if (e.flags & ENTRY_FLAG_DRAGGING) != UInt32(0) || e.drag_offset != 0.0f0
            state_update_scroll!(ui.store, sid, 0.0f0, 0.0f0, 0.0f0,
                                 e.flags & ~ENTRY_FLAG_DRAGGING, ui.frame_index; target_y = 0.0f0)
        end
    end
    return nothing
end

@inline function _tab_bar_store_drag!(ui::UIContext, sid::WidgetID, e::WidgetEntry,
                                      labels::Vector{String}, new_drag::Int32)::Nothing
    if new_drag > Int32(0)
        # On a reorder frame `labels` has not yet been mutated by the caller;
        # the dragged tab still resides at `tab_swap_from` until the app applies the move.
        src_idx = ui.tab_swap_from > Int32(0) ? Int(ui.tab_swap_from) : Int(new_drag)
        n = length(labels)
        hlo, hhi = _tab_label_sig(@inbounds labels[src_idx])
        state_update_scroll!(ui.store, sid, Float32(n), hlo, Float32(new_drag),
                             e.flags | ENTRY_FLAG_DRAGGING, ui.frame_index; target_y = hhi)
    else
        state_update_scroll!(ui.store, sid, 0.0f0, 0.0f0, 0.0f0,
                             e.flags & ~ENTRY_FLAG_DRAGGING, ui.frame_index; target_y = 0.0f0)
    end
    return nothing
end

"""
    ui_tab_bar!(ui::UIContext, id::WidgetID, active::Int32, labels::Vector{String}; height = 36.0f0, weight = 0.0f0, closable = false, reorderable = false) -> Int32

Emit a horizontal tab bar (optionally closable and drag-reorderable) and return the active 1-based tab
index (`0 B/frame`). On a reorder frame, `ui_tab_bar!` automatically returns the remapped `active` index
following the moved tab; apply the move to your backing arrays with [`ui_tab_reorder_apply!`](@ref).
An active drag is cancelled automatically if `labels` becomes empty or if the tab count or dragged
slot's label changes mid-drag, so a stale drag index never swaps the wrong tab.
"""
function ui_tab_bar!(ui::UIContext, id::WidgetID, active::Int32, labels::Vector{String};
                     height::Float32 = _control_height(ui, 36f0), weight::Float32 = 0.0f0,
                     closable::Bool = false, reorderable::Bool = false)::Int32
    ui.tab_closed_idx = Int32(0)
    ui.tab_swap_from = Int32(0)
    ui.tab_swap_to = Int32(0)
    sid = _scoped_id(ui, id)
    n = length(labels)
    if n <= 0
        _tab_bar_clear_drag!(ui, sid)
        return Int32(0)
    end
    _register_focusable!(ui, sid)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov_bar = _hit_visible(ui, prev, mp)
    act = clamp(active, Int32(1), Int32(n))
    hov_tab = Int32(0)
    th = ui.theme
    pad_w = closable ? 40.0f0 : 24.0f0
    slot = state_get_or_insert!(ui.store, sid, ui.frame_index)
    e = @inbounds ui.store.entries[slot]
    drag_tab = _tab_bar_drag_slot(e, reorderable, labels)
    new_drag = drag_tab

    if hov_bar
        ui.hot_id = sid
        act, hov_tab, new_drag = _tab_bar_hit!(ui, sid, prev, labels, pad_w, closable, reorderable, act, drag_tab)
    end
    !ui.input.mouse_down && (new_drag = Int32(0))
    _tab_bar_store_drag!(ui, sid, e, labels, new_drag)

    foc = (ui.focus.focused_id == sid) && _keys_allowed(ui)
    if foc && !ui.overlays.menu_keys_captured
        if ui.input.last_key == KEY_LEFT
            act = act > Int32(1) ? (act - Int32(1)) : Int32(n)
        elseif ui.input.last_key == KEY_RIGHT || ui.input.last_key == KEY_RETURN || ui.input.last_key == KEY_SPACE
            act = act < Int32(n) ? (act + Int32(1)) : Int32(1)
        end
    end

    start_idx = Int32(Int(ui.layout.str_count) + 1)
    if _tab_bar_push_labels!(ui.layout, labels, n, Int(ui.tab_swap_from), Int(ui.tab_swap_to))
        hov_tab = ui.tab_swap_to
    end
    ht, _, moving = state_step_anim!(ui.store, sid, hov_tab > Int32(0), act > Int32(0), ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    flags = (hov_bar ? NODE_FLAG_HOVERED : 0x00) | (foc && ui.focus.show_ring ? NODE_FLAG_FOCUSED : 0x00) | (closable ? NODE_FLAG_CHECKED : 0x00)
    push_node!(ui.layout, _make_node(
        NODE_TAB_BAR; flags = flags, id = sid, min_h = height, weight = weight,
        fixed_h = _compact_height(ui, height),
        text_idx = start_idx, tb_idx = Int32(n), font_size = th.font_sm,
        value = Float32(act), aux = Float32(hov_tab),
        color_bg = _lerp_rgba(th.surface_alt, th.surface, ht)
    ))
    return act
end

function _dropdown_window(vp::Rect, anchor::Rect, width::Float32, item_h::Float32, n::Int)
    below = vp.y + vp.h - anchor.y - anchor.h - 8f0
    above = anchor.y - vp.y - 8f0
    available = min(vp.h - 8f0, max(below, above))
    rows = clamp(floor(Int, (available - 8f0) / item_h), 0, n)
    rect = _anchored_popup(vp, anchor, max(anchor.w, width), rows * item_h + 8f0)
    return rect, rows
end

function _dropdown_key(key::Int32, sel::Int32, n::Int32)::Int32
    key == KEY_HOME && return Int32(1)
    key == KEY_END && return n
    key == KEY_UP && return sel > 1 ? sel - Int32(1) : n
    key == KEY_DOWN && return sel < n ? sel + Int32(1) : Int32(1)
    return sel
end

function _dropdown_first!(ui::UIContext, in_pop::Bool, sel::Int, n::Int, rows::Int)
    q = ui.overlays
    first = Int(q.dropdown_first)
    if ui.input.last_key in (KEY_HOME, KEY_END, KEY_UP, KEY_DOWN) || q.dropdown_owner == WIDGET_ID_NONE
        first = clamp(first, sel - rows + 1, sel)
    elseif in_pop && ui.input.wheel_y != 0f0
        first -= round(Int, ui.input.wheel_y, RoundFromZero)
    end
    first = clamp(first, 1, n - rows + 1)
    q.dropdown_first = Int32(first)
    return first
end

function _dropdown_open_step!(ui::UIContext, sid::WidgetID, prev::Rect, width::Float32,
                              n::Int, sel::Int32, hov::Bool,
                              options::Vector{String}, item_h::Float32)::Tuple{Int32, Bool}
    if ui.input.last_key == KEY_ESCAPE
        ui.input.quit = false
        return clamp(ui.overlays.dropdown_initial, Int32(1), Int32(n)), false
    end
    pop, rows = _dropdown_window(ui.viewport, prev, width, item_h, n)
    rows == 0 && return sel, false
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    inside = hit_test(pop, mp)
    sel = _dropdown_key(ui.input.last_key, sel, Int32(n))
    first = _dropdown_first!(ui, inside, Int(sel), n, rows)
    idx = inside ? floor(Int, (mp.y - pop.y - 4f0) / item_h) + 1 : 0
    hovered = 1 <= idx <= rows ? Int32(idx) : Int32(0)
    if ui.input.mouse_clicked && !hov
        if hovered > 0
            ui.focus.clicked_any_focusable = true
            return Int32(first + hovered - 1), false
        end
        return sel, false
    end
    _push_dropdown_rows!(ui.overlays, Z_POPUP, sid, pop, options, first, rows,
                         sel - Int32(first - 1), hovered, item_h, ui.theme.font_sm,
                         ui.tokens.surface_overlay, ui.theme.border_focus)
    return sel, true
end

"""
    ui_dropdown!(ui::UIContext, id::WidgetID, selected::Int32, options::Vector{String}; width = 200.0f0, height = 36.0f0, weight = 0.0f0, text_align = TEXT_START) -> Int32

Emit a dropdown selector with `Z_POPUP` menu and return the selected 1-based index (`0 B/frame`).
Up/Down wrap and Home/End jump to the first/last option. Navigation returns live
previews. Escape restores the opening index, clamped to the current options.
Enter or Space accepts the preview. Tab accepts and moves to the next control.
Long lists show whole rows on the side with room. Wheel scrolling moves
the visible window without changing the selected option.
"""
function ui_dropdown!(ui::UIContext, id::WidgetID, selected::Int32, options::Vector{String};
                      width::Float32 = 200.0f0, height::Float32 = _control_height(ui, 36f0), weight::Float32 = 0.0f0,
                      text_align::TextAlign = TEXT_START)::Int32
    n = length(options)
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    slot = state_get_or_insert!(ui.store, sid, ui.frame_index)
    e = @inbounds ui.store.entries[slot]
    q = ui.overlays
    # Only the trigger that emitted a popup last frame may continue its preview.
    was_open = q.dropdown_owner == sid && ui.frame_index - q.dropdown_frame == UInt32(1)
    sel = n > 0 ? clamp(selected, Int32(1), Int32(n)) : Int32(0)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    prev = e.last_rect
    hov = _hit_visible(ui, prev, mp)
    th = ui.theme
    item_h = _row_height(ui, 30f0)

    if hov
        ui.hot_id = sid
        ui_set_cursor!(ui, CURSOR_HAND)
        if ui.input.mouse_clicked
            ui.active_id = sid
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
        end
    end

    foc = (ui.focus.focused_id == sid) && _keys_allowed(ui)
    activate = (hov && ui.input.mouse_clicked) || ui.input.last_key == KEY_RETURN || ui.input.last_key == KEY_SPACE
    is_open = foc && !q.menu_keys_captured && n > 0 && (was_open != activate)
    if is_open
        if !was_open
            q.dropdown_initial = sel
            q.dropdown_first = Int32(1)
            q.dropdown_owner = WIDGET_ID_NONE
        end
        if prev.w > 0f0
            sel, is_open = _dropdown_open_step!(ui, sid, prev, width, n, sel, hov, options, item_h)
        end
    end
    if is_open
        q.dropdown_owner = sid
        q.dropdown_frame = ui.frame_index
    elseif q.dropdown_owner == sid
        q.dropdown_owner = WIDGET_ID_NONE
    end

    new_flags = is_open ? (e.flags | ENTRY_FLAG_OPEN) : (e.flags & ~ENTRY_FLAG_OPEN)
    state_update_flags!(ui.store, sid, new_flags, ui.frame_index)

    ht, at, moving = state_step_anim!(ui.store, sid, hov, is_open, ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    disp = (sel >= Int32(1) && sel <= Int32(n)) ? (@inbounds options[sel]) : ""
    tidx = push_str!(ui.layout, disp)
    nflags = (hov ? NODE_FLAG_HOVERED : 0x00) |
             (foc && ui.focus.show_ring ? NODE_FLAG_FOCUSED : 0x00) |
             (is_open ? NODE_FLAG_OPEN : 0x00)
    push_node!(ui.layout, _make_node(
        NODE_DROPDOWN; fixed_h = _compact_height(ui, height), flags = nflags, text_align = _pack_text_align(text_align),
        id = sid, min_w = width, min_h = height,
        weight = weight, text_idx = tidx, font_size = th.font_sm, radius = th.radius_sm,
        color_bg = _lerp_rgba(th.surface_alt, th.surface, ht * 0.6f0),
        color_border = _lerp_rgba(th.border, th.border_focus, max(ht * 0.5f0, at)),
        color_text = th.text
    ))
    return sel
end

# ---------------------------------------------------------------------------
# Pure Core 2D Plot & Virtualized Log TextArea (M2-S3 / M2-S4)
# ---------------------------------------------------------------------------

"""
    ui_plot!(ui::UIContext, id::WidgetID, ps::PlotState, series::Vector{PlotSeriesView}, cfg::PlotConfig; width = 0.0f0, height = 240.0f0, weight = 0.0f0, link = nothing)

Emit an interactive 2D [`PlotConfig`](@ref) / [`PlotState`](@ref) chart (`0 B/frame`). Returns `nothing`.

`height` defaults to `240.0f0` and `weight` defaults to `0.0f0`. `link` is a [`PlotLinkGroup`](@ref), or `nothing` when the plot is not linked. `cfg` is required.
"""
function ui_plot!(ui::UIContext, id::WidgetID, ps::PlotState,
                  series::Vector{PlotSeriesView}, cfg::PlotConfig;
                  width::Float32 = 0.0f0, height::Float32 = 240.0f0,
                  weight::Float32 = 0.0f0,
                  link::Union{Nothing, PlotLinkGroup} = nothing)::Nothing
    sid = _scoped_id(ui, id)
    prev = widget_rect(ui, sid)
    has_link = link !== nothing
    lg = has_link ? (link::PlotLinkGroup) : _UNLINKED_PLOT_GROUP
    if prev.w > 0.0f0 && prev.h > 0.0f0
        pr = _plot_area_rect(prev, cfg, _has_y2(series, cfg))
        auto_dom = compute_plot_bounds(series, cfg)
        mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
        clip_ok = ui.input_clip_depth <= Int32(0) ||
                  hit_test((@inbounds ui.input_clip_stack[ui.input_clip_depth]), mp)
        pointer_allowed = ui.disabled_depth <= Int32(0) && (!overlay_pointer_captured(ui.overlays) || ui.in_modal) && clip_ok
        pointer_allowed && hit_test(pr, mp) && ui_set_cursor!(ui, CURSOR_CROSSHAIR)
        update_plot_interaction!(ps, pr, auto_dom, series, cfg, ui.input, pointer_allowed, lg, has_link, sid)
    end
    req_idx = push_plot_req!(ui.layout, PlotRenderReq(ps, series, cfg, lg, has_link))
    push_node!(ui.layout, _make_node(
        NODE_PLOT; id = sid, min_w = max(width, 240.0f0), min_h = max(height, 160.0f0),
        fixed_w = width, fixed_h = height, weight = weight, tb_idx = req_idx
    ))
    return nothing
end

"""
    ui_text_area!(ui::UIContext, id::WidgetID, lb::LogBuffer; width = 0.0f0, height = 160.0f0, weight = 1.0f0, row_h = 18.0f0)

Emit a virtualized scrollable log viewer over [`LogBuffer`](@ref) (`0 B/frame`).
"""
function ui_text_area!(ui::UIContext, id::WidgetID, lb::LogBuffer;
                       height::Float32 = 200.0f0, width::Float32 = 0.0f0,
                       weight::Float32 = 0.0f0, font_size::Float32 = 14.0f0,
                       line_h::Float32 = font_size * 1.25f0, mono::Bool = false)::Nothing
    nlines = log_line_count(lb)
    total_h = Float32(nlines) * line_h + 16.0f0
    sid = _scoped_id(ui, id)
    if lb.follow_tail
        slot = state_get_or_insert!(ui.store, sid, ui.frame_index)
        e = @inbounds ui.store.entries[slot]
        if e.last_rect.h > 0.0f0
            max_s = max(total_h - e.last_rect.h, 0.0f0)
            state_update_scroll!(ui.store, sid, e.scroll_x, max_s, e.drag_offset, e.flags, ui.frame_index)
        end
    end
    begin_scroll!(ui, id; height = height, width = width, weight = weight,
                  padding = Edges(8.0f0), gap = 0.0f0, content_height = total_h)
    vis = scroll_visible_range(ui, id, nlines, line_h)
    top_h = Float32(max(first(vis) - 1, 0)) * line_h
    bot_h = Float32(max(nlines - last(vis), 0)) * line_h
    top_h > 0.0f0 && ui_spacer!(ui; weight = 0.0f0, min_px = top_h)
    for i in vis
        ui_label!(ui, log_get_line(lb, i); size_px = font_size, color = ui.theme.text, mono = mono)
    end
    bot_h > 0.0f0 && ui_spacer!(ui; weight = 0.0f0, min_px = bot_h)
    end_scroll!(ui)
    return nothing
end

# ---------------------------------------------------------------------------
# Z_POPUP Context Menus & Hover Tooltips (M3-S4)
# ---------------------------------------------------------------------------

function _menu_first_navigable(lvl::MenuLevel, cnt::Int)::Int32
    @inbounds for i in 1:cnt
        if _menu_item_navigable(lvl.meta[i])
            return Int32(i)
        end
    end
    return Int32(0)
end

function _menu_kb_step_down!(lvl::MenuLevel, ch::MenuChainState, cnt::Int)::Nothing
    cur = clamp(Int(lvl.kb_idx), 0, cnt)
    nxt = cur
    @inbounds for i in (cur + 1):cnt
        if _menu_item_navigable(lvl.meta[i])
            nxt = i
            break
        end
    end
    lvl.kb_idx = Int32(nxt)
    nxt > 0 && (lvl.hovered = Int32(nxt))
    ch.key_consumed = true
    return nothing
end

function _menu_kb_step_up!(lvl::MenuLevel, ch::MenuChainState, cnt::Int)::Nothing
    cur = Int(lvl.kb_idx)
    prv = cur
    if cur <= 1
        first_nav = _menu_first_navigable(lvl, cnt)
        first_nav > Int32(0) && (prv = Int(first_nav))
    else
        @inbounds for i in min(cur - 1, cnt):-1:1
            if _menu_item_navigable(lvl.meta[i])
                prv = i
                break
            end
        end
    end
    lvl.kb_idx = Int32(prv)
    prv > 0 && (lvl.hovered = Int32(prv))
    ch.key_consumed = true
    return nothing
end

function _menu_kb_handle_key!(ui::UIContext, lvl::MenuLevel, ch::MenuChainState, depth::Int32, cnt::Int)::Bool
    k = ui.input.last_key
    if k == KEY_DOWN
        _menu_kb_step_down!(lvl, ch, cnt)
    elseif k == KEY_UP
        _menu_kb_step_up!(lvl, ch, cnt)
    elseif k == KEY_LEFT && depth > Int32(1)
        _menu_clear_submenus_from!(ch, depth - Int32(1))
        ch.key_consumed = true
        return false
    elseif k == KEY_ESCAPE && depth > Int32(1)
        _menu_clear_submenus_from!(ch, depth - Int32(1))
        ch.key_consumed = true
        ch.esc_consumed = true
        ui.input.quit = false
        return false
    end
    return true
end

function _menu_kb_sync_and_store!(ui::UIContext, lvl::MenuLevel, cnt::Int)::Nothing
    if lvl.kb_idx > Int32(cnt)
        lvl.kb_idx = Int32(cnt)
    end
    if lvl.hovered == Int32(0) && lvl.kb_idx > Int32(0)
        idx = Int(lvl.kb_idx)
        if @inbounds _menu_item_navigable(lvl.meta[idx])
            lvl.hovered = lvl.kb_idx
        end
    end

    dslot = state_get_or_insert!(ui.store, lvl.drop_id, ui.frame_index)
    if dslot > Int32(0)
        de = @inbounds ui.store.entries[dslot]
        state_update_scroll!(ui.store, lvl.drop_id, de.scroll_x, de.scroll_y, Float32(lvl.kb_idx), de.flags, ui.frame_index)
    end
    return nothing
end

function _menu_finalize_level_kb!(ui::UIContext, lvl::MenuLevel, depth::Int32, active_kb_depth::Int32)::Bool
    q = ui.overlays
    ch = _active_menu_chain(q)
    cnt = Int(lvl.item_count)
    if cnt <= 0
        lvl.kb_want_first = false
        return true
    end

    if lvl.kb_want_first
        lvl.kb_want_first = false
        first_nav = _menu_first_navigable(lvl, cnt)
        lvl.kb_idx = first_nav
        first_nav > Int32(0) && (lvl.hovered = first_nav)
    elseif depth == active_kb_depth && !ch.key_consumed && !_menu_bar_kb_blocked(q)
        _menu_kb_handle_key!(ui, lvl, ch, depth, cnt) || return false
    end

    _menu_kb_sync_and_store!(ui, lvl, cnt)
    return true
end

@inline function _menu_click_in_padding(ch::MenuChainState, lvl::MenuLevel, depth::Int32, ui::UIContext)::Bool
    ui.input.mouse_clicked || return false
    lvl.prev_rect.w > 0.0f0 || return false
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    _menu_chain_hit_level(ch, mp) == depth || return false
    return mp.y < lvl.prev_rect.y + 4.0f0 || mp.y >= lvl.cur_y
end

"""
    begin_context_menu!(ui::UIContext, id::WidgetID, target_id::WidgetID; width = 180.0f0) -> Bool

Open a right-click `Z_POPUP` context menu anchored to `target_id`.
When `true`, emit items with [`ui_menu_item!`](@ref), [`ui_menu_separator!`](@ref),
or [`begin_submenu!`](@ref) and close with [`end_context_menu!`](@ref).
"""
function begin_context_menu!(ui::UIContext, id::WidgetID, target_id::WidgetID;
                             width::Float32 = 180.0f0)::Bool
    ui.disabled_depth > Int32(0) && return false
    sid = _scoped_id(ui, id)
    tsid = _scoped_id(ui, target_id)
    _overlay_record_ctx_target!(ui.overlays, tsid)
    target_r = widget_rect(ui, tsid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    slot = state_get_or_insert!(ui.store, sid, ui.frame_index)
    e = @inbounds ui.store.entries[slot]
    is_open = (e.flags & ENTRY_FLAG_OPEN) != UInt32(0)
    mx = e.scroll_x
    my = e.scroll_y
    q = ui.overlays
    ch = q.ctx_chain

    opened_now = !q.modal_active && ui.input.mouse_right_clicked && hit_test(target_r, mp)
    if opened_now
        is_open = true
        mx = mp.x
        my = mp.y
        _menu_clear_submenus!(ch)
        q.menu_keys_captured = true
        q.ctx_menu_prev_active = true
    end

    if is_open
        if ch.sub_opened_by_kb && (abs(mp.x - ch.last_menu_mouse_x) > 1.0f0 || abs(mp.y - ch.last_menu_mouse_y) > 1.0f0)
            ch.sub_opened_by_kb = false
        end
        if ui.input.last_key == KEY_ESCAPE && _menu_open_sub_count(ch) == Int32(0)
            is_open = false
            ui.input.quit = false
            ch.esc_consumed = true
            _menu_clear_submenus!(ch)
        elseif ui.input.mouse_clicked && _menu_chain_hit_level(ch, mp) == Int32(0)
            is_open = false
            _menu_clear_submenus!(ch)
        elseif ui.input.mouse_right_clicked && !hit_test(target_r, mp)
            is_open = false
            _menu_clear_submenus!(ch)
        end
    end

    new_flags = is_open ? (e.flags | ENTRY_FLAG_OPEN) : (e.flags & ~ENTRY_FLAG_OPEN)
    new_drag = opened_now ? 0.0f0 : e.drag_offset
    state_update_scroll!(ui.store, sid, mx, my, new_drag, new_flags, ui.frame_index)

    if is_open
        _menu_reset_stack_emit!(q)
        ch.open_sub_rects[1] = e.last_rect
        kb_idx = Int32(round(new_drag))
        lvl = @inbounds q.menu_stack[1]
        _menu_level_reset!(lvl, sid, sid, mx, my, mx, width, e.last_rect, kb_idx)
        lvl.kb_want_first = false
        q.menu_depth = Int32(1)
        q.menu_is_context = true
        q.ctx_menu_id = sid
        q.ctx_menu_x = mx
        q.ctx_menu_y = my
        q.ctx_menu_w = width
        q.ctx_menu_str_start = q.str_count + Int32(1)
        q.ctx_menu_item_count = Int32(0)
        q.ctx_menu_hovered = Int32(0)
        q.ctx_menu_clicked_item = Int32(0)
        return true
    end
    return false
end

"""
    ui_menu_item!(ui::UIContext, id::WidgetID, label::String; shortcut = "", icon = ICON_NONE, checked = false, checkable = false, disabled = false) -> Bool

Emit a menu item inside [`begin_context_menu!`](@ref), [`begin_menu!`](@ref), or
[`begin_submenu!`](@ref) and return `true` on click or `Enter` activation.

- `checkable = true` reserves a leading check column and draws a check mark when `checked = true`
  (the caller owns the `Bool` and toggles it when this returns `true`).
- `icon != ICON_NONE` draws a leading vector icon on this row.
- `disabled = true` dims the row, suppresses hover/click, and skips keyboard navigation.
"""
function ui_menu_item!(ui::UIContext, id::WidgetID, label::String;
                       shortcut::String = "",
                       icon::IconKind = ICON_NONE,
                       checked::Bool = false,
                       checkable::Bool = false,
                       disabled::Bool = false)::Bool
    q = ui.overlays
    q.menu_depth < Int32(1) && return false
    ch = _active_menu_chain(q)
    lvl = @inbounds q.menu_stack[Int(q.menu_depth)]
    row_h = _row_height(ui, 30f0)
    row_y = lvl.cur_y
    flags = (disabled ? MENU_ITEM_FLAG_DISABLED : 0x00) |
            (checkable ? MENU_ITEM_FLAG_CHECKABLE : 0x00) |
            (checked ? MENU_ITEM_FLAG_CHECKED : 0x00)
    idx = _menu_level_push!(lvl, label, shortcut, MenuItemMeta(flags, UInt8(icon), row_h))
    lvl.cur_y += row_h
    lvl.total_h += row_h

    disabled && return false

    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    clicked = false
    if lvl.prev_rect.w > 0.0f0 && _menu_chain_hit_level(ch, mp) == q.menu_depth
        row_r = Rect(lvl.prev_rect.x, row_y, lvl.prev_rect.w, row_h)
        if hit_test(row_r, mp)
            if !ch.sub_opened_by_kb
                lvl.hovered = idx
                lvl.kb_idx = idx
            end
            if ui.input.mouse_clicked
                clicked = true
            end
        end
    end

    active_kb_depth = Int32(1) + _menu_open_sub_count(ch)
    if !clicked && q.menu_depth == active_kb_depth && lvl.kb_idx == idx &&
       !ch.key_consumed && !_menu_bar_kb_blocked(q) && ui.input.last_key == KEY_RETURN
        clicked = true
        ch.key_consumed = true
    end

    if clicked
        ch.chain_closed_this_frame = true
        !q.menu_is_context && (q.menu_bar_open_id = WIDGET_ID_NONE)
        _menu_clear_submenus!(ch)
    end
    return clicked
end

"""
    ui_menu_separator!(ui::UIContext)

Emit a non-interactive horizontal separator rule inside an open menu or submenu (`0 B/frame`).
"""
function ui_menu_separator!(ui::UIContext)::Nothing
    q = ui.overlays
    q.menu_depth < Int32(1) && return nothing
    lvl = @inbounds q.menu_stack[Int(q.menu_depth)]
    sh = 2.0f0 * ui.tokens.space_xs + 1.0f0
    _menu_level_push!(lvl, "", "", MenuItemMeta(MENU_ITEM_FLAG_SEPARATOR, 0x00, sh))
    lvl.cur_y += sh
    lvl.total_h += sh
    return nothing
end

"""
    begin_submenu!(ui::UIContext, id::WidgetID, label::String; icon = ICON_NONE, width = 180.0f0) -> Bool

Emit a submenu row inside an open [`begin_menu!`](@ref), [`begin_context_menu!`](@ref), or
parent [`begin_submenu!`](@ref). Returns `true` while the child submenu is open; the caller must
then emit child items and close with [`end_submenu!`](@ref). Supports up to 4 nested submenu
levels; deeper levels degrade safely as disabled rows.
"""
function begin_submenu!(ui::UIContext, id::WidgetID, label::String;
                        icon::IconKind = ICON_NONE, width::Float32 = 180.0f0)::Bool
    q = ui.overlays
    q.menu_depth < Int32(1) && return false
    ch = _active_menu_chain(q)
    parent_depth = q.menu_depth
    sub_depth = parent_depth
    depth_exceeded = sub_depth > MENU_MAX_SUBMENU_DEPTH
    lvl = @inbounds q.menu_stack[Int(parent_depth)]
    row_h = _row_height(ui, 30f0)
    row_y = lvl.cur_y
    flags = MENU_ITEM_FLAG_SUBMENU | (depth_exceeded ? MENU_ITEM_FLAG_DISABLED : 0x00)
    idx = _menu_level_push!(lvl, label, "", MenuItemMeta(flags, UInt8(icon), row_h))
    lvl.cur_y += row_h
    lvl.total_h += row_h

    depth_exceeded && return false

    sid = _scoped_id(ui, id)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    row_hov = false
    if lvl.prev_rect.w > 0.0f0 && _menu_chain_hit_level(ch, mp) == parent_depth
        row_r = Rect(lvl.prev_rect.x, row_y, lvl.prev_rect.w, row_h)
        if hit_test(row_r, mp)
            row_hov = true
            if !ch.sub_opened_by_kb
                lvl.hovered = idx
                lvl.kb_idx = idx
            end
        end
    end

    sd = Int(sub_depth)
    if row_hov
        if @inbounds ch.open_sub_ids[sd] == sid
            ch.sub_touched_this_frame = true
            ch.sub_close_s = 0.0f0
            if ch.sub_hover_cand_id == sid
                ch.sub_hover_cand_id = WIDGET_ID_NONE
                ch.sub_hover_cand_depth = Int32(0)
                ch.sub_hover_s = 0.0f0
            end
        elseif ui.input.mouse_clicked
            @inbounds ch.open_sub_ids[sd] = sid
            _menu_clear_submenus_from!(ch, sub_depth + Int32(1))
            ch.sub_touched_this_frame = true
            ch.sub_opened_by_kb = false
            ch.sub_hover_cand_id = WIDGET_ID_NONE
            ch.sub_hover_cand_depth = Int32(0)
            ch.sub_hover_s = 0.0f0
        else
            if ch.sub_hover_cand_id == sid
                ch.sub_hover_s += ui.dt
            else
                ch.sub_hover_cand_id = sid
                ch.sub_hover_cand_depth = sub_depth
                ch.sub_hover_s = 0.0f0
            end
            if ch.sub_hover_s >= SUBMENU_HOVER_DELAY_S
                @inbounds ch.open_sub_ids[sd] = sid
                _menu_clear_submenus_from!(ch, sub_depth + Int32(1))
                ch.sub_touched_this_frame = true
                ch.sub_opened_by_kb = false
                ch.sub_hover_cand_id = WIDGET_ID_NONE
                ch.sub_hover_cand_depth = Int32(0)
                ch.sub_hover_s = 0.0f0
            else
                ui.animating = true
            end
        end
    elseif ch.sub_hover_cand_id == sid
        ch.sub_hover_cand_id = WIDGET_ID_NONE
        ch.sub_hover_cand_depth = Int32(0)
        ch.sub_hover_s = 0.0f0
    end

    active_kb_depth = Int32(1) + _menu_open_sub_count(ch)
    if parent_depth == active_kb_depth && lvl.kb_idx == idx && !ch.key_consumed &&
       !_menu_bar_kb_blocked(q) && (ui.input.last_key == KEY_RIGHT || ui.input.last_key == KEY_RETURN)
        @inbounds ch.open_sub_ids[sd] = sid
        _menu_clear_submenus_from!(ch, sub_depth + Int32(1))
        ch.key_consumed = true
        ch.sub_opened_by_kb = true
        ch.last_menu_mouse_x = mp.x
        ch.last_menu_mouse_y = mp.y
        child = @inbounds q.menu_stack[Int(parent_depth) + 1]
        child.kb_want_first = true
    end

    if (@inbounds ch.open_sub_ids[sd] == sid) && !ch.chain_closed_this_frame
        if _menu_chain_hit_level(ch, mp) > parent_depth
            ch.sub_touched_this_frame = true
            ch.sub_close_s = 0.0f0
        end
        lvl.hovered == Int32(0) && (lvl.hovered = idx)
        sub_drop_id = _scoped_id(ui, widget_id(Int32(78), sid))
        dslot = state_get_or_insert!(ui.store, sub_drop_id, ui.frame_index)
        de = dslot > Int32(0) ? (@inbounds ui.store.entries[dslot]) : _empty_widget_entry()
        child_kb = Int32(round(de.drag_offset))
        cx = lvl.prev_rect.x + lvl.prev_rect.w - 2.0f0
        cy = row_y - 4.0f0
        child = @inbounds q.menu_stack[Int(parent_depth) + 1]
        want_first = child.kb_want_first
        _menu_level_reset!(child, sid, sub_drop_id, cx, cy, lvl.prev_rect.x, width, de.last_rect, child_kb)
        child.kb_want_first = want_first
        @inbounds ch.open_sub_rects[Int(parent_depth) + 1] = de.last_rect
        q.menu_depth = parent_depth + Int32(1)
        return true
    end
    return false
end

"""
    end_submenu!(ui::UIContext)

Close an open [`begin_submenu!`](@ref) block (`0 B/frame`). Must be called whenever
`begin_submenu!` returns `true`.
"""
function end_submenu!(ui::UIContext)::Nothing
    q = ui.overlays
    q.menu_depth <= Int32(1) && error("end_submenu! called without a matching open begin_submenu!")
    ch = _active_menu_chain(q)
    d = q.menu_depth
    lvl = @inbounds q.menu_stack[Int(d)]
    active_kb_depth = Int32(1) + _menu_open_sub_count(ch)
    keep = _menu_finalize_level_kb!(ui, lvl, d, active_kb_depth)
    if !ch.chain_closed_this_frame && _menu_click_in_padding(ch, lvl, d, ui)
        ch.chain_closed_this_frame = true
        !q.menu_is_context && (q.menu_bar_open_id = WIDGET_ID_NONE)
        _menu_clear_submenus!(ch)
    end
    if keep && !ch.chain_closed_this_frame && lvl.item_count > Int32(0)
        menu_h = lvl.total_h + 8.0f0
        menu_w = _menu_level_required_width(lvl, ui.atlas, ui.theme.font_sm, lvl.min_w)
        vp_r = ui.viewport.x + ui.viewport.w - 4.0f0
        raw_x = (lvl.x + menu_w > vp_r) ? (lvl.parent_x - menu_w + 2.0f0) : lvl.x
        px = clamp(raw_x, ui.viewport.x + 4.0f0, max(vp_r - menu_w, ui.viewport.x + 4.0f0))
        py = clamp(lvl.y, ui.viewport.y + 4.0f0,
                   max(ui.viewport.y + ui.viewport.h - menu_h - 4.0f0, ui.viewport.y + 4.0f0))
        final_r = Rect(px, py, menu_w, menu_h)
        lvl.final_rect = final_r
        lvl.emit_ready = true
        state_update_rect!(ui.store, lvl.drop_id, final_r, ui.frame_index)
        @inbounds ch.open_sub_rects[Int(d)] = final_r
    else
        lvl.emit_ready = false
    end
    q.menu_depth = d - Int32(1)
    return nothing
end

"""
    end_context_menu!(ui::UIContext)

Close an open [`begin_context_menu!`](@ref) popup (`0 B` allocation).
"""
function end_context_menu!(ui::UIContext)::Nothing
    q = ui.overlays
    ch = q.ctx_chain
    if q.menu_depth > Int32(1)
        _menu_clear_submenus!(ch)
        q.menu_depth = Int32(0)
        _menu_reset_stack_emit!(q)
        error("end_context_menu! called with unclosed submenu(s)")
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
        end
        if ch.chain_closed_this_frame
            slot = state_find_slot(ui.store, lvl.id)
            if slot > Int32(0)
                e = @inbounds ui.store.entries[slot]
                state_update_scroll!(ui.store, lvl.id, e.scroll_x, e.scroll_y, e.drag_offset,
                                     e.flags & ~ENTRY_FLAG_OPEN, ui.frame_index)
            end
            _menu_clear_submenus!(ch)
        elseif lvl.item_count > Int32(0)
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
            state_update_rect!(ui.store, lvl.id, menu_r, ui.frame_index)
            @inbounds ch.open_sub_rects[1] = menu_r
            _menu_flush_chain!(q, true, ui.viewport, ui.theme.font_sm,
                               ui.tokens.surface_elevated, ui.theme.border_focus)
            q.ctx_menu_emitted = true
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
    ui_tooltip!(ui::UIContext, target_id::WidgetID, text::String; delay_s = 0.35f0)

Show a `Z_POPUP` tooltip with `text` when the pointer hovers over `target_id` for `delay_s` seconds (`0 B/frame`).
"""
function ui_tooltip!(ui::UIContext, target_id::WidgetID, text::String; delay_s::Float32 = 0.35f0)::Nothing
    isempty(text) && return nothing
    tsid = _scoped_id(ui, target_id)
    r = widget_rect(ui, tsid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    if !_hit_visible(ui, r, mp)
        if ui.tooltip_hover_id == tsid
            ui.tooltip_hover_id = WIDGET_ID_NONE
            ui.tooltip_hover_s = 0.0f0
        end
        return nothing
    end
    if ui.tooltip_hover_id != tsid
        ui.tooltip_hover_id = tsid
        ui.tooltip_hover_s = 0.0f0
    else
        ui.tooltip_hover_s += ui.dt
    end
    if delay_s > 0.0f0 && ui.tooltip_hover_s < delay_s
        ui.animating = true
        return nothing
    end
    fs = max(ui.theme.font_sm - 1.0f0, 14.0f0)
    tw = measure_text_width(ui.atlas, text, fs) + 20.0f0
    th_px = fs * 1.35f0 + 10.0f0
    vp_r = ui.viewport.x + ui.viewport.w - 4.0f0
    vp_b = ui.viewport.y + ui.viewport.h - 4.0f0
    raw_x = (mp.x + 12.0f0 + tw > vp_r) ? (mp.x - tw - 12.0f0) : (mp.x + 12.0f0)
    raw_y = (mp.y + 18.0f0 + th_px > vp_b) ? (mp.y - th_px - 10.0f0) : (mp.y + 18.0f0)
    tx = clamp(raw_x, ui.viewport.x + 4.0f0, max(vp_r - tw, ui.viewport.x + 4.0f0))
    ty = clamp(raw_y, ui.viewport.y + 4.0f0, max(vp_b - th_px, ui.viewport.y + 4.0f0))
    overlay_push_tooltip!(
        ui.overlays, tsid, Rect(tx, ty, tw, th_px),
        text, fs, with_alpha(ui.theme.surface, 0xf2), ui.theme.border_focus
    )
    return nothing
end

"""
    ui_image!(ui::UIContext, id::WidgetID, tex::Texture2D; width = 0.0f0, height = 0.0f0, weight = 0.0f0)

Emit a [`Texture2D`](@ref) image leaf node (`0 B/frame`).
"""
function ui_image!(ui::UIContext, id::WidgetID, tex::Texture2D;
                   width::Float32 = 0.0f0, height::Float32 = 0.0f0, weight::Float32 = 0.0f0,
                   tint::ColorRGBA = rgba(255, 255, 255))::Nothing
    sid = _scoped_id(ui, id)
    idx = push_image_tex!(ui.layout, tex)
    push_node!(ui.layout, _make_node(
        NODE_IMAGE; id = sid, min_w = width, min_h = height,
        fixed_w = width, fixed_h = height, weight = weight,
        tb_idx = idx, color_bg = tint
    ))
    return nothing
end

"""
    ui_heatmap!(ui::UIContext, id::WidgetID, hs::HeatmapState, data::AbstractMatrix{Float64}; width = 0.0f0, height = 200.0f0, weight = 1.0f0, cmap = CMAP_VIRIDIS, zmin = 0.0, zmax = 1.0, auto_range = true)

Update `hs` from `data` using [`update_heatmap!`](@ref) and emit a color-mapped heatmap widget (`0 B/frame`).
"""
function ui_heatmap!(ui::UIContext, id::WidgetID, hs::HeatmapState, data::AbstractMatrix{Float64};
                     title::String = "", show_colorbar::Bool = true,
                     width::Float32 = 220.0f0, height::Float32 = 180.0f0, weight::Float32 = 0.0f0)::Nothing
    sid = _scoped_id(ui, id)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hs.hover_valid = false
    if prev.w > 0.0f0 && prev.h > 0.0f0 && !ui.overlays.modal_active && !overlay_pointer_captured(ui.overlays)
        ir = _heatmap_img_rect(prev, title, show_colorbar)
        nr, nc = size(data)
        if nr > 0 && nc > 0 && ir.w > 0.0f0 && ir.h > 0.0f0 && hit_test(ir, mp)
            col = clamp(unsafe_trunc(Int, floor(((mp.x - ir.x) / ir.w) * Float32(nc))) + 1, 1, nc)
            row = clamp(unsafe_trunc(Int, floor(((mp.y - ir.y) / ir.h) * Float32(nr))) + 1, 1, nr)
            hs.hover_valid = true
            hs.hover_row = Int32(row)
            hs.hover_col = Int32(col)
            hs.hover_val = @inbounds data[row, col]
            hs.hover_px = mp.x
            hs.hover_py = mp.y
        end
    end
    idx = push_heatmap_req!(ui.layout, HeatmapRenderReq(hs, title, show_colorbar))
    push_node!(ui.layout, _make_node(
        NODE_HEATMAP; id = sid, min_w = width, min_h = height,
        fixed_w = 0.0f0, fixed_h = 0.0f0, weight = weight, tb_idx = idx
    ))
    return nothing
end

"""
    ui_canvas!(ui::UIContext, id::WidgetID; width = 240.0f0, height = 180.0f0, weight = 1.0f0)

Reserve a custom-drawing canvas region in the layout tree (`0 B/frame`).
Pair with [`begin_canvas!`](@ref) and [`end_canvas!`](@ref) for clipped custom drawing.
"""
function ui_canvas!(ui::UIContext, id::WidgetID; width::Float32 = 240.0f0,
                    height::Float32 = 180.0f0, weight::Float32 = 1.0f0)::Nothing
    sid = _scoped_id(ui, id)
    push_node!(ui.layout, _make_node(
        NODE_RECT; id = sid, min_w = width, min_h = height,
        fixed_w = 0.0f0, fixed_h = 0.0f0, weight = weight,
        color_bg = ColorRGBA(0x00000000)
    ))
    return nothing
end

"""
    begin_canvas!(ui::UIContext, list::DrawList, id::WidgetID) -> Tuple{Rect, Bool}

Begin clipped custom drawing into `list` over the [`ui_canvas!`](@ref) region `id`.
Returns `(rect, can_interact)`; pair with [`end_canvas!`](@ref).
"""
function begin_canvas!(ui::UIContext, list::DrawList, id::WidgetID)::Tuple{Rect, Bool}
    r = widget_rect(ui, _scoped_id(ui, id))
    can_interact = !ui.overlays.modal_active && !overlay_pointer_captured(ui.overlays) && ui.active_id == WIDGET_ID_NONE
    _push_clip!(list, ui.layout, r)
    return (r, can_interact)
end

"""
    end_canvas!(ui::UIContext, list::DrawList)

Reset the [`DrawList`](@ref) scissor clip started by [`begin_canvas!`](@ref) (`0 B` allocation).
"""
function end_canvas!(ui::UIContext, list::DrawList)::Nothing
    _pop_clip!(list, ui.layout)
    return nothing
end

"""
    ui_separator!(ui::UIContext; label = "", vertical = false, color = ui.theme.border, thickness = 1.0f0, weight = 0.0f0)

Emit a horizontal or vertical divider rule with an optional centered `label` (`0 B/frame`).
"""
function ui_separator!(ui::UIContext; label::String = "", vertical::Bool = false,
                       color::ColorRGBA = ui.theme.border, thickness::Float32 = 1.0f0,
                       weight::Float32 = 0.0f0)::Nothing
    tidx = ncodeunits(label) > 0 ? push_str!(ui.layout, label) : Int32(0)
    nflags = vertical ? NODE_FLAG_VERTICAL : 0x00
    mw = vertical ? max(thickness + 6.0f0, 8.0f0) : 40.0f0
    mh = vertical ? 20.0f0 : (tidx > Int32(0) ? ui.theme.font_sm * 1.3f0 : max(thickness + 8.0f0, 10.0f0))
    push_node!(ui.layout, _make_node(
        NODE_SEPARATOR; flags = nflags, min_w = mw, min_h = mh, weight = weight,
        text_idx = tidx, font_size = ui.theme.font_sm, value = thickness, color_border = color
    ))
    return nothing
end

@inline function _resolve_badge_size_px(th::Theme, sz::ControlSize)::Float32
    if sz == SIZE_XS
        return max(th.font_sm - 4.0f0, 10.0f0)
    elseif sz == SIZE_MD
        return th.font_sm
    elseif sz == SIZE_LG
        return th.font_md
    end
    return max(th.font_sm - 2.0f0, 11.0f0)
end

@inline function _resolve_badge_colors(th::Theme, tk::ThemeTokens, v::ControlVariant)::Tuple{ColorRGBA, ColorRGBA, ColorRGBA}
    # returns (bg, border, text_color)
    if v == VARIANT_SECONDARY
        return (th.surface_alt, th.border, th.text)
    elseif v == VARIANT_OUTLINE
        return (ColorRGBA(0x00000000), th.border, th.text)
    elseif v == VARIANT_GHOST
        return (ColorRGBA(0x00000000), ColorRGBA(0x00000000), th.text_muted)
    elseif v == VARIANT_DESTRUCTIVE
        return (th.danger, ColorRGBA(0x00000000), tk.on_danger)
    elseif v == VARIANT_SUBTLE
        return (tk.accent_subtle, with_alpha(th.accent, 0x60), th.accent_hover)
    elseif v == VARIANT_GLASS
        return (with_alpha(th.surface, 0x98), with_alpha(th.text, 0x48), th.text)
    end
    return (th.accent, ColorRGBA(0x00000000), tk.on_accent)
end

@inline _resolve_badge_colors(th::Theme, v::ControlVariant) = _resolve_badge_colors(th, theme_tokens(th), v)

const _BADGE_SUBTLE_BG_ALPHA = 0x28
const _BADGE_SUBTLE_BORDER_ALPHA = 0x4d

@inline _subtle_badge_hue(th::Theme, c::ColorRGBA)::ColorRGBA =
    c == ColorRGBA(0x00000000) ? th.text_muted : with_alpha(c, 0xff)

@inline function _subtle_badge_text(th::Theme, hue::ColorRGBA, bg::ColorRGBA)::ColorRGBA
    base = with_alpha(hue, 0xff)
    eff_bg = _lerp_rgba(with_alpha(th.surface, 0xff), base, Float32(color_a(bg)) / 255.0f0)
    l_bg = _srgb_relative_luminance(eff_bg)
    _wcag_contrast_ratio(l_bg, _srgb_relative_luminance(base)) >= 4.5f0 && return base
    pole = l_bg < 0.5f0 ? _CONTRAST_WHITE : rgba(0, 0, 0)
    lo = 0.0f0
    hi = 1.0f0
    best = pole
    for _ in 1:7
        mid = (lo + hi) * 0.5f0
        cand = _lerp_rgba(base, pole, mid)
        if _wcag_contrast_ratio(l_bg, _srgb_relative_luminance(cand)) >= 4.5f0
            best = cand
            hi = mid
        else
            lo = mid
        end
    end
    return best
end

@inline function _resolve_badge_text_color(th::Theme, tk::ThemeTokens, v::ControlVariant,
                                           color::ColorRGBA, subtle::Bool)::ColorRGBA
    if subtle
        hue = _subtle_badge_hue(th, color)
        bg = with_alpha(hue, _BADGE_SUBTLE_BG_ALPHA)
        return _subtle_badge_text(th, hue, bg)
    end
    fb = _resolve_badge_colors(th, tk, v)[3]
    return color_a(color) >= 0x80 ? _contrast_on(color, fb) : fb
end

"""
    ui_badge!(ui::UIContext, text::String; id = WIDGET_ID_NONE, variant = VARIANT_PRIMARY, size = SIZE_SM, icon = ICON_NONE, subtle = false, border = true, color = ..., text_color = ..., size_px = ..., text_align = TEXT_CENTER)

Emit a compact rounded status pill auto-sized to `text` (`0 B/frame`).

When `subtle = true`, renders a low-alpha tinted background (~16% alpha of the status hue),
an optional hairline border (~30% alpha when `border = true`), and contrast-adjusted
status-colored text tuned for readability on both dark and light surfaces.
Set `border = false` to omit the pill border stroke.
"""
function ui_badge!(ui::UIContext, text::String;
                   id::WidgetID = WIDGET_ID_NONE,
                   variant::ControlVariant = VARIANT_PRIMARY,
                   size::ControlSize = SIZE_SM,
                   icon::IconKind = ICON_NONE,
                   subtle::Bool = false,
                   border::Bool = true,
                   color::ColorRGBA = _resolve_badge_colors(ui.theme, ui.tokens, variant)[1],
                   text_color::ColorRGBA = _resolve_badge_text_color(ui.theme, ui.tokens, variant, color, subtle),
                   size_px::Float32 = _resolve_badge_size_px(ui.theme, size),
                   text_align::TextAlign = TEXT_CENTER)::Nothing
    if subtle
        hue = _subtle_badge_hue(ui.theme, color)
        bg = with_alpha(hue, _BADGE_SUBTLE_BG_ALPHA)
        bdr = border ? with_alpha(hue, _BADGE_SUBTLE_BORDER_ALPHA) : ColorRGBA(0x00000000)
    else
        bg = color
        bdr = border ? _resolve_badge_colors(ui.theme, ui.tokens, variant)[2] : ColorRGBA(0x00000000)
    end
    tidx = push_str!(ui.layout, text)
    push_node!(ui.layout, _make_node(
        NODE_BADGE; id = _opt_scoped_id(ui, id), align = ALIGN_START,
        text_align = _pack_text_align(text_align),
        min_h = size_px * 1.5f0, fixed_h = size_px * 1.5f0,
        text_idx = tidx, tb_idx = Int32(UInt8(icon)), font_size = size_px, radius = size_px * 0.75f0,
        color_bg = bg, color_border = bdr, color_text = text_color
    ))
    return nothing
end

@inline _radio_option_id(sid::WidgetID, i::Int) =
    WidgetID(sid.raw ⊻ (UInt64(i) * UInt64(0x9e3779b97f4a7c15)))

"""
    ui_radio_group!(ui::UIContext, id::WidgetID, options::Vector{String}, selected::Int32; horizontal = false) -> Int32

Tab focuses the selected option. Arrow keys wrap within the group. Return the 1-based selected index (`0 B/frame`).
"""
function ui_radio_group!(ui::UIContext, id::WidgetID, options::Vector{String},
                         selected::Int32; horizontal::Bool = false)::Int32
    sid = _scoped_id(ui, id)
    n = length(options)
    n <= 0 && return Int32(0)
    out = clamp(selected, Int32(1), Int32(n))
    _register_focusable!(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    # Resolve selection before emitting the first option so a reverse step
    # updates both the checked state and the ring in this frame.
    if ui.input.mouse_clicked
        @inbounds for i in 1:n
            oid = _radio_option_id(sid, i)
            if _hit_visible(ui, widget_rect(ui, oid), mp)
                ui.active_id = oid
                ui.focus.focused_id = sid
                ui.focus.clicked_any_focusable = true
                out = Int32(i)
                break
            end
        end
    elseif ui.focus.focused_id == sid && _keys_allowed(ui) && !ui.overlays.menu_keys_captured
        k = ui.input.last_key
        if k == KEY_DOWN || k == KEY_RIGHT
            out = out == n ? Int32(1) : out + Int32(1)
        elseif k == KEY_UP || k == KEY_LEFT
            out = out == 1 ? Int32(n) : out - Int32(1)
        end
    end
    horizontal ? begin_hstack!(ui; gap = 12.0f0) : begin_vstack!(ui; gap = 4.0f0)
    @inbounds for i in 1:n
        oid = _radio_option_id(sid, i)
        hov = _hit_visible(ui, widget_rect(ui, oid), mp)
        if hov
            ui.hot_id = oid
            ui_set_cursor!(ui, CURSOR_HAND)
        end
        foc = ui.focus.focused_id == sid && _keys_allowed(ui) && out == i
        is_sel = out == Int32(i)
        ht, at, moving = state_step_anim!(ui.store, oid, hov, is_sel, ui.dt, ui.frame_index, ui.tokens.anim_speed)
        moving && (ui.animating = true)
        nflags = (is_sel ? NODE_FLAG_CHECKED : 0x00) |
                 (hov ? NODE_FLAG_HOVERED : 0x00) |
                 (foc && ui.focus.show_ring ? NODE_FLAG_FOCUSED : 0x00)
        tidx = push_str!(ui.layout, options[i])
        push_node!(ui.layout, _make_node(
            NODE_RADIO; flags = nflags, id = oid, min_h = _row_height(ui, 26f0), fixed_h = _row_height(ui, 26f0),
            text_idx = tidx, font_size = ui.theme.font_sm, value = at, aux = ht, color_text = ui.theme.text
        ))
    end
    end_container!(ui)
    return out
end

@inline function _range_slider_keys(ui::UIContext, upper::Bool, lo::Float32, hi::Float32,
                                    min_v::Float32, max_v::Float32, span::Float32, step::Float32)
    key = ui.input.last_key
    (key == 0 || ui.overlays.menu_keys_captured) && return (lo, hi)
    if upper
        return (lo, max(lo, _slider_key_value(key, true, hi, min_v, max_v, span, step)))
    end
    return (min(hi, _slider_key_value(key, true, lo, min_v, max_v, span, step)), hi)
end

"""
    ui_range_slider!(ui::UIContext, id::WidgetID, lo::Float32, hi::Float32, min_v::Float32, max_v::Float32; label = "", height = 38.0f0, weight = 0.0f0, step = 0.0f0, ticks = Int32(0)) -> Tuple{Float32, Float32}

Emit a dual-thumb `[lo, hi]` interval slider returning the updated `(lo, hi)` tuple (`0 B/frame`).

Tab visits the lower and upper thumbs separately. Arrow keys adjust the focused thumb. Home and End move it to its limits.

- `step > 0` (finite): mouse drag snaps the active thumb to `min_v + k * step` (`k` integer), clamped to `[min_v, max_v]` with `max_v` reachable as an endpoint, while preserving `lo <= hi`. Values exactly halfway between two grid marks snap using half-to-even rounding on the step index `k`. Incoming `(lo, hi)` are not re-snapped on frames without drag interaction.
- `ticks`: draws `ticks` evenly spaced tick marks along the track including both endpoints (`ticks >= 2`, clamped to `101`; `<= 1` draws none). Visual only; independent of `step` and does not affect hit testing.
"""
function ui_range_slider!(ui::UIContext, id::WidgetID, lo::Float32, hi::Float32,
                          min_v::Float32, max_v::Float32; label::String = "",
                          height::Float32 = _control_height(ui, 38f0), weight::Float32 = 0.0f0,
                          step::Float32 = 0.0f0, ticks::Int32 = Int32(0))::Tuple{Float32, Float32}
    sid = _scoped_id(ui, id)
    upper_id = widget_id("upper", sid)
    _register_focusable!(ui, sid)
    _register_focusable!(ui, upper_id)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    span = max(max_v - min_v, 1.0f-6)
    vlo = clamp(min(lo, hi), min_v, max_v)
    vhi = clamp(max(lo, hi), vlo, max_v)
    t0 = clamp((vlo - min_v) / span, 0.0f0, 1.0f0)
    t1 = clamp((vhi - min_v) / span, t0, 1.0f0)
    has_step = _slider_step_valid(step)

    slot = state_get_or_insert!(ui.store, sid, ui.frame_index)
    flags = slot > Int32(0) ? (@inbounds ui.store.entries[slot].flags) : UInt32(0)
    drag_lo = (flags & ENTRY_FLAG_DRAGGING) != UInt32(0)
    drag_hi = (flags & ENTRY_FLAG_OPEN) != UInt32(0)
    hov = _hit_visible(ui, prev, mp)
    if hov
        ui.hot_id = sid
        ui_set_cursor!(ui, CURSOR_HAND)
        if ui.input.mouse_clicked
            ui.active_id = sid
            tx0 = prev.x + 8.0f0
            tw = max(prev.w - 16.0f0, 10.0f0)
            x0 = tx0 + tw * t0
            x1 = tx0 + tw * t1
            if abs(mp.x - x0) <= abs(mp.x - x1)
                drag_lo = true; drag_hi = false
            else
                drag_lo = false; drag_hi = true
            end
            ui.focus.focused_id = drag_hi ? upper_id : sid
            ui.focus.clicked_any_focusable = true
        end
    end
    upper = ui.focus.focused_id == upper_id
    foc = (upper || ui.focus.focused_id == sid) && _keys_allowed(ui)
    if (drag_lo || drag_hi) && ui.input.mouse_down && !ui_is_disabled(ui) && prev.w > 16.0f0
        ui.active_id = sid
        ui_set_cursor!(ui, CURSOR_HAND)
        frac = clamp((mp.x - (prev.x + 8.0f0)) / max(prev.w - 16.0f0, 10.0f0), 0.0f0, 1.0f0)
        if has_step
            raw_v = min_v + frac * span
            snapped_v = _snap_slider_value(raw_v, min_v, max_v, step)
            if drag_lo
                vlo = min(snapped_v, vhi)
                t0 = clamp((vlo - min_v) / span, 0.0f0, t1)
            else
                vhi = max(snapped_v, vlo)
                t1 = clamp((vhi - min_v) / span, t0, 1.0f0)
            end
        else
            if drag_lo
                t0 = min(frac, t1)
            else
                t1 = max(frac, t0)
            end
        end
    else
        drag_lo = false; drag_hi = false
        if foc
            vlo, vhi = _range_slider_keys(ui, upper, vlo, vhi, min_v, max_v, span, step)
            t0 = clamp((vlo - min_v) / span, 0f0, 1f0)
            t1 = clamp((vhi - min_v) / span, t0, 1f0)
        end
    end
    new_flags = (drag_lo ? ENTRY_FLAG_DRAGGING : UInt32(0)) | (drag_hi ? ENTRY_FLAG_OPEN : UInt32(0))
    state_update_flags!(ui.store, sid, new_flags, ui.frame_index)

    ht, at, moving = state_step_anim!(ui.store, sid, hov, drag_lo || drag_hi, ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    nflags = (hov ? NODE_FLAG_HOVERED : 0x00) |
             (foc && ui.focus.show_ring ? NODE_FLAG_FOCUSED : 0x00) |
             (upper ? NODE_FLAG_CHECKED : 0x00)
    tidx = ncodeunits(label) > 0 ? push_str!(ui.layout, label) : Int32(0)
    th = ui.theme
    anim_t = max(ht, at)
    push_node!(ui.layout, _make_node(
        NODE_RANGE_SLIDER; flags = nflags, id = sid, min_w = 160.0f0, min_h = height,
        fixed_h = height, weight = weight, text_idx = tidx, tb_idx = _clamp_slider_ticks(ticks),
        radius = 7.0f0, value = t0, aux = t1,
        color_bg = _lerp_rgba(th.accent, th.accent_hover, anim_t)
    ))
    return has_step ? (vlo, vhi) : (min_v + t0 * span, min_v + t1 * span)
end

"""
    ui_text_wrapped!(ui::UIContext, text::String; size_px = ui.theme.font_sm, color = ui.theme.text, width = 240.0f0, max_lines = 0, weight = 0.0f0, text_align = TEXT_TOP_START)

Emit greedy word-wrapped SDF text (`0 B/frame`, zero substring allocation).
"""
function ui_text_wrapped!(ui::UIContext, text::String;
                          size_px::Float32 = ui.theme.font_sm,
                          color::ColorRGBA = ui.theme.text,
                          width::Float32 = 240.0f0,
                          max_lines::Int = 0,
                          weight::Float32 = 0.0f0,
                          text_align::TextAlign = TEXT_TOP_START)::Nothing
    tidx = push_str!(ui.layout, text)
    push_node!(ui.layout, _make_node(
        NODE_TEXT_WRAPPED; text_align = _pack_text_align(text_align),
        min_w = max(width, 40.0f0), weight = weight,
        text_idx = tidx, font_size = size_px, aux = Float32(max_lines), color_text = color
    ))
    return nothing
end

function ui_text_wrapped!(ui::UIContext, text::String, style::TextStyle;
                          color::ColorRGBA = ui.theme.text, weight::Float32 = 0f0,
                          width::Float32 = 240f0, max_lines::Int = 0)::Nothing
    flags = style.font == FONT_MONO ? NODE_FLAG_MONO : style.font == FONT_BOLD ? NODE_FLAG_BOLD : 0x00
    push_node!(ui.layout, _make_node(
        NODE_TEXT_WRAPPED; flags, text_align = _pack_text_align(style.align),
        min_w = max(width, 40f0), aux = Float32(max_lines),
        weight, text_idx = push_str!(ui.layout, text), font_size = style.size_px,
        gap = style.tracking, value = style.line_height, color_text = color
    ))
    return nothing
end

# ---------------------------------------------------------------------------
# Zero-Alloc Markdown / Rich Text Viewer (M12-S3, 0 B/frame steady state)
# ---------------------------------------------------------------------------

const _MD_MAX_LINK_LABEL_BYTES = 2048
const _MD_MAX_LINK_URL_BYTES   = 2048
const _MD_MAX_PAREN_DEPTH      = 32

@inline function _md_find_pair(s::String, pos::Int, i1::Int, b0::UInt8, b1::UInt8)::Int
    @inbounds for j in pos:(i1 - (b1 == 0x00 ? 0 : 1))
        if codeunit(s, j) == b0 && (b1 == 0x00 || codeunit(s, j + 1) == b1)
            return j
        end
    end
    return 0
end

@inline function _md_find_link_end(s::String, pos::Int, i1::Int)::Int
    lim = min(i1, pos + _MD_MAX_LINK_URL_BYTES)
    depth = 1
    @inbounds for j in pos:lim
        c = codeunit(s, j)
        if c == UInt8('(')
            depth += 1
            depth > _MD_MAX_PAREN_DEPTH && return 0
        elseif c == UInt8(')')
            depth -= 1
            depth == 0 && return j
        end
    end
    return 0
end

@inline function _md_match_link(s::String, i::Int, i1::Int, next_rb::Int, next_rp::Int, failed_rb::Int)::Tuple{Int, Int, Int, Int, Int}
    (next_rb > i1 || next_rp > i1) && return (0, 0, next_rb, next_rp, failed_rb)
    if next_rb < i + 1
        rb_found = _md_find_pair(s, i + 1, i1, UInt8(']'), UInt8('('))
        next_rb = rb_found > 0 ? rb_found : i1 + 1
    end
    if next_rb > i1 || next_rb == failed_rb || (next_rb - (i + 1)) > _MD_MAX_LINK_LABEL_BYTES
        return (0, 0, next_rb, next_rp, failed_rb)
    end
    url_start = next_rb + 2
    if next_rp < url_start
        rp_found = _md_find_pair(s, url_start, i1, UInt8(')'), 0x00)
        next_rp = rp_found > 0 ? rp_found : i1 + 1
    end
    if next_rp > i1 || (next_rp - url_start) > _MD_MAX_LINK_URL_BYTES
        return (0, 0, next_rb, next_rp, failed_rb)
    end
    rp = _md_find_link_end(s, url_start, i1)
    if rp == 0
        return (0, 0, next_rb, next_rp, next_rb)
    end
    return (next_rb, rp, next_rb, next_rp, failed_rb)
end

function _md_line_prefix(s::String, i0::Int, i1::Int, th::Theme)::Tuple{Int, Float32, Bool, Bool}
    n = i1 - i0 + 1
    @inbounds begin
        if n >= 4 && codeunit(s, i0) == UInt8('#') && codeunit(s, i0 + 1) == UInt8('#') && codeunit(s, i0 + 2) == UInt8('#') && codeunit(s, i0 + 3) == UInt8(' ')
            return (i0 + 4, th.font_md * 1.05f0, true, false)
        elseif n >= 3 && codeunit(s, i0) == UInt8('#') && codeunit(s, i0 + 1) == UInt8('#') && codeunit(s, i0 + 2) == UInt8(' ')
            return (i0 + 3, th.font_md * 1.25f0, true, false)
        elseif n >= 2 && codeunit(s, i0) == UInt8('#') && codeunit(s, i0 + 1) == UInt8(' ')
            return (i0 + 2, th.font_lg, true, false)
        elseif n >= 2 && (codeunit(s, i0) == UInt8('-') || codeunit(s, i0) == UInt8('*')) && codeunit(s, i0 + 1) == UInt8(' ')
            return (i0 + 2, th.font_sm, false, true)
        end
    end
    return (i0, th.font_sm, false, false)
end

function _md_emit_span!(list::Union{DrawList, Nothing}, atlas::SDFFontAtlas, x::Float32, y::Float32,
                        s::String, a::Int, b::Int, fs::Float32, col::ColorRGBA;
                        mono::Bool = false, bold::Bool = false)::Float32
    a > b && return 0.0f0
    w = measure_text_range_width(atlas, s, a, b, fs; mono = mono, bold = bold)
    if list !== nothing
        draw_sdf_text_range!(list, atlas, x, y, s, a, b, fs, col; mono = mono, bold = bold)
    end
    return w
end

function _md_emit_inline!(list::Union{DrawList, Nothing}, atlas::SDFFontAtlas, th::Theme,
                          s::String, i0::Int, i1::Int, x0::Float32, y::Float32,
                          fs::Float32, base_bold::Bool, mp::Vec2)::Tuple{Int, Int}
    cx = x0
    i = i0
    lh = fs * 1.35f0
    hit_u0 = 0; hit_u1 = 0
    next_rb = 0; next_rp = 0; failed_rb = 0
    @inbounds while i <= i1
        b = codeunit(s, i)
        if b == UInt8('*') && i + 1 <= i1 && codeunit(s, i + 1) == UInt8('*')
            close_p = _md_find_pair(s, i + 2, i1, UInt8('*'), UInt8('*'))
            if close_p > 0
                cx += _md_emit_span!(list, atlas, cx, y, s, i + 2, close_p - 1, fs, th.text; bold = true)
                i = close_p + 2
                continue
            end
        elseif b == UInt8('`')
            close_p = _md_find_pair(s, i + 1, i1, UInt8('`'), 0x00)
            if close_p > 0
                w = measure_text_range_width(atlas, s, i + 1, close_p - 1, fs; mono = true)
                cx += 3.0f0
                list !== nothing && draw!(list, RoundedRect(cx - 2.0f0, y - 1.0f0, w + 4.0f0, lh - 2.0f0, 3.0f0), Fill(th.surface_alt))
                _md_emit_span!(list, atlas, cx, y, s, i + 1, close_p - 1, fs, th.accent_alt_hover; mono = true)
                cx += w + 5.0f0
                i = close_p + 1
                continue
            end
        elseif b == UInt8('[')
            rb, rp, next_rb, next_rp, failed_rb = _md_match_link(s, i, i1, next_rb, next_rp, failed_rb)
            if rp > 0
                w = _md_emit_span!(list, atlas, cx, y, s, i + 1, rb - 1, fs, th.accent_hover; bold = base_bold)
                list !== nothing && draw!(list, Line(cx, y + fs + 1.0f0, cx + w, y + fs + 1.0f0), Stroke(th.accent_hover, 1.0f0))
                if mp.x >= cx && mp.x <= cx + w && mp.y >= y && mp.y <= y + lh
                    hit_u0 = rb + 2; hit_u1 = rp - 1
                end
                cx += w
                i = rp + 1
                continue
            end
        end
        no_links = (next_rb > i1 || next_rp > i1)
        nxt = i + 1
        while nxt <= i1 && codeunit(s, nxt) != UInt8('*') && codeunit(s, nxt) != UInt8('`') && (no_links || codeunit(s, nxt) != UInt8('['))
            nxt += 1
        end
        cx += _md_emit_span!(list, atlas, cx, y, s, i, nxt - 1, fs, th.text; bold = base_bold)
        i = nxt
    end
    return (hit_u0, hit_u1)
end

function _md_walk!(list::Union{DrawList, Nothing}, atlas::SDFFontAtlas, th::Theme,
                   s::String, x::Float32, y::Float32, w::Float32, mp::Vec2)::Tuple{Float32, Int, Int}
    n = ncodeunits(s)
    n == 0 && return (th.font_sm * 1.4f0, 0, 0)
    cy = y
    i = 1
    hit_u0 = 0; hit_u1 = 0
    @inbounds while i <= n
        j = i
        while j <= n && codeunit(s, j) != UInt8('\n')
            j += 1
        end
        i1 = j - 1
        if i <= i1
            start_i, fs, is_bold, is_bullet = _md_line_prefix(s, i, i1, th)
            dx = is_bullet ? 14.0f0 : 0.0f0
            if is_bullet && list !== nothing
                draw!(list, Circle(x + 5.0f0, cy + fs * 0.55f0, 2.5f0), Fill(th.accent))
            end
            u0, u1 = _md_emit_inline!(list, atlas, th, s, start_i, i1, x + dx, cy, fs, is_bold, mp)
            if u0 > 0
                hit_u0 = u0; hit_u1 = u1
            end
            cy += fs * 1.45f0
        else
            cy += th.font_sm * 0.7f0
        end
        i = j + 1
    end
    return (max(cy - y, th.font_sm * 1.4f0), hit_u0, hit_u1)
end

"""
    ui_markdown!(ui::UIContext, id::WidgetID, text::String; width = 0.0f0) -> String

Render lightweight rich Markdown (`#`/`##`/`###` headings, `- ` bullets, `**bold**`,
`` `code` ``, and clickable `[label](url)` links) with `0 B/frame` steady-state allocations.
Returns the clicked link URL on click frames, or `""`.
"""
function ui_markdown!(ui::UIContext, id::WidgetID, text::String; width::Float32 = 0.0f0)::String
    sid = _scoped_id(ui, id)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    clicked_url = ""
    if _hit_visible(ui, prev, mp)
        _, u0, u1 = _md_walk!(nothing, ui.atlas, ui.theme, text, prev.x, prev.y, prev.w, mp)
        if u0 > 0 && u0 <= u1
            ui_set_cursor!(ui, CURSOR_HAND)
            if ui.input.mouse_clicked
                cnt = u1 - u0 + 1
                buf = Vector{UInt8}(undef, cnt)
                @inbounds for k in 1:cnt
                    buf[k] = codeunit(text, u0 + k - 1)
                end
                clicked_url = String(buf)
            end
        end
    end
    tidx = push_str!(ui.layout, text)
    push_node!(ui.layout, _make_node(
        NODE_MARKDOWN; id = sid, min_w = width > 0.0f0 ? width : 320.0f0,
        weight = width > 0.0f0 ? 0.0f0 : 1.0f0, text_idx = tidx
    ))
    return clicked_url
end

const _SPINNER_PERIOD_S = 2.0 * pi / 6.0

@inline function _spinner_time_f32(t::Float64)::Float32
    isfinite(t) || return 0.0f0
    return Float32(mod(t, _SPINNER_PERIOD_S))
end

"""
    ui_spinner!(ui::UIContext; size = 20.0f0, color = ui.theme.accent)

Emit a rotating 12-segment loading spinner (`NODE_SPINNER`) and request redraw unless motion is reduced (`0 B/frame`).
"""
function ui_spinner!(ui::UIContext; size::Float32 = 20.0f0, color::ColorRGBA = ui.theme.accent)::Nothing
    reduced = motion_settings(ui).reduced
    reduced || (ui.animating = true)
    sz = max(size, 12.0f0)
    push_node!(ui.layout, _make_node(
        NODE_SPINNER; min_w = sz + 4.0f0, min_h = sz + 4.0f0, fixed_w = sz + 4.0f0, fixed_h = sz + 4.0f0,
        font_size = sz, value = reduced ? 0f0 : _spinner_time_f32(ui.time_s), color_bg = color
    ))
    return nothing
end

"""
    ui_breadcrumbs!(ui::UIContext, id::WidgetID, parts::Vector{String}; height = 26.0f0) -> Int32

Emit a horizontal breadcrumb bar for `parts`, returning the 1-based clicked segment index or `Int32(0)` (`0 B/frame`).
"""
function ui_breadcrumbs!(ui::UIContext, id::WidgetID, parts::Vector{String}; height::Float32 = 26.0f0)::Int32
    n = length(parts)
    n <= 0 && return Int32(0)
    clicked = Int32(0)
    th = ui.theme
    begin_hstack!(ui; id = id, gap = 4.0f0, align = ALIGN_CENTER, height = height)
    push_id!(ui, id.raw == UInt64(0) ? Int32(803) : unsafe_trunc(Int32, id.raw & 0x7fffffff))
    @inbounds for i in 1:n
        is_last = (i == n)
        seg = parts[i]
        seg_id = widget_id(Int32(i))
        sw = measure_text_width(ui.atlas, seg, th.font_sm) + 8.0f0
        if is_last
            ui_label!(ui, seg; size_px = th.font_sm, color = th.text, bold = true)
        else
            if ui_button!(ui, seg_id, seg; min_w = sw, fixed_w = sw, height = height - 2.0f0,
                          font_size = th.font_sm,
                          bg = ColorRGBA(0x00000000), border = ColorRGBA(0x00000000),
                          text_color = th.accent_hover)
                clicked = Int32(i)
            end
            ui_label!(ui, ">"; size_px = th.font_sm, color = th.text_muted)
        end
    end
    end_container!(ui)
    pop_id!(ui)
    return clicked
end


# ---------------------------------------------------------------------------
# P3-B: Interactive & Closable Pill Chip
# ---------------------------------------------------------------------------

@inline function _resolve_chip_metrics(th::Theme, sz::ControlSize)::Tuple{Float32, Float32, Float32, Float32}
    # returns (height, font_size, pad_x, close_sz)
    if sz == SIZE_XS
        return (22.0f0, max(th.font_sm - 2.0f0, 11.0f0), 8.0f0, 10.0f0)
    elseif sz == SIZE_SM
        return (26.0f0, th.font_sm, 10.0f0, 11.0f0)
    elseif sz == SIZE_LG
        return (38.0f0, th.font_lg * 0.8f0, 14.0f0, 14.0f0)
    end
    return (32.0f0, th.font_md, 12.0f0, 13.0f0)
end

@inline function _resolve_chip_colors(th::Theme, tk::ThemeTokens, v::ControlVariant,
                                      selected::Bool)::Tuple{ColorRGBA, ColorRGBA, ColorRGBA, ColorRGBA, ColorRGBA}
    if selected
        if v == VARIANT_DESTRUCTIVE
            return (th.danger, tk.danger_hover, tk.danger_active, th.danger, tk.on_danger)
        elseif v == VARIANT_PRIMARY
            return (th.accent, th.accent_hover, th.accent_active, th.border_focus, tk.on_accent)
        end
        return (tk.accent_subtle, with_alpha(th.accent, 0x48), with_alpha(th.accent, 0x64), th.accent, th.accent_hover)
    end
    return _resolve_button_colors(th, tk, v)
end

@inline function _chip_close_rect(r::Rect, close_sz::Float32, pad_x::Float32)::Rect
    hit_w = close_sz + pad_x + 3.0f0
    cx = max(r.x, r.x + r.w - hit_w)
    return Rect(cx, r.y, max(r.x + r.w - cx, 0.0f0), r.h)
end

"""
    ui_chip!(ui::UIContext, id::WidgetID, label::String; selected = false, closable = false, variant = VARIANT_SECONDARY, size = SIZE_SM, icon = ICON_NONE, text_align = TEXT_CENTER) -> Tuple{Bool, Bool}

Emit an interactive pill-shaped chip returning `(clicked, closed)` (`0 B/frame`).

When `closable = true`, draws a trailing close (`×`) button with its own hit rect: clicking
the close icon returns `(false, true)` without triggering `clicked`, and clicking the body
returns `(true, false)`. Keyboard activation when focused: `Enter`/`Space` returns
`(true, false)`, and `Delete`/`Backspace` on a closable chip returns `(false, true)`.
`ui_chip!` never returns `(true, true)`: if a click action and a close action happen in
the same frame, close wins and `(false, true)` is returned.
"""
function ui_chip!(ui::UIContext, id::WidgetID, label::String;
                  selected::Bool = false,
                  closable::Bool = false,
                  variant::ControlVariant = VARIANT_SECONDARY,
                  size::ControlSize = SIZE_SM,
                  icon::IconKind = ICON_NONE,
                  text_align::TextAlign = TEXT_CENTER)::Tuple{Bool, Bool}
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    th = ui.theme
    tk = ui.tokens
    h, fs, pad_x, close_sz = _resolve_chip_metrics(th, size)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = _hit_visible(ui, prev, mp)
    close_r = closable ? _chip_close_rect(prev, close_sz, pad_x) : Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    close_hov = closable && hov && _hit_visible(ui, close_r, mp)
    body_hov = hov && !close_hov
    clicked = false
    closed = false
    if hov
        ui.hot_id = sid
        ui_set_cursor!(ui, CURSOR_HAND)
        if ui.input.mouse_clicked
            ui.active_id = sid
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
            if close_hov
                closed = true
            else
                clicked = true
            end
        end
    end
    foc = ui.focus.focused_id == sid
    if foc && _keys_allowed(ui) && !ui.overlays.menu_keys_captured
        lk = ui.input.last_key
        if lk == KEY_RETURN || lk == KEY_SPACE
            clicked = true
        elseif closable && (lk == KEY_DELETE || lk == KEY_BACKSPACE)
            closed = true
        end
    end
    pressed = body_hov && ui.input.mouse_down && (ui.active_id == sid || ui.active_id == WIDGET_ID_NONE)
    ht, at, moving = state_step_anim!(ui.store, sid, hov, pressed, ui.dt, ui.frame_index, tk.anim_speed)
    moving && (ui.animating = true)

    bg, bg_hov, bg_act, bdr, txt = _resolve_chip_colors(th, tk, variant, selected)
    fill = _lerp_rgba(_lerp_rgba(bg, bg_hov, ht), bg_act, at)
    txt_eff = color_a(bg) >= 0x80 ? _contrast_on(bg, txt) : txt
    flags = (hov ? NODE_FLAG_HOVERED : 0x00) |
            (pressed ? NODE_FLAG_PRESSED : 0x00) |
            (foc && ui.focus.show_ring ? NODE_FLAG_FOCUSED : 0x00) |
            (selected ? NODE_FLAG_CHECKED : 0x00) |
            (closable ? NODE_FLAG_OPEN : 0x00) |
            (close_hov ? NODE_FLAG_HAS_BORDER : 0x00)

    tidx = push_str!(ui.layout, label)
    push_node!(ui.layout, _make_node(
        NODE_CHIP; align = ALIGN_START, flags = flags, text_align = _pack_text_align(text_align),
        id = sid, min_h = h, fixed_h = h,
        text_idx = tidx, tb_idx = Int32(UInt8(icon)), font_size = fs,
        radius = h * 0.5f0, value = close_sz, aux = pad_x,
        color_bg = fill, color_border = bdr, color_text = txt_eff
    ))
    clicked &= !closed
    return (clicked, closed)
end
