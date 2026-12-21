using Test
using Strata

@testset "M13-S1: Dynamic On-Demand UTF-8 SDF Glyph Cache" begin
    @testset "Core GlyphKey & DynamicGlyphCache Invariants" begin
        @test isbitstype(GlyphKey)
        @test sizeof(DrawCommand) == 36
        atlas = empty_sdf_atlas()
        @test atlas.cache isa DynamicGlyphCache
        @test atlas.cache.count == Int32(0)
        @test atlas.cache.dirty_version == UInt32(0)
        # Unloaded atlas falls back gracefully to '?'
        m = ensure_glyph!(atlas, UInt32(0x00e9))
        @test !m.valid
        @test glyph_metric(atlas, UInt32(0x00e9)).valid == false

        # Synthetic dynamic cache insert/lookup without FreeType (0 B on hit)
        gm = GlyphMetric(0.1f0, 0.2f0, 0.2f0, 0.3f0, Int32(10), Int32(20), Int32(16), Int32(24),
                         2.0f0, 18.0f0, 22.0f0, true, 0x00, 0x00, 0x00)
        didx = Strata._dyn_cache_insert!(atlas.cache, UInt32(0x00e9), UInt8(FONT_REGULAR), gm)
        @test didx == Int32(1)
        @test Strata._dyn_cache_lookup(atlas.cache, UInt32(0x00e9), UInt8(FONT_REGULAR)) == Int32(1)
        code, slot = Strata._encode_dyn_code(didx)
        @test (slot & 0x80) != 0x00
        gm2 = glyph_metric(atlas, code, slot)
        @test gm2.valid && gm2.advance == 22.0f0
        @test (@allocated Strata._dyn_cache_lookup(atlas.cache, UInt32(0x00e9), UInt8(FONT_REGULAR))) == 0
    end

    @testset "Real FreeType On-Demand UTF-8 Paging & 0 B/frame Steady-State" begin
        fpath = default_system_font_path()
        if !isempty(fpath)
            atlas = load_sdf_font(fpath; use_cache = false)
            @test atlas.loaded
            v0 = atlas.cache.dirty_version

            # Accented Latin, Greek, Math, Box-drawing (all outside ENG_UNICODE_CP)
            sample = "café über naïve | λ Ψ | ∫ ∂ | ┌─┐│└─┘"
            for cp in (UInt32('é'), UInt32('ü'), UInt32('ï'), UInt32('Ψ'), UInt32('∫'), UInt32('∂'), UInt32('┌'), UInt32('─'), UInt32('│'))
                m = ensure_glyph!(atlas, cp, UInt8(FONT_REGULAR))
                @test m.advance > 0.0f0
            end
            @test atlas.cache.dirty_version > v0
            @test atlas.cache.count >= Int32(5)

            # Render via CPU and Tiled CPU backends and verify exact pixel parity
            list = DrawList(512)
            draw_sdf_text!(list, atlas, 12.0f0, 20.0f0, sample, 22.0f0, rgba(240, 245, 255))
            @test list.count > Int32(10)

            fb_cpu = Framebuffer(640, 80)
            clear!(fb_cpu, rgba(12, 16, 28))
            execute!(fb_cpu, list, atlas)
            @test count(==(rgba(12, 16, 28).argb), fb_cpu.pixels) < length(fb_cpu.pixels)

            fb_tiled = Framebuffer(640, 80)
            tw = TileWork(fb_tiled)
            clear!(fb_tiled, rgba(12, 16, 28))
            execute_tiled!(fb_tiled, list, atlas, tw)
            @test fb_cpu.pixels == fb_tiled.pixels

            # Steady-state 0 B/frame on cache hits
            function _step_utf8!(l, fb, a, txt)
                reset!(l)
                w = measure_text_width(a, txt, 20.0f0)
                draw_sdf_text!(l, a, 10.0f0, 16.0f0, txt, 20.0f0, rgba(255, 255, 255))
                execute!(fb, l, a)
                return w
            end
            _step_utf8!(list, fb_cpu, atlas, sample)
            @test (@allocated _step_utf8!(list, fb_cpu, atlas, sample)) == 0
        else
            @test true
        end
    end

    if @isdefined(assert_zero_dynamic_dispatch)
        @testset "Static Dispatch Audit" begin
            assert_zero_dynamic_dispatch(ensure_glyph!, (SDFFontAtlas, UInt32, UInt8))
            assert_zero_dynamic_dispatch(measure_text_width, (SDFFontAtlas, String, Float32))
            assert_zero_dynamic_dispatch(draw_sdf_text!, (DrawList, SDFFontAtlas, Float32, Float32, String, Float32, ColorRGBA))
        end
    end

    @testset "B1-B4: Cache Cap, Control Chars, Strict UTF-8 & SDF Cache Hardening" begin
        # B3: Strict UTF-8 validation
        @test Strata._decode_utf8_cp(0x41, 0x00, 0x00, 0x00, 1) == (UInt32('A'), 1)
        @test Strata._decode_utf8_cp(0xc3, 0xa9, 0x00, 0x00, 2) == (UInt32('é'), 2)
        @test Strata._decode_utf8_cp(0xe2, 0x82, 0xac, 0x00, 3) == (UInt32('€'), 3)
        @test Strata._decode_utf8_cp(0xf0, 0x9f, 0x98, 0x80, 4) == (UInt32(0x1f600), 4)
        # Bad continuations, truncated, overlong, surrogates, >0x10FFFF, standalone continuation (c18/utf8.jl)
        @test Strata._decode_utf8_cp(0xc3, 0x41, 0x00, 0x00, 2) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xe2, 0x41, 0x41, 0x00, 3) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xf0, 0x41, 0x41, 0x41, 4) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xc3, 0x20, 0x00, 0x00, 2) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xc3, 0xa9, 0x00, 0x00, 1) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xc0, 0x80, 0x00, 0x00, 2) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xc1, 0xbf, 0x00, 0x00, 2) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xe0, 0x80, 0x80, 0x00, 3) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xf0, 0x80, 0x80, 0x80, 4) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xed, 0xa0, 0x80, 0x00, 3) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xed, 0xbf, 0xbf, 0x00, 3) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xf4, 0x90, 0x80, 0x80, 4) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xf7, 0xbf, 0xbf, 0xbf, 4) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xf8, 0x88, 0x80, 0x80, 4) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0xe2, 0x82, 0x00, 0x00, 2) == (UInt32('?'), 1)
        @test Strata._decode_utf8_cp(0x80, 0x00, 0x00, 0x00, 1) == (UInt32('?'), 1)
        @test measure_text_width(empty_sdf_atlas(), String(UInt8[0xc3, 0x41]), 16.0f0) ==
              measure_text_width(empty_sdf_atlas(), "?A", 16.0f0)

        # B4: Bitmap pitch / pixel_mode validation
        @test Strata._ft_bitmap_copy_valid(Strata.FT_PIXEL_MODE_GRAY, Int32(16), Int32(16), Int32(16))
        @test Strata._ft_bitmap_copy_valid(Strata.FT_PIXEL_MODE_GRAY, Int32(16), Int32(16), Int32(-16))
        @test !Strata._ft_bitmap_copy_valid(Strata.FT_PIXEL_MODE_GRAY, Int32(16), Int32(16), Int32(8))
        @test !Strata._ft_bitmap_copy_valid(UInt8(1), Int32(16), Int32(16), Int32(16))
        @test !Strata._ft_bitmap_copy_valid(Strata.FT_PIXEL_MODE_GRAY, Int32(0), Int32(16), Int32(16))

        # B4: Per-user cache path (not predictable /tmp/strata_sdf_*.bin)
        fpath = default_system_font_path()
        cdir = Strata._sdf_cache_dir()
        if !Sys.iswindows()
            @test !startswith(cdir, "/tmp/strata_sdf_")
            @test cdir != "/tmp"
        end

        if !isempty(fpath)
            atlas = load_sdf_font(fpath; use_cache = false)
            @test atlas.loaded

            # B2: Control chars < 0x20 and 0x7f draw as space without FreeType calls or paging
            sp_m = glyph_metric(atlas, UInt8(' '), UInt8(FONT_REGULAR))
            c0 = atlas.cache.count
            v0 = atlas.cache.dirty_version
            for ctrl in (UInt32(0x00), UInt32('\t'), UInt32('\n'), UInt32('\r'), UInt32(0x1f), UInt32(0x7f))
                cm = ensure_glyph!(atlas, ctrl, UInt8(FONT_REGULAR))
                @test cm == sp_m
            end
            sp_w = measure_text_width(atlas, " ", 16.0f0)
            for s in ("\t", "\n", "\0", "\x1f")
                @test measure_text_width(atlas, s, 16.0f0) == sp_w
            end
            @test atlas.cache.count == c0
            @test atlas.cache.dirty_version == v0
            @test (@allocated ensure_glyph!(atlas, UInt32('\n'), UInt8(FONT_REGULAR))) == 0

            # B1: Missing codepoint memoizes '?' without repeat FreeType calls or dirty_version bump
            missing_cp = UInt32(0x0010fffe)
            vm0 = atlas.cache.dirty_version
            qm1 = ensure_glyph!(atlas, missing_cp, UInt8(FONT_REGULAR))
            @test qm1 == glyph_metric(atlas, UInt8('?'), UInt8(FONT_REGULAR))
            @test atlas.cache.dirty_version == vm0
            @test Strata._dyn_cache_lookup(atlas.cache, missing_cp, UInt8(FONT_REGULAR)) > Int32(0)
            @test (@allocated ensure_glyph!(atlas, missing_cp, UInt8(FONT_REGULAR))) == 0
            # c18/cap.jl: repeated calls to unmapped U+0378 allocate 0 B after first miss
            ensure_glyph!(atlas, UInt32(0x0378), UInt8(FONT_REGULAR))
            @test (@allocated ensure_glyph!(atlas, UInt32(0x0378), UInt8(FONT_REGULAR))) == 0

            # B1: Page 600 distinct codepoints -> stops at DYN_GLYPH_CAP (512), no pen/dirty_version advance after cap
            for cp in UInt32(0x0100):UInt32(0x0100 + 599)
                ensure_glyph!(atlas, cp, UInt8(FONT_REGULAR))
            end
            @test atlas.cache.count == Int32(Strata.DYN_GLYPH_CAP)
            dv_cap = atlas.cache.dirty_version
            px_cap = atlas.cache.pen_x
            py_cap = atlas.cache.pen_y
            for _frame in 1:5
                for cp in UInt32(0x0500):UInt32(0x0500 + 59)
                    ensure_glyph!(atlas, cp, UInt8(FONT_REGULAR))
                end
            end
            @test atlas.cache.count == Int32(Strata.DYN_GLYPH_CAP)
            @test atlas.cache.dirty_version == dv_cap
            @test atlas.cache.pen_x == px_cap
            @test atlas.cache.pen_y == py_cap

            # B4: Corrupt SGF2 v5 disk cache rejected cleanly
            tmp_cache_dir = mktempdir()
            try
                cpath = joinpath(tmp_cache_dir, "corrupt_test.bin")
                Strata._save_sdf_cache(cpath, atlas)
                @test Strata._load_sdf_cache(cpath, atlas.width, atlas.height, atlas.base_px) !== nothing

                raw = read(cpath)
                # Negative pen_x (bytes 17..20)
                bad1 = copy(raw)
                bad1[17:20] .= reinterpret(UInt8, Int32[-5])
                write(cpath, bad1)
                @test Strata._load_sdf_cache(cpath, atlas.width, atlas.height, atlas.base_px) === nothing

                # pen_y > height (bytes 21..24)
                bad2 = copy(raw)
                bad2[21:24] .= reinterpret(UInt8, Int32[atlas.height + Int32(10)])
                write(cpath, bad2)
                @test Strata._load_sdf_cache(cpath, atlas.width, atlas.height, atlas.base_px) === nothing

                # Out-of-bounds GlyphMetric[1] (offset 45 bytes into file)
                bad3 = copy(raw)
                bad_m = GlyphMetric(0.0f0, 0.0f0, 0.1f0, 0.1f0, Int32(-1), Int32(0), Int32(10), Int32(10),
                                    0.0f0, 0.0f0, 10.0f0, true, 0x00, 0x00, 0x00)
                bad3[46:(45 + sizeof(GlyphMetric))] .= reinterpret(UInt8, [bad_m])
                write(cpath, bad3)
                @test Strata._load_sdf_cache(cpath, atlas.width, atlas.height, atlas.base_px) === nothing
            finally
                rm(tmp_cache_dir; recursive = true, force = true)
            end

            # c18/cache_oob.jl: end-to-end load_sdf_font(use_cache=true) discards crafted pen_y=-400000 / pen_x=-2000000
            real_cpath = Strata._sdf_cache_path(fpath, 21, 1024, default_system_mono_font_path(), default_system_bold_font_path())
            rm(real_cpath; force = true)
            a_real = load_sdf_font(fpath; base_px = 21, atlas_size = 1024, use_cache = true)
            @test a_real.loaded
            open(real_cpath, "r+") do io
                seek(io, 20)
                write(io, Int32(-400000))
                seek(io, 16)
                write(io, Int32(-2000000))
            end
            b_real = load_sdf_font(fpath; base_px = 21, atlas_size = 1024, use_cache = true)
            @test b_real.loaded
            @test b_real.cache.pen_x >= Int32(0) && b_real.cache.pen_y >= Int32(0)
            m_oob = ensure_glyph!(b_real, UInt32(0x0100))
            @test m_oob.advance > 0.0f0
            rm(real_cpath; force = true)

            if !Sys.iswindows() && !Sys.isapple()
                # XDG_CACHE_HOME honored & POSIX temp fallback hardening (0700 + lstat)
                mktempdir() do td
                    xdg_dir = joinpath(td, "xdg_cache")
                    withenv("XDG_CACHE_HOME" => xdg_dir) do
                        @test Strata._sdf_cache_dir() == joinpath(xdg_dir, "strata", "sdf_cache")
                        @test isdir(joinpath(xdg_dir, "strata", "sdf_cache"))
                    end

                    uid_str = string(ccall(:getuid, UInt32, ()))
                    fb_dir = joinpath(td, "strata_sdf_cache_" * uid_str)
                    withenv("XDG_CACHE_HOME" => nothing, "HOME" => nothing, "TMPDIR" => td) do
                        # 1. Pre-created dir with mode 0755 is rejected (fail closed, no crash)
                        mkdir(fb_dir)
                        chmod(fb_dir, 0o755)
                        @test Strata._sdf_cache_dir() == ""
                        @test Strata._sdf_cache_path(fpath, 22, 1024, default_system_mono_font_path(), default_system_bold_font_path()) == ""
                        a_bad_mode = load_sdf_font(fpath; base_px = 22, atlas_size = 1024, use_cache = true)
                        @test a_bad_mode.loaded
                        @test isempty(readdir(fb_dir))
                        rm(fb_dir; recursive = true, force = true)

                        # 2. Symlink at fallback path (to a 0700 dir) is rejected (fail closed, no crash)
                        sym_target = joinpath(td, "victim_cache_target")
                        mkdir(sym_target)
                        chmod(sym_target, 0o700)
                        symlink(sym_target, fb_dir)
                        # Best-effort lchmod on platforms that support AT_SYMLINK_NOFOLLOW (e.g. BSD/macOS; Linux lstat is 0o120777)
                        ccall(:fchmodat, Cint, (Cint, Cstring, UInt32, Cint), -100, fb_dir, UInt32(0o700), Cint(0x100))
                        @test Strata._sdf_cache_dir() == ""
                        @test Strata._sdf_cache_path(fpath, 22, 1024, default_system_mono_font_path(), default_system_bold_font_path()) == ""
                        a_sym = load_sdf_font(fpath; base_px = 22, atlas_size = 1024, use_cache = true)
                        @test a_sym.loaded
                        @test isempty(readdir(sym_target))
                        rm(fb_dir; force = true)

                        # 2b. 0700 regular file (owned by current uid, mode 0o100700: zero 0o077 bits) is rejected
                        # solely by the S_ISDIR check (on Linux, lstat on symlinks is always 0o120777).
                        write(fb_dir, "not-a-dir")
                        chmod(fb_dir, 0o700)
                        @test (lstat(fb_dir).mode & 0o077) == 0
                        @test Strata._sdf_cache_dir() == ""
                        @test Strata._sdf_cache_path(fpath, 22, 1024, default_system_mono_font_path(), default_system_bold_font_path()) == ""
                        a_reg = load_sdf_font(fpath; base_px = 22, atlas_size = 1024, use_cache = true)
                        @test a_reg.loaded
                        @test read(fb_dir, String) == "not-a-dir"
                        rm(fb_dir; force = true)

                        # 3. Correct 0700 dir owned by current uid is accepted and used
                        mkdir(fb_dir)
                        chmod(fb_dir, 0o700)
                        @test Strata._sdf_cache_dir() == fb_dir
                        cpath_ok = Strata._sdf_cache_path(fpath, 22, 1024, default_system_mono_font_path(), default_system_bold_font_path())
                        @test startswith(cpath_ok, fb_dir * "/")
                        rm(cpath_ok; force = true)
                        a_ok = load_sdf_font(fpath; base_px = 22, atlas_size = 1024, use_cache = true)
                        @test a_ok.loaded
                        @test isfile(cpath_ok)
                    end
                end
            end
        end
    end
