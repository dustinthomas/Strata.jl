# Pure Core Overlay Z-Layer Queue (Z_BASE, Z_POPUP, Z_MODAL).
# Zero I/O, zero C/FFI, zero Framebuffer — 100% concrete and --trim=safe.

@enum OverlayLayer::UInt8 begin
    Z_BASE  = 0x00
    Z_POPUP = 0x01
    Z_MODAL = 0x02
end
"""
    OverlayLayer
    Z_BASE
    Z_POPUP
    Z_MODAL

Z-order layer (`UInt8` enum) for [`OverlayQueue`](@ref) items.
"""
OverlayLayer, Z_BASE, Z_POPUP, Z_MODAL

@enum OverlayKind::UInt8 begin
    OVERLAY_RECT          = 0x01
    OVERLAY_DROPDOWN      = 0x02
    OVERLAY_MODAL_CAPTURE = 0x03
    OVERLAY_TOOLTIP       = 0x04
    OVERLAY_TOAST         = 0x05
end
"""
    OverlayKind
    OVERLAY_RECT
    OVERLAY_DROPDOWN
    OVERLAY_MODAL_CAPTURE
    OVERLAY_TOOLTIP
    OVERLAY_TOAST

Item kind (`UInt8` enum) stored inside [`OverlayItem`](@ref).
"""
OverlayKind, OVERLAY_RECT, OVERLAY_DROPDOWN, OVERLAY_MODAL_CAPTURE, OVERLAY_TOOLTIP, OVERLAY_TOAST

"""
    OverlayItem

Concrete `isbits` overlay draw/hit-test entry queued in [`OverlayQueue`](@ref).
"""
struct OverlayItem
    kind::OverlayKind
    layer::OverlayLayer
    id::WidgetID
    rect::Rect
    str_start::Int32
    str_count::Int32
    selected::Int32
    hovered::Int32
    item_h::Float32
    font_size::Float32
    color_bg::ColorRGBA
    color_border::ColorRGBA
end

const MENU_MAX_SUBMENU_DEPTH = Int32(4)
const MENU_STACK_CAP = Int32(5)
const MENU_LEVEL_INIT_CAP = 64
const CTX_TARGET_INIT_CAP = 64
const SUBMENU_HOVER_DELAY_S = 0.12f0

const MENU_ITEM_FLAG_SEPARATOR = 0x01
const MENU_ITEM_FLAG_DISABLED  = 0x02
const MENU_ITEM_FLAG_CHECKABLE = 0x04
const MENU_ITEM_FLAG_CHECKED   = 0x08
const MENU_ITEM_FLAG_SUBMENU   = 0x10

struct MenuItemMeta
    flags::UInt8
    icon::UInt8
    height::Float32
end

mutable struct MenuLevel
    id::WidgetID
    drop_id::WidgetID
    x::Float32
    y::Float32
    parent_x::Float32
    min_w::Float32
    prev_rect::Rect
    cur_y::Float32
    total_h::Float32
    hovered::Int32
    kb_idx::Int32
    kb_want_first::Bool
    item_count::Int32
    final_rect::Rect
    emit_ready::Bool
    labels::Vector{String}
    aux::Vector{String}
    meta::Vector{MenuItemMeta}
end

function MenuLevel(cap::Int = MENU_LEVEL_INIT_CAP)
    return MenuLevel(
        WIDGET_ID_NONE, WIDGET_ID_NONE,
        0.0f0, 0.0f0, 0.0f0, 180.0f0,
        Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0),
        0.0f0, 0.0f0,
        Int32(0), Int32(0), false, Int32(0),
        Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0), false,
        fill("", cap), fill("", cap),
        fill(MenuItemMeta(0x00, 0x00, 0.0f0), cap)
    )
end

mutable struct MenuChainState
    open_sub_ids::Vector{WidgetID}
    open_sub_rects::Vector{Rect}
    sub_hover_cand_id::WidgetID
    sub_hover_cand_depth::Int32
    sub_hover_s::Float32
    sub_close_s::Float32
    sub_opened_by_kb::Bool
    last_menu_mouse_x::Float32
    last_menu_mouse_y::Float32
    sub_touched_this_frame::Bool
    chain_closed_this_frame::Bool
    key_consumed::Bool
    esc_consumed::Bool
end

function MenuChainState()
    return MenuChainState(
        fill(WIDGET_ID_NONE, Int(MENU_MAX_SUBMENU_DEPTH)),
        fill(Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0), Int(MENU_STACK_CAP)),
        WIDGET_ID_NONE, Int32(0), 0.0f0, 0.0f0, false,
        0.0f0, 0.0f0, false, false, false, false
    )
