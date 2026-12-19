# Pure Core Virtualized Multi-Line Code / Text Editor (`CodeBuffer`, `ui_code_editor!`).
# Supports line numbers, cursor/selection, clipboard, scrolling, and Julia/INI syntax tinting.
# Zero I/O, zero C/FFI, zero Framebuffer — 0 B/frame & --trim=safe.

"""
    code_buffer_set!(cb::CodeBuffer, s::String)

Replace the entire text in `cb` with `s`, rebuild line indices, and reset cursor/scroll.
"""
function code_buffer_set!(cb::CodeBuffer, s::String)::Nothing
    n = ncodeunits(s)
    if n > length(cb.bytes)
        resize!(cb.bytes, max(n, length(cb.bytes) * 2))
    end
    @inbounds for i in 1:n
        cb.bytes[i] = codeunit(s, i)
    end
    cb.len = Int32(n)
    cb.cursor = Int32(n)
    cb.sel_anchor = Int32(-1)
    cb.scroll_y = 0.0f0
    edit_history_clear!(cb.history)
    code_buffer_rebuild_lines!(cb)
    return nothing
end

"""
    code_buffer_replace_keep_view!(cb::CodeBuffer, s::String)

Replace the text in `cb` with `s` while preserving `cb.scroll_y` and clamping `cursor`.
"""
function code_buffer_replace_keep_view!(cb::CodeBuffer, s::String)::Nothing
    old_scroll = cb.scroll_y
    n = ncodeunits(s)
    if n > length(cb.bytes)
        resize!(cb.bytes, max(n, length(cb.bytes) * 2))
    end
    @inbounds for i in 1:n
        cb.bytes[i] = codeunit(s, i)
    end
    cb.len = Int32(n)
    cb.cursor = _utf8_snap_boundary(cb.bytes, cb.len, Int32(clamp(Int(cb.cursor), 0, n)))
    cb.sel_anchor = Int32(-1)
    cb.desired_col = Int32(0)
    edit_history_clear!(cb.history)
    code_buffer_rebuild_lines!(cb)
    cb.scroll_y = old_scroll
    return nothing
end

"""
    code_buffer_string(cb::CodeBuffer) -> String

Return the full contents of `cb` as a `String`.
"""
function code_buffer_string(cb::CodeBuffer)::String
    n = Int(cb.len)
    n <= 0 && return ""
    out = Vector{UInt8}(undef, n)
    @inbounds for i in 1:n
        out[i] = cb.bytes[i]
    end
    return String(out)
end

function _code_line_end(cb::CodeBuffer, line::Int)::Int
    lc = Int(cb.line_count)
    line < lc && return Int(@inbounds cb.line_starts[line + 1]) - 2
    return Int(cb.len)
end

"""
    code_buffer_line_col(cb::CodeBuffer) -> Tuple{Int32, Int32}

Return the 1-based `(line, column)` position of `cb.cursor` (`0 B` allocation).
"""
function code_buffer_line_col(cb::CodeBuffer)::Tuple{Int32, Int32}
    pos = Int(cb.cursor) + 1
    lc = Int(cb.line_count)
    ln = 1
    @inbounds for i in 1:lc
        s = Int(cb.line_starts[i])
        if s <= pos
            ln = i
        else
            break
        end
    end
    ls = Int(@inbounds cb.line_starts[ln])
    cur_end = min(Int(cb.cursor), Int(cb.len))
    col = 1
    @inbounds for j in ls:cur_end
        (cb.bytes[j] & 0xc0) != 0x80 && (col += 1)
    end
    return (Int32(ln), Int32(col))
end

function _code_delete_selection!(cb::CodeBuffer; record::Bool = true)::Bool
    cb.sel_anchor < Int32(0) && return false
    cb.sel_anchor == cb.cursor && (cb.sel_anchor = Int32(-1); return false)
    s0 = Int(min(cb.sel_anchor, cb.cursor))
    s1 = Int(max(cb.sel_anchor, cb.cursor))
    del = s1 - s0
    cb_cur = cb.cursor
    record && edit_history_record!(cb.history, 0x02, Int32(s0), cb.bytes, s0, del, cb_cur, Int32(s0))
    n = Int(cb.len)
    @inbounds for i in (s1 + 1):n
        cb.bytes[i - del] = cb.bytes[i]
    end
    cb.len = Int32(n - del)
    cb.cursor = Int32(s0)
    cb.sel_anchor = Int32(-1)
    code_buffer_rebuild_lines!(cb)
    return true
end

function _code_insert_bytes!(cb::CodeBuffer, src::Vector{UInt8}, cnt::Int; record::Bool = true)::Bool
    cnt <= 0 && return false
    _code_delete_selection!(cb; record = record)
    cb_cur = cb.cursor
    n = Int(cb.len)
    need = n + cnt
    if need > length(cb.bytes)
        resize!(cb.bytes, max(need, length(cb.bytes) * 2))
    end
    cur = Int(cb.cursor)
    @inbounds for i in n:-1:(cur + 1)
        cb.bytes[i + cnt] = cb.bytes[i]
    end
    @inbounds for i in 1:cnt
        cb.bytes[cur + i] = src[i]
    end
    cb.len = Int32(need)
    cb.cursor = Int32(cur + cnt)
    code_buffer_rebuild_lines!(cb)
    record && edit_history_record!(cb.history, 0x01, Int32(cur), src, 0, cnt, cb_cur, cb.cursor)
    return true
end

const _CODE_BYTE_SCRATCH = UInt8[0x00]

function _code_insert_byte!(cb::CodeBuffer, b::UInt8)::Bool
    @inbounds _CODE_BYTE_SCRATCH[1] = b
    return _code_insert_bytes!(cb, _CODE_BYTE_SCRATCH, 1; record = true)
end

@inline function _code_update_sel_anchor!(cb::CodeBuffer, shift::Bool)::Nothing
    if shift && cb.sel_anchor < Int32(0)
        cb.sel_anchor = cb.cursor
    elseif !shift
        cb.sel_anchor = Int32(-1)
    end
    return nothing
end

function _code_move_vertical!(cb::CodeBuffer, delta::Int, shift::Bool)::Nothing
    _code_update_sel_anchor!(cb, shift)
    ln, col = code_buffer_line_col(cb)
    target_ln = clamp(Int(ln) + delta, 1, Int(cb.line_count))
    ls = Int(@inbounds cb.line_starts[target_ln])
    le = _code_line_end(cb, target_ln)
    use_col = cb.desired_col > Int32(0) ? Int(cb.desired_col) : Int(col)
    cb.desired_col = Int32(use_col)
    p = Int32(ls - 1)
    le32 = Int32(le)
    steps = use_col - 1
    while steps > 0 && p < le32
        p = _utf8_next_boundary(cb.bytes, le32, p)
        steps -= 1
    end
    cb.cursor = clamp(p, Int32(0), cb.len)
    return nothing
end

