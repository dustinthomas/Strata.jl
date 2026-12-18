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
