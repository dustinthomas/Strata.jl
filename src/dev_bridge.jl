# Authenticated Loopback TCP DevServer & Transport Bridge (Platform Shell, M10-S2).
# Polls IOPollEndpoint + Pure-Core DevCodec outside @allocated at 0 B/frame idle.

"""
    dev_generate_token() -> UInt64

Generate a random 64-bit authentication token for [`DevServer`](@ref) loopback attach.
"""
function dev_generate_token()::UInt64
    h = time_ns() ⊻ (UInt64(getpid()) * UInt64(0x9e3779b97f4a7c15))
    h = xor(h, h >> 30) * UInt64(0xbf58476d1ce4e5b9)
    h = xor(h, h >> 27) * UInt64(0x94d049bb133111eb)
    h = xor(h, h >> 31)
    return h == UInt64(0) ? UInt64(0x5347_4445_5631_0001) : h
end

"""
    DevServer(; token = dev_generate_token(), no_auth = false, caps = DEV_CAP_ALL)

Non-blocking loopback TCP server embedded in `run_app!` for real-time inspection,
override injection, live knobs, scene hot-swap, and PNG capture (`0 B/frame`).
"""
mutable struct DevServer
    listener::IOPollEndpoint
    client::IOPollEndpoint
    codec::DevCodec
    tmp_payload::Vector{UInt8}
    token::UInt64
    no_auth::Bool
    authenticated::Bool
    caps::UInt16
    port::UInt16
    active::Bool
    capture_requested::Bool
    capture_req_id::UInt16
    scene_sync_buf::Vector{UInt8}
    scene_sync_len::Int32
    scene_sync_dirty::Bool
    hidden_capture_mode::Symbol
end

function DevServer(; token::UInt64 = dev_generate_token(), no_auth::Bool = false,
                   caps::UInt16 = DEV_CAP_ALL, hidden_capture_mode::Symbol = :render)
    (hidden_capture_mode === :render || hidden_capture_mode === :last_frame) ||
        throw(ArgumentError("hidden_capture_mode must be :render or :last_frame, got :$hidden_capture_mode"))
    return DevServer(
        IOPollEndpoint(; rx_capacity = 4096),
        IOPollEndpoint(; rx_capacity = 65536),
        DevCodec(),
        zeros(UInt8, Int(MAX_DEV_FRAME_BYTES)),
        token, no_auth, false, caps, UInt16(0), false, false, UInt16(0),
        zeros(UInt8, Int(MAX_DEV_FRAME_BYTES)), Int32(0), false, hidden_capture_mode
    )
end

"""
    dev_server_start!(srv::DevServer; port = UInt16(9449)) -> Bool

Bind and listen on `127.0.0.1:port` (or OS-assigned ephemeral port when `port == 0`).
"""
function dev_server_start!(srv::DevServer; port::UInt16 = UInt16(9449))::Bool
    dev_server_stop!(srv)
    ok = io_listen_tcp!(srv.listener; host = "127.0.0.1", port = port, backlog = Int32(4))
    if !ok && port != UInt16(0)
        ok = io_listen_tcp!(srv.listener; host = "127.0.0.1", port = UInt16(0), backlog = Int32(4))
    end
    ok || return false
    srv.port = io_local_port(srv.listener)
    srv.active = true
    srv.authenticated = false
    dev_codec_reset!(srv.codec)
    return true
end

"""
    dev_server_stop!(srv::DevServer)

Disconnect any attached client and close `srv`'s listening socket.
"""
function dev_server_stop!(srv::DevServer)::Nothing
    io_close!(srv.client)
    io_close!(srv.listener)
    dev_codec_reset!(srv.codec)
    srv.authenticated = false
    srv.active = false
    srv.port = UInt16(0)
    srv.capture_requested = false
    return nothing
end

