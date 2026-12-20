# Pure Core Virtualized Sortable Data Table (0 B/frame for 10,000+ rows).
# Zero I/O, zero C/FFI, zero Framebuffer — 100% concrete and --trim=safe.

"""
    TableColumn(header::String; width = 120.0f0, weight = 0.0f0, align = ALIGN_START, sortable = true, mono = false)

Column specification for [`begin_table!`](@ref).

# Stable fields

`header`, `width`, `weight`, `align`, `sortable`, and `mono` are the supported surface.

# Do not read or construct positionally

Use the keyword constructor `TableColumn(header; ...)`.
"""
struct TableColumn
    header::String
    width::Float32
    weight::Float32
    align::Align
    sortable::Bool
    mono::Bool
end

function TableColumn(header::String; width::Float32 = 120.0f0, weight::Float32 = 0.0f0,
                     align::Align = ALIGN_START, sortable::Bool = true, mono::Bool = false)
    return TableColumn(header, width, weight, align, sortable, mono)
end

struct _RowRange
    lo::Int32
    hi::Int32
end

@inline function _table_str_hash(s::String)::UInt64
    h = _FNV_OFFSET
    n = ncodeunits(s)
    @inbounds for i in 1:n
        h = xor(h, UInt64(codeunit(s, i))) * _FNV_PRIME
    end
    return h == UInt64(0) ? UInt64(1) : h
end

function _table_row_hash(cells::Vector{String})::UInt64
    h = _fnv_mix_u64(_FNV_OFFSET, reinterpret(UInt64, Int64(length(cells))))
    @inbounds for ci in 1:length(cells)
        s = cells[ci]
        n = ncodeunits(s)
        h = _fnv_mix_u64(h, reinterpret(UInt64, Int64(n)))
        for i in 1:n
            h = xor(h, UInt64(codeunit(s, i))) * _FNV_PRIME
        end
    end
    return h == UInt64(0) ? UInt64(1) : h
end

@inline _table_to_u64(k::UInt64)::UInt64 = k
@inline _table_to_u64(k::Unsigned)::UInt64 = UInt64(k)
@inline _table_to_u64(k::Signed)::UInt64 = reinterpret(UInt64, Int64(k))
@inline _table_to_u64(k::WidgetID)::UInt64 = k.raw

@inline _table_try_row_key(::Nothing, row_idx::Int)::Tuple{Bool, UInt64} = (false, UInt64(0))

@inline function _table_try_row_key(keys::AbstractVector{<:Integer}, row_idx::Int)::Tuple{Bool, UInt64}
    (row_idx >= firstindex(keys) && row_idx <= lastindex(keys)) || return (false, UInt64(0))
    return (true, _table_to_u64(@inbounds keys[row_idx]))
end

@inline function _table_try_row_key(key_fn::F, row_idx::Int)::Tuple{Bool, UInt64} where {F}
    row_idx >= 1 || return (false, UInt64(0))
    return (true, _table_to_u64(key_fn(row_idx)))
end

"""
    TableState(; sort_col = Int32(0), sort_asc = true)

Retained sort column, sort direction, selection/hover row indices, and row-identity inline-edit state for [`begin_table!`](@ref).

# Stable fields

`sort_col`, `sort_asc`, and `selected_row` are the supported read surface. Change sort and selection through the table widgets.

# Do not read or construct positionally

Masks, edit buffers, and visibility scratch are frame encoding. Do not read them and do not build a `TableState` by field position. New state belongs in an internal side table, not a new field.
"""
mutable struct TableState
    sort_col::Int32
    sort_asc::Bool
    sort_changed::Bool
    selected_row::Int32
    hovered_row::Int32
    col_widths::Vector{Float32}
    resizing_col::Int32
    resize_start_x::Float32
    resize_start_w::Float32
    selected_mask::Vector{UInt64}
    selected_ranges::Vector{_RowRange}
    anchor_row::Int32
    col_visible_mask::UInt64
    editing_row::Int32
    editing_col::Int32
    edit_buf::TextBuffer
    edit_committed::Bool
    edit_commit_row::Int32
    edit_commit_col::Int32
    edit_commit_key::UInt64
    edit_pending_commit::Bool
    edit_row_key::UInt64
    edit_has_row_key::Bool
    edit_row_hash::UInt64
    edit_sort_col::Int32
    edit_sort_asc::Bool
    last_filter_hash::UInt64
    has_row_keys::Bool
    vis_row_start::Int
    vis_row_len::Int
    vis_row_keys::Vector{UInt64}
end

function TableState(; sort_col::Int32 = Int32(0), sort_asc::Bool = true)
    return TableState(
        sort_col, sort_asc, false, Int32(0), Int32(0), Float32[], Int32(0), 0.0f0, 0.0f0,
        zeros(UInt64, 4), _RowRange[], Int32(0), typemax(UInt64),
        Int32(0), Int32(0), TextBuffer(; capacity = 128), false, Int32(0), Int32(0), UInt64(0),
        false, UInt64(0), false, UInt64(0), Int32(-1), true, _table_str_hash(""),
        false, 1, 0, UInt64[]
    )
end

const _TABLE_MAX_MASK_WORDS = 131_072 # 1 MiB cap (8,388,608 rows)
const _TABLE_MAX_MASK_ROWS  = _TABLE_MAX_MASK_WORDS * 64

function _table_ensure_mask!(st::TableState, row::Int)::Int
    (row < 1 || row > _TABLE_MAX_MASK_ROWS) && return 0
    word = ((row - 1) >> 6) + 1
    old = length(st.selected_mask)
    if word > old
        new_len = min(max(word, old * 2), _TABLE_MAX_MASK_WORDS)
        resize!(st.selected_mask, new_len)
        @inbounds for i in (old + 1):new_len
            st.selected_mask[i] = UInt64(0)
        end
    end
    return word
end

function _table_fill_mask_range!(mask::Vector{UInt64}, lo::Int, hi::Int)::Nothing
    lo0 = lo - 1
    hi0 = hi - 1
    w0 = (lo0 >> 6) + 1
    w1 = (hi0 >> 6) + 1
    m0 = typemax(UInt64) << (lo0 & 63)
    m1 = typemax(UInt64) >> (63 - (hi0 & 63))
    if w0 == w1
        @inbounds mask[w0] |= (m0 & m1)
    else
        @inbounds mask[w0] |= m0
        @inbounds for w in (w0 + 1):(w1 - 1)
            mask[w] = typemax(UInt64)
        end
        @inbounds mask[w1] |= m1
    end
    return nothing
end

@inline function _table_ranges_contains(ranges::Vector{_RowRange}, r::Int32)::Bool
    lo = 1
    hi = length(ranges)
    @inbounds while lo <= hi
        mid = (lo + hi) >>> 1
        rg = ranges[mid]
        if r < rg.lo
            hi = mid - 1
        elseif r > rg.hi
            lo = mid + 1
        else
            return true
        end
    end
    return false
end

function _table_ranges_add!(ranges::Vector{_RowRange}, lo::Int32, hi::Int32)::Nothing
    n = length(ranges)
    lo64 = Int(lo)
    hi64 = Int(hi)
    l = 1
    r = n + 1
    @inbounds while l < r
        mid = (l + r) >>> 1
        if Int(ranges[mid].hi) + 1 < lo64
            l = mid + 1
        else
            r = mid
        end
    end
    i = l
    j = i - 1
    @inbounds while j + 1 <= n && Int(ranges[j + 1].lo) - 1 <= hi64
        j += 1
    end
    if j < i
        push!(ranges, _RowRange(lo, hi))
        @inbounds for k in n:-1:i
            ranges[k + 1] = ranges[k]
        end
        @inbounds ranges[i] = _RowRange(lo, hi)
    else
        new_lo = min(lo, @inbounds ranges[i].lo)
        new_hi = max(hi, @inbounds ranges[j].hi)
        @inbounds ranges[i] = _RowRange(new_lo, new_hi)
        drop = j - i
        if drop > 0
            @inbounds for k in (j + 1):n
                ranges[k - drop] = ranges[k]
            end
            resize!(ranges, n - drop)
        end
    end
    return nothing
end

function _table_ranges_toggle!(ranges::Vector{_RowRange}, row::Int32)::Bool
    n = length(ranges)
    lo = 1
    hi = n
    idx = 0
    @inbounds while lo <= hi
        mid = (lo + hi) >>> 1
        rg = ranges[mid]
        if row < rg.lo
            hi = mid - 1
        elseif row > rg.hi
            lo = mid + 1
        else
            idx = mid
            break
        end
    end
    if idx == 0
        _table_ranges_add!(ranges, row, row)
        return true
    end
    rg = @inbounds ranges[idx]
    if rg.lo == row && rg.hi == row
        @inbounds for k in (idx + 1):n
            ranges[k - 1] = ranges[k]
        end
        resize!(ranges, n - 1)
    elseif rg.lo == row
        @inbounds ranges[idx] = _RowRange(row + Int32(1), rg.hi)
    elseif rg.hi == row
        @inbounds ranges[idx] = _RowRange(rg.lo, row - Int32(1))
    else
        push!(ranges, _RowRange(row + Int32(1), rg.hi))
        @inbounds for k in n:-1:(idx + 1)
            ranges[k + 1] = ranges[k]
        end
        @inbounds ranges[idx] = _RowRange(rg.lo, row - Int32(1))
        @inbounds ranges[idx + 1] = _RowRange(row + Int32(1), rg.hi)
    end
    return false
