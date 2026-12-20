# Pure-Core Precision Controls & Instrumentation Widgets (`ui_spinbox!`, `ui_gauge!`, `ui_led!`, `ui_segmented!`).
# Zero I/O, zero C/FFI, zero Framebuffer, 0 B/frame steady-state, 100% --trim=safe.

"""
    SpinBoxState(initial::Float64 = 0.0; cap = 32, scientific = false)

Retained edit buffer and commit state for [`ui_spinbox!`](@ref).

# Stable fields

`editing` and `last_val` are the supported reads. The widget owns the draft buffer.

# Do not read or construct positionally

`tb` and `draft_dirty` are editor scratch. Do not build a `SpinBoxState` by field position.
"""
mutable struct SpinBoxState
    tb::TextBuffer
    editing::Bool
    draft_dirty::Bool
    last_val::Float64
end

function SpinBoxState(initial::Float64 = 0.0; cap::Int = 32, scientific::Bool = false)
    tb = TextBuffer(; capacity = cap)
    _format_f64_into_buf!(tb, initial, scientific)
    return SpinBoxState(tb, false, false, initial)
end

@inline function _buf_push!(tb::TextBuffer, b::UInt8)::Nothing
    len = Int(tb.len)
    len >= length(tb.bytes) && return nothing
    @inbounds tb.bytes[len + 1] = b
    tb.len = Int32(len + 1)
    return nothing
end

function _buf_push_uint!(tb::TextBuffer, v::Int64)::Nothing
    v == 0 && return _buf_push!(tb, UInt8('0'))
    d = Int64(1)
    while d <= div(v, 10)
        d *= 10
    end
    while d > 0
        _buf_push!(tb, UInt8('0') + UInt8(div(v, d)))
        v = rem(v, d)
        d = div(d, 10)
    end
    return nothing
end

"""Format Float64 into `tb.bytes` with 0 heap allocations (no Printf, trim-safe)."""
function _format_f64_into_buf!(tb::TextBuffer, val::Float64, scientific::Bool)::Nothing
    tb.len = Int32(0)
    tb.cursor = Int32(0)
    tb.sel_anchor = Int32(-1)
    edit_history_clear!(tb.history)
    if !isfinite(val)
        _buf_push!(tb, UInt8('0'))
        return nothing
    end
    if val < 0.0
        _buf_push!(tb, UInt8('-'))
        val = -val
    end
    if val == 0.0
        _buf_push!(tb, UInt8('0'))
        if scientific
            _buf_push!(tb, UInt8('.')); _buf_push!(tb, UInt8('0')); _buf_push!(tb, UInt8('0'))
            _buf_push!(tb, UInt8('e')); _buf_push!(tb, UInt8('+')); _buf_push!(tb, UInt8('0')); _buf_push!(tb, UInt8('0'))
        end
        tb.cursor = tb.len
        return nothing
    end
    use_sci = scientific || val < 1.0e-3 || val >= 1.0e5
    if use_sci
        e = floor(Int, log10(val))
        mant = val / (10.0 ^ e)
        ms = round(Int, mant * 100.0)
        if ms >= 1000
            ms = div(ms, 10); e += 1
        end
        _buf_push!(tb, UInt8('0') + UInt8(div(ms, 100)))
        _buf_push!(tb, UInt8('.'))
        _buf_push!(tb, UInt8('0') + UInt8(div(rem(ms, 100), 10)))
        _buf_push!(tb, UInt8('0') + UInt8(rem(ms, 10)))
        _buf_push!(tb, UInt8('e'))
        _buf_push!(tb, e >= 0 ? UInt8('+') : UInt8('-'))
        ea = abs(e)
        ea >= 100 && _buf_push!(tb, UInt8('0') + UInt8(div(ea, 100)))
        _buf_push!(tb, UInt8('0') + UInt8(div(rem(ea, 100), 10)))
        _buf_push!(tb, UInt8('0') + UInt8(rem(ea, 10)))
    else
        scaled = round(Int64, val * 1000.0)
        whole = div(scaled, Int64(1000))
        frac = rem(scaled, Int64(1000))
        _buf_push_uint!(tb, whole)
        if frac > 0
            _buf_push!(tb, UInt8('.'))
            d1 = div(frac, Int64(100))
            d2 = div(rem(frac, Int64(100)), Int64(10))
            d3 = rem(frac, Int64(10))
            _buf_push!(tb, UInt8('0') + UInt8(d1))
            if d2 != 0 || d3 != 0
                _buf_push!(tb, UInt8('0') + UInt8(d2))
                d3 != 0 && _buf_push!(tb, UInt8('0') + UInt8(d3))
            end
        end
    end
    tb.cursor = tb.len
    return nothing
end

function _parse_f64_exp(bytes::Vector{UInt8}, i::Int, n::Int)::Tuple{Int, Int, Bool}
    exp_sign = 1
    @inbounds if i <= n && bytes[i] == UInt8('-')
        exp_sign = -1; i += 1
    elseif i <= n && bytes[i] == UInt8('+')
        i += 1
    end
    exp_val = 0
    seen_edig = false
    @inbounds while i <= n && bytes[i] >= UInt8('0') && bytes[i] <= UInt8('9')
        seen_edig = true
        exp_val = exp_val * 10 + Int(bytes[i] - UInt8('0'))
        i += 1
    end
    return (exp_val * exp_sign, i, seen_edig)
end

"""Parse Float64 (including optional scientific notation `e`/`E`) from `bytes[1:len]` with 0 allocations."""
function _parse_f64_from_buf(bytes::Vector{UInt8}, len::Int32)::Tuple{Float64, Bool}
    n = min(Int(len), length(bytes))
    i = 1
    @inbounds while i <= n && bytes[i] == UInt8(' ')
        i += 1
    end
    i > n && return (0.0, false)
    sign = 1.0
    @inbounds if bytes[i] == UInt8('-')
        sign = -1.0; i += 1
    elseif bytes[i] == UInt8('+')
        i += 1
    end
    mant = 0.0
    frac_scale = 0.1
    seen_dot = false
    seen_digit = false
    @inbounds while i <= n
        b = bytes[i]
        if b >= UInt8('0') && b <= UInt8('9')
            seen_digit = true
            d = Float64(b - UInt8('0'))
            if !seen_dot
                mant = mant * 10.0 + d
            else
                mant += d * frac_scale
                frac_scale *= 0.1
            end
        elseif b == UInt8('.') && !seen_dot
            seen_dot = true
        else
            break
        end
        i += 1
    end
    !seen_digit && return (0.0, false)
    exp_val = 0
    @inbounds if i <= n && (bytes[i] == UInt8('e') || bytes[i] == UInt8('E'))
        exp_val, i, ok_exp = _parse_f64_exp(bytes, i + 1, n)
        !ok_exp && return (0.0, false)
    end
    @inbounds while i <= n && bytes[i] == UInt8(' ')
        i += 1
    end
    i <= n && return (0.0, false)
    res = sign * mant * (exp_val == 0 ? 1.0 : (10.0 ^ clamp(exp_val, -300, 300)))
    return isfinite(res) ? (res, true) : (0.0, false)
