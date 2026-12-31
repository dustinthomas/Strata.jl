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
    for s in (1.25f0, 1.5f0, 1.6f0, 2.0f0, 1.0f0)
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

    # Both the OpenGL window and the CPU window arm the hint before the first SDL_Init:
    # OpenGL passes `hidden`, and CPU passes `quiet` (so quiet/hidden test windows stay unaware).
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
    @test !isempty(cpu_body)
    cpu_arm_at = findfirst("_sdl_arm_dpi_scaling!", cpu_body)
    cpu_init_at = findfirst("SDL_Init", cpu_body)
    @test cpu_arm_at !== nothing && cpu_init_at !== nothing && last(cpu_arm_at) < first(cpu_init_at)
    @test occursin(r"_sdl_arm_dpi_scaling!\n[^\n]*= quiet\n[^\n]*\(%\d+\)\(%\d+\)", cpu_body)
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
        # A display change can invalidate both drawable edges without a logical resize.
        wm = WindowManager(atlas; headless = true)
        mw = wm.windows[wm_open_window!(wm, "DPI refresh", 160, 80)]
        mw.sdl_win = gl.window
        try
            mw.drawable_width = mw.drawable_height = Int32(1)
            @test wm_refresh_dpi!(mw) == gl.dpi_scale
            @test (mw.drawable_width, mw.drawable_height) == (gl.drawable_width, gl.drawable_height)
            @test (@allocated wm_refresh_dpi!(mw)) == 0
        finally
            mw.sdl_win = C_NULL
            wm_destroy!(wm)
        end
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

@testset "GL physical pixel snapping (7-arg tessellate!)" begin
    W = Int32(200); H = Int32(120)
    mesh = MeshBuffer(1024, 4096, 16)
    empty_atlas = empty_sdf_atlas()
    _xy(m, i) = (m.vertices[i].x, m.vertices[i].y)
    _verts(m) = [_xy(m, i) for i in 1:Int(m.vcount)]
    near(a, b) = isapprox(a, b; atol = 1.0f-4)

    fill_list = DrawList(8)
    draw!(fill_list, Rect(10.3f0, 20.6f0, 15.4f0, 3.3f0), Fill(rgba(255, 0, 0)))

    # 5-arg path is unchanged: raw fractional corners.
    tessellate!(mesh, fill_list, empty_atlas, W, H)
    @test _xy(mesh, 1) == (10.3f0, 20.6f0)
    @test _xy(mesh, 3) == (10.3f0 + 15.4f0, 20.6f0 + 3.3f0)
    unsnapped = _verts(mesh)

    # Fill rect edges land on physical pixels: (x0, y0) / (x1, y1).
    for (s, x0, y0, x1, y1) in ((1.0f0, 10.0f0, 21.0f0, 26.0f0, 24.0f0),
                                (1.25f0, 10.4f0, 20.8f0, 25.6f0, 24.0f0),
                                (1.5f0, 10.0f0, 31.0f0 / 1.5f0, 26.0f0, 24.0f0))
        tessellate!(mesh, fill_list, empty_atlas, W, H, s, s)
        a = _xy(mesh, 1); c = _xy(mesh, 3)
        @test near(a[1], x0) && near(a[2], y0)
        @test near(c[1], x1) && near(c[2], y1)
        for v in (a[1], a[2], c[1], c[2])
            @test near(v * s, round(v * s))
        end
    end

    # Degenerate scales disable snapping and match the 5-arg output exactly.
    for (sx, sy) in ((0.0f0, 0.0f0), (-1.0f0, -2.0f0), (NaN32, NaN32), (Inf32, Inf32))
        tessellate!(mesh, fill_list, empty_atlas, W, H, sx, sy)
        @test _verts(mesh) == unsnapped
    end
    # Per-axis guard: x snaps, y stays raw.
    tessellate!(mesh, fill_list, empty_atlas, W, H, 1.0f0, 0.0f0)
    @test _xy(mesh, 1) == (10.0f0, 20.6f0)

    # A non-empty sub-pixel rect keeps one physical pixel instead of vanishing.
    thin = DrawList(4)
    draw!(thin, Rect(5.2f0, 5.0f0, 0.2f0, 10.0f0), Fill(rgba(0, 255, 0)))
    tessellate!(mesh, thin, empty_atlas, W, H, 1.0f0, 1.0f0)
    @test _xy(mesh, 1)[1] == 5.0f0 && _xy(mesh, 3)[1] == 6.0f0
    tessellate!(mesh, thin, empty_atlas, W, H, 2.0f0, 2.0f0)
    @test near(_xy(mesh, 3)[1] - _xy(mesh, 1)[1], 0.5f0)

    # Stroke rect: snapped frame and stroke width max(round(t * s), 1) / s.
    stroke = DrawList(4)
    draw!(stroke, Rect(10.3f0, 20.6f0, 40.0f0, 30.0f0), Stroke(rgba(0, 0, 255), 1.3f0))
    tessellate!(mesh, stroke, empty_atlas, W, H)
    @test _xy(mesh, 1) == (10.3f0, 20.6f0)
    @test _xy(mesh, 3) == (10.3f0 + 40.0f0, 20.6f0 + 1.3f0)
    for (s, x0, y0, t) in ((1.0f0, 10.0f0, 21.0f0, 1.0f0),
                           (1.25f0, 10.4f0, 20.8f0, 2.0f0 / 1.25f0),
                           (1.5f0, 10.0f0, 31.0f0 / 1.5f0, 2.0f0 / 1.5f0))
        tessellate!(mesh, stroke, empty_atlas, W, H, s, s)
        @test mesh.vcount == Int32(16)
        a = _xy(mesh, 1); c = _xy(mesh, 3)
        @test near(a[1], x0) && near(a[2], y0)
        @test near(c[2] - a[2], t)             # top bar height
        l = _xy(mesh, 9); lc = _xy(mesh, 11)   # left bar
        @test near(lc[1] - l[1], t)
    end
    hair = DrawList(4)
    draw!(hair, Rect(10.0f0, 10.0f0, 20.0f0, 20.0f0), Stroke(rgba(0, 0, 255), 0.4f0))
    tessellate!(mesh, hair, empty_atlas, W, H, 1.0f0, 1.0f0)
    @test _xy(mesh, 3)[2] - _xy(mesh, 1)[2] == 1.0f0
    tessellate!(mesh, hair, empty_atlas, W, H)
    @test near(_xy(mesh, 3)[2] - _xy(mesh, 1)[2], 0.4f0)

    # SDF glyph: the pen origin snaps, the quad size is unchanged.
    atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
    if atlas.loaded
        glyphs = DrawList(8)
        draw_sdf_text!(glyphs, atlas, 12.3f0, 8.4f0, "H", 24.0f0, rgba(255, 255, 255))
        cmd = glyphs.commands[1]
        tessellate!(mesh, glyphs, atlas, W, H)
        ua = _xy(mesh, 1); uc = _xy(mesh, 3)
        for s in (1.0f0, 1.25f0, 1.5f0, 1.6f0, 2.0f0)
            tessellate!(mesh, glyphs, atlas, W, H, s, s)
            sa = _xy(mesh, 1); sc = _xy(mesh, 3)
            px = round(cmd.p0 * s) / s; py = round(cmd.p1 * s) / s
            @test near(sa[1] - ua[1], px - cmd.p0)
            @test near(sa[2] - ua[2], py - cmd.p1)
            @test near(sc[1] - sa[1], uc[1] - ua[1])
            @test near(sc[2] - sa[2], uc[2] - ua[2])
        end
    end

    for l in (fill_list, stroke, thin)
        tessellate!(mesh, l, empty_atlas, W, H, 1.5f0, 1.25f0)
        @test (@allocated tessellate!(mesh, l, empty_atlas, W, H, 1.5f0, 1.25f0)) == 0
    end