end

function _table_push_id_u64!(ui::UIContext, key::UInt64)::Nothing
    d = Int(ui.id_depth) + 1
    if d > length(ui.id_stack)
        resize!(ui.id_stack, max(d, length(ui.id_stack) * 2))
    end
    parent = d > 1 ? (@inbounds ui.id_stack[d - 1]) : WIDGET_ID_NONE
    h = parent.raw == UInt64(0) ? _FNV_OFFSET : _fnv_mix_u64(_FNV_OFFSET, parent.raw)
    h = _fnv_mix_u64(h, key)
    @inbounds ui.id_stack[d] = WidgetID(h == UInt64(0) ? UInt64(1) : h)
    ui.id_depth = Int32(d)
    return nothing
end

"""
    table_is_row_selected(st::TableState, row::Int) -> Bool

Return `true` if 1-based `row` is selected in `st` (`0 B` allocation).
"""
@inline function table_is_row_selected(st::TableState, row::Int)::Bool
    (row < 1 || row > Int(typemax(Int32))) && return false
    if row > _TABLE_MAX_MASK_ROWS
        return _table_ranges_contains(st.selected_ranges, Int32(row))
    end
    word = ((row - 1) >> 6) + 1
    word > length(st.selected_mask) && return Int(st.selected_row) == row
    bit = UInt64(1) << ((row - 1) & 63)
    return ((@inbounds st.selected_mask[word]) & bit) != UInt64(0)
end

"""
    table_clear_selection!(st::TableState)

Clear all selected rows in `st` (`0 B` allocation).
"""
function table_clear_selection!(st::TableState)::Nothing
    @inbounds for i in 1:length(st.selected_mask)
        st.selected_mask[i] = UInt64(0)
    end
    empty!(st.selected_ranges)
    st.selected_row = Int32(0)
    return nothing
end

"""
    table_select_row!(st::TableState, row::Int; additive = false, range = false)

Update row selection in `st` for single-click, `Ctrl+Click` (`additive = true`),
or `Shift+Click` (`range = true`). Out-of-range rows (`row < 1` or `row > typemax(Int32)`)
are ignored without modifying `st`. Uses a dense bitmask up to `8_388_608` rows
(1 MiB cap, `0 B` once grown) and a sorted range list for `8_388_609..typemax(Int32)`.
"""
function table_select_row!(st::TableState, row::Int; additive::Bool = false, range::Bool = false)::Nothing
    (row < 1 || row > Int(typemax(Int32))) && return nothing
    row32 = Int32(row)
    if range && st.anchor_row > Int32(0)
        lo = min(Int(st.anchor_row), row)
        hi = max(Int(st.anchor_row), row)
        !additive && table_clear_selection!(st)
        if lo <= _TABLE_MAX_MASK_ROWS
            hi_mask = min(hi, _TABLE_MAX_MASK_ROWS)
            _table_ensure_mask!(st, hi_mask)
            _table_fill_mask_range!(st.selected_mask, lo, hi_mask)
        end
        if hi > _TABLE_MAX_MASK_ROWS
            lo_rng = max(lo, _TABLE_MAX_MASK_ROWS + 1)
            _table_ranges_add!(st.selected_ranges, Int32(lo_rng), Int32(hi))
        end
        st.selected_row = row32
    elseif additive
        if row <= _TABLE_MAX_MASK_ROWS
            w = _table_ensure_mask!(st, row)
            bit = UInt64(1) << ((row - 1) & 63)
            @inbounds prev = st.selected_mask[w]
            @inbounds st.selected_mask[w] = xor(prev, bit)
            if (prev & bit) != UInt64(0)
                st.selected_row == row32 && (st.selected_row = Int32(0))
            else
                st.selected_row = row32
                st.anchor_row = row32
            end
        else
            added = _table_ranges_toggle!(st.selected_ranges, row32)
            if added
                st.selected_row = row32
                st.anchor_row = row32
            elseif st.selected_row == row32
                st.selected_row = Int32(0)
            end
        end
    else
        table_clear_selection!(st)
        if row <= _TABLE_MAX_MASK_ROWS
            w = _table_ensure_mask!(st, row)
            @inbounds st.selected_mask[w] = UInt64(1) << ((row - 1) & 63)
        else
            _table_ranges_add!(st.selected_ranges, row32, row32)
        end
        st.selected_row = row32
        st.anchor_row = row32
    end
    return nothing
end

"""
    table_col_visible(st::TableState, col::Int) -> Bool

Return `true` if 1-based column `col` is visible in `st` (`0 B` allocation).
"""
@inline function table_col_visible(st::TableState, col::Int)::Bool
    (col < 1 || col > 64) && return true
    return (st.col_visible_mask & (UInt64(1) << (col - 1))) != UInt64(0)
end

"""
    table_set_col_visible!(st::TableState, col::Int, vis::Bool)

Show or hide 1-based column `col` in `st` (`0 B` allocation).
"""
@inline function table_set_col_visible!(st::TableState, col::Int, vis::Bool)::Nothing
    (col < 1 || col > 64) && return nothing
    bit = UInt64(1) << (col - 1)
    if vis
        st.col_visible_mask |= bit
    elseif count_ones(st.col_visible_mask & ~bit) >= 1
        st.col_visible_mask &= ~bit
    end
    return nothing
end

function _tb_seed_text!(tb::TextBuffer, s::String)::Nothing
    n = ncodeunits(s)
    n > length(tb.bytes) && resize!(tb.bytes, max(n, length(tb.bytes) * 2))
    @inbounds for i in 1:n
        tb.bytes[i] = codeunit(s, i)
    end
    tb.len = Int32(n)
    tb.cursor = Int32(n)
    tb.sel_anchor = Int32(0)
    tb.blink_t = 0.0f0
    edit_history_clear!(tb.history)
    return nothing
end

function _table_sync_col_widths!(st::TableState, cols::Vector{TableColumn})::Nothing
    nc = length(cols)
    if length(st.col_widths) != nc
        resize!(st.col_widths, nc)
        @inbounds for i in 1:nc
            st.col_widths[i] = cols[i].width
        end
    end
    return nothing
end

function _push_table_cell!(ui::UIContext, txt::String, col::TableColumn, cw::Float32,
                           size_px::Float32, color::ColorRGBA;
                           tip_id::WidgetID = WIDGET_ID_NONE,
                           text_align::Union{Nothing, TextAlign} = nothing)::Nothing
    tidx = push_str!(ui.layout, txt)
    flags = NODE_FLAG_ELLIPSIS | (col.mono ? NODE_FLAG_MONO : 0x00)
    fw = col.weight > 0.0f0 ? 0.0f0 : cw
    eff_ta = text_align === nothing ? TextAlign(_align_to_text_align_h(col.align), TEXT_VALIGN_TOP) : text_align
    eff_align = text_align === nothing ? col.align : ALIGN_START
    push_node!(ui.layout, _make_node(
        NODE_LABEL; id = tip_id, align = eff_align, flags = flags,
        text_align = _pack_text_align(eff_ta),
        min_w = cw, fixed_w = fw, weight = col.weight, text_idx = tidx,
        font_size = size_px, color_text = color
    ))
    return nothing
end

function _table_handle_col_resize!(ui::UIContext, st::TableState, ci::Int, prev_r::Rect)::Bool
    prev_r.w <= 0.0f0 && return false
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    div_r = Rect(prev_r.x + prev_r.w - 4.0f0, prev_r.y, 8.0f0, prev_r.h)
    hov_div = _hit_visible(ui, div_r, mp)
    if hov_div
        ui_set_cursor!(ui, CURSOR_HRESIZE)
        if ui.input.mouse_clicked
            st.resizing_col = Int32(ci)
            st.resize_start_x = mp.x
            st.resize_start_w = @inbounds st.col_widths[ci]
        end
    end
    if st.resizing_col == Int32(ci)
        if ui.input.mouse_down
            ui_set_cursor!(ui, CURSOR_HRESIZE)
            @inbounds st.col_widths[ci] = max(40.0f0, st.resize_start_w + (mp.x - st.resize_start_x))
            return true
        else
            st.resizing_col = Int32(0)
        end
    end
    return hov_div
end