end

"""
    ui_icon!(ui::UIContext, icon::IconKind; size = 16.0f0, color = ui.theme.text, width = 0.0f0, height = 0.0f0)

Emit a non-interactive vector [`IconKind`](@ref) leaf node (`0 B` allocation).
"""
function ui_icon!(ui::UIContext, icon::IconKind; size::Float32 = 16.0f0,
                  color::ColorRGBA = ui.theme.text)::Nothing
    push_node!(ui.layout, _make_node(
        NODE_ICON; min_w = size, min_h = size, fixed_w = size, fixed_h = size,
        tb_idx = Int32(UInt8(icon)), font_size = size, color_text = color
    ))
    return nothing
end

@inline function _resolve_icon_button_metrics(ui::UIContext, sz::ControlSize)
    if sz != SIZE_MD || ui.tokens.density == DENSITY_STANDARD
        return _resolve_icon_button_metrics(ui.theme, sz)
    end
    m = density_metrics(ui)
    return (m.icon_size, m.button_h, m.button_h, ui.theme.radius_sm)
end

@inline function _resolve_icon_button_metrics(th::Theme, sz::ControlSize)::Tuple{Float32, Float32, Float32, Float32}
    # returns (icon_px, min_w, height, radius)
    if sz == SIZE_XS
        return (12.0f0, 26.0f0, 24.0f0, max(th.radius_sm * 0.75f0, 3.0f0))
    elseif sz == SIZE_SM
        return (14.0f0, 30.0f0, 28.0f0, th.radius_sm)
    elseif sz == SIZE_LG
        return (20.0f0, 42.0f0, 38.0f0, th.radius_md * 0.85f0)
    end
    return (16.0f0, 34.0f0, 30.0f0, th.radius_sm)
end

@inline function _resolve_icon_button_colors(th::Theme, tk::ThemeTokens, v::ControlVariant)::Tuple{ColorRGBA, ColorRGBA, ColorRGBA, ColorRGBA, ColorRGBA}
    if v == VARIANT_PRIMARY
        return (th.surface_alt, th.accent_hover, th.accent_active, th.border, th.text)
    end
    return _resolve_button_colors(th, tk, v)
end

@inline _resolve_icon_button_colors(th::Theme, v::ControlVariant) = _resolve_icon_button_colors(th, theme_tokens(th), v)

