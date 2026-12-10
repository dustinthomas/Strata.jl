using Test
using Strata

# Child pids listed for `pid`, including stopped ones. setsid does not drop
# them from this list while the parent is alive.
function _proc_child_pids_136(pid::Int32)::Vector{Int32}
    raw = try
        read("/proc/$(pid)/task/$(pid)/children", String)
    catch
        ""
    end
    out = Int32[]
    for tok in split(raw)
        child = tryparse(Int32, tok)
        if child !== nothing && child > Int32(1)
            push!(out, child)
        end
    end
    return out
end

# `root` and every descendant. Other sessions are not in this tree.
function _tree_pids_136(root::Int32)::Vector{Int32}
    out = Int32[]
    root > Int32(1) || return out
    seen = Set{Int32}()
    stack = Int32[root]
    while !isempty(stack)
        pid = pop!(stack)
        (pid <= Int32(1) || pid in seen) && continue
        push!(seen, pid)
        push!(out, pid)
        append!(stack, _proc_child_pids_136(pid))
    end
    return out
end

function _descendant_set_136(root::Int32)::Set{Int32}
    found = Set{Int32}()
    for pid in _tree_pids_136(root)
        pid == root || push!(found, pid)
    end
    return found
end

# SIGKILL descendants of this process that appeared after `before`, plus each
# recorded root and its tree. A failed assert still reaches the caller finally.
function _reap_owned_136(before::Set{Int32}, extra::Vector{Int32})::Nothing
    victims = Set{Int32}()
    for pid in _descendant_set_136(Int32(getpid()))
        pid in before || push!(victims, pid)
    end
    for root in extra
        for pid in _tree_pids_136(root)
            push!(victims, pid)
        end
    end
    for pid in victims
        ccall(:kill, Cint, (Cint, Cint), pid, Cint(9))
    end
    return nothing
end

# NUL-separated argv. `split` stops at the first NUL, so walk the bytes.
function _cmdline_argv_136(raw::Vector{UInt8})::Vector{String}
    out = String[]
    i = 1
    n = length(raw)
    while i <= n
        j = i
        while j <= n && raw[j] != UInt8(0)
            j += 1
        end
        j > i && push!(out, String(raw[i:j - 1]))
        i = j + 1
    end
    return out
end