function _code_handle_nav!(cb::CodeBuffer, k::Int32, shift::Bool)::Bool
    if k == KEY_LEFT || k == KEY_RIGHT
        _code_update_sel_anchor!(cb, shift)
        if k == KEY_LEFT
            cb.cursor = _utf8_prev_boundary(cb.bytes, cb.cursor)
        else
            cb.cursor = _utf8_next_boundary(cb.bytes, cb.len, cb.cursor)
        end
        cb.desired_col = Int32(0)
        return true
    elseif k == KEY_UP || k == KEY_DOWN
        _code_move_vertical!(cb, k == KEY_UP ? -1 : 1, shift)
        return true
    elseif k == KEY_HOME || k == KEY_END
        _code_update_sel_anchor!(cb, shift)
        ln, _ = code_buffer_line_col(cb)
        cb.cursor = k == KEY_HOME ? Int32(Int(@inbounds cb.line_starts[ln]) - 1) : Int32(_code_line_end(cb, Int(ln)))
        cb.desired_col = Int32(0)
        return true
    end
    return false
end

function _code_delete_range!(cb::CodeBuffer, s0::Int32, s1::Int32, cb_cur::Int32, ca_cur::Int32)::Bool
    del = Int(s1 - s0)
    del <= 0 && return false
    edit_history_record!(cb.history, 0x02, s0, cb.bytes, Int(s0), del, cb_cur, ca_cur)
    n = Int(cb.len)
    @inbounds for i in (Int(s1) + 1):n
        cb.bytes[i - del] = cb.bytes[i]
    end
    cb.len = Int32(n - del)
    cb.cursor = ca_cur
    code_buffer_rebuild_lines!(cb)
    return true
end

function _code_delete_word!(cb::CodeBuffer, forward::Bool)::Bool
    _code_delete_selection!(cb) && return true
    cur = cb.cursor
    if !forward && cur > Int32(0)
        tgt = _word_prev_boundary(cb.bytes, cur)
        return _code_delete_range!(cb, tgt, cur, cur, tgt)
    elseif forward && cur < cb.len
        tgt = _word_next_boundary(cb.bytes, cb.len, cur)
        return _code_delete_range!(cb, cur, tgt, cur, cur)
    end
    return false
end

function _code_copy_or_cut!(cb::CodeBuffer, input::InputState, k::Int32, read_only::Bool)::Bool
    if cb.sel_anchor >= Int32(0) && cb.sel_anchor != cb.cursor
        s0 = Int(min(cb.sel_anchor, cb.cursor))
        s1 = Int(max(cb.sel_anchor, cb.cursor))
        cnt = s1 - s0
        if cnt > length(input.clipboard_buf)
            resize!(input.clipboard_buf, max(cnt, length(input.clipboard_buf) * 2))
        end
        @inbounds for i in 1:cnt
            input.clipboard_buf[i] = cb.bytes[s0 + i]
        end
        input.clipboard_len = Int32(cnt)
        input.clipboard_dirty = true
        (!read_only && k == KEY_X) && return _code_delete_selection!(cb)
    end
    return false
end

function _code_handle_clipboard!(cb::CodeBuffer, input::InputState, k::Int32; read_only::Bool = false)::Tuple{Bool, Bool}
    shift = (input.key_mod & MOD_SHIFT) != UInt16(0)
    if k == KEY_A
        cb.sel_anchor = Int32(0)
        cb.cursor = cb.len
        return (false, true)
    elseif k == KEY_C || k == KEY_X
        return (_code_copy_or_cut!(cb, input, k, read_only), true)
    elseif k == KEY_V
        read_only && return (false, true)
        cnt = Int(input.clipboard_len)
        return (cnt > 0 ? _code_insert_bytes!(cb, input.clipboard_buf, cnt) : false, true)
    elseif k == KEY_Z || k == KEY_Y
        read_only && return (false, true)
        ok = (k == KEY_Z && !shift) ? code_buffer_undo!(cb) : code_buffer_redo!(cb)
        return (ok, true)
    elseif k == KEY_F || k == KEY_H
        cb.find_open = true
        cb.replace_open = (k == KEY_H) && !read_only
        cb.find_focus = UInt8(1)
        return (false, true)
    elseif k == KEY_LEFT || k == KEY_RIGHT
        _code_update_sel_anchor!(cb, shift)
        cb.cursor = k == KEY_LEFT ? _word_prev_boundary(cb.bytes, cb.cursor) : _word_next_boundary(cb.bytes, cb.len, cb.cursor)
        cb.desired_col = Int32(0)
        return (false, true)
    elseif k == KEY_BACKSPACE || k == KEY_DELETE
        read_only && return (false, true)
        return (_code_delete_word!(cb, k == KEY_DELETE), true)
    end
    return (false, false)
end

"""
    code_buffer_undo!(cb::CodeBuffer) -> Bool

Undo the most recent edit in `cb` using its preallocated [`EditHistory`](@ref) (`0 B` allocation).
"""
function code_buffer_undo!(cb::CodeBuffer)::Bool
    edit_history_can_undo(cb.history) || return false
    h = cb.history
    while h.cursor > Int32(0)
        op = @inbounds h.ops[h.cursor]
        h.cursor -= Int32(1)
        cb.len = _raw_buf_apply!(cb.bytes, cb.len, (op.kind & EDIT_OP_MASK) == EDIT_OP_DELETE, op.pos, h.slab, op.slab_off, op.len)
        cb.cursor = clamp(op.cursor_before, Int32(0), cb.len)
        (op.kind & EDIT_OP_CONT) == 0x00 && break
    end
    cb.sel_anchor = Int32(-1)
    code_buffer_rebuild_lines!(cb)
    return true
end

"""
    code_buffer_redo!(cb::CodeBuffer) -> Bool

Redo the next undone edit in `cb` using its preallocated [`EditHistory`](@ref) (`0 B` allocation).
"""
function code_buffer_redo!(cb::CodeBuffer)::Bool
    edit_history_can_redo(cb.history) || return false
    h = cb.history
    while h.cursor < h.count
        h.cursor += Int32(1)
        op = @inbounds h.ops[h.cursor]
        cb.len = _raw_buf_apply!(cb.bytes, cb.len, (op.kind & EDIT_OP_MASK) == EDIT_OP_INSERT, op.pos, h.slab, op.slab_off, op.len)
        cb.cursor = clamp(op.cursor_after, Int32(0), cb.len)
        (h.cursor < h.count && ((@inbounds h.ops[h.cursor + 1].kind) & EDIT_OP_CONT) != 0x00) || break
    end
    cb.sel_anchor = Int32(-1)
    code_buffer_rebuild_lines!(cb)
    return true
end

@inline function _ascii_lower_byte(b::UInt8)::UInt8
    return (b >= UInt8('A') && b <= UInt8('Z')) ? (b + UInt8(32)) : b
end