function _table_col_context_menu!(ui::UIContext, id::WidgetID, hdr_id::WidgetID,
                                  st::TableState, cols::Vector{TableColumn})::Nothing
    if begin_context_menu!(ui, widget_id("tbl_cols_ctx", id), hdr_id)
        @inbounds for ci in 1:min(length(cols), 64)
            vis = table_col_visible(st, ci)
            if ui_menu_item!(ui, widget_id(Int32(ci)), cols[ci].header; shortcut = vis ? "ON" : "OFF")
                table_set_col_visible!(st, ci, !vis)
            end
        end
        end_context_menu!(ui)
    end
    return nothing
end

"""
    begin_table!(ui::UIContext, id::WidgetID, st::TableState, cols::Vector{TableColumn}, total_rows::Int; row_h = density_metrics(ui).row_h, header_h = ..., height = 240.0f0, weight = 1.0f0, filter = "", row_key = nothing) -> UnitRange{Int}

Open a virtualized sortable data table with resizable columns and return the visible 1-based row range (`0 B/frame`).
Emit rows inside the returned range via [`table_row!`](@ref) and close with [`end_table!`](@ref).
Callers must pass a `total_rows` that covers every row index they draw; any pending inline edit with `editing_row > total_rows` is cancelled automatically.
Inline edits commit (`KEY_RETURN`) or cancel (`KEY_ESCAPE`) when the cell editor holds keyboard focus. An in-progress edit that has not taken `KEY_RETURN` swallows `KEY_ESCAPE` without quitting or cancelling when the editor does not have focus.
Pending inline edits are keyed on row identity rather than visible row index or `total_rows`: appending or deleting unrelated rows below the edited row preserves the edit. When `row_key` is provided (either an `AbstractVector{<:Integer}` or a callable `row_idx -> UInt64`/`Int`/`WidgetID`), the edit follows that key across in-place row shifts and records `st.edit_commit_key` on commit; `row_key` values must be unique per row (duplicate keys can rebind an edit onto another row sharing that key). When `row_key === nothing`, edits are keyed on a hash of all cells in the row (rows with identical text across all columns share the same hash and cannot be distinguished without `row_key`). Pressing `KEY_RETURN` sets `st.edit_pending_commit = true`. That commit stays pending and uncommitted across frames while the edited row is scrolled out of view, and finalizes only when [`table_row!`](@ref) next draws and verifies the row (a hash or `row_key` match commits; a same-frame or scrolled-out row shift cancels). A pending commit whose row never returns to view stays uncommitted until one of the clear conditions: `KEY_ESCAPE` while keys are allowed (cancels, clears `editing_row`, `editing_col`, and `edit_pending_commit`, clears the cell editor undo history with `edit_history_clear!`, and does not set `edit_committed`), a later draw of that row, a new double-click edit on a visible row, sort (`st.sort_changed`, `st.sort_col` / `st.sort_asc`), filter, or `editing_row > total_rows`.
Selection, hover, and inline-edit indices in [`TableState`](@ref) are `Int32`-typed; rows above `typemax(Int32)` render as display-only.
"""
function begin_table!(ui::UIContext, id::WidgetID, st::TableState,
                      cols::Vector{TableColumn}, total_rows::Int;
                      row_h::Float32 = density_metrics(ui).row_h, header_h::Float32 = _control_height(ui, 32f0),
                      height::Float32 = 240.0f0, weight::Float32 = 1.0f0,
                      filter::String = "", row_key::F = nothing)::UnitRange{Int} where {F}
    st.sort_changed = false
    st.edit_committed = false
    st.edit_commit_row = Int32(0)
    st.edit_commit_col = Int32(0)
    st.edit_commit_key = UInt64(0)
    st.hovered_row = Int32(0)
    fh = _table_str_hash(filter)
    filter_changed = fh != st.last_filter_hash
    st.last_filter_hash = fh
    _table_sync_col_widths!(st, cols)
    th = ui.theme

    if total_rows > 0 && _keys_allowed(ui) && _hit_visible(ui, widget_rect(ui, _scoped_id(ui, id)), Vec2(ui.input.mouse_x, ui.input.mouse_y))
        max_row = min(total_rows, Int(typemax(Int32)))
        if ui.input.last_key == KEY_DOWN
            table_select_row!(st, clamp(Int(st.selected_row) + 1, 1, max_row))
        elseif ui.input.last_key == KEY_UP
            table_select_row!(st, clamp(st.selected_row <= Int32(1) ? 1 : (Int(st.selected_row) - 1), 1, max_row))
        end
    end

    hdr_bar_id = widget_id("tbl_hdr_bar", id)
    begin_vstack!(ui; gap = 2.0f0, weight = weight, height = height)
    begin_hstack!(ui; id = hdr_bar_id, gap = 4.0f0, padding = Edges(2.0f0, 8.0f0, 2.0f0, 8.0f0), height = header_h)
    push_id!(ui, id.raw == UInt64(0) ? Int32(701) : unsafe_trunc(Int32, id.raw & 0x7fffffff))
    @inbounds for ci in 1:length(cols)
        table_col_visible(st, ci) || continue
        col = cols[ci]
        cw = st.col_widths[ci]
        is_sorted = st.sort_col == Int32(ci)
        hdr_bg = is_sorted ? (st.sort_asc ? th.accent : th.accent_alt) : th.surface_alt
        hdr_hov = is_sorted ? th.accent_hover : th.surface
        hdr_act = is_sorted ? th.accent_active : th.border
        hdr_txt = is_sorted ? _contrast_on(hdr_bg, th.text) : th.text
        hdr_fw = col.weight > 0.0f0 ? 0.0f0 : cw
        if col.sortable
            push_id!(ui, ci)
            hdr_id = widget_id("tbl_hdr")
            in_div = _table_handle_col_resize!(ui, st, ci, widget_rect(ui, _scoped_id(ui, hdr_id)))
            if st.resizing_col != Int32(ci) && ui_button!(ui, hdr_id, col.header;
                          min_w = cw, fixed_w = hdr_fw, height = header_h - 4.0f0, weight = col.weight,
                          font_size = th.font_sm,
                          bg = hdr_bg, bg_hover = hdr_hov, bg_active = hdr_act,
                          text_color = hdr_txt)
                if is_sorted
                    st.sort_asc = !st.sort_asc
                else
                    st.sort_col = Int32(ci)
                    st.sort_asc = true
                end
                st.sort_changed = true
            elseif st.resizing_col == Int32(ci)
                ui_button!(ui, hdr_id, col.header;
                           min_w = cw, fixed_w = hdr_fw, height = header_h - 4.0f0, weight = col.weight,
                           font_size = th.font_sm,
                           bg = hdr_bg, bg_hover = hdr_hov, bg_active = hdr_act,
                           text_color = hdr_txt)
            end
            in_div && ui_set_cursor!(ui, CURSOR_HRESIZE)
            pop_id!(ui)
        else
            _push_table_cell!(ui, col.header, col, cw, th.font_sm, th.text_muted)
        end
    end
    pop_id!(ui)
    end_container!(ui)
    _table_col_context_menu!(ui, id, hdr_bar_id, st, cols)

    content_h = Float32(max(total_rows, 0)) * row_h + 8.0f0
    begin_scroll!(ui, id; weight = 1.0f0, gap = 0.0f0, padding = Edges(4.0f0), content_height = content_h)
    vis = scroll_visible_range(ui, id, total_rows, row_h)
    _table_push_id_u64!(ui, id.raw == UInt64(0) ? UInt64(701) : id.raw)
    _table_sync_vis_keys!(st, vis, row_key)
    _table_handle_edit_keys!(ui, st, total_rows, filter_changed, row_key)
    top_pad = Float32(max(first(vis) - 1, 0)) * row_h
    top_pad > 0.0f0 && ui_spacer!(ui; weight = 0.0f0, min_px = top_pad)
    return vis
end

function _table_row_click_col(ui::UIContext, st::TableState, cols::Vector{TableColumn},
                              prev::Rect, mx::Float32)::Int32
    x = prev.x + 4.0f0
    @inbounds for ci in 1:length(cols)
        table_col_visible(st, ci) || continue
        cw = ci <= length(st.col_widths) ? st.col_widths[ci] : cols[ci].width
        if mx >= x && mx <= x + cw
            return Int32(ci)
        end
        x += cw + 4.0f0
    end
    return Int32(0)
end

@inline function _table_edit_sid(ui::UIContext, editing_row::Int32, editing_col::Int32)::WidgetID
    _table_push_id_u64!(ui, reinterpret(UInt64, Int64(editing_row)))
    ed_sid = _scoped_id(ui, widget_id("tbl_edit", widget_id(editing_col)))
    pop_id!(ui)
    return ed_sid
end

@inline function _table_clear_edit_focus!(ui::UIContext, ed_sid::WidgetID)::Nothing
    if ui.focus.focused_id == ed_sid
        ui.focus.focused_id = WIDGET_ID_NONE
    end
    if ui.focus.requested_focus == ed_sid
        ui.focus.requested_focus = WIDGET_ID_NONE
    end
    return nothing
end