end

@testset "GL physical pixel snapping: guards, far edges, per-axis (7-arg tessellate!)" begin
    W = Int32(200); H = Int32(120)
    mesh = MeshBuffer(1024, 4096, 16)
    at = empty_sdf_atlas()
    _xy(m, i) = (m.vertices[i].x, m.vertices[i].y)
    near(a, b) = isapprox(a, b; atol = 1.0f-4)
    nearxy(p, q) = near(p[1], q[1]) && near(p[2], q[2])

    # An empty rect stays empty (only a non-empty rect keeps one physical pixel).
    zw = DrawList(4); draw!(zw, Rect(5.2f0, 5.0f0, 0.0f0, 10.0f0), Fill(rgba(0, 255, 0)))
    zh = DrawList(4); draw!(zh, Rect(5.0f0, 5.2f0, 10.0f0, 0.0f0), Fill(rgba(0, 255, 0)))
    for s in (1.0f0, 2.0f0)
        tessellate!(mesh, zw, at, W, H, s, s)
        @test _xy(mesh, 3)[1] == _xy(mesh, 1)[1]
        tessellate!(mesh, zh, at, W, H, s, s)
        @test _xy(mesh, 3)[2] == _xy(mesh, 1)[2]
    end
    # A zero stroke width is not widened to one physical pixel.
    z0 = DrawList(4); draw!(z0, Rect(10.0f0, 10.0f0, 20.0f0, 20.0f0), Stroke(rgba(0, 0, 255), 0.0f0))
    tessellate!(mesh, z0, at, W, H, 1.0f0, 1.0f0)
    @test _xy(mesh, 3)[2] == _xy(mesh, 1)[2]
    @test _xy(mesh, 11)[1] == _xy(mesh, 9)[1]

    # A sub-pixel rect that snaps to one edge grows by 1/s on that axis (fractional scale, each axis).
    sp = DrawList(4); draw!(sp, Rect(5.01f0, 5.01f0, 0.01f0, 0.01f0), Fill(rgba(0, 255, 0)))
    tessellate!(mesh, sp, at, W, H, 2.0f0, 4.0f0)
    @test near(_xy(mesh, 3)[1] - _xy(mesh, 1)[1], 0.5f0)
    @test near(_xy(mesh, 3)[2] - _xy(mesh, 1)[2], 0.25f0)

    # Stroke far edges snap too: bottom-right corner and right bar sit on the grid (s = 1.25).
    st = DrawList(4); draw!(st, Rect(10.3f0, 20.6f0, 40.0f0, 30.0f0), Stroke(rgba(0, 0, 255), 1.3f0))
    tessellate!(mesh, st, at, W, H, 1.25f0, 1.25f0)
    @test nearxy(_xy(mesh, 7), (50.4f0, 50.4f0))      # bottom bar, far corner
    @test nearxy(_xy(mesh, 15), (50.4f0, 48.8f0))     # right bar, x + w and y + h - ty

    # Anisotropic stroke (sx = 2, sy = 1): bar widths use their own axis.
    sa = DrawList(4); draw!(sa, Rect(10.3f0, 20.6f0, 40.0f0, 30.0f0), Stroke(rgba(0, 0, 255), 0.6f0))
    tessellate!(mesh, sa, at, W, H, 2.0f0, 1.0f0)
    @test mesh.vcount == Int32(16)
    @test nearxy(_xy(mesh, 1), (10.5f0, 21.0f0)) && nearxy(_xy(mesh, 3), (50.5f0, 22.0f0))   # top bar, ty = 1
    @test nearxy(_xy(mesh, 7), (50.5f0, 51.0f0))                                              # bottom bar far corner
    @test nearxy(_xy(mesh, 9), (10.5f0, 22.0f0)) && nearxy(_xy(mesh, 11), (11.0f0, 50.0f0))  # left bar, tx = 0.5
    @test nearxy(_xy(mesh, 13), (50.0f0, 22.0f0)) && nearxy(_xy(mesh, 15), (50.5f0, 50.0f0)) # right bar
    # Bar-presence thresholds use the snapped widths of their own axis.
    nw = DrawList(4); draw!(nw, Rect(10.0f0, 20.0f0, 1.5f0, 30.0f0), Stroke(rgba(0, 0, 255), 0.6f0))
    tessellate!(mesh, nw, at, W, H, 2.0f0, 1.0f0)     # w = 1.5 > 2 * tx (1.0), but < 2 * ty (2.0)
    @test mesh.vcount == Int32(16)
    nh = DrawList(4); draw!(nh, Rect(10.0f0, 20.0f0, 10.0f0, 1.5f0), Stroke(rgba(0, 0, 255), 0.6f0))
    tessellate!(mesh, nh, at, W, H, 1.0f0, 1.0f0)     # snapped h = 2 is not > 2 * ty (2): top bar only
    @test mesh.vcount == Int32(4)

    # Anisotropic glyph origin: x snaps with sx, y with sy.
    atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
    if atlas.loaded
        g = DrawList(8)
        draw_sdf_text!(g, atlas, 12.3f0, 8.4f0, "H", 24.0f0, rgba(255, 255, 255))
        cmd = g.commands[1]
        tessellate!(mesh, g, atlas, W, H); ua = _xy(mesh, 1)
        for (sx, sy) in ((2.0f0, 1.0f0), (1.0f0, 4.0f0))
            tessellate!(mesh, g, atlas, W, H, sx, sy); sa2 = _xy(mesh, 1)
            @test near(sa2[1] - ua[1], round(cmd.p0 * sx) / sx - cmd.p0)
            @test near(sa2[2] - ua[2], round(cmd.p1 * sy) / sy - cmd.p1)
        end
    end
