# Pure-Core Engineer Dev Mode State, Override Table & Immediate-Mode Dev Knobs (M10-S1).
# Included BEFORE layout_engine.jl: zero I/O, zero ccall, zero Framebuffer, zero LayoutNode dependency.

const DEV_OVR_DX       = UInt16(1 << 0)
const DEV_OVR_DY       = UInt16(1 << 1)
const DEV_OVR_W        = UInt16(1 << 2)
const DEV_OVR_H        = UInt16(1 << 3)
const DEV_OVR_PAD      = UInt16(1 << 4)
const DEV_OVR_GAP      = UInt16(1 << 5)
const DEV_OVR_WEIGHT   = UInt16(1 << 6)
const DEV_OVR_ALIGN    = UInt16(1 << 7)
const DEV_OVR_BG       = UInt16(1 << 8)
const DEV_OVR_HIDDEN   = UInt16(1 << 9)
"""
    DEV_OVR_DX
    DEV_OVR_DY
    DEV_OVR_W
    DEV_OVR_H
    DEV_OVR_PAD
    DEV_OVR_GAP
    DEV_OVR_WEIGHT
    DEV_OVR_ALIGN
    DEV_OVR_BG
    DEV_OVR_HIDDEN

Field bitmasks (`UInt16`) indicating which layout override properties are active in [`DevOverride`](@ref).
"""
DEV_OVR_DX, DEV_OVR_DY, DEV_OVR_W, DEV_OVR_H, DEV_OVR_PAD, DEV_OVR_GAP,
DEV_OVR_WEIGHT, DEV_OVR_ALIGN, DEV_OVR_BG, DEV_OVR_HIDDEN

const DEV_OVR_FLAG_HIDDEN     = UInt8(0x01)
const DEV_OVR_FLAG_STRUCTURAL = UInt8(0x02)
"""
    DEV_OVR_FLAG_HIDDEN
    DEV_OVR_FLAG_STRUCTURAL

Option flags (`UInt8`) stored in [`DevOverride`](@ref) `.flags`.
"""
DEV_OVR_FLAG_HIDDEN, DEV_OVR_FLAG_STRUCTURAL

"""
    DevOverride(key::UInt64; ...)

Concrete `isbits` live layout/style override record keyed by structural node hash `key`
in [`DevOverrideTable`](@ref).
"""
struct DevOverride
    key::UInt64
    mask::UInt16
    flags::UInt8
    align::Align
    dx::Float32
    dy::Float32
    fixed_w::Float32
    fixed_h::Float32
    padding::Edges
    gap::Float32
    weight::Float32
    color_bg::ColorRGBA
end

@inline function DevOverride(key::UInt64;
                             mask::UInt16 = UInt16(0),
                             flags::UInt8 = UInt8(0),
                             align::Align = ALIGN_STRETCH,
                             dx::Float32 = 0.0f0,
                             dy::Float32 = 0.0f0,
                             fixed_w::Float32 = 0.0f0,
                             fixed_h::Float32 = 0.0f0,
                             padding::Edges = Edges(0.0f0),
                             gap::Float32 = 0.0f0,
                             weight::Float32 = 0.0f0,
                             color_bg::ColorRGBA = ColorRGBA(0x00000000))::DevOverride
    return DevOverride(key, mask, flags, align, dx, dy, fixed_w, fixed_h, padding, gap, weight, color_bg)
end

@inline _empty_dev_override()::DevOverride = DevOverride(UInt64(0))

"""
    DevOverrideTable

Open-addressing hash table of active [`DevOverride`](@ref) records (`0 B` steady-state lookup).

# Stable fields

None. Use `dev_get_override`, `dev_set_override!`, and `dev_clear_override!`.

# Do not read or construct positionally

`entries` and `count` are the table. Do not build a `DevOverrideTable` by field position.
"""
mutable struct DevOverrideTable
    entries::Vector{DevOverride}
    count::Int32
end

DevOverrideTable() = DevOverrideTable(DevOverride[], Int32(0))

@inline function _dev_slot_index(key::UInt64, cap::Int)::Int
    return Int(rem(key * UInt64(11400714819323198485), UInt64(cap))) + 1
end

function _dev_table_rehash!(tbl::DevOverrideTable, new_cap::Int)::Nothing
    old = tbl.entries
    entries = fill(_empty_dev_override(), new_cap)
    @inbounds for e in old
        e.key == UInt64(0) && continue
        idx = _dev_slot_index(e.key, new_cap)
        while entries[idx].key != UInt64(0)
            idx = idx == new_cap ? 1 : (idx + 1)
        end
        entries[idx] = e
    end
    tbl.entries = entries
    return nothing
end

