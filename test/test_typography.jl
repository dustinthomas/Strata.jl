@testset "M5-S1: Engineering Unicode & Bold SDF Typography" begin
    @test sizeof(DrawCommand) == 36
    @test isbitstype(DrawCommand)
    @test isbitstype(SDFGlyph)
    @test isbitstype(FontSlot)

    @test Strata._FT_LLP64 == (Sys.iswindows() && Sys.WORD_SIZE == 64 && sizeof(Clong) == 4)

    fpath = default_system_font_path()
    mpath = default_system_mono_font_path()
    bpath = default_system_bold_font_path()

    @testset "Live FreeType Struct Offset Self-Check" begin
        pr = Strata._FT_USE_WIN_LOADER ? Strata._ft_load_win_procs() : Strata._FT_NULL_PROCS
        try
            lib_ref = Ref{Ptr{Cvoid}}(C_NULL)
            @test Strata._ft_init(pr, lib_ref) == Cint(0)
            ft_lib = lib_ref[]
            @test ft_lib != C_NULL
            face_ref = Ref{Ptr{Cvoid}}(C_NULL)
            try
                @test Strata._ft_new_face(pr, ft_lib, fpath, face_ref) == Cint(0)
                face = face_ref[]
                @test face != C_NULL
                try
                    @test Strata._ft_set_pixel_sizes(pr, face, 40) == Cint(0)
                    @test Strata._ft_load_char(pr, face, UInt32('H')) == Cint(0)
                    slot = unsafe_load(Ptr{Ptr{Cvoid}}(face + Strata.FT_FACE_GLYPH_OFFSET))
                    @test slot != C_NULL
                    @test unsafe_load(Ptr{Ptr{Cvoid}}(slot)) == ft_lib
                    @test unsafe_load(Ptr{Ptr{Cvoid}}(slot + sizeof(Ptr{Cvoid}))) == face
                    @test Strata._ft_render_glyph(pr, slot, Strata.FT_RENDER_MODE_NORMAL) == Cint(0)

                    adv_x = unsafe_load(Ptr{Clong}(slot + Strata.FT_GLYPH_ADVANCE_X_OFFSET))
                    adv_y = unsafe_load(Ptr{Clong}(slot + Strata.FT_GLYPH_ADVANCE_X_OFFSET + sizeof(Clong)))
                    adv_px = Float32(adv_x) / 64.0f0
                    @test 10.0f0 < adv_px < 60.0f0
                    @test adv_y == Clong(0)

                    bm_ptr = slot + Strata.FT_GLYPH_BITMAP_OFFSET
                    rows = unsafe_load(Ptr{Cuint}(bm_ptr + Strata.FT_BITMAP_ROWS_OFFSET))
                    bw = unsafe_load(Ptr{Cuint}(bm_ptr + Strata.FT_BITMAP_WIDTH_OFFSET))
                    pitch = unsafe_load(Ptr{Cint}(bm_ptr + Strata.FT_BITMAP_PITCH_OFFSET))
                    buf = unsafe_load(Ptr{Ptr{UInt8}}(bm_ptr + Strata.FT_BITMAP_BUFFER_OFFSET))
                    num_grays = unsafe_load(Ptr{UInt16}(bm_ptr + 24))
                    pixel_mode = unsafe_load(Ptr{UInt8}(bm_ptr + 26))
                    @test 15 <= rows <= 55
                    @test 10 <= bw <= 55
                    @test abs(pitch) >= bw && abs(pitch) <= bw * 4
                    @test buf != C_NULL
                    @test num_grays == UInt16(256)
                    @test pixel_mode == UInt8(2)

                    bleft = unsafe_load(Ptr{Cint}(slot + Strata.FT_GLYPH_BITMAP_LEFT_OFFSET))
                    btop = unsafe_load(Ptr{Cint}(slot + Strata.FT_GLYPH_BITMAP_TOP_OFFSET))
                    @test -10 <= bleft <= 20
                    @test 15 <= btop <= 50
                finally
                    Strata._ft_done_face(pr, face)
                end
            finally
                Strata._ft_done(pr, ft_lib)
            end
        finally
            Strata._ft_close_win_procs(pr)
        end
    end
    atlas = load_sdf_font(fpath; base_px = 40, atlas_size = 1536, mono_path = mpath, bold_path = bpath)
    @test atlas.loaded
    @test length(atlas.metrics) == Strata.GLYPH_TOTAL_METRICS

    # All 48 Engineering Unicode codepoints decode cleanly without colliding with '?'
    for k in 1:48
        cp = Strata.ENG_UNICODE_CP[k]
        s = string(Char(cp))
        code, step = Strata._decode_utf8_step(
            codeunit(s, 1),
            ncodeunits(s) >= 2 ? codeunit(s, 2) : 0x00,
            ncodeunits(s) >= 3 ? codeunit(s, 3) : 0x00,
            ncodeunits(s)
        )
        @test code == UInt8(0x80 + k - 1)
        @test step == ncodeunits(s)
    end
    # 4-byte UTF-8 and invalid lead byte fallback cleanly
    s4 = "🎉"
    @test Strata._decode_utf8_step(codeunit(s4, 1), 0x00, 0x00, ncodeunits(s4)) == (UInt8('?'), 4)
    @test Strata._decode_utf8_step(0xff, 0x00, 0x00, 1) == (UInt8('?'), 1)

    # Zero-alloc UTF-8 engineering symbol measurement & DrawList emission
    eng = "ΔP = 2.5×10⁻⁶ Torr • 450 °C ± 0.5 Ω (≤ ≥ ≈ ≠ ∞ → ✓ ✕)"
    list = DrawList(1024)
    measure_text_width(atlas, eng, 16.0f0; bold = true)
    @test (@allocated measure_text_width(atlas, eng, 16.0f0; bold = true)) == 0
    draw_sdf_text!(list, atlas, 8.0f0, 8.0f0, eng, 16.0f0, rgba(255, 255, 255); bold = true)
    @test (@allocated draw_sdf_text!(list, atlas, 8.0f0, 8.0f0, eng, 16.0f0, rgba(255, 255, 255); bold = true)) == 0
    @test list.count > Int32(20)
    if atlas.bold_loaded
        @test list.commands[1].extra == UInt8(0x88) # Δ
        @test list.commands[1]._pad1 == UInt8(FONT_BOLD)
    end

    # UTF-8 byte-slice helpers (measure_bytes_width / draw_sdf_bytes!)
    eng_bytes = Vector{UInt8}(codeunits("μm ± 0.1 Ω"))
    n_bytes = Int32(length(eng_bytes))
    measure_bytes_width(atlas, eng_bytes, n_bytes, 16.0f0; bold = true)
    @test (@allocated measure_bytes_width(atlas, eng_bytes, n_bytes, 16.0f0; bold = true)) == 0
    reset!(list)
    draw_sdf_bytes!(list, atlas, 4.0f0, 4.0f0, eng_bytes, n_bytes, 16.0f0, rgba(255, 255, 255); bold = true)
    @test (@allocated draw_sdf_bytes!(list, atlas, 4.0f0, 4.0f0, eng_bytes, n_bytes, 16.0f0, rgba(255, 255, 255); bold = true)) == 0
    @test list.count >= Int32(9)

    # CPU vs Tiled CPU pixel parity & GL MeshBuffer tessellation on Bold + Engineering Unicode
    fb1 = Framebuffer(360, 64)
    fb2 = Framebuffer(360, 64)
    clear!(fb1, rgba(15, 23, 42))
    clear!(fb2, rgba(15, 23, 42))
    reset!(list)
    draw_sdf_text!(list, atlas, 10.0f0, 14.0f0, "450 °C ± 0.5 Ω • ✓", 20.0f0, rgba(248, 250, 252); bold = true)
    execute!(fb1, list, atlas)
    work = TileWork(fb2; ntiles = 4)
    execute_tiled!(fb2, list, atlas, work)
    @test fb1.pixels == fb2.pixels
    @test count(p -> p != rgba(15, 23, 42).argb, fb1.pixels) > 80

    mesh = MeshBuffer(1024, 2048, 8)
    tessellate!(mesh, list, atlas, Int32(360), Int32(64))
    @test mesh.vcount >= Int32(32)

    # ui_label!(...; bold = true) zero-alloc layout integration
    input = InputState()
    ui = UIContext(atlas, input)
    vp = Rect(0.0f0, 0.0f0, 640.0f0, 200.0f0)
    function _bold_label_frame(u, l, v, txt)
        reset!(l)
        begin_frame!(u, v, 0.016f0)
        begin_vstack!(u; padding = Edges(8.0f0))
        ui_label!(u, txt; bold = true)
        end_container!(u)
        end_frame!(u, l)
    end
    _bold_label_frame(ui, list, vp, eng)
    @test (@allocated _bold_label_frame(ui, list, vp, eng)) == 0

    # Static dispatch audit
    assert_zero_dynamic_dispatch(glyph_metric, (SDFFontAtlas, UInt8, UInt8))
    assert_zero_dynamic_dispatch(measure_text_width, (SDFFontAtlas, String, Float32))
    assert_zero_dynamic_dispatch(measure_bytes_width, (SDFFontAtlas, Vector{UInt8}, Int32, Float32))
    assert_zero_dynamic_dispatch(draw_sdf_text!, (DrawList, SDFFontAtlas, Float32, Float32, String, Float32, ColorRGBA))
    assert_zero_dynamic_dispatch(draw_sdf_bytes!, (DrawList, SDFFontAtlas, Float32, Float32, Vector{UInt8}, Int32, Float32, ColorRGBA))

    @testset "Overlapping-contour SDF junction integrity" begin
        function _count_enclosed_holes(a::SDFFontAtlas, ch::Char)::Int
            g = glyph_metric(a, UInt8(ch), UInt8(FONT_REGULAR))
            w = Int(g.pw)
            h = Int(g.ph)
            x0 = Int(g.px)
            y0 = Int(g.py)
            aw = Int(a.width)
            visited = falses(w, h)
            queue = Vector{Tuple{Int, Int}}()

            # Flood-fill 4-connected exterior (v < 128) starting from outer border
            for y in 1:h, x in 1:w
                if (x == 1 || x == w || y == 1 || y == h) && !visited[x, y]
                    v = a.pixels[(y0 + y - 1) * aw + (x0 + x - 1) + 1]
                    if v < 0x80
                        visited[x, y] = true
                        push!(queue, (x, y))
                        while !isempty(queue)
                            cx, cy = pop!(queue)
                            for (nx, ny) in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1))
                                if 1 <= nx <= w && 1 <= ny <= h && !visited[nx, ny]
                                    nv = a.pixels[(y0 + ny - 1) * aw + (x0 + nx - 1) + 1]
                                    if nv < 0x80
                                        visited[nx, ny] = true
                                        push!(queue, (nx, ny))
                                    end
                                end
                            end
                        end
                    end
                end
            end

            # Count remaining disconnected interior v < 128 components
            holes = 0
            for y in 1:h, x in 1:w
                if !visited[x, y]
                    v = a.pixels[(y0 + y - 1) * aw + (x0 + x - 1) + 1]
                    if v < 0x80
                        holes += 1
                        visited[x, y] = true
                        push!(queue, (x, y))
                        while !isempty(queue)
                            cx, cy = pop!(queue)
                            for (nx, ny) in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1))
                                if 1 <= nx <= w && 1 <= ny <= h && !visited[nx, ny]
                                    nv = a.pixels[(y0 + ny - 1) * aw + (x0 + nx - 1) + 1]
                                    if nv < 0x80
                                        visited[nx, ny] = true
                                        push!(queue, (nx, ny))
                                    end
                                end
                            end
                        end
                    end
                end
            end
            return holes
        end

        atlas_fresh = load_sdf_font(fpath; base_px = 40, atlas_size = 1536, mono_path = mpath, bold_path = bpath, use_cache = false)
        @test atlas_fresh.loaded
        for a in (atlas_fresh, atlas)
            @test _count_enclosed_holes(a, 'R') <= 1
            @test _count_enclosed_holes(a, 'e') <= 1
            @test _count_enclosed_holes(a, 'a') <= 1
            @test _count_enclosed_holes(a, 'B') <= 2
            @test _count_enclosed_holes(a, 'H') == 0
        end
    end

    @testset "Win32 FreeType Secure DLL Loading (No CWD Hijack / Relative Reject / FreeLibrary)" begin
        @testset "Proc completeness and loaded-path choice (kills W1, L1, L2)" begin
            nz = Ptr{Cvoid}(1)
            full = Strata._FTProcs(nz, nz, nz, nz, nz, nz, nz, nz, nz, nz, nz)
            @test Strata._ft_win_procs_complete(full)
            # Field order matches the 11-field _FTProcs. A NULL in any field is rejected.
            proc_fields = (
                :handle, :init, :done, :library_version, :new_face, :done_face,
                :set_pixel_sizes, :load_char, :render_glyph, :get_char_index,
                :new_memory_face,
            )
            for field in proc_fields
                vals = Ptr{Cvoid}[nz, nz, nz, nz, nz, nz, nz, nz, nz, nz, nz]
                idx = findfirst(==(field), proc_fields)
                vals[idx] = C_NULL
                broken = Strata._FTProcs(vals...)
                @test !Strata._ft_win_procs_complete(broken)
            end

            real_mod = "C:\\real\\freetype_shim.dll"
            decoy = "C:\\decoy\\not-the-shim.dll"
            @test Strata._ft_choose_loaded_lib_path(real_mod, decoy, Strata.LIBFREETYPE) == real_mod
            @test Strata._ft_choose_loaded_lib_path(real_mod, decoy, Strata.LIBFREETYPE) != decoy
            @test Strata._ft_choose_loaded_lib_path("", decoy, Strata.LIBFREETYPE) == decoy
            @test Strata._ft_choose_loaded_lib_path("", "", Strata.LIBFREETYPE) == Strata.LIBFREETYPE
        end

        @test Strata._win_is_abs_path("C:\\deps\\freetype.dll")
        @test Strata._win_is_abs_path("D:/deps/freetype.dll")
        @test Strata._win_is_abs_path("\\\\server\\share\\freetype.dll")
        @test Strata._win_is_abs_path("\\\\?\\C:\\deps\\freetype.dll")
        @test !Strata._win_is_abs_path("")
        @test !Strata._win_is_abs_path("freetype.dll")
        @test !Strata._win_is_abs_path(".\\freetype.dll")
        @test !Strata._win_is_abs_path("..\\freetype.dll")
        @test !Strata._win_is_abs_path("sub\\freetype.dll")
        @test !Strata._win_is_abs_path("\\freetype.dll")
        @test !Strata._win_is_abs_path("C:freetype.dll")
        @test !Strata._win_is_abs_path("C:\\bad\0.dll")

        u_str = "C:\\ft_ünïcödé\\freetype.dll"
        u16 = Strata._win_utf8_to_utf16z(u_str)
        @test u16[end] == UInt16(0)
        @test Strata._win_utf16_to_utf8(u16, length(u16) - 1) == u_str

        if Sys.iswindows()
            _win_is_loaded(p::String)::Bool = begin
                w = Strata._win_utf8_to_utf16z(p)
                GC.@preserve w ccall((:GetModuleHandleW, "kernel32.dll"), Ptr{Cvoid}, (Ptr{UInt16},), pointer(w)) != C_NULL
            end

            _win_ft_seed = isempty(get(ENV, "STRATA_LIBFREETYPE", "")) && !Strata._FT_USE_WIN_LOADER ?
                Strata.FreeType2_jll.libfreetype : get(ENV, "STRATA_LIBFREETYPE", "")
            pr_real = withenv("STRATA_LIBFREETYPE" => (isempty(_win_ft_seed) ? nothing : _win_ft_seed)) do
                Strata._ft_load_win_procs()
            end
            real_ft_path = try
                Strata._win_module_path(pr_real.handle)
            finally
                Strata._ft_close_win_procs(pr_real)
            end
            @test !isempty(real_ft_path) && isfile(real_ft_path)

            pr_decoy = withenv("STRATA_LIBFREETYPE" => real_ft_path) do
                Strata._ft_load_win_procs()
            end
            try
                modp = Strata._win_module_path(pr_decoy.handle)
                @test !isempty(modp)
                decoy_env = "C:\\decoy\\not-the-loaded-freetype.dll"
                @test Strata._ft_choose_loaded_lib_path(modp, decoy_env, Strata.LIBFREETYPE) == modp
                @test Strata._ft_choose_loaded_lib_path(modp, decoy_env, Strata.LIBFREETYPE) != decoy_env
                if Strata._FT_USE_WIN_LOADER
                    withenv("STRATA_LIBFREETYPE" => decoy_env) do
                        got = Strata._ft_loaded_lib_path(pr_decoy)
                        @test got == modp
                        @test got != decoy_env
                    end
                end
            finally
                Strata._ft_close_win_procs(pr_decoy)
            end

            orig_cwd = pwd()
            tmp_dir = mktempdir()
            try
                # 1. FreeLibrary is called when GetProcAddress fails (non-FreeType DLL)
                non_ft = joinpath(tmp_dir, "not_freetype.dll")
                cp("C:\\Windows\\System32\\version.dll", non_ft; force = true)
                @test Strata._ft_try_win_lib(non_ft).init == C_NULL
                @test !_win_is_loaded(non_ft)

                # 2. Place decoy freetype.dll (+ sibling DLLs) in CWD
                real_dir = dirname(real_ft_path)
                for fname in readdir(real_dir)
                    endswith(lowercase(fname), ".dll") || continue
                    cp(joinpath(real_dir, fname), joinpath(tmp_dir, fname); force = true)
                end
                cwd_decoy = joinpath(tmp_dir, "freetype.dll")
                cp(real_ft_path, cwd_decoy; force = true)
                cd(tmp_dir)

                # 3. Relative STRATA_LIBFREETYPE values are rejected and never load CWD decoy
                for rel in ("freetype.dll", ".\\freetype.dll", "sub\\freetype.dll", "\\freetype.dll", "C:freetype.dll")
                    @test Strata._ft_try_win_lib(rel).init == C_NULL
                    withenv("STRATA_LIBFREETYPE" => rel) do
                        @test_throws ErrorException Strata._ft_load_win_procs()
                    end
                    @test !_win_is_loaded(cwd_decoy)
                end

                # 4. Unset STRATA_LIBFREETYPE never falls back to CWD decoy
                exe_has_ft = any(d -> isfile(joinpath(Strata._win_exe_dir(), d)), ("freetype.dll", "libfreetype-6.dll"))
                if !exe_has_ft
                    withenv("STRATA_LIBFREETYPE" => nothing) do
                        @test_throws ErrorException Strata._ft_load_win_procs()
                    end
                    @test !_win_is_loaded(cwd_decoy)
                end

                # 5. Positive load proof from a Unicode path while decoy sits in CWD
                real_unicode_dir = joinpath(tmp_dir, "ft_ünïcödé")
                mkpath(real_unicode_dir)
                for fname in readdir(real_dir)
                    endswith(lowercase(fname), ".dll") || continue
                    cp(joinpath(real_dir, fname), joinpath(real_unicode_dir, fname); force = true)
                end
                real_unicode_dll = joinpath(real_unicode_dir, basename(real_ft_path))
                withenv("STRATA_LIBFREETYPE" => real_unicode_dll) do
                    pr = Strata._ft_load_win_procs()
                    try
                        @test pr.init != C_NULL
                        @test pr.handle != C_NULL
                        loaded = Strata._win_module_path(pr.handle)
                        @test lowercase(normpath(loaded)) == lowercase(normpath(real_unicode_dll))
                        @test lowercase(normpath(loaded)) != lowercase(normpath(cwd_decoy))
                        @test !_win_is_loaded(cwd_decoy)
                    finally
                        Strata._ft_close_win_procs(pr)
                    end

                    a_u = load_sdf_font(fpath; base_px = 40, atlas_size = 1536, mono_path = mpath, bold_path = bpath, use_cache = false)
                    @test a_u.loaded
                    @test !_win_is_loaded(cwd_decoy)
                    @test !_win_is_loaded(real_unicode_dll)
                end

                # 6. Dependency DLLs must resolve ONLY from the DLL's own directory (or System32),
                #    never from CWD or PATH (fails if LoadLibraryExW is called with flags = 0).
                #    Rename "libz.dll" in temp PE copies to fresh non-preloaded 8-char names so
                #    Julia's preloaded libz.dll does not mask the Win32 loader search order.
                _win_pe_find_import_name_offset(data::Vector{UInt8}, target_lower::String)::Int = begin
                    length(data) < 0x40 && return 0
                    pe_off = Int(reinterpret(UInt32, @view(data[0x3d:0x40]))[1])
                    (pe_off <= 0 || pe_off + 24 > length(data)) && return 0
                    opt_off = pe_off + 24
                    magic = reinterpret(UInt16, @view(data[opt_off+1:opt_off+2]))[1]
                    n_sec = Int(reinterpret(UInt16, @view(data[pe_off+7:pe_off+8]))[1])
                    opt_sz = Int(reinterpret(UInt16, @view(data[pe_off+21:pe_off+22]))[1])
                    dd_off = opt_off + (magic == 0x020b ? 112 : 96)
                    dd_off + 12 > length(data) && return 0
                    imp_rva = reinterpret(UInt32, @view(data[dd_off+9:dd_off+12]))[1]
                    imp_rva == 0 && return 0
                    sec_off = opt_off + opt_sz
                    rva2off(rva::UInt32) = begin
                        for s in 0:(n_sec - 1)
                            so = sec_off + s * 40
                            so + 40 > length(data) && break
                            vs = reinterpret(UInt32, @view(data[so+9:so+12]))[1]
                            va = reinterpret(UInt32, @view(data[so+13:so+16]))[1]
                            raw = reinterpret(UInt32, @view(data[so+21:so+24]))[1]
                            if rva >= va && rva < va + vs
                                return Int(raw + (rva - va))
                            end
                        end
                        return -1
                    end
                    ioff = rva2off(imp_rva)
                    ioff < 0 && return 0
                    while ioff + 20 <= length(data)
                        name_rva = reinterpret(UInt32, @view(data[ioff+13:ioff+16]))[1]
                        name_rva == 0 && break
                        noff = rva2off(name_rva)
                        if noff >= 0
                            e = findnext(==(0x00), data, noff + 1)
                            if e !== nothing && lowercase(String(@view(data[(noff+1):(e-1)]))) == target_lower
                                return noff + 1
                            end
                        end
                        ioff += 20
                    end
                    return 0
                end

                ft_bytes = read(real_ft_path)
                dep_off = _win_pe_find_import_name_offset(ft_bytes, "libz.dll")
                w_z = Strata._win_utf8_to_utf16z("libz.dll")
                h_z = GC.@preserve w_z ccall((:GetModuleHandleW, "kernel32.dll"), Ptr{Cvoid}, (Ptr{UInt16},), pointer(w_z))
                real_z_path = h_z != C_NULL ? Strata._win_module_path(h_z) : joinpath(Sys.BINDIR, "libz.dll")
                if dep_off > 0 && isfile(real_z_path)
                    dep_ft_dir = joinpath(tmp_dir, "dep_ft")
                    dep_cwd_dir = joinpath(tmp_dir, "dep_cwd")
                    mkpath(dep_ft_dir)
                    mkpath(dep_cwd_dir)

                    # Sub-case A: dependency present ONLY in CWD/PATH must NOT load
                    dep_a = "s" * lpad(string((getpid() * 3 + 1) % 1000), 3, '0') * ".dll"
                    bytes_a = copy(ft_bytes)
                    bytes_a[dep_off:(dep_off + 7)] .= Vector{UInt8}(codeunits(dep_a))
                    patched_ft_a = joinpath(dep_ft_dir, "freetype_dep_a.dll")
                    write(patched_ft_a, bytes_a)
                    cwd_dep_a = joinpath(dep_cwd_dir, dep_a)
                    cp(real_z_path, cwd_dep_a; force = true)

                    # Sub-case B: dependency present in DLL's own dir MUST load instead of CWD/PATH decoy
                    dep_b = "s" * lpad(string((getpid() * 3 + 2) % 1000), 3, '0') * ".dll"
                    bytes_b = copy(ft_bytes)
                    bytes_b[dep_off:(dep_off + 7)] .= Vector{UInt8}(codeunits(dep_b))
                    patched_ft_b = joinpath(dep_ft_dir, "freetype_dep_b.dll")
                    write(patched_ft_b, bytes_b)
                    own_dep_b = joinpath(dep_ft_dir, dep_b)
                    cwd_dep_b = joinpath(dep_cwd_dir, dep_b)
                    cp(real_z_path, own_dep_b; force = true)
                    cp(real_z_path, cwd_dep_b; force = true)

                    cd(dep_cwd_dir)
                    orig_path_env = get(ENV, "PATH", "")
                    withenv("PATH" => dep_cwd_dir * ";" * orig_path_env) do
                        @test Strata._ft_try_win_lib(patched_ft_a).init == C_NULL
                        withenv("STRATA_LIBFREETYPE" => patched_ft_a) do
                            @test_throws ErrorException Strata._ft_load_win_procs()
                        end
                        @test !_win_is_loaded(cwd_dep_a)

                        withenv("STRATA_LIBFREETYPE" => patched_ft_b) do
                            pr_b = Strata._ft_load_win_procs()
                            try
                                @test pr_b.init != C_NULL
                                @test pr_b.handle != C_NULL
                                w_b = Strata._win_utf8_to_utf16z(dep_b)
                                h_dep_b = GC.@preserve w_b ccall((:GetModuleHandleW, "kernel32.dll"), Ptr{Cvoid}, (Ptr{UInt16},), pointer(w_b))
                                @test h_dep_b != C_NULL
                                loaded_dep_b = Strata._win_module_path(h_dep_b)
                                @test lowercase(normpath(loaded_dep_b)) == lowercase(normpath(own_dep_b))
                                @test lowercase(normpath(loaded_dep_b)) != lowercase(normpath(cwd_dep_b))
                                @test !_win_is_loaded(cwd_dep_b)
                            finally
                                Strata._ft_close_win_procs(pr_b)
                            end
                            @test !_win_is_loaded(patched_ft_b)
                        end
                    end
                else
                    @info "Skipping Windows FreeType libz.dll dependency-search subtest: libz.dll import not found or DLL missing" real_ft_path dep_off real_z_path
                end
            finally
                cd(orig_cwd)
                rm(tmp_dir; recursive = true, force = true)
            end
        end
    end

    @testset "FreeType 2.x Runtime Version Check (#106)" begin
        @test isbitstype(Strata._FTProcs)

        # Live check against the real installed FreeType 2.x
        pr = Strata._FT_USE_WIN_LOADER ? Strata._ft_load_win_procs() : Strata._FT_NULL_PROCS
        try
            lib_ref = Ref{Ptr{Cvoid}}(C_NULL)
            @test Strata._ft_init(pr, lib_ref) == Cint(0)
            ft_lib = lib_ref[]
            try
                maj, mnr, pat = Strata._ft_library_version(pr, ft_lib)
                @test maj == Cint(2)
                @test mnr >= Cint(0)
                @test pat >= Cint(0)
                @test Strata._ft_check_library_version(pr, ft_lib) == (maj, mnr, pat)
            finally
                Strata._ft_done(pr, ft_lib)
            end
        finally
            Strata._ft_close_win_procs(pr)
        end

        # Direct validator: accepts any 2.x, rejects everything else with an actionable message
        for (a, b, c) in ((2, 13, 3), (2, 14, 3), (2, 15, 0), (2, 0, 0))
            @test Strata._ft_validate_version(Cint(a), Cint(b), Cint(c), "lib.so") === nothing
        end
        for (a, b, c) in ((3, 0, 0), (1, 3, 1), (0, 0, 0), (-1, 0, 0))
            ver = string(a) * "." * string(b) * "." * string(c)
            err = try
                Strata._ft_validate_version(Cint(a), Cint(b), Cint(c), "/opt/ft/libfreetype.so")
                nothing
            catch e
                e
            end
            @test err isa ErrorException
            msg = err isa ErrorException ? err.msg : ""
            @test occursin(ver, msg)
            @test occursin("/opt/ft/libfreetype.so", msg)
            @test occursin("FreeType 2.x", msg)
            @test occursin(Strata._LIB_SOURCE == "system" ? "STRATA_LIBFREETYPE" : "libfreetype_path", msg)
        end

        # End-to-end load_sdf_font path with an injected version source (no real non-2.x library needed)
        function _load_with_version(vfn, lib_path)
            return Strata._load_sdf_font_impl(fpath, 40, 1536, mpath, bpath, false, vfn, lib_path)
        end
        e3 = try
            _load_with_version((p, l) -> (Cint(3), Cint(0), Cint(0)), "C:\\deps\\freetype3.dll")
            nothing
        catch e
            e
        end
        @test e3 isa ErrorException
        m3 = e3 isa ErrorException ? e3.msg : ""
        @test occursin("3.0.0", m3)
        @test occursin("C:\\deps\\freetype3.dll", m3)
        @test occursin("FreeType 2.x", m3)
        @test occursin(Strata._LIB_SOURCE == "system" ? "STRATA_LIBFREETYPE" : "libfreetype_path", m3)

        e1 = try
            _load_with_version((p, l) -> (Cint(1), Cint(4), Cint(2)), "")
            nothing
        catch e
            e
        end
        @test e1 isa ErrorException
        m1 = e1 isa ErrorException ? e1.msg : ""
        @test occursin("1.4.2", m1)
        @test occursin("FreeType 2.x", m1)
        @test occursin(Strata._LIB_SOURCE == "system" ? "STRATA_LIBFREETYPE" : "libfreetype_path", m1)
        Strata._FT_USE_WIN_LOADER || @test occursin(Strata._ft_loaded_lib_path(), m1)

        a_ok = _load_with_version((p, l) -> (Cint(2), Cint(13), Cint(3)), "")
        @test a_ok.loaded
        a_real = load_sdf_font(fpath; base_px = 40, atlas_size = 1536, mono_path = mpath, bold_path = bpath, use_cache = false)
        @test a_real.loaded

        # use_cache = true (default) on a guaranteed cache miss must still enforce version check (kills M6)
        mktempdir() do cache_td
            withenv("TMPDIR" => cache_td, "TEMP" => cache_td, "TMP" => cache_td,
                    "XDG_CACHE_HOME" => cache_td, "HOME" => cache_td,
                    "LOCALAPPDATA" => cache_td, "USERPROFILE" => cache_td) do
                e3_cached = try
                    Strata._load_sdf_font_impl(
                        fpath, 40, 1601, mpath, bpath, true,
                        (p, l) -> (Cint(3), Cint(0), Cint(0)), "C:\\deps\\freetype3_cached.dll"
                    )
                    nothing
                catch e
                    e
                end
                @test e3_cached isa ErrorException
                m3_cached = e3_cached isa ErrorException ? e3_cached.msg : ""
                @test occursin("3.0.0", m3_cached)
                @test occursin("C:\\deps\\freetype3_cached.dll", m3_cached)
                @test occursin("FreeType 2.x", m3_cached)
                @test occursin(Strata._LIB_SOURCE == "system" ? "STRATA_LIBFREETYPE" : "libfreetype_path", m3_cached)
                @test !any(endswith(".bin"), (f for (_, _, fs) in walkdir(cache_td) for f in fs))
            end
        end

        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(Strata._ft_library_version, (Strata._FTProcs, Ptr{Cvoid}))
            assert_zero_dynamic_dispatch(Strata._ft_validate_version, (Cint, Cint, Cint, String))
            assert_zero_dynamic_dispatch(Strata._ft_loaded_lib_path, (Strata._FTProcs,))
        end
        if !Strata._FT_USE_WIN_LOADER
            cts = code_typed(Strata._ft_library_version, (Strata._FTProcs, Ptr{Cvoid}); optimize = true)
            @test length(cts) == 1
            has_ver_call = any(cts[1][1].code) do stmt
                stmt isa Expr && stmt.head === :foreigncall || return false
                # Julia 1.12 lowers ccall(:sym, ...) to QuoteNode(:sym) and ccall((:sym, lib), ...)
                # to Expr(:call, Core.tuple, QuoteNode(:sym), lib) or QuoteNode((:sym, lib));
                # Julia 1.13 lowers both forms to Expr(:tuple, QuoteNode(:sym)[, lib]).
                fc = stmt.args[1]
                fc = fc isa QuoteNode ? fc.value : fc
                if fc === :FT_Library_Version
                    return true
                elseif fc isa Tuple && !isempty(fc)
                    a1 = fc[1]
                    return a1 === :FT_Library_Version || (a1 isa QuoteNode && a1.value === :FT_Library_Version)
                elseif fc isa Expr && fc.head === :tuple && !isempty(fc.args)
                    a1 = fc.args[1]
                    return a1 === :FT_Library_Version || (a1 isa QuoteNode && a1.value === :FT_Library_Version)
                elseif fc isa Expr && fc.head === :call && length(fc.args) == 3 &&
                       (fc.args[1] === Core.tuple || fc.args[1] == GlobalRef(Core, :tuple))
                    a2 = fc.args[2]
                    return a2 === :FT_Library_Version || (a2 isa QuoteNode && a2.value === :FT_Library_Version)
                end
                return false
            end
            @test has_ver_call
        end

        @testset "Compiled FreeType 3.7.11 C Shim (kills U6c-U6f, U8, M6)" begin
            cc_bin = something(Sys.which("cc"), Sys.which("gcc"), Sys.which("clang"),
                               Sys.iswindows() ? Sys.which("cl") : nothing, Some(nothing))
            if !(Sys.islinux() || Sys.iswindows())
                @test_skip "FreeType C shim test skipped: only Linux and Windows are supported"
            elseif cc_bin === nothing
                @test_skip "FreeType C shim test skipped: no C compiler (cc/gcc/clang/cl) found on PATH"
            else
                mktempdir() do shim_td
                    shim_c = joinpath(shim_td, "ft_shim.c")
                    shim_log = joinpath(shim_td, "ft_shim.log")
                    write(shim_c, """
                    #include <stdint.h>
                    #include <stdio.h>
                    #include <stdlib.h>

                    #ifdef _WIN32
                    #define FT_EXPORT __declspec(dllexport)
                    #include <windows.h>
                    /* Julia withenv calls SetEnvironmentVariableW. UCRT getenv
                       does not observe that in the current process. */
                    static const char *_shim_env(const char *name, char *buf, size_t n) {
                        DWORD got = GetEnvironmentVariableA(name, buf, (DWORD)n);
                        if (got == 0 || got >= (DWORD)n) return NULL;
                        return buf;
                    }
                    #else
                    #define FT_EXPORT __attribute__((visibility("default")))
                    static const char *_shim_env(const char *name, char *buf, size_t n) {
                        const char *p = getenv(name);
                        (void)buf; (void)n;
                        return p;
                    }
                    #endif

                    static void _shim_log_op(char ch) {
                        char buf[1024];
                        const char *p = _shim_env("STRATA_FT_SHIM_LOG", buf, sizeof(buf));
                        if (!p || !*p) return;
                        FILE *fp = fopen(p, "a");
                        if (fp) {
                            fputc(ch, fp);
                            fputc('\\n', fp);
                            fclose(fp);
                        }
                    }

                    FT_EXPORT int FT_Init_FreeType(void **alibrary) {
                        _shim_log_op('I');
                        if (alibrary) *alibrary = (void *)(uintptr_t)0x1234;
                        return 0;
                    }

                    FT_EXPORT int FT_Done_FreeType(void *library) {
                        if (library == (void *)(uintptr_t)0x1234) {
                            _shim_log_op('D');
                        }
                        return 0;
                    }

                    static int _shim_ver(const char *name, int fallback) {
                        char buf[64];
                        const char *p = _shim_env(name, buf, sizeof(buf));
                        if (!p || !*p) return fallback;
                        return atoi(p);
                    }

                    FT_EXPORT void FT_Library_Version(void *library, int *amajor, int *aminor, int *apatch) {
                        (void)library;
                        if (amajor) *amajor = _shim_ver("STRATA_FT_SHIM_MAJOR", 3);
                        if (aminor) *aminor = _shim_ver("STRATA_FT_SHIM_MINOR", 7);
                        if (apatch) *apatch = _shim_ver("STRATA_FT_SHIM_PATCH", 11);
                    }

                    FT_EXPORT int FT_New_Face(void *library, const char *filepathname, long face_index, void **aface) {
                        (void)library; (void)filepathname; (void)face_index; (void)aface;
                        _shim_log_op('N');
                        return 1;
                    }

                    FT_EXPORT unsigned int FT_Get_Char_Index(void *face, unsigned long char_code) {
                        (void)face; (void)char_code;
                        _shim_log_op('G');
                        return 0;
                    }

                    FT_EXPORT int FT_Done_Face(void *face) {
                        (void)face;
                        return 0;
                    }

                    FT_EXPORT int FT_Set_Pixel_Sizes(void *face, unsigned int w, unsigned int h) {
                        (void)face; (void)w; (void)h;
                        return 0;
                    }

                    FT_EXPORT int FT_Load_Char(void *face, unsigned long char_code, int load_flags) {
                        (void)face; (void)char_code; (void)load_flags;
                        return 1;
                    }

                    FT_EXPORT int FT_Render_Glyph(void *slot, unsigned int render_mode) {
                        (void)slot; (void)render_mode;
                        return 1;
                    }
                    """)

                    shim_lib = Sys.iswindows() ? joinpath(shim_td, "freetype_shim_3711.dll") : joinpath(shim_td, "libfreetype.so.6")
                    if Sys.iswindows()
                        if lowercase(basename(cc_bin)) in ("cl", "cl.exe")
                            run(Cmd(`$cc_bin /nologo /LD /O2 $shim_c /Fe:$shim_lib`; dir = shim_td))
                        else
                            run(`$cc_bin -shared -O2 $shim_c -o $shim_lib`)
                        end
                    else
                        run(`$cc_bin -shared -fPIC -O2 -Wl,-soname,libfreetype.so.6 $shim_c -o $shim_lib`)
                    end
                    @test isfile(shim_lib)

                    function _count_shim_ops(log_path::String)::Tuple{Int, Int}
                        isfile(log_path) || return (0, 0)
                        init_c = 0
                        done_c = 0
                        for ln in eachline(log_path)
                            s = strip(ln)
                            s == "I" && (init_c += 1)
                            s == "D" && (done_c += 1)
                        end
                        return (init_c, done_c)
                    end

                    cache_td = joinpath(shim_td, "cache")
                    mkpath(cache_td)
                    proj_dir = normpath(joinpath(@__DIR__, ".."))
                    # Pkg.test's active project is the temp sandbox, not this
                    # package root. The child has to load Strata from that same
                    # project and from this process's DEPOT_PATH.
                    shim_project = abspath(something(Base.active_project(), joinpath(proj_dir, "Project.toml")))
                    if !isfile(shim_project)
                        alt = abspath(joinpath(shim_project, "Project.toml"))
                        isfile(alt) && (shim_project = alt)
                    end

                    # Whitelist the child environment. An earlier suite can leave
                    # STRATA_* set, or a libfreetype mapping in this process.
                    # Vars the shim must observe are set inside the child, after
                    # startup: a Windows child that inherits them at spawn would
                    # let getenv see them.
                    # JULIA_LOAD_PATH is split on ';' on Windows and ':' elsewhere.
                    # "@:@stdlib" is one entry on Windows, so `using Strata` never
                    # sees the project and the child exits 1 with an empty result.
                    function _shim_push_existing!(env::Vector{String}, key::String)::Bool
                        found_k = ""
                        found_v = ""
                        if Sys.iswindows()
                            want = lowercase(key)
                            for (k, v) in ENV
                                if lowercase(String(k)) == want
                                    found_k = String(k)
                                    found_v = String(v)
                                    break
                                end
                            end
                        elseif haskey(ENV, key)
                            found_k = key
                            found_v = String(ENV[key])
                        end
                        (isempty(found_k) || isempty(found_v)) && return false
                        push!(env, found_k * "=" * found_v)
                        return true
                    end

                    function _shim_clean_env(extra::Pair{String,String}...)
                        env = String[]
                        _shim_push_existing!(env, "PATH") || push!(env, "PATH=" * get(ENV, "PATH", ""))
                        sep = Sys.iswindows() ? ";" : ":"
                        entries = String[]
                        proj_file = abspath(shim_project)
                        if !occursin(sep, proj_file)
                            push!(entries, proj_file)
                        end
                        for p in Base.load_path()
                            occursin(sep, p) && continue
                            ap = abspath(p)
                            ap in entries || push!(entries, ap)
                        end
                        "@stdlib" in entries || push!(entries, "@stdlib")
                        extra_keys = Set{String}(first(p) for p in extra)
                        if !("JULIA_LOAD_PATH" in extra_keys)
                            push!(env, "JULIA_LOAD_PATH=" * join(entries, sep))
                        end
                        depots = String[]
                        for p in Base.DEPOT_PATH
                            occursin(sep, p) && continue
                            p in depots || push!(depots, p)
                        end
                        isempty(depots) && push!(depots, joinpath(homedir(), ".julia"))
                        push!(env, "JULIA_DEPOT_PATH=" * join(depots, sep))
                        if Sys.iswindows()
                            for k in ("SYSTEMROOT", "WINDIR", "COMSPEC", "SYSTEMDRIVE",
                                      "USERPROFILE", "HOMEDRIVE", "HOMEPATH", "TEMP", "TMP",
                                      "LOCALAPPDATA", "APPDATA", "PATHEXT")
                                _shim_push_existing!(env, k)
                            end
                        else
                            _shim_push_existing!(env, "HOME") || push!(env, "HOME=" * homedir())
                            _shim_push_existing!(env, "TMPDIR") || push!(env, "TMPDIR=/tmp")
                        end
                        for k in ("LANG", "LC_ALL")
                            _shim_push_existing!(env, k)
                        end
                        for (k, v) in extra
                            push!(env, k * "=" * v)
                        end
                        return env
                    end

                    function _shim_kv(path::String)::Dict{String,String}
                        kv = Dict{String,String}()
                        isfile(path) || return kv
                        for ln in eachline(path)
                            idx = findfirst('=', ln)
                            idx === nothing && continue
                            kv[ln[1:(idx - 1)]] = ln[(idx + 1):end]
                        end
                        return kv
                    end

                    # Timeout and a spawn failure are Fail results. They must not
                    # become a skip, a pass, or an exception that aborts later asserts.
                    function _shim_run_bounded(cmd, seconds::Float64)
                        proc = run(cmd; wait = false)
                        st = timedwait(() -> process_exited(proc), seconds)
                        if st !== :ok
                            try
                                kill(proc)
                            catch err
                                err isa InterruptException && rethrow()
                            end
                        end
                        wait(proc)
                        # A signal death is not exit 0. Julia stores that on
                        # termsignal; there is no process_exit_code in 1.12.
                        code = proc.termsignal == 0 ? Int(proc.exitcode) : -Int(proc.termsignal)
                        return st, code
                    end

                    function _shim_slurp(path::String)::String
                        isfile(path) || return ""
                        raw = read(path, String)
                        limit = 12000
                        ncodeunits(raw) <= limit && return raw
                        start = max(1, ncodeunits(raw) - limit + 1)
                        while start <= ncodeunits(raw) && !isvalid(raw, start)
                            start += 1
                        end
                        return "…[truncated]\n" * raw[start:lastindex(raw)]
                    end

                    # A nonzero child exit stays a Bool Fail. The log is the
                    # other side of `==`, so Test prints it and does not throw.
                    function _shim_child_log(out_path::String, err_path::String)::String
                        return "stdout:\n" * _shim_slurp(out_path) * "stderr:\n" * _shim_slurp(err_path)
                    end

                    function _shim_same_project(got::String, want::String)::Bool
                        isempty(got) && return false
                        g = normpath(abspath(got))
                        w = normpath(abspath(want))
                        g == w && return true
                        gf = isfile(g) ? g : normpath(abspath(joinpath(g, "Project.toml")))
                        wf = isfile(w) ? w : normpath(abspath(joinpath(w, "Project.toml")))
                        return isfile(gf) && gf == wf
                    end

                    function _shim_env_field(env::Vector{String}, key::String)::String
                        prefix = key * "="
                        for line in env
                            startswith(line, prefix) || continue
                            return line[(length(prefix) + 1):end]
                        end
                        return ""
                    end

                    _env_check = _shim_clean_env()
                    _load_check = _shim_env_field(_env_check, "JULIA_LOAD_PATH")
                    _depot_check = _shim_env_field(_env_check, "JULIA_DEPOT_PATH")
                    _sep_check = Sys.iswindows() ? ';' : ':'
                    _load_parts = String.(split(_load_check, _sep_check))
                    # The old hardcoded value is one Windows LOAD_PATH entry.
                    @test split(_load_check, ';') != ["@:@stdlib"]
                    @test !occursin("@:@stdlib", _load_check)
                    @test abspath(shim_project) in _load_parts
                    @test _depot_check == join(Base.DEPOT_PATH, _sep_check)

                    harness_jl = joinpath(shim_td, "harness_probe.jl")
                    harness_out = joinpath(shim_td, "harness_probe.txt")
                    write(harness_jl, """
                    using Strata
                    open(ARGS[1], "w") do io
                        println(io, "pid=", getpid())
                        println(io, "sentinel=", get(ENV, "STRATA_FT_SHIM_HARNESS", ""))
                        println(io, "leak=", get(ENV, "STRATA_FT_SHIM_LEAKPROBE", ""))
                        println(io, "loaded=true")
                        println(io, "project=", something(Base.active_project(), ""))
                        println(io, "depot=", join(Base.DEPOT_PATH, '|'))
                    end
                    """)
                    had_leak = haskey(ENV, "STRATA_FT_SHIM_LEAKPROBE")
                    old_leak = get(ENV, "STRATA_FT_SHIM_LEAKPROBE", "")
                    ENV["STRATA_FT_SHIM_LEAKPROBE"] = "dirty"
                    hst = :timed_out
                    hcode = -1
                    herr = ""
                    harness_stdout = joinpath(shim_td, "harness_stdout.txt")
                    harness_stderr = joinpath(shim_td, "harness_stderr.txt")
                    try
                        hcmd = setenv(
                            `$(Base.julia_cmd()) --startup-file=no --project=$shim_project $harness_jl $harness_out`,
                            _shim_clean_env("STRATA_FT_SHIM_HARNESS" => "pid-check"),
                        )
                        hcmd = pipeline(hcmd, stdout = harness_stdout, stderr = harness_stderr)
                        hst, hcode = _shim_run_bounded(hcmd, 120.0)
                    catch err
                        err isa InterruptException && rethrow()
                        hst = :error
                        hcode = -1
                        herr = sprint(showerror, err)
                    finally
                        if had_leak
                            ENV["STRATA_FT_SHIM_LEAKPROBE"] = old_leak
                        else
                            delete!(ENV, "STRATA_FT_SHIM_LEAKPROBE")
                        end
                    end
                    hio = hcode == 0 ? "" : _shim_child_log(harness_stdout, harness_stderr)
                    @test hst === :ok
                    @test (hcode, hio) == (0, "")
                    @test herr == ""
                    @test isfile(harness_out)
                    hkv = _shim_kv(harness_out)
                    @test !isempty(get(hkv, "pid", ""))
                    @test get(hkv, "pid", "") != string(getpid())
                    @test get(hkv, "sentinel", "") == "pid-check"
                    @test get(hkv, "leak", "") == ""
                    @test get(hkv, "loaded", "") == "true"
                    @test _shim_same_project(get(hkv, "project", ""), shim_project)
                    @test get(hkv, "depot", "") == join(Base.DEPOT_PATH, '|')

                        proj_dir = normpath(joinpath(@__DIR__, ".."))
                        child_jl = joinpath(shim_td, "run_shim.jl")
                        res_txt = joinpath(shim_td, "results.txt")
                        write(child_jl, """
                        using Strata
                        function _run_shim(fpath, mpath, bpath, log_path, out_path, pager_log)
                            function _cnt(p)
                                isfile(p) || return (0, 0)
                                ic = 0; dc = 0
                                for ln in eachline(p)
                                    s = strip(ln)
                                    s == "I" && (ic += 1)
                                    s == "D" && (dc += 1)
                                end
                                return (ic, dc)
                            end
                            m1 = ""
                            ok1 = false
                            try
                                load_sdf_font(fpath; base_px = 40, atlas_size = 1536, mono_path = mpath, bold_path = bpath, use_cache = false)
                            catch e
                                ok1 = e isa ErrorException
                                m1 = ok1 ? e.msg : string(e)
                            end
                            i1, d1 = _cnt(log_path)

                            m2 = ""
                            ok2 = false
                            try
                                load_sdf_font(fpath; base_px = 40, atlas_size = 1601, mono_path = mpath, bold_path = bpath, use_cache = true)
                            catch e
                                ok2 = e isa ErrorException
                                m2 = ok2 ? e.msg : string(e)
                            end
                            i2, d2 = _cnt(log_path)

                            ENV["STRATA_FT_SHIM_LOG"] = pager_log
                            base = empty_sdf_atlas()
                            atlas = SDFFontAtlas(base.pixels, base.width, base.height, base.base_px,
                                                  base.spread_px, base.ascent, base.line_height,
                                                  base.metrics, true, false, false)
                            atlas.cache.face_paths = (fpath, "", "")
                            slot = UInt8(FONT_REGULAR)
                            paged = ensure_glyph!(atlas, UInt32(0x00E9), slot)
                            qmark = glyph_metric(atlas, UInt8('?'), slot)
                            pi = 0
                            pd = 0
                            pn = 0
                            if isfile(pager_log)
                                for ln in eachline(pager_log)
                                    s = strip(ln)
                                    s == "I" && (pi += 1)
                                    s == "D" && (pd += 1)
                                    s == "N" && (pn += 1)
                                end
                            end

                            # FreeType 1.9.0 still exports FT_Library_Version. Paging must refuse it
                            # (kills an inlined `maj >= 3` check, which lets major 1 open a face).
                            pager190 = pager_log * ".190"
                            ENV["STRATA_FT_SHIM_LOG"] = pager190
                            ENV["STRATA_FT_SHIM_MAJOR"] = "1"
                            ENV["STRATA_FT_SHIM_MINOR"] = "9"
                            ENV["STRATA_FT_SHIM_PATCH"] = "0"
                            base190 = empty_sdf_atlas()
                            atlas190 = SDFFontAtlas(base190.pixels, base190.width, base190.height, base190.base_px,
                                                     base190.spread_px, base190.ascent, base190.line_height,
                                                     base190.metrics, true, false, false)
                            atlas190.cache.face_paths = (fpath, "", "")
                            ensure_glyph!(atlas190, UInt32(0x00E9), slot)
                            pd190 = 0
                            pn190 = 0
                            if isfile(pager190)
                                for ln in eachline(pager190)
                                    s = strip(ln)
                                    s == "D" && (pd190 += 1)
                                    s == "N" && (pn190 += 1)
                                end
                            end

                            open(out_path, "w") do io
                                println(io, "ok1=", ok1)
                                println(io, "i1=", i1)
                                println(io, "d1=", d1)
                                println(io, "m1=", replace(m1, '\\n' => ' '))
                                println(io, "ok2=", ok2)
                                println(io, "i2=", i2)
                                println(io, "d2=", d2)
                                println(io, "m2=", replace(m2, '\\n' => ' '))
                                println(io, "qmark=", paged == qmark)
                                println(io, "pi=", pi)
                                println(io, "pd=", pd)
                                println(io, "pn=", pn)
                                println(io, "pd190=", pd190)
                                println(io, "pn190=", pn190)
                            end
                        end
                        _run_shim(ARGS[1], ARGS[2], ARGS[3], ARGS[4], ARGS[5], ARGS[6])
                        """)
                    if Strata._FT_USE_WIN_LOADER
                        _win_shim_loaded(p::String)::Bool = begin
                            w = Strata._win_utf8_to_utf16z(p)
                            GC.@preserve w ccall((:GetModuleHandleW, "kernel32.dll"), Ptr{Cvoid}, (Ptr{UInt16},), pointer(w)) != C_NULL
                        end

                        withenv("STRATA_LIBFREETYPE" => shim_lib, "STRATA_FT_SHIM_LOG" => shim_log,
                                "TMPDIR" => cache_td, "TEMP" => cache_td, "TMP" => cache_td,
                                "LOCALAPPDATA" => cache_td, "USERPROFILE" => cache_td) do
                            err1 = try
                                load_sdf_font(fpath; base_px = 40, atlas_size = 1536, mono_path = mpath, bold_path = bpath, use_cache = false)
                                nothing
                            catch e
                                e
                            end
                            @test err1 isa ErrorException
                            msg1 = err1 isa ErrorException ? err1.msg : ""
                            @test occursin("3.7.11", msg1)
                            @test occursin(shim_lib, msg1)
                            @test occursin("FreeType 2.x", msg1)
                            @test occursin("STRATA_LIBFREETYPE", msg1)
                            i1, d1 = _count_shim_ops(shim_log)
                            @test i1 == 1
                            @test d1 == i1
                            @test !_win_shim_loaded(shim_lib)

                            err2 = try
                                load_sdf_font(fpath; base_px = 40, atlas_size = 1601, mono_path = mpath, bold_path = bpath, use_cache = true)
                                nothing
                            catch e
                                e
                            end
                            @test err2 isa ErrorException
                            msg2 = err2 isa ErrorException ? err2.msg : ""
                            @test occursin("3.7.11", msg2)
                            @test occursin(shim_lib, msg2)
                            @test occursin("FreeType 2.x", msg2)
                            @test occursin("STRATA_LIBFREETYPE", msg2)
                            i2, d2 = _count_shim_ops(shim_log)
                            @test i2 == 2
                            @test d2 == i2
                            @test !any(endswith(".bin"), (f for (_, _, fs) in walkdir(cache_td) for f in fs))
                            @test !_win_shim_loaded(shim_lib)
                        end

                        # Pager and 1.9.0 checks run in a fresh process. This
                        # process may already hold the real FreeType in _FT_PAGER,
                        # which ensure_glyph! never replaces. The child sets
                        # STRATA_* with withenv after it starts.
                        pager_log = joinpath(shim_td, "ft_pager.log")
                        pager190 = joinpath(shim_td, "ft_pager.log.190")
                        win_jl = joinpath(shim_td, "run_win_pager.jl")
                        win_res = joinpath(shim_td, "win_pager_results.txt")
                        write(win_jl, """
                        using Strata
                        function main(fpath, mpath, bpath, shim_lib, pager_log, pager190, out_path)
                            slot = UInt8(FONT_REGULAR)
                            qmark_eq = false
                            withenv("STRATA_LIBFREETYPE" => shim_lib, "STRATA_FT_SHIM_LOG" => pager_log) do
                                base = empty_sdf_atlas()
                                atlas = SDFFontAtlas(base.pixels, base.width, base.height, base.base_px,
                                                      base.spread_px, base.ascent, base.line_height,
                                                      base.metrics, true, false, false)
                                atlas.cache.face_paths = (fpath, "", "")
                                paged = ensure_glyph!(atlas, UInt32(0x00E9), slot)
                                qmark_eq = paged == glyph_metric(atlas, UInt8('?'), slot)
                            end
                            ok190 = false
                            msg190 = ""
                            withenv("STRATA_LIBFREETYPE" => shim_lib,
                                    "STRATA_FT_SHIM_MAJOR" => "1", "STRATA_FT_SHIM_MINOR" => "9",
                                    "STRATA_FT_SHIM_PATCH" => "0") do
                                try
                                    load_sdf_font(fpath; base_px = 40, atlas_size = 1536,
                                                  mono_path = mpath, bold_path = bpath, use_cache = false)
                                catch e
                                    ok190 = e isa ErrorException
                                    msg190 = ok190 ? e.msg : string(e)
                                end
                            end
                            withenv("STRATA_LIBFREETYPE" => shim_lib, "STRATA_FT_SHIM_LOG" => pager190,
                                    "STRATA_FT_SHIM_MAJOR" => "1", "STRATA_FT_SHIM_MINOR" => "9",
                                    "STRATA_FT_SHIM_PATCH" => "0") do
                                base190 = empty_sdf_atlas()
                                atlas190 = SDFFontAtlas(base190.pixels, base190.width, base190.height, base190.base_px,
                                                         base190.spread_px, base190.ascent, base190.line_height,
                                                         base190.metrics, true, false, false)
                                atlas190.cache.face_paths = (fpath, "", "")
                                ensure_glyph!(atlas190, UInt32(0x00E9), slot)
                            end
                            open(out_path, "w") do io
                                println(io, "pid=", getpid())
                                println(io, "qmark=", qmark_eq)
                                println(io, "ok190=", ok190)
                                println(io, "msg190=", replace(msg190, '\\n' => ' '))
                                println(io, "project=", something(Base.active_project(), ""))
                                println(io, "depot=", join(Base.DEPOT_PATH, '|'))
                            end
                        end
                        main(ARGS[1], ARGS[2], ARGS[3], ARGS[4], ARGS[5], ARGS[6], ARGS[7])
                        """)
                        wst = :timed_out
                        wcode = -1
                        werr = ""
                        win_stdout = joinpath(shim_td, "win_pager_stdout.txt")
                        win_stderr = joinpath(shim_td, "win_pager_stderr.txt")
                        try
                            wcmd = setenv(
                                `$(Base.julia_cmd()) --startup-file=no --project=$shim_project $win_jl $fpath $mpath $bpath $shim_lib $pager_log $pager190 $win_res`,
                                _shim_clean_env(),
                            )
                            wcmd = pipeline(wcmd, stdout = win_stdout, stderr = win_stderr)
                            wst, wcode = _shim_run_bounded(wcmd, 180.0)
                        catch err
                            err isa InterruptException && rethrow()
                            wst = :error
                            wcode = -1
                            werr = sprint(showerror, err)
                        end
                        wio = wcode == 0 ? "" : _shim_child_log(win_stdout, win_stderr)
                        @test wst === :ok
                        @test (wcode, wio) == (0, "")
                        @test werr == ""
                        @test isfile(win_res)
                        wkv = _shim_kv(win_res)
                        @test !isempty(get(wkv, "pid", ""))
                        @test get(wkv, "pid", "") != string(getpid())
                        @test _shim_same_project(get(wkv, "project", ""), shim_project)
                        @test get(wkv, "depot", "") == join(Base.DEPOT_PATH, '|')
                        @test get(wkv, "qmark", "") == "true"
                        # 1.9.0 must be the text load_sdf_font reported. pd/pn
                        # also match the 3.7.11 fallback, so they do not prove it.
                        @test get(wkv, "ok190", "") == "true"
                        msg190 = get(wkv, "msg190", "")
                        @test occursin("1.9.0", msg190)
                        @test !occursin("3.7.11", msg190)

                        pi = 0
                        pd = 0
                        pn = 0
                        # Missing log is a failed assertion. eachline would throw
                        # SystemError and abort the outer runner.
                        # A `|| "msg"` form evaluates to a String when the file is
                        # missing, which Test records as Error, not Fail.
                        @test isfile(pager_log)
                        if isfile(pager_log)
                            for ln in eachline(pager_log)
                                s = strip(ln)
                                s == "I" && (pi += 1)
                                s == "D" && (pd += 1)
                                s == "N" && (pn += 1)
                            end
                        end
                        @test pi == 1
                        @test pd == 1
                        @test pn == 0

                        # On 1.9.0, paging must refuse the face (D=1, N=0).
                        # getenv would keep the 3.7.11 fallback and log N.
                        @test isfile(pager190)
                        pd190 = 0
                        pn190 = 0
                        if isfile(pager190)
                            for ln in eachline(pager190)
                                s = strip(ln)
                                s == "D" && (pd190 += 1)
                                s == "N" && (pn190 += 1)
                            end
                        end
                        @test pd190 == 1
                        @test pn190 == 0
                    else
                            pager_log = joinpath(shim_td, "ft_pager.log")
                            shim_proj = joinpath(shim_td, "shim_proj")
                            mkpath(shim_proj)
                            _shim_toml_esc(p::String) = replace(p, "\\" => "\\\\")
                            write(joinpath(shim_proj, "Project.toml"), """
                            [deps]
                            FreeType2_jll = "d7e528f0-a631-5988-bf34-fe36492bcfd7"
                            Strata = "7a3e8b12-4c91-4d5a-9b21-1f8e4a6d3c01"
                            """)
                            write(joinpath(shim_proj, "LocalPreferences.toml"), """
                            [FreeType2_jll]
                            libfreetype_path = "$(_shim_toml_esc(shim_lib))"
                            """)
                            _shim_lp_sep = Sys.iswindows() ? ";" : ":"
                            shim_env = _shim_clean_env(
                                "JULIA_LOAD_PATH" => join(["@", "@stdlib"], _shim_lp_sep),
                                "STRATA_FT_SHIM_LOG" => shim_log,
                                "TMPDIR" => cache_td, "TEMP" => cache_td, "TMP" => cache_td,
                                "XDG_CACHE_HOME" => cache_td, "HOME" => cache_td,
                            )
                            _active_manifest = joinpath(dirname(shim_project), "Manifest.toml")
                            _repo_manifest = joinpath(proj_dir, "Manifest.toml")
                            _seed_manifest = isfile(_active_manifest) ? _active_manifest : _repo_manifest
                            isfile(_seed_manifest) && cp(_seed_manifest, joinpath(shim_proj, "Manifest.toml"); force = true)
                            run(`$(Base.julia_cmd()) --startup-file=no --project=$shim_proj -e 'using Pkg; Pkg.develop(PackageSpec(path=ARGS[1]); io=devnull)' $proj_dir`)
                            run(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$shim_proj $child_jl $fpath $mpath $bpath $shim_log $res_txt $pager_log`, shim_env))
                            @test isfile(res_txt)
                            kv = Dict{String, String}()
                            for ln in eachline(res_txt)
                                idx = findfirst('=', ln)
                                idx === nothing && continue
                                kv[ln[1:(idx - 1)]] = ln[(idx + 1):end]
                            end
                            @test get(kv, "ok1", "") == "true"
                            @test get(kv, "i1", "") == "1"
                            @test get(kv, "d1", "") == "1"
                            msg1 = get(kv, "m1", "")
                            @test occursin("3.7.11", msg1)
                            @test occursin(shim_lib, msg1)
                            @test occursin("FreeType 2.x", msg1)
                            @test occursin("libfreetype_path", msg1)

                            @test get(kv, "ok2", "") == "true"
                            @test get(kv, "i2", "") == "2"
                            @test get(kv, "d2", "") == "2"
                            msg2 = get(kv, "m2", "")
                            @test occursin("3.7.11", msg2)
                            @test occursin(shim_lib, msg2)
                            @test occursin("FreeType 2.x", msg2)
                            @test occursin("libfreetype_path", msg2)
                            @test !any(endswith(".bin"), (f for (_, _, fs) in walkdir(cache_td) for f in fs))
                            @test get(kv, "qmark", "") == "true"
                            @test get(kv, "pi", "") == "1"
                            @test get(kv, "pd", "") == "1"
                            @test get(kv, "pn", "") == "0"
                            # FreeType 1.9.0: paging disabled, face not opened (kills inlined maj >= 3).
                            @test get(kv, "pd190", "") == "1"
                            @test get(kv, "pn190", "") == "0"
                    end

                    # Verify Module-overload Preferences override from a Strata+Preferences-only project
                    # (no FreeType2_jll in Project.toml [deps] initially).
                    pref_proj = joinpath(shim_td, "pref_only_proj")
                    mkpath(pref_proj)
                    _pref_manifest = isfile(joinpath(dirname(shim_project), "Manifest.toml")) ?
                        joinpath(dirname(shim_project), "Manifest.toml") : joinpath(proj_dir, "Manifest.toml")
                    isfile(_pref_manifest) && cp(_pref_manifest, joinpath(pref_proj, "Manifest.toml"); force = true)
                    _pref_lp = join(["@", "@stdlib"], Sys.iswindows() ? ';' : ':')
                    _pref_env = _shim_clean_env(
                        "JULIA_LOAD_PATH" => _pref_lp,
                        "STRATA_FT_SHIM_LOG" => shim_log,
                        "TMPDIR" => cache_td, "TEMP" => cache_td, "TMP" => cache_td,
                        "XDG_CACHE_HOME" => cache_td, "HOME" => cache_td,
                    )
                    run(`$(Base.julia_cmd()) --startup-file=no --project=$pref_proj -e 'using Pkg; Pkg.develop(PackageSpec(path=ARGS[1]); io=devnull); Pkg.add("Preferences"; preserve=Pkg.PRESERVE_ALL, io=devnull)' $proj_dir`)
                    run(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$pref_proj -e 'using Preferences, Strata; set_preferences!(Strata.FreeType2_jll, "libfreetype_path" => ARGS[1]; force = true)' $shim_lib`, _pref_env))
                    @test isfile(joinpath(pref_proj, "LocalPreferences.toml"))
                    @test occursin("FreeType2_jll", read(joinpath(pref_proj, "Project.toml"), String))
                    pref_out = joinpath(shim_td, "pref_out.txt")
                    pref_jl = joinpath(shim_td, "run_pref.jl")
                    write(pref_jl, """
                    using Strata
                    function _run_pref(fpath, mpath, bpath, out_path)
                        msg = ""
                        try
                            load_sdf_font(fpath; base_px = 40, atlas_size = 1536, mono_path = mpath, bold_path = bpath, use_cache = false)
                        catch e
                            msg = e isa ErrorException ? e.msg : string(e)
                        end
                        open(out_path, "w") do io
                            println(io, Strata.FreeType2_jll.libfreetype)
                            println(io, replace(msg, '\\n' => ' '))
                        end
                    end
                    _run_pref(ARGS[1], ARGS[2], ARGS[3], ARGS[4])
                    """)
                    run(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$pref_proj $pref_jl $fpath $mpath $bpath $pref_out`, _pref_env))
                    pref_lines = readlines(pref_out)
                    @test !isempty(pref_lines) && pref_lines[1] == shim_lib
                    @test length(pref_lines) >= 2 && occursin("3.7.11", pref_lines[2])
                    @test occursin(shim_lib, pref_lines[2])

                    # Verify lib_source = "system" direct-load subprocess (zero JLLs loaded)
                    sys_proj = joinpath(shim_td, "sys_proj")
                    mkpath(sys_proj)
                    write(joinpath(sys_proj, "LocalPreferences.toml"), """
                    [Strata]
                    lib_source = "system"
                    """)
                    isfile(_pref_manifest) && cp(_pref_manifest, joinpath(sys_proj, "Manifest.toml"); force = true)
                    run(`$(Base.julia_cmd()) --startup-file=no --project=$sys_proj -e 'using Pkg; Pkg.develop(PackageSpec(path=ARGS[1]); io=devnull)' $proj_dir`)
                    sys_out = joinpath(shim_td, "sys_out.txt")
                    _sys_ft_env = Sys.iswindows() ?
                        (isempty(get(ENV, "STRATA_LIBFREETYPE", "")) ? Strata.FreeType2_jll.libfreetype : get(ENV, "STRATA_LIBFREETYPE", "")) :
                        ""
                    _sys_env = Sys.iswindows() ?
                        _shim_clean_env("JULIA_LOAD_PATH" => _pref_lp, "STRATA_LIBFREETYPE" => _sys_ft_env,
                                        "TMPDIR" => cache_td, "TEMP" => cache_td, "TMP" => cache_td) :
                        _shim_clean_env("JULIA_LOAD_PATH" => _pref_lp,
                                        "TMPDIR" => cache_td, "TEMP" => cache_td, "TMP" => cache_td,
                                        "XDG_CACHE_HOME" => cache_td, "HOME" => cache_td)
                    run(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$sys_proj -e '
                        using Strata
                        mods = Set(nameof.(values(Base.loaded_modules)))
                        a = load_sdf_font(ARGS[1]; base_px = 40, atlas_size = 1536, mono_path = ARGS[2], bold_path = ARGS[3], use_cache = false)
                        open(ARGS[4], "w") do io
                            println(io, "lib_source=", Strata._LIB_SOURCE)
                            println(io, "has_ft_jll=", :FreeType2_jll in mods)
                            println(io, "has_sdl_jll=", :SDL2_jll in mods)
                            println(io, "win_loader=", Strata._FT_USE_WIN_LOADER)
                            println(io, "atlas_loaded=", a.loaded)
                        end
                    ' $fpath $mpath $bpath $sys_out`, _sys_env))
                    sys_kv = _shim_kv(sys_out)
                    @test get(sys_kv, "lib_source", "") == "system"
                    @test get(sys_kv, "has_ft_jll", "") == "false"
                    @test get(sys_kv, "has_sdl_jll", "") == "false"
                    @test get(sys_kv, "win_loader", "") == string(Sys.iswindows())
                    @test get(sys_kv, "atlas_loaded", "") == "true"
                end
            end
        end
    end
    @testset "Bundled DejaVu Fallback Fonts" begin
        reg_b = Strata._bundled_font_path("DejaVuSans.ttf")
        mono_b = Strata._bundled_font_path("DejaVuSansMono.ttf")
        @test !isempty(reg_b) && isfile(reg_b)
        @test !isempty(mono_b) && isfile(mono_b)
        @test isfile(joinpath(dirname(reg_b), "LICENSE"))
        b_atlas = load_sdf_font(reg_b; base_px = 40, atlas_size = 1536, mono_path = mono_b, bold_path = reg_b, use_cache = false)
        @test b_atlas.loaded
        @test b_atlas.mono_loaded
        @test glyph_metric(b_atlas, UInt8('A'), UInt8(FONT_REGULAR)).valid
        @test glyph_metric(b_atlas, UInt8('A'), UInt8(FONT_MONO)).valid
    end
