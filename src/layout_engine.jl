# Flat 2-Pass Immediate-Mode Layout Solver & DrawList Emitter.
# Pure Core: concrete `isbits` LayoutNode arena, 0 heap allocations/frame,
# zero dynamic dispatch, and 100% --trim=safe.

@enum NodeKind::UInt8 begin
    NODE_HSTACK     = 0x01
    NODE_VSTACK     = 0x02
    NODE_ZSTACK     = 0x03
    NODE_PANEL      = 0x04
    NODE_LABEL      = 0x05
    NODE_BUTTON     = 0x06
    NODE_PROGRESS   = 0x07
    NODE_RECT       = 0x08
    NODE_SPACER     = 0x09
    NODE_METRIC     = 0x0a
    NODE_TEXT_INPUT = 0x0b
    NODE_SCROLL     = 0x0c
    NODE_SPLIT      = 0x0d
    NODE_CHECKBOX   = 0x0e
    NODE_TOGGLE     = 0x0f
    NODE_SLIDER     = 0x10
    NODE_DROPDOWN   = 0x11
    NODE_TAB_BAR    = 0x12
    NODE_PLOT       = 0x13
    NODE_MODAL      = 0x14
    NODE_IMAGE      = 0x15
    NODE_HEATMAP    = 0x16
    NODE_ICON       = 0x17
    NODE_ICON_BUTTON = 0x18
    NODE_SPINBOX    = 0x19
    NODE_GAUGE      = 0x1a
    NODE_LED        = 0x1b
    NODE_SEGMENTED  = 0x1c
    NODE_BAR        = 0x1d
    NODE_SECTION_HDR = 0x1e
    NODE_GRID       = 0x1f
    NODE_FORM       = 0x20
    NODE_TREE_ROW   = 0x21
    NODE_COLOR_PICKER = 0x22
    NODE_CODE_EDITOR = 0x23
    NODE_DOCK_SPACE = 0x24
    NODE_DOCK_PANE  = 0x25
    NODE_FREE_CANVAS = 0x26
    NODE_FREE_ITEM  = 0x27
    NODE_SEPARATOR  = 0x28
    NODE_BADGE      = 0x29
    NODE_RADIO      = 0x2a
    NODE_RANGE_SLIDER = 0x2b
    NODE_TEXT_WRAPPED = 0x2c
    NODE_POPOVER    = 0x2d
    NODE_KNOB       = 0x2e
    NODE_MARKDOWN   = 0x2f
    NODE_WRAP       = 0x30
    NODE_SPINNER    = 0x31
    NODE_GLASS_PANEL = 0x32
    NODE_CHIP       = 0x33
    NODE_BUTTON_GROUP = 0x34
    NODE_CARD       = 0x35
    NODE_TEXT_AREA  = 0x36
    NODE_TABLE      = 0x37
    NODE_TABLE_ROW  = 0x38
    NODE_TABLE_CELL = 0x39
end
"""
    NodeKind
    NODE_HSTACK
    NODE_VSTACK
    NODE_ZSTACK
    NODE_PANEL
    NODE_LABEL
    NODE_BUTTON
    NODE_PROGRESS
    NODE_RECT
    NODE_SPACER
    NODE_METRIC
    NODE_TEXT_INPUT
    NODE_SCROLL
    NODE_SPLIT
    NODE_CHECKBOX
    NODE_TOGGLE
    NODE_SLIDER
    NODE_DROPDOWN
    NODE_TAB_BAR
    NODE_PLOT
    NODE_MODAL
    NODE_IMAGE
    NODE_HEATMAP
    NODE_DOCK_SPACE
    NODE_DOCK_PANE
    NODE_FREE_CANVAS
    NODE_FREE_ITEM
    NODE_GLASS_PANEL

Layout node tag (`UInt8` enum) stored inside [`LayoutNode`](@ref).
"""
NodeKind, NODE_HSTACK, NODE_VSTACK, NODE_ZSTACK, NODE_PANEL,
NODE_LABEL, NODE_BUTTON, NODE_PROGRESS, NODE_RECT, NODE_SPACER, NODE_METRIC, NODE_TEXT_INPUT,
NODE_SCROLL, NODE_SPLIT, NODE_CHECKBOX, NODE_TOGGLE, NODE_SLIDER, NODE_DROPDOWN, NODE_TAB_BAR,
NODE_PLOT, NODE_MODAL, NODE_IMAGE, NODE_HEATMAP, NODE_DOCK_SPACE, NODE_DOCK_PANE,
NODE_FREE_CANVAS, NODE_FREE_ITEM, NODE_GLASS_PANEL

# Load-time ceiling of `NodeKind`. Values are contiguous from `NODE_HSTACK`, so the
# dev decoder accepts `UInt8(NODE_HSTACK):UInt8(_NODE_KIND_LAST)`. A kind appended
# to the enum raises this maximum and is accepted without a second edit.
const _NODE_KIND_LAST = maximum(instances(NodeKind))

const NODE_FLAG_FIELD      = UInt8(0x01) # NODE_VSTACK only
const NODE_FLAG_HOVERED    = UInt8(0x01)
const NODE_FLAG_PRESSED    = UInt8(0x02)
const NODE_FLAG_IS_INT     = UInt8(0x04)
const NODE_FLAG_MONO       = UInt8(0x04)
const NODE_FLAG_HAS_BORDER = UInt8(0x08)
const NODE_FLAG_CLIP       = UInt8(0x08)
const NODE_FLAG_FOCUSED    = UInt8(0x10)
const NODE_FLAG_CHECKED    = UInt8(0x20)
const NODE_FLAG_BOLD       = UInt8(0x20)
const NODE_FLAG_DRAFT      = UInt8(0x20)
const NODE_FLAG_VERTICAL   = UInt8(0x40)
const NODE_FLAG_ELLIPSIS   = UInt8(0x40)
const NODE_FLAG_OPEN       = UInt8(0x80)

const NODE_PAD_HIDDEN     = UInt8(0x01)
const NODE_PAD_EXPLICIT_W = UInt8(0x02)
const NODE_PAD_EXPLICIT_H = UInt8(0x04)
const NODE_PAD_DISABLED   = UInt8(0x08)

@inline _dim_disabled(c::ColorRGBA, dis::Bool)::ColorRGBA =
    dis ? with_alpha(c, UInt8(Int(color_a(c)) >> 1)) : c

const SPLIT_BAR_PX = 8.0f0

"""
    LayoutNode

Concrete `isbits` layout tree node stored in [`LayoutBuffer`](@ref) with flat parent/sibling/child indices.

`_pad` is frozen encoding (hidden, explicit width, explicit height, disabled). It is not a user knob and not spare padding.

# Stable fields

None for application code. The layout solver writes `rect` after the frame.

# Do not read or construct positionally

Do not build a `LayoutNode` by field position, and do not read `_pad` as a knob. Widgets go through `begin_*` and `ui_*`.
"""
struct LayoutNode
    kind::NodeKind
    align::Align
    flags::UInt8
    _pad::UInt8
    text_align::UInt8
    id::WidgetID
    parent::Int32
    first_child::Int32
    last_child::Int32
    next_sibling::Int32
    child_count::Int32
    min_w::Float32
    min_h::Float32
    fixed_w::Float32
    fixed_h::Float32
    weight::Float32
    gap::Float32
    padding::Edges
    text_idx::Int32
    tb_idx::Int32
    font_size::Float32
    radius::Float32
    value::Float32
    aux::Float32
    color_bg::ColorRGBA
    color_border::ColorRGBA
    color_text::ColorRGBA
    meas_w::Float32
    meas_h::Float32
    rect::Rect
end

@inline _node_disabled(n::LayoutNode)::Bool = (n._pad & NODE_PAD_DISABLED) != 0x00

@inline function _make_node(kind::NodeKind;
                            align::Align = ALIGN_STRETCH,
                            flags::UInt8 = UInt8(0),
                            text_align::UInt8 = _pack_text_align(TEXT_START),
                            id::WidgetID = WIDGET_ID_NONE,
                            min_w::Float32 = 0.0f0,
                            min_h::Float32 = 0.0f0,
                            fixed_w::Float32 = 0.0f0,
                            fixed_h::Float32 = 0.0f0,
                            weight::Float32 = 0.0f0,
                            gap::Float32 = 0.0f0,
                            padding::Edges = Edges(0.0f0),
                            text_idx::Int32 = Int32(0),
                            tb_idx::Int32 = Int32(0),
                            font_size::Float32 = 18.0f0,
                            radius::Float32 = 0.0f0,
                            value::Float32 = 0.0f0,
                            aux::Float32 = 0.0f0,
                            color_bg::ColorRGBA = ColorRGBA(0x00000000),
                            color_border::ColorRGBA = ColorRGBA(0x00000000),
                            color_text::ColorRGBA = ColorRGBA(0xffffffff))::LayoutNode
    return LayoutNode(
        kind, align, flags, 0x00, text_align, id,
        Int32(0), Int32(0), Int32(0), Int32(0), Int32(0),
        min_w, min_h, fixed_w, fixed_h, weight, gap, padding,
        text_idx, tb_idx, font_size, radius, value, aux,
        color_bg, color_border, color_text,
        0.0f0, 0.0f0, Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0)
    )
end

@inline function _with_pad(n::LayoutNode, pad::UInt8)::LayoutNode
    return LayoutNode(
        n.kind, n.align, n.flags, pad, n.text_align, n.id,
        n.parent, n.first_child, n.last_child, n.next_sibling, n.child_count,
        n.min_w, n.min_h, n.fixed_w, n.fixed_h, n.weight, n.gap, n.padding,
        n.text_idx, n.tb_idx, n.font_size, n.radius, n.value, n.aux,
        n.color_bg, n.color_border, n.color_text,
        n.meas_w, n.meas_h, n.rect
    )
end

@inline _node_hidden(n::LayoutNode)::Bool = (n._pad & NODE_PAD_HIDDEN) != 0x00

@inline function _with_parent(n::LayoutNode, parent::Int32)::LayoutNode
    return LayoutNode(
        n.kind, n.align, n.flags, n._pad, n.text_align, n.id,
        parent, n.first_child, n.last_child, n.next_sibling, n.child_count,
        n.min_w, n.min_h, n.fixed_w, n.fixed_h, n.weight, n.gap, n.padding,
        n.text_idx, n.tb_idx, n.font_size, n.radius, n.value, n.aux,
        n.color_bg, n.color_border, n.color_text,
        n.meas_w, n.meas_h, n.rect
    )
end

@inline function _with_next_sibling(n::LayoutNode, sib::Int32)::LayoutNode
    return LayoutNode(
        n.kind, n.align, n.flags, n._pad, n.text_align, n.id,
        n.parent, n.first_child, n.last_child, sib, n.child_count,
        n.min_w, n.min_h, n.fixed_w, n.fixed_h, n.weight, n.gap, n.padding,
        n.text_idx, n.tb_idx, n.font_size, n.radius, n.value, n.aux,
        n.color_bg, n.color_border, n.color_text,
        n.meas_w, n.meas_h, n.rect
    )
end

@inline function _with_child_added(p::LayoutNode, child_idx::Int32)::LayoutNode
    fc = p.first_child == Int32(0) ? child_idx : p.first_child
    return LayoutNode(
        p.kind, p.align, p.flags, p._pad, p.text_align, p.id,
        p.parent, fc, child_idx, p.next_sibling, p.child_count + Int32(1),
        p.min_w, p.min_h, p.fixed_w, p.fixed_h, p.weight, p.gap, p.padding,
        p.text_idx, p.tb_idx, p.font_size, p.radius, p.value, p.aux,
        p.color_bg, p.color_border, p.color_text,
        p.meas_w, p.meas_h, p.rect
    )
end

@inline function _with_meas(n::LayoutNode, w::Float32, h::Float32)::LayoutNode
    return LayoutNode(
        n.kind, n.align, n.flags, n._pad, n.text_align, n.id,
        n.parent, n.first_child, n.last_child, n.next_sibling, n.child_count,
        n.min_w, n.min_h, n.fixed_w, n.fixed_h, n.weight, n.gap, n.padding,
        n.text_idx, n.tb_idx, n.font_size, n.radius, n.value, n.aux,
        n.color_bg, n.color_border, n.color_text,
        w, h, n.rect
    )
end

@inline function _with_meas_and_value(n::LayoutNode, w::Float32, h::Float32, val::Float32)::LayoutNode
    return LayoutNode(
        n.kind, n.align, n.flags, n._pad, n.text_align, n.id,
        n.parent, n.first_child, n.last_child, n.next_sibling, n.child_count,
        n.min_w, n.min_h, n.fixed_w, n.fixed_h, n.weight, n.gap, n.padding,
        n.text_idx, n.tb_idx, n.font_size, n.radius, val, n.aux,
        n.color_bg, n.color_border, n.color_text,
        w, h, n.rect
    )
end

@inline function _with_rect(n::LayoutNode, r::Rect)::LayoutNode
    return LayoutNode(
        n.kind, n.align, n.flags, n._pad, n.text_align, n.id,
        n.parent, n.first_child, n.last_child, n.next_sibling, n.child_count,
        n.min_w, n.min_h, n.fixed_w, n.fixed_h, n.weight, n.gap, n.padding,
        n.text_idx, n.tb_idx, n.font_size, n.radius, n.value, n.aux,
        n.color_bg, n.color_border, n.color_text,
        n.meas_w, n.meas_h, r
    )
end

const GLASS_STYLE_CAPACITY = Int32(64)

"""
    LayoutBuffer(node_cap = 512, str_cap = 512, depth_cap = 64)

Preallocated flat arena of [`LayoutNode`](@ref)s and auxiliary widget payloads
used by the 2-pass layout solver (`0 B/frame` steady-state).

# Stable fields

None. The layout solver owns this arena. Widgets go through `begin_*` and `ui_*`.

# Do not read or construct positionally

Node, string, and request stacks are frame encoding. Do not read them and do not build a `LayoutBuffer` by field position. New state belongs in an internal side table, not a new field.
"""
mutable struct LayoutBuffer
    nodes::Vector{LayoutNode}
    count::Int32
    strings::Vector{String}
    str_count::Int32
    text_buffers::Vector{TextBuffer}
    tb_count::Int32
    parent_stack::Vector{Int32}
    stack_depth::Int32
    clip_stack::Vector{Rect}
    clip_depth::Int32
    emit_node_stack::Vector{Int32}
    emit_child_stack::Vector{Int32}
    plot_reqs::Vector{PlotRenderReq}
    plot_count::Int32
    image_texs::Vector{Texture2D}
    image_count::Int32
    heatmap_reqs::Vector{HeatmapRenderReq}
    heatmap_count::Int32
    gauge_reqs::Vector{GaugeRenderReq}
    gauge_count::Int32
    color_pickers::Vector{ColorPickerState}
    cp_count::Int32
    code_reqs::Vector{CodeEditorRenderReq}
    code_count::Int32
    dock_spaces::Vector{DockSpace}
    dock_count::Int32
    glass_styles::Vector{GlassStyle}
    glass_count::Int32
    glass_overflow_count::Int32
    breakpoint_queries::Vector{Tuple{WidgetID,Breakpoint,Breakpoints}}
    first_invalid::Int32
    reveal_invalid::Bool
    disabled_active::Bool
end

function LayoutBuffer(node_cap::Int = 512, str_cap::Int = 512, depth_cap::Int = 64;
                      glass_cap::Int = Int(GLASS_STYLE_CAPACITY))
    nodes = Vector{LayoutNode}(undef, node_cap)
    strings = fill("", str_cap)
    tbs = [TextBuffer(; capacity = 1) for _ in 1:64]
    pstack = zeros(Int32, depth_cap)
    cstack = fill(Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0), 32)
    enstack = zeros(Int32, depth_cap)
    ecstack = zeros(Int32, depth_cap)
    preqs = [PlotRenderReq(PlotState(), PlotSeriesView[], PlotConfig()) for _ in 1:8]
    itexs = Texture2D[]
    sizehint!(itexs, 8)
    hreqs = [HeatmapRenderReq(HeatmapState(1, 1), "", false) for _ in 1:8]
    greqs = [GaugeRenderReq(0.0, GaugeConfig()) for _ in 1:8]
    cpick = ColorPickerState[]
    sizehint!(cpick, 8)
    creqs = [CodeEditorRenderReq(CodeBuffer(""; capacity = 16), SYNTAX_NONE, false) for _ in 1:4]
    dspaces = DockSpace[]
    sizehint!(dspaces, 4)
    gstyles = fill(GlassStyle(), max(glass_cap, 0))
    queries = Tuple{WidgetID,Breakpoint,Breakpoints}[]
    sizehint!(queries, 8)
    return LayoutBuffer(nodes, Int32(0), strings, Int32(0), tbs, Int32(0),
                        pstack, Int32(0), cstack, Int32(0), enstack, ecstack,
                        preqs, Int32(0), itexs, Int32(0), hreqs, Int32(0),
                        greqs, Int32(0), cpick, Int32(0), creqs, Int32(0),
                        dspaces, Int32(0), gstyles, Int32(0), Int32(0), queries, Int32(0), false, false)
end

"""
    reset_layout_buffer!(buf::LayoutBuffer)

Reset all node, string, and auxiliary request counts in `buf` to zero (`0 B` allocation).
"""
@inline function reset_layout_buffer!(buf::LayoutBuffer)::Nothing
    buf.count = Int32(0)
    buf.str_count = Int32(0)
    buf.tb_count = Int32(0)
    buf.stack_depth = Int32(0)
    buf.clip_depth = Int32(0)
    buf.plot_count = Int32(0)
    buf.image_count = Int32(0)
    buf.heatmap_count = Int32(0)
    buf.gauge_count = Int32(0)
    buf.cp_count = Int32(0)
    buf.code_count = Int32(0)
    buf.dock_count = Int32(0)
    buf.glass_count = Int32(0)
    buf.glass_overflow_count = Int32(0)
    empty!(buf.breakpoint_queries)
    buf.first_invalid = Int32(0)
    buf.reveal_invalid = false
    buf.disabled_active = false
    return nothing
end

# Store a GlassStyle in the preallocated per-frame table (`0 B/frame`).
# Returns 0 on capacity overflow so callers deterministically fall back without resizing.
@inline function _push_glass_style!(buf::LayoutBuffer, style::GlassStyle)::Int32
    idx = Int(buf.glass_count) + 1
    if idx > length(buf.glass_styles)
        buf.glass_overflow_count += Int32(1)
        return Int32(0)
    end
    @inbounds buf.glass_styles[idx] = style
    buf.glass_count = Int32(idx)
    return Int32(idx)
end

"""
    push_dock_space!(buf::LayoutBuffer, ds::DockSpace) -> Int32

Register `ds` in `buf` for the current frame and return its 1-based slot index.
"""
function push_dock_space!(buf::LayoutBuffer, ds::DockSpace)::Int32
    idx = Int(buf.dock_count) + 1
    if idx > length(buf.dock_spaces)
        push!(buf.dock_spaces, ds)
    else
        @inbounds buf.dock_spaces[idx] = ds
    end
    buf.dock_count = Int32(idx)
    return Int32(idx)
end

function push_color_picker!(buf::LayoutBuffer, cp::ColorPickerState)::Int32
    idx = Int(buf.cp_count) + 1
    if idx > length(buf.color_pickers)
        push!(buf.color_pickers, cp)
    else
        @inbounds buf.color_pickers[idx] = cp
    end
    buf.cp_count = Int32(idx)
    return Int32(idx)
end

function push_code_req!(buf::LayoutBuffer, req::CodeEditorRenderReq)::Int32
    idx = Int(buf.code_count) + 1
    if idx > length(buf.code_reqs)
        old_len = length(buf.code_reqs)
        new_len = max(idx, old_len * 2)
        resize!(buf.code_reqs, new_len)
        @inbounds for k in (old_len + 1):new_len
            buf.code_reqs[k] = CodeEditorRenderReq(CodeBuffer(""; capacity = 16), SYNTAX_NONE, false)
        end
    end
    @inbounds buf.code_reqs[idx] = req
    buf.code_count = Int32(idx)
    return Int32(idx)
end