"""
    dev_server_wait_cap_ms(srv::DevServer, base_wait_ms::Int32) -> Int32

Cap SDL idle-wait timeout to `16 ms` while `srv` is active so remote attach requests stay responsive.
"""
@inline function dev_server_wait_cap_ms(srv::DevServer, base_wait_ms::Int32)::Int32
    !srv.active && return base_wait_ms
    io_is_open(srv.client) && return min(base_wait_ms, Int32(8))
    return min(base_wait_ms, Int32(16))
end

@inline function _dev_server_cap_ms(srv::DevServer)::Int32
    !srv.active && return Int32(-1)
    io_is_open(srv.client) && return Int32(8)
    return Int32(16)
end

"""
    dev_server_hidden_capture(srv::DevServer) -> Symbol

Return the capture policy used by `srv` when a PNG capture is requested while the
target window is hidden or minimized:
- `:render` (default): render one fresh frame offscreen and return the captured PNG.
- `:last_frame`: keep rendering paused and return the last rendered frame (or `DEV_MSG_ERR`
  with code `503` if no frame has been rendered yet).
"""
@inline dev_server_hidden_capture(srv::DevServer)::Symbol = srv.hidden_capture_mode

"""
    dev_server_set_hidden_capture!(srv::DevServer, mode::Symbol) -> Nothing

Configure how `srv` handles PNG capture requests while the target window is hidden
or minimized. Valid values for `mode`:
- `:render` (default): render one fresh frame offscreen (without OS window presentation)
  and return the captured PNG.
- `:last_frame`: stay paused and return the last rendered frame; if no frame has been
  rendered yet, reply with `DEV_MSG_ERR` (`503`).
"""
function dev_server_set_hidden_capture!(srv::DevServer, mode::Symbol)::Nothing
    (mode === :render || mode === :last_frame) ||
        throw(ArgumentError("hidden_capture_mode must be :render or :last_frame, got :$mode"))
    srv.hidden_capture_mode = mode
    return nothing
end

"""
    dev_server_post_frame!(srv::DevServer, mt::DevMsgType, req_id::UInt16, payload::Vector{UInt8}, plen::Int) -> Bool

Queue a response frame on `srv` to the currently connected client.
"""
@inline function dev_server_post_frame!(srv::DevServer, mt::DevMsgType, req_id::UInt16,
                                        payload::Vector{UInt8}, plen::Int; flags::UInt16 = UInt16(0))::Bool
    return dev_codec_queue_frame!(srv.codec, mt, req_id, payload, plen; flags = flags)
end

function _dev_srv_send_err!(srv::DevServer, req_id::UInt16, code::UInt16)::Nothing
    dev_put_u16!(srv.tmp_payload, 1, code)
    dev_codec_queue_frame!(srv.codec, DEV_MSG_ERR, req_id, srv.tmp_payload, 2)
    return nothing
end

function _dev_srv_handle_hello!(srv::DevServer, hdr::DevFrameHeader)::Nothing
    if hdr.len < UInt32(8)
        _dev_srv_send_err!(srv, hdr.req_id, UInt16(401))
        return nothing
    end
    tok = dev_get_u64(srv.codec.frame_payload, 1)
    if !srv.no_auth && tok != srv.token
        _dev_srv_send_err!(srv, hdr.req_id, UInt16(403))
        return nothing
    end
    srv.authenticated = true
    dev_put_u16!(srv.tmp_payload, 1, srv.caps)
    dev_codec_queue_frame!(srv.codec, DEV_MSG_ACK, hdr.req_id, srv.tmp_payload, 2)
    return nothing
end