"""
    ui_icon_button!(ui::UIContext, id::WidgetID, icon::IconKind, label::String = ""; variant = VARIANT_PRIMARY, control_size = SIZE_MD, size = ..., min_w = ..., height = ..., weight = 0.0f0, text_align = isempty(label) ? TEXT_CENTER : TEXT_START) -> Bool

Emit a button displaying [`IconKind`](@ref) (with optional `label`) and return `true` on click (`0 B/frame`).
"""
function ui_icon_button!(ui::UIContext, id::WidgetID, icon::IconKind, label::String = "";
                         variant::ControlVariant = VARIANT_PRIMARY,
                         control_size::ControlSize = SIZE_MD,
                         size::Float32 = _resolve_icon_button_metrics(ui, control_size)[1],
                         min_w::Float32 = _resolve_icon_button_metrics(ui, control_size)[2],
                         height::Float32 = _resolve_icon_button_metrics(ui, control_size)[3],
                         weight::Float32 = 0.0f0,
                         text_align::TextAlign = isempty(label) ? TEXT_CENTER : TEXT_START)::Bool
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = _hit_visible(ui, prev, mp)
    clicked = false
    if hov
        ui.hot_id = sid
        ui_set_cursor!(ui, CURSOR_HAND)
        if ui.input.mouse_clicked
            ui.active_id = sid
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
            clicked = true
        end
    end
    foc = (ui.focus.focused_id == sid) && _keys_allowed(ui)
    if foc && !ui.overlays.menu_keys_captured && (ui.input.last_key == KEY_RETURN || ui.input.last_key == KEY_SPACE)
        clicked = true
    end
    pressed = hov && ui.input.mouse_down && (ui.active_id == sid || ui.active_id == WIDGET_ID_NONE)
    ht, at, moving = state_step_anim!(ui.store, sid, hov, pressed, ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    flags = (hov ? NODE_FLAG_HOVERED : 0x00) | (pressed ? NODE_FLAG_PRESSED : 0x00) | (foc && ui.focus.show_ring ? NODE_FLAG_FOCUSED : 0x00)
    tidx = push_str!(ui.layout, label)
    th = ui.theme
    bg, bg_hov, bg_act, bdr, txt = _resolve_icon_button_colors(th, ui.tokens, variant)
    fill = _lerp_rgba(_lerp_rgba(bg, bg_hov, ht), bg_act, at)
    bdr_eff = foc && ui.focus.show_ring ? th.border_focus : _lerp_rgba(bdr, with_alpha(bdr, 0xff), ht)
    rad = _resolve_icon_button_metrics(th, control_size)[4]
    push_node!(ui.layout, _make_node(
        NODE_ICON_BUTTON; flags = flags, text_align = _pack_text_align(text_align),
        id = sid, min_w = min_w, min_h = height,
        weight = weight, text_idx = tidx, tb_idx = Int32(UInt8(icon)),
        font_size = size, radius = rad,
        color_bg = fill, color_border = bdr_eff, color_text = txt
    ))
    return clicked
end

function _spinbox_step_mult(mod_mask::UInt16)::Float64
    (mod_mask & MOD_SHIFT) != UInt16(0) && return 10.0
    (mod_mask & MOD_CTRL) != UInt16(0) && return 0.1
    return 1.0
end

@inline function _spinbox_commit!(st::SpinBoxState, val::Float64, min_v::Float64,
                                  max_v::Float64, scientific::Bool)::Float64
    v = clamp(val, min_v, max_v)
    _format_f64_into_buf!(st.tb, v, scientific)
    st.last_val = v
    st.editing = false
    st.draft_dirty = false
    return v
end

function _spinbox_handle_keys!(st::SpinBoxState, ui::UIContext, out_val::Float64,
                               min_v::Float64, max_v::Float64, step::Float64,
                               scientific::Bool, live::Bool, hov::Bool)::Tuple{Float64, Bool}
    st.tb.blink_t += ui.dt
    ui.overlays.menu_keys_captured && return (out_val, false)
    committed = false
    k = ui.input.last_key
    if ui.input.wheel_y != 0.0f0 && hov
        dir = ui.input.wheel_y > 0.0f0 ? 1.0 : -1.0
        out_val = _spinbox_commit!(st, out_val + dir * step * _spinbox_step_mult(ui.input.key_mod), min_v, max_v, scientific)
        committed = true
    elseif k == KEY_UP || k == KEY_DOWN
        dir = k == KEY_UP ? 1.0 : -1.0
        out_val = _spinbox_commit!(st, out_val + dir * step * _spinbox_step_mult(ui.input.key_mod), min_v, max_v, scientific)
        committed = true
    elseif k == KEY_ESCAPE
        _format_f64_into_buf!(st.tb, out_val, scientific)
        st.editing = false; st.draft_dirty = false
        ui.focus.focused_id = WIDGET_ID_NONE
        ui.input.quit = false
    elseif k == KEY_RETURN
        parsed, ok = _parse_f64_from_buf(st.tb.bytes, st.tb.len)
        ok && (out_val = clamp(parsed, min_v, max_v); committed = true)
        out_val = _spinbox_commit!(st, out_val, min_v, max_v, scientific)
        ui.focus.focused_id = WIDGET_ID_NONE
    elseif text_buffer_handle_input!(st.tb, ui.input)
        st.editing = true
        st.draft_dirty = true
        if live
            parsed, ok = _parse_f64_from_buf(st.tb.bytes, st.tb.len)
            if ok
                out_val = clamp(parsed, min_v, max_v)
                st.last_val = out_val; st.draft_dirty = false; committed = true
            end
        end
    end
    return (out_val, committed)
end

# The pointer uses the previous resolved rectangle, just like the renderer.
@inline function _spinbox_side(r::Rect, mp::Vec2, horizontal::Bool, height::Float32)::Float32
    if horizontal
        w = _spinbox_side_width(r)
        return mp.x < r.x + w ? -1f0 : mp.x >= r.x + r.w - w ? 1f0 : 0f0
    end
    mp.x < r.x + r.w - clamp(height * 0.78f0, 18f0, 26f0) && return 0f0
    return mp.y < r.y + r.h * 0.5f0 ? 1f0 : -1f0
end

@inline function _spinbox_horizontal_flags(v::Float64, lo::Float64, hi::Float64, pressed::Bool)
    return SPIN_HORIZONTAL | (v <= lo ? SPIN_AT_MIN : 0x00) |
           (v >= hi ? SPIN_AT_MAX : 0x00) | (pressed ? NODE_FLAG_PRESSED : 0x00)
end

function _spinbox_pointer!(ui::UIContext, sid::WidgetID, st::SpinBoxState, side::Float32,
                           val::Float64, lo::Float64, hi::Float64, step::Float64,
                           scientific::Bool, horizontal::Bool)::Tuple{Float64, Bool}
    ui.hot_id = sid
    if horizontal && ((side < 0f0 && val <= lo) || (side > 0f0 && val >= hi))
        return (val, false)
    end
    ui_set_cursor!(ui, CURSOR_HAND)
    ui.input.mouse_clicked || return (val, false)
    ui.active_id = sid
    ui.focus.focused_id = sid
    ui.focus.clicked_any_focusable = true
    if side == 0f0
        st.editing = true
        text_buffer_select_all!(st.tb)
        return (val, false)
    end
    v = val + Float64(side) * step * _spinbox_step_mult(ui.input.key_mod)
    return (_spinbox_commit!(st, v, lo, hi, scientific), true)
end

"""
    ui_spinbox!(ui::UIContext, id::WidgetID, st::SpinBoxState, val::Float64, min_v::Float64, max_v::Float64; step = 1.0, units = "", scientific = false, live = false, horizontal = false, width = 180.0f0, height = 28.0f0, weight = 0.0f0) -> Tuple{Float64, Bool}

Emit a numeric spinbox with `+/-` steppers and keyboard editing (`0 B/frame`).
Set `horizontal = true` for full-height minus and plus buttons on either side of the editable value.
The controls dim at the bounds. Up and Down step the focused field.
`step` is a keyword, not a positional argument. The return is `(value, committed)`.
When `live = false`, edits commit on Enter/focus-loss (`Escape` cancels); when `live = true`, changes commit immediately.
"""
function ui_spinbox!(ui::UIContext, id::WidgetID, st::SpinBoxState, val::Float64,
                     min_v::Float64, max_v::Float64;
                     step::Float64 = 1.0, units::String = "",
                     scientific::Bool = false, live::Bool = false, horizontal::Bool = false,
                     width::Float32 = 180.0f0, height::Float32 = _control_height(ui, 28f0),
                     weight::Float32 = 0.0f0)::Tuple{Float64, Bool}
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = _hit_visible(ui, prev, mp)

    side = hov ? _spinbox_side(prev, mp, horizontal, height) : 0f0
    out_val = clamp(val, min_v, max_v)
    committed = false
    if !st.editing && val != st.last_val
        out_val = _spinbox_commit!(st, out_val, min_v, max_v, scientific)
    end

    if hov
        out_val, committed = _spinbox_pointer!(ui, sid, st, side, out_val, min_v, max_v, step, scientific, horizontal)
    end

    foc = (ui.focus.focused_id == sid) && _keys_allowed(ui)
    if foc
        out_val, kcom = _spinbox_handle_keys!(st, ui, out_val, min_v, max_v, step, scientific, live, hov)
        committed = committed || kcom
    elseif st.editing
        _format_f64_into_buf!(st.tb, out_val, scientific)
        st.editing = false; st.draft_dirty = false
    end

    tb_idx = push_text_buffer!(ui.layout, st.tb)
    u_idx = push_str!(ui.layout, units)
    th = ui.theme
    flags = (hov ? NODE_FLAG_HOVERED : 0x00) | (foc ? NODE_FLAG_FOCUSED : 0x00) | (st.draft_dirty ? NODE_FLAG_DRAFT : 0x00)
    if horizontal
        pressed = ui.active_id == sid && ui.input.mouse_down
        flags |= _spinbox_horizontal_flags(out_val, min_v, max_v, pressed)
        # Ignore repeated steps into a bound without changing text commit semantics.
        if ui.input.last_key == KEY_UP || ui.input.last_key == KEY_DOWN || ui.input.wheel_y != 0f0
            committed &= out_val != val
        end
    end
    push_node!(ui.layout, _make_node(
        NODE_SPINBOX; flags = flags, value = side, id = sid, min_w = width, min_h = height,
        weight = weight, text_idx = u_idx, tb_idx = tb_idx,
        font_size = th.font_sm, radius = th.radius_sm,
        color_bg = th.surface, color_border = th.border, color_text = th.text
    ))
    return (out_val, committed)
end

# ---------------------------------------------------------------------------
# M5-S4: Instrumentation Widgets (ui_gauge!, ui_led!, ui_segmented!)
# ---------------------------------------------------------------------------

"""
    ui_gauge!(ui::UIContext, id::WidgetID, val::Float64, cfg::GaugeConfig; width = 0.0f0, height = 64.0f0, weight = 0.0f0)

Emit an industrial bar/threshold gauge configured by `cfg` (`0 B/frame`).
"""
function ui_gauge!(ui::UIContext, id::WidgetID, val::Float64, cfg::GaugeConfig;
                   width::Float32 = 140.0f0, height::Float32 = 120.0f0, weight::Float32 = 0.0f0)::Nothing
    sid = _scoped_id(ui, id)
    idx = push_gauge_req!(ui.layout, GaugeRenderReq(val, cfg))
    push_node!(ui.layout, _make_node(
        NODE_GAUGE; id = sid, min_w = width, min_h = height,
        fixed_w = 0.0f0, fixed_h = 0.0f0, weight = weight, tb_idx = idx
    ))
    return nothing
end

function _gauge_layout(r::Rect, cfg::GaugeConfig, theme::Theme)
    has_lbl = ncodeunits(cfg.label) > 0
    label_fs = r.h < 105.0f0 ? 12.0f0 : clamp(theme.font_sm - 2.0f0, 12.0f0, 15.0f0)
    label_y = r.y + 6.0f0
    top_pad = has_lbl ? (label_fs * 1.25f0 + 10.0f0) : 8.0f0
    val_fs = r.h < 105.0f0 ? 12.0f0 : clamp(theme.font_sm - 2.0f0, 12.0f0, 15.0f0)
    bot_band = val_fs * 1.30f0 + 10.0f0
    val_y = r.y + r.h - bot_band + 3.0f0
    avail_h = max(r.h - top_pad - bot_band - 6.0f0, 18.0f0)
    rad = clamp(min((r.w - 22.0f0) * 0.44f0, avail_h / 1.58f0), 14.0f0, 76.0f0)
    thick = clamp(rad * 0.16f0, 3.0f0, 7.0f0)
    cx = r.x + r.w * 0.5f0
    cy = r.y + top_pad + rad + thick * 0.5f0 + 2.0f0
    return (cx = cx, cy = cy, rad = rad, thick = thick,
            label_fs = label_fs, label_y = label_y,
            val_fs = val_fs, val_y = val_y)
end

@inline function _gauge_readout_width(atlas::SDFFontAtlas, req::GaugeRenderReq,
                                      vfs::Float32, ufs::Float32)::Tuple{Float32, Float32}
    vw = req.cfg.scientific ?
        measure_sci_width(atlas, req.val, vfs) :
        measure_fixed2_width(atlas, Float32(req.val), vfs)
    uw = ncodeunits(req.cfg.units) > 0 ?
        (3.0f0 + measure_text_width(atlas, req.cfg.units, ufs)) : 0.0f0
    return (vw + uw, vw)
end

function _emit_gauge!(list::DrawList, atlas::SDFFontAtlas, theme::Theme, r::Rect, req::GaugeRenderReq)::Nothing
    (r.w <= 20.0f0 || r.h <= 20.0f0) && return nothing
    cfg = req.cfg
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_md), Fill(theme.surface))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, theme.radius_md), Stroke(theme.border, 1.0f0))

    span = max(cfg.max_val - cfg.min_val, 1e-12)
    raw_frac = Float32(clamp((req.val - cfg.min_val) / span, 0.0, 1.0))
    frac = isnan(raw_frac) ? 0.0f0 : raw_frac
    zcol = req.val >= cfg.fault_val ? theme.danger :
           (req.val >= cfg.warn_val ? theme.warning : theme.success)

    gl = _gauge_layout(r, cfg, theme)
    cx, cy, rad, thick = gl.cx, gl.cy, gl.rad, gl.thick

    # 240-degree sweep from +150 deg (bottom-left) clockwise to +390 deg (bottom-right)
    a0 = Float32(5.0 * pi / 6.0)
    sweep = Float32(4.0 * pi / 3.0)
    nseg = 24
    track_col = theme.surface_alt
    @inbounds for s in 1:nseg
        t0 = Float32(s - 1) / Float32(nseg)
        t1 = Float32(s) / Float32(nseg)
        ang0 = a0 + t0 * sweep
        ang1 = a0 + t1 * sweep
        x0 = cx + cos(ang0) * rad; y0 = cy + sin(ang0) * rad
        x1 = cx + cos(ang1) * rad; y1 = cy + sin(ang1) * rad
        col = t1 <= frac + 0.02f0 && frac > 0.001f0 ? zcol : track_col
        draw!(list, Line(x0, y0, x1, y1), Stroke(col, thick))
    end

    ang_n = a0 + frac * sweep
    nx = cx + cos(ang_n) * (rad * 0.80f0)
    ny = cy + sin(ang_n) * (rad * 0.80f0)
    draw!(list, Line(cx, cy, nx, ny), Stroke(theme.text, 2.0f0))
    draw!(list, Circle(cx, cy, max(thick * 0.65f0, 3.0f0)), Fill(zcol))

    # Centered numeric value + units readout
    vfs = gl.val_fs
    ufs = max(vfs - 1.0f0, 10.5f0)
    total_w, _ = _gauge_readout_width(atlas, req, vfs, ufs)
    if total_w > r.w - 14.0f0 && r.w > 24.0f0
        sc = (r.w - 16.0f0) / max(total_w, 1.0f0)
        vfs = clamp(vfs * sc, 10.5f0, gl.val_fs)
        ufs = max(vfs - 1.0f0, 10.0f0)
        total_w, _ = _gauge_readout_width(atlas, req, vfs, ufs)
    end
    rx0 = r.x + max((r.w - total_w) * 0.5f0, 6.0f0)
    vy = gl.val_y
    vx = cfg.scientific ?
        draw_sdf_sci!(list, atlas, rx0, vy, req.val, vfs, theme.text) :
        draw_sdf_fixed2!(list, atlas, rx0, vy, Float32(req.val), vfs, theme.text)
    if ncodeunits(cfg.units) > 0
        draw_sdf_text!(list, atlas, vx + 3.0f0, vy + (vfs - ufs) * 0.5f0, cfg.units, ufs, theme.text_muted)
    end
    if ncodeunits(cfg.label) > 0
        lw = measure_text_width(atlas, cfg.label, gl.label_fs; bold = true)
        draw_sdf_text!(list, atlas, r.x + max((r.w - lw) * 0.5f0, 6.0f0), gl.label_y,
                       cfg.label, gl.label_fs, theme.text_muted; bold = true)
    end
    return nothing