function push_gauge_req!(buf::LayoutBuffer, req::GaugeRenderReq)::Int32
    idx = Int(buf.gauge_count) + 1
    if idx > length(buf.gauge_reqs)
        old_len = length(buf.gauge_reqs)
        new_len = max(idx, old_len * 2)
        resize!(buf.gauge_reqs, new_len)
        @inbounds for k in (old_len + 1):new_len
            buf.gauge_reqs[k] = GaugeRenderReq(0.0, GaugeConfig())
        end
    end
    @inbounds buf.gauge_reqs[idx] = req
    buf.gauge_count = Int32(idx)
    return Int32(idx)
end

"""
    push_image_tex!(buf::LayoutBuffer, tex::Texture2D) -> Int32

Register [`Texture2D`](@ref) `tex` in `buf` for an image node and return its 1-based slot index.
"""
function push_image_tex!(buf::LayoutBuffer, tex::Texture2D)::Int32
    idx = Int(buf.image_count) + 1
    if idx > length(buf.image_texs)
        push!(buf.image_texs, tex)
    else
        @inbounds buf.image_texs[idx] = tex
    end
    buf.image_count = Int32(idx)
    return Int32(idx)
end

"""
    push_heatmap_req!(buf::LayoutBuffer, req::HeatmapRenderReq) -> Int32

Register [`HeatmapRenderReq`](@ref) `req` in `buf` and return its 1-based slot index.
"""
function push_heatmap_req!(buf::LayoutBuffer, req::HeatmapRenderReq)::Int32
    idx = Int(buf.heatmap_count) + 1
    if idx > length(buf.heatmap_reqs)
        old_len = length(buf.heatmap_reqs)
        new_len = max(idx, old_len * 2)
        resize!(buf.heatmap_reqs, new_len)
        @inbounds for k in (old_len + 1):new_len
            buf.heatmap_reqs[k] = HeatmapRenderReq(HeatmapState(1, 1), "", false)
        end
    end
    @inbounds buf.heatmap_reqs[idx] = req
    buf.heatmap_count = Int32(idx)
    return Int32(idx)
end

"""
    push_plot_req!(buf::LayoutBuffer, req::PlotRenderReq) -> Int32

Register [`PlotRenderReq`](@ref) `req` in `buf` and return its 1-based slot index.
"""
function push_plot_req!(buf::LayoutBuffer, req::PlotRenderReq)::Int32
    idx = Int(buf.plot_count) + 1
    if idx > length(buf.plot_reqs)
        old_len = length(buf.plot_reqs)
        new_len = max(idx, old_len * 2)
        resize!(buf.plot_reqs, new_len)
        @inbounds for k in (old_len + 1):new_len
            buf.plot_reqs[k] = PlotRenderReq(PlotState(), PlotSeriesView[], PlotConfig())
        end
    end
    @inbounds buf.plot_reqs[idx] = req
    buf.plot_count = Int32(idx)
    return Int32(idx)
end

"""
    push_text_buffer!(buf::LayoutBuffer, tb::TextBuffer) -> Int32

Register [`TextBuffer`](@ref) `tb` in `buf` and return its 1-based slot index.
"""
function push_text_buffer!(buf::LayoutBuffer, tb::TextBuffer)::Int32
    idx = Int(buf.tb_count) + 1
    if idx > length(buf.text_buffers)
        old_len = length(buf.text_buffers)
        new_len = max(idx, old_len * 2)
        resize!(buf.text_buffers, new_len)
        @inbounds for k in (old_len + 1):new_len
            buf.text_buffers[k] = TextBuffer(; capacity = 1)
        end
    end
    @inbounds buf.text_buffers[idx] = tb
    buf.tb_count = Int32(idx)
    return Int32(idx)
end

"""
    push_str!(buf::LayoutBuffer, s::String) -> Int32

Intern string `s` in `buf.strings` for the current frame and return its 1-based index.
"""
function push_str!(buf::LayoutBuffer, s::String)::Int32
    idx = Int(buf.str_count) + 1
    if idx > length(buf.strings)
        old_len = length(buf.strings)
        new_len = max(idx, old_len * 2)
        resize!(buf.strings, new_len)
        @inbounds for k in (old_len + 1):new_len
            buf.strings[k] = ""
        end
    end
    @inbounds buf.strings[idx] = s
    buf.str_count = Int32(idx)
    return Int32(idx)
end

"""
    push_node!(buf::LayoutBuffer, node::LayoutNode) -> Int32

Append `node` as a child of the current parent on `buf.parent_stack` and return its 1-based index.
"""
function push_node!(buf::LayoutBuffer, node::LayoutNode)::Int32
    idx = Int(buf.count) + 1
    if idx > length(buf.nodes)
        resize!(buf.nodes, max(idx, length(buf.nodes) * 2))
    end
    idx32 = Int32(idx)
    parent_idx = buf.stack_depth > Int32(0) ? (@inbounds buf.parent_stack[buf.stack_depth]) : Int32(0)
    @inbounds begin
        if parent_idx > Int32(0)
            p = buf.nodes[parent_idx]
            if p.last_child > Int32(0)
                buf.nodes[p.last_child] = _with_next_sibling(buf.nodes[p.last_child], idx32)
            end
            buf.nodes[parent_idx] = _with_child_added(p, idx32)
        end
        n = buf.disabled_active ? _with_pad(node, node._pad | NODE_PAD_DISABLED) : node
        buf.nodes[idx] = _with_parent(n, parent_idx)
    end
    buf.count = idx32
    return idx32
end

"""
    push_root_node!(buf::LayoutBuffer, node::LayoutNode) -> Int32

Append `node` directly under the root viewport node in `buf` and return its 1-based index.
"""
function push_root_node!(buf::LayoutBuffer, node::LayoutNode)::Int32
    idx = Int(buf.count) + 1
    if idx > length(buf.nodes)
        resize!(buf.nodes, max(idx, length(buf.nodes) * 2))
    end
    idx32 = Int32(idx)
    parent_idx = buf.count >= Int32(1) ? Int32(1) : Int32(0)
    @inbounds begin
        if parent_idx > Int32(0)
            p = buf.nodes[parent_idx]
            if p.last_child > Int32(0)
                buf.nodes[p.last_child] = _with_next_sibling(buf.nodes[p.last_child], idx32)
            end
            buf.nodes[parent_idx] = _with_child_added(p, idx32)
        end
        n = buf.disabled_active ? _with_pad(node, node._pad | NODE_PAD_DISABLED) : node
        buf.nodes[idx] = _with_parent(n, parent_idx)
    end
    buf.count = idx32
    return idx32
end

@inline function _push_parent!(buf::LayoutBuffer, idx::Int32)::Nothing
    d = Int(buf.stack_depth) + 1
    if d > length(buf.parent_stack)
        resize!(buf.parent_stack, max(d, length(buf.parent_stack) * 2))
    end
    @inbounds buf.parent_stack[d] = idx
    buf.stack_depth = Int32(d)
    return nothing
end

@inline function _pop_parent!(buf::LayoutBuffer)::Nothing
    if buf.stack_depth > Int32(0)
        buf.stack_depth -= Int32(1)
    end
    return nothing
end

"""
    UIContext(atlas::SDFFontAtlas, input::InputState; theme = default_theme(), node_cap = 512)

Central immediate-mode UI context holding the [`SDFFontAtlas`](@ref), [`InputState`](@ref),
[`Theme`](@ref), [`LayoutBuffer`](@ref), [`WidgetStateStore`](@ref), [`FocusState`](@ref),
[`OverlayQueue`](@ref), and [`DevState`](@ref).

# Stable fields

`atlas`, `input`, `theme`, `dt`, `viewport`, and `ui_scale` are the supported read surface. Drive the context through [`begin_frame!`](@ref), [`end_frame!`](@ref), and the `ui_*` / `begin_*` functions.

# Do not read or construct positionally

Stacks, scratch buffers, focus bookkeeping, and the remaining fields are frame encoding. Do not read them and do not build a `UIContext` by field position. New state belongs in an internal side table, not a new field.

# Examples
```jldoctest
julia> ui = UIContext(empty_sdf_atlas(), InputState());

julia> begin_frame!(ui, Rect(0f0, 0f0, 320f0, 240f0), 0.016f0);

julia> ui_label!(ui, "Hello Strata");

julia> list = DrawList(256); end_frame!(ui, list); length(list) >= 1
true
```
"""
mutable struct UIContext
    atlas::SDFFontAtlas
    input::InputState
    theme::Theme
    layout::LayoutBuffer
    store::WidgetStateStore
    focus::FocusState
    overlays::OverlayQueue
    id_stack::Vector{WidgetID}
    id_depth::Int32
    input_clip_stack::Vector{Rect}
    input_clip_depth::Int32
    frame_index::UInt32
    dt::Float32
    viewport::Rect
    hot_id::WidgetID
    active_id::WidgetID
    in_modal::Bool
    style_stack::Vector{Theme}
    style_depth::Int32
    form_label_stack::Vector{Float32}
    form_depth::Int32
    tree_depth::Int32
    dev::DevState
    cursor::CursorKind
    disabled_stack::Vector{Bool}
    disabled_len::Int32
    disabled_depth::Int32
    animating::Bool
    tooltip_hover_id::WidgetID
    tooltip_hover_s::Float32
    ui_scale::Float32
    drag::DragPayload
    drag_preview::String
    time_s::Float64
    tab_closed_idx::Int32
    tab_swap_from::Int32
    tab_swap_to::Int32
    ime_buf::Vector{UInt8}
    ime_len::Int32
    ime_cursor::Int32
    ime_sel_len::Int32
    ime_owner::WidgetID
    caret_rect::Rect
    caret_focused::Bool
    tokens::ThemeTokens
    tokens_stack::Vector{ThemeTokens}
end

function UIContext(
    atlas::SDFFontAtlas, input::InputState, theme::Theme, layout::LayoutBuffer,
    store::WidgetStateStore, focus::FocusState, overlays::OverlayQueue,
    id_stack::Vector{WidgetID}, id_depth::Int32,
    input_clip_stack::Vector{Rect}, input_clip_depth::Int32,
    frame_index::UInt32, dt::Float32, viewport::Rect,
    hot_id::WidgetID, active_id::WidgetID, in_modal::Bool,
    style_stack::Vector{Theme}, style_depth::Int32,
    form_label_stack::Vector{Float32}, form_depth::Int32, tree_depth::Int32,
    dev::DevState, cursor::CursorKind,
    disabled_stack::Vector{Bool}, disabled_len::Int32, disabled_depth::Int32,
    animating::Bool, tooltip_hover_id::WidgetID, tooltip_hover_s::Float32,
    ui_scale::Float32, drag::DragPayload, drag_preview::String,
    time_s::Float64, tab_closed_idx::Int32, tab_swap_from::Int32, tab_swap_to::Int32
)
    tk = theme_tokens(theme)
    return UIContext(
        atlas, input, theme, layout, store, focus, overlays,
        id_stack, id_depth, input_clip_stack, input_clip_depth,
        frame_index, dt, viewport, hot_id, active_id, in_modal,
        style_stack, style_depth, form_label_stack, form_depth, tree_depth,
        dev, cursor, disabled_stack, disabled_len, disabled_depth,
        animating, tooltip_hover_id, tooltip_hover_s, ui_scale, drag, drag_preview,
        time_s, tab_closed_idx, tab_swap_from, tab_swap_to,
        zeros(UInt8, 256), Int32(0), Int32(0), Int32(0), WIDGET_ID_NONE,
        Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0), false,
        tk, fill(tk, max(length(style_stack), 16))
    )
end

function UIContext(atlas::SDFFontAtlas, input::InputState;
                   theme::Theme = default_theme(), node_cap::Int = 512)
    tk = theme_tokens(theme)
    ui = UIContext(
        atlas, input, theme,
        LayoutBuffer(node_cap, node_cap, 64),
        WidgetStateStore(max(node_cap, 512)),
        FocusState(256),
        OverlayQueue(64, 256),
        fill(WIDGET_ID_NONE, 64), Int32(0),
        fill(Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0), 32), Int32(0),
        UInt32(0), 0.0f0, Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0),
        WIDGET_ID_NONE, WIDGET_ID_NONE, false,
        fill(theme, 16), Int32(0),
        fill(130.0f0, 8), Int32(0),
        Int32(0),
        DevState(),
        CURSOR_ARROW,
        fill(false, 32), Int32(0), Int32(0),
        false, WIDGET_ID_NONE, 0.0f0, 1.0f0,
        _empty_drag_payload(), "",
        0.0, Int32(0), Int32(0), Int32(0),
        zeros(UInt8, 256), Int32(0), Int32(0), Int32(0), WIDGET_ID_NONE,
        Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0), false,
        tk, fill(tk, 16)
    )
    _ui_frame_req_reset!(ui)
    return ui
end

mutable struct _UIFrameReqTable
    keys::Vector{UInt}
    req_now::Vector{Bool}
    req_after_ms::Vector{Int32}
    count::Int
end

const _UI_FRAME_REQ_TABLE = _UIFrameReqTable(
    zeros(UInt, _SIDE_TABLE_INIT_CAP),
    fill(false, _SIDE_TABLE_INIT_CAP),
    fill(Int32(-1), _SIDE_TABLE_INIT_CAP),
    0,
)

@inline function _ui_frame_req_find(k::UInt)::Int
    t = _UI_FRAME_REQ_TABLE
    keys = t.keys
    cap = length(keys)
    mask = cap - 1
    idx0 = Int(k & UInt(mask))
    @inbounds for _ in 1:cap
        tk = keys[idx0 + 1]
        tk == k && return idx0 + 1
        tk == UInt(0) && return 0
        idx0 = (idx0 + 1) & mask
    end
    return 0
end

function _ui_frame_req_grow!()::Nothing
    t = _UI_FRAME_REQ_TABLE
    old_keys = t.keys
    old_now = t.req_now
    old_after = t.req_after_ms
    old_cap = length(old_keys)
    new_cap = old_cap * 2
    new_mask = new_cap - 1
    new_keys = zeros(UInt, new_cap)
    new_now = fill(false, new_cap)
    new_after = fill(Int32(-1), new_cap)
    @inbounds for i in 1:old_cap
        k = old_keys[i]
        k == UInt(0) && continue
        idx0 = Int(k & UInt(new_mask))
        while new_keys[idx0 + 1] != UInt(0)
            idx0 = (idx0 + 1) & new_mask
        end
        new_keys[idx0 + 1] = k
        new_now[idx0 + 1] = old_now[i]
        new_after[idx0 + 1] = old_after[i]
    end
    t.keys = new_keys
    t.req_now = new_now
    t.req_after_ms = new_after
    return nothing
end

function _ui_frame_req_slot!(k::UInt)::Int
    t = _UI_FRAME_REQ_TABLE
    if t.count * 4 >= length(t.keys) * 3
        _ui_frame_req_grow!()
    end
    keys = t.keys
    cap = length(keys)
    mask = cap - 1
    idx0 = Int(k & UInt(mask))
    @inbounds for _ in 1:cap
        tk = keys[idx0 + 1]
        tk == k && return idx0 + 1
        if tk == UInt(0)
            keys[idx0 + 1] = k
            t.req_now[idx0 + 1] = false
            t.req_after_ms[idx0 + 1] = Int32(-1)
            t.count += 1
            return idx0 + 1
        end
        idx0 = (idx0 + 1) & mask
    end
    return 0
end

function _ui_frame_req_delete_at!(idx::Int)::Nothing
    t = _UI_FRAME_REQ_TABLE
    keys = t.keys
    req_now = t.req_now
    req_after_ms = t.req_after_ms
    cap = length(keys)
    mask = cap - 1
    hole0 = idx - 1
    curr0 = (hole0 + 1) & mask
    @inbounds while true
        tk = keys[curr0 + 1]
        tk == UInt(0) && break
        if _side_table_should_shift(hole0, curr0, tk, mask)
            keys[hole0 + 1] = tk
            req_now[hole0 + 1] = req_now[curr0 + 1]
            req_after_ms[hole0 + 1] = req_after_ms[curr0 + 1]
            hole0 = curr0
        end
        curr0 = (curr0 + 1) & mask
    end
    @inbounds begin
        keys[hole0 + 1] = UInt(0)
        req_now[hole0 + 1] = false
        req_after_ms[hole0 + 1] = Int32(-1)
    end
    t.count -= 1
    return nothing
end

@inline function _ui_frame_req_reset!(ui::UIContext)::Nothing
    idx = _ui_frame_req_find(_side_key(ui))
    idx > 0 && _ui_frame_req_delete_at!(idx)
    return nothing
end

@inline function _ui_frame_req_now(ui::UIContext)::Bool
    idx = _ui_frame_req_find(_side_key(ui))
    return idx > 0 ? (@inbounds _UI_FRAME_REQ_TABLE.req_now[idx]) : false
end

@inline function _ui_frame_req_after_ms(ui::UIContext)::Int32
    idx = _ui_frame_req_find(_side_key(ui))
    return idx > 0 ? (@inbounds _UI_FRAME_REQ_TABLE.req_after_ms[idx]) : Int32(-1)
end

"""
    constrained_rect(area, limits; width=area.w, height=area.h)

Clamp a preferred size to the limits and available space. Center it horizontally
and align it to the top. The result works with both DrawList and hit testing.
"""
function constrained_rect(area::Rect, limits::SizeLimits; width::Float32 = area.w, height::Float32 = area.h)::Rect
    aw = _wrap_nonneg(area.w)
    w = min(aw, clamp(_wrap_nonneg(width), limits.min_width, limits.max_width))
    h = min(_wrap_nonneg(area.h), clamp(_wrap_nonneg(height), limits.min_height, limits.max_height))
    return Rect(area.x + (aw - w) * 0.5f0, area.y, w, h)
end

@inline function _page_inset(r::Rect, edges::Edges)
    w, h = _wrap_nonneg(r.w), _wrap_nonneg(r.h)
    x, y = min(w, _wrap_nonneg(edges.left)), min(h, _wrap_nonneg(edges.top))
    return Rect(r.x + x, r.y + y, max(w - x - _wrap_nonneg(edges.right), 0f0),
                max(h - y - _wrap_nonneg(edges.bottom), 0f0))
end

"""
    page_geometry(viewport; reserved, padding, breakpoints, limits, width, height)

Return `(available, breakpoint, bounds)` as a named tuple. Remove persistent
navigation and overlay insets first. The remaining width selects either the
single padding value or one of four `Edges` ordered from small to wide.
Apply padding before centering the constrained page. All units are logical.
"""
function page_geometry(viewport::Rect; reserved::Edges = Edges(0f0),
                       padding::Union{Edges,NTuple{4,Edges}} = Edges(0f0),
                       breakpoints::Breakpoints = Breakpoints(), limits::SizeLimits = SizeLimits(),
                       width::Float32 = viewport.w, height::Float32 = viewport.h)
    available = _page_inset(viewport, reserved)
    breakpoint = width_class(available.w, breakpoints)
    pad = padding isa Edges ? padding : padding[Int(breakpoint) + 1]
    bounds = constrained_rect(_page_inset(available, pad), limits; width, height)
    return (; available, breakpoint, bounds)
end

@inline function _inset_rect(r::Rect, e::Edges)::Rect
    nx = r.x + e.left
    ny = r.y + e.top
    nw = max(r.w - e.left - e.right, 0.0f0)
    nh = max(r.h - e.top - e.bottom, 0.0f0)
    return Rect(nx, ny, nw, nh)
end

@inline function _align_cross(start::Float32, span::Float32, item::Float32, a::Align)::Tuple{Float32, Float32}
    if a == ALIGN_STRETCH
        return (start, span)
    elseif a == ALIGN_CENTER
        return (start + (span - item) * 0.5f0, min(item, span))
    elseif a == ALIGN_END
        return (start + max(span - item, 0.0f0), min(item, span))
    else
        return (start, min(item, span))
    end
end

@inline function _text_align_x(x0::Float32, avail_w::Float32, content_w::Float32, h::TextAlignH)::Float32
    if h == TEXT_ALIGN_END
        return x0 + max(avail_w - content_w, 0.0f0)
    elseif h == TEXT_ALIGN_CENTER
        return x0 + max(avail_w - content_w, 0.0f0) * 0.5f0
    end
    return x0
end