@inline function _table_reset_edit_state!(st::TableState)::Nothing
    st.editing_row = Int32(0)
    st.editing_col = Int32(0)
    st.edit_pending_commit = false
    st.edit_row_key = UInt64(0)
    st.edit_has_row_key = false
    st.edit_row_hash = UInt64(0)
    st.edit_sort_col = Int32(-1)
    return nothing
end

function _table_sync_vis_keys!(st::TableState, vis::UnitRange{Int}, ::Nothing)::Nothing
    st.has_row_keys = false
    st.vis_row_start = first(vis)
    st.vis_row_len = 0
    return nothing
end

function _table_sync_vis_keys!(st::TableState, vis::UnitRange{Int}, row_key::F)::Nothing where {F}
    st.has_row_keys = true
    r0 = first(vis)
    r1 = last(vis)
    n = r1 >= r0 ? (r1 - r0 + 1) : 0
    st.vis_row_start = r0
    st.vis_row_len = n
    n > length(st.vis_row_keys) && resize!(st.vis_row_keys, max(n, length(st.vis_row_keys) * 2))
    @inbounds for i in 1:n
        ok, k = _table_try_row_key(row_key, r0 + i - 1)
        if !ok
            st.vis_row_len = i - 1
            break
        end
        st.vis_row_keys[i] = k
    end
    return nothing
end

@inline function _table_vis_key(st::TableState, row_idx::Int)::Tuple{Bool, UInt64}
    st.has_row_keys || return (false, UInt64(0))
    off = row_idx - st.vis_row_start + 1
    (off >= 1 && off <= st.vis_row_len) || return (false, UInt64(0))
    return (true, @inbounds st.vis_row_keys[off])
end

function _table_find_vis_key(st::TableState, key::UInt64, total_rows::Int)::Int
    @inbounds for i in 1:st.vis_row_len
        r = st.vis_row_start + i - 1
        r > total_rows && break
        st.vis_row_keys[i] == key && return r
    end
    return 0
end

function _table_rebind_edit_row!(ui::UIContext, st::TableState, new_row::Int)::Nothing
    (new_row >= 1 && new_row <= Int(typemax(Int32))) || return nothing
    old_sid = _table_edit_sid(ui, st.editing_row, st.editing_col)
    new_row32 = Int32(new_row)
    new_sid = _table_edit_sid(ui, new_row32, st.editing_col)
    ui.focus.focused_id == old_sid && (ui.focus.focused_id = new_sid)
    ui.focus.requested_focus == old_sid && (ui.focus.requested_focus = new_sid)
    st.editing_row = new_row32
    return nothing
end

@inline function _table_resolve_row_key!(ui::UIContext, st::TableState, total_rows::Int, ::Nothing)::Bool
    return !st.edit_has_row_key
end

function _table_resolve_row_key!(ui::UIContext, st::TableState, total_rows::Int, row_key::F)::Bool where {F}
    if !st.edit_has_row_key
        ok, k = _table_try_row_key(row_key, Int(st.editing_row))
        ok || return false
        st.edit_has_row_key = true
        st.edit_row_key = k
        return true
    end
    ok, cur_k = _table_try_row_key(row_key, Int(st.editing_row))
    ok && cur_k == st.edit_row_key && return true
    new_row = _table_find_vis_key(st, st.edit_row_key, total_rows)
    new_row >= 1 || return false
    _table_rebind_edit_row!(ui, st, new_row)
    return true
end

@inline function _table_cancel_stale_edit!(ui::UIContext, st::TableState, total_rows::Int,
                                          filter_changed::Bool, row_key::F)::Bool where {F}
    st.editing_row > Int32(0) || return false
    if Int(st.editing_row) > total_rows ||
       st.sort_changed ||
       filter_changed ||
       (st.edit_sort_col >= Int32(0) && (st.sort_col != st.edit_sort_col || st.sort_asc != st.edit_sort_asc)) ||
       !_table_resolve_row_key!(ui, st, total_rows, row_key)
        if st.editing_col > Int32(0)
            _table_clear_edit_focus!(ui, _table_edit_sid(ui, st.editing_row, st.editing_col))
        end
        _table_reset_edit_state!(st)
        return true
    end
    if st.edit_sort_col < Int32(0)
        st.edit_sort_col = st.sort_col
        st.edit_sort_asc = st.sort_asc
    end
    return false
end

@inline function _table_swallow_escape!(ui::UIContext)::Nothing
    (_keys_allowed(ui) && ui.input.last_key == KEY_ESCAPE) && (ui.input.quit = false)
    return nothing
end

function _table_finalize_commit!(st::TableState)::Nothing
    st.edit_committed = true
    st.edit_commit_row = st.editing_row
    st.edit_commit_col = st.editing_col
    st.edit_commit_key = st.edit_has_row_key ? st.edit_row_key : UInt64(0)
    _table_reset_edit_state!(st)
    return nothing
end

function _table_handle_edit_keys!(ui::UIContext, st::TableState, total_rows::Int,
                                  filter_changed::Bool, row_key::F)::Nothing where {F}
    if _table_cancel_stale_edit!(ui, st, total_rows, filter_changed, row_key)
        _table_swallow_escape!(ui)
        return nothing
    end
    (st.editing_row <= Int32(0) || st.editing_col <= Int32(0)) && return nothing
    if st.edit_pending_commit
        # Cancel before table_row! can finalize, including a row that is still
        # scrolled out and a row that scrolls back into view on this same frame.
        if _keys_allowed(ui) && ui.input.last_key == KEY_ESCAPE
            edit_history_clear!(st.edit_buf.history)
            _table_reset_edit_state!(st)
            ui.input.quit = false
            return nothing
        end
        _table_swallow_escape!(ui)
        return nothing
    end
    _keys_allowed(ui) || return nothing
    k = ui.input.last_key
    (k == KEY_RETURN || k == KEY_ESCAPE) || return nothing
    ed_sid = _table_edit_sid(ui, st.editing_row, st.editing_col)
    if ui.focus.focused_id != ed_sid
        _table_swallow_escape!(ui)
        return nothing
    end
    if k == KEY_RETURN && ui.input.text_len > Int32(0) && (ui.input.key_mod & MOD_CTRL) == UInt16(0)
        text_buffer_insert_bytes!(st.edit_buf, ui.input.text_buf, ui.input.text_len)
    end
    _table_clear_edit_focus!(ui, ed_sid)
    if k == KEY_RETURN
        st.edit_pending_commit = true
    else
        _table_reset_edit_state!(st)
        ui.input.quit = false
    end
    return nothing
end

function _table_start_edit!(ui::UIContext, st::TableState, row_idx::Int, ci::Int32,
                            cells::Vector{String})::Nothing
    st.editing_row = Int32(row_idx)
    st.editing_col = ci
    st.edit_pending_commit = false
    ok, rk = _table_vis_key(st, row_idx)
    st.edit_has_row_key = ok
    st.edit_row_key = rk
    st.edit_row_hash = ok ? UInt64(0) : _table_row_hash(cells)
    st.edit_sort_col = st.sort_col
    st.edit_sort_asc = st.sort_asc
    _tb_seed_text!(st.edit_buf, @inbounds cells[ci])
    request_focus!(ui, widget_id("tbl_edit", widget_id(ci)))
    return nothing
end

function _table_verify_editing_row!(ui::UIContext, st::TableState, row_idx::Int,
                                    cells::Vector{String}, editable::Bool)::Nothing
    (row_idx >= 1 && Int(st.editing_row) == row_idx && st.editing_col >= Int32(1)) || return nothing
    matches = false
    if editable && Int(st.editing_col) <= length(cells)
        if st.edit_has_row_key
            ok, rk = _table_vis_key(st, row_idx)
            matches = ok && rk == st.edit_row_key
        else
            rh = _table_row_hash(cells)
            if st.edit_row_hash == UInt64(0)
                st.edit_row_hash = rh
                matches = true
            else
                matches = rh == st.edit_row_hash
            end
        end
    end
    if !matches
        _table_clear_edit_focus!(ui, _scoped_id(ui, widget_id("tbl_edit", widget_id(st.editing_col))))
        _table_reset_edit_state!(st)
    elseif st.edit_pending_commit
        _table_finalize_commit!(st)
    end
    return nothing
end

function _table_cell_step!(ui::UIContext, st::TableState, row_idx::Int, ci::Int,
                           txt::String, col::TableColumn, cw::Float32, row_h::Float32,
                           font_size::Float32, cell_col::ColorRGBA, editable::Bool,
                           text_align::Union{Nothing, TextAlign} = nothing)::Nothing
    if editable && row_idx >= 1 && Int(st.editing_row) == row_idx && st.editing_col == Int32(ci)
        ed_id = widget_id("tbl_edit", widget_id(Int32(ci)))
        ta = text_align === nothing ? TextAlign(_align_to_text_align_h(col.align), TEXT_VALIGN_CENTER) : text_align
        ui_text_input!(ui, ed_id, st.edit_buf; width = cw, height = max(row_h - 4.0f0, 22.0f0), text_align = ta)
    else
        tip_id = _scoped_id(ui, widget_id("tbl_tip", widget_id(Int32(ci))))
        _push_table_cell!(ui, txt, col, cw, font_size, cell_col; tip_id = tip_id, text_align = text_align)
    end
    return nothing