function _dev_srv_handle_authed_frame!(srv::DevServer, ui::UIContext, hdr::DevFrameHeader)::Nothing
    pl = srv.codec.frame_payload
    mt = hdr.msg_type
    if mt == DEV_MSG_PING
        dev_codec_queue_frame!(srv.codec, DEV_MSG_PONG, hdr.req_id, srv.tmp_payload, 0)
    elseif mt == DEV_MSG_GET_TREE
        (srv.caps & DEV_CAP_INSPECT) == 0x0000 && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(403))
        n = dev_encode_tree_snapshot!(srv.tmp_payload, ui)
        dev_codec_queue_frame!(srv.codec, DEV_MSG_TREE_SNAP, hdr.req_id, srv.tmp_payload, n)
    elseif mt == DEV_MSG_SET_OVERLAY
        (srv.caps & DEV_CAP_INSPECT) == 0x0000 && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(403))
        hdr.len < UInt32(5) && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(400))
        fl = @inbounds pl[1]
        dev_enable!(ui, (fl & UInt8(0x01)) != 0x00)
        ui.dev.show_grid = (fl & UInt8(0x02)) != 0x00
        ui.dev.show_rulers = (fl & UInt8(0x04)) != 0x00
        ui.dev.show_box_model = (fl & UInt8(0x08)) != 0x00
        ui.dev.pick_mode = (fl & UInt8(0x10)) != 0x00
        ui.dev.grid_px = max(dev_get_f32(pl, 2), 4.0f0)
        dev_codec_queue_frame!(srv.codec, DEV_MSG_ACK, hdr.req_id, srv.tmp_payload, 0)
    elseif mt == DEV_MSG_SET_OVERRIDE
        (srv.caps & DEV_CAP_OVERRIDE) == 0x0000 && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(403))
        hdr.len < UInt32(DEV_OVERRIDE_WIRE_BYTES) && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(400))
        dev_set_override!(ui, dev_decode_override(pl, 1))
        dev_codec_queue_frame!(srv.codec, DEV_MSG_ACK, hdr.req_id, srv.tmp_payload, 0)
    elseif mt == DEV_MSG_CLEAR_OVERRIDE
        (srv.caps & DEV_CAP_OVERRIDE) == 0x0000 && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(403))
        hdr.len < UInt32(8) && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(400))
        k = dev_get_u64(pl, 1)
        k == UInt64(0) ? (dev_clear_all_overrides!(ui.dev.overrides); ui.dev.dev_revision += UInt64(1)) : dev_clear_override!(ui, k)
        dev_codec_queue_frame!(srv.codec, DEV_MSG_ACK, hdr.req_id, srv.tmp_payload, 0)
    elseif mt == DEV_MSG_GET_KNOBS
        (srv.caps & DEV_CAP_KNOBS) == 0x0000 && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(403))
        n = dev_encode_knobs_snapshot!(srv.tmp_payload, ui.dev.knobs)
        dev_codec_queue_frame!(srv.codec, DEV_MSG_KNOBS_SNAP, hdr.req_id, srv.tmp_payload, n)
    elseif mt == DEV_MSG_SET_KNOB
        (srv.caps & DEV_CAP_KNOBS) == 0x0000 && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(403))
        _dev_srv_apply_set_knob!(srv, ui, hdr)
    elseif mt == DEV_MSG_TRIGGER_CMD
        (srv.caps & DEV_CAP_KNOBS) == 0x0000 && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(403))
        _dev_srv_apply_trigger_cmd!(srv, ui, hdr)
    elseif mt == DEV_MSG_SYNC_SCENE
        (srv.caps & DEV_CAP_SCENE) == 0x0000 && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(403))
        n = min(Int(hdr.len), length(srv.scene_sync_buf))
        @inbounds for i in 1:n
            srv.scene_sync_buf[i] = pl[i]
        end
        srv.scene_sync_len = Int32(n)
        srv.scene_sync_dirty = true
        dev_codec_queue_frame!(srv.codec, DEV_MSG_ACK, hdr.req_id, srv.tmp_payload, 0)
    elseif mt == DEV_MSG_CAPTURE_PNG
        (srv.caps & DEV_CAP_CAPTURE) == 0x0000 && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(403))
        srv.capture_requested = true
        srv.capture_req_id = hdr.req_id
    else
        _dev_srv_send_err!(srv, hdr.req_id, UInt16(404))
    end
    return nothing
end