"""
    code_buffer_find_next!(cb::CodeBuffer, needle::String; wrap = true, case_sensitive = true) -> Bool

Search `cb` forward from `cb.cursor` for `needle` without allocating (`0 B`), selecting the match if found.
"""
function code_buffer_find_next!(cb::CodeBuffer, needle::String;
                                wrap::Bool = true, case_sensitive::Bool = true)::Bool
    nlen = ncodeunits(needle)
    blen = Int(cb.len)
    (nlen <= 0 || nlen > blen) && return false
    start0 = Int(cb.cursor) + 1
    max_s = blen - nlen + 1
    @inbounds for pass in 1:(wrap ? 2 : 1)
        lo = pass == 1 ? min(start0, max_s + 1) : 1
        hi = pass == 1 ? max_s : min(start0 - 1, max_s)
        for p in lo:hi
            matched = true
            for j in 1:nlen
                b1 = cb.bytes[p + j - 1]
                b2 = codeunit(needle, j)
                if case_sensitive ? (b1 != b2) : (_ascii_lower_byte(b1) != _ascii_lower_byte(b2))
                    matched = false
                    break
                end
            end
            if matched
                cb.sel_anchor = Int32(p - 1)
                cb.cursor = Int32(p - 1 + nlen)
                return true
            end
        end
    end
    return false
end

function _code_find_next_bytes!(cb::CodeBuffer, nbytes::Vector{UInt8}, nlen::Int;
                                wrap::Bool = true, case_sensitive::Bool = true,
                                from_pos::Int = Int(cb.cursor) + 1)::Int
    blen = Int(cb.len)
    (nlen <= 0 || nlen > blen) && return 0
    max_s = blen - nlen + 1
    @inbounds for pass in 1:(wrap ? 2 : 1)
        lo = pass == 1 ? min(from_pos, max_s + 1) : 1
        hi = pass == 1 ? max_s : min(from_pos - 1, max_s)
        for p in lo:hi
            matched = true
            for j in 1:nlen
                b1 = cb.bytes[p + j - 1]
                b2 = nbytes[j]
                if case_sensitive ? (b1 != b2) : (_ascii_lower_byte(b1) != _ascii_lower_byte(b2))
                    matched = false
                    break
                end
            end
            if matched
                cb.sel_anchor = Int32(p - 1)
                cb.cursor = Int32(p - 1 + nlen)
                return p
            end
        end
    end
    return 0
end

@inline function _code_match_at(bytes::Vector{UInt8}, pos::Int, nbytes::Vector{UInt8}, nlen::Int, case_sensitive::Bool)::Bool
    @inbounds for j in 1:nlen
        b1 = bytes[pos + j - 1]
        b2 = nbytes[j]
        if case_sensitive ? (b1 != b2) : (_ascii_lower_byte(b1) != _ascii_lower_byte(b2))
            return false
        end
    end
    return true
end

@inline function _code_grown_cap(cur::Int, new_len::Int; max_len::Int = Int(typemax(Int32)))::Int
    target = cur <= div(max_len, 2) ? max(new_len, cur * 2) : new_len
    return min(target, max_len)
end

@inline function _code_grow_bytes!(bytes::Vector{UInt8}, new_len::Int)::Nothing
    cur = length(bytes)
    if new_len > cur
        resize!(bytes, _code_grown_cap(cur, new_len))
    end
    return nothing
end

@inline function _code_replace_len_fits(blen::Int, old_len::Int, rep_len::Int, cnt::Int = 1;
                                        max_len::Int = Int(typemax(Int32)))::Bool
    if rep_len <= old_len
        return blen - cnt * (old_len - rep_len) <= max_len
    end
    blen > max_len && return false
    return (rep_len - old_len) <= div(max_len - blen, cnt)
end

@inline function _code_prepare_replace_history!(h::EditHistory, need_ops::Int, a::Int, b::Int)::Bool
    if a > Int(typemax(Int32)) - b
        edit_history_clear!(h)
        return false
    end
    return _history_ensure_group_space!(h, need_ops, a + b)
end

function _code_count_matches(bytes::Vector{UInt8}, blen::Int, nbytes::Vector{UInt8}, nlen::Int,
                             case_sensitive::Bool)::Tuple{Int, Int, Int}
    max_s = blen - nlen + 1
    cnt = 0
    first_p = 0
    last_end = 0
    p = 1
    @inbounds while p <= max_s
        if _code_match_at(bytes, p, nbytes, nlen, case_sensitive)
            cnt += 1
            first_p == 0 && (first_p = p)
            last_end = p + nlen - 1
            p += nlen
        else
            p += 1
        end
    end
    return (cnt, first_p, last_end)
end

function _code_rewrite_span!(bytes::Vector{UInt8}, write_i::Int, read_p::Int, read_end::Int,
                             nbytes::Vector{UInt8}, nlen::Int, rbytes::Vector{UInt8}, rlen::Int,
                             case_sensitive::Bool)::Nothing
    read_max_s = read_end - nlen + 1
    w = write_i
    p = read_p
    @inbounds while p <= read_end
        if p <= read_max_s && _code_match_at(bytes, p, nbytes, nlen, case_sensitive)
            for j in 1:rlen
                bytes[w] = rbytes[j]
                w += 1
            end
            p += nlen
        else
            bytes[w] = bytes[p]
            w += 1
            p += 1
        end
    end
    return nothing
end

function _code_splice_bytes!(cb::CodeBuffer, s0::Int, old_len::Int, rep::Vector{UInt8}, rep_len::Int;
                             max_len::Int = Int(typemax(Int32)))::Bool
    n = Int(cb.len)
    (s0 < 0 || old_len < 0 || rep_len < 0 || s0 > n || old_len > n - s0) && return false
    _code_replace_len_fits(n, old_len, rep_len, 1; max_len = max_len) || return false
    delta = rep_len - old_len
    new_len = n + delta
    _code_grow_bytes!(cb.bytes, new_len)
    tail_start = s0 + old_len + 1
    if delta > 0
        @inbounds for i in n:-1:tail_start
            cb.bytes[i + delta] = cb.bytes[i]
        end
    elseif delta < 0
        @inbounds for i in tail_start:n
            cb.bytes[i + delta] = cb.bytes[i]
        end
    end
    @inbounds for i in 1:rep_len
        cb.bytes[s0 + i] = rep[i]
    end
    cb.len = Int32(new_len)
    cb.cursor = Int32(s0 + rep_len)
    cb.sel_anchor = Int32(-1)
    code_buffer_rebuild_lines!(cb)
    return true
end

function _code_replace_next_bytes!(cb::CodeBuffer, nbytes::Vector{UInt8}, nlen::Int,
                                   rbytes::Vector{UInt8}, rlen::Int;
                                   case_sensitive::Bool = true,
                                   max_len::Int = Int(typemax(Int32)))::Bool
    (nlen <= 0 || rlen < 0) && return false
    blen = Int(cb.len)
    nlen > blen && return false
    _code_replace_len_fits(blen, nlen, rlen, 1; max_len = max_len) || return false
    orig_cursor = cb.cursor
    start = cb.sel_anchor >= Int32(0) ? (Int(min(cb.sel_anchor, cb.cursor)) + 1) : (Int(cb.cursor) + 1)
    p = _code_find_next_bytes!(cb, nbytes, nlen; wrap = true, case_sensitive = case_sensitive, from_pos = start)
    p == 0 && return false
    s0 = p - 1
    new_len = blen - nlen + rlen
    _code_grow_bytes!(cb.bytes, new_len)
    if _code_prepare_replace_history!(cb.history, rlen > 0 ? 2 : 1, nlen, rlen)
        edit_history_record!(cb.history, EDIT_OP_DELETE, Int32(s0), cb.bytes, s0, nlen, orig_cursor, Int32(s0))
        if rlen > 0
            edit_history_record!(cb.history, EDIT_OP_INSERT | EDIT_OP_CONT, Int32(s0), rbytes, 0, rlen, Int32(s0), Int32(s0 + rlen))
        end
    end
    return _code_splice_bytes!(cb, s0, nlen, rbytes, rlen; max_len = max_len)
