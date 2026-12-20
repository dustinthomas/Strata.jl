# Opt-in, caller-owned semantics for the most recently resolved layout.
@enum AccessibleRole::UInt8 begin
    ROLE_NONE
    ROLE_BUTTON
    ROLE_CHECKBOX
    ROLE_SWITCH
    ROLE_TEXTBOX
    ROLE_SLIDER
    ROLE_COMBOBOX
    ROLE_DIALOG
    ROLE_PROGRESS
    ROLE_TEXT
end

"""
    AccessibleRole

Semantic roles returned by [`accessibility_snapshot!`](@ref). Both text and
icon buttons have role `ROLE_BUTTON`. Unsupported layout nodes are skipped.
"""
AccessibleRole, ROLE_NONE, ROLE_BUTTON, ROLE_CHECKBOX, ROLE_SWITCH, ROLE_TEXTBOX,
ROLE_SLIDER, ROLE_COMBOBOX, ROLE_DIALOG, ROLE_PROGRESS, ROLE_TEXT

"""
    AccessibleNode

A control's scoped `id`, `role`, clipped logical `bounds`, `focused`, `disabled`,
`checked`, `expanded` and `invalid` states. `value` is the slider value or
progress fraction. Use [`accessible_value`](@ref) for dropdown text.
"""
struct AccessibleNode
    id::WidgetID
    role::AccessibleRole
    bounds::Rect
    focused::Bool
    disabled::Bool
    checked::Bool
    expanded::Bool
    invalid::Bool
    value::Float32
end

"""
    AccessibilitySnapshot(capacity = 64; language = "")

Reusable flat list of visible semantics in layout order. Set `language` to
the application's language tag, for example `"es-MX"`. Access `snapshot[i]`
for indices `1:length(snapshot)`. Preallocate for the maximum number of visible
nodes to avoid growth. Capturing again replaces all entries and name overrides.
"""
mutable struct AccessibilitySnapshot
    nodes::Vector{AccessibleNode}
    names::Vector{String}
    descriptions::Vector{String}
    values::Vector{String}
    count::Int
    language::String
end

function AccessibilitySnapshot(capacity::Int = 64; language::String = "")
    return AccessibilitySnapshot(Vector{AccessibleNode}(undef, capacity),
        fill("", capacity), fill("", capacity), fill("", capacity), 0, language)
end

Base.length(s::AccessibilitySnapshot) = s.count
@inline function Base.getindex(s::AccessibilitySnapshot, i::Int)
    1 <= i <= s.count || throw(BoundsError(s, i))
    return s.nodes[i]
end

"""Get a captured control name, including any application override."""
@inline function accessible_name(s::AccessibilitySnapshot, i::Int)
    s[i]
    return s.names[i]
end

"""Get the field hint or validation error associated with a control."""
@inline function accessible_description(s::AccessibilitySnapshot, i::Int)
    s[i]
    return s.descriptions[i]
end

"""Get the displayed dropdown selection. Editable text is never copied."""
@inline function accessible_value(s::AccessibilitySnapshot, i::Int)
    s[i]
    return s.values[i]
end

"""Supply a localized name for a captured control, for example an icon-only button."""
@inline function set_accessible_name!(s::AccessibilitySnapshot, i::Int, name::String)::Nothing
    s[i]
    s.names[i] = name
    return nothing
end

function _accessible_role(k::NodeKind)
    (k == NODE_BUTTON || k == NODE_ICON_BUTTON) && return ROLE_BUTTON
    k == NODE_CHECKBOX && return ROLE_CHECKBOX
    k == NODE_TOGGLE && return ROLE_SWITCH
    k == NODE_SLIDER && return ROLE_SLIDER
    k == NODE_TEXT_INPUT && return ROLE_TEXTBOX
    k == NODE_DROPDOWN && return ROLE_COMBOBOX
    (k == NODE_MODAL || k == NODE_POPOVER) && return ROLE_DIALOG
    k == NODE_PROGRESS && return ROLE_PROGRESS
    (k == NODE_LABEL || k == NODE_TEXT_WRAPPED) && return ROLE_TEXT
    return ROLE_NONE
end

function _active_dialog(buf::LayoutBuffer)
    for i in Int(buf.count):-1:1
        n = buf.nodes[i]
        if (n.kind == NODE_MODAL || n.kind == NODE_POPOVER) && !_node_hidden(n)
            return Int32(i)
        end
    end
    return Int32(0)
end

@inline function _accessible_clip(n::LayoutNode, th::Theme, r::Rect)
    if n.kind == NODE_SCROLL || n.kind == NODE_PANEL
        return _intersect_rect(r, _content_clip(n, th))
    elseif _needs_rect_clip(n) || n.kind == NODE_MODAL || n.kind == NODE_POPOVER ||
           (n.kind == NODE_GLASS_PANEL && n.flags & NODE_FLAG_CLIP != 0)
        return _intersect_rect(r, n.rect)
    end
    return r