end

"""
    OverlayQueue(cap::Int = 64, str_cap::Int = 256)

Double-buffered Z-layer overlay queue (`Z_POPUP`, `Z_MODAL`) for dropdowns, tooltips,
toasts, context menus, nested submenus, and modal input capture (`0 B/frame` steady-state).

# Stable fields

None. Widgets push overlays. `modal_active` is inspector state, not an application knob.

# Do not read or construct positionally

Item buffers and menu geometry are frame encoding. Do not build an `OverlayQueue` by field position.
"""
mutable struct OverlayQueue
    items::Vector{OverlayItem}
    count::Int32
    prev_items::Vector{OverlayItem}
    prev_count::Int32
    strings::Vector{String}
    aux_strings::Vector{String}
    item_meta::Vector{MenuItemMeta}
    str_count::Int32
    dropdown_owner::WidgetID
    dropdown_initial::Int32
    dropdown_frame::UInt32
    dropdown_first::Int32
    popover_owner::WidgetID
    popover_return::WidgetID
    popover_frame::UInt32
    pointer_hit_id::WidgetID
    modal_active::Bool
    ctx_menu_id::WidgetID
    ctx_menu_x::Float32
    ctx_menu_y::Float32
    ctx_menu_w::Float32
    ctx_menu_str_start::Int32
    ctx_menu_item_count::Int32
    ctx_menu_hovered::Int32
    ctx_menu_clicked_item::Int32
    menu_bar_open_id::WidgetID
    menu_bar_hovered_id::WidgetID
    menu_stack::Vector{MenuLevel}
    menu_depth::Int32
    menu_is_context::Bool
    bar_chain::MenuChainState
    ctx_chain::MenuChainState
    ctx_menu_emitted::Bool
    ctx_menu_prev_active::Bool
    menu_keys_captured::Bool
    ctx_target_ids::Vector{WidgetID}
    ctx_target_count::Int32
    prev_ctx_target_ids::Vector{WidgetID}
    prev_ctx_target_count::Int32
end

function OverlayQueue(cap::Int = 64, str_cap::Int = 256)
    empty_item = OverlayItem(
        OVERLAY_RECT, Z_BASE, WIDGET_ID_NONE, Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0),
        Int32(0), Int32(0), Int32(0), Int32(0),
        0.0f0, 15.0f0, ColorRGBA(0x00000000), ColorRGBA(0x00000000)
    )
    mstack = MenuLevel[MenuLevel() for _ in 1:Int(MENU_STACK_CAP)]
    return OverlayQueue(
        fill(empty_item, cap), Int32(0),
        fill(empty_item, cap), Int32(0),
        fill("", str_cap), fill("", str_cap),
        fill(MenuItemMeta(0x00, 0x00, 0.0f0), str_cap),
        Int32(0),
        WIDGET_ID_NONE, Int32(0), UInt32(0), Int32(1),
        WIDGET_ID_NONE, WIDGET_ID_NONE, UInt32(0),
        WIDGET_ID_NONE, false,
        WIDGET_ID_NONE, 0.0f0, 0.0f0, 180.0f0,
        Int32(0), Int32(0), Int32(0), Int32(0),
        WIDGET_ID_NONE, WIDGET_ID_NONE,
        mstack, Int32(0), false,
        MenuChainState(), MenuChainState(), false, false, false,
        fill(WIDGET_ID_NONE, CTX_TARGET_INIT_CAP), Int32(0),
        fill(WIDGET_ID_NONE, CTX_TARGET_INIT_CAP), Int32(0)
    )
end

function _overlay_record_ctx_target!(q::OverlayQueue, tsid::WidgetID)::Nothing
    tsid == WIDGET_ID_NONE && return nothing
    idx = Int(q.ctx_target_count) + 1
    if idx > length(q.ctx_target_ids)
        resize!(q.ctx_target_ids, max(idx, length(q.ctx_target_ids) * 2))
    end
    @inbounds q.ctx_target_ids[idx] = tsid
    q.ctx_target_count = Int32(idx)
    return nothing
end

@inline _active_menu_chain(q::OverlayQueue)::MenuChainState =
    q.menu_is_context ? q.ctx_chain : q.bar_chain

@inline _menu_bar_kb_blocked(q::OverlayQueue)::Bool =
    !q.menu_is_context && q.ctx_menu_prev_active

@inline function _menu_chain_begin_frame!(ch::MenuChainState)::Nothing
    ch.sub_touched_this_frame = false
    ch.chain_closed_this_frame = false
    ch.key_consumed = false
    ch.esc_consumed = false
    return nothing