end

function _code_replace_all_bytes!(cb::CodeBuffer, nbytes::Vector{UInt8}, nlen::Int,
                                  rbytes::Vector{UInt8}, rlen::Int;
                                  case_sensitive::Bool = true,
                                  max_len::Int = Int(typemax(Int32)))::Int
    (nlen <= 0 || rlen < 0) && return 0
    blen = Int(cb.len)
    nlen > blen && return 0
    cnt, first_p, last_end = _code_count_matches(cb.bytes, blen, nbytes, nlen, case_sensitive)
    cnt == 0 && return 0
    _code_replace_len_fits(blen, nlen, rlen, cnt; max_len = max_len) || return 0

    span_start = first_p - 1
    old_span_len = last_end - first_p + 1
    delta = cnt * (rlen - nlen)
    new_span_len = old_span_len + delta
    new_len = blen + delta

    delta > 0 && _code_grow_bytes!(cb.bytes, new_len)

    orig_cursor = cb.cursor
    record_hist = _code_prepare_replace_history!(cb.history, new_span_len > 0 ? 2 : 1, old_span_len, new_span_len)
    if record_hist
        edit_history_record!(cb.history, EDIT_OP_DELETE, Int32(span_start), cb.bytes, span_start, old_span_len, orig_cursor, Int32(span_start))
    end

    if delta > 0
        @inbounds for i in blen:-1:first_p
            cb.bytes[i + delta] = cb.bytes[i]
        end
        _code_rewrite_span!(cb.bytes, first_p, first_p + delta, last_end + delta, nbytes, nlen, rbytes, rlen, case_sensitive)
    else
        _code_rewrite_span!(cb.bytes, first_p, first_p, last_end, nbytes, nlen, rbytes, rlen, case_sensitive)
        if delta < 0
            @inbounds for i in (last_end + 1):blen
                cb.bytes[i + delta] = cb.bytes[i]
            end
        end
    end

    cb.len = Int32(new_len)
    cb.cursor = Int32(span_start + new_span_len)
    cb.sel_anchor = Int32(-1)
    if record_hist && new_span_len > 0
        edit_history_record!(cb.history, EDIT_OP_INSERT | EDIT_OP_CONT, Int32(span_start), cb.bytes, span_start, new_span_len, Int32(span_start), Int32(span_start + new_span_len))
    end
    code_buffer_rebuild_lines!(cb)
    return cnt
end

function _str_to_bytes(s::String)::Vector{UInt8}
    n = ncodeunits(s)
    buf = Vector{UInt8}(undef, n)
    @inbounds for i in 1:n
        buf[i] = codeunit(s, i)
    end
    return buf
end

"""
    code_buffer_replace_next!(cb::CodeBuffer, needle::String, replacement::String; case_sensitive = true) -> Bool

Find the next occurrence of `needle` (or current selection match) and replace it in-place with
`replacement`, guarding against `typemax(Int32)` overflow and recording in [`EditHistory`](@ref).
"""
function code_buffer_replace_next!(cb::CodeBuffer, needle::String, replacement::String;
                                   case_sensitive::Bool = true)::Bool
    isempty(needle) && return false
    nb = _str_to_bytes(needle)
    rb = _str_to_bytes(replacement)
    return _code_replace_next_bytes!(cb, nb, length(nb), rb, length(rb); case_sensitive = case_sensitive)
end

"""
    code_buffer_replace_all!(cb::CodeBuffer, needle::String, replacement::String; case_sensitive = true) -> Int

Replace every occurrence of `needle` in `cb` in-place with `replacement`, guarding against
`typemax(Int32)` overflow and returning the replacement count.
"""
function code_buffer_replace_all!(cb::CodeBuffer, needle::String, replacement::String;
                                  case_sensitive::Bool = true)::Int
    isempty(needle) && return 0
    nb = _str_to_bytes(needle)
    rb = _str_to_bytes(replacement)
    return _code_replace_all_bytes!(cb, nb, length(nb), rb, length(rb); case_sensitive = case_sensitive)
end

function _code_delete_char!(cb::CodeBuffer, forward::Bool)::Bool
    _code_delete_selection!(cb) && return true
    n = Int(cb.len)
    cur = cb.cursor
    if !forward && cur > Int32(0)
        prev_c = _utf8_prev_boundary(cb.bytes, cur)
        del = Int(cur - prev_c)
        edit_history_record!(cb.history, 0x02, prev_c, cb.bytes, Int(prev_c), del, cur, prev_c)
        @inbounds for i in (Int(cur) + 1):n
            cb.bytes[i - del] = cb.bytes[i]
        end
        cb.len = Int32(n - del)
        cb.cursor = prev_c
        code_buffer_rebuild_lines!(cb)
        return true
    elseif forward && cur < cb.len
        next_c = _utf8_next_boundary(cb.bytes, cb.len, cur)
        del = Int(next_c - cur)
        edit_history_record!(cb.history, 0x02, cur, cb.bytes, Int(cur), del, cur, cur)
        @inbounds for i in (Int(next_c) + 1):n
            cb.bytes[i - del] = cb.bytes[i]
        end
        cb.len = Int32(n - del)
        code_buffer_rebuild_lines!(cb)
        return true
    end
    return false
end

"""
    code_buffer_handle_input!(cb::CodeBuffer, input::InputState, focused::Bool) -> Bool

Apply keyboard navigation, selection, clipboard shortcuts, and UTF-8 text edits to `cb`
when `focused` is `true`, returning `true` if modified (`0 B` steady-state allocation).
"""
function code_buffer_handle_input!(cb::CodeBuffer, input::InputState, focused::Bool;
                                   read_only::Bool = false)::Bool
    focused || return false
    changed = false
    if !read_only && input.text_len > Int32(0)
        changed = _code_insert_bytes!(cb, input.text_buf, Int(input.text_len))
        cb.desired_col = Int32(0)
    end
    k = input.last_key
    k == Int32(0) && return changed
    ctrl = (input.key_mod & MOD_CTRL) != UInt16(0)
    shift = (input.key_mod & MOD_SHIFT) != UInt16(0)
    if ctrl
        c2, handled = _code_handle_clipboard!(cb, input, k; read_only = read_only)
        handled && return changed || c2
    end
    _code_handle_nav!(cb, k, shift) && return changed
    read_only && return changed
    if k == KEY_RETURN
        return _code_insert_byte!(cb, UInt8('\n')) || changed
    elseif k == KEY_TAB
        for _ in 1:4
            changed = _code_insert_byte!(cb, UInt8(' ')) || changed
        end
        return changed
    elseif k == KEY_BACKSPACE || k == KEY_DELETE
        return _code_delete_char!(cb, k == KEY_DELETE) || changed
    end
    return changed