@inline function _text_align_y(y0::Float32, avail_h::Float32, content_h::Float32, v::TextAlignV)::Float32
    if v == TEXT_VALIGN_BOTTOM
        return y0 + max(avail_h - content_h, 0.0f0)
    elseif v == TEXT_VALIGN_CENTER
        return y0 + max(avail_h - content_h, 0.0f0) * 0.5f0
    end
    return y0
end

@inline function _text_input_dx(atlas::SDFFontAtlas, tb::TextBuffer, placeholder::String,
                                clip_w::Float32, font_size::Float32, ta_h::TextAlignH)::Float32
    ta_h == TEXT_ALIGN_START && return 0.0f0
    cw = (tb.len <= Int32(0) && !isempty(placeholder)) ?
         measure_text_width(atlas, placeholder, font_size) :
         measure_bytes_width(atlas, tb.bytes, tb.len, font_size)
    cw >= clip_w && return 0.0f0
    avail = clip_w - cw
    return ta_h == TEXT_ALIGN_END ? avail : avail * 0.5f0
end

@inline function _node_str(buf::LayoutBuffer, idx::Int32)::String
    return idx > Int32(0) ? (@inbounds buf.strings[idx]) : ""
end

@inline function _intersect_rect(a::Rect, b::Rect)::Rect
    x0 = max(a.x, b.x)
    y0 = max(a.y, b.y)
    x1 = min(a.x + a.w, b.x + b.w)
    y1 = min(a.y + a.h, b.y + b.h)
    return Rect(x0, y0, max(x1 - x0, 0.0f0), max(y1 - y0, 0.0f0))
end

function _push_clip!(list::DrawList, buf::LayoutBuffer, r::Rect)::Nothing
    d = Int(buf.clip_depth)
    eff = d > 0 ? _intersect_rect((@inbounds buf.clip_stack[d]), r) : r
    nd = d + 1
    if nd > length(buf.clip_stack)
        resize!(buf.clip_stack, max(nd, length(buf.clip_stack) * 2))
    end
    @inbounds buf.clip_stack[nd] = eff
    buf.clip_depth = Int32(nd)
    set_clip!(list, eff.x, eff.y, eff.w, eff.h)
    return nothing
end

function _pop_clip!(list::DrawList, buf::LayoutBuffer)::Nothing
    d = Int(buf.clip_depth)
    if d <= 1
        buf.clip_depth = Int32(0)
        reset_clip!(list)
    else
        nd = d - 1
        buf.clip_depth = Int32(nd)
        prev = @inbounds buf.clip_stack[nd]
        set_clip!(list, prev.x, prev.y, prev.w, prev.h)
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Pass 1: Bottom-Up Measurement Helpers
# ---------------------------------------------------------------------------

function _measure_tab_bar(n::LayoutNode, buf::LayoutBuffer, atlas::SDFFontAtlas)::Tuple{Float32, Float32}
    cnt = Int(n.tb_idx)
    cnt <= 0 && return (n.min_w, max(n.min_h, 36.0f0))
    closable = (n.flags & NODE_FLAG_CHECKED) != 0x00
    pad_w = closable ? 40.0f0 : 24.0f0
    total_w = 0.0f0
    start_i = Int(n.text_idx)
    @inbounds for i in 0:(cnt - 1)
        total_w += measure_text_width(atlas, buf.strings[start_i + i], n.font_size) + pad_w
    end
    total_w += 6.0f0 * Float32(max(cnt - 1, 0))
    return (max(n.min_w, total_w), max(n.min_h, 36.0f0))
end

@inline function _measure_slider(n::LayoutNode, buf::LayoutBuffer, atlas::SDFFontAtlas)::Tuple{Float32, Float32}
    if (n.flags & NODE_FLAG_VERTICAL) != 0x00
        lbl = _node_str(buf, n.text_idx)
        val_fs = max(n.font_size - 1.0f0, 10.0f0)
        lw = ncodeunits(lbl) > 0 ? (measure_text_width(atlas, lbl, val_fs) + 8.0f0) : 0.0f0
        return (max(n.min_w, max(44.0f0, lw)), max(n.min_h, 120.0f0))
    end
    return (max(n.min_w, 160.0f0), max(n.min_h, 40.0f0))
end

function _measure_leaf(n::LayoutNode, buf::LayoutBuffer, atlas::SDFFontAtlas, theme::Theme)::Tuple{Float32, Float32}
    k = n.kind
    if k == NODE_LABEL
        tw = measure_text_width(atlas, _node_str(buf, n.text_idx), n.font_size;
                                mono = (n.flags & NODE_FLAG_MONO) != 0x00,
                                bold = (n.flags & NODE_FLAG_BOLD) != 0x00, tracking = n.gap)
        return (tw, _line_height(n, 1.25f0))
    elseif k == NODE_BUTTON
        isz = clamp(n.font_size * 0.85f0, 12.0f0, 20.0f0)
        icon_w = n.tb_idx > Int32(0) ? (isz + 6.0f0) : 0.0f0
        tw = measure_text_width(atlas, _node_str(buf, n.text_idx), n.font_size) + 28.0f0 + icon_w
        return (max(n.min_w, tw), n.min_h)
    elseif k == NODE_METRIC
        lw = measure_text_width(atlas, _node_str(buf, n.text_idx), n.font_size)
        return (lw + n.font_size * 4.5f0, n.font_size * 1.3f0)
    elseif k == NODE_PROGRESS
        return (max(n.min_w, 80.0f0), n.min_h)
    elseif k == NODE_TEXT_INPUT || k == NODE_TEXT_AREA
        return (max(n.min_w, 120.0f0), n.min_h)
    elseif k == NODE_CHECKBOX
        tw = measure_text_width(atlas, _node_str(buf, n.text_idx), n.font_size)
        return (max(n.min_w, 28.0f0 + tw + 8.0f0), max(n.min_h, 28.0f0))
    elseif k == NODE_TOGGLE
        tw = measure_text_width(atlas, _node_str(buf, n.text_idx), n.font_size)
        return (max(n.min_w, 52.0f0 + tw + 8.0f0), max(n.min_h, 28.0f0))
    elseif k == NODE_SLIDER
        return _measure_slider(n, buf, atlas)
    elseif k == NODE_DROPDOWN
        return (max(n.min_w, 160.0f0), max(n.min_h, 36.0f0))
    elseif k == NODE_TAB_BAR
        return _measure_tab_bar(n, buf, atlas)
    elseif k == NODE_PLOT
        return (max(n.min_w, 240.0f0), max(n.min_h, 160.0f0))
    elseif k == NODE_HEATMAP
        return (max(n.min_w, 160.0f0), max(n.min_h, 120.0f0))
    elseif k == NODE_ICON_BUTTON
        lbl = _node_str(buf, n.text_idx)
        lw = ncodeunits(lbl) > 0 ? (measure_text_width(atlas, lbl, 14.0f0) + 14.0f0) : 0.0f0
        icon_w = n.tb_idx > Int32(0) ? (n.font_size + 16.0f0) : 8.0f0
        return (max(n.min_w, icon_w + lw), n.min_h)
    elseif k == NODE_SPINBOX
        return (max(n.min_w, 130.0f0), n.min_h)
    elseif k == NODE_GAUGE
        return (max(n.min_w, 130.0f0), max(n.min_h, 110.0f0))
    elseif k == NODE_LED
        tw = measure_text_width(atlas, _node_str(buf, n.text_idx), n.font_size;
                                mono = (n.flags & NODE_FLAG_MONO) != 0x00)
        return (max(n.min_w, n.font_size + 10.0f0 + tw), max(n.min_h, n.font_size + 8.0f0))
    elseif k == NODE_SEGMENTED
        cnt = Int(n.aux)
        max_seg = 0.0f0
        start_i = Int(n.text_idx)
        @inbounds for i in 0:(cnt - 1)
            sw = measure_text_width(atlas, buf.strings[start_i + i], n.font_size; bold = true) + 24.0f0
            sw > max_seg && (max_seg = sw)
        end
        return (max(n.min_w, max_seg * Float32(cnt)), n.min_h)
    elseif k == NODE_SECTION_HDR
        tw = measure_text_width(atlas, _node_str(buf, n.text_idx), n.font_size; bold = true)
        return (max(n.min_w, 28.0f0 + tw), max(n.min_h, 30.0f0))
    elseif k == NODE_TREE_ROW
        tw = measure_text_width(atlas, _node_str(buf, n.text_idx), n.font_size)
        return (max(n.min_w, n.aux * 16.0f0 + 44.0f0 + tw), max(n.min_h, 26.0f0))
    elseif k == NODE_COLOR_PICKER
        return (max(n.min_w, 180.0f0), max(n.min_h, 140.0f0))
    elseif k == NODE_CODE_EDITOR
        return (max(n.min_w, 240.0f0), max(n.min_h, 160.0f0))
    else
        return _measure_ext_leaf(n, buf, atlas, theme)
    end
end

function _measure_ext_leaf(n::LayoutNode, buf::LayoutBuffer, atlas::SDFFontAtlas, theme::Theme)::Tuple{Float32, Float32}
    k = n.kind
    if k == NODE_SEPARATOR
        vert = (n.flags & NODE_FLAG_VERTICAL) != 0x00
        has_lbl = ncodeunits(_node_str(buf, n.text_idx)) > 0
        return vert ? (max(n.min_w, 8.0f0), max(n.min_h, 20.0f0)) : (max(n.min_w, 40.0f0), max(n.min_h, has_lbl ? n.font_size * 1.3f0 : 10.0f0))
    elseif k == NODE_BADGE
        tw = measure_text_width(atlas, _node_str(buf, n.text_idx), n.font_size; bold = true)
        isz = clamp(n.font_size * 0.9f0, 10.0f0, 18.0f0)
        icon_w = n.tb_idx > Int32(0) ? (isz + 4.0f0) : 0.0f0
        return (max(n.min_w, tw + 16.0f0 + icon_w), max(n.min_h, n.font_size * 1.5f0))
    elseif k == NODE_RADIO
        tw = measure_text_width(atlas, _node_str(buf, n.text_idx), n.font_size)
        return (max(n.min_w, 26.0f0 + tw + 8.0f0), max(n.min_h, 26.0f0))
    elseif k == NODE_RANGE_SLIDER
        return (max(n.min_w, 160.0f0), max(n.min_h, 38.0f0))
    elseif k == NODE_TEXT_WRAPPED
        w = n.min_w > 0.0f0 ? n.min_w : 240.0f0
        lines = _wrapped_text_walk(nothing, atlas, _node_str(buf, n.text_idx), 0.0f0, 0.0f0, w, n, Int(n.aux))
        return (w, max(n.min_h, Float32(max(lines, 1)) * _line_height(n, 1.3f0)))
    elseif k == NODE_KNOB
        sz = max(n.font_size, 44.0f0)
        return (max(n.min_w, sz + 12.0f0), max(n.min_h, sz + 34.0f0))
    elseif k == NODE_MARKDOWN
        w = n.min_w > 0.0f0 ? n.min_w : 320.0f0
        h, _, _ = _md_walk!(nothing, atlas, theme, _node_str(buf, n.text_idx), 0.0f0, 0.0f0, w, Vec2(-1.0f0, -1.0f0))
        return (w, max(n.min_h, h))
    elseif k == NODE_SPINNER
        sz = max(n.font_size, 16.0f0)
        return (max(n.min_w, sz + 4.0f0), max(n.min_h, sz + 4.0f0))
    elseif k == NODE_CHIP
        tw = measure_text_width(atlas, _node_str(buf, n.text_idx), n.font_size)
        pad_x = n.aux
        isz = n.tb_idx > Int32(0) ? clamp(n.font_size * 0.85f0, 10.0f0, 18.0f0) : 0.0f0
        icon_w = n.tb_idx > Int32(0) ? (isz + 5.0f0) : 0.0f0
        closable = (n.flags & NODE_FLAG_OPEN) != 0x00
        close_w = closable ? (n.value + 6.0f0) : 0.0f0
        w = ceil(pad_x * 2.0f0 + icon_w + tw + close_w)
        return (max(n.min_w, w), max(n.min_h, n.font_size * 1.5f0))
    else
        # NODE_RECT, NODE_SPACER, NODE_IMAGE, NODE_ICON
        return (n.min_w, n.min_h)
    end
end

function _measure_hstack(n::LayoutNode, nodes::Vector{LayoutNode})::Tuple{Float32, Float32}
    sum_w = 0.0f0
    max_h = 0.0f0
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = nodes[c]
        sum_w += cn.meas_w
        if cn.meas_h > max_h
            max_h = cn.meas_h
        end
        c = cn.next_sibling
    end
    gaps = n.child_count > Int32(1) ? n.gap * Float32(n.child_count - Int32(1)) : 0.0f0
    return (sum_w + gaps + n.padding.left + n.padding.right, max_h + n.padding.top + n.padding.bottom)
end

function _measure_vstack(n::LayoutNode, nodes::Vector{LayoutNode})::Tuple{Float32, Float32}
    max_w = 0.0f0
    sum_h = 0.0f0
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = nodes[c]
        if cn.meas_w > max_w
            max_w = cn.meas_w
        end
        sum_h += cn.meas_h
        c = cn.next_sibling
    end
    gaps = n.child_count > Int32(1) ? n.gap * Float32(n.child_count - Int32(1)) : 0.0f0
    return (max_w + n.padding.left + n.padding.right, sum_h + gaps + n.padding.top + n.padding.bottom)
end

function _measure_zstack(n::LayoutNode, nodes::Vector{LayoutNode})::Tuple{Float32, Float32}
    max_w = 0.0f0
    max_h = 0.0f0
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = nodes[c]
        if cn.meas_w > max_w
            max_w = cn.meas_w
        end
        if cn.meas_h > max_h
            max_h = cn.meas_h
        end
        c = cn.next_sibling
    end
    return (max_w + n.padding.left + n.padding.right, max_h + n.padding.top + n.padding.bottom)
end

function _measure_panel(n::LayoutNode, buf::LayoutBuffer, atlas::SDFFontAtlas, theme::Theme)::Tuple{Float32, Float32}
    cw, ch = _measure_vstack(n, buf.nodes)
    title_w = measure_text_width(atlas, _node_str(buf, n.text_idx), theme.font_md) + 28.0f0
    return (max(cw, title_w), ch + theme.panel_header_h)
end

function _measure_scroll(n::LayoutNode, nodes::Vector{LayoutNode})::Tuple{Float32, Float32, Float32}
    cw, ch = _measure_vstack(n, nodes)
    content_h = max(ch, n.value)
    ih = n.fixed_h > 0.0f0 ? n.fixed_h : max(n.min_h, min(content_h, 240.0f0))
    return (cw, ih, content_h)
end

function _measure_split(n::LayoutNode, nodes::Vector{LayoutNode})::Tuple{Float32, Float32}
    c1 = n.first_child
    c1 <= Int32(0) && return (120.0f0, 120.0f0)
    @inbounds n1 = nodes[c1]
    c2 = n1.next_sibling
    w1, h1 = n1.meas_w, n1.meas_h
    w2, h2 = c2 > Int32(0) ? (@inbounds (nodes[c2].meas_w, nodes[c2].meas_h)) : (0.0f0, 0.0f0)
    if (n.flags & NODE_FLAG_VERTICAL) != 0x00
        return (max(w1, w2), h1 + h2 + SPLIT_BAR_PX)
    else
        return (w1 + w2 + SPLIT_BAR_PX, max(h1, h2))
    end
end

# NODE_GRID uses tb_idx for the column limit and aux for the row height.
# A positive value is the minimum logical cell width. Zero keeps a fixed grid.
@inline _responsive_grid(n::LayoutNode) = n.kind == NODE_GRID && n.value > 0.0f0
# A positive HStack value is the minimum inner width of the row.
@inline _reflow(n::LayoutNode) = n.kind == NODE_HSTACK && n.value > 0f0
@inline _stacked(n::LayoutNode) = _reflow(n) && _inset_rect(n.rect, n.padding).w < n.value
@inline _width_dependent(n::LayoutNode) = n.kind == NODE_WRAP || _responsive_grid(n) || _reflow(n)

"""
    grid_columns(inner_w, min_column_width; max_columns=typemax(Int32), gap=0f0)

Return how many equal tracks fit after padding. A narrow or unusable width
selects one shrinking track. Use the same gap as the responsive grid.
"""
@inline function grid_columns(inner_w::Float32, min_column_width::Float32;
                              max_columns::Int = Int(typemax(Int32)), gap::Float32 = 0f0)::Int
    limit = clamp(max_columns, 1, Int(typemax(Int32)))
    gap = _wrap_nonneg(gap)
    isfinite(min_column_width) && min_column_width > 0f0 || return 1
    isfinite(inner_w) && inner_w > 0.0f0 || return 1
    # Bound the quotient before converting to Int, even for subpixel minima.
    fit = (inner_w + gap) / (min_column_width + gap)
    isnan(fit) && return 1
    cols = floor(Int, clamp(fit, 1.0f0, Float32(limit)))
    # Addition of the gap can round a width just below a threshold up to it.
    if cols > 1 && Float32(cols) * min_column_width + Float32(cols - 1) * gap > inner_w
        cols -= 1
    elseif cols < limit && Float32(cols + 1) * min_column_width + Float32(cols) * gap <= inner_w
        cols += 1
    end
    return min(cols, limit)
end

@inline function _grid_columns(n::LayoutNode, inner_w::Float32)::Int
    _responsive_grid(n) || return max(Int(n.tb_idx), 1)
    return grid_columns(inner_w, n.value; max_columns = Int(n.tb_idx), gap = n.gap)
end

"""
    grid_cell_rect(row, columns, column; span=1, gap=0f0)

Resolve a one-based cell in an unpadded row for painting and hit testing.
Columns and spans clamp to the row. A spanning cell includes internal gaps.
"""
@inline function grid_cell_rect(row::Rect, columns::Int, column::Int;
                                span::Int = 1, gap::Float32 = 0f0)::Rect
    cols = max(columns, 1)
    col = clamp(column, 1, cols)
    span = clamp(span, 1, cols - col + 1)
    w = _wrap_nonneg(row.w)
    gap = cols > 1 ? min(_wrap_nonneg(gap), w / Float32(cols - 1)) : 0f0
    cell = max(w - Float32(cols - 1) * gap, 0f0) / Float32(cols)
    # Round each equal span once. Absorb a fractional-pixel remainder in
    # the last origin so the final cell keeps exactly the same width.
    width = span == cols ? w : min(Float32(span) * cell + Float32(span - 1) * gap, w)
    offset = min(Float32(col - 1) * (cell + gap), w - width)
    return Rect(row.x + offset, row.y, width, row.h)
end

# Only the grid-cell wrapper stores a span. A table index on other child
# kinds (such as text inputs) must never be interpreted as a span.
@inline _grid_span(n::LayoutNode, cols::Int) = n.kind == NODE_VSTACK ? clamp(Int(n.tb_idx), 1, cols) : 1

@inline function _grid_child(nodes::Vector{LayoutNode}, n::LayoutNode, c::Int32)::Int32
    _responsive_grid(n) || return c
    @inbounds while c > 0 && _node_hidden(nodes[c])
        c = nodes[c].next_sibling
    end
    return c
end

# Measurement and placement must break at the same child, including when
# a span leaves empty tracks at the end of a partially occupied row.
function _grid_row(nodes::Vector{LayoutNode}, n::LayoutNode, c::Int32, cols::Int)
    used = 0
    height = track = 0f0
    @inbounds while c > 0
        cn = nodes[c]
        span = _grid_span(cn, cols)
        span > cols - used && break
        height = max(height, n.aux > 0f0 ? n.aux : cn.meas_h)
        track = max(track, (cn.meas_w - Float32(span - 1) * n.gap) / Float32(span))
        used += span
        c = _grid_child(nodes, n, cn.next_sibling)
        used == cols && break
    end
    return c, height, track
end