end

function _accessible_context(ui::UIContext, i::Int32, dialog::Int32)
    nodes = ui.layout.nodes
    r = _intersect_rect(ui.viewport, nodes[i].rect)
    field = Int32(0)
    inside = dialog == 0 || dialog == i
    p = nodes[i].parent
    while p > 0
        parent = nodes[p]
        _node_hidden(parent) && return false, r, field
        inside |= p == dialog
        if field == 0 && parent.kind == NODE_VSTACK && parent.flags & NODE_FLAG_FIELD != 0
            field = p
        end
        r = _accessible_clip(parent, ui.theme, r)
        p = parent.parent
    end
    return inside && r.w > 0f0 && r.h > 0f0, r, field
end

function _accessible_text(buf::LayoutBuffer, n::LayoutNode, field::Int32)
    text = _node_str(buf, n.text_idx)
    value = n.kind == NODE_DROPDOWN ? text : ""
    name = n.kind == NODE_DROPDOWN ? "" : text
    field == 0 && return name, "", value, false
    group = buf.nodes[field]
    label = buf.nodes[group.first_child]
    last = buf.nodes[group.last_child]
    if n.kind == NODE_TEXT_INPUT || n.kind == NODE_DROPDOWN || isempty(name)
        name = _node_str(buf, label.text_idx)
    end
    description = last.kind == NODE_TEXT_WRAPPED ? _node_str(buf, last.text_idx) : ""
    return name, description, value, group.value != 0f0
end

function _capture_accessible!(s::AccessibilitySnapshot, ui::UIContext,
                              n::LayoutNode, role::AccessibleRole, rect::Rect, field::Int32)
    name, description, value, invalid = _accessible_text(ui.layout, n, field)
    disabled = _node_disabled(n)
    focused = !disabled && n.id != WIDGET_ID_NONE && ui.focus.focused_id == n.id
    checked = (role == ROLE_CHECKBOX || role == ROLE_SWITCH) && n.flags & NODE_FLAG_CHECKED != 0
    expanded = role == ROLE_COMBOBOX && n.flags & NODE_FLAG_OPEN != 0
    number = role == ROLE_SLIDER ? n.aux : role == ROLE_PROGRESS ? n.value : 0f0
    i = s.count + 1
    if i > length(s.nodes)
        capacity = max(8, 2 * length(s.nodes))
        resize!(s.nodes, capacity)
        resize!(s.names, capacity)
        resize!(s.descriptions, capacity)
        resize!(s.values, capacity)
    end
    s.nodes[i] = AccessibleNode(n.id, role, rect, focused, disabled, checked, expanded, invalid, number)
    s.names[i], s.descriptions[i], s.values[i] = name, description, value
    s.count = i
    return nothing
end

"""
    accessibility_snapshot!(snapshot, ui; language = snapshot.language)

Capture visible controls after [`end_frame!`](@ref). The topmost dialog or
popover masks the underlying layout. [`begin_field!`](@ref) supplies names
for text inputs and dropdowns, plus hints and errors. Actual keyboard focus
is independent of focus-ring visibility. The snapshot contains no text-buffer
contents. Only layout nodes participate. Custom drawing and overlay rows
are outside this API.
"""
function accessibility_snapshot!(s::AccessibilitySnapshot, ui::UIContext;
                                 language::String = s.language)::Nothing
    previous = s.count
    s.count = 0
    s.language = language
    buf = ui.layout
    dialog = _active_dialog(buf)
    for i in Int32(1):buf.count
        n = buf.nodes[i]
        role = _accessible_role(n.kind)
        (role == ROLE_NONE || _node_hidden(n)) && continue
        visible, r, field = _accessible_context(ui, i, dialog)
        visible || continue
        # Field labels and help text are already attached to their control.
        if role == ROLE_TEXT && field != 0
            group = buf.nodes[field]
            (group.first_child == i || group.last_child == i) && continue
        end
        _capture_accessible!(s, ui, n, role, r, field)
    end
    for i in s.count+1:previous
        s.names[i] = s.descriptions[i] = s.values[i] = ""
    end
    return nothing
end

"""
    request_focus!(ui::UIContext, node::AccessibleNode) -> Bool

Queue focus for a visible, enabled tab stop after capturing the frame.
The ID already includes its parent scope. Return false for disabled,
missing or non-focusable controls. Successful requests wake an idle window.
"""
function request_focus!(ui::UIContext, node::AccessibleNode)::Bool
    (node.disabled || node.id == WIDGET_ID_NONE) && return false
    f = ui.focus
    for i in 1:Int(f.focus_count)
        f.focus_order[i] == node.id || continue
        f.requested_focus = node.id
        ui_request_frame!(ui)
        return true
    end
    return false
end
