using Test
using Strata

@testset "M10-S2: DevCodec Framing & Authenticated Loopback DevServer" begin
    @testset "DevCodec Fragmentation, Coalescing & Malformed Frame Rejection" begin
        c = DevCodec()
        tmp = zeros(UInt8, 128)
        @test dev_codec_queue_frame!(c, DEV_MSG_PING, UInt16(1), tmp, 0)
        dev_put_u64!(tmp, 1, UInt64(0x1122334455667788))
        @test dev_codec_queue_frame!(c, DEV_MSG_HELLO, UInt16(2), tmp, 8)
        avail = dev_codec_tx_avail(c)
        @test avail == Int(DEV_HDR_BYTES) * 2 + 8

        # Feed 3 bytes at a time to test partial/coalesced RX reassembly
        rx_c = DevCodec()
        wire = copy(c.tx_buf[1:avail])
        pos = 1
        while pos <= length(wire)
            chunk_n = min(3, length(wire) - pos + 1)
            @test dev_codec_feed!(rx_c, wire[pos:(pos + chunk_n - 1)], chunk_n)
            pos += chunk_n
        end
        ok1, h1 = dev_codec_next_frame!(rx_c)
        @test ok1 && h1.msg_type == DEV_MSG_PING && h1.req_id == UInt16(1) && h1.len == UInt32(0)
        ok2, h2 = dev_codec_next_frame!(rx_c)
        @test ok2 && h2.msg_type == DEV_MSG_HELLO && h2.req_id == UInt16(2) && h2.len == UInt32(8)
        @test dev_get_u64(rx_c.frame_payload, 1) == UInt64(0x1122334455667788)
        ok3, _ = dev_codec_next_frame!(rx_c)
        @test !ok3 && !rx_c.protocol_error

        # Reject bad magic & oversize frame
        bad = copy(wire[1:12])
        bad[1] = 0xff
        rx_bad = DevCodec()
        @test dev_codec_feed!(rx_bad, bad, 12)
        ok_b, _ = dev_codec_next_frame!(rx_bad)
        @test !ok_b && rx_bad.protocol_error

        big = copy(wire[1:12])
        dev_put_u32!(big, 9, UInt32(MAX_DEV_FRAME_BYTES) + UInt32(1))
        rx_big = DevCodec()
        @test dev_codec_feed!(rx_big, big, 12)
        ok_big, _ = dev_codec_next_frame!(rx_big)
        @test !ok_big && rx_big.protocol_error
    end

    @testset "DevOverride & Tree/Knobs Snapshot Round-Trip" begin
        ov = DevOverride(UInt64(0xabc); mask = DEV_OVR_DX | DEV_OVR_W | DEV_OVR_BG, dx = 12.0f0, fixed_w = 240.0f0, color_bg = rgba(10, 20, 30))
        buf = zeros(UInt8, 128)
        dev_encode_override!(buf, 1, ov)
        ov2 = dev_decode_override(buf, 1)
        @test ov2.key == ov.key && ov2.mask == ov.mask && ov2.dx == 12.0f0 && ov2.fixed_w == 240.0f0 && ov2.color_bg == rgba(10, 20, 30)
    end

    @testset "Authenticated Loopback DevServer End-to-End & 0 B Idle Poll" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(2048)

        begin_frame!(ui, Rect(0.0f0, 0.0f0, 640.0f0, 480.0f0), 0.016f0)
        begin_vstack!(ui; id = widget_id("srv_root"), padding = Edges(10.0f0))
        ui_button!(ui, widget_id("srv_btn"), "Target")
        end_container!(ui)
        end_frame!(ui, list)
        _ = dev_knob!(ui, "Speed", 2.0f0; min_v = 0.0f0, max_v = 10.0f0)
        _ = dev_command!(ui, "Fire")

        srv = DevServer(; token = UInt64(0xfeedfacecafebeef), caps = DEV_CAP_INSPECT | DEV_CAP_OVERRIDE | DEV_CAP_KNOBS)
        @test dev_server_start!(srv; port = UInt16(0))
        @test srv.port > UInt16(0)
        @test dev_server_wait_cap_ms(srv, Int32(100)) == Int32(16)

        # Idle poll allocates 0 B
        dev_server_poll!(srv, ui)
        @test (@allocated dev_server_poll!(srv, ui)) == 0

        # Connect raw IOPollEndpoint client
        cli = IOPollEndpoint(; rx_capacity = 65536)
        cli_codec = DevCodec()
        tmp = zeros(UInt8, 256)
        @test io_open_tcp!(cli, "127.0.0.1", srv.port)

        function _cli_exchange(mt, req_id, payload, plen)
            dev_codec_queue_frame!(cli_codec, mt, req_id, payload, plen)
            av = dev_codec_tx_avail(cli_codec)
            @test io_send_tcp(cli, cli_codec.tx_buf, Int(cli_codec.tx_head), av) == av
            dev_codec_tx_advance!(cli_codec, av)
            for _ in 1:40
                dev_server_poll!(srv, ui)
                nr = io_poll_read!(cli; timeout_ms = Int32(10))
                nr > 0 && dev_codec_feed!(cli_codec, cli.rx_buf, nr)
                ok, hdr = dev_codec_next_frame!(cli_codec)
                ok && return hdr
            end
            error("Timed out waiting for DevServer response")
        end

        # Unauthenticated GET_TREE rejected with 401
        h_unauth = _cli_exchange(DEV_MSG_GET_TREE, UInt16(1), tmp, 0)
        @test h_unauth.msg_type == DEV_MSG_ERR && dev_get_u16(cli_codec.frame_payload, 1) == UInt16(401)

        # Wrong token rejected with 403
        dev_put_u64!(tmp, 1, UInt64(0x1))
        h_bad = _cli_exchange(DEV_MSG_HELLO, UInt16(2), tmp, 8)
        @test h_bad.msg_type == DEV_MSG_ERR && dev_get_u16(cli_codec.frame_payload, 1) == UInt16(403)

        # Correct token succeeds
        dev_put_u64!(tmp, 1, UInt64(0xfeedfacecafebeef))
        h_ok = _cli_exchange(DEV_MSG_HELLO, UInt16(3), tmp, 8)
        @test h_ok.msg_type == DEV_MSG_ACK
        @test dev_server_wait_cap_ms(srv, Int32(100)) == Int32(8)

        # GET_TREE returns nodes
        h_tree = _cli_exchange(DEV_MSG_GET_TREE, UInt16(4), tmp, 0)
        @test h_tree.msg_type == DEV_MSG_TREE_SNAP
        @test dev_get_u32(cli_codec.frame_payload, 1) >= UInt32(3)

        # SET_OVERRIDE mutates ui.dev.overrides
        ov = DevOverride(widget_id("srv_btn").raw; mask = DEV_OVR_DX, dx = 18.0f0)
        dev_encode_override!(tmp, 1, ov)
        @test _cli_exchange(DEV_MSG_SET_OVERRIDE, UInt16(5), tmp, DEV_OVERRIDE_WIRE_BYTES).msg_type == DEV_MSG_ACK
        @test dev_get_override(ui.dev.overrides, widget_id("srv_btn").raw)[1]

        # SET_KNOB + TRIGGER_CMD
        dev_put_u64!(tmp, 1, widget_id("Speed").raw)
        dev_put_f64!(tmp, 9, 7.5)
        dev_put_u32!(tmp, 17, UInt32(0))
        tmp[21] = 0x00
        @test _cli_exchange(DEV_MSG_SET_KNOB, UInt16(6), tmp, 21).msg_type == DEV_MSG_ACK
        @test dev_knob!(ui, "Speed", 2.0f0; min_v = 0.0f0, max_v = 10.0f0) == 7.5f0

        dev_put_u64!(tmp, 1, widget_id("Fire").raw)
        @test _cli_exchange(DEV_MSG_TRIGGER_CMD, UInt16(7), tmp, 8).msg_type == DEV_MSG_ACK
        @test dev_command!(ui, "Fire")

        # Invalid enum byte in DevCodec triggers protocol_error instead of ArgumentError
        bad_c = DevCodec()
        bad_hdr = UInt8[0x47, 0x53, 0x01, 0xff, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00]
        @test dev_codec_feed!(bad_c, bad_hdr, 12)
        ok_bad, _ = dev_codec_next_frame!(bad_c)
        @test !ok_bad && bad_c.protocol_error
        bad_tree = zeros(UInt8, 44)
        dev_put_u32!(bad_tree, 1, UInt32(1))
        bad_tree[21] = 0xff
        # A throw must fail this assert. It must not escape as a test error.
        @test (try dev_decode_tree_snapshot!(RemoteTreeNode[], bad_tree, 44) catch; :threw end) == (Int32(0), UInt64(0))

        # Capability check: CAPTURE_PNG not in srv.caps -> 403
        h_cap = _cli_exchange(DEV_MSG_CAPTURE_PNG, UInt16(8), tmp, 0)
        @test h_cap.msg_type == DEV_MSG_ERR && dev_get_u16(cli_codec.frame_payload, 1) == UInt16(403)

        io_close!(cli)
        dev_server_poll!(srv, ui)
        @test !io_is_open(srv.client)
        dev_server_stop!(srv)
    end

    @testset "NodeKind tree snapshot allow-list tracks the enum" begin
        kinds = collect(instances(NodeKind))
        vals = sort!(UInt8[UInt8(k) for k in kinds])
        @test vals[1] == UInt8(NODE_HSTACK)
        @test Int(vals[end] - vals[1]) + 1 == length(vals)

        function snap_ui(ks)
            ui = UIContext(empty_sdf_atlas(), InputState())
            for k in ks
                push_node!(ui.layout, Strata._make_node(k))
            end
            return ui
        end
        function roundtrip(ks)
            ui = snap_ui(ks)
            buf = zeros(UInt8, 12 + 32 * length(ks))
            nbytes = dev_encode_tree_snapshot!(buf, ui)
            out = RemoteTreeNode[]
            cnt, _ = dev_decode_tree_snapshot!(out, buf, nbytes)
            return cnt, out, buf, nbytes
        end

        cnt, out, _, _ = roundtrip(kinds)
        @test cnt == Int32(length(kinds))
        if cnt == Int32(length(kinds))
            for (i, k) in enumerate(kinds)
                @test out[i].kind == k
            end
        end

        cnt_b, out_b, _, _ = roundtrip([Strata.NODE_BADGE])
        @test cnt_b == Int32(1) && out_b[1].kind == Strata.NODE_BADGE

        _, _, bad_buf, nbytes = roundtrip([NODE_HSTACK])
        rejected = RemoteTreeNode[]
        min_b = vals[1]
        under_min = min_b == UInt8(0x00) ? UInt8(0x00) : min_b - UInt8(1)
        # 0x00 is always rejected. When the enum starts above 0x00, the byte
        # just under that minimum is a separate reject. Today that byte is 0x00.
        low = under_min == UInt8(0x00) ? (UInt8(0x00),) : (UInt8(0x00), under_min)
        for bad in (low..., vals[end] + UInt8(1), UInt8(0xff))
            bad_buf[21] = bad
            # `:threw` fails the assert. Removing the lower bound must not
            # survive by turning 0x00 into an ArgumentError test error.
            @test (try dev_decode_tree_snapshot!(rejected, bad_buf, nbytes) catch; :threw end) == (Int32(0), UInt64(0))
        end

        # Server GET_TREE path. An empty payload (`n = 0`) or a stale 0x27 ceiling
        # both decode to a zero count and fail the assert below.
        ui_srv = snap_ui([NODE_HSTACK, Strata.NODE_BADGE, NODE_BUTTON])
        srv = DevServer(; token = UInt64(0x1111), caps = DEV_CAP_INSPECT)
        @test dev_server_start!(srv; port = UInt16(0))
        cli = IOPollEndpoint(; rx_capacity = 65536)
        codec = DevCodec()
        hello = zeros(UInt8, 16)
        @test io_open_tcp!(cli, "127.0.0.1", srv.port)
        dev_put_u64!(hello, 1, UInt64(0x1111))
        dev_codec_queue_frame!(codec, DEV_MSG_HELLO, UInt16(1), hello, 8)
        function pump_one()
            av = dev_codec_tx_avail(codec)
            if av > 0
                sent = io_send_tcp(cli, codec.tx_buf, Int(codec.tx_head), av)
                sent == av || error("short TCP send")
                dev_codec_tx_advance!(codec, sent)
            end
            for _ in 1:40
                dev_server_poll!(srv, ui_srv)
                nr = io_poll_read!(cli; timeout_ms = Int32(10))
                nr > 0 && dev_codec_feed!(codec, cli.rx_buf, nr)
                ok, hdr = dev_codec_next_frame!(codec)
                ok && return hdr
            end
            error("Timed out waiting for DevServer response")
        end
        h_hello = pump_one()
        @test h_hello.msg_type == DEV_MSG_ACK
        dev_codec_queue_frame!(codec, DEV_MSG_GET_TREE, UInt16(2), hello, 0)
        h_tree = pump_one()
        @test h_tree.msg_type == DEV_MSG_TREE_SNAP
        tree_out = RemoteTreeNode[]
        got, _ = dev_decode_tree_snapshot!(tree_out, codec.frame_payload, Int(h_tree.len))
        @test got == Int32(3)
        @test got >= Int32(2) && tree_out[2].kind == Strata.NODE_BADGE
        dev_server_stop!(srv)
        io_close!(cli)
    end

    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(dev_codec_feed!, (DevCodec, Vector{UInt8}, Int))
        assert_zero_dynamic_dispatch(dev_codec_next_frame!, (DevCodec,))
        assert_zero_dynamic_dispatch(dev_codec_queue_frame!, (DevCodec, DevMsgType, UInt16, Vector{UInt8}, Int))
        assert_zero_dynamic_dispatch(dev_server_poll!, (DevServer, UIContext))
    end
end