end

# ---------------------------------------------------------------------------
# Syntax-Tinted Line Emitters (0 B/frame)
# ---------------------------------------------------------------------------

@inline _is_ident_byte(b::UInt8)::Bool =
    (b >= UInt8('a') && b <= UInt8('z')) || (b >= UInt8('A') && b <= UInt8('Z')) ||
    (b >= UInt8('0') && b <= UInt8('9')) || b == UInt8('_')

function _match_kw(bytes::Vector{UInt8}, i0::Int, i1::Int, kw::String)::Bool
    len = i1 - i0 + 1
    len != ncodeunits(kw) && return false
    @inbounds for k in 1:len
        bytes[i0 + k - 1] != codeunit(kw, k) && return false
    end
    return true
end

function _is_julia_keyword(bytes::Vector{UInt8}, i0::Int, i1::Int)::Bool
    return _match_kw(bytes, i0, i1, "function") || _match_kw(bytes, i0, i1, "end") ||
           _match_kw(bytes, i0, i1, "struct") || _match_kw(bytes, i0, i1, "mutable") ||
           _match_kw(bytes, i0, i1, "if") || _match_kw(bytes, i0, i1, "elseif") ||
           _match_kw(bytes, i0, i1, "else") || _match_kw(bytes, i0, i1, "for") ||
           _match_kw(bytes, i0, i1, "while") || _match_kw(bytes, i0, i1, "return") ||
           _match_kw(bytes, i0, i1, "const") || _match_kw(bytes, i0, i1, "using") ||
           _match_kw(bytes, i0, i1, "true") || _match_kw(bytes, i0, i1, "false")
end

function _emit_code_line_julia!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                                bytes::Vector{UInt8}, i0::Int, i1::Int, fs::Float32, theme::Theme)::Nothing
    cx = x
    i = i0
    @inbounds while i <= i1
        b = bytes[i]
        if b == UInt8('#')
            draw_sdf_bytes_range!(list, atlas, cx, y, bytes, i, i1, fs, theme.text_muted; mono = true)
            return nothing
        elseif b == UInt8('"')
            j = i + 1
            while j <= i1
                bytes[j] == UInt8('\\') && (j += 2; continue)
                bytes[j] == UInt8('"') && (j += 1; break)
                j += 1
            end
            cx = draw_sdf_bytes_range!(list, atlas, cx, y, bytes, i, min(j - 1, i1), fs, theme.success; mono = true)
            i = j
        elseif b >= UInt8('0') && b <= UInt8('9')
            j = i + 1
            while j <= i1 && (_is_ident_byte(bytes[j]) || bytes[j] == UInt8('.'))
                j += 1
            end
            cx = draw_sdf_bytes_range!(list, atlas, cx, y, bytes, i, j - 1, fs, theme.warning; mono = true)
            i = j
        elseif _is_ident_byte(b)
            j = i + 1
            while j <= i1 && _is_ident_byte(bytes[j])
                j += 1
            end
            col = _is_julia_keyword(bytes, i, j - 1) ? theme.accent_hover : theme.text
            cx = draw_sdf_bytes_range!(list, atlas, cx, y, bytes, i, j - 1, fs, col; mono = true)
            i = j
        else
            j = i + 1
            while j <= i1 && !_is_ident_byte(bytes[j]) && bytes[j] != UInt8('#') && bytes[j] != UInt8('"')
                j += 1
            end
            cx = draw_sdf_bytes_range!(list, atlas, cx, y, bytes, i, j - 1, fs, theme.text_muted; mono = true)
            i = j
        end
    end
    return nothing
end

function _emit_code_line_ini!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                              bytes::Vector{UInt8}, i0::Int, i1::Int, fs::Float32, theme::Theme)::Nothing
    i0 > i1 && return nothing
    b0 = @inbounds bytes[i0]
    if b0 == UInt8('#') || b0 == UInt8(';')
        draw_sdf_bytes_range!(list, atlas, x, y, bytes, i0, i1, fs, theme.text_muted; mono = true)
    elseif b0 == UInt8('[')
        draw_sdf_bytes_range!(list, atlas, x, y, bytes, i0, i1, fs, theme.accent_hover; mono = true)
    else
        eq = 0
        @inbounds for i in i0:i1
            if bytes[i] == UInt8('=')
                eq = i; break
            end
        end
        if eq > 0
            cx = draw_sdf_bytes_range!(list, atlas, x, y, bytes, i0, eq - 1, fs, theme.warning; mono = true)
            cx = draw_sdf_bytes_range!(list, atlas, cx, y, bytes, eq, eq, fs, theme.text_muted; mono = true)
            draw_sdf_bytes_range!(list, atlas, cx, y, bytes, eq + 1, i1, fs, theme.success; mono = true)
        else
            draw_sdf_bytes_range!(list, atlas, x, y, bytes, i0, i1, fs, theme.text; mono = true)
        end
    end
    return nothing
end

