using Test
using Strata

if !@isdefined(assert_zero_dynamic_dispatch)
    function _fp_has_dynamic_dispatch(f, argtypes)::Bool
        for (ci, _) in code_typed(f, argtypes)
            for stmt in ci.code
                if stmt isa Expr && stmt.head === :call
                    callee = stmt.args[1]
                    if callee isa GlobalRef && callee.name === :jl_apply_generic
                        return true
                    end
                end
            end
        end
        return false
    end
    function assert_zero_dynamic_dispatch(f, argtypes)
        @test !_fp_has_dynamic_dispatch(f, argtypes)
    end
end

function _fp_make_window_event(win_id::UInt32, wev::UInt8)::Vector{UInt8}
    buf = zeros(UInt8, 56)
    GC.@preserve buf begin
        p = pointer(buf)
        unsafe_store!(Ptr{UInt32}(p), Strata.SDL_WINDOWEVENT)
        unsafe_store!(Ptr{UInt32}(p + 8), win_id)
        unsafe_store!(Ptr{UInt8}(p + 12), wev)
    end
    return buf
end

@testset "Frame Pacing, Visibility & Capture Modes (F1)" begin
    atlas = empty_sdf_atlas()

    @testset "UIContext frame request API & mutant killers" begin
        inp = InputState()
        ui = UIContext(atlas, inp)
        @test !ui_needs_redraw(ui)
        @test ui_redraw_wait_ms(ui) == Int32(-1)
        @test ui_idle_throttle(ui) == true

        # FP-M1: NaN ignored
        ui_request_frame_after!(ui, NaN)
        @test ui_redraw_wait_ms(ui) == Int32(-1)
        @test !ui_needs_redraw(ui)
        ui_request_frame_after!(ui, NaN32)
        @test ui_redraw_wait_ms(ui) == Int32(-1)

        # FP-M2: +Inf ignored
        ui_request_frame_after!(ui, Inf)
        @test ui_redraw_wait_ms(ui) == Int32(-1)
        ui_request_frame_after!(ui, Inf32)
        @test ui_redraw_wait_ms(ui) == Int32(-1)

        # FP-M3: <= 0 and -Inf trigger immediate frame
        ui_request_frame_after!(ui, 0.0f0)
        @test ui_redraw_wait_ms(ui) == Int32(0) && ui_needs_redraw(ui)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 100.0f0, 100.0f0), 0.016f0)
        ui_request_frame_after!(ui, -5)
        @test ui_redraw_wait_ms(ui) == Int32(0) && ui_needs_redraw(ui)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 100.0f0, 100.0f0), 0.016f0)
        ui_request_frame_after!(ui, -Inf)
        @test ui_redraw_wait_ms(ui) == Int32(0) && ui_needs_redraw(ui)

        # FP-M4: min reduction in both orders
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 100.0f0, 100.0f0), 0.016f0)
        ui_request_frame_after!(ui, 50)
        ui_request_frame_after!(ui, 10)
        @test ui_redraw_wait_ms(ui) == Int32(10)

        begin_frame!(ui, Rect(0.0f0, 0.0f0, 100.0f0, 100.0f0), 0.016f0)
        ui_request_frame_after!(ui, Int32(10))
        ui_request_frame_after!(ui, Int32(50))
        @test ui_redraw_wait_ms(ui) == Int32(10)

        # Clamping & fractional ms
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 100.0f0, 100.0f0), 0.016f0)
        ui_request_frame_after!(ui, 1.0e12)
        @test ui_redraw_wait_ms(ui) == Int32(86_400_000)
        ui_request_frame_after!(ui, 0.5f0)
        @test ui_redraw_wait_ms(ui) == Int32(1)

        # FP-M5: begin_frame! resets redraw_requested / redraw_after_ms, preserves idle_throttle
        ui_set_idle_throttle!(ui, false)
        ui_request_frame!(ui)
        @test ui_needs_redraw(ui) && ui_redraw_wait_ms(ui) == Int32(0)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 100.0f0, 100.0f0), 0.016f0)
        @test !ui_needs_redraw(ui)
        @test ui_redraw_wait_ms(ui) == Int32(-1)
        @test ui_idle_throttle(ui) == false
        ui_set_idle_throttle!(ui, true)
        @test ui_idle_throttle(ui) == true
    end

    @testset "SDL2 visibility decoding, reset_frame_input!, masked sync, flag resync" begin
        inp = InputState()
        @test inp.window_visible == true
        @test inp.window_minimized == false
        @test inp.window_exposed == false
        @test inp.window_focused == true

        # FP-M6: window events
        decode_sdl_event!(_fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_HIDDEN), inp)
        @test inp.window_visible == false

        decode_sdl_event!(_fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_SHOWN), inp)
        @test inp.window_visible == true && inp.window_exposed == true

        reset_frame_input!(inp)
        @test inp.window_exposed == false

        decode_sdl_event!(_fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_MINIMIZED), inp)
        @test inp.window_minimized == true

        decode_sdl_event!(_fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_MAXIMIZED), inp)
        @test inp.window_minimized == false && inp.window_exposed == true

        reset_frame_input!(inp)
        decode_sdl_event!(_fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_HIDDEN), inp)
        decode_sdl_event!(_fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_MINIMIZED), inp)
        decode_sdl_event!(_fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_RESTORED), inp)
        @test inp.window_minimized == false && inp.window_visible == true && inp.window_exposed == true

        decode_sdl_event!(_fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_EXPOSED), inp)
        @test inp.window_exposed == true

        decode_sdl_event!(_fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_FOCUS_LOST), inp)
        @test inp.window_focused == false && inp.window_visible == true

        # FP-M7: reset_frame_input! preserves visible/minimized, clears exposed
        inp.window_visible = false
        inp.window_minimized = true
        inp.window_exposed = true
        reset_frame_input!(inp)
        @test inp.window_visible == false
        @test inp.window_minimized == true
        @test inp.window_exposed == false

        # FP-M8: _dev_sync_masked_input! forwards visibility fields
        masked = InputState()
        inp.window_visible = false
        inp.window_minimized = true
        inp.window_exposed = true
        inp.window_focused = false
        Strata._dev_sync_masked_input!(masked, inp)
        @test masked.window_visible == false
        @test masked.window_minimized == true
        @test masked.window_exposed == true
        @test masked.window_focused == false

        # _apply_window_flags! resync
        Strata._apply_window_flags!(inp, Strata.SDL_WINDOW_HIDDEN | Strata.SDL_WINDOW_MINIMIZED)
        @test inp.window_visible == false && inp.window_minimized == true && inp.window_focused == false
        Strata._apply_window_flags!(inp, Strata.SDL_WINDOW_SHOWN | Strata.SDL_WINDOW_INPUT_FOCUS)
        @test inp.window_visible == true && inp.window_minimized == false && inp.window_focused == true
    end

    @testset "_frame_wait_ms policy & owner decisions" begin
        # Owner Decision 1: unfocused idle throttles to 250 ms, focused idle to 100 ms
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = true, minimized = false, focused = false,
            exposed = false, redraw_ms = Int32(-1)
        ) == Int32(250)
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = true, minimized = false, focused = true,
            exposed = false, redraw_ms = Int32(-1)
        ) == Int32(100)

        # Additional F1 requirement (1): unfocused window with live feed / pending updates is NOT throttled to 250 ms
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = true, minimized = false, focused = false,
            exposed = false, redraw_ms = Int32(0), vsync = true
        ) == Int32(0)
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = true, minimized = false, focused = false,
            exposed = false, redraw_ms = Int32(0), vsync = false
        ) == Int32(16)
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = true, minimized = false, focused = false,
            exposed = false, redraw_ms = Int32(33)
        ) == Int32(33)

        # Additional F1 requirement (2): full-rate opt-out disables idle throttling (focused, unfocused, no-input)
        for foc in (true, false)
            @test Strata._frame_wait_ms(
                idle_wait = true, visible = true, minimized = false, focused = foc,
                exposed = false, redraw_ms = Int32(-1), idle_throttle = false
            ) == Int32(0)
        end

        # FP-M9: minimized/hidden overrides !idle_wait and redraw_ms == 0
        @test Strata._frame_wait_ms(
            idle_wait = false, visible = true, minimized = true, focused = true,
            exposed = true, redraw_ms = Int32(0)
        ) == Int32(250)
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = false, minimized = false, focused = true,
            exposed = true, redraw_ms = Int32(0)
        ) == Int32(250)

        # FP-M10: vsync + redraw_ms == 0 -> 0 (fixes --idle-wait stutter)
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = true, minimized = false, focused = true,
            exposed = false, redraw_ms = Int32(0), vsync = true
        ) == Int32(0)

        # FP-M11: elapsed_ms subtraction
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = true, minimized = false, focused = true,
            exposed = false, redraw_ms = Int32(0), elapsed_ms = Int32(5), vsync = false
        ) == Int32(11)
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = true, minimized = false, focused = true,
            exposed = false, redraw_ms = Int32(20), elapsed_ms = Int32(5)
        ) == Int32(15)

        # FP-M12: dev_cap_ms
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = false, minimized = false, focused = false,
            exposed = false, redraw_ms = Int32(-1), dev_cap_ms = Int32(-1)
        ) == Int32(250)
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = false, minimized = false, focused = false,
            exposed = false, redraw_ms = Int32(-1), dev_cap_ms = Int32(8)
        ) == Int32(8)
    end

    @testset "Multi-window _wm_visibility_summary isolation" begin
        wm = WindowManager(atlas; backend = BACKEND_CPU, headless = true)
        i1 = wm_open_window!(wm, "Main", 320, 240; tag = widget_id("main"), primary = true)
        i2 = wm_open_window!(wm, "Insp", 320, 240; tag = widget_id("insp"), primary = false)
        w1 = wm.windows[i1]
        w2 = wm.windows[i2]

        # Primary minimized + unfocused, secondary visible + requesting frame
        w1.input.window_minimized = true
        w1.input.window_focused = false
        w2.input.window_minimized = false
        w2.input.window_focused = false
        ui_request_frame!(w2.ui)

        any_vis, all_min, any_foc, any_exp, min_rw, any_full = Strata._wm_visibility_summary(wm)
        @test any_vis == true
        @test all_min == false
        @test any_foc == false
        @test any_exp == false
        @test min_rw == Int32(0)
        @test any_full == false
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = any_vis, minimized = all_min,
            focused = any_foc, exposed = any_exp, redraw_ms = min_rw, idle_throttle = !any_full
        ) == Int32(0)

        # Opt-out on secondary window
        ui_set_idle_throttle!(w2.ui, false)
        _, _, _, _, _, any_full2 = Strata._wm_visibility_summary(wm)
        @test any_full2 == true
        wm_destroy!(wm)
    end

    @testset "Hidden/minimized DevServer capture modes (:render vs :last_frame)" begin
        @test AppConfig().dev_hidden_capture === :render
        @test AppConfig(; dev_hidden_capture = :last_frame).dev_hidden_capture === :last_frame
        @test_throws ArgumentError AppConfig(; dev_hidden_capture = :invalid)
        @test parse_app_args(AppConfig(), ["--dev-hidden-capture=last_frame"]).dev_hidden_capture === :last_frame
        @test parse_app_args(AppConfig(; dev_hidden_capture = :last_frame), ["--dev-hidden-capture=render"]).dev_hidden_capture === :render

        srv = DevServer(; no_auth = true)
        @test dev_server_hidden_capture(srv) === :render
        dev_server_set_hidden_capture!(srv, :last_frame)
        @test dev_server_hidden_capture(srv) === :last_frame
        @test_throws ArgumentError dev_server_set_hidden_capture!(srv, :bogus)

        # Headless e2e check of both modes via _app_handle_hidden_capture!
        wm = WindowManager(atlas; backend = BACKEND_CPU, headless = true)
        pidx = wm_open_window!(wm, "HiddenCap", 64, 64; tag = widget_id("hcap"), primary = true)
        mw = wm.windows[pidx]
        cap_pix = UInt32[]

        @test dev_server_start!(srv; port = UInt16(0))
        cli = DevClient()
        @test dev_client_connect!(cli, "127.0.0.1", srv.port)
        for _ in 1:20
            dev_server_poll!(srv, mw.ui)
            dev_client_poll!(cli)
            cli.authenticated && break
            sleep(0.005)
        end
        @test cli.authenticated

        # Mode (b) :last_frame with NO last frame yet -> DEV_MSG_ERR 503
        dev_server_set_hidden_capture!(srv, :last_frame)
        @test dev_client_req_capture!(cli)
        for _ in 1:20
            dev_client_poll!(cli)
            dev_server_poll!(srv, mw.ui)
            srv.capture_requested && break
            sleep(0.005)
        end
        @test srv.capture_requested
        has_frame = Strata._app_handle_hidden_capture!(srv, wm, pidx, mw, BACKEND_CPU, cap_pix, false)
        @test has_frame == false
        for _ in 1:20
            dev_server_poll!(srv, mw.ui)
            dev_client_poll!(cli)
            cli.last_err != UInt16(0) && break
            sleep(0.005)
        end
        @test cli.last_err == UInt16(503)

        # Mode (a) :render (default) -> renders fresh frame offscreen and returns PNG
        dev_server_set_hidden_capture!(srv, :render)
        begin_frame!(mw.ui, Rect(0.0f0, 0.0f0, 64.0f0, 64.0f0), 0.016f0)
        ui_rect!(mw.ui, rgba(0xFF, 0x00, 0x00, 0xFF); width = 32.0f0, height = 32.0f0)
        end_frame!(mw.ui, mw.list)
        @test dev_client_req_capture!(cli)
        for _ in 1:20
            dev_client_poll!(cli)
            dev_server_poll!(srv, mw.ui)
            srv.capture_requested && break
            sleep(0.005)
        end
        has_frame = Strata._app_handle_hidden_capture!(srv, wm, pidx, mw, BACKEND_CPU, cap_pix, false)
        @test has_frame == true
        for _ in 1:20
            dev_server_poll!(srv, mw.ui)
            dev_client_poll!(cli)
            !isempty(cli.last_capture_path) && break
            sleep(0.005)
        end
        @test !isempty(cli.last_capture_path) && isfile(cli.last_capture_path)

        # Mode (b) :last_frame WITH existing frame -> stays paused (does not re-execute mw.list) and returns last frame
        sentinel = UInt32(0xFF112233)
        fill!(mw.fb.pixels, sentinel)
        cli.last_capture_path = ""
        dev_server_set_hidden_capture!(srv, :last_frame)
        @test dev_client_req_capture!(cli)
        for _ in 1:20
            dev_client_poll!(cli)
            dev_server_poll!(srv, mw.ui)
            srv.capture_requested && break
            sleep(0.005)
        end
        has_frame = Strata._app_handle_hidden_capture!(srv, wm, pidx, mw, BACKEND_CPU, cap_pix, true)
        @test has_frame == true
        @test mw.fb.pixels[1] == sentinel
        for _ in 1:20
            dev_server_poll!(srv, mw.ui)
            dev_client_poll!(cli)
            !isempty(cli.last_capture_path) && break
            sleep(0.005)
        end
        @test !isempty(cli.last_capture_path) && isfile(cli.last_capture_path)

        dev_client_disconnect!(cli)
        dev_server_stop!(srv)
        wm_destroy!(wm)
    end

    @testset "Zero allocations & zero dynamic dispatch" begin
        inp = InputState()
        ui = UIContext(atlas, inp)
        ev = _fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_MINIMIZED)
        wm = WindowManager(atlas; backend = BACKEND_CPU, headless = true)
        wm_open_window!(wm, "Alloc", 64, 64; tag = widget_id("alloc"), primary = true)

        # Warmup
        ui_request_frame!(ui)
        ui_request_frame_after!(ui, Int32(10))
        ui_request_frame_after!(ui, 10)
        ui_request_frame_after!(ui, 10.0f0)
        ui_request_frame_after!(ui, 10.0)
        ui_redraw_wait_ms(ui)
        ui_idle_throttle(ui)
        ui_set_idle_throttle!(ui, true)
        decode_sdl_event!(ev, inp)
        Strata._apply_window_flags!(inp, UInt32(0))
        Strata._frame_wait_ms(idle_wait = true, visible = true, minimized = false, focused = true, exposed = false, redraw_ms = Int32(-1))
        Strata._wm_visibility_summary(wm)

        @test (@allocated ui_request_frame!(ui)) == 0
        @test (@allocated ui_request_frame_after!(ui, Int32(10))) == 0
        @test (@allocated ui_request_frame_after!(ui, 10)) == 0
        @test (@allocated ui_request_frame_after!(ui, 10.0f0)) == 0
        @test (@allocated ui_request_frame_after!(ui, 10.0)) == 0
        @test (@allocated ui_redraw_wait_ms(ui)) == 0
        @test (@allocated ui_idle_throttle(ui)) == 0
        @test (@allocated ui_set_idle_throttle!(ui, true)) == 0
        @test (@allocated decode_sdl_event!(ev, inp)) == 0
        @test (@allocated Strata._apply_window_flags!(inp, UInt32(0))) == 0
        @test (@allocated Strata._frame_wait_ms(idle_wait = true, visible = true, minimized = false, focused = true, exposed = false, redraw_ms = Int32(-1))) == 0
        @test (@allocated Strata._wm_visibility_summary(wm)) == 0

        assert_zero_dynamic_dispatch(ui_request_frame!, (UIContext,))
        assert_zero_dynamic_dispatch(ui_request_frame_after!, (UIContext, Int32))
        assert_zero_dynamic_dispatch(ui_request_frame_after!, (UIContext, Int))
        assert_zero_dynamic_dispatch(ui_request_frame_after!, (UIContext, Float32))
        assert_zero_dynamic_dispatch(ui_request_frame_after!, (UIContext, Float64))
        assert_zero_dynamic_dispatch(ui_redraw_wait_ms, (UIContext,))
        assert_zero_dynamic_dispatch(ui_idle_throttle, (UIContext,))
        assert_zero_dynamic_dispatch(ui_set_idle_throttle!, (UIContext, Bool))
        assert_zero_dynamic_dispatch(decode_sdl_event!, (Vector{UInt8}, InputState))
        assert_zero_dynamic_dispatch(Strata._apply_window_flags!, (InputState, UInt32))
        assert_zero_dynamic_dispatch(Strata._wm_visibility_summary, (WindowManager,))

        wm_destroy!(wm)
    end
end