function _dev_srv_apply_set_knob!(srv::DevServer, ui::UIContext, hdr::DevFrameHeader)::Nothing
    hdr.len < UInt32(21) && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(400))
    pl = srv.codec.frame_payload
    kh = dev_get_u64(pl, 1)
    vf = dev_get_f64(pl, 9)
    vi = reinterpret(Int32, dev_get_u32(pl, 17))
    vb = @inbounds pl[21] != 0x00
    tbl = ui.dev.knobs
    @inbounds for i in 1:Int(tbl.count)
        e = tbl.entries[i]
        if e.hash == kh
            tbl.entries[i] = DevKnobEntry(e.hash, e.kind, true, e.triggered, 0x00, e.name_idx, e.last_seen_frame,
                                          vf, e.min_f64, e.max_f64, vi, e.min_i32, e.max_i32, vb, 0x00, 0x0000)
            dev_codec_queue_frame!(srv.codec, DEV_MSG_ACK, hdr.req_id, srv.tmp_payload, 0)
            return nothing
        end
    end
    _dev_srv_send_err!(srv, hdr.req_id, UInt16(404))
    return nothing
end

function _dev_srv_apply_trigger_cmd!(srv::DevServer, ui::UIContext, hdr::DevFrameHeader)::Nothing
    hdr.len < UInt32(8) && return _dev_srv_send_err!(srv, hdr.req_id, UInt16(400))
    kh = dev_get_u64(srv.codec.frame_payload, 1)
    tbl = ui.dev.knobs
    @inbounds for i in 1:Int(tbl.count)
        e = tbl.entries[i]
        if e.hash == kh
            tbl.entries[i] = DevKnobEntry(e.hash, e.kind, false, true, 0x00, e.name_idx, e.last_seen_frame,
                                          e.val_f64, e.min_f64, e.max_f64, e.val_i32, e.min_i32, e.max_i32, false, 0x00, 0x0000)
            dev_codec_queue_frame!(srv.codec, DEV_MSG_ACK, hdr.req_id, srv.tmp_payload, 0)
            return nothing
        end
    end
    _dev_srv_send_err!(srv, hdr.req_id, UInt16(404))
    return nothing
end

function _dev_srv_drain_tx!(srv::DevServer)::Bool
    avail = dev_codec_tx_avail(srv.codec)
    avail <= 0 && return true
    io_poll_writable(srv.client) || return true
    w = io_send_tcp(srv.client, srv.codec.tx_buf, Int(srv.codec.tx_head), avail)
    w < 0 && return false
    dev_codec_tx_advance!(srv.codec, w)
    return true
end

"""
    dev_server_poll!(srv::DevServer, ui::UIContext) -> Int32

Non-blocking poll of `srv` (accept, RX decode, dispatch, TX drain), returning frames processed (`0 B` steady-state).
"""
function dev_server_poll!(srv::DevServer, ui::UIContext)::Int32
    srv.active || return Int32(0)
    if io_has_pending_accept(srv.listener)
        if io_accept_tcp!(srv.listener, srv.client)
            dev_codec_reset!(srv.codec)
            srv.authenticated = srv.no_auth
        end
    end
    io_is_open(srv.client) || return Int32(0)

    handled = Int32(0)
    nr = io_poll_read!(srv.client; timeout_ms = Int32(0))
    if nr < 0
        io_close!(srv.client)
        dev_codec_reset!(srv.codec)
        srv.authenticated = false
        return Int32(-1)
    elseif nr > 0
        if !dev_codec_feed!(srv.codec, srv.client.rx_buf, nr)
            io_close!(srv.client)
            dev_codec_reset!(srv.codec)
            srv.authenticated = false
            return Int32(-1)
        end
        while true
            ok, hdr = dev_codec_next_frame!(srv.codec)
            ok || break
            handled += Int32(1)
            if hdr.msg_type == DEV_MSG_HELLO
                _dev_srv_handle_hello!(srv, hdr)
            elseif !srv.authenticated
                _dev_srv_send_err!(srv, hdr.req_id, UInt16(401))
            else
                _dev_srv_handle_authed_frame!(srv, ui, hdr)
            end
        end
        if srv.codec.protocol_error
            io_close!(srv.client)
            dev_codec_reset!(srv.codec)
            srv.authenticated = false
            return Int32(-1)
        end
    end

    if !_dev_srv_drain_tx!(srv)
        io_close!(srv.client)
        dev_codec_reset!(srv.codec)
        srv.authenticated = false
        return Int32(-1)
    end
    return handled