end

"""
    table_row!(ui::UIContext, id::WidgetID, st::TableState, row_idx::Int, cells::Vector{String}, cols::Vector{TableColumn}; row_h = density_metrics(ui).row_h, font_size = 14.0f0, editable = false, text_align = nothing) -> Bool

Emit a single virtualized table row at `row_idx` with multi-select (`Shift`/`Ctrl`), ellipsis truncation + tooltip,
and optional double-click inline cell editing, returning `true` when clicked (`0 B/frame`).
"""
function table_row!(ui::UIContext, id::WidgetID, st::TableState, row_idx::Int,
                    cells::Vector{String}, cols::Vector{TableColumn};
                    row_h::Float32 = density_metrics(ui).row_h, font_size::Float32 = 14.0f0,
                    editable::Bool = false,
                    text_align::Union{Nothing, TextAlign} = nothing)::Bool
    _table_push_id_u64!(ui, reinterpret(UInt64, Int64(row_idx)))
    _table_verify_editing_row!(ui, st, row_idx, cells, editable)
    sid = _scoped_id(ui, id)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = _hit_visible(ui, prev, mp)
    clicked = hov && ui.input.mouse_clicked
    if hov
        ui.hot_id = sid
        st.hovered_row = (row_idx >= 1 && row_idx <= Int(typemax(Int32))) ? Int32(row_idx) : Int32(0)
        if clicked
            ctrl = (ui.input.key_mod & MOD_CTRL) != UInt16(0)
            shift = (ui.input.key_mod & MOD_SHIFT) != UInt16(0)
            table_select_row!(st, row_idx; additive = ctrl, range = shift)
            if editable && ui.input.mouse_double_clicked && row_idx >= 1 && row_idx <= Int(typemax(Int32))
                ci = _table_row_click_col(ui, st, cols, prev, mp.x)
                if ci >= Int32(1) && ci <= Int32(length(cells))
                    _table_start_edit!(ui, st, row_idx, ci, cells)
                end
            end
        end
    end
    selected = table_is_row_selected(st, row_idx) || (row_idx >= 1 && Int(st.selected_row) == row_idx)
    th = ui.theme
    row_bg = if selected
        with_alpha(th.accent, 0x55)
    elseif hov
        with_alpha(th.surface_alt, 0xd0)
    elseif iseven(row_idx)
        with_alpha(th.surface_alt, 0x50)
    else
        rgba(0, 0, 0, 0)
    end

    push_node!(ui.layout, _make_node(
        NODE_ZSTACK; id = sid, min_h = row_h, fixed_h = row_h
    ))
    z_idx = ui.layout.count
    _push_parent!(ui.layout, z_idx)
    ui_rect!(ui, row_bg; radius = 4.0f0, height = row_h, weight = 0.0f0)
    begin_hstack!(ui; gap = 4.0f0, padding = Edges(4.0f0, 4.0f0, 4.0f0, 4.0f0),
                  align = ALIGN_CENTER, height = row_h)
    ncells = min(length(cells), length(cols))
    hx = prev.x + 4.0f0
    @inbounds for ci in 1:ncells
        table_col_visible(st, ci) || continue
        col = cols[ci]
        txt = cells[ci]
        cell_col = selected ? th.text : (col.mono ? th.accent_hover : th.text)
        cw = ci <= length(st.col_widths) ? st.col_widths[ci] : col.width
        _table_cell_step!(ui, st, row_idx, ci, txt, col, cw, row_h, font_size, cell_col, editable, text_align)
        if hov && mp.x >= hx && mp.x <= hx + cw && measure_text_width(ui.atlas, txt, font_size; mono = col.mono) > cw
            ui_tooltip!(ui, widget_id("tbl_tip", widget_id(Int32(ci))), txt)
        end
        hx += cw + 4.0f0
    end
    end_container!(ui)
    _pop_parent!(ui.layout)
    pop_id!(ui)
    return clicked
end

"""
    end_table!(ui::UIContext, total_rows::Int, vis::UnitRange{Int}; row_h = density_metrics(ui).row_h)

Append bottom virtual-scroll spacer for rows beyond `vis` and close [`begin_table!`](@ref) (`0 B/frame`).
"""
function end_table!(ui::UIContext, total_rows::Int, vis::UnitRange{Int}; row_h::Float32 = density_metrics(ui).row_h)::Nothing
    rem_rows = max(total_rows - last(vis), 0)
    bot_pad = Float32(rem_rows) * row_h
    bot_pad > 0.0f0 && ui_spacer!(ui; weight = 0.0f0, min_px = bot_pad)
    pop_id!(ui)
    end_scroll!(ui)
    end_container!(ui)
    return nothing
end

# Rich virtual tables. Only expanded source indices and their cumulative heights
# are indexed. Per-frame layout and input work visit the visible slice only.

"""
    TableCell(text = ""; secondary = "", icon = ICON_NONE, badge = false,
              progress = nothing, action = WIDGET_ID_NONE, color = nothing)

A concrete cell descriptor. Supply at most one of a badge, a progress fraction
(0 to 1), or an action ID. A second line increases the row height. Preformat
numeric strings once and use a right-aligned, monospaced [`TableColumn`](@ref).
"""
struct TableCell
    text::String
    secondary::String
    icon::IconKind
    badge::Bool
    progress::Union{Nothing,Float32}
    action::WidgetID
    color::Union{Nothing,ColorRGBA}
end

function TableCell(text::String = ""; secondary::String = "", icon::IconKind = ICON_NONE,
                   badge::Bool = false, progress::Union{Nothing,Real} = nothing,
                   action::WidgetID = WIDGET_ID_NONE, color::Union{Nothing,ColorRGBA} = nothing)
    badge + (progress !== nothing) + (action != WIDGET_ID_NONE) <= 1 ||
        throw(ArgumentError("choose one cell decoration"))
    p = progress === nothing ? nothing : clamp(Float32(progress), 0f0, 1f0)
    p !== nothing && !isfinite(p) && throw(ArgumentError("invalid progress"))
    return TableCell(text, secondary, icon, badge, p, action, color)
end

"""
    TableRow(cells::Vector{TableCell}; min_height = 0f0)

A data row. Its height accommodates the tallest visible cell at the current density.
"""
mutable struct TableRow
    cells::Vector{TableCell}
    min_height::Float32
    group::Union{Nothing,String}
    expanded::Bool
end

TableRow(cells::Vector{TableCell}; min_height::Float32 = 0f0) =
    TableRow(cells, min_height, nothing, true)

"""
    table_group(title; expanded = true)

A full-width disclosure row. It controls all following records up to the next group.
"""
table_group(title::String; expanded::Bool = true) = TableRow(TableCell[], 0f0, title, expanded)

"""
    TableEvent

Result of [`ui_table!`](@ref). `row` and `column` are source indices, with zero
for no row or column. `action` is the activated cell's ID or `WIDGET_ID_NONE`.
Use `anchor` to position a menu. Group toggles report their row and column zero.
"""
struct TableEvent
    row::Int
    column::Int
    action::WidgetID
    anchor::Rect
end

const _NO_TABLE_EVENT = TableEvent(0, 0, WIDGET_ID_NONE, Rect(0f0, 0f0, 0f0, 0f0))

struct _TableTrack
    x::Float32
    width::Float32
    clip_left::Float32
end

"""
    RichTable(columns, rows; sticky_columns = 0, state = TableState())

Retain one instance per table. The first `sticky_columns` visible columns stay
pinned on horizontal scroll. Read selection and sort requests through `state`.
Call [`table_refresh!`](@ref) after changing row membership, order or height.
"""
mutable struct RichTable
    columns::Vector{TableColumn}
    rows::Vector{TableRow}
    sticky_columns::Int
    state::TableState
    indices::Vector{Int}
    offsets::Vector{Float32}
    visible::UnitRange{Int}
    metrics::DensityMetrics
    visibility::UInt64
    indexed::Int
    bounds::Rect
    sx::Float32
    sy::Float32
    scroll_flags::UInt32
    drag::Float32
    tracks::Vector{_TableTrack}
end

function RichTable(columns::Vector{TableColumn}, rows::Vector{TableRow};
                   sticky_columns::Int = 0, state::TableState = TableState())
    t = RichTable(columns, rows, max(sticky_columns, 0), state, Int[], Float32[], 1:0,
                  DensityMetrics(0f0, 0f0, 0f0, 0f0, 0f0), 0, -1, _NO_TABLE_EVENT.anchor,
                  0f0, 0f0, 0, 0f0, _TableTrack[])
    sizehint!(t.indices, length(rows))
    sizehint!(t.offsets, length(rows) + 1)
    return t