end

@inline function _menu_reset_stack_emit!(q::OverlayQueue)::Nothing
    @inbounds for d in 1:Int(MENU_STACK_CAP)
        q.menu_stack[d].emit_ready = false
    end
    return nothing
end

"""
    overlay_hit_test(q::OverlayQueue, mp::Vec2) -> WidgetID

Return the topmost [`WidgetID`](@ref) from the previous frame's [`OverlayQueue`](@ref)
containing point `mp`, or [`WIDGET_ID_NONE`](@ref).
"""
function overlay_hit_test(q::OverlayQueue, mp::Vec2)::WidgetID
    n = Int(q.prev_count)
    n <= 0 && return WIDGET_ID_NONE
    for layer in (Z_MODAL, Z_POPUP, Z_BASE)
        @inbounds for i in n:-1:1
            item = q.prev_items[i]
            (item.kind == OVERLAY_TOAST || item.kind == OVERLAY_TOOLTIP) && continue
            if item.layer == layer && hit_test(item.rect, mp)
                return item.id
            end
        end
    end
    return WIDGET_ID_NONE
end

"""
    overlay_begin_frame!(q::OverlayQueue, mp::Vec2)

Reset `q` for the current frame and compute `pointer_captured` against previous-frame overlays.
"""
function overlay_begin_frame!(q::OverlayQueue, mp::Vec2)::Nothing
    q.pointer_hit_id = overlay_hit_test(q, mp)
    modal = false
    n = Int(q.prev_count)
    @inbounds for i in 1:n
        if q.prev_items[i].layer == Z_MODAL
            modal = true
            break
        end
    end
    q.modal_active = modal
    q.count = Int32(0)
    q.str_count = Int32(0)
    q.menu_bar_hovered_id = WIDGET_ID_NONE
    if q.menu_depth > Int32(0)
        _menu_clear_submenus!(_active_menu_chain(q))
        _menu_reset_stack_emit!(q)
    end
    q.menu_depth = Int32(0)
    _menu_chain_begin_frame!(q.bar_chain)
    _menu_chain_begin_frame!(q.ctx_chain)
    q.ctx_menu_prev_active = q.ctx_menu_emitted
    q.menu_keys_captured = q.ctx_menu_emitted ||
                           _menu_open_sub_count(q.bar_chain) > Int32(0) ||
                           _menu_open_sub_count(q.ctx_chain) > Int32(0)
    q.ctx_menu_emitted = false
    q.ctx_target_count = Int32(0)
    return nothing
end

"""
    overlay_end_frame_sync!(q::OverlayQueue)

Copy current-frame overlay items into `q.prev_items` for next-frame hit-testing (`0 B` allocation).
"""
function overlay_end_frame_sync!(q::OverlayQueue)::Nothing
    n = Int(q.count)
    if n > length(q.prev_items)
        resize!(q.prev_items, max(n, length(q.prev_items) * 2))
    end
    @inbounds for i in 1:n
        q.prev_items[i] = q.items[i]
    end
    q.prev_count = q.count
    tc = Int(q.ctx_target_count)
    if tc > length(q.prev_ctx_target_ids)
        resize!(q.prev_ctx_target_ids, max(tc, length(q.prev_ctx_target_ids) * 2))
    end
    @inbounds for i in 1:tc
        q.prev_ctx_target_ids[i] = q.ctx_target_ids[i]
    end
    q.prev_ctx_target_count = q.ctx_target_count
    return nothing
end

"""
    overlay_pointer_captured(q::OverlayQueue) -> Bool

Return `true` if an active popup or modal overlay captured the pointer at frame start (`0 B` allocation).
"""
@inline overlay_pointer_captured(q::OverlayQueue)::Bool =
    q.modal_active || q.pointer_hit_id != WIDGET_ID_NONE

function _overlay_push_item!(q::OverlayQueue, item::OverlayItem)::Nothing
    idx = Int(q.count) + 1
    if idx > length(q.items)
        resize!(q.items, max(idx, length(q.items) * 2))
    end
    @inbounds q.items[idx] = item
    q.count = Int32(idx)
    return nothing
end