end

@testset "Tracking and shared baselines" begin
    list = DrawList(64)
    color = rgba(255,255,255)
    for atlas in (empty_sdf_atlas(), Strata._load_app_atlas(AppConfig()))
        top = text_top_at_baseline(atlas, 36f0, 16f0)
        @test top < 36f0
        for str in ("", "X", "AV", "Δv 12", "船A"), bold in (true, false)
            reset!(list)
            normal = measure_text_width(atlas, str, 16f0; bold)
            width = measure_text_width(atlas, str, 16f0; bold, tracking = 2f0)
            @test width ≈ normal + 2f0 * max(0,length(str)-1)
            @test measure_text_width(atlas, str, 16f0; bold, tracking = NaN32) == normal
            @test draw_sdf_text!(list, atlas, 5f0, top, str, 16f0, color; bold, tracking = 2f0) == 5f0 + width
            @test draw_sdf_text_ellipsis!(list, atlas, 5f0, top, str, 16f0, color, width; bold, tracking = 2f0) == 5f0 + width
        end
        reset!(list)
        draw_sdf_text!(list, atlas, 0f0, top, "AB", 16f0, color; tracking = 1f0)
        @test list.commands[1].p1 ≈ (atlas.loaded ? 36f0 : top)
        @test list.commands[2].p0 ≈ measure_text_width(atlas, "A", 16f0) + 1f0
        @test measure_text_width(atlas, "AB", 16f0; tracking = -500f0) ≈ measure_text_width(atlas, "B", 16f0)
        reset!(list)
        @test draw_sdf_text_ellipsis!(list, atlas, 0f0, top, "LONG", 16f0, color, 1f0; tracking = 2f0) == 0f0
        @test list.count == 0
        stop = draw_sdf_text_ellipsis!(list, atlas, 0f0, top, "ABCDEFGH", 16f0, color, 60f0; tracking = 2f0)
        @test 0f0 < stop <= 60f0
        @test list.count > 1
        @test (@allocated draw_sdf_text_ellipsis!(list, atlas, 0f0, top, "ABCDEFGH", 16f0, color, 60f0; tracking = 2f0)) == 0
    end
    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(Strata._tracked_run!, (DrawList, SDFFontAtlas, String, Float32, UInt8, Float32, Float32, Float32, ColorRGBA, Float32))
    end