end

"""
    table_refresh!(table::RichTable)

Invalidate the height index. The next frame rebuilds it once. Replacing text
without changing the cell layout needs no refresh.
"""
function table_refresh!(t::RichTable)::Nothing
    t.indexed = -1
    return nothing
end

@inline _table_font(d::DensityMetrics) = d.body_font * 0.8f0
@inline _table_header(d::DensityMetrics) = max(d.button_h, 2.2f0 * _table_font(d))

function _rich_height(t::RichTable, row::TableRow, d::DensityMetrics)
    fs = _table_font(d)
    h = max(d.row_h, 1.4f0 * fs + 10f0, row.min_height)
    row.group !== nothing && return max(h, d.button_h)
    for i in 1:min(length(t.columns), length(row.cells))
        table_col_visible(t.state, i) || continue
        cell = row.cells[i]
        inner = cell.badge || cell.action != WIDGET_ID_NONE ? 1.9f0 * fs : 1.3f0 * fs
        isempty(cell.secondary) || (inner += 1.25f0 * fs)
        h = max(h, inner + 12f0)
    end
    return ceil(h)
end

function _index_table!(t::RichTable, d::DensityMetrics)
    t.indexed == length(t.rows) && t.metrics == d && t.visibility == t.state.col_visible_mask && return
    empty!(t.indices)
    empty!(t.offsets)
    push!(t.offsets, 0f0)
    expanded = true
    for i in eachindex(t.rows)
        row = t.rows[i]
        if row.group !== nothing
            expanded = row.expanded
        elseif !expanded
            continue
        end
        push!(t.indices, i)
        push!(t.offsets, last(t.offsets) + _rich_height(t, row, d))
    end
    _table_ensure_mask!(t.state, min(length(t.rows), _TABLE_MAX_MASK_ROWS))
    t.metrics = d
    t.indexed = length(t.rows)
    t.visibility = t.state.col_visible_mask
    return nothing
end

# The same geometry is used for hit testing, drawing and both scrollbar tracks.
function _table_view(r::Rect, header::Float32, width::Float32, height::Float32)
    h = max(0f0, r.h - header)
    vertical = height > h
    horizontal = width > r.w - (vertical ? 14f0 : 0f0)
    horizontal && (h = max(h - 14f0, 0f0))
    w = max(r.w - (height > h ? 14f0 : 0f0), 0f0)
    return Rect(r.x, r.y + header, w, h)
end

function _table_sizes(t::RichTable)
    width, weights = 0f0, 0f0
    for i in eachindex(t.columns)
        table_col_visible(t.state, i) || continue
        width += max(1f0, t.columns[i].width)
        weights += max(0f0, t.columns[i].weight)
    end
    return ceil(width), weights
end

@inline _table_flex(view, width, weights) = weights > 0f0 ? max(view.w - width, 0f0) / weights : 0f0

@inline function _table_track(view, sx, x, pinned, base, weight, flex, sticky)
    w = max(1f0, base) + flex * max(0f0, weight)
    # Leave room to reach every column even when the viewport is very narrow.
    if sticky && x + w <= view.w - 48f0
        return _TableTrack(x, w, 0f0), x + w
    end
    return _TableTrack(x - sx, w, pinned), pinned
end

function _table_tracks!(t::RichTable, view::Rect, width::Float32, weights::Float32)
    resize!(t.tracks, length(t.columns))
    flex = _table_flex(view, width, weights)
    x = pinned = 0f0
    num = 0
    for i in eachindex(t.columns)
        if !table_col_visible(t.state, i)
            t.tracks[i] = _TableTrack(0f0, 0f0, 0f0)
            continue
        end
        num += 1
        col = t.columns[i]
        track, pinned = _table_track(view, t.sx, x, pinned, col.width, col.weight, flex, num <= t.sticky_columns)
        t.tracks[i] = track
        x += track.width
    end
    return nothing
end

function _table_scroll!(ui, sid, t, view, width, height)
    shift = (ui.input.key_mod & MOD_SHIFT) != 0
    wheel = shift ? 0f0 : ui.input.wheel_y
    vr = Rect(view.x, view.y, t.bounds.w, view.h)
    hr = Rect(view.x, view.y, view.w, max(0f0, t.bounds.h - _table_header(t.metrics)))
    sy, _, drag, flags, hv, dv = _scroll_handle_interaction!(
        ui, sid, vr, height, t.sy, t.sy, t.drag, t.scroll_flags, false, wheel)
    t.sy, t.drag = sy, drag
    sx, t.scroll_flags, hh, dh = _scroll_handle_horiz(ui, sid, hr, width, t.sx, flags)
    if _hit_visible(ui, view, Vec2(ui.input.mouse_x, ui.input.mouse_y))
        sx -= ui.input.wheel_x * 36f0
    end
    t.sx = clamp(sx, 0f0, max(width - view.w, 0f0))
    return ((hv || hh) ? NODE_FLAG_HOVERED : 0x00) | ((dv || dh) ? NODE_FLAG_PRESSED : 0x00)
end

@inline function _table_slice(t, view)
    lo = searchsortedlast(t.offsets, t.sy)
    hi = min(searchsortedfirst(t.offsets, t.sy + view.h) - 1, length(t.indices))
    return lo:hi
end

@inline function _rich_row_rect(t, view, pos)
    pos == 0 && return Rect(view.x, t.bounds.y, view.w, _table_header(t.metrics))
    return Rect(view.x, view.y + t.offsets[pos] - t.sy, view.w, t.offsets[pos+1] - t.offsets[pos])
end

@inline function _rich_cell_rect(t, r, ci)
    track = t.tracks[ci]
    raw = Rect(r.x + track.x, r.y, track.width, r.h)
    start = track.clip_left
    return _intersect_rect(raw, Rect(r.x + start, r.y, max(0f0, r.w - start), r.h))
end

"""
    table_cell_rect(table, row, column) -> Rect

Visible cell bounds for the most recent [`ui_table!`](@ref) interaction pass.
Use row zero for a header and column zero for a whole row. Hidden cells return
an empty rectangle. Like widget hit testing, this uses the last resolved layout.
"""
function table_cell_rect(t::RichTable, row::Int, column::Int)::Rect
    empty = _NO_TABLE_EVENT.anchor
    isempty(t.offsets) && return empty
    pos = row == 0 ? 0 : searchsortedfirst(t.indices, row)
    if row != 0
        pos in t.visible || return empty
        t.indices[pos] == row || return empty
    end
    width, _ = _table_sizes(t)
    view = _table_view(t.bounds, _table_header(t.metrics), width, last(t.offsets))
    r = _rich_row_rect(t, view, pos)
    if column != 0
        row > 0 && t.rows[row].group !== nothing && return empty
        1 <= column <= length(t.tracks) || return empty
        r = _rich_cell_rect(t, r, column)
    end
    return _intersect_rect(r, pos == 0 ? t.bounds : view)
end

const _CELL_ACTION = UInt8(0x08)
const _CELL_BADGE = UInt8(0x20)
const _CELL_STACKED = UInt8(0x40)
const _TABLE_HEADER = UInt8(0x80)

@inline function _table_activate!(ui, sid, hovered)
    _register_focusable!(ui, sid)
    if hovered && ui.input.mouse_clicked
        ui.focus.clicked_any_focusable = true
        ui.focus.focused_id = sid
        ui.active_id = sid
        return true
    end
    ui.focus.focused_id == sid && _keys_allowed(ui) && !ui.overlays.menu_keys_captured || return false
    return ui.input.last_key == KEY_RETURN || ui.input.last_key == KEY_SPACE
end

@inline function _table_flags(ui, sid, hovered)
    focused = ui.focus.show_ring && ui.focus.focused_id == sid && _keys_allowed(ui)
    pressed = hovered && ui.input.mouse_down && ui.active_id == sid
    return (hovered ? NODE_FLAG_HOVERED : 0x00) | (pressed ? NODE_FLAG_PRESSED : 0x00) |
           (focused ? NODE_FLAG_FOCUSED : 0x00)
end

@inline function _rich_color(cell, th)
    cell.color !== nothing && return cell.color
    cell.action != WIDGET_ID_NONE && return th.accent
    cell.progress !== nothing && return th.accent
    return cell.badge ? th.success : th.text
end

function _rich_cell!(ui, cell, col, fs, flags)
    idx = push_str!(ui.layout, cell.text)
    if !isempty(cell.secondary)
        push_str!(ui.layout, cell.secondary)
        flags |= _CELL_STACKED
    end
    col.mono && (flags & _TABLE_HEADER) == 0 && (flags |= NODE_FLAG_MONO)
    cell.badge && (flags |= _CELL_BADGE)
    cell.action != WIDGET_ID_NONE && (flags |= _CELL_ACTION)
    push_node!(ui.layout, _make_node(NODE_TABLE_CELL; flags, align = col.align,
        fixed_w = col.width, weight = col.weight, font_size = fs, text_idx = idx,
        tb_idx = Int32(cell.icon), aux = something(cell.progress, -1f0),
        color_text = _rich_color(cell, ui.theme)))
    return nothing