end

"""
    sgui_save_file(path::String, scene::DesignScene) -> Bool

Serialize `scene` to `SGUI1` format and write it to `path` via `libc` `fopen`/`fwrite` (`--trim=safe`).
"""
function sgui_save_file(path::String, scene::DesignScene)::Bool
    isempty(path) && return false
    txt = sgui_serialize(scene)
    tmp = path * ".tmp"
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), tmp, "wb")
    fp == C_NULL && return false
    nb = ncodeunits(txt)
    nw = nb > 0 ? Int(GC.@preserve txt ccall(:fwrite, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                                             pointer(txt), Csize_t(1), Csize_t(nb), fp)) : 0
    ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    if nw != nb
        ccall(:remove, Cint, (Cstring,), tmp)
        return false
    end
    if !platform_replace_file(tmp, path)
        ccall(:remove, Cint, (Cstring,), tmp)
        return false
    end
    return true
end

"""
    sgui_load_file!(scene::DesignScene, path::String) -> Bool

Read an `SGUI1` file from `path` and deserialize it into `scene` (`--trim=safe`).
"""
function sgui_load_file!(scene::DesignScene, path::String)::Bool
    isempty(path) && return false
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), path, "rb")
    fp == C_NULL && return false
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(0), Cint(2))
    sz = Int(ccall(:ftell, Clong, (Ptr{Cvoid},), fp))
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(0), Cint(0))
    if sz <= 0 || sz > 2_097_152
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
        return false
    end
    buf = Vector{UInt8}(undef, sz)
    nread = Int(GC.@preserve buf ccall(:fread, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                                        pointer(buf), Csize_t(1), Csize_t(sz), fp))
    ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    nread <= 0 && return false
    nread < sz && resize!(buf, nread)
    ok = sgui_deserialize!(scene, String(buf))
    ok && _design_sync_ops!(scene)
    return ok
end

"""
    dev_server_consume_scene!(srv::DevServer, scene::DesignScene) -> Bool

If a `DEV_MSG_SYNC_SCENE` payload arrived on `srv`, deserialize it into `scene` and return `true`.
"""
function dev_server_consume_scene!(srv::DevServer, scene::DesignScene)::Bool
    srv.scene_sync_dirty || return false
    srv.scene_sync_dirty = false
    n = Int(srv.scene_sync_len)
    n <= 0 && return false
    buf = Vector{UInt8}(undef, n)
    @inbounds for i in 1:n
        buf[i] = srv.scene_sync_buf[i]
    end
    ok = sgui_deserialize!(scene, String(buf))
    ok && _design_sync_ops!(scene)
    return ok
end

# ---------------------------------------------------------------------------
# Zero-Dependency Native DevClient (Studio Live Attach + Julia REPL, M10-S6)
# ---------------------------------------------------------------------------

"""
    DevClient()

Non-blocking loopback TCP client used by Strata Studio to inspect and control a live [`DevServer`](@ref).
"""
mutable struct DevClient
    ep::IOPollEndpoint
    codec::DevCodec
    tmp::Vector{UInt8}
    host::String
    port::UInt16
    token::UInt64
    connected::Bool
    connecting::Bool
    authenticated::Bool
    caps::UInt16
    next_req_id::UInt16
    tree::Vector{RemoteTreeNode}
    tree_count::Int32
    selected_key::UInt64
    knobs::Vector{RemoteKnobInfo}
    knob_count::Int32
    last_err::UInt16
    last_pong_req::UInt16
    last_capture_path::String
    ack_count::Int32