function _measure_grid(n::LayoutNode, nodes::Vector{LayoutNode}, use_rect::Bool = false)::Tuple{Float32, Float32}
    # A provisional stack of single-column rows could reserve a scrollbar
    # before the parent has assigned any width. Defer row heights to refinement.
    if _responsive_grid(n) && !use_rect
        return (n.value + n.padding.left + n.padding.right, n.padding.top + n.padding.bottom)
    end
    cols = _grid_columns(n, _inset_rect(n.rect, n.padding).w)
    max_cw = total_h = 0f0
    rows = 0
    c = _grid_child(nodes, n, n.first_child)
    while c > 0
        c, row_h, track = _grid_row(nodes, n, c, cols)
        max_cw = max(max_cw, track)
        total_h += row_h
        rows += 1
    end
    # Keep intrinsic width independent of the chosen column count. A parent
    # measuring a horizontal stack must not feed the arranged width back in.
    cw = _responsive_grid(n) ? n.value : Float32(cols) * max_cw + n.gap * Float32(cols - 1)
    w = cw + n.padding.left + n.padding.right
    h = total_h + n.gap * Float32(max(rows - 1, 0)) + n.padding.top + n.padding.bottom
    return (w, h)
end

@inline _wrap_nonneg(x::Float32)::Float32 = (isfinite(x) && x > 0.0f0) ? x : 0.0f0

@inline function _wrap_avail_w(n::LayoutNode, use_rect::Bool)::Float32
    if use_rect
        return _inset_rect(n.rect, n.padding).w
    elseif isfinite(n.fixed_w) && n.fixed_w > 0.0f0
        return max(n.fixed_w - n.padding.left - n.padding.right, 0.0f0)
    elseif isfinite(n.min_w) && n.min_w > 0.0f0
        return max(n.min_w - n.padding.left - n.padding.right, 0.0f0)
    else
        return 320.0f0
    end
end

function _measure_wrap(n::LayoutNode, nodes::Vector{LayoutNode}, use_rect::Bool = false)::Tuple{Float32, Float32}
    avail_w = _wrap_avail_w(n, use_rect)
    gap = _wrap_nonneg(n.gap)
    row_gap = _wrap_nonneg(n.aux)
    cx = 0.0f0
    row_h = 0.0f0
    total_h = 0.0f0
    max_w = 0.0f0
    row_has_item = false
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = nodes[c]
        if !_node_hidden(cn)
            if row_has_item && cx + cn.meas_w > avail_w
                total_h += row_h + row_gap
                max_w = max(max_w, max(cx - gap, 0.0f0))
                cx = 0.0f0
                row_h = 0.0f0
                row_has_item = false
            end
            cw = min(cn.meas_w, avail_w)
            cx += cw + gap
            row_h = max(row_h, cn.meas_h)
            row_has_item = true
        end
        c = cn.next_sibling
    end
    total_h += row_h
    max_w = max(max_w, max(cx - gap, 0.0f0))
    return (max_w + n.padding.left + n.padding.right, total_h + n.padding.top + n.padding.bottom)
end

function _place_wrap!(nodes::Vector{LayoutNode}, n::LayoutNode)::Nothing
    inner = _inset_rect(n.rect, n.padding)
    gap = _wrap_nonneg(n.gap)
    row_gap = _wrap_nonneg(n.aux)
    cx = 0.0f0
    y = inner.y
    row_h = 0.0f0
    row_has_item = false
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = nodes[c]
        if _node_hidden(cn)
            nodes[c] = _with_rect(cn, Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0))
        else
            if row_has_item && cx + cn.meas_w > inner.w
                cx = 0.0f0
                y += row_h + row_gap
                row_h = 0.0f0
                row_has_item = false
            end
            cw = min(cn.meas_w, inner.w)
            nodes[c] = _with_rect(cn, Rect(inner.x + cx, y, cw, cn.meas_h))
            cx += cw + gap
            row_h = max(row_h, cn.meas_h)
            row_has_item = true
        end
        c = cn.next_sibling
    end
    return nothing
end

function _measure_node!(buf::LayoutBuffer, i::Int32, atlas::SDFFontAtlas, theme::Theme, use_rect::Bool = false)::Nothing
    @inbounds n = buf.nodes[i]
    if _node_hidden(n)
        @inbounds buf.nodes[i] = _with_meas(n, 0.0f0, 0.0f0)
        return nothing
    end
    k = n.kind
    if k == NODE_SCROLL
        w, h, content_h = _measure_scroll(n, buf.nodes)
        fw = n.fixed_w > 0.0f0 ? n.fixed_w : max(w, n.min_w)
        fh = n.fixed_h > 0.0f0 ? n.fixed_h : max(h, n.min_h)
        @inbounds buf.nodes[i] = _with_meas_and_value(n, fw, fh, content_h)
        return nothing
    end
    w, h = if _reflow(n)
        # Reserve the narrow intrinsic width in either orientation. The actual
        # parent width determines the height on the refinement pass.
        cw, ch = _measure_vstack(n, buf.nodes)
        cw, use_rect && _stacked(n) ? ch : last(_measure_hstack(n, buf.nodes))
    elseif k == NODE_HSTACK || k == NODE_BAR
        _measure_hstack(n, buf.nodes)
    elseif k == NODE_VSTACK || k == NODE_FORM || k == NODE_DOCK_PANE || k == NODE_POPOVER || k == NODE_GLASS_PANEL || k == NODE_CARD
        _measure_vstack(n, buf.nodes)
    elseif k == NODE_BUTTON_GROUP
        (n.flags & NODE_FLAG_VERTICAL) != 0x00 ? _measure_vstack(n, buf.nodes) : _measure_hstack(n, buf.nodes)
    elseif k == NODE_GRID
        _measure_grid(n, buf.nodes, use_rect)
    elseif k == NODE_WRAP
        _measure_wrap(n, buf.nodes, use_rect)
    elseif k == NODE_ZSTACK || k == NODE_DOCK_SPACE || k == NODE_FREE_CANVAS || k == NODE_FREE_ITEM
        _measure_zstack(n, buf.nodes)
    elseif k == NODE_PANEL || k == NODE_MODAL
        _measure_panel(n, buf, atlas, theme)
    elseif k == NODE_SPLIT
        _measure_split(n, buf.nodes)
    else
        _measure_leaf(n, buf, atlas, theme)
    end
    fw = n.fixed_w > 0.0f0 ? n.fixed_w : max(w, n.min_w)
    fh = n.fixed_h > 0.0f0 ? n.fixed_h : max(h, n.min_h)
    @inbounds buf.nodes[i] = _with_meas(n, fw, fh)
    return nothing
end

# ---------------------------------------------------------------------------
# Pass 2: Top-Down Placement Helpers
# ---------------------------------------------------------------------------

function _place_hstack!(nodes::Vector{LayoutNode}, n::LayoutNode)::Nothing
    inner = _inset_rect(n.rect, n.padding)
    fixed_w = 0.0f0
    total_flex = 0.0f0
    vis_cnt = 0
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = nodes[c]
        if !_node_hidden(cn)
            vis_cnt += 1
            if cn.weight > 0.0f0
                total_flex += cn.weight
            else
                fixed_w += cn.meas_w
            end
        end
        c = cn.next_sibling
    end
    gaps = vis_cnt > 1 ? n.gap * Float32(vis_cnt - 1) : 0.0f0
    rem_w = max(inner.w - fixed_w - gaps, 0.0f0)
    flex_unit = total_flex > 0.0f0 ? (rem_w / total_flex) : 0.0f0

    x = inner.x
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = nodes[c]
        if _node_hidden(cn)
            nodes[c] = _with_rect(cn, Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0))
        else
            cw = cn.weight > 0.0f0 ? max(cn.weight * flex_unit, 0.0f0) : cn.meas_w
            al = (n.align == ALIGN_STRETCH && (cn._pad & NODE_PAD_EXPLICIT_H) != 0x00) ? ALIGN_START : n.align
            cy, ch = _align_cross(inner.y, inner.h, cn.meas_h, al)
            nodes[c] = _with_rect(cn, Rect(x, cy, cw, ch))
            x += cw + n.gap
        end
        c = cn.next_sibling
    end
    return nothing
end

function _place_vstack_in!(nodes::Vector{LayoutNode}, n::LayoutNode, inner::Rect)::Nothing
    # Reflow weights distribute horizontal room only. Keep natural heights in a column.
    flex = !_reflow(n)
    fixed_h = 0.0f0
    total_flex = 0.0f0
    vis_cnt = 0
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = nodes[c]
        if !_node_hidden(cn)
            vis_cnt += 1
            if flex && cn.weight > 0.0f0
                total_flex += cn.weight
            else
                fixed_h += cn.meas_h
            end
        end
        c = cn.next_sibling
    end
    gaps = vis_cnt > 1 ? n.gap * Float32(vis_cnt - 1) : 0.0f0
    rem_h = max(inner.h - fixed_h - gaps, 0.0f0)
    flex_unit = total_flex > 0.0f0 ? (rem_h / total_flex) : 0.0f0

    y = inner.y
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = nodes[c]
        if _node_hidden(cn)
            nodes[c] = _with_rect(cn, Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0))
        else
            ch = flex && cn.weight > 0.0f0 ? max(cn.weight * flex_unit, 0.0f0) : cn.meas_h
            exp_w = ((cn._pad & NODE_PAD_EXPLICIT_W) != 0x00) || cn.kind == NODE_BADGE || cn.kind == NODE_CHIP
            al = (n.align == ALIGN_STRETCH && exp_w) ? ALIGN_START : n.align
            cx, cw = _align_cross(inner.x, inner.w, cn.meas_w, al)
            nodes[c] = _with_rect(cn, Rect(cx, y, cw, ch))
            y += ch + n.gap
        end
        c = cn.next_sibling
    end
    return nothing
end

function _place_zstack!(nodes::Vector{LayoutNode}, n::LayoutNode)::Nothing
    inner = _inset_rect(n.rect, n.padding)
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = nodes[c]
        if cn.kind == NODE_MODAL
            dw = min(cn.fixed_w > 0.0f0 ? cn.fixed_w : cn.meas_w, max(inner.w - 32.0f0, 120.0f0))
            dh = min(cn.fixed_h > 0.0f0 ? cn.fixed_h : cn.meas_h, max(inner.h - 32.0f0, 120.0f0))
            dx = inner.x + max((inner.w - dw) * 0.5f0, 0.0f0)
            dy = inner.y + max((inner.h - dh) * 0.5f0, 0.0f0)
            nodes[c] = _with_rect(cn, Rect(dx, dy, dw, dh))
        elseif cn.kind == NODE_DOCK_PANE
            nodes[c] = _with_rect(cn, Rect(cn.value, cn.aux, max(cn.fixed_w, 0.0f0), max(cn.fixed_h, 0.0f0)))
        elseif cn.kind == NODE_POPOVER
            pw = cn.fixed_w > 0.0f0 ? cn.fixed_w : cn.meas_w
            ph = cn.fixed_h > 0.0f0 ? cn.fixed_h : cn.meas_h
            nodes[c] = _with_rect(cn, Rect(cn.value, cn.aux, pw, ph))
        else
            nodes[c] = _with_rect(cn, inner)
        end
        c = cn.next_sibling
    end
    return nothing
end

function _place_scroll!(nodes::Vector{LayoutNode}, n::LayoutNode)::Nothing
    sb_gutter = n.value > n.rect.h + 1.0f0 ? 14.0f0 : 0.0f0
    hb_gutter = (n.tb_idx > Int32(0) && Float32(n.tb_idx) > n.rect.w + 1.0f0) ? 14.0f0 : 0.0f0
    view_r = Rect(n.rect.x, n.rect.y, max(n.rect.w - sb_gutter, 0.0f0), max(n.rect.h - hb_gutter, 0.0f0))
    inner = _inset_rect(view_r, n.padding)
    sx = n.tb_idx > Int32(0) ? n.font_size : 0.0f0
    y = inner.y - n.aux
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = nodes[c]
        ch = cn.meas_h
        al = (n.align == ALIGN_STRETCH && (cn.kind == NODE_BADGE || cn.kind == NODE_CHIP)) ? ALIGN_START : n.align
        cx, cw = _align_cross(inner.x, inner.w, cn.meas_w, al)
        nodes[c] = _with_rect(cn, Rect(cx - sx, y, cw, ch))
        y += ch + n.gap
        c = cn.next_sibling
    end
    return nothing
end

function _place_split!(nodes::Vector{LayoutNode}, n::LayoutNode)::Nothing
    c1 = n.first_child
    c1 <= Int32(0) && return nothing
    @inbounds n1 = nodes[c1]
    c2 = n1.next_sibling
    r = n.rect
    min_px = max(n.aux, 0.0f0)
    ratio = clamp(n.value, 0.0f0, 1.0f0)
    if (n.flags & NODE_FLAG_VERTICAL) != 0x00
        avail = max(r.h - SPLIT_BAR_PX, 0.0f0)
        lo = min(min_px, avail * 0.5f0)
        hi = max(avail - lo, lo)
        h1 = clamp(avail * ratio, lo, hi)
        h2 = max(avail - h1, 0.0f0)
        @inbounds nodes[c1] = _with_rect(n1, Rect(r.x, r.y, r.w, h1))
        if c2 > Int32(0)
            @inbounds nodes[c2] = _with_rect(nodes[c2], Rect(r.x, r.y + h1 + SPLIT_BAR_PX, r.w, h2))
        end
    else
        avail = max(r.w - SPLIT_BAR_PX, 0.0f0)
        lo = min(min_px, avail * 0.5f0)
        hi = max(avail - lo, lo)
        w1 = clamp(avail * ratio, lo, hi)
        w2 = max(avail - w1, 0.0f0)
        @inbounds nodes[c1] = _with_rect(n1, Rect(r.x, r.y, w1, r.h))
        if c2 > Int32(0)
            @inbounds nodes[c2] = _with_rect(nodes[c2], Rect(r.x + w1 + SPLIT_BAR_PX, r.y, w2, r.h))
        end
    end
    return nothing
end

function _place_grid!(nodes::Vector{LayoutNode}, n::LayoutNode)::Nothing
    inner = _inset_rect(n.rect, n.padding)
    cols = _grid_columns(n, inner.w)
    y = inner.y
    c = _grid_child(nodes, n, n.first_child)
    @inbounds while c > 0
        stop, height, _ = _grid_row(nodes, n, c, cols)
        row = Rect(inner.x, y, inner.w, height)
        column = 1
        while c != stop
            cn = nodes[c]
            span = _grid_span(cn, cols)
            nodes[c] = _with_rect(cn, grid_cell_rect(row, cols, column; span, gap = n.gap))
            column += span
            c = _grid_child(nodes, n, cn.next_sibling)
        end
        y += height + n.gap
    end
    return nothing
end

function _place_free_canvas!(nodes::Vector{LayoutNode}, n::LayoutNode)::Nothing
    inner = _inset_rect(n.rect, n.padding)
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = nodes[c]
        if _node_hidden(cn)
            nodes[c] = _with_rect(cn, Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0))
        else
            cw = cn.fixed_w > 0.0f0 ? cn.fixed_w : cn.meas_w
            ch = cn.fixed_h > 0.0f0 ? cn.fixed_h : cn.meas_h
            if cn.kind == NODE_FREE_ITEM
                nodes[c] = _with_rect(cn, Rect(inner.x + cn.value, inner.y + cn.aux, cw, ch))
            else
                nodes[c] = _with_rect(cn, Rect(inner.x, inner.y, cw, ch))
            end
        end
        c = cn.next_sibling
    end
    return nothing
end

function _place_children!(buf::LayoutBuffer, i::Int32, theme::Theme)::Nothing
    @inbounds n = buf.nodes[i]
    k = n.kind
    if _stacked(n)
        _place_vstack_in!(buf.nodes, n, _inset_rect(n.rect, n.padding))
    elseif k == NODE_HSTACK || k == NODE_BAR
        _place_hstack!(buf.nodes, n)
    elseif k == NODE_VSTACK || k == NODE_FORM || k == NODE_DOCK_PANE || k == NODE_POPOVER || k == NODE_GLASS_PANEL || k == NODE_CARD
        _place_vstack_in!(buf.nodes, n, _inset_rect(n.rect, n.padding))
    elseif k == NODE_BUTTON_GROUP
        (n.flags & NODE_FLAG_VERTICAL) != 0x00 ? _place_vstack_in!(buf.nodes, n, _inset_rect(n.rect, n.padding)) : _place_hstack!(buf.nodes, n)
    elseif k == NODE_GRID
        _place_grid!(buf.nodes, n)
    elseif k == NODE_WRAP
        _place_wrap!(buf.nodes, n)
    elseif k == NODE_PANEL || k == NODE_MODAL
        body_edges = Edges(n.padding.top + theme.panel_header_h, n.padding.right, n.padding.bottom, n.padding.left)
        _place_vstack_in!(buf.nodes, n, _inset_rect(n.rect, body_edges))
    elseif k == NODE_ZSTACK || k == NODE_DOCK_SPACE || k == NODE_FREE_ITEM
        _place_zstack!(buf.nodes, n)
    elseif k == NODE_FREE_CANVAS
        _place_free_canvas!(buf.nodes, n)
    elseif k == NODE_TABLE
        _place_table!(buf.nodes, n)
    elseif k == NODE_SCROLL
        _place_scroll!(buf.nodes, n)
    elseif k == NODE_SPLIT
        _place_split!(buf.nodes, n)
    end
    return nothing
end

function _refine_widths!(buf::LayoutBuffer, viewport::Rect, atlas::SDFFontAtlas, theme::Theme, cnt::Int)::Nothing
    for _ in 1:6
        changed = false
        for i in Int32(cnt):-Int32(1):Int32(1)
            @inbounds old_w = buf.nodes[i].meas_w
            @inbounds old_h = buf.nodes[i].meas_h
            @inbounds depends_on_width = _width_dependent(buf.nodes[i])
            _measure_node!(buf, i, atlas, theme, true)
            if depends_on_width
                @inbounds (abs(buf.nodes[i].meas_h - old_h) > 0.01f0 || abs(buf.nodes[i].meas_w - old_w) > 0.01f0) && (changed = true)
            end
        end
        changed || break
        @inbounds buf.nodes[1] = _with_rect(buf.nodes[1], viewport)
        for i in Int32(1):Int32(cnt)
            _place_children!(buf, i, theme)
        end
    end
    return nothing
end

"""
    resolve_layout!(buf::LayoutBuffer, viewport::Rect, atlas::SDFFontAtlas, theme::Theme)

Run the 2-pass layout solver (Pass 1 bottom-up measure, Pass 2 top-down arrange)
over all [`LayoutNode`](@ref)s in `buf` within `viewport` (`0 B/frame`).
"""
function resolve_layout!(buf::LayoutBuffer, viewport::Rect, atlas::SDFFontAtlas, theme::Theme)::Nothing
    cnt = Int(buf.count)
    cnt <= 0 && return nothing
    needs_refinement = false
    for i in Int32(cnt):-Int32(1):Int32(1)
        @inbounds _width_dependent(buf.nodes[i]) && (needs_refinement = true)
        _measure_node!(buf, i, atlas, theme, false)
    end
    @inbounds buf.nodes[1] = _with_rect(buf.nodes[1], viewport)
    for i in Int32(1):Int32(cnt)
        _place_children!(buf, i, theme)
    end
    needs_refinement && _refine_widths!(buf, viewport, atlas, theme, cnt)
    return nothing
end

# ---------------------------------------------------------------------------
# Emit Pass -> DrawList
# ---------------------------------------------------------------------------