end

@testset "Cap-centered label baselines" begin
    bitmap = empty_sdf_atlas()
    for (px, scale) in ((2f0,1f0), (11f0,1f0), (12f0,2f0), (20f0,3f0))
        baseline = text_baseline_at_center(bitmap, 31.25f0, px)
        @test text_top_at_baseline(bitmap, baseline, px) == 31.25f0 - 3.5f0 * scale
    end
    atlas = Strata._load_app_atlas(AppConfig())
    list = DrawList(32)
    color = rgba(255,255,255)
    if atlas.loaded
        for (mono,bold) in ((false,false),(true,false),(false,true)), px in (16f0,20f0,24f0)
            baseline = text_baseline_at_center(atlas, 31.25f0, px; mono, bold)
            top = text_top_at_baseline(atlas, baseline, px)
            reset!(list)
            draw_sdf_text!(list, atlas, 8f0, top, "H", px, color; mono, bold)
            cmd = list.commands[1]
            @test cmd.p1 ≈ baseline
            slot = Strata._resolve_font_slot(atlas, mono, bold)
            h = glyph_metric(atlas, UInt8('H'), slot)
            @test h.valid
            y0 = cmd.p1 - h.bearing_y * px / atlas.base_px
            y1 = y0 + h.ph * px / atlas.base_px
            @test (y0+y1)/2 ≈ 31.25f0
            for label in ("8", "19.9", "kg")
                reset!(list)
                y = text_top_at_baseline(atlas, baseline, 13f0)
                draw_sdf_text!(list, atlas, 0f0, y, label, 13f0, color)
                @test list.commands[1].p1 ≈ baseline
            end
            @test (@allocated text_baseline_at_center(atlas, 31.25f0, px; mono, bold)) == 0
        end
        idx = Int('H') - Int(' ') + 1
        saved = atlas.metrics[idx]
        try
            atlas.metrics[idx] = Strata._empty_metric()
            @test text_baseline_at_center(atlas, 0f0, atlas.base_px) == atlas.ascent / 2
        finally
            atlas.metrics[idx] = saved
        end
    end
    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(text_baseline_at_center, (SDFFontAtlas, Float32, Float32))
    end