end

function DevClient()
    return DevClient(
        IOPollEndpoint(; rx_capacity = 65536),
        DevCodec(),
        zeros(UInt8, Int(MAX_DEV_FRAME_BYTES)),
        "127.0.0.1", UInt16(9449), UInt64(0),
        false, false, false, UInt16(0), UInt16(1),
        RemoteTreeNode[], Int32(0), UInt64(0),
        RemoteKnobInfo[], Int32(0),
        UInt16(0), UInt16(0), "", Int32(0)
    )
end

"""
    dev_client_disconnect!(cli::DevClient)

Close the TCP connection on `cli` and reset its session state.
"""
function dev_client_disconnect!(cli::DevClient)::Nothing
    io_close!(cli.ep)
    dev_codec_reset!(cli.codec)
    cli.connected = false
    cli.connecting = false
    cli.authenticated = false
    cli.caps = UInt16(0)
    return nothing
end

@inline function _dev_cli_next_id!(cli::DevClient)::UInt16
    r = cli.next_req_id
    cli.next_req_id = r == typemax(UInt16) ? UInt16(1) : (r + UInt16(1))
    return r
end

function _dev_cli_send_hello!(cli::DevClient)::Bool
    dev_put_u64!(cli.tmp, 1, cli.token)
    rid = _dev_cli_next_id!(cli)
    return dev_codec_queue_frame!(cli.codec, DEV_MSG_HELLO, rid, cli.tmp, 8)
end

"""
    dev_client_connect!(cli::DevClient, host::String, port::UInt16; token = UInt64(0)) -> Bool

Initiate a non-blocking TCP connection to `host:port` and queue `DEV_MSG_HELLO` with `token`.
"""
function dev_client_connect!(cli::DevClient, host::String, port::UInt16; token::UInt64 = UInt64(0))::Bool
    dev_client_disconnect!(cli)
    cli.host = host
    cli.port = port
    cli.token = token
    cli.last_err = UInt16(0)
    io_begin_connect_tcp!(cli.ep, host, port) || return false
    if cli.ep.connected
        cli.connected = true
        cli.connecting = false
        _dev_cli_send_hello!(cli)
    else
        cli.connecting = true
    end
    return true
end

function _dev_cli_handle_frame!(cli::DevClient, hdr::DevFrameHeader)::Nothing
    pl = cli.codec.frame_payload
    mt = hdr.msg_type
    if mt == DEV_MSG_ACK
        cli.ack_count += Int32(1)
        if !cli.authenticated && hdr.len >= UInt32(2)
            cli.authenticated = true
            cli.caps = dev_get_u16(pl, 1)
        end
    elseif mt == DEV_MSG_ERR
        cli.last_err = hdr.len >= UInt32(2) ? dev_get_u16(pl, 1) : UInt16(500)
    elseif mt == DEV_MSG_PONG
        cli.last_pong_req = hdr.req_id
    elseif mt == DEV_MSG_TREE_SNAP
        cnt, sel = dev_decode_tree_snapshot!(cli.tree, pl, Int(hdr.len))
        cli.tree_count = cnt
        cli.selected_key = sel
    elseif mt == DEV_MSG_KNOBS_SNAP
        cli.knob_count = dev_decode_knobs_snapshot!(cli.knobs, pl, Int(hdr.len))
    elseif mt == DEV_MSG_CAPTURE_RES
        n = Int(hdr.len)
        if n > 0
            buf = Vector{UInt8}(undef, n)
            @inbounds for i in 1:n; buf[i] = pl[i]; end
            cli.last_capture_path = String(buf)
        end
    end
    return nothing
end