end

@testset "SDF font atlas HiDPI small-text invariants (#46)" begin
    fp = normpath(joinpath(@__DIR__, "..", "assets", "fonts", "DejaVuSans.ttf"))
    mp = normpath(joinpath(@__DIR__, "..", "assets", "fonts", "DejaVuSansMono.ttf"))
    atlas = load_sdf_font(fp; mono_path = mp, bold_path = fp, use_cache = false)
    @test atlas.loaded
    @test atlas.base_px == 40.0f0
    @test atlas.spread_px == 8.0f0
    @test atlas.width == Int32(1536)
    @test atlas.height == Int32(1536)
    @test length(atlas.pixels) == 1536 * 1536

    # Printable non-space ASCII (33..126) completeness and public-metric packing headroom.
    for cp in 33:126
        m = glyph_metric(atlas, UInt8(cp), UInt8(0))
        @test m.valid
    end
    valid_ms = [m for m in atlas.metrics if m.valid]
    used_y = maximum(Int(m.py + m.ph) for m in valid_ms)
    @test used_y > 0 && used_y <= 660
    mean_w = sum(Int(m.pw) for m in valid_ms) / length(valid_ms)
    mean_h = sum(Int(m.ph) for m in valid_ms) / length(valid_ms)
    rem_slots = floor(Int, Int(atlas.width) / (mean_w + 3)) * floor(Int, (Int(atlas.height) - used_y - 3) / (mean_h + 3))
    @test rem_slots >= Strata.DYN_GLYPH_CAP

    # Padding & outer-border isolation: exact 3 px inter-glyph/shelf gaps, zero unoccupied 1 px ring, edge <= 16.
    by_shelf = Dict{Int, Vector{GlyphMetric}}()
    for m in valid_ms
        push!(get!(by_shelf, Int(m.py), GlyphMetric[]), m)
    end
    min_xgap = typemax(Int)
    for (_, ms) in by_shelf
        sort!(ms; by = m -> m.px)
        for i in 1:(length(ms) - 1)
            min_xgap = min(min_xgap, Int(ms[i + 1].px) - Int(ms[i].px + ms[i].pw))
        end
    end
    shelf_ys = sort!(collect(keys(by_shelf)))
    min_ygap = typemax(Int)
    for i in 1:(length(shelf_ys) - 1)
        y1 = maximum(Int(m.py + m.ph) for m in by_shelf[shelf_ys[i]])
        min_ygap = min(min_ygap, shelf_ys[i + 1] - y1)
    end
    @test min_xgap == 3
    @test min_ygap == 3

    aw = Int(atlas.width)
    ah = Int(atlas.height)
    ring_max = 0
    edge_max = 0
    for m in valid_ms
        x0 = Int(m.px); y0 = Int(m.py); x1 = x0 + Int(m.pw) - 1; y1 = y0 + Int(m.ph) - 1
        for x in x0:x1
            edge_max = max(edge_max, Int(atlas.pixels[y0 * aw + x + 1]), Int(atlas.pixels[y1 * aw + x + 1]))
            y0 > 0 && (ring_max = max(ring_max, Int(atlas.pixels[(y0 - 1) * aw + x + 1])))
            y1 + 1 < ah && (ring_max = max(ring_max, Int(atlas.pixels[(y1 + 1) * aw + x + 1])))
        end
        for y in y0:y1
            edge_max = max(edge_max, Int(atlas.pixels[y * aw + x0 + 1]), Int(atlas.pixels[y * aw + x1 + 1]))
            x0 > 0 && (ring_max = max(ring_max, Int(atlas.pixels[y * aw + (x0 - 1) + 1])))
            x1 + 1 < aw && (ring_max = max(ring_max, Int(atlas.pixels[y * aw + (x1 + 1) + 1])))
        end
    end
    @test ring_max == 0
    @test edge_max <= 16

    # Small-text sharpness evaluation across 12-16 px logical @ 100%-200% (12-32 px physical) vs FreeType unhinted reference.
    function _render_ft_unhinted(font_path::String, ch::Char, px_size::Int, W::Int, H::Int, ox::Int, by::Int;
                                 load_flags::Int32 = Strata.FT_LOAD_NO_BITMAP | Int32(2))
        buf = zeros(Float32, W * H)
        pr = Strata._FT_NULL_PROCS
        lib_ref = Ref{Ptr{Cvoid}}(C_NULL)
        Strata._ft_init(pr, lib_ref)
        ft_lib = lib_ref[]
        bytes, _ = Strata.read_regular_file(font_path, Strata.FONT_MAX_FILE_BYTES)
        face_ref = Ref{Ptr{Cvoid}}(C_NULL)
        GC.@preserve bytes begin
            Strata._ft_new_memory_face(pr, ft_lib, bytes, face_ref)
            face = face_ref[]
            Strata._ft_set_pixel_sizes(pr, face, px_size)
            Strata._ft_load_char(pr, face, UInt32(ch), load_flags)
            slot = unsafe_load(Ptr{Ptr{Cvoid}}(face + Strata.FT_FACE_GLYPH_OFFSET))
            Strata._ft_render_glyph(pr, slot, Strata.FT_RENDER_MODE_NORMAL)
            bl = Int(unsafe_load(Ptr{Cint}(slot + Strata.FT_GLYPH_BITMAP_LEFT_OFFSET)))
            bt = Int(unsafe_load(Ptr{Cint}(slot + Strata.FT_GLYPH_BITMAP_TOP_OFFSET)))
            bm = slot + Strata.FT_GLYPH_BITMAP_OFFSET
            rows = Int(unsafe_load(Ptr{Cuint}(bm + Strata.FT_BITMAP_ROWS_OFFSET)))
            bw = Int(unsafe_load(Ptr{Cuint}(bm + Strata.FT_BITMAP_WIDTH_OFFSET)))
            pitch = Int(unsafe_load(Ptr{Cint}(bm + Strata.FT_BITMAP_PITCH_OFFSET)))
            pbuf = unsafe_load(Ptr{Ptr{UInt8}}(bm + Strata.FT_BITMAP_BUFFER_OFFSET))
            gx = ox + bl; gy = by - bt
            if pbuf != C_NULL && bw > 0 && rows > 0
                for r in 0:(rows - 1), c in 0:(bw - 1)
                    px = gx + c; py = gy + r
                    if 0 <= px < W && 0 <= py < H
                        buf[py * W + px + 1] = Float32(unsafe_load(pbuf + r * abs(pitch) + c)) / 255.0f0
                    end
                end
            end
            Strata._ft_done_face(pr, face)
        end
        Strata._ft_done(pr, ft_lib)
        return buf
    end

    function _shift_rmse(pix::Vector{UInt32}, ref::Vector{Float32}, W::Int, H::Int)
        best = Inf
        for dy in -1:1, dx in -1:1
            sq = 0.0; n = 0
            for y in 2:(H - 1), x in 2:(W - 1)
                v = Float32(pix[(y - 1) * W + x] & 0xff) / 255.0f0
                r = ref[(y - 1 + dy) * W + (x + dx)]
                if v > 0.0f0 || r > 0.0f0
                    d = Float64(v - r)
                    sq += d * d; n += 1
                end
            end
            rm = sqrt(sq / max(n, 1))
            rm < best && (best = rm)
        end
        return best
    end

    glyphs = collect("Haeigmnrsw01358")
    sizes = (12, 15, 18, 20, 21, 24, 28, 32)
    W = 64; H = 64; ox = 16; by = 48
    fb = Framebuffer(W, H)
    list = DrawList(16)
    bg = rgba(0, 0, 0)
    fg = rgba(255, 255, 255)
    gl = gl_create_backend("SDF HiDPI #46", W, H, atlas; vsync = false, hidden = true)
    try
        gl_pix = Vector{UInt32}(undef, W * H)
        for sz in sizes
            cpu_r = 0.0; gl_r = 0.0; cpu_s = 0.0; gl_s = 0.0
            for ch in glyphs
                lf = sz <= Int(Strata.R8_MAX_PX) ? (Strata.FT_LOAD_NO_BITMAP | Strata.FT_LOAD_TARGET_LIGHT) : (Strata.FT_LOAD_NO_BITMAP | Int32(2))
                ref = _render_ft_unhinted(fp, ch, sz, W, H, ox, by; load_flags = lf)
                reset!(list)
                draw!(list, SDFGlyph(Float32(ox), Float32(by), Float32(sz), UInt8(ch), UInt8(0)), Fill(fg))

                clear!(fb, bg)
                execute!(fb, list, atlas)
                cpu_r += _shift_rmse(fb.pixels, ref, W, H)
                nlit = count(p -> (p & 0xff) > 5, fb.pixels)
                cpu_s += count(p -> (p & 0xff) >= 240, fb.pixels) / max(nlit, 1)

                execute!(gl, list, bg)
                gl_finish!(gl)
                @test gl_read_framebuffer!(gl, gl_pix)
                gl_r += _shift_rmse(gl_pix, ref, W, H)
                glit = count(p -> (p & 0xff) > 5, gl_pix)
                gl_s += count(p -> (p & 0xff) >= 240, gl_pix) / max(glit, 1)
            end
            ng = length(glyphs)
            @test (cpu_r / ng) < 0.16
            @test (gl_r / ng) < 0.18
            if sz >= 18
                @test (cpu_s / ng) >= 0.20
                @test (gl_s / ng) >= 0.25
            elseif sz == 15
                @test (gl_s / ng) >= 0.15
            end
        end
        @test (@allocated execute!(fb, list, atlas)) == 0
        @test (@allocated execute!(gl, list, bg)) == 0
    finally
        gl_destroy!(gl)
    end