function _emit_code_editor!(list::DrawList, buf::LayoutBuffer, n::LayoutNode,
                            req::CodeEditorRenderReq, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    (r.w <= 20.0f0 || r.h <= 20.0f0) && return nothing
    cb = req.cb
    foc = (n.flags & NODE_FLAG_FOCUSED) != 0x00
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_sm), Fill(theme.surface_alt))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_sm), Stroke(foc ? theme.border_focus : theme.border, foc ? 1.5f0 : 1.0f0))

    fs = n.font_size
    line_h = fs * 1.35f0
    gutter_w = req.show_line_numbers ? 42.0f0 : 8.0f0
    if req.show_line_numbers
        draw!(list, Rect(r.x + 1.0f0, r.y + 1.0f0, gutter_w - 2.0f0, max(r.h - 2.0f0, 0.0f0)),
              Fill(with_alpha(theme.surface, 0xa0)))
        draw!(list, Line(r.x + gutter_w, r.y + 2.0f0, r.x + gutter_w, r.y + r.h - 2.0f0), Stroke(theme.border, 1.0f0))
    end

    _push_clip!(list, buf, Rect(r.x + 2.0f0, r.y + 2.0f0, max(r.w - 4.0f0, 0.0f0), max(r.h - 4.0f0, 0.0f0)))
    lc = Int(cb.line_count)
    cur_ln, _ = code_buffer_line_col(cb)
    first_vis = max(1, unsafe_trunc(Int, floor(cb.scroll_y / line_h)) + 1)
    last_vis = min(lc, unsafe_trunc(Int, ceil((cb.scroll_y + r.h) / line_h)) + 1)
    text_x = r.x + gutter_w + 8.0f0

    has_sel = foc && cb.sel_anchor >= Int32(0) && cb.sel_anchor != cb.cursor
    sel_lo = has_sel ? Int(min(cb.sel_anchor, cb.cursor)) : 0
    sel_hi = has_sel ? Int(max(cb.sel_anchor, cb.cursor)) : 0

    for ln in first_vis:last_vis
        ly = r.y + 6.0f0 + Float32(ln - 1) * line_h - cb.scroll_y
        if foc && Int32(ln) == cur_ln
            draw!(list, Rect(r.x + gutter_w + 1.0f0, ly - 1.0f0, max(r.w - gutter_w - 4.0f0, 0.0f0), line_h),
                  Fill(with_alpha(theme.accent, 0x22)))
        end
        req.show_line_numbers && draw_sdf_int!(list, atlas, r.x + 8.0f0, ly, Int32(ln), fs - 1.0f0, theme.text_muted)
        i0 = Int(@inbounds cb.line_starts[ln])
        i1 = _code_line_end(cb, ln)
        if has_sel && sel_hi >= i0 && sel_lo <= i1
            a = max(sel_lo, i0 - 1)
            b = min(sel_hi, i1)
            x0 = text_x + measure_bytes_range_width(atlas, cb.bytes, i0, a, fs; mono = true)
            x1 = text_x + measure_bytes_range_width(atlas, cb.bytes, i0, b, fs; mono = true)
            draw!(list, Rect(x0, ly - 1.0f0, max(x1 - x0, 4.0f0), line_h), Fill(with_alpha(theme.accent, 0x70)))
        end
        if i0 <= i1
            if req.syntax == SYNTAX_JULIA
                _emit_code_line_julia!(list, atlas, text_x, ly, cb.bytes, i0, i1, fs, theme)
            elseif req.syntax == SYNTAX_INI
                _emit_code_line_ini!(list, atlas, text_x, ly, cb.bytes, i0, i1, fs, theme)
            else
                draw_sdf_bytes_range!(list, atlas, text_x, ly, cb.bytes, i0, i1, fs, theme.text; mono = true)
            end
        end
        if foc && Int32(ln) == cur_ln && mod(cb.blink_t, 1.0f0) < 0.55f0
            cur_end = Int(cb.cursor)
            cx = text_x + measure_bytes_range_width(atlas, cb.bytes, i0, cur_end, fs; mono = true)
            draw!(list, Rect(cx, ly, 2.0f0, line_h - 2.0f0), Fill(theme.border_focus))
        end
    end
    _pop_clip!(list, buf)
    return nothing
end

function _code_cursor_from_pos(cb::CodeBuffer, atlas::SDFFontAtlas, r::Rect, font_size::Float32,
                               show_ln::Bool, mp::Vec2)::Tuple{Int32, Int}
    r.h <= 0.0f0 && return (cb.cursor, 1)
    line_h = font_size * 1.35f0
    ln = clamp(unsafe_trunc(Int, floor((mp.y - r.y - 6.0f0 + cb.scroll_y) / line_h)) + 1, 1, Int(cb.line_count))
    i0 = Int(@inbounds cb.line_starts[ln])
    i1 = _code_line_end(cb, ln)
    gutter_w = show_ln ? 42.0f0 : 8.0f0
    rel_x = max(mp.x - (r.x + gutter_w + 8.0f0), 0.0f0)
    best_pos = i0 - 1
    k = i0
    while k <= i1
        nk = Int(_utf8_next_boundary(cb.bytes, Int32(i1), Int32(k - 1)))
        w = measure_bytes_range_width(atlas, cb.bytes, i0, nk, font_size; mono = true)
        w <= rel_x + 4.0f0 && (best_pos = nk)
        k = nk + 1
    end
    return (Int32(clamp(best_pos, 0, Int(cb.len))), ln)
end

function _code_context_menu_items!(ui::UIContext, cb::CodeBuffer, read_only::Bool)::Bool
    changed = false
    has_sel = cb.sel_anchor >= Int32(0) && cb.sel_anchor != cb.cursor
    if has_sel && !read_only && ui_menu_item!(ui, widget_id("ce_cut"), "Cut"; shortcut = "Ctrl+X")
        _, changed = _code_handle_clipboard!(cb, ui.input, KEY_X)
    end
    if has_sel && ui_menu_item!(ui, widget_id("ce_copy"), "Copy"; shortcut = "Ctrl+C")
        _code_handle_clipboard!(cb, ui.input, KEY_C)
    end
    if !read_only && ui.input.clipboard_len > Int32(0) && ui_menu_item!(ui, widget_id("ce_paste"), "Paste"; shortcut = "Ctrl+V")
        changed = _code_insert_bytes!(cb, ui.input.clipboard_buf, Int(ui.input.clipboard_len))
    end
    if ui_menu_item!(ui, widget_id("ce_selall"), "Select All"; shortcut = "Ctrl+A")
        cb.sel_anchor = Int32(0)
        cb.cursor = cb.len
    end
    return changed
end

function _code_context_menu!(ui::UIContext, id::WidgetID, target_id::WidgetID, cb::CodeBuffer, read_only::Bool)::Bool
    ui.disabled_depth > Int32(0) && return false
    changed = false
    if begin_context_menu!(ui, widget_id("ce_ctx", id), target_id)
        changed = _code_context_menu_items!(ui, cb, read_only)
        end_context_menu!(ui)
    end
    return changed
end

function _code_find_replace_bar!(ui::UIContext, sid::WidgetID, cb::CodeBuffer, read_only::Bool)::Bool
    changed = false
    if !read_only && _keys_allowed(ui) && (ui.input.key_mod & MOD_CTRL) != UInt16(0) && ui.input.last_key == KEY_H
        cb.replace_open = true
    end
    push_id!(ui, sid.raw == UInt64(0) ? Int32(911) : unsafe_trunc(Int32, sid.raw & 0x7fffffff))
    begin_hstack!(ui; gap = 6.0f0, padding = Edges(4.0f0), height = 34.0f0)
    find_in_id = widget_id("find_in")
    if cb.find_focus == UInt8(1)
        request_focus!(ui, find_in_id)
        cb.find_focus = UInt8(0)
    end
    ui_text_input!(ui, find_in_id, cb.find_buf; placeholder = "Find...", width = 160.0f0, height = 28.0f0)
    if ui_button!(ui, widget_id("find_next"), "Next"; min_w = 56.0f0, height = 28.0f0)
        _code_find_next_bytes!(cb, cb.find_buf.bytes, Int(cb.find_buf.len); wrap = true, case_sensitive = cb.find_case)
    end
    if ui_button!(ui, widget_id("find_case"), cb.find_case ? "Aa*" : "Aa"; min_w = 40.0f0, height = 28.0f0)
        cb.find_case = !cb.find_case
    end
    if cb.replace_open && !read_only
        ui_text_input!(ui, widget_id("rep_in"), cb.replace_buf; placeholder = "Replace...", width = 140.0f0, height = 28.0f0)
        if ui_button!(ui, widget_id("rep_one"), "Replace"; min_w = 72.0f0, height = 28.0f0)
            changed |= _code_replace_next_bytes!(cb, cb.find_buf.bytes, Int(cb.find_buf.len),
                                                 cb.replace_buf.bytes, Int(cb.replace_buf.len); case_sensitive = cb.find_case)
        end
        if ui_button!(ui, widget_id("rep_all"), "All"; min_w = 44.0f0, height = 28.0f0)
            changed |= _code_replace_all_bytes!(cb, cb.find_buf.bytes, Int(cb.find_buf.len),
                                                cb.replace_buf.bytes, Int(cb.replace_buf.len); case_sensitive = cb.find_case) > 0
        end
    end
    ui_spacer!(ui; weight = 1.0f0)
    if ui_button!(ui, widget_id("find_close"), "Close"; min_w = 58.0f0, height = 28.0f0)
        cb.find_open = false
        cb.replace_open = false
        request_focus!(ui, sid)
    end
    end_container!(ui)
    pop_id!(ui)
    return changed