"""
    dev_client_poll!(cli::DevClient) -> Int32

Poll `cli` for incoming frames and drain pending TX bytes, returning frames processed (`0 B` steady-state).
"""
function dev_client_poll!(cli::DevClient)::Int32
    if cli.connecting
        rc = io_poll_connect_tcp!(cli.ep)
        rc < Int32(0) && (dev_client_disconnect!(cli); return Int32(-1))
        rc == Int32(0) && return Int32(0)
        cli.connecting = false
        cli.connected = true
        _dev_cli_send_hello!(cli)
    end
    cli.connected || return Int32(0)

    avail = dev_codec_tx_avail(cli.codec)
    if avail > 0 && io_poll_writable(cli.ep)
        w = io_send_tcp(cli.ep, cli.codec.tx_buf, Int(cli.codec.tx_head), avail)
        w < 0 && (dev_client_disconnect!(cli); return Int32(-1))
        dev_codec_tx_advance!(cli.codec, w)
    end

    handled = Int32(0)
    nr = io_poll_read!(cli.ep; timeout_ms = Int32(0))
    nr < 0 && (dev_client_disconnect!(cli); return Int32(-1))
    if nr > 0
        dev_codec_feed!(cli.codec, cli.ep.rx_buf, nr) || (dev_client_disconnect!(cli); return Int32(-1))
        while true
            ok, hdr = dev_codec_next_frame!(cli.codec)
            ok || break
            handled += Int32(1)
            _dev_cli_handle_frame!(cli, hdr)
        end
        cli.codec.protocol_error && (dev_client_disconnect!(cli); return Int32(-1))
    end
    return handled
end

function _dev_cli_send(cli::DevClient, mt::DevMsgType, plen::Int)::Bool
    cli.connected || return false
    return dev_codec_queue_frame!(cli.codec, mt, _dev_cli_next_id!(cli), cli.tmp, plen)
end

"""
    dev_client_ping!(cli::DevClient) -> Bool

Send a `DEV_MSG_PING` heartbeat frame to the attached [`DevServer`](@ref).
"""
dev_client_ping!(cli::DevClient)::Bool = _dev_cli_send(cli, DEV_MSG_PING, 0)

"""
    dev_client_req_tree!(cli::DevClient) -> Bool

Request a `DEV_MSG_TREE_SNAP` layout tree snapshot from the attached [`DevServer`](@ref).
"""
dev_client_req_tree!(cli::DevClient)::Bool = _dev_cli_send(cli, DEV_MSG_GET_TREE, 0)

"""
    dev_client_req_knobs!(cli::DevClient) -> Bool

Request a `DEV_MSG_KNOBS_SNAP` live-knobs snapshot from the attached [`DevServer`](@ref).
"""
dev_client_req_knobs!(cli::DevClient)::Bool = _dev_cli_send(cli, DEV_MSG_GET_KNOBS, 0)

"""
    dev_client_req_capture!(cli::DevClient) -> Bool

Request a `DEV_MSG_CAPTURE_PNG` frame capture from the attached [`DevServer`](@ref).
"""
dev_client_req_capture!(cli::DevClient)::Bool = _dev_cli_send(cli, DEV_MSG_CAPTURE_PNG, 0)

"""
    dev_client_set_overlay!(cli::DevClient; enabled = true, grid = true, rulers = true, box_model = true) -> Bool

Send `DEV_MSG_SET_OVERLAY` to toggle Dev Mode overlays on the attached target.
"""
function dev_client_set_overlay!(cli::DevClient; enabled::Bool = true, grid::Bool = true,
                                 rulers::Bool = true, box_model::Bool = true,
                                 pick_mode::Bool = true, grid_px::Float32 = 16.0f0)::Bool
    fl = (enabled ? UInt8(0x01) : UInt8(0)) |
         (grid ? UInt8(0x02) : UInt8(0)) |
         (rulers ? UInt8(0x04) : UInt8(0)) |
         (box_model ? UInt8(0x08) : UInt8(0)) |
         (pick_mode ? UInt8(0x10) : UInt8(0))
    @inbounds cli.tmp[1] = fl
    dev_put_f32!(cli.tmp, 2, grid_px)
    return _dev_cli_send(cli, DEV_MSG_SET_OVERLAY, 5)