end

@testset "CPU & Tiled HiDPI scaling (#47)" begin
    atlas = load_sdf_font(default_system_font_path(); use_cache = false)
    @test atlas.loaded

    function build_rich_hidpi_scene!(list::DrawList, tex::Texture2D)
        reset!(list)
        draw!(list, Rect(10.0f0, 20.0f0, 30.0f0, 10.0f0), Fill(rgba(220, 60, 60)))
        draw!(list, Rect(50.0f0, 12.0f0, 40.0f0, 24.0f0), Stroke(rgba(255, 220, 180), 2.0f0))
        draw!(list, RoundedRect(10.0f0, 40.0f0, 60.0f0, 24.0f0, 6.0f0), Fill(rgba(40, 180, 110)))
        draw!(list, Circle(110.0f0, 30.0f0, 12.0f0), Fill(rgba(56, 189, 248)))
        draw!(list, Line(Vec2(12.0f0, 72.0f0), Vec2(96.0f0, 88.0f0)), Stroke(rgba(250, 204, 21), 2.0f0))
        draw!(list, Triangle(Vec2(130.0f0, 14.0f0), Vec2(165.0f0, 20.0f0), Vec2(145.0f0, 50.0f0)), Fill(rgba(167, 139, 250, 200)))
        set_clip!(list, 10.0f0, 90.0f0, 40.0f0, 20.0f0)
        draw!(list, Rect(0.0f0, 80.0f0, 80.0f0, 40.0f0), Fill(rgba(251, 146, 60)))
        reset_clip!(list)
        Strata.set_rounded_clip!(list, 120.0f0, 60.0f0, 50.0f0, 30.0f0, 6.0f0)
        draw!(list, Rect(110.0f0, 55.0f0, 70.0f0, 40.0f0), Fill(rgba(52, 211, 153)))
        reset_clip!(list)
        draw!(list, Strata.DropShadow(180.0f0, 20.0f0, 40.0f0, 24.0f0, 4.0f0, 6.0f0, 4.0f0, 2.0f0, 4.0f0, false), Fill(rgba(0, 0, 0, 160)))
        draw!(list, RoundedRect(180.0f0, 55.0f0, 40.0f0, 24.0f0, 4.0f0), Strata.GradientFill(rgba(30, 64, 175), rgba(56, 189, 248)))
        draw!(list, Rect(180.0f0, 90.0f0, 16.0f0, 16.0f0), tex)
        draw_sdf_text!(list, atlas, 12.0f0, 118.0f0, "HiDPI 1.5x", 14.0f0, rgba(248, 250, 252))
        return nothing
    end

    tex = Texture2D(fill(rgba(244, 114, 182).argb, 16), Int32(4), Int32(4), UInt64(1))
    list = DrawList(512)
    build_rich_hidpi_scene!(list, tex)

    LW = 240; LH = 140
    bg = rgba(12, 18, 32)

    # 1. Byte-identical 1.0x fast path (CPU and Tiled CPU).
    fb_a = Framebuffer(LW, LH); fb_b = Framebuffer(LW, LH)
    clear!(fb_a, bg); clear!(fb_b, bg)
    execute!(fb_a, list, atlas)
    execute!(fb_b, list, atlas, 1.0f0, 1.0f0)
    @test fb_a.pixels == fb_b.pixels

    work_a = TileWork(fb_a; ntiles = 4); work_b = TileWork(fb_b; ntiles = 4)
    clear!(fb_a, bg); clear!(fb_b, bg)
    execute_tiled!(fb_a, list, atlas, work_a)
    execute_tiled!(fb_b, list, atlas, work_b, 1.0f0, 1.0f0)
    @test fb_a.pixels == fb_b.pixels

    # 2. Degenerate scale guards fall back to 1.0f0 on the invalid axis.
    for (sx, sy) in ((0.0f0, 0.0f0), (-1.5f0, -2.0f0), (NaN32, NaN32), (Inf32, Inf32))
        clear!(fb_b, bg)
        execute!(fb_b, list, atlas, sx, sy)
        @test fb_b.pixels == fb_a.pixels
    end

    # 3. Exact physical pixel geometry at 2.0x and 1.5x clip.
    geom = DrawList(16)
    draw!(geom, Rect(10.0f0, 20.0f0, 30.0f0, 10.0f0), Fill(rgba(255, 0, 0)))
    fb2 = Framebuffer(160, 100)
    clear!(fb2, bg)
    execute!(fb2, geom, atlas, 2.0f0, 2.0f0)
    red = rgba(255, 0, 0).argb
    bg_px = bg.argb
    @test fb2.pixels[40 * 160 + 20 + 1] == red
    @test fb2.pixels[59 * 160 + 79 + 1] == red
    @test fb2.pixels[40 * 160 + 19 + 1] == bg_px
    @test fb2.pixels[40 * 160 + 80 + 1] == bg_px
    @test fb2.pixels[39 * 160 + 20 + 1] == bg_px
    @test fb2.pixels[60 * 160 + 20 + 1] == bg_px

    clip_l = DrawList(16)
    set_clip!(clip_l, 10.0f0, 10.0f0, 20.0f0, 20.0f0)
    draw!(clip_l, Rect(0.0f0, 0.0f0, 100.0f0, 100.0f0), Fill(rgba(0, 255, 0)))
    reset_clip!(clip_l)
    clear!(fb2, bg)
    execute!(fb2, clip_l, atlas, 1.5f0, 1.5f0)
    green = rgba(0, 255, 0).argb
    @test fb2.pixels[15 * 160 + 15 + 1] == green
    @test fb2.pixels[44 * 160 + 44 + 1] == green
    @test fb2.pixels[14 * 160 + 15 + 1] == bg_px
    @test fb2.pixels[45 * 160 + 15 + 1] == bg_px
    @test fb2.pixels[15 * 160 + 45 + 1] == bg_px

    # 4. CPU vs Tiled CPU exact parity + 0 B/frame across fractional/integer/anisotropic scales.
    for (sx, sy) in ((1.25f0, 1.25f0), (1.5f0, 1.5f0), (1.6f0, 1.6f0), (2.0f0, 2.0f0), (2.0f0, 1.5f0))
        pw = round(Int, LW * sx); ph = round(Int, LH * sy)
        fc = Framebuffer(pw, ph)
        ft = Framebuffer(pw, ph)
        wt = TileWork(ft; ntiles = 4)
        clear!(fc, bg); clear!(ft, bg)
        execute!(fc, list, atlas, sx, sy)
        execute_tiled!(ft, list, atlas, wt, sx, sy)
        @test fc.pixels == ft.pixels
        @test (@allocated execute!(fc, list, atlas, sx, sy)) == 0
        if Threads.nthreads() == 1
            @test (@allocated execute_tiled!(ft, list, atlas, wt, sx, sy)) == 0
        end
    end

    # 5. WindowManager HiDPI present path: logical (100, 80) -> physical fb (200, 160) at 0 B/frame.
    wm = WindowManager(atlas; headless = true)
    try
        idx = wm_open_window!(wm, "CPU HiDPI #47", 100, 80; tag = widget_id("cpu_hidpi"))
        mw = wm.windows[idx]
        resize_framebuffer!(mw.fb, 200, 160)
        mw.drawable_width = Int32(200)
        mw.drawable_height = Int32(160)
        wm_set_dpi_scale!(mw, 2.0f0)
        reset!(mw.list)
        draw!(mw.list, Rect(10.0f0, 10.0f0, 20.0f0, 20.0f0), Fill(rgba(0, 0, 255)))
        wm_present_window!(wm, idx, bg)
        blue = rgba(0, 0, 255).argb
        @test mw.fb.pixels[20 * 200 + 20 + 1] == blue
        @test mw.fb.pixels[59 * 200 + 59 + 1] == blue
        @test mw.fb.pixels[19 * 200 + 20 + 1] == bg_px
        @test mw.fb.pixels[60 * 200 + 20 + 1] == bg_px
        @test (@allocated wm_present_window!(wm, idx, bg)) == 0
    finally
        wm_destroy!(wm)
    end

    # 6. Static dispatch audit (zero dynamic calls on scaled execute! and execute_tiled!).
    for (fn, argtypes) in (
        (execute!, (Framebuffer, DrawList, SDFFontAtlas, Float32, Float32)),
        (execute_tiled!, (Framebuffer, DrawList, SDFFontAtlas, TileWork, Float32, Float32)),
    )
        ci = code_typed(fn, argtypes)[1][1]
        has_dyn = any(stmt -> Meta.isexpr(stmt, :call) && stmt.args[1] == GlobalRef(Core, :_apply_iterate), ci.code)
        @test !has_dyn
    end