function _overlay_push_str!(q::OverlayQueue, s::String, aux::String = "",
                            meta::MenuItemMeta = MenuItemMeta(0x00, 0x00, 0.0f0))::Int32
    idx = Int(q.str_count) + 1
    if idx > length(q.strings)
        old_len = length(q.strings)
        new_len = max(idx, old_len * 2)
        resize!(q.strings, new_len)
        resize!(q.aux_strings, new_len)
        resize!(q.item_meta, new_len)
        @inbounds for k in (old_len + 1):new_len
            q.strings[k] = ""
            q.aux_strings[k] = ""
            q.item_meta[k] = MenuItemMeta(0x00, 0x00, 0.0f0)
        end
    end
    @inbounds q.strings[idx] = s
    @inbounds q.aux_strings[idx] = aux
    @inbounds q.item_meta[idx] = meta
    q.str_count = Int32(idx)
    return Int32(idx)
end

"""
    overlay_push_rect!(q::OverlayQueue, layer::OverlayLayer, id::WidgetID, rect::Rect, bg::ColorRGBA, border::ColorRGBA)

Enqueue a solid/bordered overlay rectangle on `layer`.
"""
function overlay_push_rect!(q::OverlayQueue, layer::OverlayLayer, id::WidgetID, rect::Rect,
                            bg::ColorRGBA, border::ColorRGBA)::Nothing
    _overlay_push_item!(q, OverlayItem(
        OVERLAY_RECT, layer, id, rect,
        Int32(0), Int32(0), Int32(0), Int32(0),
        0.0f0, 15.0f0, bg, border
    ))
    return nothing
end

"""
    overlay_push_modal_capture!(q::OverlayQueue, id::WidgetID, rect::Rect)

Enqueue a `Z_MODAL` input-capture barrier blocking base-layer pointer hits.
"""
function overlay_push_modal_capture!(q::OverlayQueue, id::WidgetID, rect::Rect)::Nothing
    _overlay_push_item!(q, OverlayItem(
        OVERLAY_MODAL_CAPTURE, Z_MODAL, id, rect,
        Int32(0), Int32(0), Int32(0), Int32(0),
        0.0f0, 15.0f0, ColorRGBA(0x00000000), ColorRGBA(0x00000000)
    ))
    return nothing
end

function overlay_clear_modal_capture!(q::OverlayQueue, id::WidgetID)::Nothing
    w = 0
    cnt = Int(q.count)
    @inbounds for i in 1:cnt
        it = q.items[i]
        if !(it.kind == OVERLAY_MODAL_CAPTURE && it.layer == Z_MODAL && it.id == id)
            w += 1
            w != i && (q.items[w] = it)
        end
    end
    q.count = Int32(w)
    return nothing
end

"""
    overlay_push_dropdown!(q::OverlayQueue, layer::OverlayLayer, id::WidgetID, rect::Rect, options, selected, hovered, item_h, font_size, bg, border)

Enqueue a dropdown/context-menu popup list on `layer`.
"""
function overlay_push_dropdown!(q::OverlayQueue, layer::OverlayLayer, id::WidgetID, rect::Rect,
                                options::Vector{String}, selected::Int32, hovered::Int32,
                                item_h::Float32, font_size::Float32,
                                bg::ColorRGBA, border::ColorRGBA)::Nothing
    _push_dropdown_rows!(q, layer, id, rect, options, 1, length(options), selected,
                         hovered, item_h, font_size, bg, border)
end

function _push_dropdown_rows!(q::OverlayQueue, layer::OverlayLayer, id::WidgetID, rect::Rect,
                              options::Vector{String}, first::Int, n::Int,
                              selected::Int32, hovered::Int32, item_h::Float32,
                              font_size::Float32, bg::ColorRGBA, border::ColorRGBA)::Nothing
    start_idx = Int32(Int(q.str_count) + 1)
    @inbounds for i in 1:n
        _overlay_push_str!(q, options[first + i - 1], "")
    end
    _overlay_push_item!(q, OverlayItem(
        OVERLAY_DROPDOWN, layer, id, rect,
        start_idx, Int32(n), selected, hovered,
        item_h, font_size, bg, border
    ))
    return nothing
end

"""
    overlay_push_tooltip!(q::OverlayQueue, id::WidgetID, rect::Rect, text::String, font_size::Float32, bg::ColorRGBA, border::ColorRGBA)

Enqueue a `Z_POPUP` tooltip box with `text`.
"""
function overlay_push_tooltip!(q::OverlayQueue, id::WidgetID, rect::Rect,
                               text::String, font_size::Float32,
                               bg::ColorRGBA, border::ColorRGBA)::Nothing
    idx = _overlay_push_str!(q, text, "")
    _overlay_push_item!(q, OverlayItem(
        OVERLAY_TOOLTIP, Z_POPUP, id, rect,
        idx, Int32(1), Int32(0), Int32(0),
        0.0f0, font_size, bg, border
    ))
    return nothing
