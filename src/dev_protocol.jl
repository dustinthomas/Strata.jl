# Pure-Core Framed Binary Protocol (`DevCodec`) for Engineer Dev Mode & Live Attach (M10-S2).
# Zero I/O, zero ccall, zero Framebuffer — every method capped at CC <= 12 & 0 B/frame.

const DEV_PROTO_MAGIC     = UInt16(0x5347) # "SG"
const DEV_PROTO_VERSION   = UInt8(0x01)
const DEV_HDR_BYTES       = Int32(12)
const MAX_DEV_FRAME_BYTES = Int32(262_144)
"""
    DEV_PROTO_MAGIC
    DEV_PROTO_VERSION
    DEV_HDR_BYTES
    MAX_DEV_FRAME_BYTES

Framing constants (`"SG"` magic, protocol version `1`, 12-byte header, 256 KiB max frame)
for [`DevCodec`](@ref).
"""
DEV_PROTO_MAGIC, DEV_PROTO_VERSION, DEV_HDR_BYTES, MAX_DEV_FRAME_BYTES

@enum DevMsgType::UInt8 begin
    DEV_MSG_HELLO          = 0x01
    DEV_MSG_ACK            = 0x02
    DEV_MSG_ERR            = 0x03
    DEV_MSG_PING           = 0x04
    DEV_MSG_PONG           = 0x05
    DEV_MSG_GET_TREE       = 0x10
    DEV_MSG_TREE_SNAP      = 0x11
    DEV_MSG_SET_OVERLAY    = 0x12
    DEV_MSG_SET_OVERRIDE   = 0x13
    DEV_MSG_CLEAR_OVERRIDE = 0x14
    DEV_MSG_GET_KNOBS      = 0x20
    DEV_MSG_KNOBS_SNAP     = 0x21
    DEV_MSG_SET_KNOB       = 0x22
    DEV_MSG_TRIGGER_CMD    = 0x23
    DEV_MSG_SYNC_SCENE     = 0x30
    DEV_MSG_CAPTURE_PNG    = 0x40
    DEV_MSG_CAPTURE_RES    = 0x41
end
"""
    DevMsgType
    DEV_MSG_HELLO
    DEV_MSG_ACK
    DEV_MSG_ERR
    DEV_MSG_PING
    DEV_MSG_PONG
    DEV_MSG_GET_TREE
    DEV_MSG_TREE_SNAP
    DEV_MSG_SET_OVERLAY
    DEV_MSG_SET_OVERRIDE
    DEV_MSG_CLEAR_OVERRIDE
    DEV_MSG_GET_KNOBS
    DEV_MSG_KNOBS_SNAP
    DEV_MSG_SET_KNOB
    DEV_MSG_TRIGGER_CMD
    DEV_MSG_SYNC_SCENE
    DEV_MSG_CAPTURE_PNG
    DEV_MSG_CAPTURE_RES

Wire message opcode (`UInt8` enum) for [`DevFrameHeader`](@ref) in [`DevServer`](@ref) / [`DevClient`](@ref).
"""
DevMsgType, DEV_MSG_HELLO, DEV_MSG_ACK, DEV_MSG_ERR, DEV_MSG_PING, DEV_MSG_PONG,
DEV_MSG_GET_TREE, DEV_MSG_TREE_SNAP, DEV_MSG_SET_OVERLAY, DEV_MSG_SET_OVERRIDE, DEV_MSG_CLEAR_OVERRIDE,
DEV_MSG_GET_KNOBS, DEV_MSG_KNOBS_SNAP, DEV_MSG_SET_KNOB, DEV_MSG_TRIGGER_CMD,
DEV_MSG_SYNC_SCENE, DEV_MSG_CAPTURE_PNG, DEV_MSG_CAPTURE_RES