end

@testset "Baked atlas preserves native glyphs without font paths" begin
    path = default_system_font_path()
    sample = "Café déjà vu • 24 °C ± 2 µm → Ω"
    meta, pixels = bake_atlas(path, 40, sample)
    native = load_sdf_font(path; use_cache = false)
    baked = load_atlas(meta, pixels)
    @test baked.pixels === pixels
    @test baked.metrics == native.metrics
    @test baked.cache.face_paths == ("", "", "")
    @test baked.cache.count == length(meta.extra) > 0
    @test baked.cache.dirty_version == 0
    for (mono, bold) in ((false, false), (true, false), (false, true))
        @test measure_text_width(baked, sample, 19f0; mono, bold) ==
              measure_text_width(native, sample, 19f0; mono, bold)
        function render_text!(fb, list, atlas, sample, mono, bold)
            reset!(list)
            clear!(fb, rgba(4, 8, 16))
            draw_sdf_text!(list, atlas, 8f0, 4f0, sample, 19f0, rgba(255, 255, 255); mono, bold)
            execute!(fb, list, atlas)
        end
        a, b = Framebuffer(600, 48), Framebuffer(600, 48)
        list = DrawList(256)
        render_text!(a, list, native, sample, mono, bold)
        render_text!(b, list, baked, sample, mono, bold)
        @test a.pixels == b.pixels
        @test any(!=(a.pixels[1]), a.pixels)
        @test (@allocated render_text!(b, list, baked, sample, mono, bold)) == 0
    end
    count = baked.cache.count
    @test ensure_glyph!(baked, UInt32('水')) == glyph_metric(baked, UInt8('?'))
    @test baked.cache.count == count
    @test baked.cache.dirty_version == 0
    @test_throws ArgumentError load_atlas(meta, UInt8[])
    @test_throws ArgumentError bake_atlas("", 40, sample)
    @test_throws ArgumentError bake_atlas(path, 0, sample)
    push!(meta.extra, first(meta.extra))
    @test_throws ArgumentError load_atlas(meta, pixels)
    pop!(meta.extra)
    pop!(meta.metrics)
    @test_throws ArgumentError load_atlas(meta, pixels)
    @test measure_text_width(baked, sample, 19f0) == measure_text_width(native, sample, 19f0)
