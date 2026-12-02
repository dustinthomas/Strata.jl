using Test
using Strata

@testset "M12-S2: Smooth Scroll, Widget Drag-and-Drop & Window Ergonomics" begin
    @testset "Smooth Inertial Scrolling" begin
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(1024)
        sid = widget_id("m12_smooth_scroll")

        # Frame 1: resolve scroll rect
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 300.0f0, 140.0f0), 0.016f0)
        begin_scroll!(ui, sid; height = 120.0f0, content_height = 500.0f0, smooth = true)
        ui_spacer!(ui; min_px = 400.0f0)
        end_scroll!(ui)
        end_frame!(ui, list)

        # Frame 2: wheel down inside rect
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = 50.0f0
        inp.mouse_y = 50.0f0
        inp.wheel_y = -3.0f0
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 300.0f0, 140.0f0), 0.016f0)
        begin_scroll!(ui, sid; height = 120.0f0, content_height = 500.0f0, smooth = true)
        ui_spacer!(ui; min_px = 400.0f0)
        end_scroll!(ui)
        end_frame!(ui, list)

        slot = state_find_slot(ui.store, sid)
        sy1 = ui.store.entries[slot].scroll_y
        @test sy1 > 0.0f0
        @test sy1 < 108.0f0 # should not snap all the way in 1 frame
        @test ui_needs_redraw(ui)

        # Converges over subsequent frames at 0 B/frame
        function _step_scroll!(u, l, id)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 300.0f0, 140.0f0), 0.016f0)
            begin_scroll!(u, id; height = 120.0f0, content_height = 500.0f0, smooth = true)
            ui_spacer!(u; min_px = 400.0f0)
            end_scroll!(u)
            end_frame!(u, l)
            return nothing
        end
        reset_frame_input!(inp)
        for _ in 1:30
            _step_scroll!(ui, list, sid)
        end
        sy_end = ui.store.entries[state_find_slot(ui.store, sid)].scroll_y
        @test isapprox(sy_end, 108.0f0; atol = 1.5f0)
        allocs = @allocated _step_scroll!(ui, list, sid)
        @test allocs == 0
    end

    @testset "Internal Widget Drag-and-Drop" begin
        @test isbitstype(DragPayload)
        atlas = empty_sdf_atlas()
        inp = InputState()
        ui = UIContext(atlas, inp)
        list = DrawList(1024)
        src_id = widget_id("dnd_src")
        dst_ok = widget_id("dnd_dst_ok")
        dst_bad = widget_id("dnd_dst_bad")

        # Frame 1: resolve rects
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
        begin_vstack!(ui; gap = 8.0f0)
        ui_button!(ui, src_id, "Drag Me"; height = 36.0f0)
        begin_drag_source!(ui, src_id, UInt16(7), Int32(42); preview = "Row 42")
        ui_button!(ui, dst_ok, "Drop Here"; height = 36.0f0)
        begin_drop_target!(ui, dst_ok, UInt16(7))
        ui_button!(ui, dst_bad, "Wrong Kind"; height = 36.0f0)
        begin_drop_target!(ui, dst_bad, UInt16(9))
        end_container!(ui)
        end_frame!(ui, list)

        r_src = widget_rect(ui, src_id)
        r_ok = widget_rect(ui, dst_ok)

        # Press on source
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = r_src.x + 10.0f0
        inp.mouse_y = r_src.y + 10.0f0
        inp.mouse_clicked = true
        inp.mouse_down = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
        begin_vstack!(ui; gap = 8.0f0)
        ui_button!(ui, src_id, "Drag Me"; height = 36.0f0)
        begin_drag_source!(ui, src_id, UInt16(7), Int32(42); preview = "Row 42")
        ui_button!(ui, dst_ok, "Drop Here"; height = 36.0f0)
        begin_drop_target!(ui, dst_ok, UInt16(7))
        end_container!(ui)
        end_frame!(ui, list)

        # Drag > 4px over dst_ok (still mouse_down)
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = r_ok.x + 10.0f0
        inp.mouse_y = r_ok.y + 10.0f0
        inp.mouse_down = true
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
        begin_vstack!(ui; gap = 8.0f0)
        ui_button!(ui, src_id, "Drag Me"; height = 36.0f0)
        dragging_now = begin_drag_source!(ui, src_id, UInt16(7), Int32(42); preview = "Row 42")
        ui_button!(ui, dst_ok, "Drop Here"; height = 36.0f0)
        dropped_mid, _ = begin_drop_target!(ui, dst_ok, UInt16(7))
        end_container!(ui)
        end_frame!(ui, list)
        @test dragging_now == true
        @test dropped_mid == false

        # Release over dst_ok -> dropped! (wrong kind returns false)
        reset!(list)
        reset_frame_input!(inp)
        inp.mouse_x = r_ok.x + 10.0f0
        inp.mouse_y = r_ok.y + 10.0f0
        inp.mouse_down = false
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
        begin_vstack!(ui; gap = 8.0f0)
        ui_button!(ui, src_id, "Drag Me"; height = 36.0f0)
        begin_drag_source!(ui, src_id, UInt16(7), Int32(42); preview = "Row 42")
        ui_button!(ui, dst_bad, "Wrong"; height = 36.0f0)
        dropped_wrong, _ = begin_drop_target!(ui, dst_bad, UInt16(9))
        ui_button!(ui, dst_ok, "Drop Here"; height = 36.0f0)
        dropped_ok, payload_idx = begin_drop_target!(ui, dst_ok, UInt16(7))
        end_container!(ui)
        end_frame!(ui, list)
        @test dropped_wrong == false
        @test dropped_ok == true
        @test payload_idx == Int32(42)

        # Steady-state 0 B/frame check
        function _step_dnd!(u, l, s, d)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 400.0f0, 200.0f0), 0.016f0)
            begin_vstack!(u; gap = 8.0f0)
            ui_button!(u, s, "Drag Me"; height = 36.0f0)
            begin_drag_source!(u, s, UInt16(7), Int32(42))
            ui_button!(u, d, "Drop Here"; height = 36.0f0)
            begin_drop_target!(u, d, UInt16(7))
            end_container!(u)
            end_frame!(u, l)
            return nothing
        end
        reset_frame_input!(inp)
        _step_dnd!(ui, list, src_id, dst_ok)
        @test (@allocated _step_dnd!(ui, list, src_id, dst_ok)) == 0
    end

    @testset "Window Size Limits, Geometry INI, Icon, Dark Mode & Alert Box" begin
        atlas = empty_sdf_atlas()
        wm = WindowManager(atlas; backend = BACKEND_CPU, headless = true)
        idx = wm_open_window!(wm, "LimitsTest", 800, 600; primary = true)
        wm_set_size_limits!(wm, idx, 320, 240; max_w = 1600, max_h = 1000)
        mw = wm.windows[idx]
        @test mw.min_w == Int32(320) && mw.min_h == Int32(240)
        @test mw.max_w == Int32(1600) && mw.max_h == Int32(1000)
        wm_destroy!(wm)

        mktempdir() do td
            tmp_ini = joinpath(td, "strata_m12_geom_test.ini")
            @test save_window_geometry!(tmp_ini, 120, 80, 1440, 900; maximized = true)
            ok, gx, gy, gw, gh, gmax = load_window_geometry!(tmp_ini)
            @test ok == true
            @test (gx, gy, gw, gh, gmax) == (Int32(120), Int32(80), Int32(1440), Int32(900), true)
        end

        tex = Texture2D(16, 16)
        @test sdl_set_window_icon!(C_NULL, tex) == false
        @test platform_is_dark_mode() isa Bool
        withenv("SDL_VIDEODRIVER" => "dummy") do
            @test ui_alert_box("Test", "Headless alert"; kind = :info) == false
        end
    end

    @testset "platform_is_dark_mode precedence, timeout & trim safety (#30)" begin
        # Precedence: STRATA_THEME always overrides GTK_THEME and OS probes
        withenv("STRATA_THEME" => "light", "GTK_THEME" => "Adwaita-dark") do
            @test platform_is_dark_mode() == false
        end
        withenv("STRATA_THEME" => "dark", "GTK_THEME" => "Adwaita") do
            @test platform_is_dark_mode() == true
        end
        withenv("STRATA_THEME" => "DARK", "GTK_THEME" => nothing) do
            @test platform_is_dark_mode() == true
        end
        withenv("STRATA_THEME" => "LIGHT", "GTK_THEME" => "Adwaita-dark") do
            @test platform_is_dark_mode() == false
        end
        withenv("STRATA_THEME" => nothing, "GTK_THEME" => "Adwaita-dark") do
            @test platform_is_dark_mode() == true
        end
        withenv("STRATA_THEME" => nothing, "GTK_THEME" => "Adwaita:DARK") do
            @test platform_is_dark_mode() == true
        end
        withenv("STRATA_THEME" => nothing, "GTK_THEME" => nothing) do
            @test platform_is_dark_mode(; timeout_ms = 0) == false
        end

        if Sys.islinux()
            mktempdir() do td
                stub = joinpath(td, "gsettings")
                orig_path = get(ENV, "PATH", "")
                new_path = isempty(orig_path) ? td : (td * ":" * orig_path)

                # Stub returning prefer-dark
                write(stub, "#!/bin/sh\necho \"'prefer-dark'\"\n")
                chmod(stub, 0o755)
                withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing) do
                    @test platform_is_dark_mode() == true
                end

                # Stub returning default
                write(stub, "#!/bin/sh\necho \"'default'\"\n")
                chmod(stub, 0o755)
                withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing) do
                    @test platform_is_dark_mode() == false
                end

                # Hanging stub must time out well under 1s and return false
                write(stub, "#!/bin/sh\nsleep 3\necho \"'prefer-dark'\"\n")
                chmod(stub, 0o755)
                withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing) do
                    t0 = time_ns()
                    res = platform_is_dark_mode()
                    elapsed_s = Float64(time_ns() - t0) * 1e-9
                    @test res == false
                    @test elapsed_s < 1.0
                end

                # Direct helper timeout and embedded NUL guard
                t0_h = time_ns()
                @test Strata._platform_popen_read_timeout("sleep 3", 50) == ""
                @test Float64(time_ns() - t0_h) * 1e-9 < 0.8
                @test Strata._platform_popen_read_timeout("echo \0hi", 50) == ""

                # Issue #43: deadline must hold even when /bin/sh startup is delayed past timeout_ms
                cc_bin = something(Sys.which("cc"), Sys.which("gcc"), Sys.which("clang"), Some(nothing))
                if cc_bin !== nothing
                    slowsh_c = joinpath(td, "slowsh.c")
                    slowsh_so = joinpath(td, "slowsh.so")
                    write(slowsh_c, """
                    #include <stdlib.h>
                    #include <unistd.h>
                    __attribute__((constructor))
                    static void delay_start(void) {
                        const char *v = getenv("STRATA_SLOWSH_MS");
                        if (v) {
                            long ms = strtol(v, NULL, 10);
                            if (ms > 0) usleep((useconds_t)(ms * 1000L));
                        }
                    }
                    """)
                    run(`$cc_bin -shared -fPIC -O2 $slowsh_c -o $slowsh_so`)

                    write(stub, "#!/bin/sh\nexec sleep 5\n")
                    chmod(stub, 0o755)
                    withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                            "LD_PRELOAD" => slowsh_so, "STRATA_SLOWSH_MS" => "300") do
                        t0 = time_ns()
                        res = platform_is_dark_mode(; timeout_ms = 150)
                        elapsed_s = Float64(time_ns() - t0) * 1e-9
                        @test res == false
                        @test elapsed_s < 0.8
                    end

                    write(stub, "#!/bin/sh\necho \"'prefer-dark'\"\n")
                    chmod(stub, 0o755)
                    withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                            "LD_PRELOAD" => slowsh_so, "STRATA_SLOWSH_MS" => "300") do
                        t0 = time_ns()
                        res = platform_is_dark_mode(; timeout_ms = 150)
                        elapsed_s = Float64(time_ns() - t0) * 1e-9
                        @test res == false
                        @test elapsed_s < 0.8
                    end
                else
                    @info "no C compiler; #43 test skipped"
                    # Delayed /bin/sh + hanging stub (exec sleep 5)
                    @test_skip res == false
                    @test_skip elapsed_s < 0.8
                    # Delayed /bin/sh + prefer-dark stub
                    @test_skip res == false
                    @test_skip elapsed_s < 0.8
                end

                # Issue #44: EOF on stdout while child keeps running must still respect deadline
                write(stub, "#!/bin/sh\necho \"'prefer-dark'\"\nexec >&-\nsleep 3\n")
                chmod(stub, 0o755)
                withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing) do
                    t0 = time_ns()
                    res = platform_is_dark_mode(; timeout_ms = 150)
                    elapsed_s = Float64(time_ns() - t0) * 1e-9
                    @test res == false
                    @test elapsed_s < 0.8
                end

                # Issue #44 happy path: EOF on stdout followed by immediate exit still returns true
                write(stub, "#!/bin/sh\necho \"'prefer-dark'\"\nexec >&-\n")
                chmod(stub, 0o755)
                withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing) do
                    @test platform_is_dark_mode(; timeout_ms = 200) == true
                end

                # Issue #45: wrapper-script gsettings spawning a grandchild must leave no orphan
                pidfile = joinpath(td, "grandchild.pid")
                write(stub, "#!/bin/sh\nsleep 10 &\necho \$! > \"\$STRATA_TEST_GCPID_FILE\"\nwait\n")
                chmod(stub, 0o755)
                withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                        "STRATA_TEST_GCPID_FILE" => pidfile) do
                    t0 = time_ns()
                    res = platform_is_dark_mode(; timeout_ms = 200)
                    elapsed_s = Float64(time_ns() - t0) * 1e-9
                    @test res == false
                    @test elapsed_s < 1.0
                end
                @test isfile(pidfile)
                gc_pid = parse(Int32, strip(read(pidfile, String)))
                @test gc_pid > Int32(1)
                gc_dead = false
                try
                    for _ in 1:60
                        if ccall(:kill, Cint, (Cint, Cint), Cint(gc_pid), Cint(0)) != Cint(0)
                            gc_dead = true
                            break
                        end
                        stat_s = try
                            read("/proc/$(gc_pid)/stat", String)
                        catch
                            gc_dead = true
                            break
                        end
                        cu = codeunits(stat_s)
                        rp = findlast(==(UInt8(')')), cu)
                        if rp === nothing || (rp + 2 <= ncodeunits(stat_s) && (codeunit(stat_s, rp + 2) == UInt8('Z') || codeunit(stat_s, rp + 2) == UInt8('X')))
                            gc_dead = true
                            break
                        end
                        ccall(:usleep, Cint, (UInt32,), UInt32(5_000))
                    end
                    @test gc_dead
                finally
                    gc_dead || ccall(:kill, Cint, (Cint, Cint), Cint(gc_pid), Cint(9))
                end

                # Issue #56 (part 1): Linux probe must use pipe2(O_CLOEXEC) with O_NONBLOCK only on read end
                o_cloexec = Int32(0x80000)
                o_nonblock = Int32(0x800)
                pipe_calls = 0
                pipe2_cloexec_only_calls = 0
                bad_fcntl_calls = 0
                for (fn, atypes) in ((Strata._platform_make_pipe!, ()),
                                     (Strata._platform_popen_read_timeout, (String, Int)))
                    cts = code_typed(fn, atypes; optimize = true)
                    @test length(cts) == 1
                    ir, _ = cts[1]
                    for stmt in ir.code
                        stmt isa Expr && stmt.head === :foreigncall || continue
                        sym = stmt.args[1] isa QuoteNode ? stmt.args[1].value : stmt.args[1]
                        if sym === :pipe
                            pipe_calls += 1
                        elseif sym === :pipe2
                            for a in stmt.args[6:end]
                                if a isa Integer &&
                                   (Int32(a) & o_cloexec) == o_cloexec &&
                                   (Int32(a) & o_nonblock) == Int32(0)
                                    pipe2_cloexec_only_calls += 1
                                    break
                                end
                            end
                        elseif sym === :fcntl && fn === Strata._platform_make_pipe!
                            # F_SETFD (2) must not be used in _platform_make_pipe! (CLOEXEC is atomic via pipe2)
                            for a in stmt.args[6:end]
                                if a isa Integer && Int32(a) == Int32(2)
                                    bad_fcntl_calls += 1
                                end
                            end
                        end
                    end
                end
                @test pipe_calls == 0
                @test pipe2_cloexec_only_calls >= 1
                @test bad_fcntl_calls == 0

                # Runtime child fd-leak check: pipe2(O_CLOEXEC) fds must not leak into a concurrently spawned child
                rfd_leak, wfd_leak = Strata._platform_make_pipe!()
                @test rfd_leak >= Cint(0) && wfd_leak >= Cint(0)
                try
                    child_fds = read(`ls /proc/self/fd`, String)
                    fd_tokens = split(strip(child_fds))
                    @test !(string(rfd_leak) in fd_tokens)
                    @test !(string(wfd_leak) in fd_tokens)
                finally
                    ccall(:close, Cint, (Cint,), rfd_leak)
                    ccall(:close, Cint, (Cint,), wfd_leak)
                end

                # Issue #56 (part 2): grandchildren escaping via setsid() must be killed on timeout
                setsid_bin = Sys.which("setsid")
                @test setsid_bin !== nothing
                if setsid_bin !== nothing
                    function _wait_pid_dead(pid::Int32)::Bool
                        for _ in 1:60
                            if ccall(:kill, Cint, (Cint, Cint), Cint(pid), Cint(0)) != Cint(0)
                                return true
                            end
                            stat_s = try
                                read("/proc/$(pid)/stat", String)
                            catch
                                return true
                            end
                            cu = codeunits(stat_s)
                            rp = findlast(==(UInt8(')')), cu)
                            if rp === nothing || (rp + 2 <= ncodeunits(stat_s) && (codeunit(stat_s, rp + 2) == UInt8('Z') || codeunit(stat_s, rp + 2) == UInt8('X')))
                                return true
                            end
                            ccall(:usleep, Cint, (UInt32,), UInt32(5_000))
                        end
                        return false
                    end

                    # 2a: direct setsid grandchild while wrapper waits
                    pidfile_2a = joinpath(td, "setsid_2a.pid")
                    write(stub, "#!/bin/sh\nsetsid sleep 10 >/dev/null 2>&1 &\necho \$! > \"\$STRATA_TEST_GCPID_FILE\"\nwait\n")
                    chmod(stub, 0o755)
                    withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                            "STRATA_TEST_GCPID_FILE" => pidfile_2a) do
                        t0 = time_ns()
                        res = platform_is_dark_mode(; timeout_ms = 200)
                        elapsed_s = Float64(time_ns() - t0) * 1e-9
                        @test res == false
                        @test elapsed_s < 1.0
                    end
                    @test isfile(pidfile_2a)
                    pid_2a = parse(Int32, strip(read(pidfile_2a, String)))
                    @test pid_2a > Int32(1)
                    dead_2a = false
                    try
                        dead_2a = _wait_pid_dead(pid_2a)
                        @test dead_2a
                    finally
                        dead_2a || ccall(:kill, Cint, (Cint, Cint), Cint(pid_2a), Cint(9))
                    end

                    # 2b: setsid grandchild with cleared environment (env -i) while wrapper waits
                    pidfile_2b = joinpath(td, "setsid_2b.pid")
                    write(stub, "#!/bin/sh\nSETSID_BIN=\"\$(command -v setsid)\"\nSLEEP_BIN=\"\$(command -v sleep)\"\nenv -i \"\$SETSID_BIN\" \"\$SLEEP_BIN\" 10 >/dev/null 2>&1 &\necho \$! > \"\$STRATA_TEST_GCPID_FILE\"\nwait\n")
                    chmod(stub, 0o755)
                    withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                            "STRATA_TEST_GCPID_FILE" => pidfile_2b) do
                        t0 = time_ns()
                        res = platform_is_dark_mode(; timeout_ms = 200)
                        elapsed_s = Float64(time_ns() - t0) * 1e-9
                        @test res == false
                        @test elapsed_s < 1.0
                    end
                    @test isfile(pidfile_2b)
                    pid_2b = parse(Int32, strip(read(pidfile_2b, String)))
                    @test pid_2b > Int32(1)
                    dead_2b = false
                    try
                        dead_2b = _wait_pid_dead(pid_2b)
                        @test dead_2b
                    finally
                        dead_2b || ccall(:kill, Cint, (Cint, Cint), Cint(pid_2b), Cint(9))
                    end

                    # 2c: double-forked setsid grandchild reparented to PID 1 / subreaper with stdout closed
                    pidfile_2c = joinpath(td, "setsid_2c.pid")
                    write(stub, "#!/bin/sh\n(setsid sleep 10 >/dev/null 2>&1 & echo \$! > \"\$STRATA_TEST_GCPID_FILE\")\nsleep 10\n")
                    chmod(stub, 0o755)
                    withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                            "STRATA_TEST_GCPID_FILE" => pidfile_2c) do
                        t0 = time_ns()
                        res = platform_is_dark_mode(; timeout_ms = 200)
                        elapsed_s = Float64(time_ns() - t0) * 1e-9
                        @test res == false
                        @test elapsed_s < 1.0
                    end
                    @test isfile(pidfile_2c)
                    pid_2c = parse(Int32, strip(read(pidfile_2c, String)))
                    @test pid_2c > Int32(1)
                    dead_2c = false
                    try
                        dead_2c = _wait_pid_dead(pid_2c)
                        @test dead_2c
                    finally
                        dead_2c || ccall(:kill, Cint, (Cint, Cint), Cint(pid_2c), Cint(9))
                    end

                    # 2d: setsid grandchild holding stdout pipe open after wrapper exits immediately
                    pidfile_2d = joinpath(td, "setsid_2d.pid")
                    write(stub, "#!/bin/sh\nsetsid sleep 10 &\necho \$! > \"\$STRATA_TEST_GCPID_FILE\"\n")
                    chmod(stub, 0o755)
                    withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                            "STRATA_TEST_GCPID_FILE" => pidfile_2d) do
                        t0 = time_ns()
                        res = platform_is_dark_mode(; timeout_ms = 200)
                        elapsed_s = Float64(time_ns() - t0) * 1e-9
                        @test res == false
                        @test elapsed_s < 1.0
                    end
                    @test isfile(pidfile_2d)
                    pid_2d = parse(Int32, strip(read(pidfile_2d, String)))
                    @test pid_2d > Int32(1)
                    dead_2d = false
                    try
                        dead_2d = _wait_pid_dead(pid_2d)
                        @test dead_2d
                    finally
                        dead_2d || ccall(:kill, Cint, (Cint, Cint), Cint(pid_2d), Cint(9))
                    end
                end

                # Issue #56 unit tests: _platform_make_pipe!, _platform_parse_proc_stat, _platform_env_scan_step
                rfd, wfd = Strata._platform_make_pipe!()
                @test rfd >= Cint(0) && wfd >= Cint(0)
                try
                    r_fdfl = ccall(:fcntl, Cint, (Cint, Cint, Cint...), rfd, Strata._PLATFORM_F_GETFD, Cint(0))
                    w_fdfl = ccall(:fcntl, Cint, (Cint, Cint, Cint...), wfd, Strata._PLATFORM_F_GETFD, Cint(0))
                    r_fl   = ccall(:fcntl, Cint, (Cint, Cint, Cint...), rfd, Strata._PLATFORM_F_GETFL, Cint(0))
                    w_fl   = ccall(:fcntl, Cint, (Cint, Cint, Cint...), wfd, Strata._PLATFORM_F_GETFL, Cint(0))
                    @test (r_fdfl & Strata._PLATFORM_FD_CLOEXEC) == Strata._PLATFORM_FD_CLOEXEC
                    @test (w_fdfl & Strata._PLATFORM_FD_CLOEXEC) == Strata._PLATFORM_FD_CLOEXEC
                    @test (r_fl & Strata.PLATFORM_O_NONBLOCK) == Strata.PLATFORM_O_NONBLOCK
                    @test (w_fl & Strata.PLATFORM_O_NONBLOCK) == Cint(0)
                finally
                    ccall(:close, Cint, (Cint,), rfd)
                    ccall(:close, Cint, (Cint,), wfd)
                end

                # Issue #85: pure predicate unit tests (no live kill() signals) +
                # unoptimized-IR CFG dominance check proving :kill is reachable solely
                # on the TRUE branch of _kill_tree_pid_ok(child_pid).
                @testset "_kill_tree_pid_ok predicate" begin
                    @test Strata._kill_tree_pid_ok(Cint(0)) == false
                    @test Strata._kill_tree_pid_ok(Cint(1)) == false
                    @test Strata._kill_tree_pid_ok(Cint(-1)) == false
                    @test Strata._kill_tree_pid_ok(typemin(Cint)) == false
                    @test Strata._kill_tree_pid_ok(Cint(2)) == true
                    @test Strata._kill_tree_pid_ok(typemax(Cint)) == true
                end

                @testset "kill_tree guard dominates all kill foreigncalls on TRUE branch" begin
                    ir = first(only(code_typed(Strata._platform_kill_tree_linux!, Tuple{Cint, Vector{UInt8}}; optimize = false)))
                    code = ir.code
                    n = length(code)

                    function _resolve_callee(ref)
                        if ref isa Core.SSAValue && 1 <= ref.id <= n
                            ref = code[ref.id]
                        end
                        ref isa Core.Const && (ref = ref.val)
                        return ref
                    end
                    _is_kill_fc(st) = st isa Expr && st.head === :foreigncall &&
                                      (let s = st.args[1]; (s isa QuoteNode ? s.value : s) === :kill end)
                    _is_arg2(x) = x == Core.SlotNumber(2) || x == Core.Argument(2)
                    _is_pid_pred(c) = (c isa GlobalRef && c.mod === Strata && c.name === :_kill_tree_pid_ok) ||
                                      c === Strata._kill_tree_pid_ok
                    _is_not_op(c) = (c isa GlobalRef && (c.name === :! || c.name === :not_int)) ||
                                    c === (!) || c === Base.not_int

                    slot_writes = Dict{Int, Int}()
                    for st in code
                        if st isa Expr && st.head === :(=) && length(st.args) >= 1 && st.args[1] isa Core.SlotNumber
                            sid = st.args[1].id
                            slot_writes[sid] = get(slot_writes, sid, 0) + 1
                        end
                    end
                    arg2_immutable = get(slot_writes, 2, 0) == 0

                    function _reach(pred_val::Bool)
                        ssa_val = Dict{Int, Bool}()
                        slot_val = Dict{Int, Bool}()
                        pred_pcs = Set{Int}()
                        function _eval_call(ex::Expr)
                            ex.head === :call && length(ex.args) == 2 || return (false, nothing)
                            callee = _resolve_callee(ex.args[1])
                            arg = ex.args[2]
                            if _is_pid_pred(callee) && arg2_immutable && _is_arg2(arg)
                                return (true, pred_val)
                            elseif _is_not_op(callee)
                                if arg isa Core.SSAValue && haskey(ssa_val, arg.id)
                                    return (false, !ssa_val[arg.id])
                                elseif arg isa Core.SlotNumber && haskey(slot_val, arg.id)
                                    return (false, !slot_val[arg.id])
                                elseif arg isa Bool
                                    return (false, !arg)
                                end
                            end
                            return (false, nothing)
                        end
                        for pc in 1:n
                            st = code[pc]
                            if st isa Expr && st.head === :call
                                is_p, v = _eval_call(st)
                                is_p && push!(pred_pcs, pc)
                                v !== nothing && (ssa_val[pc] = v)
                            elseif st isa Expr && st.head === :(=) && length(st.args) == 2 && st.args[1] isa Core.SlotNumber
                                sid = st.args[1].id
                                rhs = st.args[2]
                                v = nothing
                                if rhs isa Expr && rhs.head === :call
                                    is_p, v = _eval_call(rhs)
                                    is_p && push!(pred_pcs, pc)
                                elseif rhs isa Core.SSAValue && haskey(ssa_val, rhs.id)
                                    v = ssa_val[rhs.id]
                                end
                                if v !== nothing && get(slot_writes, sid, 0) == 1
                                    slot_val[sid] = v
                                    ssa_val[pc] = v
                                end
                            elseif st isa Core.SlotNumber && haskey(slot_val, st.id)
                                ssa_val[pc] = slot_val[st.id]
                            end
                        end

                        visited = falses(n)
                        queue = Int[1]
                        visited[1] = true
                        reaches_kill = false
                        reaches_pred = false
                        while !isempty(queue)
                            pc = popfirst!(queue)
                            st = code[pc]
                            pc in pred_pcs && (reaches_pred = true)
                            _is_kill_fc(st) && (reaches_kill = true)
                            succs = Int[]
                            if st isa Core.ReturnNode
                                # terminal
                            elseif st isa Core.GotoNode
                                push!(succs, st.label)
                            elseif st isa Core.GotoIfNot
                                cond = st.cond
                                cval = if cond isa Bool
                                    cond
                                elseif cond isa Core.SSAValue && haskey(ssa_val, cond.id)
                                    ssa_val[cond.id]
                                elseif cond isa Core.SlotNumber && haskey(slot_val, cond.id)
                                    slot_val[cond.id]
                                else
                                    nothing
                                end
                                if cval === true
                                    pc < n && push!(succs, pc + 1)
                                elseif cval === false
                                    push!(succs, st.dest)
                                else
                                    pc < n && push!(succs, pc + 1)
                                    push!(succs, st.dest)
                                end
                            elseif st isa Core.EnterNode
                                pc < n && push!(succs, pc + 1)
                                st.catch_dest > 0 && push!(succs, st.catch_dest)
                            else
                                pc < n && push!(succs, pc + 1)
                            end
                            for nxt in succs
                                if 1 <= nxt <= n && !visited[nxt]
                                    visited[nxt] = true
                                    push!(queue, nxt)
                                end
                            end
                        end
                        return (reaches_kill = reaches_kill, reaches_pred = reaches_pred)
                    end

                    rf = _reach(false)
                    rt = _reach(true)
                    @test rf.reaches_pred == true
                    @test rf.reaches_kill == false
                    @test rt.reaches_pred == true
                    @test rt.reaches_kill == true
                end

                stat_norm = Vector{UInt8}("1234 (sleep) S 100 101 102 0 -1 4194304 10 0 0 0 1 0 0 0 20 0 1 0 987654 1000 100")
                @test Strata._platform_parse_proc_stat(stat_norm, length(stat_norm)) == (true, Cint(100), Cint(101), Cint(102), UInt64(987654))
                stat_parens = Vector{UInt8}("5555 (my )weird( proc) R 200 201 202 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 424242 1000 100")
                @test Strata._platform_parse_proc_stat(stat_parens, length(stat_parens)) == (true, Cint(200), Cint(201), Cint(202), UInt64(424242))
                stat_bad = Vector{UInt8}("5555 no_parens S 1 2 3")
                @test Strata._platform_parse_proc_stat(stat_bad, length(stat_bad))[1] == false
                stat_short = Vector{UInt8}("5555 (x) S 1 2 3")
                @test Strata._platform_parse_proc_stat(stat_short, length(stat_short))[1] == false

                tag_ex = Vector{UInt8}("_STRATA_PROBE_TAG=1_2_3\0")
                tlen = length(tag_ex) - 1
                env_a = Vector{UInt8}("_STRATA_PROBE_TAG=1_2_3\0PATH=/bin\0")
                @test Strata._platform_env_scan_step(env_a, length(env_a), tag_ex, tlen, 0)[1] == true
                env_b = Vector{UInt8}("FOO=1\0_STRATA_PROBE_TAG=1_2_3\0BAR=2\0")
                @test Strata._platform_env_scan_step(env_b, length(env_b), tag_ex, tlen, 0)[1] == true
                env_c1 = Vector{UInt8}("FOO=1\0_STRATA_PROBE")
                env_c2 = Vector{UInt8}("_TAG=1_2_3\0BAR=2\0")
                f1, m1 = Strata._platform_env_scan_step(env_c1, length(env_c1), tag_ex, tlen, 0)
                @test !f1
                @test Strata._platform_env_scan_step(env_c2, length(env_c2), tag_ex, tlen, m1)[1] == true
                env_pre = Vector{UInt8}("_STRATA_PROBE_TAG=1_2_34\0")
                @test Strata._platform_env_scan_step(env_pre, length(env_pre), tag_ex, tlen, 0) == (false, 0)
                env_suf = Vector{UInt8}("X_STRATA_PROBE_TAG=1_2_3\0")
                @test Strata._platform_env_scan_step(env_suf, length(env_suf), tag_ex, tlen, 0) == (false, 0)

                # Missing gsettings must return false cleanly
                rm(stub; force = true)
                withenv("PATH" => td, "STRATA_THEME" => nothing, "GTK_THEME" => nothing) do
                    @test platform_is_dark_mode() == false
                end
            end

            @testset "platform_is_dark_mode mutation-hardening & exact max_bytes cap (#88)" begin
                function _wait_pid_dead_88(pid::Int32)::Bool
                    for _ in 1:80
                        if ccall(:kill, Cint, (Cint, Cint), Cint(pid), Cint(0)) != Cint(0)
                            return true
                        end
                        stat_s = try
                            read("/proc/$(pid)/stat", String)
                        catch
                            return true
                        end
                        cu = codeunits(stat_s)
                        rp = findlast(==(UInt8(')')), cu)
                        if rp === nothing || (rp + 2 <= ncodeunits(stat_s) &&
                           (codeunit(stat_s, rp + 2) == UInt8('Z') || codeunit(stat_s, rp + 2) == UInt8('X')))
                            return true
                        end
                        ccall(:usleep, Cint, (UInt32,), UInt32(5_000))
                    end
                    return false
                end

                function _pid_stat_state_88(pid::Int32)::UInt8
                    stat_s = try
                        read("/proc/$(pid)/stat", String)
                    catch
                        return UInt8(0)
                    end
                    cu = codeunits(stat_s)
                    rp = findlast(==(UInt8(')')), cu)
                    (rp === nothing || rp + 2 > ncodeunits(stat_s)) && return UInt8(0)
                    return codeunit(stat_s, rp + 2)
                end

                mktempdir() do td
                    stub = joinpath(td, "gsettings")
                    orig_path = get(ENV, "PATH", "")
                    new_path = isempty(orig_path) ? td : (td * ":" * orig_path)

                    # 1. Exact max_bytes cap boundary (fails on master, passes after fix)
                    @test Strata._platform_popen_read_timeout("printf '%063d' 0", 500; max_bytes = 64) == "0"^63
                    @test Strata._platform_popen_read_timeout("printf '%064d' 0", 500; max_bytes = 64) == "0"^64
                    @test Strata._platform_popen_read_timeout("printf '%065d' 0", 500; max_bytes = 64) == ""
                    @test Strata._platform_popen_read_timeout("printf '%0512d' 0", 500) == "0"^512
                    @test Strata._platform_popen_read_timeout("printf '%0513d' 0", 500) == ""
                    @test Strata._platform_popen_read_timeout("printf '%04096d' 0", 500; max_bytes = 4096) == "0"^4096
                    @test Strata._platform_popen_read_timeout("printf '%04097d' 0", 500; max_bytes = 4096) == ""

                    chunk_sh = joinpath(td, "chunk64.sh")
                    write(chunk_sh, "#!/bin/sh\nprintf '%032d' 0\nsleep 0.02\nprintf '%032d' 0\n")
                    chmod(chunk_sh, 0o755)
                    @test Strata._platform_popen_read_timeout(chunk_sh, 500; max_bytes = 64) == "0"^64

                    hang_sh = joinpath(td, "hang64.sh")
                    write(hang_sh, "#!/bin/sh\nprintf '%064d' 0\nsleep 3\n")
                    chmod(hang_sh, 0o755)
                    t0_hang = time_ns()
                    @test Strata._platform_popen_read_timeout(hang_sh, 80; max_bytes = 64) == ""
                    @test Float64(time_ns() - t0_hang) * 1e-9 < 0.8

                    pad_499 = repeat("x", 499) # 499 + length("'prefer-dark'") == 512
                    write(stub, "#!/bin/sh\nprintf '%s%s' '" * pad_499 * "' \"'prefer-dark'\"\n")
                    chmod(stub, 0o755)
                    withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing) do
                        @test platform_is_dark_mode(; timeout_ms = 500) == true
                    end

                    setsid_bin = Sys.which("setsid")
                    @test setsid_bin !== nothing
                    if setsid_bin !== nothing
                        # 2. Blast-radius decoys (kills m12: mark every candidate process)
                        d1_pidfile = joinpath(td, "decoy1.pid")
                        d2_pidfile = joinpath(td, "decoy2.pid")
                        d3_pidfile = joinpath(td, "decoy3.pid")
                        d4_pidfile = joinpath(td, "decoy4.pid")
                        esc_pidfile = joinpath(td, "probe_esc.pid")

                        write(stub, "#!/bin/sh\nsetsid sleep 10 </dev/null >/dev/null 2>&1 &\necho \$! > \"\$STRATA_TEST_GCPID_FILE\"\nwait\n")
                        chmod(stub, 0o755)

                        launchers = Base.Process[]
                        decoy_pidfiles = [d1_pidfile, d2_pidfile, d3_pidfile, d4_pidfile]
                        try
                            # Decoy 1: unrelated setsid process started just before probe
                            push!(launchers, run(`sh -c 'setsid sleep 10 </dev/null >/dev/null 2>&1 & echo $! > "$1"' _ $d1_pidfile`; wait = false))
                            for _ in 1:40
                                isfile(d1_pidfile) && break
                                ccall(:usleep, Cint, (UInt32,), UInt32(5_000))
                            end
                            # Decoys 2-4: started 40ms later so starttime >= min_start during /proc scan
                            push!(launchers, run(`sh -c 'sleep 0.04; setsid sleep 10 </dev/null >/dev/null 2>&1 & echo $! > "$1"' _ $d2_pidfile`; wait = false))
                            push!(launchers, run(`sh -c 'sleep 0.04; env _STRATA_PROBE_TAG=999999_0_0 setsid sleep 10 </dev/null >/dev/null 2>&1 & echo $! > "$1"' _ $d3_pidfile`; wait = false))
                            push!(launchers, run(`sh -c 'sleep 0.04; env -i "$(command -v sleep)" 10 </dev/null >/dev/null 2>&1 & echo $! > "$1"' _ $d4_pidfile`; wait = false))

                            withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                                    "STRATA_TEST_GCPID_FILE" => esc_pidfile) do
                                res = platform_is_dark_mode(; timeout_ms = 250)
                                @test res == false
                            end

                            @test isfile(esc_pidfile)
                            esc_pid = parse(Int32, strip(read(esc_pidfile, String)))
                            @test esc_pid > Int32(1)
                            @test _wait_pid_dead_88(esc_pid)

                            for pf in decoy_pidfiles
                                for _ in 1:40
                                    isfile(pf) && break
                                    ccall(:usleep, Cint, (UInt32,), UInt32(5_000))
                                end
                                @test isfile(pf)
                                dpid = parse(Int32, strip(read(pf, String)))
                                @test dpid > Int32(1)
                                @test ccall(:kill, Cint, (Cint, Cint), Cint(dpid), Cint(0)) == Cint(0)
                                st_ch = _pid_stat_state_88(dpid)
                                @test st_ch != UInt8(0) && st_ch != UInt8('Z') && st_ch != UInt8('X') && st_ch != UInt8('T') && st_ch != UInt8('t')
                            end
                        finally
                            for pf in vcat([esc_pidfile], decoy_pidfiles)
                                if isfile(pf)
                                    dpid = tryparse(Int32, strip(read(pf, String)))
                                    if dpid !== nothing && dpid > Int32(1)
                                        ccall(:kill, Cint, (Cint, Cint), Cint(dpid), Cint(9))
                                    end
                                end
                            end
                            for p in launchers
                                try
                                    wait(p)
                                catch
                                end
                            end
                        end

                        # 3. Transitive closure (kills m11: no transitive closure)
                        pidfile_m11 = joinpath(td, "m11.pid")
                        write(stub, "#!/bin/sh\nSETSID_BIN=\"\$(command -v setsid)\"\nSLEEP_BIN=\"\$(command -v sleep)\"\nsetsid sh -c 'env -i \"\$1\" \"\$2\" 10 </dev/null >/dev/null 2>&1 & echo \$! > \"\$3\"; wait' _ \"\$SETSID_BIN\" \"\$SLEEP_BIN\" \"\$STRATA_TEST_GCPID_FILE\" </dev/null >/dev/null 2>&1 &\nwait\n")
                        chmod(stub, 0o755)
                        withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                                "STRATA_TEST_GCPID_FILE" => pidfile_m11) do
                            res = platform_is_dark_mode(; timeout_ms = 200)
                            @test res == false
                        end
                        @test isfile(pidfile_m11)
                        pid_m11 = parse(Int32, strip(read(pidfile_m11, String)))
                        @test pid_m11 > Int32(1)
                        dead_m11 = false
                        try
                            dead_m11 = _wait_pid_dead_88(pid_m11)
                            @test dead_m11
                        finally
                            dead_m11 || ccall(:kill, Cint, (Cint, Cint), Cint(pid_m11), Cint(9))
                        end

                        # 4. Individual escapee SIGKILL (kills m14: do not signal individual escapees)
                        pidfile_m14 = joinpath(td, "m14.pid")
                        write(stub, "#!/bin/sh\nsetsid sh -c 'sleep 10 </dev/null >/dev/null 2>&1 & echo \$! > \"\$1\"' _ \"\$STRATA_TEST_GCPID_FILE\" </dev/null >/dev/null 2>&1\nsleep 10\n")
                        chmod(stub, 0o755)
                        withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                                "STRATA_TEST_GCPID_FILE" => pidfile_m14) do
                            res = platform_is_dark_mode(; timeout_ms = 200)
                            @test res == false
                        end
                        @test isfile(pidfile_m14)
                        pid_m14 = parse(Int32, strip(read(pidfile_m14, String)))
                        @test pid_m14 > Int32(1)
                        dead_m14 = false
                        try
                            dead_m14 = _wait_pid_dead_88(pid_m14)
                            @test dead_m14
                        finally
                            dead_m14 || ccall(:kill, Cint, (Cint, Cint), Cint(pid_m14), Cint(9))
                        end

                        # 5 & 6. Second pass (m10) and SIGSTOP freeze (m04)
                        cc_bin = something(Sys.which("cc"), Sys.which("gcc"), Sys.which("clang"), Some(nothing))
                        if cc_bin !== nothing
                            # 5. Second pass (kills m10: single pass instead of 2)
                            m10_c = joinpath(td, "m10_forker.c")
                            m10_bin = joinpath(td, "m10_forker")
                            write(m10_c, """
                            #include <fcntl.h>
                            #include <stdio.h>
                            #include <stdlib.h>
                            #include <string.h>
                            #include <sys/types.h>
                            #include <time.h>
                            #include <unistd.h>

                            static long long now_ms(void) {
                                struct timespec ts;
                                clock_gettime(CLOCK_MONOTONIC, &ts);
                                return (long long)ts.tv_sec * 1000LL + ts.tv_nsec / 1000000LL;
                            }

                            static void log_pid(int fd, pid_t p) {
                                char buf[32];
                                int n = snprintf(buf, sizeof(buf), "%d\\n", (int)p);
                                if (n > 0) {
                                    ssize_t wr = write(fd, buf, (size_t)n);
                                    (void)wr;
                                }
                            }

                            static char proc_state(const char *stat_path) {
                                int fd = open(stat_path, O_RDONLY);
                                if (fd < 0) return 0;
                                char buf[512];
                                ssize_t n = read(fd, buf, sizeof(buf) - 1);
                                close(fd);
                                if (n <= 0) return 0;
                                buf[n] = '\\0';
                                char *rp = strrchr(buf, ')');
                                if (!rp || rp[1] != ' ' || rp[2] == '\\0') return 0;
                                return rp[2];
                            }

                            int main(int argc, char **argv) {
                                if (argc < 3) return 1;
                                setsid();
                                char stat_path[64];
                                snprintf(stat_path, sizeof(stat_path), "/proc/%s/stat", argv[1]);
                                int log_fd = open(argv[2], O_WRONLY | O_CREAT | O_APPEND, 0644);
                                if (log_fd < 0) return 1;
                                log_pid(log_fd, getpid());

                                long long t0 = now_ms();
                                int total = 0;
                                int in_burst = 0;
                                while (total < 60 && (now_ms() - t0) < 250) {
                                    if (!in_burst) {
                                        char st = proc_state(stat_path);
                                        if (st == 'T' || (now_ms() - t0) >= 45) in_burst = 1;
                                    }
                                    pid_t p = fork();
                                    if (p == 0) {
                                        setsid();
                                        log_pid(log_fd, getpid());
                                        close(log_fd);
                                        sleep(10);
                                        _exit(0);
                                    }
                                    total++;
                                    usleep(in_burst ? 150 : 4000);
                                }
                                close(log_fd);
                                sleep(10);
                                return 0;
                            }
                            """)
                            run(`$cc_bin -O2 $m10_c -o $m10_bin`)

                            pidfile_m10 = joinpath(td, "m10.pids")
                            write(stub, "#!/bin/sh\n\"" * m10_bin * "\" \"\$\$\" \"\$STRATA_TEST_GCPID_FILE\" >/dev/null 2>&1 &\nwait\n")
                            chmod(stub, 0o755)
                            withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                                    "STRATA_TEST_GCPID_FILE" => pidfile_m10) do
                                res = platform_is_dark_mode(; timeout_ms = 60)
                                @test res == false
                            end
                            @test isfile(pidfile_m10)
                            pids_m10 = Int32[]
                            for ln in eachline(pidfile_m10)
                                v = tryparse(Int32, strip(ln))
                                v !== nothing && v > Int32(1) && push!(pids_m10, v)
                            end
                            @test !isempty(pids_m10)
                            try
                                for p in pids_m10
                                    @test _wait_pid_dead_88(p)
                                end
                            finally
                                for p in pids_m10
                                    ccall(:kill, Cint, (Cint, Cint), Cint(p), Cint(9))
                                end
                            end

                            # 6. SIGSTOP freeze (kills m04: remove the SIGSTOP freeze)
                            m04_c = joinpath(td, "m04_forker.c")
                            m04_bin = joinpath(td, "m04_forker")
                            write(m04_c, """
                            #include <fcntl.h>
                            #include <stdio.h>
                            #include <string.h>
                            #include <sys/types.h>
                            #include <unistd.h>

                            extern char **environ;

                            static void log_pid(int fd, pid_t p) {
                                char buf[32];
                                int n = snprintf(buf, sizeof(buf), "%d\\n", (int)p);
                                if (n > 0) {
                                    ssize_t wr = write(fd, buf, (size_t)n);
                                    (void)wr;
                                }
                            }

                            int main(int argc, char **argv) {
                                if (argc < 2) return 1;
                                char *tag_entry = NULL;
                                if (environ) {
                                    for (char **e = environ; *e != NULL; e++) {
                                        if (strncmp(*e, "_STRATA_PROBE_TAG=", 18) == 0) {
                                            tag_entry = *e;
                                            break;
                                        }
                                    }
                                }
                                int log_fd = open(argv[1], O_WRONLY | O_CREAT | O_APPEND, 0644);
                                if (log_fd < 0) return 1;

                                for (int i = 0; i < 100; i++) {
                                    pid_t p = fork();
                                    if (p == 0) {
                                        if (tag_entry) {
                                            memset(tag_entry, 'X', strlen(tag_entry));
                                        }
                                        setsid();
                                        log_pid(log_fd, getpid());
                                        close(log_fd);
                                        sleep(10);
                                        _exit(0);
                                    }
                                    usleep(i < 14 ? 3000 : 250);
                                }
                                close(log_fd);
                                sleep(10);
                                return 0;
                            }
                            """)
                            run(`$cc_bin -O2 $m04_c -o $m04_bin`)

                            pidfile_m04 = joinpath(td, "m04.pids")
                            write(stub, "#!/bin/sh\nexec \"" * m04_bin * "\" \"\$STRATA_TEST_GCPID_FILE\" >/dev/null 2>&1\n")
                            chmod(stub, 0o755)
                            withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                                    "STRATA_TEST_GCPID_FILE" => pidfile_m04) do
                                res = platform_is_dark_mode(; timeout_ms = 50)
                                @test res == false
                            end
                            @test isfile(pidfile_m04)
                            pids_m04 = Int32[]
                            for ln in eachline(pidfile_m04)
                                v = tryparse(Int32, strip(ln))
                                v !== nothing && v > Int32(1) && push!(pids_m04, v)
                            end
                            @test !isempty(pids_m04)
                            try
                                for p in pids_m04
                                    @test _wait_pid_dead_88(p)
                                end
                            finally
                                for p in pids_m04
                                    ccall(:kill, Cint, (Cint, Cint), Cint(p), Cint(9))
                                end
                            end
                        end
                    end
                end
            end
        elseif Sys.iswindows()
            ok_miss, v_miss = Strata._platform_win_reg_dword("Software\\StrataNonExistentKey_XYZ", "NoSuchValue")
            @test !ok_miss && v_miss == UInt32(0)
            ok_reg, v_reg = Strata._platform_win_reg_dword(
                "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                "AppsUseLightTheme"
            )
            withenv("STRATA_THEME" => nothing, "GTK_THEME" => nothing) do
                @test platform_is_dark_mode() == (ok_reg && v_reg == UInt32(0))
            end
        end

        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(platform_is_dark_mode, ())
            assert_zero_dynamic_dispatch(Core.kwcall, (NamedTuple{(:timeout_ms,), Tuple{Int}}, typeof(platform_is_dark_mode)))
            assert_zero_dynamic_dispatch(Strata._platform_popen_read_timeout, (String, Int))
            assert_zero_dynamic_dispatch(Strata._platform_make_pipe!, ())
            assert_zero_dynamic_dispatch(Strata._platform_make_probe_tag, ())
            assert_zero_dynamic_dispatch(Strata._platform_parse_proc_stat, (Vector{UInt8}, Int))
            assert_zero_dynamic_dispatch(Strata._kill_tree_pid_ok, (Cint,))
            assert_zero_dynamic_dispatch(Strata._platform_kill_tree_linux!, (Cint, Vector{UInt8}))
            assert_zero_dynamic_dispatch(Strata._platform_reap_or_kill!, (Cint, Bool, UInt64, Vector{UInt8}))
            assert_zero_dynamic_dispatch(Strata._set_nonblock!, (Cint,))
        end

        plat_src = read(joinpath(@__DIR__, "..", "src", "platform.jl"), String)
        @test !occursin("read(`gsettings", plat_src)
        @test !occursin("read(`defaults", plat_src)
    end

    @testset "platform_is_dark_mode /proc scan time budget (#86)" begin
        @test isdefined(Strata, :_PLATFORM_PROC_SCAN_BUDGET_NS)
        @test Strata._PLATFORM_PROC_SCAN_BUDGET_NS == UInt64(20_000_000)

        if Sys.islinux() && Sys.WORD_SIZE == 64
            cts = code_typed(Strata._platform_kill_tree_linux!, (Cint, Vector{UInt8}); optimize = true)
            @test length(cts) == 1
            ir, _ = cts[1]
            fc_indices(sym_name::Symbol) = [
                i for (i, st) in enumerate(ir.code)
                if st isa Expr && st.head === :foreigncall &&
                   ((st.args[1] isa QuoteNode ? st.args[1].value : st.args[1]) === sym_name)
            ]
            hrtime_idxs = fc_indices(:jl_hrtime)
            opendir_idxs = fc_indices(:opendir)
            readdir_idxs = fc_indices(:readdir)
            closedir_idxs = fc_indices(:closedir)
            usleep_idxs = fc_indices(:usleep)
            @test length(hrtime_idxs) >= 4
            @test !isempty(opendir_idxs) && !isempty(readdir_idxs) && !isempty(closedir_idxs)
            @test any(i -> opendir_idxs[1] < i < closedir_idxs[1], hrtime_idxs)
            @test !isempty(usleep_idxs)
            @test any(i -> closedir_idxs[1] < i < usleep_idxs[1], hrtime_idxs)

            resolve_ir_const(x) = (x isa GlobalRef && isdefined(x.mod, x.name)) ? getfield(x.mod, x.name) : x
            hr_start_ssa = !isempty(hrtime_idxs) ? Core.SSAValue(hrtime_idxs[1]) : nothing
            has_budget_deadline_add = hr_start_ssa !== nothing && any(ir.code) do st
                st isa Expr && st.head === :call && length(st.args) == 3 &&
                    resolve_ir_const(st.args[1]) === Base.add_int &&
                    ((st.args[2] == hr_start_ssa && resolve_ir_const(st.args[3]) === Strata._PLATFORM_PROC_SCAN_BUDGET_NS) ||
                     (st.args[3] == hr_start_ssa && resolve_ir_const(st.args[2]) === Strata._PLATFORM_PROC_SCAN_BUDGET_NS))
            end
            @test has_budget_deadline_add

            if @isdefined(assert_zero_dynamic_dispatch)
                assert_zero_dynamic_dispatch(Strata._platform_kill_tree_linux_scan!, (Cint, Vector{UInt8}, UInt64))
                assert_zero_dynamic_dispatch(Strata._platform_kill_tree_linux!, (Cint, Vector{UInt8}))
                assert_zero_dynamic_dispatch(Strata._platform_kill_tree_linux!, (Cint, Vector{UInt8}, UInt64))
            end

            setsid_bin = Sys.which("setsid")
            if setsid_bin !== nothing
                function _budget_is_pid_dead(pid::Int32)::Bool
                    ccall(:kill, Cint, (Cint, Cint), Cint(pid), Cint(0)) != Cint(0) && return true
                    stat_s = try
                        read("/proc/$(pid)/stat", String)
                    catch
                        return true
                    end
                    cu = codeunits(stat_s)
                    rp = findlast(==(UInt8(')')), cu)
                    return rp === nothing ||
                           (rp + 2 <= ncodeunits(stat_s) &&
                            (codeunit(stat_s, rp + 2) == UInt8('Z') || codeunit(stat_s, rp + 2) == UInt8('X')))
                end

                function _budget_wait_pid_dead(pid::Int32)::Bool
                    for _ in 1:60
                        _budget_is_pid_dead(pid) && return true
                        ccall(:usleep, Cint, (UInt32,), UInt32(5_000))
                    end
                    return false
                end

                function _budget_has_open_proc_fd()::Bool
                    for f in readdir("/proc/self/fd")
                        target = try
                            readlink("/proc/self/fd/$f")
                        catch
                            ""
                        end
                        target == "/proc" && return true
                    end
                    return false
                end

                function _budget_read_pgrp_sid(pid::Int32)::Tuple{Bool, Int32, Int32}
                    stat_s = try
                        read("/proc/$(pid)/stat", String)
                    catch
                        return (false, Int32(0), Int32(0))
                    end
                    buf = Vector{UInt8}(codeunits(stat_s))
                    ok, _, pgrp, sid, _ = Strata._platform_parse_proc_stat(buf, length(buf))
                    return (ok, Int32(pgrp), Int32(sid))
                end

                function _spawn_budget_tree(td::String, tag_kv::String)
                    child_pf = joinpath(td, "child.pid")
                    pgrp_pf = joinpath(td, "pgrp.pid")
                    esc_pf = joinpath(td, "esc.pid")
                    sh_script = """
                    echo \$\$ > "\$STRATA_B_CHILD.tmp" && mv "\$STRATA_B_CHILD.tmp" "\$STRATA_B_CHILD"
                    sleep 30 &
                    echo \$! > "\$STRATA_B_PGRP.tmp" && mv "\$STRATA_B_PGRP.tmp" "\$STRATA_B_PGRP"
                    setsid sleep 30 >/dev/null 2>&1 &
                    echo \$! > "\$STRATA_B_ESC.tmp" && mv "\$STRATA_B_ESC.tmp" "\$STRATA_B_ESC"
                    wait
                    """
                    env = copy(ENV)
                    env["_STRATA_PROBE_TAG"] = tag_kv
                    env["STRATA_B_CHILD"] = child_pf
                    env["STRATA_B_PGRP"] = pgrp_pf
                    env["STRATA_B_ESC"] = esc_pf
                    cmd = setenv(`$setsid_bin /bin/sh -c $sh_script`, env)
                    proc = run(pipeline(cmd; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                    my_pgrp = Int32(ccall(:getpgrp, Cint, ()))
                    child_pid = Int32(0)
                    pgrp_pid = Int32(0)
                    esc_pid = Int32(0)
                    for _ in 1:400
                        if isfile(child_pf) && isfile(pgrp_pf) && isfile(esc_pf)
                            child_pid = parse(Int32, strip(read(child_pf, String)))
                            pgrp_pid = parse(Int32, strip(read(pgrp_pf, String)))
                            esc_pid = parse(Int32, strip(read(esc_pf, String)))
                            ok_c, c_pg, _ = _budget_read_pgrp_sid(child_pid)
                            ok_e, e_pg, e_sid = _budget_read_pgrp_sid(esc_pid)
                            if ok_c && ok_e && c_pg == child_pid && c_pg != my_pgrp &&
                               e_pg != child_pid && e_sid != child_pid
                                break
                            end
                        end
                        ccall(:usleep, Cint, (UInt32,), UInt32(5_000))
                    end
                    return (proc, child_pid, pgrp_pid, esc_pid)
                end

                function _cleanup_budget_tree(proc, pids...)
                    for p in pids
                        p > Int32(1) && ccall(:kill, Cint, (Cint, Cint), Cint(p), Cint(9))
                    end
                    try
                        wait(proc)
                    catch
                    end
                end

                # Subtest A: 0 ns budget bypasses /proc scan and falls back to kill(-pgid)
                mktempdir() do td
                    tag_kv = "budget_a_$(getpid())_$(time_ns())"
                    tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=" * tag_kv * "\0")
                    proc, child_pid, pgrp_pid, esc_pid = _spawn_budget_tree(td, tag_kv)
                    try
                        @test child_pid > Int32(1) && pgrp_pid > Int32(1) && esc_pid > Int32(1)
                        t0 = time_ns()
                        Strata._platform_kill_tree_linux!(Cint(child_pid), tag_buf, UInt64(0))
                        elapsed_ms = Float64(time_ns() - t0) * 1e-6
                        @test elapsed_ms < 50.0
                        @test _budget_wait_pid_dead(child_pid)
                        @test _budget_wait_pid_dead(pgrp_pid)
                        @test !_budget_is_pid_dead(esc_pid)
                    finally
                        _cleanup_budget_tree(proc, child_pid, pgrp_pid, esc_pid)
                    end
                end

                # Subtest B: 1 ns non-zero budget expires immediately, never leaves child SIGSTOPped
                mktempdir() do td
                    tag_kv = "budget_b_$(getpid())_$(time_ns())"
                    tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=" * tag_kv * "\0")
                    proc, child_pid, pgrp_pid, esc_pid = _spawn_budget_tree(td, tag_kv)
                    try
                        @test child_pid > Int32(1) && pgrp_pid > Int32(1) && esc_pid > Int32(1)
                        Strata._platform_kill_tree_linux!(Cint(child_pid), tag_buf, UInt64(1))
                        @test _budget_wait_pid_dead(child_pid)
                        @test _budget_wait_pid_dead(pgrp_pid)
                        @test !_budget_is_pid_dead(esc_pid)
                    finally
                        _cleanup_budget_tree(proc, child_pid, pgrp_pid, esc_pid)
                    end
                end

                # Subtest C: tight 0.25 ms budget breaks mid-scan and closes /proc dir fd cleanly
                mktempdir() do td
                    tag_kv = "budget_c_$(getpid())_$(time_ns())"
                    tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=" * tag_kv * "\0")
                    proc, child_pid, pgrp_pid, esc_pid = _spawn_budget_tree(td, tag_kv)
                    try
                        @test child_pid > Int32(1) && pgrp_pid > Int32(1) && esc_pid > Int32(1)
                        Strata._platform_kill_tree_linux!(Cint(child_pid), tag_buf, UInt64(250_000))
                        @test _budget_wait_pid_dead(child_pid)
                        @test _budget_wait_pid_dead(pgrp_pid)
                        @test !_budget_has_open_proc_fd()
                    finally
                        _cleanup_budget_tree(proc, child_pid, pgrp_pid, esc_pid)
                    end
                end

                # Subtest D: typemax(UInt64) saturates deadline without UInt64 wrap-around
                mktempdir() do td
                    tag_kv = "budget_d_$(getpid())_$(time_ns())"
                    tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=" * tag_kv * "\0")
                    proc, child_pid, pgrp_pid, esc_pid = _spawn_budget_tree(td, tag_kv)
                    try
                        @test child_pid > Int32(1) && pgrp_pid > Int32(1) && esc_pid > Int32(1)
                        Strata._platform_kill_tree_linux!(Cint(child_pid), tag_buf, typemax(UInt64))
                        @test _budget_wait_pid_dead(child_pid)
                        @test _budget_wait_pid_dead(pgrp_pid)
                        @test _budget_wait_pid_dead(esc_pid)
                    finally
                        _cleanup_budget_tree(proc, child_pid, pgrp_pid, esc_pid)
                    end
                end

                # Subtest E: 2-arg default wrapper forwards _PLATFORM_PROC_SCAN_BUDGET_NS and kills full tree
                mktempdir() do td
                    tag_kv = "budget_e_$(getpid())_$(time_ns())"
                    tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=" * tag_kv * "\0")
                    proc, child_pid, pgrp_pid, esc_pid = _spawn_budget_tree(td, tag_kv)
                    try
                        @test child_pid > Int32(1) && pgrp_pid > Int32(1) && esc_pid > Int32(1)
                        Strata._platform_kill_tree_linux!(Cint(child_pid), tag_buf)
                        @test _budget_wait_pid_dead(child_pid)
                        @test _budget_wait_pid_dead(pgrp_pid)
                        @test _budget_wait_pid_dead(esc_pid)
                        @test !_budget_has_open_proc_fd()
                    finally
                        _cleanup_budget_tree(proc, child_pid, pgrp_pid, esc_pid)
                    end
                end
            end
        end
    end

    @testset "Pending zombie reap after post-SIGKILL grace expiry (#54)" begin
        @test Strata._PLATFORM_PENDING_REAP_CAP == 64
        @test Strata._PLATFORM_KILL_REAP_GRACE_NS == UInt64(100_000_000)

        reg0 = Strata._PlatformPendingReap(0)
        @test length(reg0.pids) == 1
        @test (@atomic reg0.count) == Int32(0)
        @test (@atomic reg0.busy) == UInt32(0)
        @test (@atomic reg0.reaped_total) == UInt64(0)
        @test (@atomic reg0.dropped_total) == UInt64(0)

        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(Strata._platform_pending_try_acquire!, (Strata._PlatformPendingReap,))
            assert_zero_dynamic_dispatch(Strata._platform_pending_release!, (Strata._PlatformPendingReap,))
            assert_zero_dynamic_dispatch(Strata._platform_waitpid_nowait, (Cint,))
            assert_zero_dynamic_dispatch(Strata._platform_pending_reap_sweep_locked!, (Strata._PlatformPendingReap,))
            assert_zero_dynamic_dispatch(Strata._platform_reap_pending_slow!, (Strata._PlatformPendingReap,))
            assert_zero_dynamic_dispatch(Strata._platform_reap_pending!, ())
            assert_zero_dynamic_dispatch(Strata._platform_reap_pending!, (Strata._PlatformPendingReap,))
            assert_zero_dynamic_dispatch(Strata._platform_pending_reap_push!, (Cint, Strata._PlatformPendingReap))
            assert_zero_dynamic_dispatch(Strata._platform_reap_or_record!, (Cint, UInt64, Strata._PlatformPendingReap))
            assert_zero_dynamic_dispatch(Strata._platform_reap_or_kill!, (Cint, Bool, UInt64, Vector{UInt8}))
            assert_zero_dynamic_dispatch(wm_poll_events!, (WindowManager,))
            assert_zero_dynamic_dispatch(wm_destroy!, (WindowManager,))
        end

        if !Sys.iswindows()
            # Verify _platform_reap_or_kill! routes post-SIGKILL reap through _platform_reap_or_record!
            # with _PLATFORM_KILL_REAP_GRACE_NS (red without fix).
            cts_rok = code_typed(Strata._platform_reap_or_kill!, (Cint, Bool, UInt64, Vector{UInt8}); optimize = false)
            @test length(cts_rok) == 1
            ir_rok, _ = cts_rok[1]
            has_record_call = any(ir_rok.code) do st
                (st isa GlobalRef && st.name === :_platform_reap_or_record!) ||
                (st isa Expr && (st.head === :call || st.head === :invoke) &&
                 any(a -> a isa GlobalRef && a.name === :_platform_reap_or_record!, st.args))
            end
            @test has_record_call

            function _spawn_pipe_blocked_child_54()::Tuple{Cint, Cint}
                fds = Vector{Cint}(undef, 2)
                rc = if Sys.islinux()
                    GC.@preserve fds ccall(:pipe2, Cint, (Ptr{Cint}, Cint), pointer(fds), Strata._PLATFORM_O_CLOEXEC)
                else
                    GC.@preserve fds ccall(:pipe, Cint, (Ptr{Cint},), pointer(fds))
                end
                rc == Cint(0) || error("pipe failed")
                rfd, wfd = fds[1], fds[2]
                if !Sys.islinux()
                    Strata._platform_set_cloexec!(rfd)
                    Strata._platform_set_cloexec!(wfd)
                end
                fa = zeros(UInt64, Strata._PLATFORM_SPAWN_U64S)
                attr = zeros(UInt64, Strata._PLATFORM_SPAWN_U64S)
                pid_buf = Cint[Cint(0)]
                sh = "/bin/sh"
                fl = "-c"
                cmd = "read _"
                argv = Ptr{UInt8}[pointer(sh), pointer(fl), pointer(cmd), C_NULL]
                GC.@preserve fa attr pid_buf sh fl cmd argv begin
                    pfa = pointer(fa)
                    pattr = pointer(attr)
                    ccall(:posix_spawn_file_actions_init, Cint, (Ptr{UInt64},), pfa) == Cint(0) || error("fa_init failed")
                    ccall(:posix_spawnattr_init, Cint, (Ptr{UInt64},), pattr) == Cint(0) || error("attr_init failed")
                    try
                        ccall(:posix_spawn_file_actions_adddup2, Cint, (Ptr{UInt64}, Cint, Cint), pfa, rfd, Cint(0)) == Cint(0) || error("adddup2 failed")
                        rfd > Cint(2) && ccall(:posix_spawn_file_actions_addclose, Cint, (Ptr{UInt64}, Cint), pfa, rfd)
                        wfd > Cint(2) && ccall(:posix_spawn_file_actions_addclose, Cint, (Ptr{UInt64}, Cint), pfa, wfd)
                        Strata._platform_addopen_devnull!(pfa, Cint(1), Strata._PLATFORM_O_WRONLY)
                        Strata._platform_addopen_devnull!(pfa, Cint(2), Strata._PLATFORM_O_WRONLY)
                        rc_sp = ccall(:posix_spawn, Cint,
                                      (Ptr{Cint}, Cstring, Ptr{UInt64}, Ptr{UInt64}, Ptr{Ptr{UInt8}}, Ptr{Ptr{UInt8}}),
                                      pointer(pid_buf), sh, pfa, pattr, pointer(argv), Strata._platform_environ_ptr())
                        rc_sp == Cint(0) || error("posix_spawn failed: $rc_sp")
                    finally
                        ccall(:posix_spawnattr_destroy, Cint, (Ptr{UInt64},), pattr)
                        ccall(:posix_spawn_file_actions_destroy, Cint, (Ptr{UInt64},), pfa)
                    end
                end
                ccall(:close, Cint, (Cint,), rfd)
                return (pid_buf[1], wfd)
            end

            function _proc_stat_state_54(pid::Cint)::UInt8
                stat_s = try
                    read("/proc/$(pid)/stat", String)
                catch
                    return 0x00
                end
                cu = codeunits(stat_s)
                rp = findlast(==(UInt8(')')), cu)
                rp === nothing && return 0x00
                idx = rp + 2
                return idx <= length(cu) ? cu[idx] : 0x00
            end

            function _wait_proc_state_54(pid::Cint, target::UInt8)::Bool
                for _ in 1:400
                    _proc_stat_state_54(pid) == target && return true
                    ccall(:usleep, Cint, (UInt32,), UInt32(5_000))
                end
                return false
            end

            function _cleanup_child_54(pid::Cint, wfd::Cint)
                wfd >= Cint(0) && ccall(:close, Cint, (Cint,), wfd)
                if pid > Cint(1)
                    ccall(:kill, Cint, (Cint, Cint), pid, Cint(18)) # SIGCONT
                    ccall(:kill, Cint, (Cint, Cint), pid, Strata._PLATFORM_SIGKILL)
                    for _ in 1:200
                        wp = ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, C_NULL, Strata._PLATFORM_WNOHANG)
                        (wp == pid || wp < Cint(0)) && break
                        ccall(:usleep, Cint, (UInt32,), UInt32(5_000))
                    end
                end
            end

            # Hold `wfd` open in a separate process for ~150 ms, then exit (which closes it).
            # `_platform_waitpid_until!` blocks this thread in `usleep`, so a Julia task cannot
            # close the pipe while a typemax grace wait is in progress.
            function _arm_delayed_pipe_close_54(wfd::Cint)::Cint
                fa = zeros(UInt64, Strata._PLATFORM_SPAWN_U64S)
                attr = zeros(UInt64, Strata._PLATFORM_SPAWN_U64S)
                pid_buf = Cint[Cint(0)]
                sh = "/bin/sh"
                fl = "-c"
                cmd = "sleep 0.15"
                argv = Ptr{UInt8}[pointer(sh), pointer(fl), pointer(cmd), C_NULL]
                hold = wfd == Cint(100) ? Cint(101) : Cint(100)
                GC.@preserve fa attr pid_buf sh fl cmd argv begin
                    pfa = pointer(fa)
                    pattr = pointer(attr)
                    ccall(:posix_spawn_file_actions_init, Cint, (Ptr{UInt64},), pfa) == Cint(0) || error("fa_init failed")
                    ccall(:posix_spawnattr_init, Cint, (Ptr{UInt64},), pattr) == Cint(0) || error("attr_init failed")
                    try
                        ccall(:posix_spawn_file_actions_adddup2, Cint, (Ptr{UInt64}, Cint, Cint), pfa, wfd, hold) == Cint(0) || error("adddup2 failed")
                        rc_sp = ccall(:posix_spawn, Cint,
                                      (Ptr{Cint}, Cstring, Ptr{UInt64}, Ptr{UInt64}, Ptr{Ptr{UInt8}}, Ptr{Ptr{UInt8}}),
                                      pointer(pid_buf), sh, pfa, pattr, pointer(argv), Strata._platform_environ_ptr())
                        rc_sp == Cint(0) || error("posix_spawn closer failed: $rc_sp")
                    finally
                        ccall(:posix_spawnattr_destroy, Cint, (Ptr{UInt64},), pattr)
                        ccall(:posix_spawn_file_actions_destroy, Cint, (Ptr{UInt64},), pfa)
                    end
                end
                return pid_buf[1]
            end

            # 1. Deterministic real-child SIGSTOP'd + pipe-blocked test via wm_poll_events!
            Strata._platform_reap_pending!()
            pid1, wfd1 = _spawn_pipe_blocked_child_54()
            wm1 = WindowManager(empty_sdf_atlas(); backend = BACKEND_CPU, headless = true)
            try
                @test pid1 > Cint(1)
                ccall(:kill, Cint, (Cint, Cint), pid1, Strata._PLATFORM_SIGSTOP)
                if Sys.islinux()
                    @test _wait_proc_state_54(pid1, UInt8('T'))
                end

                reaped_before = @atomic Strata._PLATFORM_PENDING_REAP.reaped_total
                @test !Strata._platform_reap_or_record!(pid1, UInt64(0))
                @test (@atomic Strata._PLATFORM_PENDING_REAP.count) == Int32(1)
                @test Strata._PLATFORM_PENDING_REAP.pids[1] == pid1

                # Warmup and check 0 B/frame while pending entry is alive
                @test !wm_poll_events!(wm1)
                @test (@allocated wm_poll_events!(wm1)) == 0
                @test (@allocated Strata._platform_reap_pending!()) == 0
                @test (@atomic Strata._PLATFORM_PENDING_REAP.count) == Int32(1)
                @test (@atomic Strata._PLATFORM_PENDING_REAP.reaped_total) == reaped_before

                # Resume and close stdin pipe so child exits into zombie 'Z'
                ccall(:kill, Cint, (Cint, Cint), pid1, Cint(18)) # SIGCONT
                ccall(:close, Cint, (Cint,), wfd1)
                wfd1 = Cint(-1)
                if Sys.islinux()
                    @test _wait_proc_state_54(pid1, UInt8('Z'))
                else
                    ccall(:usleep, Cint, (UInt32,), UInt32(50_000))
                end

                # Next poll reaps the zombie non-blockingly
                @test !wm_poll_events!(wm1)
                @test (@atomic Strata._PLATFORM_PENDING_REAP.count) == Int32(0)
                @test Strata._PLATFORM_PENDING_REAP.pids[1] == Cint(0)
                @test (@atomic Strata._PLATFORM_PENDING_REAP.reaped_total) == reaped_before + UInt64(1)
                @test ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid1, C_NULL, Strata._PLATFORM_WNOHANG) == Cint(-1)
                @test (@allocated Strata._platform_reap_pending!()) == 0
            finally
                wm_destroy!(wm1)
                _cleanup_child_54(pid1, wfd1)
                Strata._platform_reap_pending!()
            end

            # 2. Shutdown path (wm_destroy!), run_app! (0 B/frame), and _platform_popen_read_timeout poll path
            pid_wm, wfd_wm = _spawn_pipe_blocked_child_54()
            wm2 = WindowManager(empty_sdf_atlas(); backend = BACKEND_CPU, headless = true)
            try
                @test !Strata._platform_reap_or_record!(pid_wm, UInt64(0))
                ccall(:close, Cint, (Cint,), wfd_wm)
                wfd_wm = Cint(-1)
                if Sys.islinux()
                    @test _wait_proc_state_54(pid_wm, UInt8('Z'))
                end
                reaped_before = @atomic Strata._PLATFORM_PENDING_REAP.reaped_total
                wm_destroy!(wm2)
                @test (@atomic Strata._PLATFORM_PENDING_REAP.count) == Int32(0)
                @test (@atomic Strata._PLATFORM_PENDING_REAP.reaped_total) == reaped_before + UInt64(1)
                @test ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid_wm, C_NULL, Strata._PLATFORM_WNOHANG) == Cint(-1)
            finally
                wm_destroy!(wm2)
                _cleanup_child_54(pid_wm, wfd_wm)
                Strata._platform_reap_pending!()
            end

            pid_app, wfd_app = _spawn_pipe_blocked_child_54()
            try
                @test !Strata._platform_reap_or_record!(pid_app, UInt64(0))
                ccall(:close, Cint, (Cint,), wfd_app)
                wfd_app = Cint(-1)
                if Sys.islinux()
                    @test _wait_proc_state_54(pid_app, UInt8('Z'))
                end
                reaped_before = @atomic Strata._PLATFORM_PENDING_REAP.reaped_total
                m_app = AppMetrics()
                rc_app = run_app!(
                    nothing,
                    (list, _, ui, w, h, _) -> begin
                        reset!(list)
                        begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
                        end_frame!(ui, list)
                        nothing
                    end;
                    config = AppConfig(; title = "ReapApp54", width = 128, height = 128,
                                       backend = BACKEND_CPU, headless = true, frames = 2),
                    print_stats = false,
                    metrics = m_app
                )
                @test rc_app == Cint(0)
                @test m_app.alloc_bytes == Int32(0)
                @test (@atomic Strata._PLATFORM_PENDING_REAP.count) == Int32(0)
                @test (@atomic Strata._PLATFORM_PENDING_REAP.reaped_total) == reaped_before + UInt64(1)
                @test ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid_app, C_NULL, Strata._PLATFORM_WNOHANG) == Cint(-1)
            finally
                _cleanup_child_54(pid_app, wfd_app)
                Strata._platform_reap_pending!()
            end

            pid_pop, wfd_pop = _spawn_pipe_blocked_child_54()
            try
                @test !Strata._platform_reap_or_record!(pid_pop, UInt64(0))
                ccall(:close, Cint, (Cint,), wfd_pop)
                wfd_pop = Cint(-1)
                if Sys.islinux()
                    @test _wait_proc_state_54(pid_pop, UInt8('Z'))
                end
                reaped_before = @atomic Strata._PLATFORM_PENDING_REAP.reaped_total
                out_pop = Strata._platform_popen_read_timeout("printf ok", 200)
                @test out_pop == "ok"
                @test (@atomic Strata._PLATFORM_PENDING_REAP.count) == Int32(0)
                @test (@atomic Strata._PLATFORM_PENDING_REAP.reaped_total) == reaped_before + UInt64(1)
                @test ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid_pop, C_NULL, Strata._PLATFORM_WNOHANG) == Cint(-1)
            finally
                _cleanup_child_54(pid_pop, wfd_pop)
                Strata._platform_reap_pending!()
            end

            # 3. Ownership isolation & invalid PID rejection
            for bad_pid in (Cint(-1), Cint(0), Cint(1))
                @test Strata._platform_waitpid_nowait(bad_pid) == Int32(-1)
                @test !Strata._platform_pending_reap_push!(bad_pid, reg0)
                @test !Strata._platform_reap_or_record!(bad_pid, UInt64(0), reg0)
            end

            owned_pid, wfd_own = _spawn_pipe_blocked_child_54()
            unowned_pid, wfd_unown = _spawn_pipe_blocked_child_54()
            try
                @test !Strata._platform_reap_or_record!(owned_pid, UInt64(0))
                ccall(:close, Cint, (Cint,), wfd_own); wfd_own = Cint(-1)
                ccall(:close, Cint, (Cint,), wfd_unown); wfd_unown = Cint(-1)
                if Sys.islinux()
                    @test _wait_proc_state_54(owned_pid, UInt8('Z'))
                    @test _wait_proc_state_54(unowned_pid, UInt8('Z'))
                end
                @test Strata._platform_reap_pending!() == Int32(1)
                @test ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), owned_pid, C_NULL, Strata._PLATFORM_WNOHANG) == Cint(-1)
                # Unowned zombie must remain unreaped until explicitly waited by its owner
                @test ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), unowned_pid, C_NULL, Strata._PLATFORM_WNOHANG) == unowned_pid
            finally
                _cleanup_child_54(owned_pid, wfd_own)
                _cleanup_child_54(unowned_pid, wfd_unown)
                Strata._platform_reap_pending!()
            end

            # 4. Private _PlatformPendingReap mutation-killing unit tests
            # 4a. ECHILD removal (getpid()) + immediate live _platform_waitpid_nowait
            reg_e = Strata._PlatformPendingReap(4)
            live_p, wfd_live = _spawn_pipe_blocked_child_54()
            try
                my_pid = ccall(:getpid, Cint, ())
                @test Strata._platform_pending_reap_push!(my_pid, reg_e)
                @test (@atomic reg_e.count) == Int32(1)
                @test Strata._platform_reap_pending!(reg_e) == Int32(0)
                @test (@atomic reg_e.reaped_total) == UInt64(0)
                @test (@atomic reg_e.count) == Int32(0)
                @test reg_e.pids[1] == Cint(0)
                # Ensure errno == ECHILD from above does not confuse live child check
                @test Strata._platform_waitpid_nowait(live_p) == Int32(0)
            finally
                _cleanup_child_54(live_p, wfd_live)
            end

            # 4b. Compaction & tail zeroing with 3 children (2 live + 1 zombie in middle)
            reg_c = Strata._PlatformPendingReap(4)
            p_a, w_a = _spawn_pipe_blocked_child_54()
            p_b, w_b = _spawn_pipe_blocked_child_54()
            p_c, w_c = _spawn_pipe_blocked_child_54()
            try
                @test Strata._platform_pending_reap_push!(p_a, reg_c)
                @test Strata._platform_pending_reap_push!(p_b, reg_c)
                @test Strata._platform_pending_reap_push!(p_c, reg_c)
                @test (@atomic reg_c.count) == Int32(3)
                ccall(:close, Cint, (Cint,), w_b); w_b = Cint(-1)
                if Sys.islinux()
                    @test _wait_proc_state_54(p_b, UInt8('Z'))
                end
                @test Strata._platform_reap_pending!(reg_c) == Int32(1)
                @test (@atomic reg_c.count) == Int32(2)
                @test reg_c.pids[1] == p_a
                @test reg_c.pids[2] == p_c
                @test reg_c.pids[3] == Cint(0)
                @test (@atomic reg_c.reaped_total) == UInt64(1)
            finally
                _cleanup_child_54(p_a, w_a)
                _cleanup_child_54(p_b, w_b)
                _cleanup_child_54(p_c, w_c)
            end

            # 4c. Deduplication, fixed-capacity overflow, sweep-before-drop, contention, and typemax grace
            reg_f = Strata._PlatformPendingReap(2)
            p1, w1 = _spawn_pipe_blocked_child_54()
            p2, w2 = _spawn_pipe_blocked_child_54()
            p3, w3 = _spawn_pipe_blocked_child_54()
            try
                @test Strata._platform_pending_reap_push!(p1, reg_f)
                @test Strata._platform_pending_reap_push!(p1, reg_f) # dup
                @test (@atomic reg_f.count) == Int32(1)
                @test Strata._platform_pending_reap_push!(p2, reg_f)
                @test (@atomic reg_f.count) == Int32(2)

                # Full with 2 live children -> push p3 fails & increments dropped_total
                @test !Strata._platform_pending_reap_push!(p3, reg_f)
                @test (@atomic reg_f.dropped_total) == UInt64(1)
                @test length(reg_f.pids) == 2

                # Exit p1 -> push p3 sweeps p1 and inserts p3
                ccall(:close, Cint, (Cint,), w1); w1 = Cint(-1)
                if Sys.islinux()
                    @test _wait_proc_state_54(p1, UInt8('Z'))
                end
                @test Strata._platform_pending_reap_push!(p3, reg_f)
                @test (@atomic reg_f.reaped_total) == UInt64(1)
                @test (@atomic reg_f.count) == Int32(2)
                @test (@atomic reg_f.dropped_total) == UInt64(1)
                @test reg_f.pids[1] == p2 && reg_f.pids[2] == p3

                # Contended busy == 1: non-blocking, no state mutation on sweep, push drops
                @test Strata._platform_pending_try_acquire!(reg_f)
                @test !Strata._platform_pending_try_acquire!(reg_f)
                @test Strata._platform_reap_pending!(reg_f) == Int32(0)
                @test (@atomic reg_f.count) == Int32(2)
                @test !Strata._platform_pending_reap_push!(p1, reg_f)
                @test (@atomic reg_f.dropped_total) == UInt64(2)
                Strata._platform_pending_release!(reg_f)
                @test Strata._platform_pending_try_acquire!(reg_f)
                Strata._platform_pending_release!(reg_f)

                # Synchronous reap with typemax(UInt64) grace on zombie p2
                ccall(:close, Cint, (Cint,), w2); w2 = Cint(-1)
                if Sys.islinux()
                    @test _wait_proc_state_54(p2, UInt8('Z'))
                end
                reg_s = Strata._PlatformPendingReap(2)
                @test Strata._platform_reap_or_record!(p2, typemax(UInt64), reg_s)
                @test (@atomic reg_s.count) == Int32(0)

                # Zero allocations on empty & non-empty _platform_reap_pending!(reg_f)
                Strata._platform_reap_pending!(reg_f)
                @test (@allocated Strata._platform_reap_pending!(reg_f)) == 0
                Strata._platform_reap_pending!(reg_s)
                @test (@allocated Strata._platform_reap_pending!(reg_s)) == 0
            finally
                _cleanup_child_54(p1, w1)
                _cleanup_child_54(p2, w2)
                _cleanup_child_54(p3, w3)
            end

            @testset "killers130" begin
                # K-N: nowait must not turn pid 0 / -1 into "any child" waits.
                z = Cint(0)
                wz = Cint(-1)
                try
                    z, wz = _spawn_pipe_blocked_child_54()
                    ccall(:close, Cint, (Cint,), wz)
                    wz = Cint(-1)
                    @test _wait_proc_state_54(z, UInt8('Z'))
                    for bad in (Cint(-1), Cint(0), Cint(1))
                        @test Strata._platform_waitpid_nowait(bad) == Int32(-1)
                    end
                    regb = Strata._PlatformPendingReap(4)
                    regb.pids[1] = Cint(0)
                    regb.pids[2] = Cint(-1)
                    @atomic regb.count = Int32(2)
                    @test Strata._platform_reap_pending!(regb) == Int32(0)
                    @test (@atomic regb.count) == Int32(0)
                    wpz = ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), z, C_NULL, Cint(1))
                    @test wpz == z
                    wpz == z && (z = Cint(0))
                finally
                    _cleanup_child_54(z, wz)
                end

                # K-L: a sweep that loses the try-lock must leave a zombie in the table.
                regl = Strata._PlatformPendingReap(4)
                zl = Cint(0)
                wl = Cint(-1)
                zc = Cint(0)
                wc = Cint(-1)
                try
                    zl, wl = _spawn_pipe_blocked_child_54()
                    @test Strata._platform_pending_reap_push!(zl, regl)
                    ccall(:close, Cint, (Cint,), wl)
                    wl = Cint(-1)
                    @test _wait_proc_state_54(zl, UInt8('Z'))
                    @test Strata._platform_pending_try_acquire!(regl)
                    @test Strata._platform_reap_pending!(regl) == Int32(0)
                    @test (@atomic regl.count) == Int32(1)
                    @test (@atomic regl.reaped_total) == UInt64(0)
                    # K-C: push under contention into a non-full table must drop, not append.
                    zc, wc = _spawn_pipe_blocked_child_54()
                    @test !Strata._platform_pending_reap_push!(zc, regl)
                    @test (@atomic regl.count) == Int32(1)
                    @test (@atomic regl.dropped_total) == UInt64(1)
                    Strata._platform_pending_release!(regl)
                    @test Strata._platform_reap_pending!(regl) == Int32(1)
                finally
                    (@atomic regl.busy) == UInt32(0) || Strata._platform_pending_release!(regl)
                    _cleanup_child_54(zl, wl)
                    _cleanup_child_54(zc, wc)
                end

                # K-R: overflow saturates, so typemax grace waits out a child that exits later.
                regr = Strata._PlatformPendingReap(2)
                zr = Cint(0)
                wr = Cint(-1)
                closer = Cint(0)
                try
                    zr, wr = _spawn_pipe_blocked_child_54()
                    closer = _arm_delayed_pipe_close_54(wr)
                    ccall(:close, Cint, (Cint,), wr)
                    wr = Cint(-1)
                    reaped_r = Strata._platform_reap_or_record!(zr, typemax(UInt64), regr)
                    @test reaped_r
                    @test (@atomic regr.count) == Int32(0)
                    reaped_r && (zr = Cint(0))
                finally
                    wr >= Cint(0) && ccall(:close, Cint, (Cint,), wr)
                    _cleanup_child_54(zr, Cint(-1))
                    _cleanup_child_54(closer, Cint(-1))
                end

                # K-E: a slot reaped by someone else is dropped on ECHILD, and a later
                # libuv spawn still reports its own wait() / exitcode.
                rege = Strata._PlatformPendingReap(4)
                pe = Cint(0)
                we = Cint(-1)
                pr = nothing
                try
                    pe, we = _spawn_pipe_blocked_child_54()
                    @test Strata._platform_pending_reap_push!(pe, rege)
                    ccall(:close, Cint, (Cint,), we)
                    we = Cint(-1)
                    wpe = ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pe, C_NULL, Cint(0))
                    @test wpe == pe
                    wpe == pe && (pe = Cint(0))
                    @test Strata._platform_reap_pending!(rege) == Int32(0)
                    @test (@atomic rege.count) == Int32(0)
                    @test rege.pids[1] == Cint(0)
                    @test (@atomic rege.reaped_total) == UInt64(0)
                    pr = run(`$(Base.julia_cmd()) --startup-file=no -e "exit(7)"`; wait = false)
                    while process_running(pr)
                        Strata._platform_reap_pending!(rege)
                        Strata._platform_reap_pending!()
                        yield()
                    end
                    wait(pr)
                    @test pr.exitcode == 7
                finally
                    _cleanup_child_54(pe, we)
                    if pr !== nothing && process_running(pr)
                        kill(pr)
                        wait(pr)
                    end
                end
            end
        else
            @info "Pending zombie reap after post-SIGKILL grace expiry (#54) skipped: requires a non-Windows OS"
            @test_skip !Sys.iswindows()
        end
    end
end