function _emit_panel!(list::DrawList, buf::LayoutBuffer, n::LayoutNode, title::String, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    rr = RoundedRect(r.x, r.y, r.w, r.h, n.radius)
    draw!(list, rr, Fill(n.color_bg))
    draw!(list, rr, Stroke(n.color_border, theme.border_width))
    hy = r.y + theme.panel_header_h
    draw!(list, Line(Vec2(r.x + 12.0f0, hy), Vec2(r.x + r.w - 12.0f0, hy)),
          Stroke(with_alpha(n.color_border, 0x90), 1.0f0))
    if !isempty(title) && r.w > 24.0f0
        _push_clip!(list, buf, Rect(r.x + 10.0f0, r.y + 2.0f0, max(r.w - 20.0f0, 0.0f0), max(theme.panel_header_h - 4.0f0, 0.0f0)))
        ty = r.y + (theme.panel_header_h - theme.font_md * 1.15f0) * 0.5f0
        draw_sdf_text_ellipsis!(list, atlas, r.x + 14.0f0, ty, title, theme.font_md, n.color_text, max(r.w - 28.0f0, 0.0f0))
        _pop_clip!(list, buf)
    end
    return nothing
end

function _emit_button!(list::DrawList, buf::LayoutBuffer, n::LayoutNode, label::String, atlas::SDFFontAtlas, theme::Theme,
                       tokens::ThemeTokens = theme_tokens(theme), ni::Int32 = Int32(0))::Nothing
    r = n.rect
    dis = _node_disabled(n)
    hov = !dis && (n.flags & NODE_FLAG_HOVERED) != 0x00
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    slot = _button_group_slot(buf, n, ni)
    if slot == 0x00
        rr = RoundedRect(r.x, r.y, r.w, r.h, n.radius)
        draw!(list, rr, Fill(_dim_disabled(n.color_bg, dis)))
        bcol = foc ? theme.border_focus : (hov ? with_alpha(n.color_border, 0xff) : n.color_border)
        bw = foc ? tokens.focus_ring_width : (hov ? 2.0f0 : 1.2f0)
        draw!(list, rr, Stroke(_dim_disabled(bcol, dis), bw))
    else
        _emit_grouped_fill!(list, buf, r, n.radius, _dim_disabled(n.color_bg, dis), slot)
        if foc
            _emit_grouped_stroke!(list, buf, r, n.radius, _dim_disabled(theme.border_focus, dis), tokens.focus_ring_width, slot)
        end
    end
    fs = n.font_size
    tw = measure_text_width(atlas, label, fs)
    has_icon = n.tb_idx > Int32(0)
    isz = has_icon ? clamp(fs * 0.85f0, 12.0f0, min(20.0f0, max(r.h - 8.0f0, 12.0f0))) : 0.0f0
    igap = has_icon ? 6.0f0 : 0.0f0
    icon_reserve = isz + igap
    if tw > r.w - 10.0f0 - icon_reserve && r.w > 24.0f0 + icon_reserve
        fs = clamp(fs * ((r.w - 12.0f0 - icon_reserve) / max(tw, 1.0f0)), 11.5f0, n.font_size)
        tw = measure_text_width(atlas, label, fs)
    end
    group_w = icon_reserve + tw
    ta_h = _unpack_text_align_h(n.text_align)
    ta_v = _unpack_text_align_v(n.text_align)
    gx = _text_align_x(r.x + 4.0f0, max(r.w - 8.0f0, 0.0f0), group_w, ta_h)
    ty = _text_align_y(r.y, r.h, fs * 1.15f0, ta_v)
    tcol = _dim_disabled(n.color_text, dis)
    _push_clip!(list, buf, Rect(r.x + 4.0f0, r.y + 2.0f0, max(r.w - 8.0f0, 0.0f0), max(r.h - 4.0f0, 0.0f0)))
    if has_icon
        iy = _text_align_y(r.y, r.h, isz, ta_v)
        draw_icon!(list, IconKind(UInt8(n.tb_idx)), gx, iy, isz, tcol)
    end
    tx = gx + icon_reserve
    avail_text_w = max(r.x + r.w - 4.0f0 - tx, 0.0f0)
    if tw > avail_text_w
        draw_sdf_text_ellipsis!(list, atlas, tx, ty, label, fs, tcol, avail_text_w)
    else
        draw_sdf_text!(list, atlas, tx, ty, label, fs, tcol)
    end
    _pop_clip!(list, buf)
    return nothing
end

function _emit_text_input!(list::DrawList, buf::LayoutBuffer, n::LayoutNode, tb::TextBuffer,
                           placeholder::String, atlas::SDFFontAtlas, theme::Theme,
                           ui::Union{UIContext, Nothing} = nothing)::Nothing
    r = n.rect
    dis = _node_disabled(n)
    hov = !dis && (n.flags & NODE_FLAG_HOVERED) != 0x00
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    rr = RoundedRect(r.x, r.y, r.w, r.h, n.radius)
    draw!(list, rr, Fill(_dim_disabled(n.color_bg, dis)))
    bcol = foc ? theme.border_focus : (hov ? with_alpha(n.color_border, 0xff) : n.color_border)
    draw!(list, rr, Stroke(_dim_disabled(bcol, dis), foc ? 2.0f0 : 1.2f0))

    pad_x = 10.0f0
    clip_w = max(r.w - pad_x * 2.0f0, 0.0f0)
    ta_h = _unpack_text_align_h(n.text_align)
    ta_v = _unpack_text_align_v(n.text_align)
    dx = _text_input_dx(atlas, tb, placeholder, clip_w, n.font_size, ta_h)
    tx = r.x + pad_x + dx
    ty = _text_align_y(r.y, r.h, n.font_size, ta_v)
    _push_clip!(list, buf, Rect(r.x + pad_x - 2.0f0, r.y + 2.0f0, clip_w + 4.0f0, max(r.h - 4.0f0, 0.0f0)))

    has_ime = ui !== nothing && foc && ui.ime_len > Int32(0) && ui.ime_owner == n.id
    tcol = _dim_disabled(n.color_text, dis)
    if ta_v == TEXT_VALIGN_CENTER
        caret_h = max(r.h - 12.0f0, 4.0f0)
        caret_y = r.y + 6.0f0
        sel_h = max(r.h - 10.0f0, 4.0f0)
        sel_y = r.y + 5.0f0
    else
        caret_h = min(max(n.font_size, 4.0f0), max(r.h - 4.0f0, 4.0f0))
        caret_y = clamp(ty, r.y + 2.0f0, max(r.y + r.h - caret_h - 2.0f0, r.y + 2.0f0))
        sel_h = min(n.font_size + 2.0f0, max(r.h - 4.0f0, 4.0f0))
        sel_y = clamp(ty - 1.0f0, r.y + 2.0f0, max(r.y + r.h - sel_h - 2.0f0, r.y + 2.0f0))
    end

    if has_ime
        u = ui::UIContext
        x_pre = tb.cursor > Int32(0) ?
            draw_sdf_bytes_range!(list, atlas, tx, ty, tb.bytes, 1, Int(tb.cursor), n.font_size, tcol) : tx
        if u.ime_sel_len > Int32(0)
            sx0 = x_pre + measure_bytes_width(atlas, u.ime_buf, u.ime_cursor, n.font_size)
            sx1 = x_pre + measure_bytes_width(atlas, u.ime_buf, u.ime_cursor + u.ime_sel_len, n.font_size)
            draw!(list, Rect(sx0, sel_y, max(sx1 - sx0, 2.0f0), sel_h),
                  Fill(with_alpha(theme.accent, 0x55)))
        end
        x_post = draw_sdf_bytes!(list, atlas, x_pre, ty, u.ime_buf, u.ime_len, n.font_size, tcol)
        ul_y = min(ty + n.font_size + 1.0f0, r.y + r.h - 3.0f0)
        draw!(list, Rect(x_pre, ul_y, max(x_post - x_pre, 2.0f0), 1.5f0), Fill(tcol))
        if tb.cursor < tb.len
            draw_sdf_bytes_range!(list, atlas, x_post, ty, tb.bytes, Int(tb.cursor) + 1, Int(tb.len), n.font_size, tcol)
        end
        cx = x_pre + measure_bytes_width(atlas, u.ime_buf, u.ime_cursor, n.font_size)
        caret_r = Rect(cx, caret_y, 2.0f0, caret_h)
        u.caret_rect = caret_r
        u.caret_focused = true
        if mod(tb.blink_t, 1.0f0) < 0.55f0
            draw!(list, caret_r, Fill(theme.border_focus))
        end
    else
        if tb.len <= Int32(0) && !isempty(placeholder)
            draw_sdf_text!(list, atlas, tx, ty, placeholder, n.font_size, _dim_disabled(theme.text_muted, dis))
        else
            if foc && tb.sel_anchor >= Int32(0) && tb.sel_anchor != tb.cursor
                s0 = min(tb.sel_anchor, tb.cursor)
                s1 = max(tb.sel_anchor, tb.cursor)
                x0 = tx + measure_bytes_width(atlas, tb.bytes, s0, n.font_size)
                x1 = tx + measure_bytes_width(atlas, tb.bytes, s1, n.font_size)
                draw!(list, Rect(x0, sel_y, max(x1 - x0, 2.0f0), sel_h),
                      Fill(with_alpha(theme.accent, 0x70)))
            end
            draw_sdf_bytes!(list, atlas, tx, ty, tb.bytes, tb.len, n.font_size, tcol)
        end

        if foc
            cx = tx + measure_bytes_width(atlas, tb.bytes, tb.cursor, n.font_size)
            caret_r = Rect(cx, caret_y, 2.0f0, caret_h)
            if ui !== nothing
                u = ui::UIContext
                u.caret_rect = caret_r
                u.caret_focused = true
            end
            if mod(tb.blink_t, 1.0f0) < 0.55f0
                draw!(list, caret_r, Fill(theme.border_focus))
            end
        end
    end
    _pop_clip!(list, buf)
    return nothing
end

function _emit_metric!(list::DrawList, n::LayoutNode, label::String, atlas::SDFFontAtlas)::Nothing
    r = n.rect
    dis = _node_disabled(n)
    nx = draw_sdf_text!(list, atlas, r.x, r.y, label, n.font_size, _dim_disabled(n.color_border, dis))
    vcol = _dim_disabled(n.color_text, dis)
    if (n.flags & NODE_FLAG_IS_INT) != 0x00
        draw_sdf_int!(list, atlas, nx + 6.0f0, r.y, unsafe_trunc(Int32, floor(n.value + 0.5f0)), n.font_size, vcol)
    else
        draw_sdf_fixed2!(list, atlas, nx + 6.0f0, r.y, n.value, n.font_size, vcol)
    end
    return nothing
end

function _emit_rect!(list::DrawList, n::LayoutNode)::Nothing
    r = n.rect
    has_b = (n.flags & NODE_FLAG_HAS_BORDER) != 0x00
    if n.radius > 0.5f0
        rr = RoundedRect(r.x, r.y, r.w, r.h, n.radius)
        draw!(list, rr, Fill(n.color_bg))
        has_b && draw!(list, rr, Stroke(n.color_border, 1.5f0))
    else
        draw!(list, r, Fill(n.color_bg))
        has_b && draw!(list, r, Stroke(n.color_border, 1.5f0))
    end
    return nothing
end

function _emit_checkbox!(list::DrawList, n::LayoutNode, label::String, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    dis = _node_disabled(n)
    chk = (n.flags & NODE_FLAG_CHECKED) != 0x00
    hov = !dis && (n.flags & NODE_FLAG_HOVERED) != 0x00
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    ht = clamp(n.aux, 0.0f0, 1.0f0)
    bs = 20.0f0
    by = r.y + (r.h - bs) * 0.5f0
    box = RoundedRect(r.x, by, bs, bs, 4.0f0)
    fill = _lerp_rgba(theme.surface_alt, theme.accent, clamp(n.value, 0.0f0, 1.0f0))
    bcol = foc ? theme.border_focus : _lerp_rgba(theme.border, with_alpha(theme.border_focus, 0xff), ht)
    draw!(list, box, Fill(_dim_disabled(fill, dis)))
    draw!(list, box, Stroke(_dim_disabled(bcol, dis), foc ? 2.2f0 : 1.4f0))
    if chk
        tcol = _dim_disabled(_contrast_on(theme.accent, theme.text), dis)
        draw!(list, Line(Vec2(r.x + 4.5f0, by + 10.0f0), Vec2(r.x + 8.5f0, by + 14.5f0)), Stroke(tcol, 2.2f0))
        draw!(list, Line(Vec2(r.x + 8.5f0, by + 14.5f0), Vec2(r.x + 15.5f0, by + 5.5f0)), Stroke(tcol, 2.2f0))
    end
    ty = r.y + (r.h - n.font_size) * 0.5f0
    draw_sdf_text!(list, atlas, r.x + bs + 8.0f0, ty, label, n.font_size, _dim_disabled(n.color_text, dis))
    return nothing
end

function _emit_toggle!(list::DrawList, n::LayoutNode, label::String, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    dis = _node_disabled(n)
    on  = (n.flags & NODE_FLAG_CHECKED) != 0x00
    hov = !dis && (n.flags & NODE_FLAG_HOVERED) != 0x00
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    ht = clamp(n.aux, 0.0f0, 1.0f0)
    tw = 42.0f0
    th = 22.0f0
    ty = r.y + (r.h - th) * 0.5f0
    track = RoundedRect(r.x, ty, tw, th, th * 0.5f0)
    draw!(list, track, Fill(_dim_disabled(_lerp_rgba(theme.surface_alt, theme.accent_alt, clamp(n.value, 0.0f0, 1.0f0)), dis)))
    bcol = foc ? theme.border_focus : _lerp_rgba(theme.border, with_alpha(theme.border_focus, 0xff), ht)
    draw!(list, track, Stroke(_dim_disabled(bcol, dis), foc ? 2.2f0 : 1.2f0))
    knob_x = r.x + 11.0f0 + clamp(n.value, 0.0f0, 1.0f0) * (tw - 22.0f0)
    kcol = _dim_disabled(_contrast_on(theme.accent_alt, theme.text), dis)
    draw!(list, Circle(knob_x, ty + th * 0.5f0, 8.0f0), Fill(kcol))
    draw!(list, Circle(knob_x, ty + th * 0.5f0, 8.0f0), Stroke(_dim_disabled(theme.border, dis), 1.0f0))
    draw_sdf_text!(list, atlas, r.x + tw + 10.0f0, r.y + (r.h - n.font_size) * 0.5f0, label, n.font_size, _dim_disabled(n.color_text, dis))
    return nothing
end

const SLIDER_MAX_TICKS = Int32(101)

@inline _clamp_slider_ticks(ticks::Int32)::Int32 =
    ticks < Int32(2) ? Int32(0) : min(ticks, SLIDER_MAX_TICKS)

@inline function _vslider_track_bounds(r::Rect, font_size::Float32, has_label::Bool)::Tuple{Float32, Float32}
    val_fs = max(font_size - 1.0f0, 10.0f0)
    top_pad = has_label ? (val_fs + 10.0f0) : 10.0f0
    bot_pad = val_fs + 12.0f0
    if r.h < top_pad + bot_pad + 12.0f0
        return (r.y + 8.0f0, max(r.y + r.h - 8.0f0, r.y + 9.0f0))
    end
    return (r.y + top_pad, r.y + r.h - bot_pad)
end

function _emit_slider_ticks_h!(list::DrawList, x0::Float32, w::Float32, y0::Float32, y1::Float32, nticks::Int32, col::ColorRGBA)::Nothing
    nt = Int(nticks)
    nt < 2 && return nothing
    denom = Float32(nt - 1)
    for i in 0:(nt - 1)
        tx = x0 + w * (Float32(i) / denom)
        draw!(list, Line(tx, y0, tx, y1), Stroke(col, 1.0f0))
    end
    return nothing
end

function _emit_slider_ticks_v!(list::DrawList, x0::Float32, x1::Float32, y_top::Float32, y_bot::Float32, nticks::Int32, col::ColorRGBA)::Nothing
    nt = Int(nticks)
    nt < 2 && return nothing
    denom = Float32(nt - 1)
    len = y_bot - y_top
    for i in 0:(nt - 1)
        ty = y_bot - len * (Float32(i) / denom)
        draw!(list, Line(x0, ty, x1, ty), Stroke(col, 1.0f0))
    end
    return nothing
end

function _emit_slider_vertical!(list::DrawList, n::LayoutNode, label::String, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    (r.w <= 4.0f0 || r.h <= 8.0f0) && return nothing
    dis = _node_disabled(n)
    hov = !dis && (n.flags & NODE_FLAG_HOVERED) != 0x00
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    raw_frac = clamp(n.value, 0.0f0, 1.0f0)
    frac = isnan(raw_frac) ? 0.0f0 : raw_frac
    val_fs = max(n.font_size - 1.0f0, 10.0f0)
    vcol = _dim_disabled(theme.text, dis)
    has_lbl = ncodeunits(label) > 0
    if has_lbl
        lw = measure_text_width(atlas, label, val_fs)
        lx = r.x + max((r.w - lw) * 0.5f0, 0.0f0)
        draw_sdf_text!(list, atlas, lx, r.y + 1.0f0, label, val_fs, _dim_disabled(theme.text_muted, dis))
    end
    ry = r.y + r.h - val_fs - 2.0f0
    if (n.flags & NODE_FLAG_IS_INT) != 0x00
        if !isfinite(n.aux)
            lbl = _nonfinite_label(n.aux)
            lw = measure_text_width(atlas, lbl, val_fs)
            draw_sdf_text!(list, atlas, r.x + max((r.w - lw) * 0.5f0, 0.0f0), ry, lbl, val_fs, vcol)
        else
            r64 = clamp(round(Float64(n.aux)), Float64(typemin(Int32)), Float64(typemax(Int32)))
            iv = unsafe_trunc(Int32, r64)
            iv_w = measure_int_width(atlas, iv, val_fs)
            draw_sdf_int!(list, atlas, r.x + max((r.w - iv_w) * 0.5f0, 0.0f0), ry, iv, val_fs, vcol)
        end
    else
        fw = measure_fixed2_width(atlas, n.aux, val_fs)
        draw_sdf_fixed2!(list, atlas, r.x + max((r.w - fw) * 0.5f0, 0.0f0), ry, n.aux, val_fs, vcol)
    end
    track_top, track_bot = _vslider_track_bounds(r, n.font_size, has_lbl)
    track_len = max(track_bot - track_top, 1.0f0)
    cx = r.x + r.w * 0.5f0
    draw!(list, RoundedRect(cx - 3.0f0, track_top, 6.0f0, track_len, 3.0f0), Fill(_dim_disabled(theme.surface_alt, dis)))
    fill_h = min(max(track_len * frac, 6.0f0), track_len)
    draw!(list, RoundedRect(cx - 3.0f0, track_bot - fill_h, 6.0f0, fill_h, 3.0f0), Fill(_dim_disabled(theme.accent, dis)))
    if n.tb_idx >= Int32(2)
        _emit_slider_ticks_v!(list, cx + 6.0f0, cx + 10.0f0, track_top, track_bot, n.tb_idx, _dim_disabled(theme.border, dis))
    end
    ky = track_bot - track_len * frac
    kcol = _dim_disabled(_contrast_on(theme.accent, theme.text), dis)
    kr = n.radius > 0.0f0 ? n.radius : ((hov || foc) ? 8.0f0 : 7.0f0)
    sbdr = color_a(n.color_border) > 0x00 ? n.color_border : (foc ? theme.border_focus : theme.accent)
    draw!(list, Circle(cx, ky, kr), Fill(kcol))
    draw!(list, Circle(cx, ky, kr), Stroke(_dim_disabled(sbdr, dis), 2.0f0))
    return nothing
end

function _emit_slider!(list::DrawList, n::LayoutNode, label::String, atlas::SDFFontAtlas, theme::Theme)::Nothing
    if (n.flags & NODE_FLAG_VERTICAL) != 0x00
        return _emit_slider_vertical!(list, n, label, atlas, theme)
    end
    r = n.rect
    dis = _node_disabled(n)
    hov = !dis && (n.flags & NODE_FLAG_HOVERED) != 0x00
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    raw_frac = clamp(n.value, 0.0f0, 1.0f0)
    frac = isnan(raw_frac) ? 0.0f0 : raw_frac
    val_fs = n.font_size - 1.0f0
    vcol = _dim_disabled(theme.text, dis)
    draw_sdf_text!(list, atlas, r.x, r.y + 1.0f0, label, val_fs, _dim_disabled(theme.text_muted, dis))
    if (n.flags & NODE_FLAG_IS_INT) != 0x00
        if !isfinite(n.aux)
            lbl = _nonfinite_label(n.aux)
            lw = measure_text_width(atlas, lbl, val_fs)
            draw_sdf_text!(list, atlas, r.x + max(r.w - lw, 0.0f0), r.y + 1.0f0, lbl, val_fs, vcol)
        else
            r64 = clamp(round(Float64(n.aux)), Float64(typemin(Int32)), Float64(typemax(Int32)))
            iv = unsafe_trunc(Int32, r64)
            iv_w = measure_int_width(atlas, iv, val_fs)
            draw_sdf_int!(list, atlas, r.x + max(r.w - iv_w, 0.0f0), r.y + 1.0f0, iv, val_fs, vcol)
        end
    else
        draw_sdf_fixed2!(list, atlas, r.x + max(r.w - 52.0f0, 0.0f0), r.y + 1.0f0, n.aux, val_fs, vcol)
    end
    track_y = r.y + r.h - 13.0f0
    track = RoundedRect(r.x, track_y, r.w, 6.0f0, 3.0f0)
    draw!(list, track, Fill(_dim_disabled(theme.surface_alt, dis)))
    fill_w = max(r.w * frac, 6.0f0)
    draw!(list, RoundedRect(r.x, track_y, fill_w, 6.0f0, 3.0f0), Fill(_dim_disabled(theme.accent, dis)))
    if n.tb_idx >= Int32(2)
        _emit_slider_ticks_h!(list, r.x, r.w, track_y + 7.0f0, track_y + 11.0f0, n.tb_idx, _dim_disabled(theme.border, dis))
    end
    kx = r.x + r.w * frac
    ky = track_y + 3.0f0
    kcol = _dim_disabled(_contrast_on(theme.accent, theme.text), dis)
    kr = n.radius > 0.0f0 ? n.radius : ((hov || foc) ? 8.0f0 : 7.0f0)
    sbdr = color_a(n.color_border) > 0x00 ? n.color_border : (foc ? theme.border_focus : theme.accent)
    draw!(list, Circle(kx, ky, kr), Fill(kcol))
    draw!(list, Circle(kx, ky, kr), Stroke(_dim_disabled(sbdr, dis), 2.0f0))
    return nothing
end

function _emit_dropdown!(list::DrawList, buf::LayoutBuffer, n::LayoutNode, label::String, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    dis = _node_disabled(n)
    hov  = !dis && (n.flags & NODE_FLAG_HOVERED) != 0x00
    foc  = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    open = !dis && (n.flags & NODE_FLAG_OPEN) != 0x00
    rr = RoundedRect(r.x, r.y, r.w, r.h, n.radius)
    draw!(list, rr, Fill(_dim_disabled(n.color_bg, dis)))
    bcol = (foc || open) ? theme.border_focus : (hov ? with_alpha(n.color_border, 0xff) : n.color_border)
    draw!(list, rr, Stroke(_dim_disabled(bcol, dis), (foc || open) ? 2.0f0 : 1.2f0))
    ta_h = _unpack_text_align_h(n.text_align)
    ta_v = _unpack_text_align_v(n.text_align)
    ty = _text_align_y(r.y, r.h, n.font_size * 1.15f0, ta_v)
    avail_w = max(r.w - 40.0f0, 0.0f0)
    tx = if ta_h == TEXT_ALIGN_START
        r.x + 10.0f0
    else
        lw = measure_text_width(atlas, label, n.font_size)
        _text_align_x(r.x + 10.0f0, avail_w, lw, ta_h)
    end
    _push_clip!(list, buf, Rect(r.x + 6.0f0, r.y + 2.0f0, max(r.w - 30.0f0, 0.0f0), max(r.h - 4.0f0, 0.0f0)))
    draw_sdf_text!(list, atlas, tx, ty, label, n.font_size, _dim_disabled(n.color_text, dis))
    _pop_clip!(list, buf)
    ax = r.x + r.w - 18.0f0
    ay = r.y + r.h * 0.5f0
    acol = _dim_disabled(theme.text_muted, dis)
    if open
        draw!(list, Triangle(Vec2(ax - 5.0f0, ay + 3.0f0), Vec2(ax + 5.0f0, ay + 3.0f0), Vec2(ax, ay - 3.0f0)), Fill(acol))
    else
        draw!(list, Triangle(Vec2(ax - 5.0f0, ay - 3.0f0), Vec2(ax + 5.0f0, ay - 3.0f0), Vec2(ax, ay + 3.0f0)), Fill(acol))
    end
    return nothing
end

function _emit_tab_bar!(list::DrawList, buf::LayoutBuffer, n::LayoutNode, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    cnt = Int(n.tb_idx)
    cnt <= 0 && return nothing
    dis = _node_disabled(n)
    start_i = Int(n.text_idx)
    active_i = Int(round(n.value))
    hov_i = Int(round(n.aux))
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    closable = (n.flags & NODE_FLAG_CHECKED) != 0x00
    x = r.x
    @inbounds for i in 1:cnt
        lbl = buf.strings[start_i + i - 1]
        tw = measure_text_width(atlas, lbl, n.font_size) + (closable ? 40.0f0 : 24.0f0)
        tab_r = RoundedRect(x, r.y, tw, r.h, theme.radius_sm)
        is_act = (i == active_i)
        is_hov = !dis && (i == hov_i)
        hov_fill = color_a(n.color_bg) > 0x00 ? n.color_bg : theme.surface
        fill = is_act ? theme.accent : (is_hov ? hov_fill : theme.surface_alt)
        draw!(list, tab_r, Fill(_dim_disabled(fill, dis)))
        bcol = (foc && is_act) ? theme.border_focus : (is_act ? theme.accent_hover : theme.border)
        draw!(list, tab_r, Stroke(_dim_disabled(bcol, dis), (foc && is_act) ? 2.0f0 : 1.0f0))
        ty = r.y + (r.h - n.font_size) * 0.5f0
        tcol = _dim_disabled(is_act ? _contrast_on(theme.accent, theme.text) : theme.text_muted, dis)
        draw_sdf_text!(list, atlas, x + 12.0f0, ty, lbl, n.font_size, tcol)
        if closable
            cx = x + tw - 11.0f0
            cy = r.y + r.h * 0.5f0
            draw!(list, Line(cx - 3.5f0, cy - 3.5f0, cx + 3.5f0, cy + 3.5f0), Stroke(tcol, 1.4f0))
            draw!(list, Line(cx + 3.5f0, cy - 3.5f0, cx - 3.5f0, cy + 3.5f0), Stroke(tcol, 1.4f0))
        end
        x += tw + 6.0f0
    end
    return nothing
end

function _emit_spinner!(list::DrawList, n::LayoutNode)::Nothing
    r = n.rect
    sz = min(r.w, r.h)
    sz <= 4.0f0 && return nothing
    dis = _node_disabled(n)
    cx = r.x + r.w * 0.5f0
    cy = r.y + r.h * 0.5f0
    rad = sz * 0.38f0
    phase = isfinite(n.value) ? Float32(mod(Float64(n.value) * 6.0, 2.0 * pi)) : 0.0f0
    base_col = _dim_disabled(n.color_bg, dis)
    for k in 0:11
        ang = phase + Float32(k) * Float32(pi / 6.0)
        alpha = UInt8(clamp(round(Int, 40 + 215 * (Float32(k) / 11.0f0)), 30, 255))
        col = with_alpha(base_col, min(alpha, UInt8(color_a(base_col))))
        draw!(list, Line(cx + cos(ang) * rad * 0.55f0, cy + sin(ang) * rad * 0.55f0,
                         cx + cos(ang) * rad, cy + sin(ang) * rad), Stroke(col, 2.0f0))
    end
    return nothing
end

function _emit_scroll_bar!(list::DrawList, n::LayoutNode, theme::Theme)::Nothing
    r = n.rect
    track_x = r.x + r.w - 10.0f0
    track_y = r.y + 4.0f0
    track_h = max(r.h - 8.0f0, 8.0f0)
    draw!(list, RoundedRect(track_x, track_y, 6.0f0, track_h, 3.0f0), Fill(with_alpha(theme.surface_alt, 0xd0)))
    ratio = clamp(r.h / max(n.value, 1.0f0), 0.08f0, 1.0f0)
    thumb_h = max(24.0f0, track_h * ratio)
    max_scroll = max(n.value - r.h, 1.0f0)
    scroll_frac = clamp(n.aux / max_scroll, 0.0f0, 1.0f0)
    thumb_y = track_y + scroll_frac * max(track_h - thumb_h, 0.0f0)
    hov = (n.flags & NODE_FLAG_HOVERED) != 0x00
    prs = (n.flags & NODE_FLAG_PRESSED) != 0x00
    tcol = prs ? theme.accent : (hov ? theme.border_focus : theme.border)
    draw!(list, RoundedRect(track_x, thumb_y, 6.0f0, thumb_h, 3.0f0), Fill(tcol))
    return nothing
end

function _emit_scroll_bar_h!(list::DrawList, n::LayoutNode, theme::Theme)::Nothing
    r = n.rect
    cw = Float32(n.tb_idx)
    track_x = r.x + 4.0f0
    track_y = r.y + r.h - 10.0f0
    track_w = max(r.w - 20.0f0, 8.0f0)
    draw!(list, RoundedRect(track_x, track_y, track_w, 6.0f0, 3.0f0), Fill(with_alpha(theme.surface_alt, 0xd0)))
    ratio = clamp(r.w / max(cw, 1.0f0), 0.08f0, 1.0f0)
    thumb_w = max(24.0f0, track_w * ratio)
    max_sx = max(cw - r.w, 1.0f0)
    frac = clamp(n.font_size / max_sx, 0.0f0, 1.0f0)
    thumb_x = track_x + frac * max(track_w - thumb_w, 0.0f0)
    hov = (n.flags & NODE_FLAG_HOVERED) != 0x00
    prs = (n.flags & NODE_FLAG_PRESSED) != 0x00
    tcol = prs ? theme.accent : (hov ? theme.border_focus : theme.border)
    draw!(list, RoundedRect(thumb_x, track_y, thumb_w, 6.0f0, 3.0f0), Fill(tcol))
    return nothing
end

function _emit_split_divider!(list::DrawList, n::LayoutNode, theme::Theme)::Nothing
    c1 = n.first_child
    c1 <= Int32(0) && return nothing
    r = n.rect
    min_px = max(n.aux, 0.0f0)
    ratio = clamp(n.value, 0.0f0, 1.0f0)
    hov = (n.flags & NODE_FLAG_HOVERED) != 0x00
    prs = (n.flags & NODE_FLAG_PRESSED) != 0x00
    col = prs ? theme.accent : (hov ? theme.border_focus : theme.border)
    if (n.flags & NODE_FLAG_VERTICAL) != 0x00
        avail = max(r.h - SPLIT_BAR_PX, 0.0f0)
        lo = min(min_px, avail * 0.5f0)
        hi = max(avail - lo, lo)
        h1 = clamp(avail * ratio, lo, hi)
        by = r.y + h1
        draw!(list, RoundedRect(r.x + 2.0f0, by + 2.0f0, max(r.w - 4.0f0, 0.0f0), 4.0f0, 2.0f0), Fill(col))
    else
        avail = max(r.w - SPLIT_BAR_PX, 0.0f0)
        lo = min(min_px, avail * 0.5f0)
        hi = max(avail - lo, lo)
        w1 = clamp(avail * ratio, lo, hi)
        bx = r.x + w1
        draw!(list, RoundedRect(bx + 2.0f0, r.y + 2.0f0, 4.0f0, max(r.h - 4.0f0, 0.0f0), 2.0f0), Fill(col))
    end
    return nothing
end

function _emit_icon_button!(list::DrawList, buf::LayoutBuffer, n::LayoutNode, lbl::String, atlas::SDFFontAtlas, theme::Theme, ni::Int32 = Int32(0),
                            tokens::ThemeTokens = theme_tokens(theme))::Nothing
    r = n.rect
    (r.w <= 0.0f0 || r.h <= 0.0f0) && return nothing
    dis = _node_disabled(n)
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    slot = _button_group_slot(buf, n, ni)
    if slot == 0x00
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h, n.radius), Fill(_dim_disabled(n.color_bg, dis)))
        bcol = foc ? theme.border_focus : n.color_border
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h, n.radius), Stroke(_dim_disabled(bcol, dis), foc ? tokens.focus_ring_width : 1.0f0))
    else
        _emit_grouped_fill!(list, buf, r, n.radius, _dim_disabled(n.color_bg, dis), slot)
        if foc
            _emit_grouped_stroke!(list, buf, r, n.radius, _dim_disabled(theme.border_focus, dis), tokens.focus_ring_width, slot)
        end
    end
    has_icon = n.tb_idx > Int32(0)
    isz = has_icon ? clamp(n.font_size, 10.0f0, min(r.w, r.h) - 6.0f0) : 0.0f0
    has_lbl = ncodeunits(lbl) > 0
    tcol = _dim_disabled(n.color_text, dis)
    ta_h = _unpack_text_align_h(n.text_align)
    ta_v = _unpack_text_align_v(n.text_align)
    if has_icon && has_lbl
        lw = measure_text_width(atlas, lbl, theme.font_sm)
        group_w = isz + 6.0f0 + lw
        gx = _text_align_x(r.x + 8.0f0, max(r.w - 16.0f0, 0.0f0), group_w, ta_h)
        iy = _text_align_y(r.y, r.h, isz, ta_v)
        ty = _text_align_y(r.y, r.h, theme.font_sm * 1.15f0, ta_v)
        draw_icon!(list, IconKind(UInt8(n.tb_idx)), gx, iy, isz, tcol)
        draw_sdf_text!(list, atlas, gx + isz + 6.0f0, ty, lbl, theme.font_sm, tcol)
    elseif has_icon
        ix = _text_align_x(r.x, r.w, isz, ta_h)
        iy = _text_align_y(r.y, r.h, isz, ta_v)
        draw_icon!(list, IconKind(UInt8(n.tb_idx)), ix, iy, isz, tcol)
    elseif has_lbl
        tw = measure_text_width(atlas, lbl, theme.font_sm)
        tx = _text_align_x(r.x + 4.0f0, max(r.w - 8.0f0, 0.0f0), tw, ta_h)
        ty = _text_align_y(r.y, r.h, theme.font_sm * 1.15f0, ta_v)
        draw_sdf_text!(list, atlas, tx, ty, lbl, theme.font_sm, tcol)
    end
    return nothing
end

# Spinbox-local flag bits. Keep the LayoutNode representation unchanged.
const SPIN_HORIZONTAL = UInt8(0x40)
const SPIN_AT_MIN = UInt8(0x04)
const SPIN_AT_MAX = UInt8(0x08)

@inline _spinbox_side_width(r::Rect) = min(r.h, r.w * 0.25f0)

function _emit_spinbox_side!(list::DrawList, n::LayoutNode, theme::Theme, side::Float32)
    r = n.rect
    w = _spinbox_side_width(r)
    plus = side > 0f0
    x = plus ? r.x + r.w - w : r.x
    dis = _node_disabled(n) || (n.flags & (plus ? SPIN_AT_MAX : SPIN_AT_MIN)) != 0
    hot = !dis && n.value == side
    down = hot && (n.flags & NODE_FLAG_PRESSED) != 0
    bg = down ? theme.accent_active : hot ? theme.accent_hover : theme.surface_alt
    ink = down || hot ? theme.surface : theme.text
    draw!(list, RoundedRect(x + 1f0, r.y + 1f0, w - 2f0, r.h - 2f0, n.radius), Fill(_dim_disabled(bg, dis)))
    cx, cy = x + 0.5f0 * w, r.y + 0.5f0 * r.h
    arm = w * 0.18f0
    stroke = Stroke(_dim_disabled(ink, dis), max(1f0, w * 0.065f0))
    draw!(list, Line(cx - arm, cy, cx + arm, cy), stroke)
    plus && draw!(list, Line(cx, cy - arm, cx, cy + arm), stroke)
    return nothing
end

function _emit_spinbox_value!(list::DrawList, n::LayoutNode, buf::LayoutBuffer,
                              atlas::SDFFontAtlas, theme::Theme, foc::Bool)
    r = n.rect
    w = _spinbox_side_width(r)
    left, right = r.x + w + 4f0, r.x + r.w - w - 4f0
    right > left || return nothing
    dis = _node_disabled(n)
    1 <= n.tb_idx <= buf.tb_count || return nothing
    tb = @inbounds buf.text_buffers[n.tb_idx]
    sz = n.font_size
    tw = measure_bytes_width(atlas, tb.bytes, tb.len, sz; mono = true)
    units = _node_str(buf, n.text_idx)
    uw = max(1.35f0 * sz, measure_text_width(atlas, units, sz))
    # Drop units before hiding significant digits. Keep a shared column for short units.
    show_units = !isempty(units) && uw + max(tw, 2f0 * sz) + 6f0 <= right - left
    if !foc && tw + 1f0 > right - left && tw > 0f0
        sz = max(1f0, sz * (right - left - 1f0) / tw)
        tw = measure_bytes_width(atlas, tb.bytes, tb.len, sz; mono = true)
    end
    baseline = text_baseline_at_center(atlas, r.y + r.h * 0.5f0, sz; mono = true)
    ty = text_top_at_baseline(atlas, baseline, sz)
    if show_units
        draw_sdf_text!(list, atlas, right - uw, ty, units, sz, _dim_disabled(theme.text_muted, dis))
        right -= uw + 4f0
    end
    cw = measure_bytes_width(atlas, tb.bytes, tb.cursor, sz; mono = true)
    x = right - tw - 1f0
    if tw + 1f0 <= right - left
        !show_units && (x = (left + right - tw) * 0.5f0)
    elseif foc
        x = max(x, left - cw + 1f0)
    end
    _push_clip!(list, buf, Rect(left, r.y + 2f0, right - left, r.h - 4f0))
    draw_sdf_bytes!(list, atlas, x, ty, tb.bytes, tb.len, sz, _dim_disabled(n.color_text, dis); mono = true)
    if foc && mod(tb.blink_t, 1f0) < 0.55f0
        draw!(list, Line(x + cw, r.y + 5f0, x + cw, r.y + r.h - 5f0), Stroke(theme.accent_hover, 1.5f0))
    end
    _pop_clip!(list, buf)
    return nothing
end

function _emit_spinbox!(list::DrawList, n::LayoutNode, buf::LayoutBuffer, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    (r.w <= 4.0f0 || r.h <= 4.0f0) && return nothing
    dis = _node_disabled(n)
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    hov = !dis && (n.flags & NODE_FLAG_HOVERED) != 0x00
    draft = !dis && (n.flags & NODE_FLAG_DRAFT) != 0x00
    step_w = clamp(r.h * 0.78f0, 18.0f0, 26.0f0)
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, n.radius), Fill(_dim_disabled(n.color_bg, dis)))
    bcol = draft ? theme.warning : (foc ? theme.border_focus : (hov ? theme.accent : n.color_border))
    draw!(list, RoundedRect(r.x, r.y, r.w, r.h, n.radius), Stroke(_dim_disabled(bcol, dis), (foc || draft) ? 2.0f0 : 1.0f0))

    if (n.flags & SPIN_HORIZONTAL) != 0
        r.w > 8f0 || return nothing
        _emit_spinbox_side!(list, n, theme, -1f0)
        _emit_spinbox_side!(list, n, theme, 1f0)
        return _emit_spinbox_value!(list, n, buf, atlas, theme, foc)
    end

    bx = r.x + r.w - step_w
    mid_y = r.y + r.h * 0.5f0
    div_col = _dim_disabled(theme.border, dis)
    mut_col = _dim_disabled(theme.text_muted, dis)
    draw!(list, Line(bx, r.y + 2.0f0, bx, r.y + r.h - 2.0f0), Stroke(div_col, 1.0f0))
    draw!(list, Line(bx + 2.0f0, mid_y, r.x + r.w - 2.0f0, mid_y), Stroke(div_col, 1.0f0))
    cx = bx + step_w * 0.5f0
    draw!(list, Triangle(Vec2(cx, r.y + 4.0f0), Vec2(cx + 4.0f0, mid_y - 3.0f0), Vec2(cx - 4.0f0, mid_y - 3.0f0)), Fill(mut_col))
    draw!(list, Triangle(Vec2(cx - 4.0f0, mid_y + 3.0f0), Vec2(cx + 4.0f0, mid_y + 3.0f0), Vec2(cx, r.y + r.h - 4.0f0)), Fill(mut_col))

    units = _node_str(buf, n.text_idx)
    uw = ncodeunits(units) > 0 ? (measure_text_width(atlas, units, n.font_size) + 6.0f0) : 0.0f0
    ty = r.y + (r.h - n.font_size * 1.15f0) * 0.5f0
    if uw > 0.0f0
        draw_sdf_text!(list, atlas, bx - uw + 2.0f0, ty, units, n.font_size, mut_col)
    end
    idx = Int(n.tb_idx)
    if idx >= 1 && idx <= Int(buf.tb_count)
        tb = @inbounds buf.text_buffers[idx]
        text_w = max(bx - uw - r.x - 10.0f0, 8.0f0)
        _push_clip!(list, buf, Rect(r.x + 4.0f0, r.y + 2.0f0, text_w, r.h - 4.0f0))
        draw_sdf_bytes!(list, atlas, r.x + 8.0f0, ty, tb.bytes, tb.len, n.font_size, _dim_disabled(n.color_text, dis); mono = true)
        if foc && mod(tb.blink_t, 1.0f0) < 0.55f0
            cw = measure_bytes_width(atlas, tb.bytes, tb.cursor, n.font_size; mono = true)
            cx_cur = r.x + 8.0f0 + cw
            draw!(list, Line(cx_cur, r.y + 5.0f0, cx_cur, r.y + r.h - 5.0f0), Stroke(theme.accent_hover, 1.5f0))
        end
        _pop_clip!(list, buf)
    end
    return nothing
end

# Text leaves store tracking in gap and the optional line height in value.
@inline _line_height(n::LayoutNode, factor::Float32) = n.value > 0f0 ? n.value : n.font_size * factor

function draw_sdf_text!(list::DrawList, atlas::SDFFontAtlas, box::Rect, text::String,
                        style::TextStyle, color::ColorRGBA)::Float32
    x = style.align.h == TEXT_ALIGN_START ? box.x :
        _text_align_x(box.x, box.w, measure_text_width(atlas, text, style), style.align.h)
    y = _text_align_y(box.y, box.h, style.line_height, style.align.v)
    return draw_sdf_text!(list, atlas, x, y, text, style.size_px, color;
                          mono = style.font == FONT_MONO, bold = style.font == FONT_BOLD,
                          tracking = style.tracking)
end

@inline function _wrapped_run!(list, atlas, text, lo, hi, node::LayoutNode, x, y)
    mono = (node.flags & NODE_FLAG_MONO) != 0
    bold = (node.flags & NODE_FLAG_BOLD) != 0
    if node.gap == 0f0
        if list === nothing
            return measure_text_range_width(atlas, text, lo, hi, node.font_size; mono, bold)
        end
        return draw_sdf_text_range!(list, atlas, x, y, text, lo, hi, node.font_size, node.color_text; mono, bold) - x
    end
    slot = _resolve_font_slot(atlas, mono, bold)
    return _tracked_run!(list, atlas, text, node.font_size, slot, node.gap, x, y, node.color_text, Inf32, lo, hi)
end

function _wrapped_line_end(atlas::SDFFontAtlas, text::String, i0::Int, n::Int,
                           max_w::Float32, node::LayoutNode)::Tuple{Int, Int}
    last_sp = 0
    i = i0
    @inbounds while i <= n
        b = codeunit(text, i)
        if b == UInt8('\n')
            return (i - 1, i + 1)
        end
        b == UInt8(' ') && (last_sp = i)
        avail = n - i + 1
        b1 = avail >= 2 ? codeunit(text, i + 1) : 0x00
        b2 = avail >= 3 ? codeunit(text, i + 2) : 0x00
        _, step = _decode_utf8_step(b, b1, b2, avail)
        char_end = min(i + step - 1, n)
        if max_w > 0.0f0 && i > i0
            w = _wrapped_run!(nothing, atlas, text, i0, char_end, node, 0f0, 0f0)
            if w > max_w
                if last_sp > i0
                    return (last_sp - 1, last_sp + 1)
                else
                    return (i - 1, i)
                end
            end
        end
        i = char_end + 1
    end
    return (n, n + 1)
end

function _wrapped_text_walk(list::Union{DrawList, Nothing}, atlas::SDFFontAtlas, text::String,
                            x::Float32, y::Float32, max_w::Float32, node::LayoutNode,
                            max_lines::Int,
                            ta_h::TextAlignH = TEXT_ALIGN_START)::Int
    n = ncodeunits(text)
    n == 0 && return 0
    lines = 0
    cy = y
    lh = _line_height(node, 1.3f0)
    i = 1
    while i <= n
        (max_lines > 0 && lines >= max_lines) && break
        e_idx, next_i = _wrapped_line_end(atlas, text, i, n, max_w, node)
        if list !== nothing && e_idx >= i
            lx = if ta_h == TEXT_ALIGN_START
                x
            else
                lw = _wrapped_run!(nothing, atlas, text, i, e_idx, node, 0f0, 0f0)
                _text_align_x(x, max_w, lw, ta_h)
            end
            _wrapped_run!(list, atlas, text, i, e_idx, node, lx, cy)
        end
        lines += 1
        cy += lh
        i = next_i
    end
    return lines
end

function _emit_separator!(list::DrawList, n::LayoutNode, lbl::String, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    (r.w <= 0.0f0 || r.h <= 0.0f0) && return nothing
    dis = _node_disabled(n)
    bcol = _dim_disabled(n.color_border, dis)
    thick = max(n.value, 1.0f0)
    if (n.flags & NODE_FLAG_VERTICAL) != 0x00
        cx = r.x + r.w * 0.5f0
        draw!(list, Line(cx, r.y + 2.0f0, cx, r.y + r.h - 2.0f0), Stroke(bcol, thick))
        return nothing
    end
    cy = r.y + r.h * 0.5f0
    if ncodeunits(lbl) == 0
        draw!(list, Line(r.x, cy, r.x + r.w, cy), Stroke(bcol, thick))
        return nothing
    end
    tw = measure_text_width(atlas, lbl, n.font_size)
    lx = r.x + max((r.w - tw) * 0.5f0, 8.0f0)
    pad = 8.0f0
    lx - pad > r.x && draw!(list, Line(r.x, cy, lx - pad, cy), Stroke(bcol, thick))
    rx = lx + tw + pad
    rx < r.x + r.w && draw!(list, Line(rx, cy, r.x + r.w, cy), Stroke(bcol, thick))
    ty = r.y + (r.h - n.font_size * 1.15f0) * 0.5f0
    draw_sdf_text!(list, atlas, lx, ty, lbl, n.font_size, _dim_disabled(theme.text_muted, dis))
    return nothing
end

function _emit_badge!(list::DrawList, n::LayoutNode, lbl::String, atlas::SDFFontAtlas)::Nothing
    r = n.rect
    (r.w <= 0.0f0 || r.h <= 0.0f0) && return nothing
    dis = _node_disabled(n)
    rad = min(r.h * 0.5f0, max(n.radius, r.h * 0.5f0))
    rr = RoundedRect(r.x, r.y, r.w, r.h, rad)
    draw!(list, rr, Fill(_dim_disabled(n.color_bg, dis)))
    if color_a(n.color_border) > 0x00
        draw!(list, rr, Stroke(_dim_disabled(n.color_border, dis), 1.0f0))
    end
    tw = measure_text_width(atlas, lbl, n.font_size; bold = true)
    has_icon = n.tb_idx > Int32(0)
    isz = has_icon ? clamp(n.font_size * 0.9f0, 10.0f0, 18.0f0) : 0.0f0
    icon_reserve = has_icon ? (isz + 4.0f0) : 0.0f0
    group_w = icon_reserve + tw
    ta_h = _unpack_text_align_h(n.text_align)
    ta_v = _unpack_text_align_v(n.text_align)
    gx = _text_align_x(r.x + 4.0f0, max(r.w - 8.0f0, 0.0f0), group_w, ta_h)
    ty = _text_align_y(r.y, r.h, n.font_size * 1.15f0, ta_v)
    tcol = _dim_disabled(n.color_text, dis)
    if has_icon
        iy = _text_align_y(r.y, r.h, isz, ta_v)
        draw_icon!(list, IconKind(UInt8(n.tb_idx)), gx, iy, isz, tcol)
    end
    draw_sdf_text!(list, atlas, gx + icon_reserve, ty, lbl, n.font_size, tcol; bold = true)
    return nothing
end

function _emit_radio!(list::DrawList, n::LayoutNode, lbl::String, atlas::SDFFontAtlas, theme::Theme)::Nothing
    r = n.rect
    (r.w <= 0.0f0 || r.h <= 0.0f0) && return nothing
    dis = _node_disabled(n)
    chk = (n.flags & NODE_FLAG_CHECKED) != 0x00
    hov = !dis && (n.flags & NODE_FLAG_HOVERED) != 0x00
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    ht = clamp(n.aux, 0.0f0, 1.0f0)
    at = clamp(n.value, 0.0f0, 1.0f0)
    rad = 8.0f0
    cx = r.x + rad + 2.0f0
    cy = r.y + r.h * 0.5f0
    bcol = dis ? _dim_disabled(theme.border, true) : (foc ? theme.border_focus : _lerp_rgba(theme.border, theme.accent, max(ht, chk ? 1.0f0 : 0.0f0)))
    draw!(list, Circle(cx, cy, rad), Fill(_dim_disabled(theme.surface_alt, dis)))
    draw!(list, Circle(cx, cy, rad), Stroke(bcol, foc ? 2.0f0 : 1.5f0))
    if chk || at > 0.02f0
        dot_r = chk ? max(4.0f0 * at, 1.5f0) : 4.0f0 * at
        draw!(list, Circle(cx, cy, dot_r), Fill(_dim_disabled(theme.accent, dis)))
    end
    ty = r.y + (r.h - n.font_size * 1.15f0) * 0.5f0
    draw_sdf_text!(list, atlas, cx + rad + 8.0f0, ty, lbl, n.font_size, _dim_disabled(n.color_text, dis))
    return nothing
end

function _emit_range_slider!(list::DrawList, n::LayoutNode, lbl::String, atlas::SDFFontAtlas, theme::Theme, tokens::ThemeTokens = theme_tokens(theme))::Nothing
    r = n.rect
    (r.w <= 8.0f0 || r.h <= 8.0f0) && return nothing
    dis = _node_disabled(n)
    hov = !dis && (n.flags & NODE_FLAG_HOVERED) != 0x00
    t0 = clamp(n.value, 0.0f0, 1.0f0)
    t1 = clamp(n.aux, t0, 1.0f0)
    has_lbl = ncodeunits(lbl) > 0
    if has_lbl
        draw_sdf_text!(list, atlas, r.x, r.y, lbl, theme.font_sm, _dim_disabled(theme.text_muted, dis))
    end
    ty = has_lbl ? (r.y + r.h - 12.0f0) : (r.y + r.h * 0.5f0)
    tx0 = r.x + 8.0f0
    tw = max(r.w - 16.0f0, 10.0f0)
    draw!(list, RoundedRect(tx0, ty - 3.0f0, tw, 6.0f0, 3.0f0), Fill(_dim_disabled(theme.surface_alt, dis)))
    x_lo = tx0 + tw * t0
    x_hi = tx0 + tw * t1
    fill_col = dis ? _dim_disabled(theme.accent, true) : (color_a(n.color_bg) > 0x00 ? n.color_bg : (hov ? theme.accent_hover : theme.accent))
    draw!(list, RoundedRect(x_lo, ty - 3.0f0, max(x_hi - x_lo, 2.0f0), 6.0f0, 3.0f0), Fill(fill_col))
    if n.tb_idx >= Int32(2)
        _emit_slider_ticks_h!(list, tx0, tw, ty + 5.0f0, ty + 9.0f0, n.tb_idx, _dim_disabled(theme.border, dis))
    end
    kcol = _dim_disabled(_contrast_on(theme.accent, theme.text), dis)
    kr = n.radius > 0.0f0 ? n.radius : 7.0f0
    draw!(list, Circle(x_lo, ty, kr), Fill(kcol))
    draw!(list, Circle(x_lo, ty, kr), Stroke(fill_col, 1.5f0))
    draw!(list, Circle(x_hi, ty, kr), Fill(kcol))
    draw!(list, Circle(x_hi, ty, kr), Stroke(fill_col, 1.5f0))
    if !dis && (n.flags & NODE_FLAG_FOCUSED) != 0
        x = (n.flags & NODE_FLAG_CHECKED) != 0 ? x_hi : x_lo
        draw!(list, Circle(x, ty, kr), Stroke(theme.border_focus, tokens.focus_ring_width))
    end
    return nothing
end

function _emit_ext_node!(list::DrawList, n::LayoutNode, buf::LayoutBuffer, atlas::SDFFontAtlas, theme::Theme, tokens::ThemeTokens, ni::Int32 = Int32(0))::Nothing
    k = n.kind
    if k == NODE_IMAGE
        idx = Int(n.tb_idx)
        idx >= 1 && idx <= Int(buf.image_count) && draw!(list, n.rect, (@inbounds buf.image_texs[idx]); tint = n.color_bg)
    elseif k == NODE_HEATMAP
        idx = Int(n.tb_idx)
        idx >= 1 && idx <= Int(buf.heatmap_count) && _emit_heatmap!(list, atlas, theme, n.rect, (@inbounds buf.heatmap_reqs[idx]))
    elseif k == NODE_ICON
        draw_icon!(list, IconKind(UInt8(n.tb_idx)), n.rect.x, n.rect.y, min(n.rect.w, n.rect.h), n.color_text)
    elseif k == NODE_ICON_BUTTON
        _emit_icon_button!(list, buf, n, _node_str(buf, n.text_idx), atlas, theme, ni, tokens)
    elseif k == NODE_SPINBOX
        _emit_spinbox!(list, n, buf, atlas, theme)
    elseif k == NODE_GAUGE
        idx = Int(n.tb_idx)
        idx >= 1 && idx <= Int(buf.gauge_count) && _emit_gauge!(list, atlas, theme, n.rect, (@inbounds buf.gauge_reqs[idx]))
    elseif k == NODE_LED
        _emit_led!(list, n, _node_str(buf, n.text_idx), atlas, theme)
    elseif k == NODE_SEGMENTED
        _emit_segmented!(list, n, buf, atlas, theme)
    elseif k == NODE_BAR
        r = n.rect
        draw!(list, r, Fill(n.color_bg))
        ly = (n.flags & NODE_FLAG_VERTICAL) != 0x00 ? r.y : (r.y + r.h - 1.0f0)
        draw!(list, Line(r.x, ly, r.x + r.w, ly), Stroke(n.color_border, 1.0f0))
    elseif k == NODE_SECTION_HDR
        _emit_section_hdr!(list, n, _node_str(buf, n.text_idx), atlas, theme)
    elseif k == NODE_TREE_ROW
        _emit_tree_row!(list, n, _node_str(buf, n.text_idx), atlas, theme)
    elseif k == NODE_COLOR_PICKER
        idx = Int(n.tb_idx)
        idx >= 1 && idx <= Int(buf.cp_count) && _emit_color_picker!(list, n.rect, (@inbounds buf.color_pickers[idx]), atlas, theme)
    elseif k == NODE_CODE_EDITOR
        idx = Int(n.tb_idx)
        idx >= 1 && idx <= Int(buf.code_count) && _emit_code_editor!(list, buf, n, (@inbounds buf.code_reqs[idx]), atlas, theme)
    else
        _emit_ext_m11_node!(list, n, buf, atlas, theme, tokens)
    end
    return nothing
end

function _emit_ext_m11_node!(list::DrawList, n::LayoutNode, buf::LayoutBuffer, atlas::SDFFontAtlas, theme::Theme, tokens::ThemeTokens)::Nothing
    k = n.kind
    if k == NODE_SEPARATOR
        _emit_separator!(list, n, _node_str(buf, n.text_idx), atlas, theme)
    elseif k == NODE_BADGE
        _emit_badge!(list, n, _node_str(buf, n.text_idx), atlas)
    elseif k == NODE_RADIO
        _emit_radio!(list, n, _node_str(buf, n.text_idx), atlas, theme)
    elseif k == NODE_RANGE_SLIDER
        _emit_range_slider!(list, n, _node_str(buf, n.text_idx), atlas, theme, tokens)
    elseif k == NODE_TEXT_WRAPPED
        txt = _node_str(buf, n.text_idx)
        ta_h = _unpack_text_align_h(n.text_align)
        ta_v = _unpack_text_align_v(n.text_align)
        max_l = Int(n.aux)
        sy = if ta_v == TEXT_VALIGN_TOP
            n.rect.y
        else
            n_lines = _wrapped_text_walk(nothing, atlas, txt, n.rect.x, n.rect.y, n.rect.w, n, max_l, ta_h)
            _text_align_y(n.rect.y, n.rect.h, Float32(max(n_lines, 1)) * _line_height(n, 1.3f0), ta_v)
        end
        _wrapped_text_walk(list, atlas, txt, n.rect.x, sy, n.rect.w, n, max_l, ta_h)
    elseif k == NODE_KNOB
        _emit_knob!(list, n, buf, atlas, theme, tokens)
    elseif k == NODE_MARKDOWN
        _md_walk!(list, atlas, theme, _node_str(buf, n.text_idx), n.rect.x, n.rect.y, n.rect.w, Vec2(-1.0f0, -1.0f0))
    elseif k == NODE_SPINNER
        _emit_spinner!(list, n)
    end
    return nothing
end

@inline function _emit_glass_panel!(list::DrawList, buf::LayoutBuffer, n::LayoutNode, theme::Theme)::Nothing
    idx = Int(n.tb_idx)
    style = (idx >= 1 && idx <= Int(buf.glass_count) && idx <= length(buf.glass_styles)) ?
            (@inbounds buf.glass_styles[idx]) : glass_style(theme)
    draw_glass!(list, n.rect, style)
    return nothing
end

function _emit_node!(list::DrawList, n::LayoutNode, buf::LayoutBuffer, atlas::SDFFontAtlas, theme::Theme,
                     tokens::ThemeTokens = theme_tokens(theme), ni::Int32 = Int32(0))::Nothing
    k = n.kind
    if k == NODE_PANEL
        _emit_panel!(list, buf, n, _node_str(buf, n.text_idx), atlas, theme)
    elseif k == NODE_GLASS_PANEL
        _emit_glass_panel!(list, buf, n, theme)
    elseif k == NODE_LABEL
        txt = _node_str(buf, n.text_idx)
        is_mono = (n.flags & NODE_FLAG_MONO) != 0x00
        is_bold = (n.flags & NODE_FLAG_BOLD) != 0x00
        lcol = _dim_disabled(n.color_text, _node_disabled(n))
        ta_h = _unpack_text_align_h(n.text_align)
        ta_v = _unpack_text_align_v(n.text_align)
        eff_h = (n.align == ALIGN_END || n.align == ALIGN_CENTER) ? _align_to_text_align_h(n.align) : ta_h
        ty = _text_align_y(n.rect.y, n.rect.h, _line_height(n, 1.25f0), ta_v)
        if (n.flags & NODE_FLAG_ELLIPSIS) != 0x00 && n.rect.w > 4.0f0
            tw = measure_text_width(atlas, txt, n.font_size; mono = is_mono, bold = is_bold, tracking = n.gap)
            if tw > n.rect.w
                draw_sdf_text_ellipsis!(list, atlas, n.rect.x, ty, txt, n.font_size,
                                        lcol, n.rect.w; mono = is_mono, bold = is_bold, tracking = n.gap)
            else
                dx = _text_align_x(0.0f0, n.rect.w, tw, eff_h)
                draw_sdf_text!(list, atlas, n.rect.x + dx, ty, txt,
                               n.font_size, lcol; mono = is_mono, bold = is_bold, tracking = n.gap)
            end
        else
            dx = 0.0f0
            if eff_h != TEXT_ALIGN_START
                tw = measure_text_width(atlas, txt, n.font_size; mono = is_mono, bold = is_bold, tracking = n.gap)
                dx = _text_align_x(0.0f0, n.rect.w, tw, eff_h)
            end
            draw_sdf_text!(list, atlas, n.rect.x + dx, ty, txt,
                           n.font_size, lcol; mono = is_mono, bold = is_bold, tracking = n.gap)
        end
    elseif k == NODE_BUTTON
        _emit_button!(list, buf, n, _node_str(buf, n.text_idx), atlas, theme, tokens, ni)
    elseif k == NODE_CHIP
        _emit_chip!(list, buf, n, _node_str(buf, n.text_idx), atlas, theme, tokens, ni)
    elseif k == NODE_TEXT_INPUT
        n.tb_idx > Int32(0) && _emit_text_input!(list, buf, n, (@inbounds buf.text_buffers[n.tb_idx]), _node_str(buf, n.text_idx), atlas, theme)
    elseif k == NODE_PROGRESS
        dis = _node_disabled(n)
        draw!(list, DrawProgressBar(n.rect, n.value),
              DrawProgressBarStyle(_dim_disabled(n.color_bg, dis), _dim_disabled(n.color_text, dis), _dim_disabled(n.color_border, dis), n.radius))
    elseif k == NODE_RECT
        _emit_rect!(list, n)
    elseif k == NODE_TABLE
        _emit_table!(list, buf, n, atlas, theme, tokens)
    elseif k == NODE_METRIC
        _emit_metric!(list, n, _node_str(buf, n.text_idx), atlas)
    elseif k == NODE_CHECKBOX
        _emit_checkbox!(list, n, _node_str(buf, n.text_idx), atlas, theme)
    elseif k == NODE_TOGGLE
        _emit_toggle!(list, n, _node_str(buf, n.text_idx), atlas, theme)
    elseif k == NODE_SLIDER
        _emit_slider!(list, n, _node_str(buf, n.text_idx), atlas, theme)
    elseif k == NODE_DROPDOWN
        _emit_dropdown!(list, buf, n, _node_str(buf, n.text_idx), atlas, theme)
    elseif k == NODE_TAB_BAR
        _emit_tab_bar!(list, buf, n, atlas, theme)
    elseif k == NODE_PLOT
        idx = Int(n.tb_idx)
        if idx >= 1 && idx <= Int(buf.plot_count)
            _emit_plot!(list, buf, atlas, theme, n.rect, (@inbounds buf.plot_reqs[idx]))
        end
    else
        _emit_ext_node!(list, n, buf, atlas, theme, tokens, ni)
    end
    return nothing
end

@inline _needs_rect_clip(n::LayoutNode)::Bool = n.kind == NODE_DOCK_PANE || n.kind == NODE_FREE_CANVAS ||
    (n.kind == NODE_VSTACK && (n.flags & NODE_FLAG_CLIP) != 0)

@inline function _scroll_hint_id(id::WidgetID)::UInt32
    h = xor(UInt32(id.raw & 0xffffffff), UInt32(id.raw >> 32))
    return h == UInt32(0) ? UInt32(1) : h
end

@inline function _content_clip(n::LayoutNode, th::Theme)
    if n.kind == NODE_SCROLL
        sb_gutter = n.value > n.rect.h + 1.0f0 ? 14.0f0 : 0.0f0
        inset = (n.flags & NODE_FLAG_HAS_BORDER) != 0x00 ? 1.0f0 : 0.0f0
        return Rect(n.rect.x + inset, n.rect.y + inset,
                    max(n.rect.w - sb_gutter - 2.0f0 * inset, 0.0f0),
                    max(n.rect.h - 2.0f0 * inset, 0.0f0))
    else
        return Rect(n.rect.x + 1.0f0, n.rect.y + th.panel_header_h,
                    max(n.rect.w - 2.0f0, 0.0f0),
                    max(n.rect.h - th.panel_header_h - 1.0f0, 0.0f0))
    end
end

@inline function _emit_node_enter!(list::DrawList, n::LayoutNode, buf::LayoutBuffer, ui::UIContext, ni::Int32 = Int32(0))::Nothing
    if n.kind == NODE_SCROLL
        n.id.raw != UInt64(0) && state_update_content_h!(ui.store, n.id, n.value, ui.frame_index)
        if (n.flags & NODE_FLAG_HAS_BORDER) != 0x00
            rr = RoundedRect(n.rect.x, n.rect.y, n.rect.w, n.rect.h, n.radius)
            draw!(list, rr, Fill(n.color_bg))
            draw!(list, rr, Stroke(n.color_border, 1.0f0))
        end
        _push_clip!(list, buf, _content_clip(n, ui.theme))
        eff_clip = @inbounds buf.clip_stack[buf.clip_depth]
        sx = n.tb_idx > Int32(0) ? n.font_size : 0.0f0
        begin_scroll_hint!(list, _scroll_hint_id(n.id), eff_clip, sx, n.aux)
    elseif n.kind == NODE_MODAL
        draw!(list, ui.viewport, Fill(rgba(0, 0, 0, 150)))
        _emit_layered_shadow!(list, n.rect, n.radius, ui.tokens, ELEV_MD)
        _emit_panel!(list, buf, n, _node_str(buf, n.text_idx), ui.atlas, ui.theme)
        _push_clip!(list, buf, n.rect)
    elseif n.kind == NODE_POPOVER
        _emit_layered_shadow!(list, n.rect, n.radius, ui.tokens, ELEV_MD)
        rr = RoundedRect(n.rect.x, n.rect.y, n.rect.w, n.rect.h, n.radius)
        draw!(list, rr, Fill(n.color_bg))
        draw!(list, rr, Stroke(n.color_border, 1.0f0))
        _push_clip!(list, buf, n.rect)
    elseif n.kind == NODE_DOCK_SPACE
        didx = Int(n.tb_idx)
        didx >= 1 && didx <= Int(buf.dock_count) && _emit_dock_space!(list, n.rect, buf.dock_spaces[didx], ui.atlas, ui.theme, n.value)
    elseif n.kind == NODE_PANEL
        _emit_panel!(list, buf, n, _node_str(buf, n.text_idx), ui.atlas, ui.theme)
        _push_clip!(list, buf, _content_clip(n, ui.theme))
    elseif n.kind == NODE_GLASS_PANEL
        _emit_glass_panel!(list, buf, n, ui.theme)
        (n.flags & NODE_FLAG_CLIP) != 0x00 && _push_clip!(list, buf, n.rect)
    elseif n.kind == NODE_CARD
        _emit_card!(list, buf, n, ui.theme, ui.tokens)
    elseif _needs_rect_clip(n)
        _push_clip!(list, buf, n.rect)
    elseif n.kind == NODE_TEXT_AREA
        _emit_text_area!(list, buf, n, ui)
    elseif n.kind == NODE_TEXT_INPUT
        n.tb_idx > Int32(0) && _emit_text_input!(list, buf, n, (@inbounds buf.text_buffers[n.tb_idx]), _node_str(buf, n.text_idx), ui.atlas, ui.theme, ui)
    else
        _emit_node!(list, n, buf, ui.atlas, ui.theme, ui.tokens, ni)
    end
    return nothing
end

@inline function _emit_node_exit!(list::DrawList, n::LayoutNode, buf::LayoutBuffer, ui::UIContext)::Nothing
    if n.kind == NODE_SCROLL
        end_scroll_hint!(list, _scroll_hint_id(n.id))
        _pop_clip!(list, buf)
        n.value > n.rect.h + 1.0f0 && _emit_scroll_bar!(list, n, ui.theme)
        n.tb_idx > Int32(0) && Float32(n.tb_idx) > n.rect.w + 1.0f0 && _emit_scroll_bar_h!(list, n, ui.theme)
    elseif n.kind == NODE_MODAL || n.kind == NODE_POPOVER || n.kind == NODE_PANEL || _needs_rect_clip(n)
        _pop_clip!(list, buf)
    elseif n.kind == NODE_GLASS_PANEL
        (n.flags & NODE_FLAG_CLIP) != 0x00 && _pop_clip!(list, buf)
    elseif n.kind == NODE_DOCK_SPACE
        didx = Int(n.tb_idx)
        didx >= 1 && didx <= Int(buf.dock_count) && _emit_dock_drag_overlay!(list, n.rect, buf.dock_spaces[didx], ui.atlas, ui.theme)
    elseif n.kind == NODE_SPLIT
        _emit_split_divider!(list, n, ui.theme)
    elseif n.kind == NODE_BUTTON_GROUP
        _emit_button_group_exit!(list, buf, n, ui.theme)
    end
    return nothing
end

"""
    emit_layout!(list::DrawList, ui::UIContext)

Emit [`DrawCommand`](@ref)s for all resolved [`LayoutNode`](@ref)s in `ui.layout` into `list`,
sync retained rects into `ui.store`, and render [`OverlayQueue`](@ref) layers (`0 B/frame`).
"""
function emit_layout!(list::DrawList, ui::UIContext)::Nothing
    buf = ui.layout
    cnt = Int(buf.count)
    cnt <= 0 && return nothing
    nodes = buf.nodes
    nstack = buf.emit_node_stack
    cstack = buf.emit_child_stack

    depth = 1
    @inbounds nstack[1] = Int32(1)
    @inbounds cstack[1] = Int32(-1) # -1 means entering node; >= 0 means next child to visit

    @inbounds while depth > 0
        ni = nstack[depth]
        ch = cstack[depth]
        n = nodes[ni]
        if ch < Int32(0)
            if _node_hidden(n)
                cstack[depth] = Int32(0)
                depth -= 1
                continue
            end
            if n.id.raw != UInt64(0)
                # Virtual rows use the prior viewport. Refill newly exposed space
                # after a resize even if the application waits for input.
                n.kind == NODE_TABLE && widget_rect(ui, n.id) != n.rect && ui_request_frame!(ui)
                state_update_rect!(ui.store, n.id, n.rect, ui.frame_index)
            end
            _emit_node_enter!(list, n, buf, ui, ni)
            # The table paints its clipped row and cell records in one pass.
            cstack[depth] = n.kind == NODE_TABLE ? Int32(0) : n.first_child
        elseif ch > Int32(0)
            cstack[depth] = nodes[ch].next_sibling
            depth += 1
            if depth > length(nstack)
                resize!(nstack, depth * 2)
                resize!(cstack, depth * 2)
            end
            nstack[depth] = ch
            cstack[depth] = Int32(-1)
        else
            _emit_node_exit!(list, n, buf, ui)
            depth -= 1
        end
    end
    return nothing
end


# ---------------------------------------------------------------------------
# P3-B: Chips, Connected Button Groups & Cards
# ---------------------------------------------------------------------------

@inline function _button_group_slot(buf::LayoutBuffer, n::LayoutNode, ni::Int32)::UInt8
    (ni <= Int32(0) || n.parent <= Int32(0)) && return 0x00
    p = @inbounds buf.nodes[n.parent]
    (p.kind != NODE_BUTTON_GROUP || p.gap > 0.0f0) && return 0x00
    has_prev = false
    has_next = false
    seen_self = false
    c = p.first_child
    @inbounds while c > Int32(0)
        cn = buf.nodes[c]
        if c == ni
            seen_self = true
        elseif !_node_hidden(cn)
            if seen_self
                has_next = true
                break
            else
                has_prev = true
            end
        end
        c = cn.next_sibling
    end
    (!seen_self || (!has_prev && !has_next)) && return 0x00
    vert = (p.flags & NODE_FLAG_VERTICAL) != 0x00
    if !vert
        return !has_prev ? 0x01 : (!has_next ? 0x03 : 0x02)
    else
        return !has_prev ? 0x04 : (!has_next ? 0x06 : 0x05)
    end
end

@inline function _emit_grouped_fill!(list::DrawList, buf::LayoutBuffer, r::Rect, rad::Float32,
                                     fill::ColorRGBA, slot::UInt8)::Nothing
    if slot == 0x02 || slot == 0x05
        draw!(list, Rect(r.x, r.y, r.w, r.h), Fill(fill))
        return nothing
    end
    _push_clip!(list, buf, r)
    if slot == 0x01
        draw!(list, RoundedRect(r.x, r.y, r.w + rad, r.h, rad), Fill(fill))
    elseif slot == 0x03
        draw!(list, RoundedRect(r.x - rad, r.y, r.w + rad, r.h, rad), Fill(fill))
    elseif slot == 0x04
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h + rad, rad), Fill(fill))
    else
        draw!(list, RoundedRect(r.x, r.y - rad, r.w, r.h + rad, rad), Fill(fill))
    end
    _pop_clip!(list, buf)
    return nothing
