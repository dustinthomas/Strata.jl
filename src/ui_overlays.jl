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

"""
    OverlayQueue(cap::Int = 32, str_cap::Int = 128)

Double-buffered Z-layer overlay queue (`Z_POPUP`, `Z_MODAL`) for dropdowns, tooltips,
toasts, context menus, and modal input capture (`0 B/frame` steady-state).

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
    str_count::Int32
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
end

function OverlayQueue(cap::Int = 32, str_cap::Int = 128)
    empty_item = OverlayItem(
        OVERLAY_RECT, Z_BASE, WIDGET_ID_NONE, Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0),
        Int32(0), Int32(0), Int32(0), Int32(0),
        0.0f0, 15.0f0, ColorRGBA(0x00000000), ColorRGBA(0x00000000)
    )
    return OverlayQueue(
        fill(empty_item, cap), Int32(0),
        fill(empty_item, cap), Int32(0),
        fill("", str_cap), fill("", str_cap), Int32(0),
        WIDGET_ID_NONE, false,
        WIDGET_ID_NONE, 0.0f0, 0.0f0, 180.0f0,
        Int32(0), Int32(0), Int32(0), Int32(0),
        WIDGET_ID_NONE, WIDGET_ID_NONE
    )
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

function _overlay_push_str!(q::OverlayQueue, s::String, aux::String = "")::Int32
    idx = Int(q.str_count) + 1
    if idx > length(q.strings)
        old_len = length(q.strings)
        new_len = max(idx, old_len * 2)
        resize!(q.strings, new_len)
        resize!(q.aux_strings, new_len)
        @inbounds for k in (old_len + 1):new_len
            q.strings[k] = ""
            q.aux_strings[k] = ""
        end
    end
    @inbounds q.strings[idx] = s
    @inbounds q.aux_strings[idx] = aux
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
    n = length(options)
    start_idx = Int32(Int(q.str_count) + 1)
    @inbounds for i in 1:n
        _overlay_push_str!(q, options[i], "")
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

function _emit_overlay_dropdown!(list::DrawList, q::OverlayQueue, item::OverlayItem,
                                 atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = item.rect
    rr = RoundedRect(r.x, r.y, r.w, r.h, theme.radius_sm)
    draw!(list, rr, Fill(item.color_bg))
    draw!(list, rr, Stroke(item.color_border, 1.5f0))
    n = Int(item.str_count)
    start_i = Int(item.str_start)
    ih = item.item_h
    @inbounds for i in 1:n
        iy = r.y + Float32(i - 1) * ih + 4.0f0
        row_r = Rect(r.x + 4.0f0, iy, max(r.w - 8.0f0, 0.0f0), ih)
        if Int32(i) == item.hovered
            draw!(list, RoundedRect(row_r.x, row_r.y, row_r.w, row_r.h, 4.0f0),
                  Fill(with_alpha(theme.accent, 0xc0)))
        elseif Int32(i) == item.selected
            draw!(list, RoundedRect(row_r.x, row_r.y, row_r.w, row_r.h, 4.0f0),
                  Fill(with_alpha(theme.surface_alt, 0xd0)))
        end
        txt = q.strings[start_i + i - 1]
        hint = q.aux_strings[start_i + i - 1]
        ty = row_r.y + (ih - item.font_size * 1.15f0) * 0.5f0
        draw_sdf_text!(list, atlas, row_r.x + 10.0f0, ty, txt, item.font_size, theme.text)
        if !isempty(hint)
            hfs = max(item.font_size - 1.0f0, 11.0f0)
            hw = measure_text_width(atlas, hint, hfs)
            hty = row_r.y + (ih - hfs * 1.15f0) * 0.5f0
            draw_sdf_text!(list, atlas, max(row_r.x + row_r.w - hw - 10.0f0, row_r.x + 10.0f0),
                           hty, hint, hfs, theme.text_muted)
        end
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