"""
    dev_get_override(tbl::DevOverrideTable, key::UInt64) -> Tuple{Bool, DevOverride}

Look up `key` in `tbl`, returning `(found, override)` (`0 B` allocation).
"""
function dev_get_override(tbl::DevOverrideTable, key::UInt64)::Tuple{Bool, DevOverride}
    cap = length(tbl.entries)
    (cap == 0 || key == UInt64(0)) && return (false, _empty_dev_override())
    idx = _dev_slot_index(key, cap)
    @inbounds for _ in 1:cap
        e = tbl.entries[idx]
        e.key == UInt64(0) && return (false, _empty_dev_override())
        e.key == key && return (true, e)
        idx = idx == cap ? 1 : (idx + 1)
    end
    return (false, _empty_dev_override())
end

"""
    dev_set_override!(tbl::DevOverrideTable, ov::DevOverride)
    dev_set_override!(ui::UIContext, ov::DevOverride)

Insert or update [`DevOverride`](@ref) `ov` in `tbl` (or `ui.dev.overrides`).
"""
function dev_set_override!(tbl::DevOverrideTable, ov::DevOverride)::Nothing
    ov.key == UInt64(0) && return nothing
    cap = length(tbl.entries)
    if cap == 0
        _dev_table_rehash!(tbl, 32)
        cap = 32
    elseif Int(tbl.count) * 10 >= cap * 6
        _dev_table_rehash!(tbl, cap * 2)
        cap = length(tbl.entries)
    end
    idx = _dev_slot_index(ov.key, cap)
    @inbounds while true
        cur = tbl.entries[idx]
        if cur.key == UInt64(0)
            tbl.entries[idx] = ov
            tbl.count += Int32(1)
            return nothing
        elseif cur.key == ov.key
            tbl.entries[idx] = ov
            return nothing
        end
        idx = idx == cap ? 1 : (idx + 1)
    end
end

@inline function _dev_in_cyclic_interval(k::Int, i::Int, j::Int)::Bool
    return i <= j ? (i < k && k <= j) : (k > i || k <= j)
end

"""
    dev_clear_override!(tbl::DevOverrideTable, key::UInt64) -> Bool
    dev_clear_override!(ui::UIContext, key::UInt64) -> Bool

Remove the [`DevOverride`](@ref) for `key` from `tbl` (or `ui.dev.overrides`), returning `true` if removed.
"""
function dev_clear_override!(tbl::DevOverrideTable, key::UInt64)::Bool
    cap = length(tbl.entries)
    (cap == 0 || key == UInt64(0)) && return false
    idx = _dev_slot_index(key, cap)
    found = 0
    @inbounds for _ in 1:cap
        e = tbl.entries[idx]
        e.key == UInt64(0) && break
        if e.key == key
            found = idx
            break
        end
        idx = idx == cap ? 1 : (idx + 1)
    end
    found == 0 && return false

    # Knuth backward-shift deletion keeps linear-probe chains intact
    i = found
    j = found
    @inbounds while true
        j = j == cap ? 1 : (j + 1)
        ej = tbl.entries[j]
        if ej.key == UInt64(0)
            tbl.entries[i] = _empty_dev_override()
            tbl.count -= Int32(1)
            return true
        end
        k = _dev_slot_index(ej.key, cap)
        if !_dev_in_cyclic_interval(k, i, j)
            tbl.entries[i] = ej
            i = j
        end
    end
end

"""
    dev_clear_all_overrides!(tbl::DevOverrideTable)

Remove all [`DevOverride`](@ref) entries from `tbl` (`0 B` allocation).
"""
function dev_clear_all_overrides!(tbl::DevOverrideTable)::Nothing
    @inbounds for i in 1:length(tbl.entries)
        tbl.entries[i] = _empty_dev_override()
    end
    tbl.count = Int32(0)
    return nothing
end

# ---------------------------------------------------------------------------
# Immediate-Mode Dev Knobs (Zero Closures, Zero Ref{T}, --trim=safe)
# ---------------------------------------------------------------------------

@enum KnobKind::UInt8 begin
    KNOB_F32  = 0x01
    KNOB_F64  = 0x02
    KNOB_I32  = 0x03
    KNOB_BOOL = 0x04
    KNOB_CMD  = 0x05
end
"""
    KnobKind
    KNOB_F32
    KNOB_F64
    KNOB_I32
    KNOB_BOOL
    KNOB_CMD

Value kind (`UInt8` enum) for live-tunable [`DevKnobEntry`](@ref) items registered via [`dev_knob!`](@ref) or [`dev_command!`](@ref).
"""
KnobKind, KNOB_F32, KNOB_F64, KNOB_I32, KNOB_BOOL, KNOB_CMD

"""
    DevKnobEntry

Concrete `isbits` entry in [`DevKnobTable`](@ref) storing a live-tunable parameter or command trigger.

`_pad`, `_pad2`, and `_pad3` are frozen encoding. They are not a user knob.

# Stable fields

None for application code. Register knobs with [`dev_knob!`](@ref) and commands with [`dev_command!`](@ref).

# Do not read or construct positionally

Do not read the `_pad*` fields and do not build a `DevKnobEntry` by field position.
"""
struct DevKnobEntry
    hash::UInt64
    kind::KnobKind
    dirty_from_dev::Bool
    triggered::Bool
    _pad::UInt8
    name_idx::Int32
    last_seen_frame::UInt32
    val_f64::Float64
    min_f64::Float64
    max_f64::Float64
    val_i32::Int32
    min_i32::Int32
    max_i32::Int32
    val_bool::Bool
    _pad2::UInt8
    _pad3::UInt16