end

"""
    ui_code_editor!(ui::UIContext, id::WidgetID, cb::CodeBuffer; syntax = SYNTAX_JULIA, width = 0.0f0, height = 260.0f0, weight = 1.0f0, line_numbers = true, readonly = false) -> Bool

Emit a demo virtualized syntax-tinted multi-line code editor widget backed by [`CodeBuffer`](@ref),
with mouse selection, word navigation, right-click context menu, built-in `Ctrl+F`/`Ctrl+H`
Find & Replace, and a fixed `64 KiB` undo slab where oversized edits clear undo history (`0 B/frame`).
"""
function ui_code_editor!(ui::UIContext, id::WidgetID, cb::CodeBuffer;
                         syntax::SyntaxMode = SYNTAX_JULIA,
                         show_line_numbers::Bool = true,
                         read_only::Bool = false,
                         font_size::Float32 = 14.0f0,
                         width::Float32 = 400.0f0, height::Float32 = 260.0f0,
                         weight::Float32 = 1.0f0)::Bool
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    editor_id = cb.find_open ? _scoped_id(ui, widget_id("ce_body", id)) : sid
    prev = widget_rect(ui, editor_id)
    prev.w <= 0.0f0 && (prev = widget_rect(ui, sid))
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = _hit_visible(ui, prev, mp)
    line_h = font_size * 1.35f0
    total_h = Float32(cb.line_count) * line_h + 16.0f0
    max_scroll = max(total_h - prev.h, 0.0f0)

    if hov
        ui.hot_id = sid
        ui_set_cursor!(ui, CURSOR_IBEAM)
        ui.input.wheel_y != 0.0f0 && (cb.scroll_y = clamp(cb.scroll_y - ui.input.wheel_y * line_h * 2.0f0, 0.0f0, max_scroll))
        if ui.input.mouse_clicked
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
            cb.blink_t = 0.0f0
            cpos, ln = _code_cursor_from_pos(cb, ui.atlas, prev, font_size, show_line_numbers, mp)
            if ui.input.mouse_triple_clicked
                cb.sel_anchor = Int32(Int(@inbounds cb.line_starts[ln]) - 1)
                cb.cursor = Int32(_code_line_end(cb, ln))
                cb.dragging_sel = false
            elseif ui.input.mouse_double_clicked
                w0, w1 = _word_bounds_at(cb.bytes, cb.len, cpos)
                cb.sel_anchor = w0
                cb.cursor = w1
                cb.dragging_sel = false
            else
                _code_update_sel_anchor!(cb, (ui.input.key_mod & MOD_SHIFT) != UInt16(0))
                cb.cursor = cpos
                cb.dragging_sel = true
            end
        end
    end
    if !ui.input.mouse_down
        cb.dragging_sel = false
    elseif cb.dragging_sel
        cpos, _ = _code_cursor_from_pos(cb, ui.atlas, prev, font_size, show_line_numbers, mp)
        _code_update_sel_anchor!(cb, true)
        cb.cursor = cpos
    end

    foc = (ui.focus.focused_id == sid) && _keys_allowed(ui)
    foc && (cb.blink_t += ui.dt)
    if cb.find_open && _keys_allowed(ui) && ui.input.last_key == KEY_ESCAPE
        cb.find_open = false
        cb.replace_open = false
        !ui.input.close_requested && (ui.input.quit = false)
        ui.focus.focused_id = sid
    end

    changed = code_buffer_handle_input!(cb, ui.input, foc && !ui.overlays.menu_keys_captured; read_only = read_only)
    ctx_target = cb.find_open ? widget_id("ce_body", id) : id
    changed |= _code_context_menu!(ui, id, ctx_target, cb, read_only)

    if cb.find_open
        begin_vstack!(ui; gap = 2.0f0, width = width, height = height, weight = weight)
        changed |= _code_find_replace_bar!(ui, sid, cb, read_only)
        idx = push_code_req!(ui.layout, CodeEditorRenderReq(cb, syntax, show_line_numbers))
        nflags = (hov ? NODE_FLAG_HOVERED : 0x00) | (foc ? NODE_FLAG_FOCUSED : 0x00)
        push_node!(ui.layout, _make_node(
            NODE_CODE_EDITOR; flags = nflags, id = editor_id, min_w = width, min_h = max(height - 38.0f0, 60.0f0),
            weight = 1.0f0, tb_idx = idx, font_size = font_size
        ))
        end_container!(ui)
    else
        idx = push_code_req!(ui.layout, CodeEditorRenderReq(cb, syntax, show_line_numbers))
        nflags = (hov ? NODE_FLAG_HOVERED : 0x00) | (foc ? NODE_FLAG_FOCUSED : 0x00)
        push_node!(ui.layout, _make_node(
            NODE_CODE_EDITOR; flags = nflags, id = sid, min_w = width, min_h = height,
            weight = weight, tb_idx = idx, font_size = font_size
        ))
    end
    return changed
end

# Multi-line form fields use the editor's UTF-8 storage, history and selection
# without syntax colors, line numbers, indentation or the find toolbar.
function _area_pointer!(ui::UIContext, sid::WidgetID, cb::CodeBuffer, r::Rect,
                        fs::Float32, sx::Float32, mp::Vec2, hov::Bool)::Nothing
    inp = ui.input
    hov && ui_set_cursor!(ui, CURSOR_IBEAM)
    if hov && inp.mouse_clicked
        ui.focus.focused_id = sid
        ui.focus.clicked_any_focusable = true
        cb.dragging_sel = true
        cb.blink_t = 0f0
    elseif !inp.mouse_down || ui.focus.focused_id != sid || !_keys_allowed(ui)
        cb.dragging_sel = false
    end
    cb.dragging_sel || return nothing
    line = clamp(floor(Int, (mp.y - r.y - 6f0 + cb.scroll_y) / (fs * 1.35f0)) + 1, 1, Int(cb.line_count))
    start = Int(cb.line_starts[line])
    stop = Int32(_code_line_end(cb, line))
    pos = Int32(start - 1)
    target = mp.x - r.x - 10f0 + sx
    prev = 0f0
    while pos < stop
        next = _utf8_next_boundary(cb.bytes, stop, pos)
        width = prev + measure_bytes_range_width(ui.atlas, cb.bytes, Int(pos) + 1, Int(next), fs)
        target < (prev + width) * 0.5f0 && break
        pos = next
        prev = width
    end
    _code_update_sel_anchor!(cb, !inp.mouse_clicked || (inp.key_mod & MOD_SHIFT) != 0)
    cb.cursor = pos
    cb.desired_col = Int32(0)
    return nothing