end

"""
    ui_led!(ui::UIContext, label::String, state::AnnunciatorState; size = 14.0f0, width = 0.0f0, height = 22.0f0, weight = 0.0f0)

Emit a status annunciator LED indicator with `label` (`0 B/frame`).
"""
function ui_led!(ui::UIContext, label::String, state::AnnunciatorState;
                 size::Float32 = 14.0f0, mono::Bool = false)::Nothing
    tidx = push_str!(ui.layout, label)
    flags = mono ? NODE_FLAG_MONO : 0x00
    push_node!(ui.layout, _make_node(
        NODE_LED; flags = flags, min_w = size + 16.0f0, min_h = size + 8.0f0,
        text_idx = tidx, tb_idx = Int32(UInt8(state)), font_size = size, color_text = ui.theme.text
    ))
    return nothing
end

function _emit_led!(list::DrawList, n::LayoutNode, lbl::String, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    dis = _node_disabled(n)
    st = AnnunciatorState(UInt8(n.tb_idx))
    dot_col = st == STATUS_OK ? theme.success :
              st == STATUS_WARN ? theme.warning :
              st == STATUS_FAULT ? theme.danger :
              st == STATUS_LOCKED ? theme.accent : theme.text_muted
    dot_col = _dim_disabled(dot_col, dis)
    rad = clamp(n.font_size * 0.42f0, 4.0f0, 10.0f0)
    cx = r.x + rad + 4.0f0
    cy = r.y + r.h * 0.5f0
    if st != STATUS_OFF
        draw!(list, Circle(cx, cy, rad + 3.0f0), Fill(with_alpha(dot_col, min(UInt8(64), UInt8(color_a(dot_col))))))
    end
    draw!(list, Circle(cx, cy, rad), Fill(dot_col))
    draw!(list, Circle(cx, cy, rad), Stroke(_dim_disabled(theme.border, dis), 1.0f0))
    if ncodeunits(lbl) > 0
        ty = r.y + (r.h - n.font_size * 1.15f0) * 0.5f0
        draw_sdf_text!(list, atlas, cx + rad + 7.0f0, ty, lbl, n.font_size, _dim_disabled(n.color_text, dis);
                       mono = (n.flags & NODE_FLAG_MONO) != 0x00)
    end
    return nothing
end

"""
    ui_segmented!(ui::UIContext, id::WidgetID, labels::Vector{String}, active::Int32; width = 0.0f0, height = 30.0f0, weight = 0.0f0) -> Int32

Emit a segmented pill selector and return the active 1-based index (`0 B/frame`).
"""
function ui_segmented!(ui::UIContext, id::WidgetID, labels::Vector{String}, active::Int32;
                       height::Float32 = _control_height(ui, 30f0), weight::Float32 = 0.0f0)::Int32
    n = length(labels)
    n <= 0 && return Int32(0)
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    hov = _hit_visible(ui, prev, mp)
    act = clamp(active, Int32(1), Int32(n))

    if hov
        ui.hot_id = sid
        ui_set_cursor!(ui, CURSOR_HAND)
        if ui.input.mouse_clicked && prev.w > 0.0f0
            ui.active_id = sid
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
            seg_w = prev.w / Float32(n)
            idx = clamp(unsafe_trunc(Int, floor((mp.x - prev.x) / seg_w)) + 1, 1, n)
            act = Int32(idx)
        end
    end
    foc = (ui.focus.focused_id == sid) && _keys_allowed(ui)
    if foc && !ui.overlays.menu_keys_captured
        if ui.input.last_key == KEY_LEFT
            act = act > Int32(1) ? (act - Int32(1)) : Int32(n)
        elseif ui.input.last_key == KEY_RIGHT
            act = act < Int32(n) ? (act + Int32(1)) : Int32(1)
        end
    end

    start_idx = Int32(ui.layout.str_count + Int32(1))
    @inbounds for i in 1:n
        push_str!(ui.layout, labels[i])
    end
    th = ui.theme
    ht, _, moving = state_step_anim!(ui.store, sid, hov, false, ui.dt, ui.frame_index, ui.tokens.anim_speed)
    moving && (ui.animating = true)
    flags = (hov ? NODE_FLAG_HOVERED : 0x00) | (foc && ui.focus.show_ring ? NODE_FLAG_FOCUSED : 0x00)
    push_node!(ui.layout, _make_node(
        NODE_SEGMENTED; flags = flags, id = sid, min_w = Float32(n) * 60.0f0, min_h = height,
        weight = weight, text_idx = start_idx, tb_idx = act, aux = Float32(n),
        font_size = th.font_sm, radius = th.radius_sm,
        color_bg = _lerp_rgba(th.surface_alt, th.surface, ht * 0.35f0),
        color_border = _lerp_rgba(th.border, th.border_focus, ht * 0.5f0)
    ))
    return act
end

function _emit_segmented!(list::DrawList, n::LayoutNode, buf::LayoutBuffer, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    cnt = Int(n.aux)
    (cnt <= 0 || r.w <= 4.0f0 || r.h <= 4.0f0) && return nothing
    dis = _node_disabled(n)
    act = Int(n.tb_idx)
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    seg_bg = color_a(n.color_bg) > 0x00 ? n.color_bg : theme.surface_alt
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, n.radius), Fill(_dim_disabled(seg_bg, dis)))
    seg_w = r.w / Float32(cnt)
    start_i = Int(n.text_idx)
    act_tcol = _contrast_on(theme.accent, rgba(255, 255, 255))
    @inbounds for i in 1:cnt
        sx = r.x + Float32(i - 1) * seg_w
        if i == act
            draw!(list, RoundedRect(sx + 2.0f0, r.y + 2.0f0, seg_w - 4.0f0, r.h - 4.0f0, max(n.radius - 1.0f0, 2.0f0)), Fill(_dim_disabled(theme.accent, dis)))
        elseif i > 1
            draw!(list, Line(sx, r.y + 4.0f0, sx, r.y + r.h - 4.0f0), Stroke(_dim_disabled(theme.border, dis), 1.0f0))
        end
        lbl = buf.strings[start_i + i - 1]
        tw = measure_text_width(atlas, lbl, n.font_size; bold = (i == act))
        tx = sx + max((seg_w - tw) * 0.5f0, 2.0f0)
        ty = r.y + (r.h - n.font_size * 1.15f0) * 0.5f0
        tcol = _dim_disabled(i == act ? act_tcol : theme.text, dis)
        draw_sdf_text!(list, atlas, tx, ty, lbl, n.font_size, tcol; bold = (i == act))
    end
    seg_bdr = foc ? theme.border_focus : (color_a(n.color_border) > 0x00 ? n.color_border : theme.border)
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, n.radius), Stroke(_dim_disabled(seg_bdr, dis), foc ? 2.0f0 : 1.0f0))
    return nothing
