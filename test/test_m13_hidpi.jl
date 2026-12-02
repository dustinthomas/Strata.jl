using Test
using Strata

@testset "M13-S2: Live Multi-Monitor Fractional HiDPI Scaling" begin
    @test SDL_WINDOWEVENT_DISPLAY_CHANGED == UInt8(18)

    inp = InputState()
    @test inp.dpi_scale == 1.0f0
    @test inp.display_changed == false

    # Synthetic SDL_WINDOWEVENT_DISPLAY_CHANGED (ev_type=0x200 at 0, winID=1 at 8, wev=18 at 12)
    eb = zeros(UInt8, 56)
    GC.@preserve eb begin
        p = pointer(eb)
        unsafe_store!(Ptr{UInt32}(p), Strata.SDL_WINDOWEVENT)
        unsafe_store!(Ptr{UInt32}(p + 8), UInt32(1))
        unsafe_store!(Ptr{UInt8}(p + 12), SDL_WINDOWEVENT_DISPLAY_CHANGED)
    end
    decode_sdl_event!(eb, inp)
    @test inp.display_changed == true

    reset_frame_input!(inp)
    @test inp.display_changed == false

    # Headless WindowManager fractional scale propagation (1.0x -> 1.25x -> 1.5x -> 2.0x)
    atlas = empty_sdf_atlas()
    wm = WindowManager(atlas; headless = true)
    idx = wm_open_window!(wm, "HiDPI", 640, 400; tag = widget_id("main"))
    mw = wm.windows[idx]
    @test idx == Int32(1)
    @test mw.dpi_scale == 1.0f0
    for s in (1.25f0, 1.5f0, 2.0f0, 1.0f0)
        wm_set_dpi_scale!(mw, s)
        @test mw.dpi_scale == s
        @test mw.input.dpi_scale == s
    end
    @test (@allocated wm_set_dpi_scale!(mw, 1.5f0)) == 0
    @test (@allocated wm_refresh_dpi!(mw)) == 0
    @test (@allocated wm_route_event!(wm, eb)) == 0
    wm_destroy!(wm)
end