@testset "M12-S2: Smooth Scroll, Widget Drag-and-Drop & Window Ergonomics" begin
    # Load-time copies. A test that writes the Refs first, or Pkg.test running
    # this file later, still sees the module default. Ref(64) and Ref(1) fail.
    @testset "freeze loop cap default is off" begin
        @test Strata._platform_test_loop_cap_init == 0
        @test Strata._platform_test_loop_n_init == 0
        slots = Cint[]
        nseen = Ref(0)
        # A pid-sized table is megabytes here. A throw is a failed length check.
        high = Cint(1_000_003)
        sized = try
            Strata._platform_mark_seen!(slots, nseen, high)
            length(slots)
        catch
            typemax(Int)
        end
        @test sized == 16
        @test nseen[] == 1
        again = try
            Strata._platform_mark_seen!(slots, nseen, high)
        catch
            nothing
        end
        @test again == true
        @test nseen[] == 1
        @test length(slots) == 16
    end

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
                    function _m12_fc_sym_pipe(st)
                        st isa Expr && st.head === :foreigncall || return nothing
                        s = st.args[1]
                        s = s isa QuoteNode ? s.value : s
                        if s isa Symbol
                            return s
                        elseif s isa Expr && s.head === :tuple && !isempty(s.args)
                            a = s.args[1]
                            return a isa QuoteNode ? a.value : a
                        elseif s isa Tuple && !isempty(s)
                            a = s[1]
                            return a isa QuoteNode ? a.value : a
                        end
                        return nothing
                    end
                    for stmt in ir.code
                        stmt isa Expr && stmt.head === :foreigncall || continue
                        sym = _m12_fc_sym_pipe(stmt)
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

                    # 2c: double-forked setsid grandchild. The probe is a child subreaper,
                    # so the grandchild's parent argv is the stub, not the session manager.
                    pidfile_2c = joinpath(td, "setsid_2c.pid")
                    kernfile_2c = pidfile_2c * ".kern"
                    write(stub, "#!/bin/sh\n(setsid sleep 10 >/dev/null 2>&1 & echo \$! > \"\$STRATA_TEST_GCPID_FILE\")\npid=\$(cat \"\$STRATA_TEST_GCPID_FILE\")\nppid=\$(awk '/^PPid:/{print \$2}' /proc/\$pid/status)\ncat /proc/\$ppid/cmdline > \"\$STRATA_TEST_GCPID_FILE.cmd\"\nsleep 10\n")
                    chmod(stub, 0o755)
                    kernwatch = joinpath(td, "kernwatch.sh")
                    # Deadline is a loop bound only. The inner spin notices the
                    # pidfile; the clock check stops the wait if it never appears.
                    write(kernwatch, "#!/bin/sh\npidf=\"\$1\"\nout=\"\$2\"\ndeadline=\$((\$(date +%s) + 5))\nwhile [ ! -s \"\$pidf\" ]; do\n  i=0\n  while [ \"\$i\" -lt 10000 ] && [ ! -s \"\$pidf\" ]; do\n    i=\$((i+1))\n  done\n  [ -s \"\$pidf\" ] && break\n  now=\$(date +%s) || break\n  [ -n \"\$now\" ] && [ \"\$now\" -ge \"\$deadline\" ] && break\ndone\npid=\$(cat \"\$pidf\" 2>/dev/null || true)\nppid=\$(awk '/^PPid:/{print \$2}' \"/proc/\$pid/status\" 2>/dev/null || true)\nif [ -n \"\$ppid\" ] && [ -r \"/proc/\$ppid/cmdline\" ]; then\n  cat \"/proc/\$ppid/cmdline\" > \"\$out\"\n  exit 0\nfi\nexit 1\n")
                    chmod(kernwatch, 0o755)
                    kernproc = run(`$kernwatch $pidfile_2c $kernfile_2c`; wait = false)
                    withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                            "STRATA_TEST_GCPID_FILE" => pidfile_2c) do
                        t0 = time_ns()
                        res = platform_is_dark_mode(; timeout_ms = 200)
                        elapsed_s = Float64(time_ns() - t0) * 1e-9
                        @test res == false
                        @test elapsed_s < 1.0
                    end
                    wait(kernproc)
                    helper_opened_2c = Strata._platform_test_helper_opened[]
                    @test isfile(pidfile_2c)
                    pid_2c = parse(Int32, strip(read(pidfile_2c, String)))
                    @test pid_2c > Int32(1)
                    if !(Sys.islinux() && Sys.ARCH === :x86_64)
                        @test_skip "child subreaper helper requires x86_64"
                    else
                        @test helper_opened_2c
                        # timeout_ms <= 0 returns on the line after the entry
                        # reset, before the helper store overwrites the flag.
                        Strata._platform_popen_read_timeout(
                            "gsettings get org.gnome.desktop.interface color-scheme", 0)
                        @test Strata._platform_test_helper_opened[] == false
                        @test isfile(pidfile_2c * ".cmd")
                        @test isfile(kernfile_2c)
                        stub_cmd_2c = read(pidfile_2c * ".cmd")
                        kern_cmd_2c = read(kernfile_2c)
                        parent_argv_2c = ["/bin/sh", stub, "get", "org.gnome.desktop.interface", "color-scheme"]
                        @test _cmdline_argv_136(kern_cmd_2c) == parent_argv_2c
                        @test _cmdline_argv_136(stub_cmd_2c) == parent_argv_2c
                        @test stub_cmd_2c == kern_cmd_2c
                    end
                    dead_2c = false
                    try
                        if Sys.islinux() && Sys.ARCH === :x86_64
                            dead_2c = _wait_pid_dead(pid_2c)
                            @test dead_2c
                        else
                            @test_skip "child subreaper helper requires x86_64"
                        end
                    finally
                        dead_2c || ccall(:kill, Cint, (Cint, Cint), Cint(pid_2c), Cint(9))
                    end

                    # One ELF image, rewound to 0. Advancing the write offset by
                    # one byte still leaves a valid header, so exec succeeds,
                    # but the memfd is longer than the image.
                    if Sys.islinux() && Sys.ARCH === :x86_64
                        probe_fd = Strata._platform_open_subreaper_helper()
                        try
                            @test probe_fd >= Cint(0)
                            elf = Strata._PLATFORM_SUBREAPER_ELF
                            here = ccall(:lseek, Int64, (Cint, Int64, Cint), probe_fd, Int64(0), Cint(1))
                            @test here == Int64(0)
                            sz = ccall(:lseek, Int64, (Cint, Int64, Cint), probe_fd, Int64(0), Cint(2))
                            @test sz == Int64(length(elf))
                            @test ccall(:lseek, Int64, (Cint, Int64, Cint), probe_fd, Int64(0), Cint(0)) == Int64(0)
                            need = (sz >= Int64(0) && sz <= Int64(1 << 20)) ? Int(sz) : 0
                            got = Vector{UInt8}(undef, need)
                            filled = 0
                            while filled < need
                                nread = GC.@preserve got ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                                                               probe_fd, pointer(got) + filled, Csize_t(need - filled))
                                nread <= Cssize_t(0) && break
                                filled += Int(nread)
                            end
                            @test filled == length(elf)
                            @test got == elf
                        finally
                            probe_fd >= Cint(0) && ccall(:close, Cint, (Cint,), probe_fd)
                        end
                    else
                        @test_skip "child subreaper helper requires x86_64"
                    end

                    # MFD_CLOEXEC (flag 1). Without it the probe tree inherits the memfd.
                    if Sys.islinux() && Sys.ARCH === :x86_64
                        cloexec_fd = Strata._platform_open_subreaper_helper()
                        try
                            @test cloexec_fd >= Cint(0)
                            @test (ccall(:fcntl, Cint, (Cint, Cint), cloexec_fd, Cint(1)) & 1) != 0
                        finally
                            cloexec_fd >= Cint(0) && ccall(:close, Cint, (Cint,), cloexec_fd)
                        end
                    else
                        @test_skip "child subreaper helper requires x86_64"
                    end

                    # The parent closes the helper after spawn. Each missed close
                    # leaves one memfd in this process. Both listings include the
                    # directory fd readdir opens, so the lengths compare exactly.
                    if Sys.islinux() && Sys.ARCH === :x86_64
                        write(stub, "#!/bin/sh\necho \"'prefer-dark'\"\n")
                        chmod(stub, 0o755)
                        withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing) do
                            platform_is_dark_mode()
                            before_fds = Vector{String}(readdir("/proc/self/fd"))
                            for _ in 1:20
                                platform_is_dark_mode()
                            end
                            after_fds = Vector{String}(readdir("/proc/self/fd"))
                            @test length(after_fds) <= length(before_fds)
                        end
                    else
                        @test_skip "child subreaper helper requires x86_64"
                    end

                    # Helper created but not executable. Retry /bin/sh and keep the stub output.
                    if Sys.islinux() && Sys.ARCH === :x86_64
                        write(stub, "#!/bin/sh\necho \"'prefer-dark'\"\n")
                        chmod(stub, 0o755)
                        Strata._platform_test_fail_helper[] = true
                        Strata._platform_test_spawn_n[] = 0
                        Strata._platform_test_helper_spawn_rc[] = Cint(0)
                        try
                            withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing) do
                                out = Strata._platform_popen_read_timeout(
                                    "gsettings get org.gnome.desktop.interface color-scheme", 200)
                                @test occursin("prefer-dark", out)
                                @test Strata._platform_test_helper_spawn_rc[] != Cint(0)
                                @test Strata._platform_test_spawn_n[] == 2
                                @test platform_is_dark_mode() == true
                            end
                        finally
                            Strata._platform_test_fail_helper[] = false
                            Strata._platform_test_spawn_n[] = 0
                            Strata._platform_test_helper_spawn_rc[] = Cint(0)
                        end
                    else
                        @test_skip "child subreaper helper requires x86_64"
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
                                      (let s = st.args[1]; s = s isa QuoteNode ? s.value : s;
                                           s === :kill || (s isa Expr && s.head === :tuple && !isempty(s.args) &&
                                               (s.args[1] === :kill || (s.args[1] isa QuoteNode && s.args[1].value === :kill))) ||
                                           (s isa Tuple && !isempty(s) && (s[1] === :kill || (s[1] isa QuoteNode && s[1].value === :kill))) end)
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
                            pids_m10 = Int32[]
                            before_m10 = _descendant_set_136(Int32(getpid()))
                            try
                                withenv("PATH" => new_path, "STRATA_THEME" => nothing, "GTK_THEME" => nothing,
                                        "STRATA_TEST_GCPID_FILE" => pidfile_m10) do
                                    res = platform_is_dark_mode(; timeout_ms = 60)
                                    @test res == false
                                end
                                @test isfile(pidfile_m10)
                                for ln in eachline(pidfile_m10)
                                    v = tryparse(Int32, strip(ln))
                                    v !== nothing && v > Int32(1) && push!(pids_m10, v)
                                end
                                @test !isempty(pids_m10)
                                for p in pids_m10
                                    @test _wait_pid_dead_88(p)
                                end
                            finally
                                # Pidfile misses a child stopped before it logged.
                                # The tree is this process's new descendants, not
                                # every m10_forker on the machine.
                                _reap_owned_136(before_m10, pids_m10)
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
        else
            @test_skip "requires Linux or Windows"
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
            function _m12_fc_sym_budget(st)
                st isa Expr && st.head === :foreigncall || return nothing
                s = st.args[1]
                s = s isa QuoteNode ? s.value : s
                if s isa Symbol
                    return s
                elseif s isa Expr && s.head === :tuple && !isempty(s.args)
                    a = s.args[1]
                    return a isa QuoteNode ? a.value : a
                elseif s isa Tuple && !isempty(s)
                    a = s[1]
                    return a isa QuoteNode ? a.value : a
                end
                return nothing
            end
            fc_indices(sym_name::Symbol) = [
                i for (i, st) in enumerate(ir.code)
                if _m12_fc_sym_budget(st) === sym_name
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

                function _proc_state(pid::Int32)::UInt8
                    stat_s = try
                        read("/proc/$(pid)/stat", String)
                    catch
                        return UInt8(0)
                    end
                    cu = codeunits(stat_s)
                    rp = findlast(==(UInt8(')')), cu)
                    rp === nothing && return UInt8(0)
                    (rp + 2 <= ncodeunits(stat_s)) || return UInt8(0)
                    return codeunit(stat_s, rp + 2)
                end

                function _stopped_now(pid::Int32)::Bool
                    # One /proc sample. Do not poll. Freeze success already
                    # observed T, t, Z, X, or a pid that is already gone.
                    st = _proc_state(pid)
                    return st == UInt8('T') || st == UInt8('t') ||
                           st == UInt8('Z') || st == UInt8('X') || st == UInt8(0)
                end

                # The children file returns at most one page per read(). Loop
                # until EOF so a forker with more than one page is fully checked.
                function _read_all_children(pid::Int32)::String
                    raw = "/proc/$(pid)/task/$(pid)/children"
                    path = Vector{UInt8}(raw * "\0")
                    fd = GC.@preserve path ccall(:open, Cint, (Ptr{UInt8}, Cint), pointer(path), Cint(0))
                    fd < Cint(0) && return ""
                    buf = Vector{UInt8}(undef, 4096)
                    chunks = UInt8[]
                    try
                        while true
                            n = GC.@preserve buf ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                                                       fd, pointer(buf), Csize_t(length(buf)))
                            if n > Cssize_t(0)
                                append!(chunks, @view buf[1:Int(n)])
                                # A live forker never hits EOF. Stop past any tree this test builds.
                                length(chunks) > 8_000_000 && break
                            elseif n == Cssize_t(0)
                                break
                            else
                                Libc.errno() == Strata.PLATFORM_EINTR && continue
                                break
                            end
                        end
                    finally
                        ccall(:close, Cint, (Cint,), fd)
                    end
                    return String(chunks)
                end

                # True when the children file has any bytes. One read, so a tight
                # forker is not left running for a full-file slurp.
                function _children_nonempty(pid::Int32)::Bool
                    raw = "/proc/$(pid)/task/$(pid)/children"
                    path = Vector{UInt8}(raw * "\0")
                    fd = GC.@preserve path ccall(:open, Cint, (Ptr{UInt8}, Cint), pointer(path), Cint(0))
                    fd < Cint(0) && return false
                    buf = Vector{UInt8}(undef, 64)
                    n = Cssize_t(0)
                    try
                        n = GC.@preserve buf ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                                                   fd, pointer(buf), Csize_t(length(buf)))
                    finally
                        ccall(:close, Cint, (Cint,), fd)
                    end
                    return n > Cssize_t(0)
                end

                function _reset_kill_hooks!()
                    Strata._platform_test_hide_children[] = false
                    Strata._PLATFORM_TEST_EXPIRE_AFTER_FREEZE[] = false
                    Strata._PLATFORM_TEST_THROW_AFTER_FREEZE[] = false
                    Strata._platform_test_clock_script[] = UInt64[]
                    Strata._platform_test_clock_i[] = 1
                    Strata._platform_test_freeze_pass_cap[] = Strata._PLATFORM_FREEZE_PASS_CAP
                    Strata._platform_test_child_read_cap[] = Strata._PLATFORM_CHILD_READ_CAP
                    Strata._platform_test_force_state[] = UInt8(0)
                    Strata._platform_test_force_script[] = UInt8[]
                    Strata._platform_last_stop_wait_ok[] = true
                    Strata._platform_test_yield_n[] = 0
                    Strata._platform_test_yield_rc[] = Cint(-1)
                    Strata._platform_test_sigkill_n[] = 0
                    Strata._platform_test_loop_cap[] = 0
                    Strata._platform_test_loop_n[] = 0
                    Strata._platform_test_wait_n[] = 0
                    Strata._platform_test_watch_pid[] = Cint(0)
                    Strata._platform_test_watch_seen[] = false
                    Strata._platform_test_watch_opens[] = 0
                    Strata._platform_test_extra_child[] = Cint(0)
                    Strata._PLATFORM_TEST_SKIP_PASS1_KILL[] = false
                    Strata._platform_test_seen_scan_start[] = UInt64(0)
                    Strata._platform_test_seen_freeze_deadline[] = UInt64(0)
                    Strata._platform_last_wait_pending[] = false
                    Strata._platform_test_scan_entered[] = false
                    return nothing
                end

                # Long enough for SIGSTOP to become visible, short enough that a
                # wait which never treats T as settled returns and fails the assert.
                _wait_deadline() = time_ns() + UInt64(2_000_000_000)

                # Scripted clocks return on a fixed sample. A live deadline fits
                # in the larger bound. Both sit above the real return, so only a
                # deleted pass-loop deadline check reaches them.
                _SCRIPT_LOOP_BOUND = 64
                _LIVE_LOOP_BOUND = 100_000
                function _arm_freeze_loop_bound!(bound::Int)
                    Strata._platform_test_loop_cap[] = bound
                    return bound
                end

                # Sample i is `deadline + (i - cross_at) * step`. Samples before
                # `cross_at` stay under the deadline. There is no wall-clock assert.
                function _step_clock(deadline::UInt64, step::UInt64, n::Int, cross_at::Int)::Vector{UInt64}
                    clock = Vector{UInt64}(undef, n)
                    for i in 1:n
                        if i <= cross_at
                            clock[i] = deadline - UInt64(cross_at - i) * step
                        else
                            clock[i] = deadline + UInt64(i - cross_at) * step
                        end
                    end
                    return clock
                end

                # Every sample is strictly before the deadline, including the
                # last one, so a stuck tail does not expire the call.
                function _step_clock_before(deadline::UInt64, step::UInt64, n::Int)::Vector{UInt64}
                    clock = Vector{UInt64}(undef, n)
                    for i in 1:n
                        clock[i] = deadline - UInt64(n - i + 1) * step
                    end
                    return clock
                end

                function _wait_shell_sleep(sh_pf::String, sl_pf::String)
                    sh = Int32(0)
                    sl = Int32(0)
                    for _ in 1:500
                        if isfile(sh_pf) && isfile(sl_pf)
                            # `echo` creates the file before the pid bytes land.
                            shg = tryparse(Int32, strip(read(sh_pf, String)))
                            slg = tryparse(Int32, strip(read(sl_pf, String)))
                            if shg === nothing || slg === nothing
                                sh = Int32(0)
                                sl = Int32(0)
                            else
                                sh = shg
                                sl = slg
                            end
                            if sh > Int32(1) && sl > Int32(1) && _proc_state(sl) == UInt8('S')
                                kids = try
                                    read("/proc/$(sh)/task/$(sh)/children", String)
                                catch
                                    ""
                                end
                                occursin(string(sl), kids) && return (sh, sl)
                            end
                        end
                        ccall(:usleep, Cint, (UInt32,), UInt32(2_000))
                    end
                    return (sh, sl)
                end

                function _sigkill_stopped!(stopped::Vector{Cint})
                    Strata._platform_sigkill_pids!(stopped, Cint(getpid()))
                    return nothing
                end

                function _kill_live_children!(pid::Int32)
                    pid > Int32(1) || return nothing
                    for name in readdir("/proc")
                        c = tryparse(Int32, name)
                        c === nothing && continue
                        stat_s = try
                            read("/proc/$(c)/stat", String)
                        catch
                            continue
                        end
                        buf = Vector{UInt8}(codeunits(stat_s))
                        ok, ppid, _, _, _ = Strata._platform_parse_proc_stat(buf, length(buf))
                        ok && ppid == Cint(pid) && ccall(:kill, Cint, (Cint, Cint), Cint(c), Cint(9))
                    end
                    return nothing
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

                # Subtest B: a budget under the 4 ms floor gives freeze 0. The
                # unsigned subtract does not wrap, and the scan still SIGKILLs.
                mktempdir() do td
                    under = Strata._PLATFORM_SCAN_TAIL_FLOOR_NS - UInt64(1)
                    @test Strata._platform_scan_tail_ns(under) == under
                    @test Strata._platform_freeze_budget_ns(under) == UInt64(0)
                    @test Strata._platform_freeze_deadline(under, under) == UInt64(0)
                    @test Strata._platform_scan_tail_ns(UInt64(1)) == UInt64(1)
                    @test Strata._platform_freeze_budget_ns(UInt64(1)) == UInt64(0)
                    prod = Strata._PLATFORM_PROC_SCAN_BUDGET_NS
                    prod_tail = prod ÷ UInt64(4)
                    @test Strata._platform_scan_tail_ns(prod) == prod_tail
                    @test Strata._platform_freeze_budget_ns(prod) == prod - prod_tail
                    start = UInt64(1_000_000_000_000)
                    @test Strata._platform_freeze_deadline(start + prod, prod) == start + prod - prod_tail
                    # A deadline already inside the tail must not wrap. Dropping
                    # the saturate flag is raw subtraction.
                    @test Strata._platform_freeze_deadline(UInt64(1), prod) == UInt64(0)
                    # M_fullDeadline returns the scan deadline unchanged.
                    @test Strata._platform_freeze_limit(under, under) == UInt64(0)
                    @test Strata._platform_freeze_limit(UInt64(1), prod) == UInt64(0)
                    @test Strata._platform_freeze_limit(start + prod, prod) == start + prod - prod_tail
                    tag_kv = "budget_b_$(getpid())_$(time_ns())"
                    tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=" * tag_kv * "\0")
                    proc, child_pid, pgrp_pid, esc_pid = _spawn_budget_tree(td, tag_kv)
                    try
                        @test child_pid > Int32(1) && pgrp_pid > Int32(1) && esc_pid > Int32(1)
                        scanned = Strata._platform_kill_tree_linux_scan!(Cint(child_pid), tag_buf, UInt64(1))
                        @test scanned == false
                        @test Strata._platform_last_freeze_ok[] == false
                        # The 1 ns budget is already gone, and pass 1 still enters.
                        # Skipping that pass leaves scan_entered false.
                        @test Strata._platform_test_scan_entered[] == true
                        @test _budget_wait_pid_dead(child_pid)
                        @test _budget_wait_pid_dead(pgrp_pid)
                        @test !_budget_is_pid_dead(esc_pid)
                    finally
                        _cleanup_budget_tree(proc, child_pid, pgrp_pid, esc_pid)
                        _reset_kill_hooks!()
                    end
                end

                # Subtest C: tight 0.25 ms budget breaks mid-scan and closes /proc dir fd cleanly
                mktempdir() do td
                    tag_kv = "budget_c_$(getpid())_$(time_ns())"
                    tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=" * tag_kv * "\0")
                    proc, child_pid, pgrp_pid, esc_pid = _spawn_budget_tree(td, tag_kv)
                    try
                        @test child_pid > Int32(1) && pgrp_pid > Int32(1) && esc_pid > Int32(1)
                        _arm_freeze_loop_bound!(_LIVE_LOOP_BOUND)
                        Strata._platform_kill_tree_linux!(Cint(child_pid), tag_buf, UInt64(250_000))
                        @test Strata._platform_test_loop_n[] <= _LIVE_LOOP_BOUND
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
                        # The budget stays typemax so the saturation branch runs. The
                        # scripted clock is already at that deadline, so a wait which
                        # does not accept T returns instead of spinning. The /proc
                        # scan still uses time_ns() against the saturated deadline.
                        Strata._platform_test_clock_script[] = UInt64[typemax(UInt64)]
                        Strata._platform_test_clock_i[] = 1
                        Strata._platform_kill_tree_linux!(Cint(child_pid), tag_buf, typemax(UInt64))
                        Strata._platform_test_clock_script[] = UInt64[]
                        Strata._platform_test_clock_i[] = 1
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

                # Issue #136: descendants must die even when the /proc walk never runs.
                # The hook expires the scan budget after the freeze, so this does not
                # depend on how fast the machine walks /proc. On a build without the
                # hook the same asserts use a 0 budget, which skips the scan.
                @testset "setsid descendants die when /proc scan budget expires (#136)" begin
                    mktempdir() do td
                        child_pf = joinpath(td, "child.pid")
                        mid_pf = joinpath(td, "mid.pid")
                        gc_pf = joinpath(td, "gc.pid")
                        script = "echo \$\$ > \"$child_pf\"; setsid /bin/sh -c 'echo \$\$ > \"$mid_pf\"; sleep 30 & echo \$! > \"$gc_pf\"; wait' >/dev/null 2>&1 & wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local child = Int32(0)
                        local mid = Int32(0)
                        local gc = Int32(0)
                        hooked = isdefined(Strata, :_PLATFORM_TEST_EXPIRE_AFTER_FREEZE)
                        try
                            for _ in 1:500
                                if isfile(child_pf) && isfile(mid_pf) && isfile(gc_pf)
                                    childg = tryparse(Int32, strip(read(child_pf, String)))
                                    midg = tryparse(Int32, strip(read(mid_pf, String)))
                                    gcg = tryparse(Int32, strip(read(gc_pf, String)))
                                    if childg !== nothing && midg !== nothing && gcg !== nothing
                                        child = childg
                                        mid = midg
                                        gc = gcg
                                        try
                                            read("/proc/$(gc)/stat", String)
                                            break
                                        catch
                                        end
                                    end
                                end
                                ccall(:usleep, Cint, (UInt32,), UInt32(2_000))
                            end
                            @test child > Int32(1) && mid > Int32(1) && gc > Int32(1)
                            if hooked
                                Strata._PLATFORM_TEST_EXPIRE_AFTER_FREEZE[] = true
                            end
                            budget = hooked ? UInt64(20_000_000) : UInt64(0)
                            tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=issue136\0")
                            Strata._platform_kill_tree_linux!(Cint(child), tag_buf, budget)
                            @test _budget_wait_pid_dead(child)
                            @test _budget_wait_pid_dead(mid)
                            @test _budget_wait_pid_dead(gc)
                            hooked && @test Strata._platform_last_freeze_ok[]
                        finally
                            _cleanup_budget_tree(proc, child, mid, gc)
                            _reset_kill_hooks!()
                        end
                    end

                    out = Cint[]
                    Strata._platform_push_pid_if_ok!(out, Int64(2), 1)
                    @test out == Cint[2]
                    empty!(out)
                    Strata._platform_push_pid_if_ok!(out, Int64(1), 1)
                    @test isempty(out)
                    Strata._platform_push_pid_if_ok!(out, Int64(0), 0)
                    @test isempty(out)
                    Strata._platform_push_pid_if_ok!(out, Int64(typemax(Cint)), 10)
                    @test out == Cint[typemax(Cint)]
                    empty!(out)
                    Strata._platform_push_pid_if_ok!(out, Int64(typemax(Cint)), 11)
                    @test isempty(out)
                    Strata._platform_push_pid_if_ok!(out, Int64(typemax(Cint)) + Int64(1), 10)
                    @test isempty(out)

                    chunk_out = Cint[]
                    carry, digits = Strata._platform_consume_pid_chunk!(Vector{UInt8}("12 34 "), 6, chunk_out, Int64(0), 0)
                    @test chunk_out == Cint[12, 34] && carry == Int64(0) && digits == 0
                    split_out = Cint[]
                    carry, digits = Strata._platform_consume_pid_chunk!(Vector{UInt8}("12"), 2, split_out, Int64(0), 0)
                    @test isempty(split_out) && carry == Int64(12) && digits == 2
                    carry, digits = Strata._platform_consume_pid_chunk!(Vector{UInt8}("345 "), 4, split_out, carry, digits)
                    @test split_out == Cint[12345] && carry == Int64(0) && digits == 0
                    long_out = Cint[]
                    Strata._platform_consume_pid_chunk!(Vector{UInt8}("12345678901 "), 12, long_out, Int64(0), 0)
                    @test isempty(long_out)
                    Strata._platform_push_pid_if_ok!(long_out, carry, digits)
                    @test isempty(long_out)
                    # Zero digits must not push, even when the leftover carry looks like a pid.
                    Strata._platform_push_pid_if_ok!(out, Int64(2), 0)
                    @test isempty(out)
                    # '0' and '9' are digits. An 11th digit must not keep shifting the carry.
                    zn = Cint[]
                    zc, zd = Strata._platform_consume_pid_chunk!(Vector{UInt8}("10 90 "), 6, zn, Int64(0), 0)
                    @test zn == Cint[10, 90] && zc == Int64(0) && zd == 0
                    sat = Cint[]
                    sc, sd = Strata._platform_consume_pid_chunk!(Vector{UInt8}("21474836471"), 11, sat, Int64(0), 0)
                    @test isempty(sat) && sd == 11 && sc == Int64(2147483647)

                    @test Strata._platform_pid_in_list(Cint(3), Cint[Cint(1), Cint(3), Cint(5)])
                    @test !Strata._platform_pid_in_list(Cint(4), Cint[Cint(1), Cint(3), Cint(5)])
                    @test !Strata._platform_pid_in_list(Cint(9), Cint[])

                    # EOF must flush a pending pid even when errno is stale EINTR.
                    # A hard error must not. EINTR must keep the carry and not stop.
                    take_buf = Vector{UInt8}("12 34 ")
                    take_out = Cint[]
                    stop, tc, td = Strata._platform_take_child_read!(take_buf, 6, Cint(0), take_out, Int64(0), 0)
                    @test stop == false && take_out == Cint[12, 34] && tc == Int64(0) && td == 0
                    take_out = Cint[]
                    stop, tc, td = Strata._platform_take_child_read!(take_buf, 0, Strata.PLATFORM_EINTR, take_out, Int64(12), 2)
                    @test stop == true && take_out == Cint[12] && tc == Int64(0) && td == 0
                    take_out = Cint[]
                    stop, tc, td = Strata._platform_take_child_read!(take_buf, -1, Strata.PLATFORM_EINTR, take_out, Int64(12), 2)
                    @test stop == false && isempty(take_out) && tc == Int64(12) && td == 2
                    take_out = Cint[]
                    stop, tc, td = Strata._platform_take_child_read!(take_buf, -1, Cint(0), take_out, Int64(12), 2)
                    @test stop == true && isempty(take_out) && tc == Int64(12) && td == 2

                    # A childless pid reports no new stop, including when the deadline is already past.
                    sleeper = run(pipeline(`sleep 30`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                    try
                        spid = Cint(getpid(sleeper))
                        @test spid > Cint(1)
                        path = Vector{UInt8}(undef, 96)
                        buf = Vector{UInt8}(undef, 1024)
                        kids = Cint[]
                        stopped = Cint[]
                        my = Cint(getpid())
                        clean = Strata._platform_read_child_pids!(path, buf, kids, spid)
                        @test clean == true && isempty(kids)
                        @test Strata._platform_last_child_read_n[] < Strata._PLATFORM_CHILD_READ_CAP
                        pending = UInt8[]
                        found = Strata._platform_stop_unseen_children!(spid, my, _wait_deadline(), stopped, path, buf, kids, pending)
                        @test found == false && isempty(stopped)
                        found0 = Strata._platform_stop_unseen_children!(spid, my, UInt64(0), stopped, path, buf, kids, pending)
                        @test found0 == false && isempty(stopped)
                    finally
                        kill(sleeper, Base.SIGKILL)
                        wait(sleeper)
                    end

                    # open() returns fd 0 once stdin is closed. That fd is a real children file.
                    holder = run(pipeline(`sleep 30`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                    saved_in = Cint(-1)
                    try
                        hpid = Cint(getpid(holder))
                        path = Vector{UInt8}(undef, 96)
                        buf = Vector{UInt8}(undef, 1024)
                        kids = Cint[]
                        seen = false
                        clean_fd = false
                        for _ in 1:50
                            clean_fd = Strata._platform_read_child_pids!(path, buf, kids, Cint(getpid()))
                            if hpid in kids
                                seen = true
                                break
                            end
                            ccall(:usleep, Cint, (UInt32,), UInt32(2_000))
                        end
                        @test seen
                        @test clean_fd == true
                        @test Strata._platform_last_child_read_n[] < Strata._PLATFORM_CHILD_READ_CAP
                        saved_in = ccall(:dup, Cint, (Cint,), Cint(0))
                        @test saved_in >= Cint(0)
                        if saved_in >= Cint(0)
                            @test ccall(:close, Cint, (Cint,), Cint(0)) == Cint(0)
                            clean0 = Strata._platform_read_child_pids!(path, buf, kids, Cint(getpid()))
                            @test clean0 == true && hpid in kids
                        end
                    finally
                        if saved_in >= Cint(0)
                            ccall(:dup2, Cint, (Cint, Cint), saved_in, Cint(0))
                            ccall(:close, Cint, (Cint,), saved_in)
                        end
                        kill(holder, Base.SIGKILL)
                        wait(holder)
                    end

                    # A short buffer must keep reading until EOF. One chunk is not the whole list.
                    shorts = [run(pipeline(`sleep 30`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false) for _ in 1:4]
                    try
                        spids = Cint[Cint(getpid(p)) for p in shorts]
                        path = Vector{UInt8}(undef, 96)
                        buf = Vector{UInt8}(undef, 8)
                        kids = Cint[]
                        seen_all = false
                        clean_short = false
                        for _ in 1:50
                            clean_short = Strata._platform_read_child_pids!(path, buf, kids, Cint(getpid()))
                            if all(p -> p in kids, spids)
                                seen_all = true
                                break
                            end
                            ccall(:usleep, Cint, (UInt32,), UInt32(2_000))
                        end
                        @test seen_all
                        @test clean_short == true
                        @test Strata._platform_last_child_read_n[] < Strata._PLATFORM_CHILD_READ_CAP
                    finally
                        for p in shorts
                            kill(p, Base.SIGKILL)
                            wait(p)
                        end
                    end

                    # A read cap of one chunk must report that EOF was not reached.
                    capped = [run(pipeline(`sleep 30`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false) for _ in 1:4]
                    try
                        Strata._platform_test_child_read_cap[] = 1
                        path = Vector{UInt8}(undef, 96)
                        buf = Vector{UInt8}(undef, 8)
                        kids = Cint[]
                        clean_cap = false
                        ready = false
                        for _ in 1:50
                            clean_cap = Strata._platform_read_child_pids!(path, buf, kids, Cint(getpid()))
                            if all(p -> Cint(getpid(p)) in kids, capped) || length(kids) > 0 && Strata._platform_last_child_read_n[] == 1
                                ready = Strata._platform_last_child_read_n[] == 1
                                ready && break
                            end
                            ccall(:usleep, Cint, (UInt32,), UInt32(2_000))
                        end
                        @test ready
                        @test clean_cap == false
                        @test Strata._platform_last_child_read_n[] == 1
                    finally
                        for p in capped
                            kill(p, Base.SIGKILL)
                            wait(p)
                        end
                        _reset_kill_hooks!()
                    end

                    # Equal-nanosecond deadlines are expired. A later clock sample
                    # would still stop the child, so `>=` flipped to `>` fails.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            path = Vector{UInt8}(undef, 96)
                            buf = Vector{UInt8}(undef, 1024)
                            kids = Cint[]
                            stopped = Cint[]
                            my = Cint(getpid())
                            D = UInt64(5_000_000_000)
                            # Stick on the deadline. A later 0 would look like time
                            # remaining and the `>` mutant would spin.
                            Strata._platform_test_clock_script[] = UInt64[D, D - UInt64(1), D - UInt64(1), D]
                            Strata._platform_test_clock_i[] = 1
                            pending = UInt8[]
                            found = Strata._platform_stop_unseen_children!(Cint(sh), my, D, stopped, path, buf, kids, pending)
                            @test found == false && isempty(stopped)
                            @test _proc_state(sl) == UInt8('S')
                            _reset_kill_hooks!()
                            Strata._platform_test_clock_script[] = UInt64[D - UInt64(1), D]
                            Strata._platform_test_clock_i[] = 1
                            empty!(stopped)
                            empty!(pending)
                            found = Strata._platform_stop_unseen_children!(Cint(sh), my, D, stopped, path, buf, kids, pending)
                            @test found == false && isempty(stopped)
                            @test _proc_state(sl) == UInt8('S')
                        finally
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        local stopped = Cint[]
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            D = UInt64(5_000_000_000)
                            Strata._platform_test_clock_script[] = UInt64[D]
                            Strata._platform_test_clock_i[] = 1
                            empty!(stopped)
                            ok = Strata._platform_freeze_descendants!(Cint(sh), Cint(getpid()), D, stopped)
                            @test ok == false && isempty(stopped)
                            @test Strata._platform_last_freeze_ok[] == false
                            @test _proc_state(sl) == UInt8('S')
                            _sigkill_stopped!(stopped)
                            _reset_kill_hooks!()
                            # Entry is before the deadline. The pass-loop check is the
                            # equal timestamp, and the script sticks there. `>=`
                            # returns with loop_n == 1. `>` does not, so the loop
                            # cap trips and the count assert fails.
                            Strata._platform_test_clock_script[] = UInt64[D - UInt64(1), D]
                            Strata._platform_test_clock_i[] = 1
                            empty!(stopped)
                            _arm_freeze_loop_bound!(_SCRIPT_LOOP_BOUND)
                            ok = Strata._platform_freeze_descendants!(Cint(sh), Cint(getpid()), D, stopped)
                            @test ok == false
                            @test Strata._platform_last_freeze_ok[] == false
                            @test Strata._platform_test_loop_n[] == 1
                            @test Strata._platform_test_loop_n[] <= _SCRIPT_LOOP_BOUND
                            @test _proc_state(sl) == UInt8('S')
                            @test !(Cint(sl) in stopped)
                        finally
                            _sigkill_stopped!(stopped)
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # Equal deadline is not 'T', even if the forced state already is.
                    # `>=` flipped to `>` falls through and returns true.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sl = Int32(0)
                        try
                            _, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sl > Int32(1)
                            D = UInt64(5_000_000_000)
                            Strata._platform_test_clock_script[] = UInt64[D]
                            Strata._platform_test_clock_i[] = 1
                            Strata._platform_test_force_state[] = UInt8('T')
                            waited = Strata._platform_wait_until_stopped!(Cint(sl), D)
                            @test waited == false
                            # One sample, no yield. An equal deadline is not pending.
                            # `>=` flipped to `>` reads the live 'S' and marks it pending.
                            _reset_kill_hooks!()
                            @test _proc_state(sl) == UInt8('S')
                            Strata._platform_test_clock_script[] = UInt64[D]
                            Strata._platform_test_clock_i[] = 1
                            slept = Strata._platform_wait_until_stopped!(Cint(sl), D)
                            @test slept == false
                            @test Strata._platform_test_yield_n[] == 0
                            @test Strata._platform_last_wait_pending[] == false
                        finally
                            _cleanup_budget_tree(proc, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # A child that never reaches 'T' is a failed freeze, not a stable pass.
                    # Removing the wait, or making it return true unconditionally, fails here.
                    # The deadline is a script. A 2 ms wall clock can expire inside the
                    # /proc read under load, before any wait records the failure.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        local stopped = Cint[]
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            Strata._platform_test_force_state[] = UInt8('R')
                            Dfail = UInt64(5_000_000_000)
                            # Fixed step per sample. Sample 17 is the deadline. Sample 18
                            # is one step past, so `>=` flipped to `>` still returns.
                            # The iteration bound is the hang stop, not a wall clock.
                            Strata._platform_test_clock_script[] = _step_clock(Dfail, UInt64(1_000), 18, 17)
                            Strata._platform_test_clock_i[] = 1
                            _arm_freeze_loop_bound!(_SCRIPT_LOOP_BOUND)
                            ok = Strata._platform_freeze_descendants!(Cint(sh), Cint(getpid()), Dfail, stopped)
                            @test ok == false
                            @test Strata._platform_last_freeze_ok[] == false
                            # 'R' stays pending. The sweep's deadline return does not
                            # clear stop_ok. The direct record call below kills
                            # `stop_ok = false` flipped to `true`.
                            @test Strata._platform_last_stop_wait_ok[] == true
                            # The pass-loop deadline check returned. Deleting it
                            # runs until the loop bound and this count fails.
                            @test Strata._platform_test_loop_n[] <= _SCRIPT_LOOP_BOUND
                        finally
                            _sigkill_stopped!(stopped)
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # The shell is already listed, so it is not pushed again.
                    # Forced 'R' on every sample still fails the freeze. Same
                    # scripted deadline as the test above: the /proc read must
                    # not be what expires the budget. stop_ok stays true.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        local stopped = Cint[]
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            push!(stopped, Cint(sh))
                            Strata._platform_test_force_state[] = UInt8('R')
                            Dfail = UInt64(5_000_000_000)
                            Strata._platform_test_clock_script[] = _step_clock(Dfail, UInt64(1_000), 18, 17)
                            Strata._platform_test_clock_i[] = 1
                            _arm_freeze_loop_bound!(_SCRIPT_LOOP_BOUND)
                            ok = Strata._platform_freeze_descendants!(Cint(sh), Cint(getpid()), Dfail, stopped)
                            @test ok == false
                            @test Strata._platform_last_freeze_ok[] == false
                            @test Strata._platform_last_stop_wait_ok[] == true
                            @test Strata._platform_test_loop_n[] <= _SCRIPT_LOOP_BOUND
                        finally
                            _sigkill_stopped!(stopped)
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # The root ignores SIGSTOP: every sample stays 'R'. The pass
                    # cap does not end the freeze. The deadline check does, and
                    # the partial set is SIGKILL'd. Deleting that check reaches
                    # the loop bound and the count assert fails.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        local stopped = Cint[]
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            Strata._platform_test_force_script[] = UInt8[UInt8('R')]
                            Dfail = UInt64(5_000_000_000)
                            Strata._platform_test_clock_script[] = _step_clock(Dfail, UInt64(1_000), 18, 17)
                            Strata._platform_test_clock_i[] = 1
                            _arm_freeze_loop_bound!(_SCRIPT_LOOP_BOUND)
                            ok = Strata._platform_freeze_descendants!(Cint(sh), Cint(getpid()), Dfail, stopped)
                            @test ok == false
                            @test Strata._platform_last_freeze_ok[] == false
                            @test Strata._platform_test_loop_n[] <= _SCRIPT_LOOP_BOUND
                            @test Cint(sh) in stopped
                            @test Cint(sl) in stopped
                            _sigkill_stopped!(stopped)
                            @test _budget_wait_pid_dead(sh)
                            @test _budget_wait_pid_dead(sl)
                        finally
                            _sigkill_stopped!(stopped)
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # Armed cap 2 trips on the third iteration. The clock stays
                    # before the deadline until sample 400, so a cap that ignores
                    # the armed value returns on the deadline with a large count.
                    # Unarmed (0) still reaches the two empty passes.
                    let
                        # Above pid_max, so the pid is not a process. A table sized by
                        # this value is still a few megabytes, not the address space.
                        fake = Cint(4_194_304)
                        Dcap = UInt64(5_000_000_000)
                        stopped_cap = Cint[]
                        _reset_kill_hooks!()
                        try
                            Strata._platform_test_force_state[] = UInt8('T')
                            Strata._platform_test_clock_script[] = _step_clock_before(Dcap, UInt64(1_000), 64)
                            Strata._platform_test_clock_i[] = 1
                            Strata._platform_test_loop_cap[] = 0
                            ok_off = Strata._platform_freeze_descendants!(fake, Cint(getpid()), Dcap, stopped_cap)
                            @test ok_off == true
                            @test Strata._platform_last_freeze_ok[] == true
                            @test Strata._platform_test_loop_n[] == 3
                            _reset_kill_hooks!()
                            Strata._platform_test_force_state[] = UInt8('R')
                            Strata._platform_test_clock_script[] = _step_clock(Dcap, UInt64(1_000), 400, 400)
                            Strata._platform_test_clock_i[] = 1
                            Strata._platform_test_loop_cap[] = 2
                            empty!(stopped_cap)
                            ok_arm = Strata._platform_freeze_descendants!(fake, Cint(getpid()), Dcap, stopped_cap)
                            @test ok_arm == false
                            @test Strata._platform_last_freeze_ok[] == false
                            @test Strata._platform_test_loop_n[] == 3
                            # Entry zeros the counter. A second call that skips
                            # that store starts at 3 and trips as 4.
                            Strata._platform_test_clock_script[] = _step_clock(Dcap, UInt64(1_000), 400, 400)
                            Strata._platform_test_clock_i[] = 1
                            empty!(stopped_cap)
                            ok_again = Strata._platform_freeze_descendants!(fake, Cint(getpid()), Dcap, stopped_cap)
                            @test ok_again == false
                            @test Strata._platform_last_freeze_ok[] == false
                            @test Strata._platform_test_loop_n[] == 3
                        finally
                            _sigkill_stopped!(stopped_cap)
                            _reset_kill_hooks!()
                        end
                    end

                    # stop_ok is cleared, then a freeze that should succeed must
                    # set it again at entry. Dropping that store hits the cap.
                    let
                        # Above pid_max, so the pid is not a process. A table sized by
                        # this value is still a few megabytes, not the address space.
                        fake = Cint(4_194_304)
                        Dwait = UInt64(5_000_000_000)
                        stopped_w = Cint[]
                        _reset_kill_hooks!()
                        try
                            held = UInt8[0]
                            Strata._platform_last_wait_pending[] = false
                            Strata._platform_record_child_wait!(held, 1, false)
                            @test Strata._platform_last_stop_wait_ok[] == false
                            Strata._platform_test_force_state[] = UInt8('T')
                            Strata._platform_test_clock_script[] = _step_clock_before(Dwait, UInt64(1_000), 64)
                            Strata._platform_test_clock_i[] = 1
                            Strata._platform_test_loop_cap[] = 8
                            ok_w = Strata._platform_freeze_descendants!(fake, Cint(getpid()), Dwait, stopped_w)
                            @test ok_w == true
                            @test Strata._platform_last_stop_wait_ok[] == true
                        finally
                            _sigkill_stopped!(stopped_w)
                            _reset_kill_hooks!()
                        end
                    end

                    # The state byte can be the last byte of a short stat. A missing
                    # ')' is not a state. `>` to `>=`, and `||` to `&&`, fail these.
                    exact = Vector{UInt8}("1 (x) T")
                    @test Strata._platform_proc_state_byte(exact, length(exact)) == UInt8('T')
                    longer = Vector{UInt8}("12 (sh) S rest")
                    @test Strata._platform_proc_state_byte(longer, length(longer)) == UInt8('S')
                    bare = Vector{UInt8}("no-paren-here!!")
                    @test Strata._platform_proc_state_byte(bare, length(bare)) == UInt8(0)
                    @test Strata._platform_proc_state_byte(exact, 0) == UInt8(0)
                    # Cut off before the state byte. `rp + 2` flipped to `rp - 2` still reads it.
                    @test Strata._platform_proc_state_byte(exact, 6) == UInt8(0)
                    # Each settled state is accepted on the one sample before the deadline.
                    # Flipping the `||` in front of that state to `&&` misses it and
                    # leaves the pid pending. 'D', 'R', and 'S' are not settled and
                    # do not yield. A missing pid is state 0. An empty list does not
                    # contain pid 2.
                    Ds = UInt64(5_000_000_000)
                    for st in (UInt8('T'), UInt8('t'), UInt8('Z'), UInt8('X'))
                        _reset_kill_hooks!()
                        Strata._platform_test_force_state[] = st
                        Strata._platform_test_clock_script[] = UInt64[Ds - UInt64(1), Ds, Ds + UInt64(1)]
                        Strata._platform_test_clock_i[] = 1
                        @test Strata._platform_wait_until_stopped!(Cint(1), Ds) == true
                    end
                    _reset_kill_hooks!()
                    Strata._platform_test_force_state[] = UInt8('D')
                    Strata._platform_test_clock_script[] = UInt64[Ds - UInt64(1), Ds, Ds + UInt64(1)]
                    Strata._platform_test_clock_i[] = 1
                    @test Strata._platform_wait_until_stopped!(Cint(1), Ds) == false
                    @test Strata._platform_test_yield_n[] == 0
                    @test Strata._platform_last_wait_pending[] == true
                    for unsettled in (UInt8('R'), UInt8('S'))
                        _reset_kill_hooks!()
                        Strata._platform_test_force_state[] = unsettled
                        Strata._platform_test_clock_script[] = UInt64[Ds - UInt64(1)]
                        Strata._platform_test_clock_i[] = 1
                        @test Strata._platform_wait_until_stopped!(Cint(1), Ds) == false
                        @test Strata._platform_test_yield_n[] == 0
                        @test Strata._platform_last_wait_pending[] == true
                    end
                    # A deadline miss is not pending. Flipping that assignment to
                    # `true` leaves stop_ok set.
                    _reset_kill_hooks!()
                    miss = UInt8[0]
                    Strata._platform_last_wait_pending[] = false
                    Strata._platform_record_child_wait!(miss, 1, false)
                    @test Strata._platform_last_stop_wait_ok[] == false
                    @test miss[1] == UInt8(0)
                    _reset_kill_hooks!()
                    Strata._platform_test_clock_script[] = UInt64[Ds - UInt64(1), Ds, Ds + UInt64(1)]
                    Strata._platform_test_clock_i[] = 1
                    @test Strata._platform_wait_until_stopped!(Cint(2147483646), Ds) == true
                    _reset_kill_hooks!()
                    @test Strata._platform_pid_in_list(Cint(2), Cint[]) == false

                    # Childless sleeper, state forced to T. Pass 1 sees the root
                    # stopped and does not count. Passes 2 and 3 are the two empty
                    # passes. The root is sampled once: sampling it again on a
                    # later pass counts 3. Forgetting to restart the empty-pass
                    # count succeeds on pass 2 and yields once.
                    mktempdir() do td
                        pf = joinpath(td, "s.pid")
                        scriptp = "echo \$\$ > \"$pf\"; exec sleep 30"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $scriptp`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local pid = Int32(0)
                        local stopped = Cint[]
                        try
                            for _ in 1:500
                                if isfile(pf)
                                    got = tryparse(Int32, strip(read(pf, String)))
                                    if got !== nothing && got > Int32(1) && _proc_state(got) == UInt8('S')
                                        pid = got
                                        break
                                    end
                                end
                                ccall(:usleep, Cint, (UInt32,), UInt32(2_000))
                            end
                            @test pid > Int32(1)
                            _reset_kill_hooks!()
                            Strata._platform_test_force_state[] = UInt8('T')
                            ok = Strata._platform_freeze_descendants!(Cint(pid), Cint(getpid()), _wait_deadline(), stopped)
                            @test ok == true
                            @test Strata._platform_test_wait_n[] == 1
                            # One yield after pass 1 and pass 2. Pass 3 returns
                            # before the yield. `+` flipped to `-` counts down.
                            # Dropping only `sched_yield` leaves the counter at 2
                            # and the result at -1.
                            @test Strata._platform_test_yield_n[] == 2
                            @test Strata._platform_test_yield_rc[] == Cint(0)
                        finally
                            _sigkill_stopped!(stopped)
                            _cleanup_budget_tree(proc, pid)
                            _reset_kill_hooks!()
                        end
                    end

                    # The root wait is the only wait on a childless sleeper.
                    # Dropping that call leaves watch_seen false while freeze
                    # still reports success.
                    mktempdir() do td
                        pf = joinpath(td, "s.pid")
                        script = "echo \$\$ > \"$pf\"; exec sleep 30"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local pid = Int32(0)
                        local stopped = Cint[]
                        try
                            for _ in 1:500
                                if isfile(pf)
                                    got = tryparse(Int32, strip(read(pf, String)))
                                    if got !== nothing && got > Int32(1) && _proc_state(got) == UInt8('S')
                                        pid = got
                                        break
                                    end
                                end
                                ccall(:usleep, Cint, (UInt32,), UInt32(2_000))
                            end
                            @test pid > Int32(1)
                            _reset_kill_hooks!()
                            Strata._platform_test_force_state[] = UInt8('T')
                            Strata._platform_test_watch_pid[] = Cint(pid)
                            ok = Strata._platform_freeze_descendants!(Cint(pid), Cint(getpid()), _wait_deadline(), stopped)
                            @test ok == true
                            @test Strata._platform_test_watch_seen[] == true
                        finally
                            _sigkill_stopped!(stopped)
                            _cleanup_budget_tree(proc, pid)
                            _reset_kill_hooks!()
                        end
                    end

                    # Settled non-root: its children file is opened once. Reading
                    # it again on the two empty passes counts 3.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        local stopped = Cint[]
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            Dset = UInt64(5_000_000_000)
                            _reset_kill_hooks!()
                            Strata._platform_test_force_state[] = UInt8('T')
                            Strata._platform_test_watch_pid[] = Cint(sl)
                            Strata._platform_test_clock_script[] = _step_clock_before(Dset, UInt64(1_000), 128)
                            Strata._platform_test_clock_i[] = 1
                            ok = Strata._platform_freeze_descendants!(Cint(sh), Cint(getpid()), Dset, stopped)
                            @test ok == true
                            @test Strata._platform_test_watch_opens[] == 1
                        finally
                            _sigkill_stopped!(stopped)
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # A pending non-root is opened again. The second open lists
                    # an extra pid that is not a real process. Skipping that
                    # read leaves the extra pid out of the stopped set.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        local stopped = Cint[]
                        extra = Cint(4_194_304)
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            Dpend = UInt64(5_000_000_000)
                            _reset_kill_hooks!()
                            Strata._platform_test_force_state[] = UInt8('R')
                            Strata._platform_test_watch_pid[] = Cint(sl)
                            Strata._platform_test_extra_child[] = extra
                            Strata._platform_test_loop_cap[] = 2
                            Strata._platform_test_clock_script[] = _step_clock(Dpend, UInt64(1_000), 400, 400)
                            Strata._platform_test_clock_i[] = 1
                            ok = Strata._platform_freeze_descendants!(Cint(sh), Cint(getpid()), Dpend, stopped)
                            @test ok == false
                            @test Strata._platform_test_watch_opens[] >= 2
                            @test extra in stopped
                        finally
                            _sigkill_stopped!(stopped)
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # `(c == my_pid || c == root)` flipped to `&&` SIGSTOPs the child
                    # when my_pid is that child and root is its parent.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            @test _proc_state(sl) == UInt8('S')
                            path = Vector{UInt8}(undef, 96)
                            buf = Vector{UInt8}(undef, 1024)
                            kids = Cint[]
                            stopped = Cint[]
                            pending = UInt8[]
                            found = Strata._platform_stop_unseen_children!(Cint(sh), Cint(sl), _wait_deadline(), stopped, path, buf, kids, pending)
                            @test found == false
                            @test !(Cint(sl) in stopped)
                            @test _proc_state(sl) == UInt8('S')
                            empty!(stopped)
                            empty!(pending)
                            found_stop = Strata._platform_stop_unseen_children!(Cint(sh), Cint(getpid()), _wait_deadline(), stopped, path, buf, kids, pending)
                            @test found_stop == true
                            @test Cint(sl) in stopped
                            # One sample may return before 'T' is visible. The
                            # SIGSTOP still has to show up under a bounded poll.
                            saw_stop = false
                            stop_deadline = time_ns() + UInt64(2_000_000_000)
                            while time_ns() < stop_deadline
                                if _stopped_now(sl)
                                    saw_stop = true
                                    break
                                end
                                ccall(:sched_yield, Cint, ())
                            end
                            @test saw_stop
                        finally
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # One sample per sweep, state forced to T so the pass count does
                    # not wait on the kernel. Pass 1 grows and sees the root.
                    # Pass 2 is the first later empty pass. Pass 3 is the second
                    # and the first success. Cap 1 stops on the grow pass. Cap 2
                    # is that single empty pass. `>=` flipped to `>` runs one
                    # more pass and succeeds. The real stopped state is checked
                    # with the default cap, after SIGSTOP is actually visible.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        stopped = Cint[]
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            Strata._platform_test_force_state[] = UInt8('T')
                            Strata._platform_test_freeze_pass_cap[] = 1
                            empty!(stopped)
                            ok1 = Strata._platform_freeze_descendants!(Cint(sh), Cint(getpid()), _wait_deadline(), stopped)
                            @test ok1 == false
                            @test Strata._platform_last_freeze_ok[] == false
                            _sigkill_stopped!(stopped)
                            @test _proc_state(sh) != UInt8('T')
                            @test _proc_state(sl) != UInt8('T')
                            _cleanup_budget_tree(proc, sh, sl)
                            sh = Int32(0)
                            sl = Int32(0)
                            proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            Strata._platform_test_force_state[] = UInt8('T')
                            Strata._platform_test_freeze_pass_cap[] = 2
                            empty!(stopped)
                            ok2 = Strata._platform_freeze_descendants!(Cint(sh), Cint(getpid()), _wait_deadline(), stopped)
                            @test ok2 == false
                            @test Strata._platform_last_freeze_ok[] == false
                            _sigkill_stopped!(stopped)
                            @test _budget_wait_pid_dead(sh)
                            @test _budget_wait_pid_dead(sl)
                            _cleanup_budget_tree(proc, sh, sl)
                            sh = Int32(0)
                            sl = Int32(0)
                            proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            Strata._platform_test_force_state[] = UInt8(0)
                            Strata._platform_test_freeze_pass_cap[] = Strata._PLATFORM_FREEZE_PASS_CAP
                            empty!(stopped)
                            ok3 = Strata._platform_freeze_descendants!(Cint(sh), Cint(getpid()), _wait_deadline(), stopped)
                            @test ok3 == true
                            @test Strata._platform_last_freeze_ok[] == true
                            @test Cint(sl) in stopped
                            @test _stopped_now(sl)
                            @test _stopped_now(sh)
                            _sigkill_stopped!(stopped)
                            @test _budget_wait_pid_dead(sh)
                            @test _budget_wait_pid_dead(sl)
                        finally
                            _sigkill_stopped!(stopped)
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # The root stays 'R' for longer than the pass cap, then 'T'.
                    # Sweeps spent waiting on SIGSTOP must not consume the cap.
                    # Leaving the counter alone fails on the pass that first
                    # sees 'T', before the two empty passes.
                    mktempdir() do td
                        pf = joinpath(td, "s.pid")
                        scriptp = "echo \$\$ > \"$pf\"; exec sleep 30"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $scriptp`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local pid = Int32(0)
                        local stopped = Cint[]
                        try
                            for _ in 1:500
                                if isfile(pf)
                                    got = tryparse(Int32, strip(read(pf, String)))
                                    if got !== nothing && got > Int32(1) && _proc_state(got) == UInt8('S')
                                        pid = got
                                        break
                                    end
                                end
                                ccall(:usleep, Cint, (UInt32,), UInt32(2_000))
                            end
                            @test pid > Int32(1)
                            _reset_kill_hooks!()
                            late = fill(UInt8('R'), Strata._PLATFORM_FREEZE_PASS_CAP + 4)
                            push!(late, UInt8('T'))
                            Strata._platform_test_force_script[] = late
                            Dlate = UInt64(5_000_000_000)
                            # Fixed step, every sample before the deadline, so the
                            # late 'T' still succeeds. The iteration bound is only
                            # the hang stop. No wall-clock deadline.
                            Strata._platform_test_clock_script[] = _step_clock_before(Dlate, UInt64(1_000), 512)
                            Strata._platform_test_clock_i[] = 1
                            _arm_freeze_loop_bound!(_SCRIPT_LOOP_BOUND)
                            ok = Strata._platform_freeze_descendants!(Cint(pid), Cint(getpid()), Dlate, stopped)
                            @test ok == true
                            @test Strata._platform_test_wait_n[] > Strata._PLATFORM_FREEZE_PASS_CAP
                            @test Strata._platform_test_loop_n[] <= _SCRIPT_LOOP_BOUND
                            # Same root held at 'R'. The clock crosses the deadline.
                            # The call returns false there, before the iteration bound.
                            empty!(stopped)
                            Strata._platform_test_force_script[] = UInt8[UInt8('R')]
                            Strata._platform_test_clock_script[] = _step_clock(Dlate, UInt64(1_000), 18, 17)
                            Strata._platform_test_clock_i[] = 1
                            _arm_freeze_loop_bound!(_SCRIPT_LOOP_BOUND)
                            ok_r = Strata._platform_freeze_descendants!(Cint(pid), Cint(getpid()), Dlate, stopped)
                            @test ok_r == false
                            @test Strata._platform_last_freeze_ok[] == false
                            @test Strata._platform_test_loop_n[] <= _SCRIPT_LOOP_BOUND
                        finally
                            _sigkill_stopped!(stopped)
                            _cleanup_budget_tree(proc, pid)
                            _reset_kill_hooks!()
                        end
                    end

                    # Missing children file: do not throw, and the tagged /proc scan still kills.
                    mktempdir() do td
                        tag_kv = "hide_$(getpid())_$(time_ns())"
                        tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=" * tag_kv * "\0")
                        proc, child_pid, pgrp_pid, esc_pid = _spawn_budget_tree(td, tag_kv)
                        try
                            @test child_pid > Int32(1) && esc_pid > Int32(1)
                            Strata._platform_test_hide_children[] = true
                            path = Vector{UInt8}(undef, 96)
                            buf = Vector{UInt8}(undef, 64)
                            kids = Cint[]
                            clean = Strata._platform_read_child_pids!(path, buf, kids, Cint(child_pid))
                            @test clean == true && isempty(kids)
                            Strata._platform_kill_tree_linux!(Cint(child_pid), tag_buf, UInt64(2_000_000_000))
                            @test _budget_wait_pid_dead(child_pid)
                            @test _budget_wait_pid_dead(pgrp_pid)
                            @test _budget_wait_pid_dead(esc_pid)
                        finally
                            _cleanup_budget_tree(proc, child_pid, pgrp_pid, esc_pid)
                            _reset_kill_hooks!()
                        end
                    end

                    # A non-main thread's child is invisible in task/<pid>/children.
                    cc_bin = Sys.which("cc")
                    if cc_bin === nothing
                        @test_skip "cc is required to build the non-main-thread forker"
                    else
                        mktempdir() do td
                            srcp = joinpath(td, "thread_fork.c")
                            bin = joinpath(td, "thread_fork")
                            write(srcp, """
                            #include <pthread.h>
                            #include <stdio.h>
                            #include <unistd.h>
                            #include <stdlib.h>
                            static void *worker(void *arg) {
                                pid_t pid = fork();
                                if (pid == 0) { sleep(30); _exit(0); }
                                if (pid > 0) {
                                    FILE *f = fopen((char *)arg, "w");
                                    if (f) { fprintf(f, "%d\\n", (int)pid); fclose(f); }
                                }
                                sleep(30);
                                return NULL;
                            }
                            int main(int argc, char **argv) {
                                pthread_t th;
                                if (argc < 2) return 2;
                                if (pthread_create(&th, NULL, worker, argv[1]) != 0) return 3;
                                sleep(30);
                                return 0;
                            }
                            """)
                            compile = run(pipeline(`$cc_bin -O2 -pthread -o $bin $srcp`; stdout = devnull, stderr = devnull); wait = true)
                            if compile.exitcode != 0
                                @test_skip "cc could not build the non-main-thread forker"
                            else
                                kid_pf = joinpath(td, "kid.pid")
                                proc = run(pipeline(`$bin $kid_pf`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                                local main_pid = Int32(getpid(proc))
                                local kid = Int32(0)
                                stopped = Cint[]
                                try
                                    for _ in 1:500
                                        if isfile(kid_pf)
                                            kidg = tryparse(Int32, strip(read(kid_pf, String)))
                                            if kidg !== nothing
                                                kid = kidg
                                                kid > Int32(1) && _proc_state(kid) == UInt8('S') && break
                                            end
                                        end
                                        ccall(:usleep, Cint, (UInt32,), UInt32(2_000))
                                    end
                                    @test kid > Int32(1)
                                    main_kids = try
                                        read("/proc/$(main_pid)/task/$(main_pid)/children", String)
                                    catch
                                        ""
                                    end
                                    @test !occursin(string(kid), main_kids)
                                    listed = false
                                    taskdir = "/proc/$(main_pid)/task"
                                    if isdir(taskdir)
                                        for tid in readdir(taskdir)
                                            tid == string(main_pid) && continue
                                            body = try
                                                read(joinpath(taskdir, tid, "children"), String)
                                            catch
                                                ""
                                            end
                                            if occursin(string(kid), body)
                                                listed = true
                                                break
                                            end
                                        end
                                    end
                                    @test listed
                                    ok = Strata._platform_freeze_descendants!(Cint(main_pid), Cint(getpid()), _wait_deadline(), stopped)
                                    @test ok == true
                                    @test Cint(kid) in stopped && _stopped_now(kid) && _stopped_now(main_pid)
                                    _sigkill_stopped!(stopped)
                                    @test _budget_wait_pid_dead(kid)
                                    @test _budget_wait_pid_dead(main_pid)
                                finally
                                    _sigkill_stopped!(stopped)
                                    _cleanup_budget_tree(proc, main_pid, kid)
                                    _reset_kill_hooks!()
                                end
                            end
                        end
                    end

                    # A root stuck in vfork (state D) must not hide its child or
                    # grandchild. SIGSTOP does not clear D, and the sweep still
                    # SIGKILLs both when the directory scan is expired.
                    if cc_bin === nothing
                        @test_skip "cc is required to build the vfork parent"
                    else
                        mktempdir() do td
                            srcp = joinpath(td, "vfork_hang.c")
                            bin = joinpath(td, "vfork_hang")
                            mid_pf = joinpath(td, "mid.pid")
                            gc_pf = joinpath(td, "gc.pid")
                            write(srcp, """
                            #include <unistd.h>
                            #include <fcntl.h>
                            #include <stdio.h>
                            static void write_pid(const char *path, int pid) {
                                char buf[32];
                                int n = snprintf(buf, sizeof(buf), "%d\\n", pid);
                                int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
                                if (fd >= 0) { if (write(fd, buf, n) < 0) {} close(fd); }
                            }
                            int main(int argc, char **argv) {
                                if (argc < 3) return 2;
                                pid_t mid = vfork();
                                if (mid < 0) return 1;
                                if (mid == 0) {
                                    pid_t gc = fork();
                                    if (gc == 0) { sleep(30); _exit(0); }
                                    write_pid(argv[1], (int)getpid());
                                    write_pid(argv[2], (int)gc);
                                    sleep(30);
                                    _exit(0);
                                }
                                sleep(30);
                                return 0;
                            }
                            """)
                            compile = run(pipeline(`$cc_bin -O2 -o $bin $srcp`; stdout = devnull, stderr = devnull); wait = true)
                            if compile.exitcode != 0
                                @test_skip "cc could not build the vfork parent"
                            else
                                proc = run(pipeline(`$bin $mid_pf $gc_pf`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                                local root = Int32(getpid(proc))
                                local mid = Int32(0)
                                local gc = Int32(0)
                                try
                                    for _ in 1:500
                                        if isfile(mid_pf) && isfile(gc_pf) && _proc_state(root) == UInt8('D')
                                            mg = tryparse(Int32, strip(read(mid_pf, String)))
                                            gg = tryparse(Int32, strip(read(gc_pf, String)))
                                            if mg !== nothing && gg !== nothing && mg > Int32(1) && gg > Int32(1)
                                                mid = mg
                                                gc = gg
                                                break
                                            end
                                        end
                                        ccall(:usleep, Cint, (UInt32,), UInt32(2_000))
                                    end
                                    @test mid > Int32(1) && gc > Int32(1)
                                    @test _proc_state(root) == UInt8('D')
                                    Strata._PLATFORM_TEST_EXPIRE_AFTER_FREEZE[] = true
                                    tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=issue136vfork\0")
                                    _arm_freeze_loop_bound!(_LIVE_LOOP_BOUND)
                                    Strata._platform_kill_tree_linux!(Cint(root), tag_buf, UInt64(200_000_000))
                                    @test Strata._platform_last_freeze_ok[] == false
                                    @test Strata._platform_test_loop_n[] <= _LIVE_LOOP_BOUND
                                    @test _budget_wait_pid_dead(mid)
                                    @test _budget_wait_pid_dead(gc)
                                finally
                                    _cleanup_budget_tree(proc, root, mid, gc)
                                    _reset_kill_hooks!()
                                end
                            end
                        end
                    end

                    # root forks mid; mid vforks vchild and stays in 'D'; vchild
                    # setsid()s and forks gc. Production budget. On 0088f023 the
                    # wait on mid burned the deadline, so vchild and gc survived.
                    # vchild and gc must be in the freeze stopped set: a blocking
                    # 'D' wait, or skipping children of a pending pid, leaves them
                    # out. scan_entered stays false if the tag-scan reserve is removed,
                    # because the pending pid then holds the freeze until the scan deadline.
                    if cc_bin === nothing
                        @test_skip "cc is required to build the mid-level vfork tree"
                    else
                        mktempdir() do td
                            srcp = joinpath(td, "midd.c")
                            bin = joinpath(td, "midd")
                            write(srcp, """
                            #define _GNU_SOURCE
                            #include <unistd.h>
                            #include <fcntl.h>
                            #include <stdio.h>
                            static void wpid(const char *p, int v) {
                                char b[32];
                                int n = snprintf(b, sizeof(b), "%d\\n", v);
                                int fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0644);
                                if (fd >= 0) { if (write(fd, b, n) < 0) {} close(fd); }
                            }
                            int main(int argc, char **argv) {
                                if (argc < 4) return 2;
                                pid_t m = fork();
                                if (m == 0) {
                                    wpid(argv[1], (int)getpid());
                                    pid_t v = vfork();
                                    if (v == 0) {
                                        setsid();
                                        pid_t g = fork();
                                        if (g == 0) { wpid(argv[3], (int)getpid()); sleep(30); _exit(0); }
                                        wpid(argv[2], (int)getpid());
                                        sleep(30);
                                        _exit(0);
                                    }
                                    sleep(30);
                                    _exit(0);
                                }
                                sleep(30);
                                return 0;
                            }
                            """)
                            compile = run(pipeline(`$cc_bin -O2 -o $bin $srcp`; stdout = devnull, stderr = devnull); wait = true)
                            if compile.exitcode != 0
                                @test_skip "cc could not build the mid-level vfork tree"
                            else
                                @test Strata._PLATFORM_SCAN_TAIL_FLOOR_NS == UInt64(4_000_000)
                                @test Strata._platform_scan_tail_ns(Strata._PLATFORM_PROC_SCAN_BUDGET_NS) ==
                                      Strata._PLATFORM_PROC_SCAN_BUDGET_NS ÷ UInt64(4)
                                @test Strata._platform_scan_tail_ns(UInt64(1)) == UInt64(1)
                                @test Strata._platform_freeze_budget_ns(UInt64(1)) == UInt64(0)
                                @test Strata._platform_scan_tail_ns(Strata._PLATFORM_PROC_SCAN_BUDGET_NS) <
                                      Strata._PLATFORM_PROC_SCAN_BUDGET_NS
                                function _spawn_midd(tag::String)
                                    k = time_ns()
                                    mp = joinpath(td, "m$(k)")
                                    vp = joinpath(td, "v$(k)")
                                    gp = joinpath(td, "g$(k)")
                                    env = copy(ENV)
                                    env["_STRATA_PROBE_TAG"] = tag
                                    proc = run(pipeline(setenv(`$bin $mp $vp $gp`, env); stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                                    root = Int32(getpid(proc))
                                    mid = Int32(0)
                                    vchild = Int32(0)
                                    gc = Int32(0)
                                    for _ in 1:500
                                        if isfile(mp) && isfile(vp) && isfile(gp)
                                            mg = tryparse(Int32, strip(read(mp, String)))
                                            vg = tryparse(Int32, strip(read(vp, String)))
                                            gg = tryparse(Int32, strip(read(gp, String)))
                                            if mg !== nothing && vg !== nothing && gg !== nothing &&
                                               mg > Int32(1) && vg > Int32(1) && gg > Int32(1) &&
                                               _proc_state(mg) == UInt8('D')
                                                mid = mg
                                                vchild = vg
                                                gc = gg
                                                break
                                            end
                                        end
                                        ccall(:usleep, Cint, (UInt32,), UInt32(2_000))
                                    end
                                    return (proc, root, mid, vchild, gc)
                                end
                                proc, root, mid, vchild, gc = _spawn_midd("mfrz$(getpid())_$(time_ns())")
                                local stopped = Cint[]
                                try
                                    @test mid > Int32(1) && vchild > Int32(1) && gc > Int32(1)
                                    @test _proc_state(mid) == UInt8('D')
                                    freeze_deadline = Strata._platform_freeze_deadline(
                                        time_ns() + Strata._PLATFORM_PROC_SCAN_BUDGET_NS,
                                        Strata._PLATFORM_PROC_SCAN_BUDGET_NS)
                                    _arm_freeze_loop_bound!(_LIVE_LOOP_BOUND)
                                    ok = Strata._platform_freeze_descendants!(Cint(root), Cint(getpid()), freeze_deadline, stopped)
                                    @test ok == false
                                    @test Strata._platform_last_freeze_ok[] == false
                                    @test Strata._platform_test_loop_n[] <= _LIVE_LOOP_BOUND
                                    @test Cint(mid) in stopped
                                    @test Cint(vchild) in stopped
                                    @test Cint(gc) in stopped
                                    _sigkill_stopped!(stopped)
                                    @test _budget_wait_pid_dead(root)
                                    @test _budget_wait_pid_dead(mid)
                                    @test _budget_wait_pid_dead(vchild)
                                    @test _budget_wait_pid_dead(gc)
                                finally
                                    _sigkill_stopped!(stopped)
                                    _cleanup_budget_tree(proc, root, mid, vchild, gc)
                                    _reset_kill_hooks!()
                                end
                                kill_tag = "mkill$(getpid())_$(time_ns())"
                                proc, root, mid, vchild, gc = _spawn_midd(kill_tag)
                                try
                                    @test mid > Int32(1) && vchild > Int32(1) && gc > Int32(1)
                                    @test _proc_state(mid) == UInt8('D')
                                    tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=$(kill_tag)\0")
                                    # Freeze fails while mid stays in 'D'. The tail still
                                    # scans and SIGKILLs. `&&` flipped to `||` returns true.
                                    _arm_freeze_loop_bound!(_LIVE_LOOP_BOUND)
                                    scanned = Strata._platform_kill_tree_linux_scan!(Cint(root), tag_buf, Strata._PLATFORM_PROC_SCAN_BUDGET_NS)
                                    @test scanned == false
                                    @test Strata._platform_last_freeze_ok[] == false
                                    @test Strata._platform_test_loop_n[] <= _LIVE_LOOP_BOUND
                                    @test Strata._platform_test_scan_entered[] == true
                                    @test _budget_wait_pid_dead(root)
                                    @test _budget_wait_pid_dead(mid)
                                    @test _budget_wait_pid_dead(vchild)
                                    @test _budget_wait_pid_dead(gc)
                                finally
                                    _cleanup_budget_tree(proc, root, mid, vchild, gc)
                                    _reset_kill_hooks!()
                                end
                            end
                        end
                    end

                    # A tight forker keeps creating children until it is stopped.
                    # After two stable passes every live child is in the stopped set,
                    # and SIGKILL leaves none behind.
                    if cc_bin === nothing
                        @test_skip "cc is required to build the tight forker"
                    else
                        mktempdir() do td
                            srcp = joinpath(td, "tight_fork.c")
                            bin = joinpath(td, "tight_fork")
                            write(srcp, """
                            #include <unistd.h>
                            #include <signal.h>
                            #include <stdlib.h>
                            int main(void) {
                                alarm(20);
                                for (;;) {
                                    pid_t p = fork();
                                    if (p == 0) { sleep(30); _exit(0); }
                                    if (p < 0) { usleep(1000); }
                                }
                                return 0;
                            }
                            """)
                            compile = run(pipeline(`$cc_bin -O2 -o $bin $srcp`; stdout = devnull, stderr = devnull); wait = true)
                            if compile.exitcode != 0
                                @test_skip "cc could not build the tight forker"
                            else
                                before_tf = _descendant_set_136(Int32(getpid()))
                                proc = run(pipeline(`$bin`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                                local forker = Int32(getpid(proc))
                                stopped = Cint[]
                                try
                                    # One 64-byte read. A full-file slurp holds the forker in its
                                    # loop for the whole read, and under load that set no longer
                                    # fits the freeze deadline. The asserts below are unchanged.
                                    saw_child = false
                                    for _ in 1:200
                                        if _children_nonempty(forker)
                                            saw_child = true
                                            break
                                        end
                                        ccall(:usleep, Cint, (UInt32,), UInt32(1_000))
                                    end
                                    @test saw_child
                                    ok = Strata._platform_freeze_descendants!(Cint(forker), Cint(getpid()), _wait_deadline(), stopped)
                                    @test ok == true
                                    @test _stopped_now(forker)
                                    listed = _read_all_children(forker)
                                    for tok in split(listed)
                                        cp = tryparse(Int32, tok)
                                        cp === nothing && continue
                                        in_set = Cint(cp) in stopped
                                        @test in_set
                                        # A child in the stopped set is already T, t, Z, X,
                                        # or gone. One sample. A poll would hide a wait
                                        # that returned before the kernel showed it.
                                        in_set && @test _stopped_now(cp)
                                    end
                                    _sigkill_stopped!(stopped)
                                    @test _budget_wait_pid_dead(forker)
                                    for p in stopped
                                        @test _budget_wait_pid_dead(Int32(p))
                                        @test _proc_state(Int32(p)) != UInt8('T')
                                    end
                                    leftover = _read_all_children(forker)
                                    @test isempty(strip(leftover))
                                finally
                                    _kill_live_children!(forker)
                                    _sigkill_stopped!(stopped)
                                    _kill_live_children!(forker)
                                    forker > Int32(1) && ccall(:kill, Cint, (Cint, Cint), Cint(forker), Cint(9))
                                    _reap_owned_136(before_tf, Int32[forker])
                                    _cleanup_budget_tree(proc, forker)
                                    _reset_kill_hooks!()
                                end
                            end
                        end
                    end

                    # A root already in the stopped set is not pushed again.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        local stopped = Cint[]
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            push!(stopped, Cint(sh))
                            ok = Strata._platform_freeze_descendants!(Cint(sh), Cint(getpid()), _wait_deadline(), stopped)
                            @test ok == true
                            @test count(==(Cint(sh)), stopped) == 1
                            @test Cint(sl) in stopped && _stopped_now(sl)
                        finally
                            _sigkill_stopped!(stopped)
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # pid 0/1 is not a child list. A missing children path is an empty success.
                    path = Vector{UInt8}(undef, 96)
                    buf = Vector{UInt8}(undef, 32)
                    kids = Cint[]
                    @test Strata._platform_read_child_pids!(path, buf, kids, Cint(0)) == false
                    @test Strata._platform_read_child_pids!(path, buf, kids, Cint(1)) == false
                    # A throw from the fd < 0 path must be a failed assertion. `@test`
                    # on a throwing call is recorded as an Error, which is not a kill.
                    missing = Vector{UInt8}("/no/such/strata-children\0")
                    open_threw = false
                    open_clean = false
                    try
                        open_clean = Strata._platform_read_one_children_file!(missing, buf, kids)
                    catch
                        open_threw = true
                    end
                    @test open_threw == false
                    @test open_clean == true
                    @test isempty(kids)

                    # Pass 1 sets killed_child and the scan returns that. A completed
                    # walk that reports false skipped the assignment.
                    mktempdir() do td
                        pf = joinpath(td, "s.pid")
                        script = "echo \$\$ > \"$pf\"; exec sleep 30"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local pid = Int32(0)
                        try
                            for _ in 1:500
                                if isfile(pf)
                                    got = tryparse(Int32, strip(read(pf, String)))
                                    if got !== nothing && got > Int32(1) && _proc_state(got) == UInt8('S')
                                        pid = got
                                        break
                                    end
                                end
                                ccall(:usleep, Cint, (UInt32,), UInt32(2_000))
                            end
                            @test pid > Int32(1)
                            _reset_kill_hooks!()
                            tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=issue136b\0")
                            scanned = Strata._platform_kill_tree_linux_scan!(Cint(pid), tag_buf, UInt64(2_000_000_000))
                            @test scanned == true
                            # Once before the walk, once in `finally`. Dropping
                            # the pre-scan call leaves this at 1.
                            @test Strata._platform_test_sigkill_n[] == 2
                            seen_start = Strata._platform_test_seen_scan_start[]
                            seen_freeze = Strata._platform_test_seen_freeze_deadline[]
                            budget = UInt64(2_000_000_000)
                            scan_deadline = budget >= (typemax(UInt64) - seen_start) ?
                                            typemax(UInt64) : seen_start + budget
                            # The callee stored the deadline it received. Passing the
                            # scan deadline as that argument fails this equality.
                            @test seen_start > UInt64(0)
                            @test seen_freeze == Strata._platform_freeze_limit(scan_deadline, budget)
                            @test seen_freeze < scan_deadline
                            @test _budget_wait_pid_dead(pid)
                        finally
                            _cleanup_budget_tree(proc, pid)
                            _reset_kill_hooks!()
                        end
                    end

                    # Not a process-group leader. The clock is already past the
                    # freeze deadline, so the freeze does not SIGSTOP this pid.
                    # The expire hook zeros the scan deadline, and pass 1 still
                    # enters. Skipping that pass leaves scan_entered false.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            ok_pg, sl_pg, _ = _budget_read_pgrp_sid(sl)
                            @test ok_pg && sl_pg != sl
                            Strata._platform_test_clock_script[] = UInt64[typemax(UInt64)]
                            Strata._platform_test_clock_i[] = 1
                            Strata._PLATFORM_TEST_EXPIRE_AFTER_FREEZE[] = true
                            tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=issue136b\0")
                            scanned = Strata._platform_kill_tree_linux_scan!(Cint(sl), tag_buf, UInt64(20_000_000))
                            @test scanned == false
                            @test Strata._platform_test_scan_entered[] == true
                            @test _budget_wait_pid_dead(sl)
                            @test _proc_state(sl) != UInt8('T')
                        finally
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # Throw before pass 1. killed_child stays false, so the
                    # finally SIGKILLs this non-leader. Starting killed_child
                    # at true, or flipping the finally !=, leaves the sleep
                    # alive. Clearing the entered flag to true leaves it set.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            ok_pg, sl_pg, _ = _budget_read_pgrp_sid(sl)
                            @test ok_pg && sl_pg != sl
                            Strata._platform_test_clock_script[] = UInt64[typemax(UInt64)]
                            Strata._platform_test_clock_i[] = 1
                            Strata._PLATFORM_TEST_THROW_AFTER_FREEZE[] = true
                            tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=issue136b\0")
                            threw = false
                            try
                                Strata._platform_kill_tree_linux_scan!(Cint(sl), tag_buf, UInt64(20_000_000))
                            catch err
                                threw = err isa ErrorException && err.msg == "platform-scan-throw"
                            end
                            @test threw
                            @test Strata._platform_test_scan_entered[] == false
                            @test _budget_wait_pid_dead(sl)
                            @test _proc_state(sl) != UInt8('T')
                        finally
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # setsid sleep is not in the shell's group. Freeze stops it,
                    # then the scan throws before pass 1. Only the finally
                    # SIGKILL of the stopped set reaps that session.
                    mktempdir() do td
                        sh_pf = joinpath(td, "sh.pid")
                        sl_pf = joinpath(td, "sl.pid")
                        script = "echo \$\$ > \"$sh_pf\"; setsid sleep 30 & echo \$! > \"$sl_pf\"; wait"
                        proc = run(pipeline(`$setsid_bin /bin/sh -c $script`; stdin = devnull, stdout = devnull, stderr = devnull); wait = false)
                        local sh = Int32(0)
                        local sl = Int32(0)
                        try
                            sh, sl = _wait_shell_sleep(sh_pf, sl_pf)
                            @test sh > Int32(1) && sl > Int32(1)
                            ok_sh, _, sh_sid = _budget_read_pgrp_sid(sh)
                            ok_sl, sl_pg, sl_sid = _budget_read_pgrp_sid(sl)
                            @test ok_sh && ok_sl && sl_sid != sh_sid && sl_pg == sl
                            Dset = UInt64(5_000_000_000)
                            Strata._platform_test_force_state[] = UInt8('T')
                            Strata._platform_test_clock_script[] = _step_clock_before(Dset, UInt64(1_000), 256)
                            Strata._platform_test_clock_i[] = 1
                            Strata._PLATFORM_TEST_THROW_AFTER_FREEZE[] = true
                            tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=issue136tail\0")
                            threw = false
                            try
                                Strata._platform_kill_tree_linux_scan!(Cint(sh), tag_buf, UInt64(2_000_000_000))
                            catch err
                                threw = err isa ErrorException && err.msg == "platform-scan-throw"
                            end
                            @test threw
                            @test _budget_wait_pid_dead(sl)
                            @test _proc_state(sl) != UInt8('T')
                        finally
                            _cleanup_budget_tree(proc, sh, sl)
                            _reset_kill_hooks!()
                        end
                    end

                    # Pass 1 does not SIGKILL. freeze_ok is true and killed_child
                    # stays false, so the scan returns false. The deadline is
                    # already expired, so the /proc walk does not mark anyone.
                    let
                        # Above pid_max, so the pid is not a process. A table sized by
                        # this value is still a few megabytes, not the address space.
                        fake = Cint(4_194_304)
                        _reset_kill_hooks!()
                        try
                            Strata._platform_test_force_state[] = UInt8('T')
                            Strata._platform_test_clock_script[] = UInt64[UInt64(1)]
                            Strata._platform_test_clock_i[] = 1
                            Strata._PLATFORM_TEST_SKIP_PASS1_KILL[] = true
                            Strata._PLATFORM_TEST_EXPIRE_AFTER_FREEZE[] = true
                            tag_buf = Vector{UInt8}("_STRATA_PROBE_TAG=issue136ret\0")
                            scanned = Strata._platform_kill_tree_linux_scan!(fake, tag_buf, UInt64(2_000_000_000))
                            @test scanned == false
                            @test Strata._platform_last_freeze_ok[] == true
                        finally
                            _reset_kill_hooks!()
                        end
                    end
                end
            end
        else
            @test_skip "requires 64-bit Linux"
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
                else
                    @test_skip "requires Linux (/proc)"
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
                    @test_skip "requires Linux (/proc)"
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
                else
                    @test_skip "requires Linux (/proc)"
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
                else
                    @test_skip "requires Linux (/proc)"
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
                else
                    @test_skip "requires Linux (/proc)"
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
                else
                    @test_skip "requires Linux (/proc)"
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
                else
                    @test_skip "requires Linux (/proc)"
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
                else
                    @test_skip "requires Linux (/proc)"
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
                else
                    @test_skip "requires Linux (/proc)"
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