end

@testset "Shared glyph geometry on CPU, tiled CPU and OpenGL" begin
    # Different bake sizes expose accidental use of the shell's default 40 px metrics.
    sample = "FOUNDRY equipment • café 24 °C"
    meta, pixels = bake_atlas(default_system_font_path(), 48, sample; atlas_size = 2048)
    atlas = load_atlas(meta, pixels)
    width, height = 720, 80
    gl = gl_create_backend("Text geometry", width, height, atlas; hidden = true, vsync = false)
    try
        w, h = Int(gl.drawable_width), Int(gl.drawable_height)
        sx, sy = Float32(w / width), Float32(h / height)
        cpu, tiled = Framebuffer(w, h), Framebuffer(w, h)
        work = TileWork(tiled; ntiles = 4)
        list = DrawList(256)
        bg, fg = rgba(0, 0, 0), rgba(255, 255, 255)
        gpu = zeros(UInt32, w * h)
        function ink_bounds(pixels, w, h)
            left, right, top, bottom = w, 0, h, 0
            for y in 1:h, x in 1:w
                pixels[(y - 1) * w + x] & 0xff >= 0x80 || continue
                left, right = min(left, x), max(right, x)
                top, bottom = min(top, y), max(bottom, y)
            end
            return (left, right, top, bottom)
        end
        for size in (16f0, 19f0, 21f0, 22f0), (mono, bold) in ((false, false), (true, false), (false, true))
            reset!(list)
            clear!(cpu, bg)
            clear!(tiled, bg)
            advance = measure_text_width(atlas, sample, size; mono, bold)
            stop = draw_sdf_text!(list, atlas, 8.25f0, 12.5f0, sample, size, fg; mono, bold)
            @test stop ≈ 8.25f0 + advance
            execute!(cpu, list, atlas, sx, sy)
            execute_tiled!(tiled, list, atlas, work, sx, sy)
            @test cpu.pixels == tiled.pixels
            execute!(gl, list, bg)
            gl_finish!(gl)
            @test gl_read_framebuffer!(gl, gpu)
            a, b = ink_bounds(cpu.pixels, w, h), ink_bounds(gpu, w, h)
            @test a[1] < a[2] < w && a[3] < a[4] < h
            # The shader and software rasterizer use different antialiasing ramps.
            @test maximum(abs.(a .- b)) <= 1
        end
        @test (@allocated execute!(cpu, list, atlas, sx, sy)) == 0
        @test (@allocated execute_tiled!(tiled, list, atlas, work, sx, sy)) == 0
        @test (@allocated execute!(gl, list, bg)) == 0
    finally
        gl_destroy!(gl)
    end