end

"""
    overlay_push_toast!(q::OverlayQueue, id::WidgetID, rect::Rect, text::String, font_size::Float32, bg::ColorRGBA, border::ColorRGBA)

Enqueue a `Z_POPUP` toast notification banner with `text`.
"""
function overlay_push_toast!(q::OverlayQueue, id::WidgetID, rect::Rect,
                             text::String, font_size::Float32,
                             bg::ColorRGBA, accent_border::ColorRGBA)::Nothing
    idx = _overlay_push_str!(q, text, "")
    _overlay_push_item!(q, OverlayItem(
        OVERLAY_TOAST, Z_POPUP, id, rect,
        idx, Int32(1), Int32(0), Int32(0),
        0.0f0, font_size, bg, accent_border
    ))
    return nothing
end

function _emit_layered_shadow!(list::DrawList, r::Rect, radius::Float32,
                               tk::ThemeTokens, level::ElevationLevel = ELEV_MD)::Nothing
    (level == ELEV_NONE || r.w <= 4.0f0 || r.h <= 4.0f0) && return nothing
    col, blur, _ = elevation_shadow(tk, level)
    (blur <= 0.0f0 || color_a(col) == 0x00) && return nothing
    s = blur / 8.0f0
    a = Float32(color_a(col))
    a1 = unsafe_trunc(UInt8, clamp(a * 0.3125f0 + 0.5f0, 0.0f0, 255.0f0))
    a2 = unsafe_trunc(UInt8, clamp(a * 0.625f0 + 0.5f0, 0.0f0, 255.0f0))
    draw!(list, RoundedRect(r.x - 4.0f0 * s, r.y - 2.0f0 * s, r.w + 10.0f0 * s, r.h + 12.0f0 * s, radius + 4.0f0 * s),
          Fill(with_alpha(col, a1)))
    draw!(list, RoundedRect(r.x - 2.0f0 * s, r.y, r.w + 6.0f0 * s, r.h + 8.0f0 * s, radius + 2.0f0 * s),
          Fill(with_alpha(col, a2)))
    draw!(list, RoundedRect(r.x + 1.0f0 * s, r.y + 2.0f0 * s, r.w + 2.0f0 * s, r.h + 4.0f0 * s, radius),
          Fill(col))
    return nothing
end

@inline function _emit_layered_shadow!(list::DrawList, r::Rect, radius::Float32)::Nothing
    return _emit_layered_shadow!(list, r, radius, theme_tokens(dark_theme()), ELEV_MD)
end

function _menu_clear_submenus_from!(ch::MenuChainState, start_sub_depth::Int32)::Nothing
    sd = max(Int(start_sub_depth), 1)
    @inbounds for k in sd:Int(MENU_MAX_SUBMENU_DEPTH)
        ch.open_sub_ids[k] = WIDGET_ID_NONE
        ch.open_sub_rects[k + 1] = Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    end
    if ch.sub_hover_cand_depth >= start_sub_depth
        ch.sub_hover_cand_id = WIDGET_ID_NONE
        ch.sub_hover_cand_depth = Int32(0)
        ch.sub_hover_s = 0.0f0
    end
    ch.sub_close_s = 0.0f0
    return nothing
end

function _menu_clear_submenus!(ch::MenuChainState)::Nothing
    _menu_clear_submenus_from!(ch, Int32(1))
    @inbounds ch.open_sub_rects[1] = Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    ch.sub_opened_by_kb = false
    return nothing
end

function _menu_open_sub_count(ch::MenuChainState)::Int32
    c = Int32(0)
    @inbounds for k in 1:Int(MENU_MAX_SUBMENU_DEPTH)
        ch.open_sub_ids[k] == WIDGET_ID_NONE && break
        c += Int32(1)
    end
    return c
end

function _menu_chain_hit_level(ch::MenuChainState, mp::Vec2)::Int32
    top = 1 + Int(_menu_open_sub_count(ch))
    @inbounds for d in top:-1:1
        r = ch.open_sub_rects[d]
        if r.w > 0.0f0 && hit_test(r, mp)
            return Int32(d)
        end
    end
    return Int32(0)
end

function _menu_chain_contains_id(q::OverlayQueue, id::WidgetID)::Bool
    id == WIDGET_ID_NONE && return false
    id == q.menu_bar_open_id && return true
    ch = q.bar_chain
    @inbounds for k in 1:Int(MENU_MAX_SUBMENU_DEPTH)
        ch.open_sub_ids[k] == id && return true
    end
    return false
end