end

"""
    ui_knob!(ui::UIContext, id::WidgetID, value::Float32, min_v::Float32, max_v::Float32; label = "", units = "", size = 64.0f0, color = ui.theme.accent) -> Float32

Emit a rotary control knob adjusted by vertical dragging, arrow keys or Home/End (`Shift` for 0.2× fine control, `0 B/frame`).
"""
function ui_knob!(ui::UIContext, id::WidgetID, value::Float32, min_v::Float32, max_v::Float32;
                  label::String = "", units::String = "", size::Float32 = 64.0f0,
                  color::ColorRGBA = ui.theme.accent)::Float32
    sid = _scoped_id(ui, id)
    _register_focusable!(ui, sid)
    prev = widget_rect(ui, sid)
    mp = Vec2(ui.input.mouse_x, ui.input.mouse_y)
    span = max(max_v - min_v, 1.0f-6)
    val = clamp(value, min_v, max_v)

    slot = state_get_or_insert!(ui.store, sid, ui.frame_index)
    e = slot > Int32(0) ? (@inbounds ui.store.entries[slot]) : _empty_widget_entry()
    dragging = (e.flags & ENTRY_FLAG_DRAGGING) != UInt32(0)
    prev_y = e.drag_offset
    hov = _hit_visible(ui, prev, mp)
    if hov
        ui.hot_id = sid
        ui_set_cursor!(ui, CURSOR_VRESIZE)
        if ui.input.mouse_clicked
            ui.active_id = sid
            ui.focus.focused_id = sid
            ui.focus.clicked_any_focusable = true
            dragging = true
            prev_y = mp.y
        end
    end
    if dragging && ui.input.mouse_down && !ui_is_disabled(ui)
        ui.active_id = sid
        ui_set_cursor!(ui, CURSOR_VRESIZE)
        dy = prev_y - mp.y
        fine = (ui.input.key_mod & MOD_SHIFT) != UInt16(0) ? 0.2f0 : 1.0f0
        val = clamp(val + (dy / 140.0f0) * span * fine, min_v, max_v)
        prev_y = mp.y
    else
        dragging = false
    end
    new_flags = dragging ? (e.flags | ENTRY_FLAG_DRAGGING) : (e.flags & ~ENTRY_FLAG_DRAGGING)
    state_update_scroll!(ui.store, sid, e.scroll_x, e.scroll_y, prev_y, new_flags, ui.frame_index)

    foc = ui.focus.focused_id == sid && _keys_allowed(ui)
    if foc && !dragging && !ui.overlays.menu_keys_captured
        fine = (ui.input.key_mod & MOD_SHIFT) != 0
        val = _slider_key_value(ui.input.last_key, true, val, min_v, max_v, fine ? span * 0.2f0 : span, 0f0)
    end
    frac = clamp((val - min_v) / span, 0.0f0, 1.0f0)
    lidx = ncodeunits(label) > 0 ? push_str!(ui.layout, label) : Int32(0)
    uidx = ncodeunits(units) > 0 ? push_str!(ui.layout, units) : Int32(0)
    nflags = (hov ? NODE_FLAG_HOVERED : 0x00) | (foc && ui.focus.show_ring ? NODE_FLAG_FOCUSED : 0x00)
    push_node!(ui.layout, _make_node(
        NODE_KNOB; flags = nflags, id = sid, min_w = size + 12.0f0, min_h = size + 34.0f0,
        text_idx = lidx, tb_idx = uidx, font_size = size, value = val, aux = frac,
        color_bg = color, color_text = ui.theme.text
    ))
    return val
