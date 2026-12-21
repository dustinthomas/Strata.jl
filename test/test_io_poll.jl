using Test
using Strata

@testset "Trim-Safe POSIX poll() Hardware I/O (UDP, TCP & Linux PTY Serial)" begin
    @testset "Loopback UDP Non-Blocking Poll & 0 B Steady-State" begin
        rx = IOPollEndpoint(; rx_capacity = 1024)
        tx = IOPollEndpoint(; rx_capacity = 1024)
        @test io_open_udp!(rx; host = "127.0.0.1", port = UInt16(0))
        @test io_open_udp!(tx; host = "127.0.0.1", port = UInt16(0))
        @test io_is_open(rx)
        port = io_local_port(rx)
        @test port > UInt16(0)

        # Empty poll returns 0 and allocates 0 bytes
        @test io_poll_read!(rx) == 0
        @test (@allocated io_poll_read!(rx)) == 0

        msg = Vector{UInt8}(codeunits("T=245.5,P=1.2e-5\n"))
        sent = io_send_udp(tx, "127.0.0.1", port, msg, length(msg))
        @test sent == length(msg)

        n = io_poll_read!(rx; timeout_ms = Int32(200))
        @test n == length(msg)
        @test rx.rx_len == Int32(length(msg))
        @test String(rx.rx_buf[1:n]) == "T=245.5,P=1.2e-5\n"
        @test rx.packets_rx == Int64(1)

        # Second steady-state packet poll is 0 B alloc
        io_send_udp(tx, "127.0.0.1", port, msg, length(msg))
        @test (@allocated io_poll_read!(rx; timeout_ms = Int32(200))) == 0

        io_close!(rx); io_close!(tx)
        @test !io_is_open(rx)
    end

    @testset "Loopback TCP Listen, Connect, Accept, Bidir Exchange & Close" begin
        srv = IOPollEndpoint()
        cli = IOPollEndpoint()
        acc = IOPollEndpoint()
        @test io_listen_tcp!(srv; host = "127.0.0.1", port = UInt16(0))
        port = io_local_port(srv)
        @test port > UInt16(0)

        @test io_open_tcp!(cli, "127.0.0.1", port; timeout_ms = Int32(500))
        @test io_accept_tcp!(srv, acc)
        @test io_is_open(acc)

        @test io_write(cli, "PING_HMI\n") == 9
        n = io_poll_read!(acc; timeout_ms = Int32(200))
        @test n == 9
        @test String(acc.rx_buf[1:n]) == "PING_HMI\n"
        @test (@allocated io_poll_read!(acc; timeout_ms = Int32(0))) == 0

        @test io_write(acc, "OK\n") == 3
        n2 = io_poll_read!(cli; timeout_ms = Int32(200))
        @test n2 == 3
        @test String(cli.rx_buf[1:n2]) == "OK\n"

        # Clean peer close returns -1
        io_close!(cli)
        @test io_poll_read!(acc; timeout_ms = Int32(200)) == -1
        # Sending after peer close returns -1
        io_send_tcp(acc, Vector{UInt8}(codeunits("AFTER_CLOSE")), 0, 11)
        Libc.systemsleep(0.005)
        @test io_send_tcp(acc, Vector{UInt8}(codeunits("AFTER_CLOSE")), 0, 11) == -1
        io_close!(acc); io_close!(srv)
    end

    @testset "Cross-Platform sockaddr_in, Safe Accept & Non-Blocking Connect" begin
        ok_ip, ip_be = platform_parse_ipv4_be("127.0.0.1")
        @test ok_ip && ip_be == UInt32(0x7f000001)
        @test !platform_parse_ipv4_be("999.0.0.1")[1]
        @test !platform_parse_ipv4_be("bad")[1]

        sbuf = zeros(UInt8, 16)
        platform_pack_sockaddr_in!(sbuf, :macos, ip_be, UInt16(9449))
        @test sbuf[1] == UInt8(16) && sbuf[2] == UInt8(2)
        platform_pack_sockaddr_in!(sbuf, :linux, ip_be, UInt16(9449))
        @test sbuf[1] == UInt8(2) && sbuf[2] == UInt8(0)
        platform_pack_sockaddr_in!(sbuf, :windows, ip_be, UInt16(9449))
        @test sbuf[1] == UInt8(2) && sbuf[2] == UInt8(0)

        srv = IOPollEndpoint()
        cli = IOPollEndpoint()
        acc = IOPollEndpoint()
        @test io_listen_tcp!(srv; host = "127.0.0.1", port = UInt16(0))
        port = io_local_port(srv)
        @test !io_has_pending_accept(srv)
        @test io_begin_connect_tcp!(cli, "127.0.0.1", port)
        for _ in 1:50
            io_poll_connect_tcp!(cli) == Int32(1) && break
            Libc.systemsleep(0.002)
        end
        @test io_poll_connect_tcp!(cli) == Int32(1)
        @test io_has_pending_accept(srv)
        @test io_accept_tcp!(srv, acc)
        # Calling io_accept_tcp! when nothing is pending must NOT close active acc
        @test !io_accept_tcp!(srv, acc)
        @test io_is_open(acc)
        io_close!(cli); io_close!(acc); io_close!(srv)
    end

    @testset "Serial (termios / Win32) Round-Trip & 0 B Poll" begin
        @testset "Win32 Serial Named-Pipe Round-Trip & 0 B Poll" begin
            if Sys.iswindows()
                pipe_path = "\\\\.\\pipe\\strata_serial_test_$(getpid())"
                srv_pipe = ccall((:CreateNamedPipeA, "kernel32.dll"), Ptr{Cvoid},
                                 (Cstring, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, Ptr{Cvoid}),
                                 pipe_path, UInt32(3), UInt32(1), UInt32(1), UInt32(1024), UInt32(1024), UInt32(0), C_NULL)
                @test srv_pipe != Ptr{Cvoid}(-1)

                ep = IOPollEndpoint()
                @test io_open_serial!(ep, pipe_path; baud = Int32(115200))
                @test io_is_open(ep)
                @test ep.kind == IO_SERIAL
                @test io_poll_read!(ep; timeout_ms = Int32(0)) == 0
                @test (@allocated io_poll_read!(ep; timeout_ms = Int32(0))) == 0

                tx_str = "SER_DATA_42\n"
                written = UInt32[UInt32(0)]
                ok_w = GC.@preserve tx_str written ccall(
                    (:WriteFile, "kernel32.dll"), Cint,
                    (Ptr{Cvoid}, Ptr{UInt8}, UInt32, Ptr{UInt32}, Ptr{Cvoid}),
                    srv_pipe, pointer(tx_str), UInt32(ncodeunits(tx_str)), pointer(written), C_NULL
                )
                @test ok_w != Cint(0) && written[1] == UInt32(ncodeunits(tx_str))
                n = io_poll_read!(ep; timeout_ms = Int32(200))
                @test n == ncodeunits(tx_str)
                @test String(ep.rx_buf[1:n]) == tx_str
                @test (@allocated io_poll_read!(ep; timeout_ms = Int32(0))) == 0

                @test io_write(ep, "ACK\n") == 4
                rbuf = zeros(UInt8, 32)
                nread = UInt32[UInt32(0)]
                ok_r = GC.@preserve rbuf nread ccall(
                    (:ReadFile, "kernel32.dll"), Cint,
                    (Ptr{Cvoid}, Ptr{UInt8}, UInt32, Ptr{UInt32}, Ptr{Cvoid}),
                    srv_pipe, pointer(rbuf), UInt32(32), pointer(nread), C_NULL
                )
                @test ok_r != Cint(0) && nread[1] == UInt32(4)
                @test String(rbuf[1:4]) == "ACK\n"

                wbuf = Vector{UInt8}(codeunits("PING\n"))
                @test io_write(ep, wbuf) == 5
                @test (@allocated io_write(ep, wbuf)) == 0
                ok_r2 = GC.@preserve rbuf nread ccall(
                    (:ReadFile, "kernel32.dll"), Cint,
                    (Ptr{Cvoid}, Ptr{UInt8}, UInt32, Ptr{UInt32}, Ptr{Cvoid}),
                    srv_pipe, pointer(rbuf), UInt32(32), pointer(nread), C_NULL
                )
                @test ok_r2 != Cint(0) && nread[1] == UInt32(10)
                @test String(rbuf[1:10]) == "PING\nPING\n"

                bad_ep = IOPollEndpoint()
                @test !io_open_serial!(bad_ep, "COM999")
                io_close!(ep)
                ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), srv_pipe)
            else
                @info "Win32 named-pipe serial test skipped: requires Windows"
                @test_skip Sys.iswindows()
            end
        end

        @testset "POSIX PTY (termios) Serial Round-Trip & 0 B Poll" begin
            if !Sys.iswindows()
                master_fd = ccall(:posix_openpt, Cint, (Cint,), Strata._O_RDWR | Strata._O_NOCTTY)
                @test master_fd >= Cint(0)
                @test ccall(:grantpt, Cint, (Cint,), master_fd) == Cint(0)
                @test ccall(:unlockpt, Cint, (Cint,), master_fd) == Cint(0)
                pts_ptr = ccall(:ptsname, Cstring, (Cint,), master_fd)
                @test pts_ptr != Cstring(C_NULL)
                pts_path = unsafe_string(pts_ptr)

                ep = IOPollEndpoint()
                @test io_open_serial!(ep, pts_path; baud = Int32(115200))
                @test io_is_open(ep)
                @test (@allocated io_poll_read!(ep; timeout_ms = Int32(0))) == 0

                # Master -> Slave (io_poll_read!)
                tx_str = "SER_DATA_42\n"
                w = GC.@preserve tx_str ccall(:write, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                                              master_fd, pointer(tx_str), Csize_t(ncodeunits(tx_str)))
                @test w == ncodeunits(tx_str)
                n = io_poll_read!(ep; timeout_ms = Int32(200))
                @test n == ncodeunits(tx_str)
                @test String(ep.rx_buf[1:n]) == tx_str
                @test (@allocated io_poll_read!(ep; timeout_ms = Int32(0))) == 0

                # Slave (io_write) -> Master
                @test io_write(ep, "ACK\n") == 4
                rbuf = zeros(UInt8, 32)
                r = GC.@preserve rbuf ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                                            master_fd, pointer(rbuf), Csize_t(32))
                @test r == 4
                @test String(rbuf[1:4]) == "ACK\n"

                io_close!(ep)
                ccall(:close, Cint, (Cint,), master_fd)
            else
                @info "POSIX PTY (termios) serial test skipped: requires non-Windows OS"
                @test_skip !Sys.iswindows()
            end
        end

        @testset "Win32 Real COM Port Hardware Round-Trip" begin
            com_port = strip(get(ENV, "STRATA_TEST_COM_PORT", ""))
            if Sys.iswindows() && !isempty(com_port)
                ep = IOPollEndpoint()
                try
                    @test io_open_serial!(ep, String(com_port); baud = Int32(115200))
                    @test io_is_open(ep)
                    @test ep.kind == IO_SERIAL
                    @test !ep.win_serial_is_pipe
                    @test (@allocated io_poll_read!(ep; timeout_ms = Int32(0))) == 0
                finally
                    io_close!(ep)
                end
            else
                @info "Real COM port hardware test skipped: requires Windows and STRATA_TEST_COM_PORT"
                @test_skip (Sys.iswindows() && !isempty(com_port))
            end
        end
    end

    @testset "Win32 Serial DCB Raw 8N1 & Finite Write Timeout Config" begin
        dcb_buf = fill(UInt8(0xff), 64)
        Strata._win_fill_dcb!(dcb_buf, Int32(115200))
        dcb_len, baud_val, flags, w_res = GC.@preserve dcb_buf begin
            p = pointer(dcb_buf)
            (
                unsafe_load(Ptr{UInt32}(p)),
                unsafe_load(Ptr{UInt32}(p + 4)),
                unsafe_load(Ptr{UInt32}(p + 8)),
                unsafe_load(Ptr{UInt16}(p + 12)),
            )
        end
        @test dcb_len == UInt32(28)
        @test baud_val == UInt32(115200)
        @test (flags & (UInt32(1) << 0)) != UInt32(0)              # fBinary == 1
        @test (flags & (UInt32(1) << 1)) == UInt32(0)              # fParity == 0
        @test (flags & (UInt32(1) << 2)) == UInt32(0)              # fOutxCtsFlow == 0
        @test (flags & (UInt32(1) << 3)) == UInt32(0)              # fOutxDsrFlow == 0
        @test ((flags >> 4) & UInt32(0x3)) == UInt32(1)            # fDtrControl == DTR_CONTROL_ENABLE
        @test (flags & (UInt32(1) << 6)) == UInt32(0)              # fDsrSensitivity == 0
        @test (flags & (UInt32(1) << 7)) == UInt32(0)              # fTXContinueOnXoff == 0
        @test (flags & (UInt32(1) << 8)) == UInt32(0)              # fOutX == 0
        @test (flags & (UInt32(1) << 9)) == UInt32(0)              # fInX == 0
        @test (flags & (UInt32(1) << 10)) == UInt32(0)             # fErrorChar == 0
        @test (flags & (UInt32(1) << 11)) == UInt32(0)             # fNull == 0
        @test ((flags >> 12) & UInt32(0x3)) == UInt32(1)           # fRtsControl == RTS_CONTROL_ENABLE
        @test (flags & (UInt32(1) << 14)) == UInt32(0)             # fAbortOnError == 0
        @test (flags & UInt32(0xffff8000)) == UInt32(0)            # fDummy2 == 0
        @test w_res == UInt16(0)
        @test dcb_buf[19] == UInt8(8)
        @test dcb_buf[20] == UInt8(0)
        @test dcb_buf[21] == UInt8(0)

        tmo = Strata._win_comm_timeouts()
        @test tmo[1] == UInt32(0xffffffff)
        @test tmo[2] == UInt32(0)
        @test tmo[3] == UInt32(0)
        @test tmo[4] == UInt32(0)
        @test tmo[5] > UInt32(0) && tmo[5] <= UInt32(10)
    end

    @testset "Win32 Serial Named-Pipe Full-Buffer Non-Blocking Write (Watchdog)" begin
        if Sys.iswindows()
            root = normpath(joinpath(@__DIR__, ".."))
            tmp_dir = mktempdir()
            try
                ready_file = joinpath(tmp_dir, "ready")
                out_file = joinpath(tmp_dir, "out.txt")
                child_jl = joinpath(tmp_dir, "child.jl")
                write(child_jl, """
                using Strata
                write($(repr(ready_file)), "1")
                let
                    pipe_path = "\\\\\\\\.\\\\pipe\\\\strata_nonblock_full_\$(getpid())"
                    srv_pipe = ccall(
                        (:CreateNamedPipeA, "kernel32.dll"), Ptr{Cvoid},
                        (Cstring, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, Ptr{Cvoid}),
                        pipe_path, UInt32(3), UInt32(0), UInt32(1), UInt32(512), UInt32(512), UInt32(0), C_NULL
                    )
                    srv_pipe != Ptr{Cvoid}(-1) || error("CreateNamedPipeA failed")
                    ep = IOPollEndpoint()
                    try
                        io_open_serial!(ep, pipe_path; baud = Int32(115200)) || error("io_open_serial! failed")
                        chunk = fill(UInt8(0x41), 256)
                        total_written = 0
                        last_w = length(chunk)
                        max_call_ms = 0.0
                        for _ in 1:128
                            t0 = time_ns()
                            w = io_write(ep, chunk)
                            dt_ms = (time_ns() - t0) / 1.0e6
                            max_call_ms = max(max_call_ms, dt_ms)
                            if w < length(chunk)
                                last_w = w
                                break
                            end
                            total_written += w
                        end
                        total_written > 0 || error("expected positive bytes written before pipe filled, got \$total_written")
                        (0 <= last_w < length(chunk)) || error("expected short or zero count on full pipe, got \$last_w")

                        t0 = time_ns()
                        w2 = io_write(ep, chunk)
                        dt2_ms = (time_ns() - t0) / 1.0e6
                        max_call_ms = max(max_call_ms, dt2_ms)
                        w2 == 0 || error("expected 0 on full pipe (Vector), got \$w2")

                        s_chunk = "X"^256
                        t0 = time_ns()
                        w3 = io_write(ep, s_chunk)
                        dt3_ms = (time_ns() - t0) / 1.0e6
                        max_call_ms = max(max_call_ms, dt3_ms)
                        w3 == 0 || error("expected 0 on full pipe (String), got \$w3")

                        big_chunk = fill(UInt8(0x55), 65536)
                        t0 = time_ns()
                        w_big = io_write(ep, big_chunk)
                        dt_big_ms = (time_ns() - t0) / 1.0e6
                        max_call_ms = max(max_call_ms, dt_big_ms)
                        (0 <= w_big < length(big_chunk)) || error("expected short/zero count on 64 KiB write, got \$w_big")
                        max_call_ms < 200.0 || error("io_write exceeded 200 ms bound: \$max_call_ms ms")

                        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), srv_pipe)
                        srv_pipe = Ptr{Cvoid}(-1)
                        io_write(ep, chunk) == -1 || error("expected -1 after server pipe closed (Vector)")
                        io_write(ep, "Z") == -1 || error("expected -1 after server pipe closed (String)")
                        println("PASS total_written=", total_written, " last_w=", last_w, " max_call_ms=", round(max_call_ms; digits = 3))
                    finally
                        io_close!(ep)
                        srv_pipe != Ptr{Cvoid}(-1) && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), srv_pipe)
                    end
                end
                """)

                jcmd = Base.julia_cmd()
                cmd_args = String[jcmd.exec[1]]
                for a in jcmd.exec[2:end]
                    (startswith(a, "--startup-file") || startswith(a, "--project")) && continue
                    push!(cmd_args, a)
                end
                if Base.JLOptions().warn_overwrite == 1 && !any(a -> startswith(a, "--warn-overwrite"), cmd_args)
                    push!(cmd_args, "--warn-overwrite=yes")
                end
                push!(cmd_args, "--startup-file=no", "--project=" * root, child_jl)

                proc = run(pipeline(Cmd(cmd_args); stdout = out_file, stderr = out_file); wait = false)
                deadline = time() + 30.0
                armed_exec_deadline = false
                timed_out = false
                while process_running(proc)
                    if !armed_exec_deadline && isfile(ready_file)
                        deadline = min(deadline, time() + 5.0)
                        armed_exec_deadline = true
                    end
                    if time() > deadline
                        timed_out = true
                        kill(proc)
                        for _ in 1:20
                            process_running(proc) || break
                            sleep(0.05)
                        end
                        break
                    end
                    sleep(0.025)
                end
                timed_out || wait(proc)
                output = isfile(out_file) ? read(out_file, String) : ""
                if timed_out || !success(proc) || !occursin("PASS ", output)
                    @warn "Non-blocking named-pipe watchdog test failed" timed_out output
                end
                @test !timed_out
                @test success(proc)
                @test occursin("PASS ", output)
            finally
                rm(tmp_dir; recursive = true, force = true)
            end
        else
            @info "Win32 named-pipe watchdog test skipped: requires Windows"
            @test_skip Sys.iswindows()
        end
    end

    @testset "Negative / Zero Baud Guard (No Handle or FD Leak)" begin
        @testset "Win32 Named-Pipe Baud Guard" begin
            if Sys.iswindows()
                pipe_path = "\\\\.\\pipe\\strata_baud_guard_$(getpid())"
                srv_pipe = ccall((:CreateNamedPipeA, "kernel32.dll"), Ptr{Cvoid},
                                 (Cstring, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, Ptr{Cvoid}),
                                 pipe_path, UInt32(3), UInt32(1), UInt32(1), UInt32(1024), UInt32(1024), UInt32(0), C_NULL)
                @test srv_pipe != Ptr{Cvoid}(-1)
                ep = IOPollEndpoint()
                try
                    all_rejected = true
                    all_closed = true
                    for _ in 1:100
                        io_open_serial!(ep, pipe_path; baud = Int32(-1)) && (all_rejected = false)
                        io_is_open(ep) && (all_closed = false)
                    end
                    @test all_rejected
                    @test all_closed
                    @test !io_open_serial!(ep, pipe_path; baud = Int32(0))
                    @test !io_is_open(ep)
                    # Single-instance pipe must still be openable immediately (no leaked/locked handle)
                    @test io_open_serial!(ep, pipe_path; baud = Int32(115200))
                    @test io_is_open(ep)
                finally
                    io_close!(ep)
                    ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), srv_pipe)
                end
            else
                @info "Win32 named-pipe baud guard test skipped: requires Windows"
                @test_skip Sys.iswindows()
            end
        end

        @testset "POSIX PTY Baud Guard" begin
            if !Sys.iswindows()
                master_fd = ccall(:posix_openpt, Cint, (Cint,), Strata._O_RDWR | Strata._O_NOCTTY)
                @test master_fd >= Cint(0)
                @test ccall(:grantpt, Cint, (Cint,), master_fd) == Cint(0)
                @test ccall(:unlockpt, Cint, (Cint,), master_fd) == Cint(0)
                pts_ptr = ccall(:ptsname, Cstring, (Cint,), master_fd)
                @test pts_ptr != Cstring(C_NULL)
                pts_path = unsafe_string(pts_ptr)
                ep = IOPollEndpoint()
                try
                    fd_before = isdir("/proc/self/fd") ? length(readdir("/proc/self/fd")) : -1
                    all_rejected = true
                    all_closed = true
                    for _ in 1:100
                        io_open_serial!(ep, pts_path; baud = Int32(-1)) && (all_rejected = false)
                        io_is_open(ep) && (all_closed = false)
                    end
                    @test all_rejected
                    @test all_closed
                    @test !io_open_serial!(ep, pts_path; baud = Int32(0))
                    @test !io_is_open(ep)
                    if fd_before >= 0
                        @test length(readdir("/proc/self/fd")) <= fd_before
                    else
                        @info "/proc/self/fd unavailable on $(Sys.KERNEL); fd leak count check skipped"
                        @test_skip isdir("/proc/self/fd")
                    end
                    @test io_open_serial!(ep, pts_path; baud = Int32(115200))
                    @test io_is_open(ep)
                finally
                    io_close!(ep)
                    ccall(:close, Cint, (Cint,), master_fd)
                end
            else
                @info "POSIX PTY baud guard test skipped: requires non-Windows OS"
                @test_skip !Sys.iswindows()
            end
        end
    end

    @testset "Win32 Serial Device Path Normalization (COM1 / COM10+ / Pipe)" begin
        @test Strata._win_serial_open_path("COM1") == "\\\\.\\COM1"
        @test Strata._win_serial_open_path("COM9") == "\\\\.\\COM9"
        @test Strata._win_serial_open_path("COM10") == "\\\\.\\COM10"
        @test Strata._win_serial_open_path("COM12") == "\\\\.\\COM12"
        @test Strata._win_serial_open_path("COM256") == "\\\\.\\COM256"
        @test Strata._win_serial_open_path("com12") == "\\\\.\\com12"
        @test Strata._win_serial_open_path("\\\\.\\COM3") == "\\\\.\\COM3"
        @test Strata._win_serial_open_path("\\\\.\\COM12") == "\\\\.\\COM12"
        @test Strata._win_serial_open_path("\\\\.\\pipe\\x") == "\\\\.\\pipe\\x"
        @test Strata._win_serial_open_path("\\\\.\\pipe\\strata_serial_test") == "\\\\.\\pipe\\strata_serial_test"
        @test Strata._win_serial_open_path("COM") == "COM"
        @test Strata._win_serial_open_path("COMabc") == "COMabc"
        @test Strata._win_serial_open_path("/dev/ttyUSB0") == "/dev/ttyUSB0"
        @test Strata._win_serial_open_path("") == ""
        @test Strata._win_serial_open_path("CAM1") == "CAM1"
        @test Strata._win_serial_open_path("COMx") == "COMx"
        @test Strata._win_serial_open_path("COMa1") == "COMa1"
        @test Strata._win_serial_open_path("COM1x") == "COM1x"
    end

    @testset "io_write(::IOPollEndpoint, ::Vector{UInt8}, len) TCP, PTY & guards" begin
        closed_ep = IOPollEndpoint()
        @test io_write(closed_ep, UInt8[0x01, 0x02], 2) == 0

        srv = IOPollEndpoint()
        cli = IOPollEndpoint()
        acc = IOPollEndpoint()
        @test io_listen_tcp!(srv; host = "127.0.0.1", port = UInt16(0))
        port = io_local_port(srv)
        @test io_begin_connect_tcp!(cli, "127.0.0.1", port)
        for _ in 1:50
            io_poll_connect_tcp!(cli) == Int32(1) && break
            Libc.systemsleep(0.002)
        end
        @test io_accept_tcp!(srv, acc)
        try
            @test io_write(cli, UInt8[0x48, 0x49], 0) == 0
            @test io_write(cli, UInt8[0x48, 0x49], -3) == 0

            # Respects explicit len < length(data)
            @test io_write(cli, UInt8[0x48, 0x49, 0x21, 0x3f], 2) == 2
            n1 = io_poll_read!(acc; timeout_ms = Int32(200))
            @test n1 == 2
            @test acc.rx_buf[1:2] == UInt8[0x48, 0x49]

            # Clamps len > length(data)
            @test io_write(cli, UInt8[0x58, 0x59], 99) == 2
            n2 = io_poll_read!(acc; timeout_ms = Int32(200))
            @test n2 == 2
            @test acc.rx_buf[1:2] == UInt8[0x58, 0x59]

            # Non-blocking TCP EAGAIN contract: io_write routes via io_send_tcp and returns 0 (not -1) on full send buffer
            fill_buf = fill(UInt8(0x5a), 65536)
            hit_eagain = false
            last_rc = 1
            for _ in 1:2048
                last_rc = io_write(cli, fill_buf, length(fill_buf))
                if last_rc <= 0
                    hit_eagain = true
                    break
                end
            end
            @test hit_eagain
            @test last_rc == 0
        finally
            io_close!(cli); io_close!(acc); io_close!(srv)
        end

        # POSIX PTY serial tests run only on non-Windows hosts
        if !Sys.iswindows()
            master_fd = ccall(:posix_openpt, Cint, (Cint,), Strata._O_RDWR | Strata._O_NOCTTY)
            @test master_fd >= Cint(0)
            @test ccall(:grantpt, Cint, (Cint,), master_fd) == Cint(0)
            @test ccall(:unlockpt, Cint, (Cint,), master_fd) == Cint(0)
            pts_ptr = ccall(:ptsname, Cstring, (Cint,), master_fd)
            @test pts_ptr != Cstring(C_NULL)
            pts_path = unsafe_string(pts_ptr)

            pty_ep = IOPollEndpoint(; rx_capacity = 256)
            @test io_open_serial!(pty_ep, pts_path; baud = Int32(115200))
            try
                tx_before = pty_ep.bytes_tx
                payload = Vector{UInt8}(codeunits("BYTE!\n"))
                w = io_write(pty_ep, payload, 6)
                @test w == 6
                @test pty_ep.bytes_tx == tx_before + Int64(6)

                # Poll with a 200 ms timeout before reading so a failed write cannot hang on read()
                if w == 6
                    pfd = zeros(UInt8, 8)
                    GC.@preserve pfd begin
                        p = pointer(pfd)
                        unsafe_store!(Ptr{Cint}(p), master_fd)
                        unsafe_store!(Ptr{Int16}(p + 4), Strata.PLATFORM_POLLIN)
                        prc = ccall(:poll, Cint, (Ptr{Cvoid}, Culong, Cint), p, Culong(1), Cint(200))
                        @test prc == Cint(1)
                    end
                    # Only read once poll reports data, so a missing byte fails the test instead of hanging read()
                    if prc == Cint(1)
                        rbuf = zeros(UInt8, 16)
                        r = GC.@preserve rbuf ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                                                    master_fd, pointer(rbuf), Csize_t(16))
                        @test r == 6
                        @test String(rbuf[1:6]) == "BYTE!\n"
                    end
                end
            finally
                io_close!(pty_ep)
                ccall(:close, Cint, (Cint,), master_fd)
            end
        end
    end

    @testset "sockaddr_un Packing & Path Validation" begin
        buf = fill(UInt8(0xaa), 112)
        p = "/tmp/strata.sock"
        n_linux = Strata._fill_sockaddr_un!(buf, p, :linux)
        @test n_linux == UInt32(2 + ncodeunits(p) + 1)
        @test buf[1] == UInt8(1) && buf[2] == UInt8(0)
        @test String(buf[3:(2 + ncodeunits(p))]) == p
        @test buf[3 + ncodeunits(p)] == 0x00
        @test all(==(0x00), buf[(4 + ncodeunits(p)):112])

        n_mac = Strata._fill_sockaddr_un!(buf, p, :macos)
        @test n_mac == UInt32(2 + ncodeunits(p) + 1)
        @test buf[1] == UInt8(n_mac) && buf[2] == UInt8(1)
        @test String(buf[3:(2 + ncodeunits(p))]) == p
        @test buf[3 + ncodeunits(p)] == 0x00

        # Exact boundary lengths
        @test Strata._fill_sockaddr_un!(buf, "/" * repeat("a", 106), :linux) == UInt32(110)
        @test Strata._fill_sockaddr_un!(buf, "/" * repeat("a", 107), :linux) == UInt32(0)
        @test Strata._fill_sockaddr_un!(buf, "/" * repeat("a", 102), :macos) == UInt32(106)
        @test Strata._fill_sockaddr_un!(buf, "/" * repeat("a", 103), :macos) == UInt32(0)

        # Rejections: empty, abstract (leading NUL), embedded/trailing NUL, windows, undersized buffer
        @test Strata._fill_sockaddr_un!(buf, "", :linux) == UInt32(0)
        @test Strata._fill_sockaddr_un!(buf, "\0abstract", :linux) == UInt32(0)
        @test Strata._fill_sockaddr_un!(buf, "\0abstract", :macos) == UInt32(0)
        @test Strata._fill_sockaddr_un!(buf, "/tmp/a\0b.sock", :linux) == UInt32(0)
        @test Strata._fill_sockaddr_un!(buf, "/tmp/a.sock\0", :linux) == UInt32(0)
        @test Strata._fill_sockaddr_un!(buf, "/tmp/a.sock", :windows) == UInt32(0)
        @test Strata._fill_sockaddr_un!(zeros(UInt8, 16), "/tmp/a.sock", :linux) == UInt32(0)

        # Full 64-bit uv_stat_t (dev, ino) extraction (no 32-bit truncation)
        sbuf = zeros(UInt8, 64)
        fake_dev = UInt64(0x0000_0005_1234_5678)
        fake_ino = UInt64(0x0000_0009_abcd_ef01)
        GC.@preserve sbuf begin
            unsafe_store!(Ptr{UInt64}(pointer(sbuf) + Strata._UV_STAT_DEV_OFF), fake_dev)
            unsafe_store!(Ptr{UInt64}(pointer(sbuf) + Strata._UV_STAT_INO_OFF), fake_ino)
        end
        @test Strata._uv_stat_dev_ino(sbuf) == (true, fake_dev, fake_ino)
        @test Strata._uv_stat_dev_ino(zeros(UInt8, 55)) == (false, UInt64(0), UInt64(0))
    end

    @testset "AF_UNIX Listen, Accept, Connect, Peer UID, Partial Read, Unlink & 0 B Poll" begin
        if !Sys.iswindows()
            dir = mktempdir(; prefix = "su_")
            chmod(dir, 0o700)
            sock_path = joinpath(dir, "test.sock")
            srv = IOPollEndpoint()
            cli = IOPollEndpoint(; rx_capacity = 256)
            acc = IOPollEndpoint(; rx_capacity = 256)
            try
                @test IO_UNIX == IOTransportKind(0x04)
                @test io_listen_unix!(srv, sock_path)
                @test io_is_open(srv)
                @test srv.kind == IO_UNIX
                @test io_local_port(srv) == UInt16(0)
                @test ispath(sock_path)
                @test srv.unix_listen_owned
                # Verify recorded (dev, ino) match full 64-bit uv_stat_t offsets and Base.lstat
                st_sock = lstat(sock_path)
                raw_sz = Int(ccall(:jl_sizeof_stat, Cint, ()))
                raw_sbuf = zeros(UInt8, raw_sz)
                @test GC.@preserve raw_sbuf ccall(:jl_lstat, Cint, (Cstring, Ptr{UInt8}), sock_path, pointer(raw_sbuf)) == Cint(0)
                raw_dev, raw_ino = GC.@preserve raw_sbuf (
                    unsafe_load(Ptr{UInt64}(pointer(raw_sbuf) + Strata._UV_STAT_DEV_OFF)),
                    unsafe_load(Ptr{UInt64}(pointer(raw_sbuf) + Strata._UV_STAT_INO_OFF)),
                )
                @test srv.unix_listen_dev == raw_dev == UInt64(st_sock.device)
                @test srv.unix_listen_ino == raw_ino == UInt64(st_sock.inode)

                # Existing path must fail bind() without deleting the live socket
                srv2 = IOPollEndpoint()
                @test !io_listen_unix!(srv2, sock_path)
                @test !io_is_open(srv2)
                @test ispath(sock_path)

                # Reject invalid paths cleanly
                @test !io_listen_unix!(srv2, "")
                @test !io_listen_unix!(srv2, "\0strata_abs")
                @test !io_listen_unix!(srv2, joinpath(dir, "a\0b"))
                @test !io_listen_unix!(srv2, "/" * repeat("x", 110))
                @test !io_begin_connect_unix!(srv2, "")
                @test !io_begin_connect_unix!(srv2, "\0strata_abs")
                @test !io_begin_connect_unix!(srv2, joinpath(dir, "a\0b"))
                @test !io_begin_connect_unix!(srv2, "/" * repeat("x", 110))

                # Non-blocking begin connect + poll connect + accept
                @test !io_has_pending_accept(srv)
                @test io_begin_connect_unix!(cli, sock_path)
                for _ in 1:50
                    io_poll_connect_unix!(cli) == Int32(1) && break
                    Libc.systemsleep(0.002)
                end
                @test io_poll_connect_unix!(cli) == Int32(1)
                @test io_has_pending_accept(srv)
                @test io_accept_unix!(srv, acc)
                @test io_is_open(acc)
                @test acc.kind == IO_UNIX
                # Calling io_accept_unix! with nothing pending must NOT close active acc
                @test !io_accept_unix!(srv, acc)
                @test io_is_open(acc)

                # Peer UID lookup & 0 B allocation
                my_uid = Int64(Libc.getuid())
                @test io_peer_uid(acc) == my_uid
                @test io_peer_uid(cli) == my_uid
                @test io_peer_uid(IOPollEndpoint()) == Int64(-1)
                @test (@allocated io_peer_uid(acc)) == 0

                # Idle poll allocates 0 B
                @test io_poll_read!(acc; timeout_ms = Int32(0)) == 0
                @test (@allocated io_poll_read!(acc; timeout_ms = Int32(0))) == 0
                @test io_poll_writable(cli)

                # Bidirectional round-trip + active 0 B read poll
                @test io_write(cli, "HELLO_UNIX\n") == 11
                n1 = io_poll_read!(acc; timeout_ms = Int32(200))
                @test n1 == 11
                @test String(acc.rx_buf[1:n1]) == "HELLO_UNIX\n"
                @test io_write(cli, "PING\n") == 5
                @test (@allocated io_poll_read!(acc; timeout_ms = Int32(200))) == 0

                # Non-blocking partial reads (rx_capacity = 256, payload = 600 bytes)
                big = UInt8[UInt8(mod(i, 251)) for i in 1:600]
                @test io_write(acc, big, length(big)) == 600
                got = UInt8[]
                for _ in 1:20
                    length(got) >= 600 && break
                    nr = io_poll_read!(cli; timeout_ms = Int32(100))
                    if nr > 0
                        @test nr <= 256
                        append!(got, cli.rx_buf[1:nr])
                    end
                end
                @test got == big

                # Client close must NOT unlink the listener socket file
                io_close!(cli)
                @test !io_is_open(cli)
                @test ispath(sock_path)
                @test io_poll_read!(acc; timeout_ms = Int32(200)) == -1
                # Write after peer close must return -1 without SIGPIPE
                @test io_write(acc, Vector{UInt8}(codeunits("AFTER_CLOSE"))) == -1
                @test io_write(acc, "AFTER_CLOSE") == -1
                io_close!(acc)

                # Convenience io_open_unix! round-trip
                cli2 = IOPollEndpoint()
                @test io_open_unix!(cli2, sock_path; timeout_ms = Int32(500))
                @test io_accept_unix!(srv, acc)
                @test io_write(cli2, Vector{UInt8}(codeunits("OPEN_OK"))) == 7
                n_open = io_poll_read!(acc; timeout_ms = Int32(200))
                @test n_open == 7
                @test String(acc.rx_buf[1:n_open]) == "OPEN_OK"
                io_close!(cli2); io_close!(acc)

                # Owned listener close unlinks socket file
                io_close!(srv)
                @test !ispath(sock_path)

                # Replaced-inode guard: listener close must NOT unlink a replacement file
                @test io_listen_unix!(srv, sock_path)
                rm(sock_path)
                write(sock_path, "replacement")
                io_close!(srv)
                @test ispath(sock_path)
                @test read(sock_path, String) == "replacement"
            finally
                io_close!(cli); io_close!(acc); io_close!(srv)
                rm(dir; recursive = true, force = true)
            end
        else
            @info "AF_UNIX socket test skipped: requires non-Windows OS"
            @test_skip !Sys.iswindows()
        end
    end

    @testset "Windows Named-Pipe Validation Parity & Round-Trip" begin
        @test Strata._win_valid_pipe_path("\\\\.\\pipe\\strata_hud")
        @test Strata._win_valid_pipe_path("\\\\.\\PIPE\\strata-123")
        @test Strata._win_valid_pipe_path("\\\\.\\Pipe\\a")
        @test !Strata._win_valid_pipe_path("")
        @test !Strata._win_valid_pipe_path("\\\\.\\pipe\\")
        @test !Strata._win_valid_pipe_path("\\\\.\\mail\\foo")
        @test !Strata._win_valid_pipe_path("\\\\server\\pipe\\foo")
        @test !Strata._win_valid_pipe_path("/tmp/strata.sock")
        @test !Strata._win_valid_pipe_path("\\\\.\\pipe\\a\\b")
        @test !Strata._win_valid_pipe_path("\\\\.\\pipe\\a\0b")
        @test !Strata._win_valid_pipe_path("\\\\.\\pipe\\" * repeat("x", 248))
        @test Strata._win_valid_pipe_path("\\\\.\\pipe\\" * repeat("x", 247))

        if Sys.iswindows()
            pipe_path = "\\\\.\\pipe\\strata_io_unix_test_$(getpid())"
            srv_pipe = ccall((:CreateNamedPipeA, "kernel32.dll"), Ptr{Cvoid},
                             (Cstring, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, Ptr{Cvoid}),
                             pipe_path, UInt32(3), UInt32(1), UInt32(1), UInt32(1024), UInt32(1024), UInt32(0), C_NULL)
            @test srv_pipe != Ptr{Cvoid}(-1)
            ep = IOPollEndpoint()
            try
                @test io_open_pipe!(ep, pipe_path)
                @test io_is_open(ep)
                @test ep.kind == IO_UNIX
                @test io_poll_writable(ep)
                @test io_poll_read!(ep; timeout_ms = Int32(0)) == 0
                @test (@allocated io_poll_read!(ep; timeout_ms = Int32(0))) == 0
                @test io_write(ep, "PIPE_OK\n") == 8
                rbuf = zeros(UInt8, 32)
                nread = UInt32[UInt32(0)]
                ok_r = GC.@preserve rbuf nread ccall(
                    (:ReadFile, "kernel32.dll"), Cint,
                    (Ptr{Cvoid}, Ptr{UInt8}, UInt32, Ptr{UInt32}, Ptr{Cvoid}),
                    srv_pipe, pointer(rbuf), UInt32(32), pointer(nread), C_NULL
                )
                @test ok_r != Cint(0) && nread[1] == UInt32(8)
                @test String(rbuf[1:8]) == "PIPE_OK\n"
            finally
                io_close!(ep)
                ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), srv_pipe)
            end
        else
            ep = IOPollEndpoint()
            @test !io_open_pipe!(ep, "\\\\.\\pipe\\strata_hud")
            @test !io_is_open(ep)
            @info "Windows named-pipe OS round-trip skipped: requires Windows"
            @test_skip Sys.iswindows()
        end
    end
end