function _menu_level_reset!(lvl::MenuLevel, id::WidgetID, drop_id::WidgetID,
                            x::Float32, y::Float32, parent_x::Float32, min_w::Float32,
                            prev_rect::Rect, kb_idx::Int32)::Nothing
    lvl.id = id
    lvl.drop_id = drop_id
    lvl.x = x
    lvl.y = y
    lvl.parent_x = parent_x
    lvl.min_w = min_w
    lvl.prev_rect = prev_rect
    lvl.cur_y = prev_rect.y + 4.0f0
    lvl.total_h = 0.0f0
    lvl.hovered = Int32(0)
    lvl.kb_idx = kb_idx
    lvl.item_count = Int32(0)
    lvl.final_rect = Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    lvl.emit_ready = false
    return nothing
end

function _menu_level_push!(lvl::MenuLevel, label::String, aux::String, meta::MenuItemMeta)::Int32
    idx = Int(lvl.item_count) + 1
    if idx > length(lvl.labels)
        old_len = length(lvl.labels)
        new_len = max(idx, old_len * 2)
        resize!(lvl.labels, new_len)
        resize!(lvl.aux, new_len)
        resize!(lvl.meta, new_len)
        @inbounds for k in (old_len + 1):new_len
            lvl.labels[k] = ""
            lvl.aux[k] = ""
            lvl.meta[k] = MenuItemMeta(0x00, 0x00, 0.0f0)
        end
    end
    @inbounds lvl.labels[idx] = label
    @inbounds lvl.aux[idx] = aux
    @inbounds lvl.meta[idx] = meta
    lvl.item_count = Int32(idx)
    return Int32(idx)
end

@inline function _menu_item_navigable(meta::MenuItemMeta)::Bool
    return (meta.flags & (MENU_ITEM_FLAG_SEPARATOR | MENU_ITEM_FLAG_DISABLED)) == 0x00
end

function _menu_level_required_width(lvl::MenuLevel, atlas::SDFFontAtlas, fs::Float32, min_w::Float32)::Float32
    cnt = Int(lvl.item_count)
    max_w = min_w
    @inbounds for i in 1:cnt
        m = lvl.meta[i]
        (m.flags & MENU_ITEM_FLAG_SEPARATOR) != 0x00 && continue
        lw = measure_text_width(atlas, lvl.labels[i], fs)
        hint = lvl.aux[i]
        hw = isempty(hint) ? 0.0f0 : (22.0f0 + measure_text_width(atlas, hint, max(fs - 1.0f0, 11.0f0)))
        extra = 0.0f0
        (m.flags & MENU_ITEM_FLAG_CHECKABLE) != 0x00 && (extra += 18.0f0)
        m.icon != 0x00 && (extra += 18.0f0)
        (m.flags & MENU_ITEM_FLAG_SUBMENU) != 0x00 && (extra += 18.0f0)
        req = lw + hw + extra + 28.0f0
        req > max_w && (max_w = req)
    end
    return max_w
end

function _menu_flush_chain!(q::OverlayQueue, is_context::Bool, viewport::Rect,
                            font_size::Float32, bg::ColorRGBA, border::ColorRGBA)::Nothing
    if is_context
        root = @inbounds q.menu_stack[1]
        _overlay_push_item!(q, OverlayItem(
            OVERLAY_MODAL_CAPTURE, Z_POPUP, root.id, viewport,
            Int32(0), Int32(0), Int32(0), Int32(0),
            0.0f0, 15.0f0, ColorRGBA(0x00000000), ColorRGBA(0x00000000)
        ))
    end
    @inbounds for d in 1:Int(MENU_STACK_CAP)
        lvl = q.menu_stack[d]
        if lvl.emit_ready && lvl.item_count > Int32(0)
            str_start = q.str_count + Int32(1)
            cnt = Int(lvl.item_count)
            for i in 1:cnt
                _overlay_push_str!(q, lvl.labels[i], lvl.aux[i], lvl.meta[i])
            end
            _overlay_push_item!(q, OverlayItem(
                OVERLAY_DROPDOWN, Z_POPUP, lvl.id, lvl.final_rect,
                str_start, lvl.item_count,
                Int32(0), lvl.hovered, 30.0f0,
                font_size, bg, border
            ))
            lvl.emit_ready = false
        end
    end
    return nothing
end