const DEV_CAP_INSPECT  = UInt16(1 << 0)
const DEV_CAP_OVERRIDE = UInt16(1 << 1)
const DEV_CAP_KNOBS    = UInt16(1 << 2)
const DEV_CAP_SCENE    = UInt16(1 << 3)
const DEV_CAP_CAPTURE  = UInt16(1 << 4)
const DEV_CAP_ALL      = DEV_CAP_INSPECT | DEV_CAP_OVERRIDE | DEV_CAP_KNOBS | DEV_CAP_SCENE | DEV_CAP_CAPTURE
"""
    DEV_CAP_INSPECT
    DEV_CAP_OVERRIDE
    DEV_CAP_KNOBS
    DEV_CAP_SCENE
    DEV_CAP_CAPTURE
    DEV_CAP_ALL

Capability bitmask flags (`UInt16`) negotiated during `DEV_MSG_HELLO` / `DEV_MSG_ACK` handshake.
"""
DEV_CAP_INSPECT, DEV_CAP_OVERRIDE, DEV_CAP_KNOBS, DEV_CAP_SCENE, DEV_CAP_CAPTURE, DEV_CAP_ALL

"""
    DevFrameHeader

12-byte `isbits` decoded header for a [`DevCodec`](@ref) wire frame.
"""
struct DevFrameHeader
    magic::UInt16
    version::UInt8
    msg_type::DevMsgType
    flags::UInt16
    req_id::UInt16
    len::UInt32
end

"""
    DevCodec(; buf_cap = Int(MAX_DEV_FRAME_BYTES) + Int(DEV_HDR_BYTES) * 2)

Preallocated streaming binary frame encoder/decoder for the Live Attach protocol (`0 B` steady-state).

# Stable fields

None. Feed and read frames with `dev_codec_feed!` and `dev_codec_next_frame!`.

# Do not read or construct positionally

The byte buffers are codec scratch. Do not build a `DevCodec` by field position.
"""
mutable struct DevCodec
    rx_buf::Vector{UInt8}
    rx_len::Int32
    tx_buf::Vector{UInt8}
    tx_head::Int32
    tx_tail::Int32
    frame_payload::Vector{UInt8}
    protocol_error::Bool
end

function DevCodec(; buf_cap::Int = Int(MAX_DEV_FRAME_BYTES) + Int(DEV_HDR_BYTES) * 2)
    cap = max(buf_cap, Int(MAX_DEV_FRAME_BYTES) + Int(DEV_HDR_BYTES))
    return DevCodec(
        zeros(UInt8, cap), Int32(0),
        zeros(UInt8, cap), Int32(0), Int32(0),
        zeros(UInt8, Int(MAX_DEV_FRAME_BYTES)), false
    )
end

"""
    dev_codec_reset!(c::DevCodec)

Reset RX/TX cursors in `c` to empty (`0 B` allocation).
"""
function dev_codec_reset!(c::DevCodec)::Nothing
    c.rx_len = Int32(0)
    c.tx_head = Int32(0)
    c.tx_tail = Int32(0)
    c.protocol_error = false
    return nothing
end

# ---------------------------------------------------------------------------
# Little-Endian Binary Encoding / Decoding Primitives (0 B/frame)
# ---------------------------------------------------------------------------

"""
    dev_put_u16!(buf::Vector{UInt8}, off::Int, v::UInt16) -> Int

Write little-endian `UInt16` `v` into `buf` at 1-based offset `off`, returning `off + 2`.
"""
@inline function dev_put_u16!(buf::Vector{UInt8}, off::Int, v::UInt16)::Int
    @inbounds begin
        buf[off]     = UInt8(v & 0xff)
        buf[off + 1] = UInt8((v >> 8) & 0xff)
    end
    return off + 2
end

"""
    dev_put_u32!(buf::Vector{UInt8}, off::Int, v::UInt32) -> Int

Write little-endian `UInt32` `v` into `buf` at 1-based offset `off`, returning `off + 4`.
"""
@inline function dev_put_u32!(buf::Vector{UInt8}, off::Int, v::UInt32)::Int
    @inbounds for k in 0:3
        buf[off + k] = UInt8((v >> (8 * k)) & 0xff)
    end
    return off + 4