end

"""
    DevKnobTable()

Registry of live-tunable parameters and commands populated by [`dev_knob!`](@ref) and [`dev_command!`](@ref).

# Stable fields

None. Use [`dev_knob!`](@ref) and [`dev_command!`](@ref).

# Do not read or construct positionally

`entries` and `names` are the registry. Do not build a `DevKnobTable` by field position.
"""
mutable struct DevKnobTable
    entries::Vector{DevKnobEntry}
    names::Vector{String}
    count::Int32
end

DevKnobTable() = DevKnobTable(DevKnobEntry[], String[], Int32(0))

@enum DevDragMode::UInt8 begin
    DEV_DRAG_NONE      = 0x00
    DEV_DRAG_MOVE      = 0x01
    DEV_DRAG_RESIZE_N  = 0x02
    DEV_DRAG_RESIZE_S  = 0x03
    DEV_DRAG_RESIZE_E  = 0x04
    DEV_DRAG_RESIZE_W  = 0x05
    DEV_DRAG_RESIZE_NW = 0x06
    DEV_DRAG_RESIZE_NE = 0x07
    DEV_DRAG_RESIZE_SW = 0x08
    DEV_DRAG_RESIZE_SE = 0x09
end
"""
    DevDragMode
    DEV_DRAG_NONE
    DEV_DRAG_MOVE
    DEV_DRAG_RESIZE_N
    DEV_DRAG_RESIZE_S
    DEV_DRAG_RESIZE_E
    DEV_DRAG_RESIZE_W
    DEV_DRAG_RESIZE_NW
    DEV_DRAG_RESIZE_NE
    DEV_DRAG_RESIZE_SW
    DEV_DRAG_RESIZE_SE

Active pointer drag/resize handle mode (`UInt8` enum) in [`DevState`](@ref).
"""
DevDragMode, DEV_DRAG_NONE, DEV_DRAG_MOVE, DEV_DRAG_RESIZE_N, DEV_DRAG_RESIZE_S,
DEV_DRAG_RESIZE_E, DEV_DRAG_RESIZE_W, DEV_DRAG_RESIZE_NW, DEV_DRAG_RESIZE_NE,
DEV_DRAG_RESIZE_SW, DEV_DRAG_RESIZE_SE

"""
    DevState()

Pure-Core Engineer Dev Mode state attached to [`UIContext`](@ref) (overlay toggles,
selected node, [`DevOverrideTable`](@ref), and [`DevKnobTable`](@ref)).

# Stable fields

`enabled` is the supported flag. Application code uses [`dev_knob!`](@ref) and [`dev_command!`](@ref).

# Do not read or construct positionally

Drag fields, node scratch, and the override table are inspector encoding. Do not read them and do not build a `DevState` by field position. New state belongs in an internal side table, not a new field.
"""
mutable struct DevState
    enabled::Bool
    pick_mode::Bool
    show_grid::Bool
    show_rulers::Bool
    show_box_model::Bool
    show_hud::Bool
    snap_grid::Bool
    grid_px::Float32
    selected_key::UInt64
    selected_node_idx::Int32
    hovered_node_idx::Int32
    drag_mode::DevDragMode
    drag_start_x::Float32
    drag_start_y::Float32
    drag_orig_dx::Float32
    drag_orig_dy::Float32
    drag_orig_w::Float32
    drag_orig_h::Float32
    dev_revision::UInt64
    node_keys::Vector{UInt64}
    node_structural::Vector{UInt8}
    node_clipped_rects::Vector{Rect}
    node_dx::Vector{Float32}
    node_dy::Vector{Float32}
    overrides::DevOverrideTable
    knobs::DevKnobTable
    masked_input::InputState
end

function DevState()
    return DevState(
        false, false, true, true, true, true, true, 16.0f0,
        UInt64(0), Int32(0), Int32(0),
        DEV_DRAG_NONE, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0,
        UInt64(0),
        UInt64[], UInt8[], Rect[], Float32[], Float32[],
        DevOverrideTable(), DevKnobTable(), InputState()
    )
end

"""
    dev_enable!(dev::DevState, on::Bool)
    dev_enable!(ui::UIContext, on::Bool)

Enable or disable Engineer Dev Mode (`dev.enabled = on` and `dev.pick_mode = on`).
"""
function dev_enable!(dev::DevState, on::Bool)::Nothing
    dev.enabled = on
    dev.pick_mode = on
    if !on
        dev.drag_mode = DEV_DRAG_NONE
        dev.hovered_node_idx = Int32(0)
    end
    dev.dev_revision += UInt64(1)
    return nothing
end
