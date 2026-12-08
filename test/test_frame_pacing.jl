using Test
using Strata

if !@isdefined(assert_zero_dynamic_dispatch)
    function _fp_is_builtin_or_intrinsic(callee)
        callee isa Core.Builtin && return true
        callee isa Core.IntrinsicFunction && return true
        if callee isa GlobalRef && isdefined(callee.mod, callee.name)
            val = getfield(callee.mod, callee.name)
            return val isa Core.Builtin || val isa Core.IntrinsicFunction
        end
        return false
    end
    function assert_zero_dynamic_dispatch(f, argtypes)
        cts = code_typed(f, argtypes; optimize = true)
        @test length(cts) == 1
        ir, rettype = cts[1]
        @test isconcretetype(rettype) || rettype === Nothing
        dynamic_calls = Any[]
        for stmt in ir.code
            if stmt isa Expr && stmt.head === :call
                callee = stmt.args[1]
                if !_fp_is_builtin_or_intrinsic(callee)
                    push!(dynamic_calls, stmt)
                end
            end
        end
        if !isempty(dynamic_calls)
            @warn "Dynamic calls found in $f$argtypes" dynamic_calls
        end
        @test isempty(dynamic_calls)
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

        decode_sdl_event!(_fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_HIDDEN), inp)
        decode_sdl_event!(_fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_MINIMIZED), inp)
        decode_sdl_event!(_fp_make_window_event(UInt32(1), Strata.SDL_WINDOWEVENT_MAXIMIZED), inp)
        @test inp.window_minimized == false && inp.window_visible == true && inp.window_exposed == true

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

        # _apply_window_flags! resync & post-resync window_exposed heal
        Strata._apply_window_flags!(inp, Strata.SDL_WINDOW_HIDDEN | Strata.SDL_WINDOW_MINIMIZED)
        @test inp.window_visible == false && inp.window_minimized == true && inp.window_focused == false
        inp.window_exposed = false
        Strata._apply_window_flags!(inp, Strata.SDL_WINDOW_SHOWN | Strata.SDL_WINDOW_INPUT_FOCUS)
        @test inp.window_visible == true && inp.window_minimized == false && inp.window_focused == true
        @test inp.window_exposed == true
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

        any_shown, any_hid, any_foc, any_exp, min_rw, any_full = Strata._wm_visibility_summary(wm)
        @test any_shown == true
        @test any_hid == true
        @test any_foc == false
        @test any_exp == true
        @test min_rw == Int32(0)
        @test any_full == false
        @test Strata._frame_wait_ms(
            idle_wait = true, visible = any_shown, minimized = !any_shown && any_hid,
            focused = any_foc, exposed = any_exp, redraw_ms = min_rw, idle_throttle = !any_full
        ) == Int32(0)

        # De Morgan regression check: W1 hidden (vis=false, minz=false) + W2 minimized (vis=true, minz=true)
        # Zero windows are shown -> must throttle to 250 ms (no 0 ms busy-spin even with !idle_throttle)
        w1.input.window_visible = false
        w1.input.window_minimized = false
        w2.input.window_visible = true
        w2.input.window_minimized = true
        ui_set_idle_throttle!(w2.ui, false)
        any_shown2, any_hid2, _, _, _, any_full2 = Strata._wm_visibility_summary(wm)
        @test any_shown2 == false
        @test any_hid2 == true
        @test any_full2 == false
        @test Strata._frame_wait_ms(
            idle_wait = false, visible = any_shown2, minimized = !any_shown2 && any_hid2,
            focused = false, exposed = false, redraw_ms = Int32(0), idle_throttle = !any_full2
        ) == Int32(250)

        # Opt-out on visible secondary window
        w2.input.window_minimized = false
        ui_set_idle_throttle!(w2.ui, false)
        _, _, _, _, _, any_full3 = Strata._wm_visibility_summary(wm)
        @test any_full3 == true

        # Minimized Dev Inspector skips rendering/presentation
        insp_tag = widget_id("app_dev_insp")
        i_insp = wm_open_window!(wm, "Dev Inspector", 360, 680; tag = insp_tag, primary = false)
        iw = wm.windows[i_insp]
        iw.input.window_minimized = true
        f_before = iw.ui.frame_index
        Strata._app_wm_step_inspector!(wm, w1, insp_tag)
        @test iw.ui.frame_index == f_before
        wm_destroy!(wm)
    end

    @testset "Dirty Texture2D & active input settle" begin
        inp = InputState()
        ui = UIContext(atlas, inp)
        tex = Texture2D(4, 4)

        begin_frame!(ui, Rect(0.0f0, 0.0f0, 64.0f0, 64.0f0), 0.016f0)
        ui_image!(ui, widget_id("img_dirty"), tex; width = 16.0f0, height = 16.0f0)
        @test ui_needs_redraw(ui) == true
        end_frame!(ui, DrawList(64))

        # Next frame with unchanged texture settles to idle
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 64.0f0, 64.0f0), 0.016f0)
        ui_image!(ui, widget_id("img_dirty"), tex; width = 16.0f0, height = 16.0f0)
        @test ui_needs_redraw(ui) == false
        end_frame!(ui, DrawList(64))

        # Marking texture dirty triggers redraw again
        texture_mark_dirty!(tex)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 64.0f0, 64.0f0), 0.016f0)
        ui_image!(ui, widget_id("img_dirty"), tex; width = 16.0f0, height = 16.0f0)
        @test ui_needs_redraw(ui) == true
        end_frame!(ui, DrawList(64))

        # Active input triggers 1 settle frame in _wm_visibility_summary
        wm = WindowManager(atlas; backend = BACKEND_CPU, headless = true)
        idx = wm_open_window!(wm, "InputSettle", 64, 64; tag = widget_id("iset"), primary = true)
        mw = wm.windows[idx]
        wm_begin_frame_inputs!(wm) # clears initial window_exposed
        mw.input.mouse_clicked = true
        _, _, _, _, rw_active, _ = Strata._wm_visibility_summary(wm)
        @test rw_active == Int32(0)
        wm_begin_frame_inputs!(wm)
        _, _, _, _, rw_idle, _ = Strata._wm_visibility_summary(wm)
        @test rw_idle == Int32(-1)
        wm_destroy!(wm)
    end

    @testset "Deterministic loop-level tests (_app_interactive_step!)" begin
        mutable struct _FPLoopState
            live::Bool
            opt_out::Bool
            color::ColorRGBA
        end
        function _fp_loop_step!(st::_FPLoopState, inp::InputState, dt::Float32, w::Float32, h::Float32)
            return nothing
        end
        function _fp_loop_render!(list::DrawList, st::_FPLoopState, ui::UIContext, w::Float32, h::Float32, metrics::AppMetrics)
            reset!(list)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
            ui_set_idle_throttle!(ui, !st.opt_out)
            st.live && ui_request_frame!(ui)
            ui_rect!(ui, st.color; width = w, height = h)
            end_frame!(ui, list)
            return nothing
        end

        # 1. Static UI: Frame 1 waits 0 ms (window_exposed), Frame 2 waits 100 ms focused / 250 ms unfocused
        wm = WindowManager(atlas; backend = BACKEND_CPU, headless = true)
        pidx = wm_open_window!(wm, "LoopStatic", 64, 64; tag = widget_id("lstatic"), primary = true)
        mw = wm.windows[pidx]
        cfg = AppConfig(; idle_wait = true, headless = true, backend = BACKEND_CPU, width = 64, height = 64)
        st = _FPLoopState(false, false, rgba(0x10, 0x20, 0x30, 0xFF))
        metrics = AppMetrics()
        loop = Strata._AppLoopState()
        srv = DevServer(; no_auth = true)
        dev_ui = UIContext(atlas, mw.input)
        ccache = Strata.SDLCursorCache()
        itag = widget_id("app_dev_insp")

        @test Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_loop_render!, _fp_loop_step!, cfg, metrics, mw.ui.theme, dev_ui, false, srv, UInt32[], ccache, itag, nothing)
        @test loop.last_wait_ms == Int32(0)
        @test loop.render_count == 1 && metrics.frame_count == 1

        @test Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_loop_render!, _fp_loop_step!, cfg, metrics, mw.ui.theme, dev_ui, false, srv, UInt32[], ccache, itag, nothing)
        @test loop.last_wait_ms == Int32(100)

        mw.input.window_focused = false
        @test Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_loop_render!, _fp_loop_step!, cfg, metrics, mw.ui.theme, dev_ui, false, srv, UInt32[], ccache, itag, nothing)
        @test loop.last_wait_ms == Int32(250)

        # 2. Unfocused live feed: NOT throttled to 250 ms
        st.live = true
        @test Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_loop_render!, _fp_loop_step!, cfg, metrics, mw.ui.theme, dev_ui, false, srv, UInt32[], ccache, itag, nothing)
        @test Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_loop_render!, _fp_loop_step!, cfg, metrics, mw.ui.theme, dev_ui, false, srv, UInt32[], ccache, itag, nothing)
        @test loop.last_wait_ms == Int32(0)

        # 3. Full-rate opt-out disables idle throttling (unfocused & focused, no-input)
        st.live = false
        st.opt_out = true
        @test Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_loop_render!, _fp_loop_step!, cfg, metrics, mw.ui.theme, dev_ui, false, srv, UInt32[], ccache, itag, nothing)
        @test Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_loop_render!, _fp_loop_step!, cfg, metrics, mw.ui.theme, dev_ui, false, srv, UInt32[], ccache, itag, nothing)
        @test loop.last_wait_ms == Int32(0)
        mw.input.window_focused = true
        @test Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_loop_render!, _fp_loop_step!, cfg, metrics, mw.ui.theme, dev_ui, false, srv, UInt32[], ccache, itag, nothing)
        @test loop.last_wait_ms == Int32(0)

        # 4. Minimize freezes render_count & metrics.frame_count while advancing step_count & skipped_frames, then RESTORED resumes
        st.opt_out = false
        mw.input.window_minimized = true
        rc_before = loop.render_count
        fc_before = metrics.frame_count
        sc_before = loop.step_count
        @test Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_loop_render!, _fp_loop_step!, cfg, metrics, mw.ui.theme, dev_ui, false, srv, UInt32[], ccache, itag, nothing)
        @test loop.last_wait_ms == Int32(250)
        @test loop.step_count == sc_before + 1
        @test loop.skipped_frames == Int32(1)
        @test loop.render_count == rc_before
        @test metrics.frame_count == fc_before

        decode_sdl_event!(_fp_make_window_event(mw.win_id, Strata.SDL_WINDOWEVENT_RESTORED), mw.input)
        @test Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_loop_render!, _fp_loop_step!, cfg, metrics, mw.ui.theme, dev_ui, false, srv, UInt32[], ccache, itag, nothing)
        @test loop.last_wait_ms == Int32(0)
        @test loop.render_count == rc_before + 1
        @test metrics.frame_count == fc_before + 1
        @test loop.skipped_frames == Int32(0)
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

        mutable struct _FPCapState
            color::ColorRGBA
        end
        _fp_cap_step!(st::_FPCapState, inp::InputState, dt::Float32, w::Float32, h::Float32) = nothing
        function _fp_cap_render!(list::DrawList, st::_FPCapState, ui::UIContext, w::Float32, h::Float32, metrics::AppMetrics)
            reset!(list)
            begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
            ui_rect!(ui, st.color; width = w, height = h)
            end_frame!(ui, list)
            return nothing
        end

        # Full end-to-end loop capture test inside mktempdir with TMPDIR/TEMP/TMP set
        mktempdir() do td
            withenv("TMPDIR" => td, "TEMP" => td, "TMP" => td) do
                wm = WindowManager(atlas; backend = BACKEND_CPU, headless = true)
                pidx = wm_open_window!(wm, "HiddenCap", 32, 32; tag = widget_id("hcap"), primary = true)
                mw = wm.windows[pidx]
                cfg = AppConfig(; idle_wait = true, headless = true, backend = BACKEND_CPU, width = 32, height = 32)
                st = _FPCapState(rgba(0xAA, 0x22, 0x11, 0xFF))
                metrics = AppMetrics()
                loop = Strata._AppLoopState()
                dev_ui = UIContext(atlas, mw.input)
                ccache = Strata.SDLCursorCache()
                itag = widget_id("app_dev_insp")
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

                # (1) Mode :last_frame BEFORE any frame rendered -> DEV_MSG_ERR 503, render_count stays 0
                mw.input.window_minimized = true
                dev_server_set_hidden_capture!(srv, :last_frame)
                @test dev_client_req_capture!(cli)
                for _ in 1:20
                    dev_client_poll!(cli)
                    Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_cap_render!, _fp_cap_step!, cfg, metrics, mw.ui.theme, dev_ui, true, srv, cap_pix, ccache, itag, nothing)
                    dev_client_poll!(cli)
                    cli.last_err != UInt16(0) && break
                    sleep(0.005)
                end
                @test cli.last_err == UInt16(503)
                @test loop.render_count == 0

                # (2) Mode :render (default) while hidden/minimized -> runs render_fn and returns fresh PNG pixels
                dev_server_set_hidden_capture!(srv, :render)
                st.color = rgba(0x11, 0xCC, 0x33, 0xFF)
                cli.last_capture_path = ""
                @test dev_client_req_capture!(cli)
                for _ in 1:20
                    dev_client_poll!(cli)
                    Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_cap_render!, _fp_cap_step!, cfg, metrics, mw.ui.theme, dev_ui, true, srv, cap_pix, ccache, itag, nothing)
                    dev_client_poll!(cli)
                    !isempty(cli.last_capture_path) && break
                    sleep(0.005)
                end
                @test loop.render_count >= 1
                @test !isempty(cli.last_capture_path) && isfile(cli.last_capture_path)
                @test startswith(cli.last_capture_path, td)
                tex_render = load_png(cli.last_capture_path)
                @test tex_render !== nothing
                @test tex_render.pixels[16 * 32 + 16] == rgba(0x11, 0xCC, 0x33, 0xFF).argb

                # (3) Visible capture gets frame k (not k-1), then minimize + change color + :last_frame returns pre-minimize frame
                mw.input.window_minimized = false
                mw.input.window_exposed = true
                st.color = rgba(0x22, 0x44, 0xEE, 0xFF)
                cli.last_capture_path = ""
                @test dev_client_req_capture!(cli)
                for _ in 1:20
                    dev_client_poll!(cli)
                    Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_cap_render!, _fp_cap_step!, cfg, metrics, mw.ui.theme, dev_ui, true, srv, cap_pix, ccache, itag, nothing)
                    dev_client_poll!(cli)
                    !isempty(cli.last_capture_path) && break
                    sleep(0.005)
                end
                tex_vis = load_png(cli.last_capture_path)
                @test tex_vis !== nothing && tex_vis.pixels[16 * 32 + 16] == rgba(0x22, 0x44, 0xEE, 0xFF).argb

                # Now minimize, change state color, switch to :last_frame -> render_count must NOT advance, PNG has pre-minimize color
                mw.input.window_minimized = true
                st.color = rgba(0xFF, 0x00, 0xFF, 0xFF)
                dev_server_set_hidden_capture!(srv, :last_frame)
                rc_pre_min = loop.render_count
                cli.last_capture_path = ""
                @test dev_client_req_capture!(cli)
                for _ in 1:20
                    dev_client_poll!(cli)
                    Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_cap_render!, _fp_cap_step!, cfg, metrics, mw.ui.theme, dev_ui, true, srv, cap_pix, ccache, itag, nothing)
                    dev_client_poll!(cli)
                    !isempty(cli.last_capture_path) && break
                    sleep(0.005)
                end
                @test loop.render_count == rc_pre_min
                tex_last = load_png(cli.last_capture_path)
                @test tex_last !== nothing && tex_last.pixels[16 * 32 + 16] == rgba(0x22, 0x44, 0xEE, 0xFF).argb

                # (4) has_snapshot guard: if :last_frame is switched on at runtime after GL window is already
                #     hidden/minimized with no snapshot (has_snapshot == false), return DEV_MSG_ERR 503 (not 1x1 placeholder)
                loop.has_rendered_frame = true
                loop.has_snapshot = false
                cli.last_err = UInt16(0)
                cli.last_capture_path = ""
                dev_server_set_hidden_capture!(srv, :last_frame)
                @test dev_client_req_capture!(cli)
                for _ in 1:20
                    dev_client_poll!(cli)
                    Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_cap_render!, _fp_cap_step!, cfg, metrics, mw.ui.theme, dev_ui, true, srv, cap_pix, ccache, itag, nothing)
                    dev_client_poll!(cli)
                    cli.last_err != UInt16(0) && break
                    sleep(0.005)
                end
                @test cli.last_err == UInt16(503)
                @test isempty(cli.last_capture_path)
                @test loop.render_count == rc_pre_min

                # (5) Mixed runtime mode transition: hidden :render (C1) -> show & render newer frame (C2)
                #     while still :render -> minimize -> switch to :last_frame -> capture must return
                #     either 503 or C2 (latest), NEVER stale C1.
                c1 = rgba(0xAA, 0x11, 0x22, 0xFF)
                c2 = rgba(0x33, 0xDD, 0x55, 0xFF)
                mw.input.window_minimized = true
                dev_server_set_hidden_capture!(srv, :render)
                st.color = c1
                cli.last_err = UInt16(0)
                cli.last_capture_path = ""
                @test dev_client_req_capture!(cli)
                for _ in 1:20
                    dev_client_poll!(cli)
                    Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_cap_render!, _fp_cap_step!, cfg, metrics, mw.ui.theme, dev_ui, true, srv, cap_pix, ccache, itag, nothing)
                    dev_client_poll!(cli)
                    !isempty(cli.last_capture_path) && break
                    sleep(0.005)
                end
                tex_c1 = load_png(cli.last_capture_path)
                @test tex_c1 !== nothing && tex_c1.pixels[16 * 32 + 16] == c1.argb

                # Show window and render newer frame C2 while still :render
                mw.input.window_minimized = false
                mw.input.window_exposed = true
                st.color = c2
                @test Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_cap_render!, _fp_cap_step!, cfg, metrics, mw.ui.theme, dev_ui, true, srv, cap_pix, ccache, itag, nothing)

                # Minimize and switch to :last_frame at runtime -> must return C2 (not stale C1)
                mw.input.window_minimized = true
                dev_server_set_hidden_capture!(srv, :last_frame)
                cli.last_err = UInt16(0)
                cli.last_capture_path = ""
                rc_mixed = loop.render_count
                @test dev_client_req_capture!(cli)
                for _ in 1:20
                    dev_client_poll!(cli)
                    Strata._app_interactive_step!(loop, wm, pidx, mw, st, _fp_cap_render!, _fp_cap_step!, cfg, metrics, mw.ui.theme, dev_ui, true, srv, cap_pix, ccache, itag, nothing)
                    dev_client_poll!(cli)
                    (!isempty(cli.last_capture_path) || cli.last_err != UInt16(0)) && break
                    sleep(0.005)
                end
                @test loop.render_count == rc_mixed
                if cli.last_err != UInt16(0)
                    @test cli.last_err == UInt16(503)
                else
                    tex_mixed = load_png(cli.last_capture_path)
                    @test tex_mixed !== nothing
                    @test tex_mixed.pixels[16 * 32 + 16] == c2.argb
                    @test tex_mixed.pixels[16 * 32 + 16] != c1.argb
                end

                dev_client_disconnect!(cli)
                dev_server_stop!(srv)
                wm_destroy!(wm)
            end
        end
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
        assert_zero_dynamic_dispatch(Strata._dev_server_cap_ms, (DevServer,))
        assert_zero_dynamic_dispatch(dev_server_hidden_capture, (DevServer,))
        assert_zero_dynamic_dispatch(Core.kwcall, (NamedTuple{(:idle_wait, :visible, :minimized, :focused, :exposed, :redraw_ms, :elapsed_ms, :dev_cap_ms, :vsync, :idle_throttle), Tuple{Bool, Bool, Bool, Bool, Bool, Int32, Int32, Int32, Bool, Bool}}, typeof(Strata._frame_wait_ms)))

        wm_destroy!(wm)
    end
end