end

@testset "Optional Unicode fallback face" begin
    fonts = joinpath(@__DIR__, "..", "assets", "fonts")
    primary = joinpath(fonts, "DejaVuSansMono.ttf")
    fallback = joinpath(fonts, "DejaVuSans.ttf")
    # The bundled mono face lacks Hebrew alef. Both faces include é.
    cp = UInt32('א')
    plain = load_sdf_font(primary; mono_path = "", bold_path = "")
    atlas = load_sdf_font(primary; mono_path = "", bold_path = "", fallback_path = fallback)
    @test plain.loaded && atlas.loaded
    @test ensure_glyph!(plain, cp) == glyph_metric(plain, UInt8('?'))
    metric = ensure_glyph!(atlas, cp)
    @test metric.valid && metric != glyph_metric(atlas, UInt8('?'))
    @test (@allocated ensure_glyph!(atlas, cp)) == 0
    @test ensure_glyph!(atlas, UInt32('é')).advance == ensure_glyph!(plain, UInt32('é')).advance
    @test ensure_glyph!(atlas, UInt32(0x10ffff)) == glyph_metric(atlas, UInt8('?'))
    smaller = load_sdf_font(primary; base_px = 20, mono_path = "", bold_path = "",
                            fallback_path = fallback, use_cache = false)
    @test ensure_glyph!(smaller, cp).advance < metric.advance
    # Switching the regular face back to 40 px must also reset the fallback size.
    ensure_glyph!(atlas, UInt32('ç'))
    reference = load_sdf_font(fallback; mono_path = "", bold_path = "")
    @test ensure_glyph!(atlas, UInt32('ב')).advance == ensure_glyph!(reference, UInt32('ב')).advance
    meta, pixels = bake_atlas(primary, 40, "א"; mono_path = "", bold_path = "",
                              fallback_path = fallback)
    baked = load_atlas(meta, pixels)
    @test isempty(baked.cache.fallback_path)
    @test ensure_glyph!(baked, cp) == metric
    function fallback_pixels(a)
        fb = Framebuffer(96, 72)
        list = DrawList(32)
        draw_sdf_text!(list, a, 8f0, 8f0, "א", 40f0, rgba(255,255,255))
        execute!(fb, list, a)
        return fb.pixels
    end
    @test fallback_pixels(atlas) == fallback_pixels(reference) == fallback_pixels(baked)
    @test fallback_pixels(plain) != fallback_pixels(atlas)
end