end

function _emit_knob!(list::DrawList, n::LayoutNode, buf::LayoutBuffer, atlas::SDFFontAtlas, theme::Theme, tokens::ThemeTokens)::Nothing
    r = n.rect
    (r.w <= 16.0f0 || r.h <= 16.0f0) && return nothing
    dis = _node_disabled(n)
    hov = !dis && (n.flags & NODE_FLAG_HOVERED) != 0x00
    lbl = _node_str(buf, n.text_idx)
    units = _node_str(buf, n.tb_idx)
    lfs = clamp(theme.font_sm - 2.0f0, 11.0f0, 14.0f0)
    top_pad = ncodeunits(lbl) > 0 ? (lfs * 1.25f0 + 4.0f0) : 4.0f0
    bot_pad = lfs * 1.25f0 + 4.0f0
    rad = clamp(min((r.w - 10.0f0) * 0.45f0, (r.h - top_pad - bot_pad) * 0.48f0), 12.0f0, 44.0f0)
    cx = r.x + r.w * 0.5f0
    cy = r.y + top_pad + rad
    if !dis && (n.flags & NODE_FLAG_FOCUSED) != 0
        draw!(list, Circle(cx, cy, rad + 3f0), Stroke(theme.border_focus, tokens.focus_ring_width))
    end
    if ncodeunits(lbl) > 0
        lw = measure_text_width(atlas, lbl, lfs)
        draw_sdf_text!(list, atlas, r.x + max((r.w - lw) * 0.5f0, 2.0f0), r.y + 1.0f0,
                       lbl, lfs, _dim_disabled(theme.text_muted, dis))
    end
    a0 = Float32(0.75 * pi)
    sweep = Float32(1.5 * pi)
    raw_frac = clamp(n.aux, 0.0f0, 1.0f0)
    frac = isnan(raw_frac) ? 0.0f0 : raw_frac
    acol = dis ? _dim_disabled(n.color_bg, true) : (hov ? theme.accent_hover : n.color_bg)
    thick = clamp(rad * 0.16f0, 3.0f0, 6.0f0)
    for s in 1:18
        t0 = Float32(s - 1) / 18.0f0
        t1 = Float32(s) / 18.0f0
        th0 = a0 + t0 * sweep; th1 = a0 + t1 * sweep
        col = t0 <= frac ? acol : _dim_disabled(theme.surface_alt, dis)
        draw!(list, Line(cx + cos(th0) * rad, cy + sin(th0) * rad, cx + cos(th1) * rad, cy + sin(th1) * rad), Stroke(col, thick))
    end
    draw!(list, Circle(cx, cy, rad * 0.68f0), Fill(_dim_disabled(theme.surface, dis)))
    draw!(list, Circle(cx, cy, rad * 0.68f0), Stroke(hov ? acol : _dim_disabled(theme.border, dis), 1.0f0))
    ang = a0 + frac * sweep
    tcol = _dim_disabled(theme.text, dis)
    draw!(list, Line(cx + cos(ang) * rad * 0.25f0, cy + sin(ang) * rad * 0.25f0,
                     cx + cos(ang) * rad * 0.62f0, cy + sin(ang) * rad * 0.62f0),
          Stroke(tcol, 2.0f0))
    vw = measure_fixed2_width(atlas, n.value, lfs)
    uw = ncodeunits(units) > 0 ? (3.0f0 + measure_text_width(atlas, units, lfs)) : 0.0f0
    rx = r.x + max((r.w - vw - uw) * 0.5f0, 2.0f0)
    ry = r.y + r.h - bot_pad + 2.0f0
    nx = draw_sdf_fixed2!(list, atlas, rx, ry, n.value, lfs, tcol)
    ncodeunits(units) > 0 && draw_sdf_text!(list, atlas, nx + 3.0f0, ry, units, lfs, _dim_disabled(theme.text_muted, dis))
    return nothing