end

@inline function _emit_grouped_stroke!(list::DrawList, buf::LayoutBuffer, r::Rect, rad::Float32,
                                       col::ColorRGBA, bw::Float32, slot::UInt8)::Nothing
    if slot == 0x02 || slot == 0x05
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 0.0f0), Stroke(col, bw))
        return nothing
    end
    _push_clip!(list, buf, r)
    if slot == 0x01
        draw!(list, RoundedRect(r.x, r.y, r.w + rad, r.h, rad), Stroke(col, bw))
    elseif slot == 0x03
        draw!(list, RoundedRect(r.x - rad, r.y, r.w + rad, r.h, rad), Stroke(col, bw))
    elseif slot == 0x04
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h + rad, rad), Stroke(col, bw))
    else
        draw!(list, RoundedRect(r.x, r.y - rad, r.w, r.h + rad, rad), Stroke(col, bw))
    end
    _pop_clip!(list, buf)
    return nothing
end

function _emit_button_group_exit!(list::DrawList, buf::LayoutBuffer, n::LayoutNode, theme::Theme)::Nothing
    n.gap > 0.0f0 && return nothing
    vert = (n.flags & NODE_FLAG_VERTICAL) != 0x00
    dis = _node_disabled(n)
    div_col = _dim_disabled(theme.border, dis)
    vis_cnt = 0
    min_x = 0.0f0
    min_y = 0.0f0
    max_x = 0.0f0
    max_y = 0.0f0
    outer_rad = theme.radius_sm
    c = n.first_child
    @inbounds while c > Int32(0)
        cn = buf.nodes[c]
        if !_node_hidden(cn) && cn.rect.w > 0.0f0 && cn.rect.h > 0.0f0
            cr = cn.rect
            if vis_cnt == 0
                min_x = cr.x
                min_y = cr.y
                max_x = cr.x + cr.w
                max_y = cr.y + cr.h
                outer_rad = cn.radius
            else
                cr.x < min_x && (min_x = cr.x)
                cr.y < min_y && (min_y = cr.y)
                (cr.x + cr.w) > max_x && (max_x = cr.x + cr.w)
                (cr.y + cr.h) > max_y && (max_y = cr.y + cr.h)
                if !vert
                    draw!(list, Line(cr.x, cr.y + 1.0f0, cr.x, cr.y + cr.h - 1.0f0), Stroke(div_col, 1.0f0))
                else
                    draw!(list, Line(cr.x + 1.0f0, cr.y, cr.x + cr.w - 1.0f0, cr.y), Stroke(div_col, 1.0f0))
                end
            end
            vis_cnt += 1
        end
        c = cn.next_sibling
    end
    if vis_cnt >= 2 && max_x > min_x && max_y > min_y
        draw!(list, RoundedRect(min_x, min_y, max_x - min_x, max_y - min_y, outer_rad), Stroke(div_col, 1.2f0))
    end
    return nothing