end

"""
    dev_put_u64!(buf::Vector{UInt8}, off::Int, v::UInt64) -> Int

Write little-endian `UInt64` `v` into `buf` at 1-based offset `off`, returning `off + 8`.
"""
@inline function dev_put_u64!(buf::Vector{UInt8}, off::Int, v::UInt64)::Int
    @inbounds for k in 0:7
        buf[off + k] = UInt8((v >> (8 * k)) & 0xff)
    end
    return off + 8
end

"""
    dev_put_f32!(buf::Vector{UInt8}, off::Int, v::Float32) -> Int

Write IEEE-754 little-endian `Float32` `v` into `buf` at 1-based offset `off`, returning `off + 4`.
"""
@inline dev_put_f32!(buf::Vector{UInt8}, off::Int, v::Float32)::Int =
    dev_put_u32!(buf, off, reinterpret(UInt32, v))

"""
    dev_put_f64!(buf::Vector{UInt8}, off::Int, v::Float64) -> Int

Write IEEE-754 little-endian `Float64` `v` into `buf` at 1-based offset `off`, returning `off + 8`.
"""
@inline dev_put_f64!(buf::Vector{UInt8}, off::Int, v::Float64)::Int =
    dev_put_u64!(buf, off, reinterpret(UInt64, v))

"""
    dev_get_u16(buf::Vector{UInt8}, off::Int) -> UInt16

Read little-endian `UInt16` from `buf` at 1-based offset `off`.
"""
@inline function dev_get_u16(buf::Vector{UInt8}, off::Int)::UInt16
    @inbounds return UInt16(buf[off]) | (UInt16(buf[off + 1]) << 8)
end

"""
    dev_get_u32(buf::Vector{UInt8}, off::Int) -> UInt32

Read little-endian `UInt32` from `buf` at 1-based offset `off`.
"""
@inline function dev_get_u32(buf::Vector{UInt8}, off::Int)::UInt32
    v = UInt32(0)
    @inbounds for k in 0:3
        v |= UInt32(buf[off + k]) << (8 * k)
    end
    return v
end

"""
    dev_get_u64(buf::Vector{UInt8}, off::Int) -> UInt64

Read little-endian `UInt64` from `buf` at 1-based offset `off`.
"""
@inline function dev_get_u64(buf::Vector{UInt8}, off::Int)::UInt64
    v = UInt64(0)
    @inbounds for k in 0:7
        v |= UInt64(buf[off + k]) << (8 * k)
    end
    return v
end

"""
    dev_get_f32(buf::Vector{UInt8}, off::Int) -> Float32

Read IEEE-754 little-endian `Float32` from `buf` at 1-based offset `off`.
"""
@inline dev_get_f32(buf::Vector{UInt8}, off::Int)::Float32 =
    reinterpret(Float32, dev_get_u32(buf, off))

"""
    dev_get_f64(buf::Vector{UInt8}, off::Int) -> Float64

Read IEEE-754 little-endian `Float64` from `buf` at 1-based offset `off`.
"""
@inline dev_get_f64(buf::Vector{UInt8}, off::Int)::Float64 =
    reinterpret(Float64, dev_get_u64(buf, off))

# ---------------------------------------------------------------------------
# Framing Accumulator (RX) & Bounded Send Buffer (TX)
# ---------------------------------------------------------------------------

"""
    dev_codec_feed!(c::DevCodec, data::Vector{UInt8}, n::Int) -> Bool

Append `n` received bytes from `data` into `c`'s RX buffer (`0 B` steady-state).
"""
function dev_codec_feed!(c::DevCodec, data::Vector{UInt8}, n::Int)::Bool
    c.protocol_error && return false
    n <= 0 && return true
    cur = Int(c.rx_len)
    (cur + n > length(c.rx_buf) || n > length(data)) && (c.protocol_error = true; return false)
    @inbounds for i in 1:n
        c.rx_buf[cur + i] = data[i]
    end
    c.rx_len = Int32(cur + n)
    return true