end

@testset "Reusable text styles" begin
    @test isbitstype(TextStyle)
    @test_throws ArgumentError TextStyle(0f0)
    @test_throws ArgumentError TextStyle(12f0; line_height = Inf32)
    @test_throws ArgumentError TextStyle(12f0; tracking = NaN32)
    function styled_frame!(list, ui, style, width)
        reset!(list)
        begin_frame!(ui, Rect(0f0, 0f0, width, 200f0), 0.016f0)
        begin_vstack!(ui; gap = 0f0)
        ui_label!(ui, "AB", style)
        ui_text_wrapped!(ui, "AB AB", style; width)
        end_container!(ui)
        end_frame!(ui, list)
    end
    for atlas in (empty_sdf_atlas(), Strata._load_app_atlas(AppConfig())), face in (FONT_REGULAR, FONT_MONO, FONT_BOLD)
        style = TextStyle(20f0; font = face, tracking = 4f0, line_height = 34f0, align = TEXT_BOTTOM_END)
        list, ui = DrawList(), UIContext(atlas, InputState())
        width = measure_text_width(atlas, "AB", style)
        @test width ≈ measure_text_width(atlas, "AB", 20f0; mono = face == FONT_MONO, bold = face == FONT_BOLD) + 4f0
        box = Rect(0f0, 0f0, 120f0, 60f0)
        @test draw_sdf_text!(list, atlas, box, "AB", style, ui.theme.text) ≈ 120f0
        @test list.commands[1].p0 ≈ 120f0 - width
        @test list.commands[1].p1 ≈ 26f0 + (atlas.loaded ? atlas.ascent * (20f0 / atlas.base_px) : 0f0)
        styled_frame!(list, ui, style, 48f0)
        @test (@allocated styled_frame!(list, ui, style, 48f0)) == 0
        nodes = @view ui.layout.nodes[1:ui.layout.count]
        label = only(n for n in nodes if n.kind == Strata.NODE_LABEL)
        wrapped = only(n for n in nodes if n.kind == Strata.NODE_TEXT_WRAPPED)
        @test label.meas_w ≈ width
        @test label.meas_h == 34f0
        @test wrapped.meas_h == 68f0
        glyphs = [c for c in list.commands[1:list.count] if c.extra == UInt8('A') || c.extra == UInt8('B')]
        @test length(glyphs) == 6
        @test all(i -> glyphs[i].p0 ≈ 48f0 - width, (1, 3, 5))
        @test glyphs[5].p1 - glyphs[3].p1 ≈ 34f0
        @test glyphs[2].p0 ≈ glyphs[4].p0 ≈ glyphs[6].p0
    end

    # A three-byte glyph must stay intact when tracking pushes the next one
    # to a new line. No leading or trailing tracking on either line.
    atlas = empty_sdf_atlas()
    ui = UIContext(atlas, InputState())
    list = DrawList()
    begin_frame!(ui, Rect(0f0, 0f0, 40f0, 120f0), 0.016f0)
    ui_text_wrapped!(ui, "AΩ→B", TextStyle(16f0; tracking = 3f0, line_height = 24f0); width = 40f0)
    end_frame!(ui, list)
    glyphs = [c for c in list.commands[1:list.count] if c.kind == Strata.CMD_GLYPH]
    @test [c.p0 for c in glyphs] == [0f0, 15f0, 0f0, 15f0]
    @test [c.p1 for c in glyphs] == [0f0, 0f0, 24f0, 24f0]
end