end

# ---------------------------------------------------------------------------
# Standard Modal Dialogs & Calendar Date Picker (M12-S4, 0 B/frame)
# ---------------------------------------------------------------------------

@inline function _dialog_clear_widget!(ui::UIContext, wid::WidgetID)::Nothing
    wid.raw == UInt64(0) && return nothing
    ui.focus.focused_id == wid && (ui.focus.focused_id = WIDGET_ID_NONE)
    ui.focus.requested_focus == wid && (ui.focus.requested_focus = WIDGET_ID_NONE)
    slot = state_find_slot(ui.store, wid)
    slot > Int32(0) && state_update_rect!(ui.store, wid, Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0), ui.frame_index)
    return nothing
end

function _dialog_clear_open!(ui::UIContext, sid::WidgetID)::Nothing
    slot = state_find_slot(ui.store, sid)
    if slot > Int32(0)
        e = @inbounds ui.store.entries[slot]
        if (e.flags & ENTRY_FLAG_OPEN) != UInt32(0)
            state_update_scroll!(ui.store, sid, e.scroll_x, e.scroll_y, e.drag_offset,
                                 e.flags & ~ENTRY_FLAG_OPEN, ui.frame_index; target_y = e.scroll_target_y)
        end
    end
    return nothing
end

function _dialog_track_open!(ui::UIContext, sid::WidgetID, is_open::Bool)::Bool
    if !is_open
        _dialog_clear_open!(ui, sid)
        return false
    end
    slot = state_find_slot(ui.store, sid)
    was_open = false
    if slot > Int32(0)
        e = @inbounds ui.store.entries[slot]
        was_open = (e.flags & ENTRY_FLAG_OPEN) != UInt32(0) && (ui.frame_index - e.last_seen_frame) <= UInt32(1)
        state_update_scroll!(ui.store, sid, e.scroll_x, e.scroll_y, e.drag_offset,
                             e.flags | ENTRY_FLAG_OPEN, ui.frame_index; target_y = e.scroll_target_y)
    else
        state_update_scroll!(ui.store, sid, 0.0f0, 0.0f0, 0.0f0, ENTRY_FLAG_OPEN, ui.frame_index)
    end
    return !was_open
end

"""
    DialogLabels(; confirm = "OK", cancel = "Cancel", up = "Up", open = "Open",
                 save = "Save", select = "Select", directory = "Directory...",
                 filename = "File name...")

Reusable action labels and placeholders for [`ui_confirm_dialog!`](@ref),
[`ui_input_dialog!`](@ref) and [`ui_file_dialog!`](@ref). Supply translated
titles and prompts separately. Explicit `confirm_label` or `cancel_label`
keywords take priority over this set.
"""
Base.@kwdef struct DialogLabels
    confirm::String = "OK"
    cancel::String = "Cancel"
    up::String = "Up"
    open::String = "Open"
    save::String = "Save"
    select::String = "Select"
    directory::String = "Directory..."
    filename::String = "File name..."
end
const _DEFAULT_DIALOG_LABELS = DialogLabels()

"""
    ui_confirm_dialog!(ui::UIContext, id::WidgetID, is_open::Bool, title::String, message::String; labels = DialogLabels(), confirm_label = labels.confirm, cancel_label = labels.cancel, danger = false) -> Int32

Render a modal confirmation dialog when `is_open` is `true`, returning `Int32(1)` if confirmed,
`Int32(-1)` if cancelled/`Escape`, or `Int32(0)` while open (`0 B/frame`).
"""
function ui_confirm_dialog!(ui::UIContext, id::WidgetID, is_open::Bool, title::String, message::String;
                            labels::DialogLabels = _DEFAULT_DIALOG_LABELS,
                            confirm_label::String = labels.confirm, cancel_label::String = labels.cancel,
                            danger::Bool = false)::Int32
    sid = _scoped_id(ui, id)
    cancel_id = widget_id("dlg_cancel", id)
    ok_id = widget_id("dlg_ok", id)
    cancel_sid = _scoped_id(ui, cancel_id)
    ok_sid = _scoped_id(ui, ok_id)
    first_frame = _dialog_track_open!(ui, sid, is_open)
    if !is_open
        _dialog_clear_widget!(ui, cancel_sid)
        _dialog_clear_widget!(ui, ok_sid)
        return Int32(0)
    end
    if first_frame
        _dialog_clear_widget!(ui, cancel_sid)
        _dialog_clear_widget!(ui, ok_sid)
    end
    res = Int32(0)
    th = ui.theme
    close_req = begin_modal!(ui, id, title; width = 380.0f0, height = 210f0 + max(0f0, _control_height(ui, 34f0) - 34f0))
    ui_text_wrapped!(ui, message; width = 340.0f0, max_lines = 4)
    ui_spacer!(ui; weight = 1.0f0)
    begin_hstack!(ui; gap = 8.0f0, height = _control_height(ui, 34f0))
    ui_spacer!(ui; weight = 1.0f0)
    cancel_clicked = ui_button!(ui, cancel_id, cancel_label; min_w = 88.0f0, height = _control_height(ui, 32f0),
                                bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border,
                                border = th.border, text_color = th.text)
    ok_bg = danger ? th.danger : th.accent
    ok_clicked = ui_button!(ui, ok_id, confirm_label; min_w = 88.0f0, height = _control_height(ui, 32f0), bg = ok_bg)
    end_container!(ui)
    # Click arms below are mutation-equivalent: first-frame clears zero child rects and
    # focus before hit-testing, so a click cannot land until a later frame.
    if !first_frame
        cancel_clicked && (res = Int32(-1))
        ok_clicked && (res = Int32(1))
        res == Int32(0) && _keys_allowed(ui) && ui.input.last_key == KEY_RETURN && (res = Int32(1))
    end
    first_frame && danger && request_focus!(ui, cancel_id)
    end_modal!(ui)
    close_req && (res = Int32(-1))
    if res != Int32(0)
        _dialog_clear_open!(ui, sid)
        _dialog_clear_widget!(ui, cancel_sid)
        _dialog_clear_widget!(ui, ok_sid)
    end
    return res
end