end

@inline function _dev_valid_msg_type(b::UInt8)::Bool
    return (b >= 0x01 && b <= 0x05) || (b >= 0x10 && b <= 0x14) ||
           (b >= 0x20 && b <= 0x23) || b == 0x30 || b == 0x40 || b == 0x41
end

@inline _dev_valid_align(b::UInt8)::Bool = b <= UInt8(3)
@inline _dev_valid_node_kind(b::UInt8)::Bool =
    b >= UInt8(NODE_HSTACK) && b <= UInt8(_NODE_KIND_LAST)
@inline _dev_valid_knob_kind(b::UInt8)::Bool = b <= UInt8(4)

"""
    dev_codec_next_frame!(c::DevCodec) -> Tuple{Bool, DevFrameHeader}

Decode the next complete frame from `c.rx_buf`, populating `c.rx_payload` (`0 B` allocation).
"""
function dev_codec_next_frame!(c::DevCodec)::Tuple{Bool, DevFrameHeader}
    empty_hdr = DevFrameHeader(UInt16(0), UInt8(0), DEV_MSG_ERR, UInt16(0), UInt16(0), UInt32(0))
    c.protocol_error && return (false, empty_hdr)
    rlen = Int(c.rx_len)
    rlen < Int(DEV_HDR_BYTES) && return (false, empty_hdr)

    magic = dev_get_u16(c.rx_buf, 1)
    ver = @inbounds c.rx_buf[3]
    mt_raw = @inbounds c.rx_buf[4]
    flags = dev_get_u16(c.rx_buf, 5)
    req_id = dev_get_u16(c.rx_buf, 7)
    plen = dev_get_u32(c.rx_buf, 9)
    if magic != DEV_PROTO_MAGIC || ver != DEV_PROTO_VERSION || plen > UInt32(MAX_DEV_FRAME_BYTES) || !_dev_valid_msg_type(mt_raw)
        c.protocol_error = true
        return (false, empty_hdr)
    end
    total = Int(DEV_HDR_BYTES) + Int(plen)
    rlen < total && return (false, empty_hdr)

    @inbounds for i in 1:Int(plen)
        c.frame_payload[i] = c.rx_buf[Int(DEV_HDR_BYTES) + i]
    end
    rem_len = rlen - total
    @inbounds for i in 1:rem_len
        c.rx_buf[i] = c.rx_buf[total + i]
    end
    c.rx_len = Int32(rem_len)
    hdr = DevFrameHeader(magic, ver, DevMsgType(mt_raw), flags, req_id, plen)
    return (true, hdr)
end

"""
    dev_codec_tx_avail(c::DevCodec) -> Int

Return the number of pending encoded TX bytes queued in `c` (`0 B` allocation).
"""
@inline dev_codec_tx_avail(c::DevCodec)::Int = Int(c.tx_tail - c.tx_head)

"""
    dev_codec_tx_advance!(c::DevCodec, sent::Int)

Advance `c`'s TX read cursor by `sent` bytes after a non-blocking socket write (`0 B` allocation).
"""
function dev_codec_tx_advance!(c::DevCodec, sent::Int)::Nothing
    sent <= 0 && return nothing
    nh = Int(c.tx_head) + sent
    tl = Int(c.tx_tail)
    if nh >= tl
        c.tx_head = Int32(0)
        c.tx_tail = Int32(0)
    else
        rem_len = tl - nh
        @inbounds for i in 1:rem_len
            c.tx_buf[i] = c.tx_buf[nh + i]
        end
        c.tx_head = Int32(0)
        c.tx_tail = Int32(rem_len)
    end
    return nothing
end