end

@testset "Issue #217: Pixel-hinted FreeType R8 glyph cache (<= 18 px)" begin
    # 1. Pure Core threshold boundary checks (<= 18 px physical -> R8, > 18 px -> SDF).
    @test Strata._r8_target_px(0.0f0) == Int32(0)
    @test Strata._r8_target_px(0.5f0) == Int32(0)
    @test Strata._r8_target_px(-4.0f0) == Int32(0)
    @test Strata._r8_target_px(NaN32) == Int32(0)
    @test Strata._r8_target_px(Inf32) == Int32(0)
    @test Strata._r8_target_px(1.0f0) == Int32(1)
    @test Strata._r8_target_px(11.0f0) == Int32(11)
    @test Strata._r8_target_px(14.4f0) == Int32(14)
    @test Strata._r8_target_px(14.6f0) == Int32(15)
    @test Strata._r8_target_px(18.0f0) == Int32(18)
    @test Strata._r8_target_px(18.01f0) == Int32(0)
    @test Strata._r8_target_px(19.0f0) == Int32(0)
    @test Strata._r8_target_px(24.0f0) == Int32(0)

    # 2. Baked load_atlas without FreeType has empty face_paths and falls back cleanly.
    fp = normpath(joinpath(@__DIR__, "..", "assets", "fonts", "DejaVuSans.ttf"))
    mp = normpath(joinpath(@__DIR__, "..", "assets", "fonts", "DejaVuSansMono.ttf"))
    meta, pix = bake_atlas(fp, 32, ""; atlas_size = 1024, mono_path = mp, bold_path = fp)
    baked = load_atlas(meta, pix)
    @test baked.loaded
    @test isempty(baked.cache.r8.pixels)
    @test !Strata._r8_glyph_metric!(baked, UInt8('H'), UInt8(0), Int32(14), true).valid
    fb_b = Framebuffer(64, 32)
    bl = DrawList(8)
    draw_sdf_text!(bl, baked, 4.0f0, 4.0f0, "Hi", 14.0f0, rgba(255, 255, 255))
    clear!(fb_b, rgba(0, 0, 0))
    execute!(fb_b, bl, baked)
    @test any(p -> (p & 0xff) > 0, fb_b.pixels)
    @test isempty(baked.cache.r8.pixels)

    # 3. Live atlas: R8 cache hit/miss, 0 B/frame, CPU/Tiled parity, GL mode 3.0 vs SDF mode 1.0.
    atlas = load_sdf_font(fp; mono_path = mp, bold_path = fp, use_cache = false)
    @test atlas.loaded
    @test isempty(atlas.cache.r8.pixels)

    # Dynamic UTF-8 glyph R8 caching
    cp_dyn = UInt32(0x00e9) # 'é'
    dm = ensure_glyph!(atlas, cp_dyn, UInt8(0))
    @test dm.valid
    didx = Strata._dyn_cache_lookup(atlas.cache, cp_dyn, UInt8(0))
    @test didx > Int32(0)
    dc, ds = Strata._encode_dyn_code(didx)
    dcp, dslot, dok = Strata._r8_decode_code_slot(atlas, dc, ds)
    @test dok && dcp == cp_dyn && dslot == UInt8(0)
    rdm = Strata._r8_glyph_metric!(atlas, dc, ds, Int32(14), true)
    @test rdm.valid
    @test !isempty(atlas.cache.r8.pixels)
    @test atlas.cache.r8.count >= Int32(1)
    # Second lookup hits cache with 0 allocations
    Strata._r8_glyph_metric!(atlas, dc, ds, Int32(14), true)
    @test (@allocated Strata._r8_glyph_metric!(atlas, dc, ds, Int32(14), true)) == 0

    # Space glyph caches as invalid so it doesn't re-page every frame
    sp_before = atlas.cache.r8.count
    rm_sp = Strata._r8_glyph_metric!(atlas, UInt8(' '), UInt8(0), Int32(14), true)
    @test !rm_sp.valid
    @test atlas.cache.r8.count == sp_before + Int32(1)
    @test Strata._r8_cache_lookup(atlas.cache.r8, UInt8(' '), UInt8(0), Int32(14)) > Int32(0)
    @test (@allocated Strata._r8_glyph_metric!(atlas, UInt8(' '), UInt8(0), Int32(14), true)) == 0

    W = 240; H = 64
    fb_c = Framebuffer(W, H); fb_t = Framebuffer(W, H)
    work = TileWork(fb_t; ntiles = 4)
    mesh = MeshBuffer(1024, 4096, 16)
    list = DrawList(128)
    bg = rgba(0, 0, 0); fg = rgba(255, 255, 255)
    gl = gl_create_backend("R8 #217", W, H, atlas; vsync = false, hidden = true)
    try
        gl_pix = Vector{UInt32}(undef, W * H)
        for sz in (11.0f0, 12.0f0, 14.0f0, 16.0f0, 18.0f0)
            reset!(list)
            draw_sdf_text!(list, atlas, 6.0f0, 8.0f0, "Haeigmnrsw 01358 café", sz, fg)
            # CPU + Tiled parity & 0 B/frame
            clear!(fb_c, bg); clear!(fb_t, bg)
            execute!(fb_c, list, atlas)
            execute_tiled!(fb_t, list, atlas, work)
            @test fb_c.pixels == fb_t.pixels
            @test any(p -> (p & 0xff) >= 240, fb_c.pixels)
            @test (@allocated execute!(fb_c, list, atlas)) == 0
            if Threads.nthreads() == 1
                @test (@allocated execute_tiled!(fb_t, list, atlas, work)) == 0
            end

            # GL tessellation selects R8 mode (3.0f0) at 1.0x
            tessellate!(mesh, list, atlas, Int32(W), Int32(H), 1.0f0, 1.0f0)
            @test mesh.vcount > Int32(0)
            @test all(i -> mesh.vertices[i].mode == 3.0f0, 1:Int(mesh.vcount))

            # GL render produces solid crisp stems and allocates 0 B/frame after warmup
            execute!(gl, list, bg)
            gl_finish!(gl)
            @test gl_read_framebuffer!(gl, gl_pix)
            @test count(p -> (p & 0xff) >= 240, gl_pix) > 0
            @test (@allocated execute!(gl, list, bg)) == 0
        end

        # Boundary: > 18 px physical (19 px, 24 px) uses SDF mode (1.0f0)
        for sz in (19.0f0, 24.0f0)
            reset!(list)
            draw_sdf_text!(list, atlas, 6.0f0, 8.0f0, "Hello", sz, fg)
            tessellate!(mesh, list, atlas, Int32(W), Int32(H), 1.0f0, 1.0f0)
            @test mesh.vcount > Int32(0)
            @test all(i -> mesh.vertices[i].mode == 1.0f0, 1:Int(mesh.vcount))
        end

        # Physical scale threshold: 12 px @ 1.5x = 18 px (R8), 14 px @ 1.5x = 21 px (SDF)
        reset!(list)
        draw_sdf_text!(list, atlas, 6.0f0, 8.0f0, "Hi", 12.0f0, fg)
        tessellate!(mesh, list, atlas, Int32(W), Int32(H), 1.5f0, 1.5f0)
        @test mesh.vcount > Int32(0)
        @test all(i -> mesh.vertices[i].mode == 3.0f0, 1:Int(mesh.vcount))

        reset!(list)
        draw_sdf_text!(list, atlas, 6.0f0, 8.0f0, "Hi", 14.0f0, fg)
        tessellate!(mesh, list, atlas, Int32(W), Int32(H), 1.5f0, 1.5f0)
        @test mesh.vcount > Int32(0)
        @test all(i -> mesh.vertices[i].mode == 1.0f0, 1:Int(mesh.vcount))
    finally
        gl_destroy!(gl)
    end