end

function _rich_header!(ui, sid, t, view)
    st = t.state
    r = _rich_row_rect(t, view, 0)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    idx = push_node!(ui.layout, _make_node(NODE_TABLE_ROW; flags = _TABLE_HEADER,
        fixed_h = r.h, tb_idx = Int32(t.sticky_columns), color_bg = ui.theme.surface_alt))
    _push_parent!(ui.layout, idx)
    for i in eachindex(t.columns)
        table_col_visible(st, i) || continue
        col = t.columns[i]
        cid = widget_id(i, widget_id(0, sid))
        rect = _rich_cell_rect(t, r, i)
        interactive = col.sortable && rect.w > 0f0
        hov = interactive && _hit_visible(ui, rect, mp)
        hov && ui_set_cursor!(ui, CURSOR_HAND)
        if interactive && _table_activate!(ui, cid, hov)
            st.sort_asc = st.sort_col != i || !st.sort_asc
            st.sort_col = Int32(i)
            st.sort_changed = true
        end
        icon = st.sort_col == i ? (st.sort_asc ? ICON_ARROW_UP : ICON_ARROW_DOWN) : ICON_NONE
        cell = TableCell(col.header; icon, color = ui.theme.text_muted)
        _rich_cell!(ui, cell, col, _table_font(t.metrics) * 0.92f0, _table_flags(ui, cid, hov) | _TABLE_HEADER)
    end
    _pop_parent!(ui.layout)
    return nothing
end

function _rich_hover_column(ui, t, r, mp)
    for i in eachindex(t.columns)
        _hit_visible(ui, _rich_cell_rect(t, r, i), mp) && return i
    end
    return 0
end

function _rich_action!(ui, t, rid, row, ci, r, hover)
    cid = widget_id(ci, rid)
    hover && (ui.hot_id = cid)
    hover && ui_set_cursor!(ui, CURSOR_HAND)
    anchor = _rich_cell_rect(t, r, ci)
    activated = anchor.w > 0f0 && _table_activate!(ui, cid, hover)
    flags = _table_flags(ui, cid, hover)
    activated || return flags, _NO_TABLE_EVENT
    cell = t.rows[row].cells[ci]
    return flags, TableEvent(row, ci, cell.action, anchor)
end

function _rich_cells!(ui, t, rid, row, r, hover_col)
    result = _NO_TABLE_EVENT
    cells = t.rows[row].cells
    for ci in eachindex(t.columns)
        table_col_visible(t.state, ci) || continue
        cell = ci <= length(cells) ? cells[ci] : TableCell()
        flags = UInt8(0)
        if cell.action != WIDGET_ID_NONE
            flags, event = _rich_action!(ui, t, rid, row, ci, r, ci == hover_col)
            event.row > 0 && (result = event)
        end
        _rich_cell!(ui, cell, t.columns[ci], _table_font(t.metrics), flags)
    end
    return result
end

function _rich_select!(ui, t, row, column, r)
    item = t.rows[row]
    if item.group !== nothing
        item.expanded = !item.expanded
        table_refresh!(t)
        ui_request_frame!(ui)
        return TableEvent(row, 0, WIDGET_ID_NONE, r)
    end
    mod = ui.input.key_mod
    table_select_row!(t.state, row; additive = (mod & MOD_CTRL) != 0, range = (mod & MOD_SHIFT) != 0)
    return TableEvent(row, column, WIDGET_ID_NONE, r)
end

function _rich_background(th, flags, selected, group)
    (flags & NODE_FLAG_PRESSED) != 0 && return _lerp_rgba(th.surface, th.accent, 0.32f0)
    hover = (flags & NODE_FLAG_HOVERED) != 0
    selected && return _lerp_rgba(th.surface, th.accent, hover ? 0.25f0 : 0.16f0)
    hover && return _lerp_rgba(th.surface, th.accent, 0.09f0)
    return group ? th.surface_alt : th.surface
end

@inline _rich_hit_column(ui, t, hit, mp, hov, group) =
    hov && !group ? _rich_hover_column(ui, t, hit, mp) : 0

@inline _rich_over_action(item, ci) =
    1 <= ci <= length(item.cells) && item.cells[ci].action != WIDGET_ID_NONE

function _rich_row!(ui, sid, t, view, pos)
    row = t.indices[pos]
    item = t.rows[row]
    group = item.group !== nothing
    rid = widget_id(row, sid)
    r = _rich_row_rect(t, view, pos)
    hit = _intersect_rect(r, view)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = _hit_visible(ui, hit, mp)
    if hov
        ui.hot_id = rid
        t.state.hovered_row = Int32(row)
        ui_set_cursor!(ui, CURSOR_HAND)
    end
    ci = _rich_hit_column(ui, t, hit, mp, hov, group)
    over_action = _rich_over_action(item, ci)
    activated = _table_activate!(ui, rid, hov && !over_action)
    event = activated ? _rich_select!(ui, t, row, ci, hit) : _NO_TABLE_EVENT
    flags = _table_flags(ui, rid, hov)
    item.expanded && (flags |= NODE_FLAG_OPEN)
    selected = !group && table_is_row_selected(t.state, row)
    bg = _rich_background(ui.theme, flags, selected, group)
    label = group ? push_str!(ui.layout, something(item.group)) : Int32(0)
    idx = push_node!(ui.layout, _make_node(NODE_TABLE_ROW; flags, fixed_h = r.h,
        aux = t.offsets[pos], font_size = _table_font(t.metrics), text_idx = label,
        tb_idx = Int32(t.sticky_columns), color_bg = bg))
    group && return event
    _push_parent!(ui.layout, idx)
    action = _rich_cells!(ui, t, rid, row, hit, ci)
    _pop_parent!(ui.layout)
    return action.row > 0 ? action : event
end

function _table_step_focus!(ui, t, sid, view)
    key = ui.input.last_key
    key == KEY_UP || key == KEY_DOWN || return
    _keys_allowed(ui) && !ui.overlays.menu_keys_captured || return
    for pos in _table_slice(t, view)
        widget_id(t.indices[pos], sid) == ui.focus.focused_id || continue
        next = clamp(pos + (key == KEY_UP ? -1 : 1), 1, length(t.indices))
        row = t.indices[next]
        ui.focus.focused_id = widget_id(row, sid)
        top = t.offsets[next]
        bottom = t.offsets[next + 1]
        t.sy = clamp(t.sy, max(0f0, min(top, bottom - view.h)), top)
        t.rows[row].group === nothing && table_select_row!(t.state, row)
        return
    end
end

"""
    ui_table!(ui, id, table::RichTable; height = 300f0, weight = 0f0) -> TableEvent

Emit a virtualized table with a frozen header, variable-height rows and optional
pinned columns. Shift-wheel scrolls horizontally. Tab to visible rows, actions,
group headers and sortable headings. Activate with Enter or Space. Action cells
return a [`TableEvent`](@ref) without selecting the row. Apply requested sorts
in the app and call [`table_refresh!`](@ref) afterwards.
"""
function ui_table!(ui::UIContext, id::WidgetID, t::RichTable;
                   height::Float32 = 300f0, weight::Float32 = 0f0)::TableEvent
    sid = _scoped_id(ui, id)
    t.bounds = widget_rect(ui, sid)
    t.state.hovered_row = Int32(0)
    t.state.sort_changed = false
    _index_table!(t, density_metrics(ui))
    width, weights = _table_sizes(t)
    total = last(t.offsets)
    header = _table_header(t.metrics)
    view = _table_view(t.bounds, header, width, total)
    flags = _table_scroll!(ui, sid, t, view, width, total)
    _table_tracks!(t, view, width, weights)
    _table_step_focus!(ui, t, sid, view)
    # The first layout has no prior viewport. Bound work by the requested height.
    estimate = t.bounds.h > 0f0 ? view : Rect(0f0, 0f0, 0f0, max(height, 1f0))
    t.visible = _table_slice(t, estimate)
    idx = push_node!(ui.layout, _make_node(NODE_TABLE; id = sid, flags, fixed_h = height,
        weight, gap = header, tb_idx = Int32(width), radius = weights, font_size = t.sx,
        value = total, aux = t.sy))
    _push_parent!(ui.layout, idx)
    _rich_header!(ui, sid, t, view)
    result = _NO_TABLE_EVENT
    for pos in t.visible
        event = _rich_row!(ui, sid, t, view, pos)
        event.row > 0 && (result = event)
    end
    _pop_parent!(ui.layout)
    return result
end