"""
    dev_codec_queue_frame!(c::DevCodec, msg_type::DevMsgType, req_id::UInt16, payload::Vector{UInt8}, plen::Int; flags = UInt16(0)) -> Bool

Encode and enqueue a wire frame into `c.tx_buf` (`0 B` steady-state).
"""
function dev_codec_queue_frame!(c::DevCodec, msg_type::DevMsgType, req_id::UInt16,
                                payload::Vector{UInt8}, plen::Int;
                                flags::UInt16 = UInt16(0))::Bool
    (plen < 0 || plen > Int(MAX_DEV_FRAME_BYTES) || plen > length(payload)) && return false
    need = Int(DEV_HDR_BYTES) + plen
    tl = Int(c.tx_tail)
    if tl + need > length(c.tx_buf)
        # Compact consumed prefix if any
        if c.tx_head > Int32(0)
            dev_codec_tx_advance!(c, 0)
            tl = Int(c.tx_tail)
        end
        tl + need > length(c.tx_buf) && return false
    end
    off = tl + 1
    off = dev_put_u16!(c.tx_buf, off, DEV_PROTO_MAGIC)
    @inbounds c.tx_buf[off] = DEV_PROTO_VERSION
    @inbounds c.tx_buf[off + 1] = UInt8(msg_type)
    off += 2
    off = dev_put_u16!(c.tx_buf, off, flags)
    off = dev_put_u16!(c.tx_buf, off, req_id)
    off = dev_put_u32!(c.tx_buf, off, UInt32(plen))
    @inbounds for i in 1:plen
        c.tx_buf[off + i - 1] = payload[i]
    end
    c.tx_tail = Int32(tl + need)
    return true
end

# ---------------------------------------------------------------------------
# Typed Payload Codecs (Overrides, Tree Snapshot, Knobs Snapshot)
# ---------------------------------------------------------------------------

"""
    DEV_OVERRIDE_WIRE_BYTES

Fixed wire size (`52` bytes) of a serialized [`DevOverride`](@ref).
"""
const DEV_OVERRIDE_WIRE_BYTES = 52

"""
    dev_encode_override!(buf::Vector{UInt8}, off::Int, ov::DevOverride) -> Int

Serialize `ov` into `buf` at offset `off`, returning `off + DEV_OVERRIDE_WIRE_BYTES`.
"""
function dev_encode_override!(buf::Vector{UInt8}, off::Int, ov::DevOverride)::Int
    off = dev_put_u64!(buf, off, ov.key)
    off = dev_put_u16!(buf, off, ov.mask)
    @inbounds buf[off] = ov.flags
    @inbounds buf[off + 1] = UInt8(ov.align)
    off += 2
    off = dev_put_f32!(buf, off, ov.dx)
    off = dev_put_f32!(buf, off, ov.dy)
    off = dev_put_f32!(buf, off, ov.fixed_w)
    off = dev_put_f32!(buf, off, ov.fixed_h)
    off = dev_put_f32!(buf, off, ov.padding.top)
    off = dev_put_f32!(buf, off, ov.padding.right)
    off = dev_put_f32!(buf, off, ov.padding.bottom)
    off = dev_put_f32!(buf, off, ov.padding.left)
    off = dev_put_f32!(buf, off, ov.gap)
    off = dev_put_f32!(buf, off, ov.weight)
    off = dev_put_u32!(buf, off, ov.color_bg.argb)
    return off
end