function _menu_required_width(q::OverlayQueue, atlas::SDFFontAtlas, fs::Float32, min_w::Float32)::Float32
    cnt = Int(q.ctx_menu_item_count)
    start_i = Int(q.ctx_menu_str_start)
    max_w = min_w
    @inbounds for i in 1:cnt
        idx = start_i + i - 1
        lw = measure_text_width(atlas, q.strings[idx], fs)
        hint = q.aux_strings[idx]
        hw = isempty(hint) ? 0.0f0 : (22.0f0 + measure_text_width(atlas, hint, max(fs - 1.0f0, 11.0f0)))
        req = lw + hw + 28.0f0
        req > max_w && (max_w = req)
    end
    return max_w
end

function _emit_overlay_rich_row!(list::DrawList, atlas::SDFFontAtlas, theme::Theme,
                                  row_r::Rect, row_h::Float32, font_size::Float32,
                                  txt::String, hint::String, meta::MenuItemMeta,
                                  dis::Bool, is_hov::Bool)::Nothing
    flags = meta.flags
    hov_fg = _contrast_on(theme.accent, theme.text)
    tcol = dis ? _dim_disabled(theme.text, true) : (is_hov ? hov_fg : theme.text)
    hcol = dis ? _dim_disabled(theme.text_muted, true) : (is_hov ? hov_fg : theme.text_muted)
    ccol = dis ? _dim_disabled(theme.text, true) : (is_hov ? hov_fg : theme.accent)
    lead_x = row_r.x + 10.0f0
    icon_sz = max(min(font_size, 14.0f0), 12.0f0)
    if (flags & MENU_ITEM_FLAG_CHECKABLE) != 0x00
        if (flags & MENU_ITEM_FLAG_CHECKED) != 0x00
            draw_icon!(list, ICON_CHECK, lead_x, row_r.y + (row_h - icon_sz) * 0.5f0, icon_sz, ccol)
        end
        lead_x += 18.0f0
    end
    if meta.icon != 0x00
        draw_icon!(list, IconKind(meta.icon), lead_x, row_r.y + (row_h - icon_sz) * 0.5f0, icon_sz, tcol)
        lead_x += 18.0f0
    end
    ty = row_r.y + (row_h - font_size * 1.15f0) * 0.5f0
    draw_sdf_text!(list, atlas, lead_x, ty, txt, font_size, tcol)
    if !isempty(hint)
        hfs = max(font_size - 1.0f0, 11.0f0)
        hw = measure_text_width(atlas, hint, hfs)
        hty = row_r.y + (row_h - hfs * 1.15f0) * 0.5f0
        right_pad = (flags & MENU_ITEM_FLAG_SUBMENU) != 0x00 ? 26.0f0 : 10.0f0
        draw_sdf_text!(list, atlas, max(row_r.x + row_r.w - hw - right_pad, lead_x),
                       hty, hint, hfs, hcol)
    end
    if (flags & MENU_ITEM_FLAG_SUBMENU) != 0x00
        chev_sz = 12.0f0
        draw_icon!(list, ICON_CHEVRON_RIGHT, row_r.x + row_r.w - 20.0f0,
                   row_r.y + (row_h - chev_sz) * 0.5f0, chev_sz, hcol)
    end
    return nothing
end