end

function _emit_chip!(list::DrawList, buf::LayoutBuffer, n::LayoutNode, lbl::String,
                     atlas::SDFFontAtlas, theme::Theme, tokens::ThemeTokens,
                     ni::Int32 = Int32(0))::Nothing
    r = n.rect
    (r.w <= 0.0f0 || r.h <= 0.0f0) && return nothing
    dis = _node_disabled(n)
    hov = !dis && (n.flags & NODE_FLAG_HOVERED) != 0x00
    foc = !dis && (n.flags & NODE_FLAG_FOCUSED) != 0x00
    closable = (n.flags & NODE_FLAG_OPEN) != 0x00
    close_hov = !dis && (n.flags & NODE_FLAG_HAS_BORDER) != 0x00
    rad = min(r.w, r.h) * 0.5f0
    slot = _button_group_slot(buf, n, ni)
    if slot == 0x00
        rr = RoundedRect(r.x, r.y, r.w, r.h, rad)
        draw!(list, rr, Fill(_dim_disabled(n.color_bg, dis)))
        bcol = foc ? theme.border_focus : (hov ? with_alpha(n.color_border, 0xff) : n.color_border)
        bw = foc ? tokens.focus_ring_width : (hov ? 1.5f0 : 1.0f0)
        if color_a(bcol) > 0x00
            draw!(list, rr, Stroke(_dim_disabled(bcol, dis), bw))
        end
    else
        _emit_grouped_fill!(list, buf, r, rad, _dim_disabled(n.color_bg, dis), slot)
        if foc
            _emit_grouped_stroke!(list, buf, r, rad, _dim_disabled(theme.border_focus, dis), tokens.focus_ring_width, slot)
        end
    end

    pad_x = n.aux
    close_sz = n.value
    close_reserve = closable ? (close_sz + 6.0f0) : 0.0f0
    fs = n.font_size
    has_icon = n.tb_idx > Int32(0)
    isz = has_icon ? clamp(fs * 0.85f0, 10.0f0, min(18.0f0, max(r.h - 6.0f0, 10.0f0))) : 0.0f0
    igap = has_icon ? 5.0f0 : 0.0f0
    icon_reserve = isz + igap

    content_x = r.x + pad_x
    content_w = max(r.w - pad_x * 2.0f0 - close_reserve, 0.0f0)
    tw = measure_text_width(atlas, lbl, fs)
    group_w = icon_reserve + tw
    ta_h = _unpack_text_align_h(n.text_align)
    ta_v = _unpack_text_align_v(n.text_align)
    dx = _text_align_x(0.0f0, content_w, min(group_w, content_w), ta_h)
    gx = content_x + dx
    ty = _text_align_y(r.y, r.h, fs * 1.15f0, ta_v)
    tcol = _dim_disabled(n.color_text, dis)

    if has_icon
        iy = _text_align_y(r.y, r.h, isz, ta_v)
        draw_icon!(list, IconKind(UInt8(n.tb_idx)), gx, iy, isz, tcol)
    end
    tx = gx + icon_reserve
    avail_tw = max(content_w - dx - icon_reserve, 0.0f0)
    if tw > avail_tw + 1.0f-3
        draw_sdf_text_ellipsis!(list, atlas, tx, ty, lbl, fs, tcol, avail_tw)
    else
        draw_sdf_text!(list, atlas, tx, ty, lbl, fs, tcol)
    end

    if closable
        cx = r.x + r.w - pad_x - close_sz
        cy = r.y + (r.h - close_sz) * 0.5f0
        if close_hov
            draw!(list, Circle(cx + close_sz * 0.5f0, cy + close_sz * 0.5f0, close_sz * 0.65f0),
                  Fill(_dim_disabled(with_alpha(n.color_text, 0x28), dis)))
        end
        draw_icon!(list, ICON_CLOSE, cx, cy, close_sz, tcol)
    end
    return nothing