"""
    dev_decode_override(buf::Vector{UInt8}, off::Int) -> DevOverride

Deserialize a [`DevOverride`](@ref) from `buf` at 1-based offset `off`.
"""
function dev_decode_override(buf::Vector{UInt8}, off::Int)::DevOverride
    key = dev_get_u64(buf, off); off += 8
    mask = dev_get_u16(buf, off); off += 2
    flags = @inbounds buf[off]
    al_raw = @inbounds buf[off + 1]
    al = _dev_valid_align(al_raw) ? Align(al_raw) : ALIGN_START; off += 2
    dx = dev_get_f32(buf, off); off += 4
    dy = dev_get_f32(buf, off); off += 4
    fw = dev_get_f32(buf, off); off += 4
    fh = dev_get_f32(buf, off); off += 4
    pt = dev_get_f32(buf, off); off += 4
    pr = dev_get_f32(buf, off); off += 4
    pb = dev_get_f32(buf, off); off += 4
    pl = dev_get_f32(buf, off); off += 4
    gp = dev_get_f32(buf, off); off += 4
    wt = dev_get_f32(buf, off); off += 4
    bg = ColorRGBA(dev_get_u32(buf, off))
    return DevOverride(key, mask, flags, al, dx, dy, fw, fh, Edges(pt, pr, pb, pl), gp, wt, bg)
end

"""
    dev_encode_tree_snapshot!(buf::Vector{UInt8}, ui::UIContext) -> Int

Serialize `ui.layout` nodes and `ui.dev.selected_key` into `buf`, returning payload byte count.
"""
function dev_encode_tree_snapshot!(buf::Vector{UInt8}, ui::UIContext)::Int
    cnt = Int(ui.layout.count)
    # 12 bytes header + 32 bytes per node
    max_n = min(cnt, div(length(buf) - 12, 32))
    off = 1
    off = dev_put_u32!(buf, off, UInt32(max_n))
    off = dev_put_u64!(buf, off, ui.dev.selected_key)
    @inbounds for i in 1:max_n
        n = ui.layout.nodes[i]
        k = i <= length(ui.dev.node_keys) ? ui.dev.node_keys[i] : n.id.raw
        off = dev_put_u64!(buf, off, k)
        buf[off] = UInt8(n.kind)
        buf[off + 1] = n._pad
        off += 2
        off = dev_put_u16!(buf, off, UInt16(clamp(Int(n.parent), 0, 65535)))
        off = dev_put_u32!(buf, off, UInt32(i))
        off = dev_put_f32!(buf, off, n.rect.x)
        off = dev_put_f32!(buf, off, n.rect.y)
        off = dev_put_f32!(buf, off, n.rect.w)
        off = dev_put_f32!(buf, off, n.rect.h)
    end
    return off - 1
end

"""
    dev_encode_knobs_snapshot!(buf::Vector{UInt8}, tbl::DevKnobTable) -> Int

Serialize all [`DevKnobEntry`](@ref) items in `tbl` into `buf`, returning payload byte count.
"""
function dev_encode_knobs_snapshot!(buf::Vector{UInt8}, tbl::DevKnobTable)::Int
    cnt = Int(tbl.count)
    off = 1
    off = dev_put_u32!(buf, off, UInt32(cnt))
    @inbounds for i in 1:cnt
        e = tbl.entries[i]
        nm = tbl.names[e.name_idx]
        nlen = min(ncodeunits(nm), 64)
        off + 44 + nlen > length(buf) && break
        off = dev_put_u64!(buf, off, e.hash)
        buf[off] = UInt8(e.kind)
        buf[off + 1] = e.val_bool ? UInt8(1) : UInt8(0)
        off += 2
        off = dev_put_u16!(buf, off, UInt16(nlen))
        off = dev_put_f64!(buf, off, e.val_f64)
        off = dev_put_f64!(buf, off, e.min_f64)
        off = dev_put_f64!(buf, off, e.max_f64)
        off = dev_put_u32!(buf, off, reinterpret(UInt32, e.val_i32))
        off = dev_put_u32!(buf, off, reinterpret(UInt32, e.min_i32))
        off = dev_put_u32!(buf, off, reinterpret(UInt32, e.max_i32))
        for j in 1:nlen
            buf[off + j - 1] = codeunit(nm, j)
        end
        off += nlen
    end
    return off - 1
end