end

"""
    dev_client_set_override!(cli::DevClient, ov::DevOverride) -> Bool

Send `DEV_MSG_SET_OVERRIDE` with `ov` to the attached target.
"""
function dev_client_set_override!(cli::DevClient, ov::DevOverride)::Bool
    dev_encode_override!(cli.tmp, 1, ov)
    return _dev_cli_send(cli, DEV_MSG_SET_OVERRIDE, DEV_OVERRIDE_WIRE_BYTES)
end

"""
    dev_client_clear_override!(cli::DevClient, key::UInt64 = UInt64(0)) -> Bool

Send `DEV_MSG_CLEAR_OVERRIDE` for `key` (or all overrides when `key == 0`) to the attached target.
"""
function dev_client_clear_override!(cli::DevClient, key::UInt64 = UInt64(0))::Bool
    dev_put_u64!(cli.tmp, 1, key)
    return _dev_cli_send(cli, DEV_MSG_CLEAR_OVERRIDE, 8)
end

"""
    dev_client_set_knob!(cli::DevClient, hash::UInt64, val_f64::Float64; val_i32 = Int32(0), val_bool = false) -> Bool

Send `DEV_MSG_SET_KNOB` to update a live knob on the attached target.
"""
function dev_client_set_knob!(cli::DevClient, hash::UInt64, val_f64::Float64;
                              val_i32::Int32 = Int32(0), val_bool::Bool = false)::Bool
    dev_put_u64!(cli.tmp, 1, hash)
    dev_put_f64!(cli.tmp, 9, val_f64)
    dev_put_u32!(cli.tmp, 17, reinterpret(UInt32, val_i32))
    @inbounds cli.tmp[21] = val_bool ? UInt8(1) : UInt8(0)
    return _dev_cli_send(cli, DEV_MSG_SET_KNOB, 21)
end

dev_client_set_knob!(cli::DevClient, hash::UInt64, val_bool::Bool)::Bool =
    dev_client_set_knob!(cli, hash, 0.0; val_bool = val_bool)

dev_client_set_knob!(cli::DevClient, hash::UInt64, val_i32::Int32)::Bool =
    dev_client_set_knob!(cli, hash, Float64(val_i32); val_i32 = val_i32)

dev_client_set_knob!(cli::DevClient, name::String, val_f64::Float64;
                     val_i32::Int32 = Int32(0), val_bool::Bool = false)::Bool =
    dev_client_set_knob!(cli, widget_id(name).raw, val_f64; val_i32 = val_i32, val_bool = val_bool)

"""
    dev_client_trigger_cmd!(cli::DevClient, hash::UInt64) -> Bool
    dev_client_trigger_cmd!(cli::DevClient, name::String) -> Bool

Send `DEV_MSG_TRIGGER_CMD` to fire a [`dev_command!`](@ref) on the attached target.
"""
function dev_client_trigger_cmd!(cli::DevClient, hash::UInt64)::Bool
    dev_put_u64!(cli.tmp, 1, hash)
    return _dev_cli_send(cli, DEV_MSG_TRIGGER_CMD, 8)
end

dev_client_trigger_cmd!(cli::DevClient, name::String)::Bool =
    dev_client_trigger_cmd!(cli, widget_id(name).raw)

"""
    dev_client_sync_scene!(cli::DevClient, scene::DesignScene) -> Bool

Serialize `scene` via [`sgui_serialize`](@ref) and push it to the attached target via `DEV_MSG_SYNC_SCENE`.
"""
function dev_client_sync_scene!(cli::DevClient, scene::DesignScene)::Bool
    txt = sgui_serialize(scene)
    n = min(ncodeunits(txt), length(cli.tmp))
    @inbounds for i in 1:n
        cli.tmp[i] = codeunit(txt, i)
    end
    return _dev_cli_send(cli, DEV_MSG_SYNC_SCENE, n)
end