end

function _area_view!(ui::UIContext, n::LayoutNode, cb::CodeBuffer, foc::Bool, line_h::Float32)
    r = n.rect
    ln, _ = code_buffer_line_col(cb)
    y = Float32(ln - 1) * line_h
    max_scroll = max(0f0, cb.line_count * line_h - r.h + 12f0)
    cb.scroll_y = clamp(cb.scroll_y, 0f0, max_scroll)
    if foc && n.value != 0f0
        cb.scroll_y = clamp(cb.scroll_y, max(0f0, y + line_h + 12f0 - r.h), y)
    end
    start = Int(cb.line_starts[ln])
    x = measure_bytes_range_width(ui.atlas, cb.bytes, start, Int(cb.cursor), n.font_size)
    sx = foc ? clamp(n.aux, max(0f0, x - r.w + 22f0), x) : 0f0
    state_update_scroll!(ui.store, n.id, sx, cb.scroll_y, 0f0, UInt32(0), ui.frame_index)
    caret = Rect(r.x + 10f0 + x - sx, r.y + 6f0 + y - cb.scroll_y, 2f0, line_h - 2f0)
    if foc && r.y <= caret.y && caret.y + caret.h <= r.y + r.h
        ui.caret_rect = caret
        ui.caret_focused = true
    end
    return sx, caret
end

function _emit_text_area!(list::DrawList, buf::LayoutBuffer, n::LayoutNode, ui::UIContext)::Nothing
    r = n.rect
    (r.w <= 20f0 || r.h <= 12f0) && return nothing
    cb = buf.code_reqs[n.tb_idx].cb
    dis = _node_disabled(n)
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0
    th = ui.theme
    box = RoundedRect(r.x, r.y, r.w, r.h, th.radius_sm)
    draw!(list, box, Fill(_dim_disabled(th.surface_alt, dis)))
    border = foc ? th.border_focus : th.border
    draw!(list, box, Stroke(_dim_disabled(border, dis), foc ? ui.tokens.focus_ring_width : 1.2f0))
    fs = n.font_size
    line_h = fs * 1.35f0
    sx, caret = _area_view!(ui, n, cb, foc, line_h)
    _push_clip!(list, buf, Rect(r.x + 8f0, r.y + 3f0, r.w - 16f0, r.h - 6f0))
    x = r.x + 10f0 - sx
    first = floor(Int, cb.scroll_y / line_h) + 1
    last = min(Int(cb.line_count), first + ceil(Int, r.h / line_h))
    lo, hi = minmax(Int(cb.sel_anchor), Int(cb.cursor))
    for ln in first:last
        y = r.y + 6f0 + (ln - 1) * line_h - cb.scroll_y
        a = Int(cb.line_starts[ln])
        b = _code_line_end(cb, ln)
        if foc && lo >= 0 && lo < hi && hi >= a && lo <= b
            x0 = x + measure_bytes_range_width(ui.atlas, cb.bytes, a, max(lo, a-1), fs)
            x1 = x + measure_bytes_range_width(ui.atlas, cb.bytes, a, min(hi, b), fs)
            draw!(list, Rect(x0, y, max(4f0, x1 - x0), line_h), Fill(with_alpha(th.accent, 0x70)))
        end
        draw_sdf_bytes_range!(list, ui.atlas, x, y, cb.bytes, a, b, fs, _dim_disabled(th.text, dis))
    end
    if cb.len == 0 && n.text_idx > 0
        draw_sdf_text!(list, ui.atlas, x, r.y + 6f0, _node_str(buf, n.text_idx), fs, _dim_disabled(th.text_muted, dis))
    end
    if foc && mod(cb.blink_t, 1f0) < 0.55f0
        draw!(list, caret, Fill(th.border_focus))
    end
    _pop_clip!(list, buf)
    return nothing
end

"""
    ui_text_area!(ui::UIContext, id::WidgetID, cb::CodeBuffer; width = 0f0, height = 120f0, weight = 0f0, placeholder = "", read_only = false, font_size = ui.theme.font_md) -> Bool

Edit a persistent [`CodeBuffer`](@ref) as a plain multiline form field. Return
`true` when text changes. Enter inserts a line break and Tab traverses the form.
Long lines scroll horizontally with the caret. Read-only fields allow selection
and copying. Use [`code_buffer_string`](@ref) when saving the form.
"""
function ui_text_area!(ui::UIContext, id::WidgetID, cb::CodeBuffer;
                       width::Float32 = 0f0, height::Float32 = 120f0, weight::Float32 = 0f0,
                       placeholder::String = "", read_only::Bool = false,
                       font_size::Float32 = ui.theme.font_md)::Bool
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    slot = state_get_or_insert!(ui.store, sid, ui.frame_index)
    e = slot > 0 ? ui.store.entries[slot] : _empty_widget_entry()
    inp = ui.input
    mp = Vec2(inp.mouse_x, inp.mouse_y)
    hov = _hit_visible(ui, e.last_rect, mp)
    fs = isfinite(font_size) && font_size > 0f0 ? font_size : ui.theme.font_md
    if hov
        ui.hot_id = sid
        cb.scroll_y -= inp.wheel_y * fs * 2.7f0
    end
    _area_pointer!(ui, sid, cb, e.last_rect, fs, e.scroll_x, mp, hov)
    foc = ui.focus.focused_id == sid && _keys_allowed(ui)
    k = inp.last_key
    shortcut = (inp.key_mod & MOD_CTRL) != 0 && (k == KEY_F || k == KEY_H)
    edit = foc && !ui.overlays.menu_keys_captured && k != KEY_TAB && !shortcut
    changed = code_buffer_handle_input!(cb, inp, edit; read_only)
    changed |= _code_context_menu!(ui, id, id, cb, read_only)
    reveal = changed || k != 0 || cb.dragging_sel || cb.blink_t == 0f0
    cb.blink_t = foc ? (reveal ? ui.dt : cb.blink_t + ui.dt) : 0f0
    changed && (cb.desired_col = Int32(0))
    idx = push_code_req!(ui.layout, CodeEditorRenderReq(cb, SYNTAX_NONE, false))
    push_node!(ui.layout, _make_node(NODE_TEXT_AREA; id = sid, tb_idx = idx,
        flags = foc ? NODE_FLAG_FOCUSED : 0x00, text_idx = push_str!(ui.layout, placeholder),
        min_w = width, min_h = max(height, fs * 1.35f0 + 12f0), weight, font_size = fs,
        value = reveal ? 1f0 : 0f0, aux = e.scroll_x))
    return changed
end