"""
    RemoteTreeNode

Decoded layout tree node received by [`DevClient`](@ref) via [`dev_decode_tree_snapshot!`](@ref).
"""
struct RemoteTreeNode
    key::UInt64
    kind::NodeKind
    pad::UInt8
    parent_idx::UInt16
    node_idx::UInt32
    rect::Rect
end

"""
    dev_decode_tree_snapshot!(out::Vector{RemoteTreeNode}, buf::Vector{UInt8}, plen::Int) -> Tuple{Int32, UInt64}

Decode a tree snapshot payload into `out`, returning `(node_count, selected_key)`.
"""
function dev_decode_tree_snapshot!(out::Vector{RemoteTreeNode}, buf::Vector{UInt8}, plen::Int)::Tuple{Int32, UInt64}
    plen < 12 && return (Int32(0), UInt64(0))
    cnt = Int(dev_get_u32(buf, 1))
    sel = dev_get_u64(buf, 5)
    avail = min(cnt, div(plen - 12, 32))
    if length(out) < avail
        resize!(out, max(avail, 64))
    end
    off = 13
    @inbounds for i in 1:avail
        k = dev_get_u64(buf, off); off += 8
        kd_raw = buf[off]; pd = buf[off + 1]; off += 2
        _dev_valid_node_kind(kd_raw) || return (Int32(0), UInt64(0))
        kd = NodeKind(kd_raw)
        pi = dev_get_u16(buf, off); off += 2
        ni = dev_get_u32(buf, off); off += 4
        rx = dev_get_f32(buf, off); ry = dev_get_f32(buf, off + 4)
        rw = dev_get_f32(buf, off + 8); rh = dev_get_f32(buf, off + 12); off += 16
        out[i] = RemoteTreeNode(k, kd, pd, pi, ni, Rect(rx, ry, rw, rh))
    end
    return (Int32(avail), sel)
end

"""
    RemoteKnobInfo

Decoded live-knob entry received by [`DevClient`](@ref) via [`dev_decode_knobs_snapshot!`](@ref).
"""
struct RemoteKnobInfo
    hash::UInt64
    kind::KnobKind
    val_bool::Bool
    val_f64::Float64
    min_f64::Float64
    max_f64::Float64
    val_i32::Int32
    min_i32::Int32
    max_i32::Int32
    name::String
end

"""
    dev_decode_knobs_snapshot!(out::Vector{RemoteKnobInfo}, buf::Vector{UInt8}, plen::Int) -> Int32

Decode a knobs snapshot payload into `out`, returning the number of knobs decoded.
"""
function dev_decode_knobs_snapshot!(out::Vector{RemoteKnobInfo}, buf::Vector{UInt8}, plen::Int)::Int32
    plen < 4 && return Int32(0)
    cnt = Int(dev_get_u32(buf, 1))
    off = 5
    empty!(out)
    @inbounds for _ in 1:cnt
        off + 43 > plen && break
        h = dev_get_u64(buf, off); off += 8
        kd_raw = buf[off]; vb = buf[off + 1] != 0x00; off += 2
        _dev_valid_knob_kind(kd_raw) || break
        kd = KnobKind(kd_raw)
        nlen = Int(dev_get_u16(buf, off)); off += 2
        vf = dev_get_f64(buf, off); mnf = dev_get_f64(buf, off + 8); mxf = dev_get_f64(buf, off + 16); off += 24
        vi = reinterpret(Int32, dev_get_u32(buf, off))
        mni = reinterpret(Int32, dev_get_u32(buf, off + 4))
        mxi = reinterpret(Int32, dev_get_u32(buf, off + 8)); off += 12
        off + nlen - 1 > plen && break
        nb = Vector{UInt8}(undef, nlen)
        for j in 1:nlen
            nb[j] = buf[off + j - 1]
        end
        off += nlen
        push!(out, RemoteKnobInfo(h, kd, vb, vf, mnf, mxf, vi, mni, mxi, String(nb)))
    end
    return Int32(length(out))
end
