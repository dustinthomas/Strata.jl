using Test
using Strata

@testset "M8-S4: Multi-Window WindowManager & windowID Event Routing" begin
    function _write_u32!(buf::Vector{UInt8}, off::Int, v::UInt32)
        buf[off + 1] = UInt8(v & 0xff)
        buf[off + 2] = UInt8((v >> 8) & 0xff)
        buf[off + 3] = UInt8((v >> 16) & 0xff)
        buf[off + 4] = UInt8((v >> 24) & 0xff)
    end
    function _write_i32!(buf::Vector{UInt8}, off::Int, v::Int32)
        _write_u32!(buf, off, reinterpret(UInt32, v))
    end

    atlas = empty_sdf_atlas()
    wm = WindowManager(atlas; backend = BACKEND_CPU, headless = true)
    @test wm.gl isa GLBackend
    @test wm.gl.window == C_NULL
    t1 = widget_id("win_main")
    t2 = widget_id("win_inspector")
    i1 = wm_open_window!(wm, "Main", 800, 600; tag = t1, primary = true)
    i2 = wm_open_window!(wm, "Inspector", 400, 500; tag = t2, primary = false)
    @test i1 == Int32(1) && i2 == Int32(2)
    @test wm_open_count(wm) == 2
    @test wm_find_by_tag(wm, t1) == i1
    @test wm_find_by_tag(wm, t2) == i2
    # Opening same tag returns existing window
    @test wm_open_window!(wm, "Inspector", 400, 500; tag = t2) == i2

    w1 = wm.windows[i1]
    w2 = wm.windows[i2]
    eb = zeros(UInt8, 56)

    @testset "F9 performance panel" begin
        wm_begin_frame_inputs!(wm)
        fill!(eb, 0x00)
        _write_u32!(eb, 0, Strata.SDL_KEYDOWN)
        _write_u32!(eb, 8, w2.win_id)
        _write_i32!(eb, 20, KEY_F9)
        eb[25] = UInt8(MOD_SHIFT)
        wm_route_event!(wm, eb)
        @test w2.input.last_key == KEY_F9
        @test !w2.stats.visible
        eb[25] = 0
        @test (@allocated wm_route_event!(wm, eb)) == 0
        @test w2.stats.visible && !w1.stats.visible
        @test w2.input.last_key == 0
        eb[14] = 1
        wm_route_event!(wm, eb)
        @test w2.stats.visible
        @test w2.input.last_key == 0
        bg = rgba(5, 8, 12)
        wm_present_window!(wm, i2, bg)
        @test w2.list.count == 0
        @test any(!=(bg.argb), w2.fb.pixels)
        s = w2.stats
        s.since = UInt64(0)
        Strata._sample_stats!(s, UInt64(1))
        Strata._sample_stats!(s, UInt64(250_000_001))
        @test s.fps == 0f0
        s.peak = 1024
        Strata._sample_stats!(s, UInt64(500_000_001))
        @test s.fps == 4f0
        @test s.displayed_peak >= 1024
        @test s.peak == 0
        wm_present_window!(wm, i2, bg)
        s.since = UInt64(1)
        @test (@allocated wm_present_window!(wm, i2, bg)) == 0
        @test w2.list.count == 0
        eb[14] = 0
        wm_route_event!(wm, eb)
        @test !s.visible
        wm_present_window!(wm, i2, bg)
        @test all(==(bg.argb), w2.fb.pixels)
        wm_begin_frame_inputs!(wm)
    end

    # Route mouse click strictly to Window 2
    fill!(eb, 0x00)
    _write_u32!(eb, 0, Strata.SDL_MOUSEBUTTONDOWN)
    _write_u32!(eb, 8, w2.win_id)
    eb[17] = Strata.SDL_BUTTON_LEFT
    eb[19] = UInt8(1)
    _write_i32!(eb, 20, Int32(123))
    _write_i32!(eb, 24, Int32(77))
    @test sdl_event_window_id(eb) == w2.win_id
    @test wm_route_event!(wm, eb) == w2.win_id
    @test w2.input.mouse_clicked && w2.input.mouse_x == 123.0f0 && w2.input.mouse_y == 77.0f0
    @test !w1.input.mouse_clicked && w1.input.mouse_x == 0.0f0

    # Route resize strictly to Window 2
    fill!(eb, 0x00)
    _write_u32!(eb, 0, Strata.SDL_WINDOWEVENT)
    _write_u32!(eb, 8, w2.win_id)
    eb[13] = Strata.SDL_WINDOWEVENT_RESIZED
    _write_i32!(eb, 16, Int32(520))
    _write_i32!(eb, 20, Int32(640))
    wm_route_event!(wm, eb)
    @test w2.width == Int32(520) && w2.height == Int32(640)
    @test w1.width == Int32(800) && w1.height == Int32(600)

    # Steady-state 0 B/frame across both windows
    function _step_wm(mgr)
        wm_begin_frame_inputs!(mgr)
        for idx in (Int32(1), Int32(2))
            mw = mgr.windows[idx]
            reset!(mw.list)
            begin_frame!(mw.ui, Rect(0.0f0, 0.0f0, Float32(mw.width), Float32(mw.height)), 0.016f0)
            begin_panel!(mw.ui, idx == Int32(1) ? "Primary" : "Secondary"; weight = 1.0f0)
            ui_button!(mw.ui, widget_id("mw_btn"), "OK")
            end_container!(mw.ui)
            end_frame!(mw.ui, mw.list)
            wm_present_window!(mgr, idx, rgba(11, 17, 32))
        end
    end
    _step_wm(wm); _step_wm(wm)
    @test (@allocated _step_wm(wm)) == 0

    # Close Window 2 via SDL_WINDOWEVENT_CLOSE -> Window 1 stays open
    fill!(eb, 0x00)
    _write_u32!(eb, 0, Strata.SDL_WINDOWEVENT)
    _write_u32!(eb, 8, w2.win_id)
    eb[13] = Strata.SDL_WINDOWEVENT_CLOSE
    wm_route_event!(wm, eb)
    @test w2.input.close_requested
    @test !w1.input.close_requested
    wm_close_window!(wm, i2)
    @test wm_open_count(wm) == 1
    @test wm_find_by_tag(wm, t2) == Int32(0)

    # SDL_QUIT sets quit_all and primary quit
    fill!(eb, 0x00)
    _write_u32!(eb, 0, Strata.SDL_QUIT)
    wm_route_event!(wm, eb)
    @test wm.quit_all && w1.input.quit

    wm_destroy!(wm)
    @test wm_open_count(wm) == 0
    @test wm.gl isa GLBackend
    @test wm.gl.window == C_NULL

    # Regression: `_gl_inactive` must not splat `ntuple` via `Core._apply_iterate` (fails `--trim=safe`).
    let cts = code_typed(Strata._gl_inactive, (SDFFontAtlas,); optimize = true)
        @test length(cts) == 1
        ir, rt = cts[1]
        @test rt === GLBackend
        has_apply_iter = any(ir.code) do stmt
            stmt isa Expr && stmt.head === :call && (
                stmt.args[1] === Core._apply_iterate ||
                (stmt.args[1] isa GlobalRef && stmt.args[1].name === :_apply_iterate)
            )
        end
        @test !has_apply_iter
    end

    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(sdl_event_window_id, (Vector{UInt8},))
        assert_zero_dynamic_dispatch(wm_begin_frame_inputs!, (WindowManager,))
        assert_zero_dynamic_dispatch(wm_route_event!, (WindowManager, Vector{UInt8}))
        assert_zero_dynamic_dispatch(wm_present_window!, (WindowManager, Int32, ColorRGBA))
        assert_zero_dynamic_dispatch(Strata._gl_inactive, (SDFFontAtlas,))
    end
end