# A table uses the scroll node's offset/content encoding. gap is the header
# height and radius carries the sum of flexible column weights. Row aux is its
# content offset. Cell value receives the left clipping edge during placement.
@inline _table_view(n::LayoutNode) = _table_view(n.rect, n.gap, Float32(n.tb_idx), n.value)

function _place_table!(nodes, n)
    view = _table_view(n)
    flex = _table_flex(view, Float32(n.tb_idx), n.radius)
    ri = n.first_child
    while ri != 0
        row = nodes[ri]
        y = ri == n.first_child ? n.rect.y : view.y + row.aux - n.aux
        nodes[ri] = _with_rect(row, Rect(view.x, y, view.w, row.fixed_h))
        x = pinned = 0f0
        ci = row.first_child
        num = 0
        while ci != 0
            c = nodes[ci]
            num += 1
            track, pinned = _table_track(view, n.font_size, x, pinned, c.fixed_w, c.weight, flex, num <= row.tb_idx)
            r = Rect(view.x + track.x, y, track.width, row.fixed_h)
            nodes[ci] = _with_rect(_with_meas_and_value(c, c.meas_w, c.meas_h, view.x + track.clip_left), r)
            x += track.width
            ci = c.next_sibling
        end
        ri = row.next_sibling
    end
    return nothing
end

@inline function _table_focus!(list, r, flags, th, tokens)
    (flags & NODE_FLAG_FOCUSED) == 0 && return
    inset = tokens.focus_ring_width * 0.5f0
    box = _inset_rect(r, Edges(inset))
    draw!(list, RoundedRect(box.x, box.y, box.w, box.h, th.radius_sm),
          Stroke(th.border_focus, tokens.focus_ring_width))
end

function _table_decoration!(list, c, r, color, th)
    badge = (c.flags & _CELL_BADGE) != 0
    rad = badge ? r.h * 0.5f0 : th.radius_sm
    pressed = (c.flags & NODE_FLAG_PRESSED) != 0
    hovered = (c.flags & NODE_FLAG_HOVERED) != 0
    alpha = pressed ? 0x50 : hovered ? 0x34 : 0x20
    rr = RoundedRect(r.x, r.y, r.w, r.h, rad)
    draw!(list, rr, Fill(with_alpha(color, alpha)))
    badge || draw!(list, rr, Stroke(with_alpha(color, 0x72), 1f0))
end

function _table_progress!(list, atlas, c, r, text, color, th)
    fs = c.font_size
    mono = (c.flags & NODE_FLAG_MONO) != 0
    tw = measure_text_width(atlas, text, fs; mono)
    w = max(0f0, r.w - tw - (isempty(text) ? 0f0 : 8f0))
    h = max(4f0, fs * 0.46f0)
    y = r.y + (r.h - h) * 0.5f0
    if w > 0f0
        draw!(list, RoundedRect(r.x, y, w, h, h/2), Fill(with_alpha(color, 0x30)))
        c.aux > 0f0 && draw!(list, RoundedRect(r.x, y, w * c.aux, h, h/2), Fill(color))
    end
    draw_sdf_text_ellipsis!(list, atlas, r.x + max(0f0, r.w - tw), r.y + (r.h - 1.25f0 * fs)/2,
                            text, fs, _dim_disabled(th.text, _node_disabled(c)), r.w; mono)
end

function _table_primary!(list, atlas, c, r, text, color, th)
    fs = c.font_size
    mono = (c.flags & NODE_FLAG_MONO) != 0
    bold = (c.flags & (_CELL_STACKED | _TABLE_HEADER)) != 0
    styled = (c.flags & (_CELL_BADGE | _CELL_ACTION)) != 0
    pad = styled ? 0.68f0 * fs : 0f0
    iw = c.tb_idx == 0 ? 0f0 : fs * 1.4f0
    tw = measure_text_width(atlas, text, fs; mono, bold)
    width = min(r.w, tw + iw + 2pad)
    left = _text_align_x(r.x, r.w, width, _align_to_text_align_h(c.align))
    if styled
        ph = min(r.h, 1.9f0 * fs)
        _table_decoration!(list, c, Rect(left, r.y + (r.h - ph)/2, width, ph), color, th)
    end
    if iw > 0f0
        draw_icon!(list, IconKind(UInt8(c.tb_idx)), left + pad, r.y + (r.h - fs)/2, fs, color)
    end
    draw_sdf_text_ellipsis!(list, atlas, left + pad + iw, r.y + (r.h - 1.25f0 * fs)/2,
                            text, fs, color, max(0f0, r.w - iw - 2pad); mono, bold)
end

function _table_secondary!(list, atlas, buf, c, r, th)
    fs = c.font_size * 0.88f0
    text = _node_str(buf, c.text_idx + Int32(1))
    tw = measure_text_width(atlas, text, fs)
    indent = c.tb_idx != 0 && c.align == ALIGN_START ? c.font_size * 1.4f0 : 0f0
    r = Rect(r.x + indent, r.y, max(0f0, r.w - indent), r.h)
    x = _text_align_x(r.x, r.w, tw, _align_to_text_align_h(c.align))
    draw_sdf_text_ellipsis!(list, atlas, x, r.y, text, fs, _dim_disabled(th.text_muted, _node_disabled(c)), r.w)
end

function _emit_table_cell!(list, buf, atlas, c, th, tokens)
    r = c.rect
    left = max(r.x, c.value)
    width = r.x + r.w - left
    width > 0f0 || return
    _push_clip!(list, buf, Rect(left, r.y, width, r.h))
    if (c.flags & (_TABLE_HEADER | NODE_FLAG_HOVERED)) == (_TABLE_HEADER | NODE_FLAG_HOVERED)
        draw!(list, r, Fill(with_alpha(th.accent, 0x20)))
    end
    content = _inset_rect(r, Edges(0f0, min(10f0, r.w/4), 0f0, min(10f0, r.w/4)))
    text = _node_str(buf, c.text_idx)
    color = _dim_disabled(c.color_text, _node_disabled(c))
    if (c.flags & _CELL_STACKED) != 0
        primary = (c.flags & (_CELL_ACTION | _CELL_BADGE)) != 0 ? 1.9f0 : 1.3f0
        y = content.y + (content.h - (primary + 1.25f0) * c.font_size)/2
        content = Rect(content.x, y, content.w, primary * c.font_size)
        secondary = Rect(content.x, y + content.h, content.w, 1.25f0 * c.font_size)
        _table_secondary!(list, atlas, buf, c, secondary, th)
    end
    if c.aux >= 0f0
        _table_progress!(list, atlas, c, content, text, color, th)
    else
        _table_primary!(list, atlas, c, content, text, color, th)
    end
    _table_focus!(list, r, c.flags, th, tokens)
    _pop_clip!(list, buf)
end

function _emit_rich_row!(list, buf, row, atlas, th, tokens)
    r = row.rect
    draw!(list, r, Fill(row.color_bg))
    if row.text_idx != 0
        icon = (row.flags & NODE_FLAG_OPEN) != 0 ? ICON_CHEVRON_DOWN : ICON_CHEVRON_RIGHT
        fs = row.font_size
        color = _dim_disabled(th.text, _node_disabled(row))
        draw_icon!(list, icon, r.x + 9f0, r.y + (r.h - fs)/2, fs, color)
        x = 16f0 + fs
        draw_sdf_text_ellipsis!(list, atlas, r.x + x, r.y + (r.h - 1.25f0 * fs)/2,
                                _node_str(buf, row.text_idx), fs, color, r.w - x; bold = true)
    end
    ci = row.first_child
    while ci != 0
        c = buf.nodes[ci]
        c.rect.x < r.x + r.w && _emit_table_cell!(list, buf, atlas, c, th, tokens)
        ci = c.next_sibling
    end
    draw!(list, Rect(r.x, r.y + r.h - 1f0, r.w, 1f0), Fill(with_alpha(th.border, 0x90)))
    _table_focus!(list, r, row.flags, th, tokens)
end

function _emit_table!(list, buf, n, atlas, th, tokens)
    n.first_child == 0 && return nothing
    r = n.rect
    view = _table_view(n)
    _push_clip!(list, buf, r)
    draw!(list, r, Fill(th.surface))
    header = buf.nodes[n.first_child]
    _push_clip!(list, buf, header.rect)
    _emit_rich_row!(list, buf, header, atlas, th, tokens)
    _pop_clip!(list, buf)
    _push_clip!(list, buf, view)
    ri = header.next_sibling
    while ri != 0
        row = buf.nodes[ri]
        _emit_rich_row!(list, buf, row, atlas, th, tokens)
        ri = row.next_sibling
    end
    _pop_clip!(list, buf)
    if n.value > view.h
        _emit_scroll_bar!(list, _with_rect(n, Rect(view.x, view.y, r.w, view.h)), th)
    end
    if Float32(n.tb_idx) > view.w
        _emit_scroll_bar_h!(list, _with_rect(n, Rect(view.x, view.y, view.w, r.h - n.gap)), th)
    end
    _pop_clip!(list, buf)
    return nothing
end