"""
    ui_input_dialog!(ui::UIContext, id::WidgetID, is_open::Bool, title::String, prompt::String, buf::TextBuffer; labels = DialogLabels(), confirm_label = labels.confirm, cancel_label = labels.cancel) -> Int32

Render a modal single-line input dialog backed by `buf`, returning `Int32(1)` on OK/`Return`,
`Int32(-1)` on Cancel/`Escape`, or `Int32(0)` while open (`0 B/frame`).
"""
function ui_input_dialog!(ui::UIContext, id::WidgetID, is_open::Bool, title::String, prompt::String,
                          buf::TextBuffer; labels::DialogLabels = _DEFAULT_DIALOG_LABELS,
                          confirm_label::String = labels.confirm, cancel_label::String = labels.cancel)::Int32
    sid = _scoped_id(ui, id)
    in_id = widget_id("dlg_in", id)
    cancel_id = widget_id("dlg_icancel", id)
    ok_id = widget_id("dlg_iok", id)
    in_sid = _scoped_id(ui, in_id)
    cancel_sid = _scoped_id(ui, cancel_id)
    ok_sid = _scoped_id(ui, ok_id)
    first_frame = _dialog_track_open!(ui, sid, is_open)
    if !is_open
        _dialog_clear_widget!(ui, in_sid)
        _dialog_clear_widget!(ui, cancel_sid)
        _dialog_clear_widget!(ui, ok_sid)
        return Int32(0)
    end
    if first_frame
        _dialog_clear_widget!(ui, in_sid)
        _dialog_clear_widget!(ui, cancel_sid)
        _dialog_clear_widget!(ui, ok_sid)
        request_focus!(ui, in_id)
    end
    res = Int32(0)
    th = ui.theme
    close_req = begin_modal!(ui, id, title; width = 400.0f0, height = 225f0 + 2f0 * max(0f0, _control_height(ui, 34f0) - 34f0))
    ui_label!(ui, prompt; color = th.text_muted)
    ui_text_input!(ui, in_id, buf; width = 360.0f0, height = _control_height(ui, 36f0))
    ui_spacer!(ui; weight = 1.0f0)
    begin_hstack!(ui; gap = 8.0f0, height = _control_height(ui, 34f0))
    ui_spacer!(ui; weight = 1.0f0)
    cancel_clicked = ui_button!(ui, cancel_id, cancel_label; min_w = 88.0f0, height = _control_height(ui, 32f0),
                                bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border,
                                border = th.border, text_color = th.text)
    ok_clicked = ui_button!(ui, ok_id, confirm_label; min_w = 88.0f0, height = _control_height(ui, 32f0), bg = th.accent)
    end_container!(ui)
    # Click arms below are mutation-equivalent: first-frame clears zero child rects and
    # focus before hit-testing, so a click cannot land until a later frame.
    if !first_frame
        cancel_clicked && (res = Int32(-1))
        ok_clicked && (res = Int32(1))
        res == Int32(0) && _keys_allowed(ui) && ui.input.last_key == KEY_RETURN && (res = Int32(1))
    end
    end_modal!(ui)
    close_req && (res = Int32(-1))
    if res != Int32(0)
        _dialog_clear_open!(ui, sid)
        _dialog_clear_widget!(ui, in_sid)
        _dialog_clear_widget!(ui, cancel_sid)
        _dialog_clear_widget!(ui, ok_sid)
    end
    return res
end

"""
    DateValue(year::Int32, month::Int32, day::Int32)

Concrete `isbits` calendar date used by [`ui_date_picker!`](@ref).
"""
struct DateValue
    year::Int32
    month::Int32
    day::Int32
end

@inline function _days_in_month(y::Int32, m::Int32)::Int32
    (m == Int32(4) || m == Int32(6) || m == Int32(9) || m == Int32(11)) && return Int32(30)
    if m == Int32(2)
        leap = (y % Int32(4) == Int32(0) && y % Int32(100) != Int32(0)) || (y % Int32(400) == Int32(0))
        return leap ? Int32(29) : Int32(28)
    end
    return Int32(31)
end

const _MONTH_NAMES = ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")
const _DAY_LABELS = ("01","02","03","04","05","06","07","08","09","10","11","12","13","14","15","16","17","18","19","20","21","22","23","24","25","26","27","28","29","30","31")

"""
    ui_date_picker!(ui::UIContext, id::WidgetID, d::DateValue; width = 252.0f0) -> Tuple{DateValue, Bool}

Emit a compact calendar month grid for `d` with month navigation, returning `(new_date, changed)` (`0 B/frame`).
"""
function ui_date_picker!(ui::UIContext, id::WidgetID, d::DateValue;
                         width::Float32 = 252.0f0)::Tuple{DateValue, Bool}
    yr = d.year
    mo = clamp(d.month, Int32(1), Int32(12))
    dy = clamp(d.day, Int32(1), _days_in_month(yr, mo))
    chg = false
    th = ui.theme

    push_id!(ui, id.raw == UInt64(0) ? Int32(812) : unsafe_trunc(Int32, id.raw & 0x7fffffff))
    begin_vstack!(ui; id = id, gap = 4.0f0, padding = Edges(6.0f0), width = width)
    begin_hstack!(ui; gap = 4.0f0, height = 28.0f0, align = ALIGN_CENTER)
    if ui_button!(ui, widget_id("dp_prev"), "<"; min_w = 28.0f0, height = 24.0f0, font_size = th.font_sm,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border, border = th.border, text_color = th.text)
        mo -= Int32(1)
        mo < Int32(1) && (mo = Int32(12); yr -= Int32(1))
        dy = min(dy, _days_in_month(yr, mo))
        chg = true
    end
    ui_spacer!(ui; weight = 1.0f0)
    ui_metric!(ui, (@inbounds _MONTH_NAMES[mo]), Float32(yr); is_int = true, size_px = th.font_sm,
               label_color = th.text, value_color = th.text)
    ui_spacer!(ui; weight = 1.0f0)
    if ui_button!(ui, widget_id("dp_next"), ">"; min_w = 28.0f0, height = 24.0f0, font_size = th.font_sm,
                  bg = th.surface_alt, bg_hover = th.surface, bg_active = th.border, border = th.border, text_color = th.text)
        mo += Int32(1)
        mo > Int32(12) && (mo = Int32(1); yr += Int32(1))
        dy = min(dy, _days_in_month(yr, mo))
        chg = true
    end
    end_container!(ui)

    dim = _days_in_month(yr, mo)
    begin_grid!(ui, 7; gap = 2.0f0, padding = Edges(0.0f0))
    for day_i in Int32(1):dim
        sel = (day_i == dy)
        bg = sel ? th.accent : th.surface_alt
        bgh = sel ? th.accent_hover : th.surface
        bdr = sel ? th.border_focus : th.border
        tcol = sel ? _contrast_on(th.accent, th.text) : th.text
        if ui_button!(ui, widget_id(day_i), (@inbounds _DAY_LABELS[day_i]); min_w = 28.0f0, height = 26.0f0,
                      font_size = th.font_sm, bg = bg, bg_hover = bgh, border = bdr, text_color = tcol)
            dy = day_i
            chg = true
        end
    end
    end_container!(ui)
    end_container!(ui)
    pop_id!(ui)
    return (DateValue(yr, mo, dy), chg)
end