end

function _emit_card!(list::DrawList, buf::LayoutBuffer, n::LayoutNode, theme::Theme, tokens::ThemeTokens)::Nothing
    r = n.rect
    (r.w <= 0.0f0 || r.h <= 0.0f0) && return nothing
    dis = _node_disabled(n)
    v = ControlVariant(unsafe_trunc(UInt8, n.value) & 0x0f)
    elev = ElevationLevel(unsafe_trunc(UInt8, n.aux) & 0x03)
    if v == VARIANT_GLASS
        idx = Int(n.tb_idx)
        style = (idx >= 1 && idx <= Int(buf.glass_count) && idx <= length(buf.glass_styles)) ?
                (@inbounds buf.glass_styles[idx]) : glass_style(theme)
        draw_glass!(list, r, style)
    elseif v == VARIANT_OUTLINE
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h, n.radius),
              Stroke(_dim_disabled(n.color_border, dis), theme.border_width))
    else
        if elev != ELEV_NONE
            scol, sblur, sdy = elevation_shadow(tokens, elev)
            if sblur > 0.0f0 && color_a(scol) > 0x00
                draw!(list, DropShadow(r.x, r.y, r.w, r.h, n.radius, sblur, 0.0f0, 0.0f0, sdy, true),
                      Fill(_dim_disabled(scol, dis)))
            end
        end
        rr = RoundedRect(r.x, r.y, r.w, r.h, n.radius)
        if color_a(n.color_bg) > 0x00
            draw!(list, rr, Fill(_dim_disabled(n.color_bg, dis)))
        end
        if color_a(n.color_border) > 0x00
            draw!(list, rr, Stroke(_dim_disabled(n.color_border, dis), theme.border_width))
        end
    end
    return nothing
end