end

@testset "Issue #217: Native Wayland HiDPI hints & snapping" begin
    # Pure OS/env guard
    @test Strata._sdl_wants_wayland_hidpi(true, false, "wayland-0", "")
    @test !Strata._sdl_wants_wayland_hidpi(true, true, "wayland-0", "")
    @test !Strata._sdl_wants_wayland_hidpi(true, false, "", "")
    @test !Strata._sdl_wants_wayland_hidpi(true, false, "wayland-0", "x11")
    @test !Strata._sdl_wants_wayland_hidpi(false, false, "wayland-0", "")
    @test (@allocated Strata._sdl_wants_wayland_hidpi(true, false, "wayland-0", "")) == 0

    body = string(code_lowered(Strata._sdl_linux_arm_wayland_hidpi!, ())[1])
    @test occursin("SDL_SetHintWithPriority", body)
    @test occursin("SDL_VIDEODRIVER", body)
    @test occursin("wayland,x11", body)
    @test occursin("SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY", body)

    # Verify SDL_HINT_DEFAULT priority lets user env override both hints
    gethint(n) = (p = Strata.@_sdl_ccall(:SDL_GetHint, Cstring, (Cstring,), n);
                  p == C_NULL ? nothing : unsafe_string(p))
    resethint(n) = Strata.@_sdl_ccall(:SDL_ResetHint, Cint, (Cstring,), n)
    old_drv = get(ENV, "SDL_VIDEODRIVER", nothing)
    old_scl = get(ENV, "SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY", nothing)
    try
        delete!(ENV, "SDL_VIDEODRIVER")
        delete!(ENV, "SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY")
        resethint("SDL_VIDEODRIVER")
        resethint("SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY")
        Strata._sdl_linux_arm_wayland_hidpi!()
        @test gethint("SDL_VIDEODRIVER") == "wayland,x11"
        @test gethint("SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY") == "0"
        resethint("SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY")
        ENV["SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY"] = "1"
        Strata._sdl_linux_arm_wayland_hidpi!()
        @test gethint("SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY") == "1"
    finally
        old_drv === nothing ? delete!(ENV, "SDL_VIDEODRIVER") : (ENV["SDL_VIDEODRIVER"] = old_drv)
        old_scl === nothing ? delete!(ENV, "SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY") : (ENV["SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY"] = old_scl)
        resethint("SDL_VIDEODRIVER")
        resethint("SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY")
    end

    # HiDPI hairline borders (CMD_STROKE_LINE) and rounded rects snap to physical pixels
    W = Int32(200); H = Int32(120)
    mesh = MeshBuffer(1024, 4096, 16)
    empty_atlas = empty_sdf_atlas()
    near(a, b) = isapprox(a, b; atol = 1.0f-4)

    hline = DrawList(4)
    draw!(hline, Line(Vec2(10.3f0, 20.4f0), Vec2(80.7f0, 20.4f0)), Stroke(rgba(255, 255, 255), 1.0f0))
    vline = DrawList(4)
    draw!(vline, Line(Vec2(30.3f0, 10.2f0), Vec2(30.3f0, 50.8f0)), Stroke(rgba(255, 255, 255), 1.0f0))
    rrect = DrawList(4)
    draw!(rrect, RoundedRect(10.3f0, 20.6f0, 60.4f0, 30.2f0, 8.0f0), Fill(rgba(40, 180, 110)))
    srrect = DrawList(4)
    draw!(srrect, RoundedRect(10.3f0, 20.6f0, 60.4f0, 30.2f0, 8.0f0), Stroke(rgba(200, 220, 240), 1.0f0))

    for s in (1.0f0, 1.25f0, 1.5f0, 2.0f0)
        tessellate!(mesh, hline, empty_atlas, W, H, s, s)
        @test mesh.vcount == Int32(4)
        y0 = mesh.vertices[1].y; y1 = mesh.vertices[3].y
        @test near(y0 * s, round(y0 * s))
        @test near((y1 - y0) * s, round(1.0f0 * s))

        tessellate!(mesh, vline, empty_atlas, W, H, s, s)
        @test mesh.vcount == Int32(4)
        x0 = mesh.vertices[1].x; x1 = mesh.vertices[3].x
        @test near(x0 * s, round(x0 * s))
        @test near((x1 - x0) * s, round(1.0f0 * s))

        tessellate!(mesh, rrect, empty_atlas, W, H, s, s)
        @test mesh.vcount > Int32(4)
        @test (@allocated tessellate!(mesh, rrect, empty_atlas, W, H, s, s)) == 0

        tessellate!(mesh, srrect, empty_atlas, W, H, s, s)
        @test mesh.vcount > Int32(4)
        @test (@allocated tessellate!(mesh, srrect, empty_atlas, W, H, s, s)) == 0
    end

    # More tessellation segments on rounded corners at 2x than at 1x
    tessellate!(mesh, rrect, empty_atlas, W, H, 1.0f0, 1.0f0)
    v1 = mesh.vcount
    tessellate!(mesh, rrect, empty_atlas, W, H, 2.0f0, 2.0f0)
    @test mesh.vcount > v1

    # Static dispatch audit on new R8 helpers
    for (fn, argtypes) in (
        (Strata._r8_target_px, (Float32,)),
        (Strata._r8_cache_lookup, (Strata.R8GlyphCache, UInt8, UInt8, Int32)),
        (Strata._r8_glyph_metric!, (SDFFontAtlas, UInt8, UInt8, Int32, Bool)),
        (Strata._sdl_wants_wayland_hidpi, (Bool, Bool, String, String)),
    )
        ci = code_typed(fn, argtypes)[1][1]
        has_dyn = any(stmt -> Meta.isexpr(stmt, :call) && stmt.args[1] == GlobalRef(Core, :_apply_iterate), ci.code)
        @test !has_dyn
    end
end
