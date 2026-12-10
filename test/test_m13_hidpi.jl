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

@testset "Windows DPI scaling hint (SDL_WINDOWS_DPI_SCALING)" begin
    # Visible windows on Windows opt in. Hidden windows and other OSes never do.
    @test Strata._sdl_wants_dpi_scaling(true, false)
    @test !Strata._sdl_wants_dpi_scaling(true, true)
    @test !Strata._sdl_wants_dpi_scaling(false, false)
    @test !Strata._sdl_wants_dpi_scaling(false, true)
    @test Strata._sdl_arm_dpi_scaling!(true) === nothing
    @test (@allocated Strata._sdl_wants_dpi_scaling(true, false)) == 0

    # The Windows helper is lowered on every OS, so the hint name, value, and
    # SDL_HINT_DEFAULT priority are checked here. It must not touch the
    # DPI-awareness hint that the quiet-window path pins to "unaware".
    body = string(code_lowered(Strata._sdl_win_arm_dpi_scaling!, ())[1])
    @test occursin("SDL_SetHintWithPriority", body)
    @test occursin("SDL_WINDOWS_DPI_SCALING", body)
    @test occursin("\"1\"", body)
    @test !occursin("SDL_WINDOWS_DPI_AWARENESS", body)
    @test !occursin("\"unaware\"", body)
    @test !occursin("SDL_SetHint,", body)

    # Behavioral check of the default priority: SDL_HINT_DEFAULT lets the
    # SDL_WINDOWS_DPI_SCALING environment variable win, so "0" is a real opt-out.
    # Hints do not need SDL_Init. The hint is reset (not SDL_ClearHints) so other
    # hints set earlier in this process survive.
    gethint(n) = (p = Strata.@_sdl_ccall(:SDL_GetHint, Cstring, (Cstring,), n);
                  p == C_NULL ? nothing : unsafe_string(p))
    resethint() = Strata.@_sdl_ccall(:SDL_ResetHint, Cint, (Cstring,), "SDL_WINDOWS_DPI_SCALING")
    old_env = get(ENV, "SDL_WINDOWS_DPI_SCALING", nothing)
    try
        delete!(ENV, "SDL_WINDOWS_DPI_SCALING")
        resethint()
        Strata._sdl_win_arm_dpi_scaling!()
        @test gethint("SDL_WINDOWS_DPI_SCALING") == "1"    # armed by default
        resethint()
        ENV["SDL_WINDOWS_DPI_SCALING"] = "0"
        Strata._sdl_win_arm_dpi_scaling!()
        @test gethint("SDL_WINDOWS_DPI_SCALING") == "0"    # env opt-out wins at DEFAULT priority
    finally
        old_env === nothing ? delete!(ENV, "SDL_WINDOWS_DPI_SCALING") : (ENV["SDL_WINDOWS_DPI_SCALING"] = old_env)
        resethint()
    end

    # The OpenGL window arms the hint before the first SDL_Init, and passes
    # its hidden flag. The CPU window path stays out until its framebuffer is
    # drawable-sized (RenderCopy would otherwise nearest-neighbor stretch it).
    gl_body = ""
    for n in names(Strata; all = true)
        startswith(string(n), "#gl_create_backend#") || continue
        fn = getfield(Strata, n)
        fn isa Function || continue
        gl_body = string(code_lowered(fn)[1])
        break
    end
    arm_at = findfirst("_sdl_arm_dpi_scaling!", gl_body)
    init_at = findfirst("SDL_Init", gl_body)
    @test arm_at !== nothing && init_at !== nothing && last(arm_at) < first(init_at)
    # The call site forwards its own `hidden` argument (not a literal true/false),
    # so a hidden GL window never opts into DPI scaling. Lowered IR shows "(%N)(hidden)".
    @test occursin(r"_sdl_arm_dpi_scaling!\n[^\n]*\(%\d+\)\(hidden\)", gl_body)
    cpu_body = ""
    for n in names(Strata; all = true)
        startswith(string(n), "#sdl_create_window#") || continue
        fn = getfield(Strata, n)
        fn isa Function || continue
        cpu_body = string(code_lowered(fn)[1])
        break
    end
    @test !isempty(cpu_body) && !occursin("_sdl_arm_dpi_scaling!", cpu_body)
end

@testset "GL SDF text smoothing ramp (~1 px)" begin
    src = Strata._GL_FRAG_SRC
    @test occursin("float w = max(0.5 * fwidth(d), 0.01);", src)
    @test !occursin("max(fwidth(d), 0.02)", src)
    @test occursin("smoothstep(0.5 - w, 0.5 + w, d)", src)

    # The shader compiles and links in a hidden context and SDF text renders
    # with both solid and anti-aliased edge pixels.
    atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
    gl = gl_create_backend("SDF ramp", 160, 48, atlas; vsync = false, hidden = true)
    try
        list = DrawList(256)
        bg = rgba(0, 0, 0)
        draw_sdf_text!(list, atlas, 4.0f0, 8.0f0, "Hamburg 13", 14.0f0, rgba(255, 255, 255))
        execute!(gl, list, bg)
        gl_finish!(gl)
        pix = Vector{UInt32}(undef, Int(gl.drawable_width) * Int(gl.drawable_height))
        @test gl_read_framebuffer!(gl, pix)
        lum = [Int(p & 0xff) for p in pix]
        @test count(>=(250), lum) > 0
        @test count(v -> 0 < v < 250, lum) > 0
        @test (@allocated execute!(gl, list, bg)) == 0
    finally
        gl_destroy!(gl)
    end
end