function _emit_overlay_dropdown!(list::DrawList, q::OverlayQueue, item::OverlayItem,
                                 atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = item.rect
    rr = RoundedRect(r.x, r.y, r.w, r.h, theme.radius_sm)
    draw!(list, rr, Fill(item.color_bg))
    draw!(list, rr, Stroke(item.color_border, 1.5f0))
    n = Int(item.str_count)
    start_i = Int(item.str_start)
    ih = item.item_h
    cur_y = r.y + 4.0f0
    @inbounds for i in 1:n
        meta = q.item_meta[start_i + i - 1]
        flags = meta.flags
        row_h = meta.height > 0.0f0 ? meta.height : ih
        if (flags & MENU_ITEM_FLAG_SEPARATOR) != 0x00
            ly = cur_y + row_h * 0.5f0
            draw!(list, Line(Vec2(r.x + 10.0f0, ly), Vec2(r.x + r.w - 10.0f0, ly)),
                  Stroke(theme.border, 1.0f0))
            cur_y += row_h
            continue
        end

        row_r = Rect(r.x + 4.0f0, cur_y, max(r.w - 8.0f0, 0.0f0), row_h)
        dis = (flags & MENU_ITEM_FLAG_DISABLED) != 0x00
        is_hov = !dis && (Int32(i) == item.hovered)
        is_sel = !dis && (Int32(i) == item.selected)
        if is_hov
            draw!(list, RoundedRect(row_r.x, row_r.y, row_r.w, row_r.h, 4.0f0),
                  Fill(with_alpha(theme.accent, 0xc0)))
        elseif is_sel
            draw!(list, RoundedRect(row_r.x, row_r.y, row_r.w, row_r.h, 4.0f0),
                  Fill(with_alpha(theme.surface_alt, 0xd0)))
        end

        txt = q.strings[start_i + i - 1]
        hint = q.aux_strings[start_i + i - 1]
        if flags == 0x00 && meta.icon == 0x00
            ty = row_r.y + (row_h - item.font_size * 1.15f0) * 0.5f0
            draw_sdf_text_ellipsis!(list, atlas, row_r.x + 10f0, ty, txt, item.font_size, theme.text, max(row_r.w - 20f0, 0f0))
            if !isempty(hint)
                hfs = max(item.font_size - 1.0f0, 11.0f0)
                hw = measure_text_width(atlas, hint, hfs)
                hty = row_r.y + (row_h - hfs * 1.15f0) * 0.5f0
                draw_sdf_text!(list, atlas, max(row_r.x + row_r.w - hw - 10.0f0, row_r.x + 10.0f0),
                               hty, hint, hfs, theme.text_muted)
            end
        else
            _emit_overlay_rich_row!(list, atlas, theme, row_r, row_h, item.font_size, txt, hint, meta, dis, is_hov)
        end
        cur_y += row_h
    end
    return nothing
end

"""
    emit_overlays!(list::DrawList, q::OverlayQueue, atlas::SDFFontAtlas, theme::Theme)
    emit_overlays!(list::DrawList, q::OverlayQueue, atlas::SDFFontAtlas, theme::Theme, tokens::ThemeTokens)

Emit all queued [`OverlayQueue`](@ref) items in Z-order (`Z_POPUP` then `Z_MODAL`) into `list`.
"""
function emit_overlays!(list::DrawList, q::OverlayQueue, atlas::SDFFontAtlas, theme::Theme, tokens::ThemeTokens)::Nothing
    cnt = Int(q.count)
    cnt <= 0 && return nothing
    reset_clip!(list)
    for layer in (Z_BASE, Z_POPUP, Z_MODAL)
        @inbounds for i in 1:cnt
            item = q.items[i]
            if item.layer == layer
                if item.kind == OVERLAY_RECT
                    rr = RoundedRect(item.rect.x, item.rect.y, item.rect.w, item.rect.h, theme.radius_sm)
                    draw!(list, rr, Fill(item.color_bg))
                    draw!(list, rr, Stroke(item.color_border, 1.5f0))
                elseif item.kind == OVERLAY_DROPDOWN
                    _emit_layered_shadow!(list, item.rect, theme.radius_sm, tokens, ELEV_MD)
                    _emit_overlay_dropdown!(list, q, item, atlas, theme)
                elseif item.kind == OVERLAY_TOOLTIP
                    _emit_layered_shadow!(list, item.rect, theme.radius_sm, tokens, ELEV_MD)
                    rr = RoundedRect(item.rect.x, item.rect.y, item.rect.w, item.rect.h, theme.radius_sm)
                    draw!(list, rr, Fill(item.color_bg))
                    draw!(list, rr, Stroke(item.color_border, 1.0f0))
                    txt = q.strings[Int(item.str_start)]
                    ty = item.rect.y + (item.rect.h - item.font_size * 1.15f0) * 0.5f0
                    draw_sdf_text!(list, atlas, item.rect.x + 10.0f0, ty, txt, item.font_size, theme.text)
                elseif item.kind == OVERLAY_TOAST
                    _emit_layered_shadow!(list, item.rect, theme.radius_sm, tokens, ELEV_MD)
                    rr = RoundedRect(item.rect.x, item.rect.y, item.rect.w, item.rect.h, theme.radius_sm)
                    draw!(list, rr, Fill(item.color_bg))
                    draw!(list, rr, Stroke(item.color_border, 1.2f0))
                    draw!(list, Rect(item.rect.x + 2.0f0, item.rect.y + 4.0f0, 4.0f0, max(item.rect.h - 8.0f0, 4.0f0)),
                          Fill(item.color_border))
                    txt = q.strings[Int(item.str_start)]
                    ty = item.rect.y + (item.rect.h - item.font_size * 1.15f0) * 0.5f0
                    draw_sdf_text!(list, atlas, item.rect.x + 12.0f0, ty, txt, item.font_size, theme.text)
                end
            end
        end
    end
    return nothing
end

@inline function emit_overlays!(list::DrawList, q::OverlayQueue, atlas::SDFFontAtlas, theme::Theme)::Nothing
    return emit_overlays!(list, q, atlas, theme, theme_tokens(theme))
end
