using Test
using Strata

# Issue #11: path-taking loaders must fail fast on FIFOs, devices, directories,
# and files past their cap. The silent-writer FIFO blocks in read if the
# S_ISREG / FILE_TYPE_DISK check is removed, so that case fails closed.

const _REG_FONT = joinpath(@__DIR__, "..", "assets", "fonts", "DejaVuSans.ttf")
# Pkg.test() points Base.active_project() at a temp sandbox. The studio example
# lives next to this file, so the child receives the path from @__DIR__.
const _REG_STUDIO = joinpath(@__DIR__, "..", "examples", "studio_inspector", "studio_app.jl")
# `$1` is the fifo path. `<>` opens O_RDWR so the writer does not block in open,
# and the path is never spliced into the shell text.
const _REG_WRITER_SH = raw"""exec 3<>"$1"; sleep 45"""
# FNV-1a of the master atlas for DejaVuSans.ttf, base_px=32, atlas_size=1024,
# mono_path="", bold_path="", use_cache=false (FT_New_Face tree).
const _REG_ATLAS_HASH = 0x54f2cd24baca9e73

function _reg_fnv(bytes::Vector{UInt8})::UInt64
    h = UInt64(0xcbf29ce484222325)
    @inbounds for b in bytes
        h ⊻= UInt64(b)
        h *= UInt64(0x100000001b3)
    end
    return h
end

function _reg_glyph_bytes(atlas::SDFFontAtlas, m::GlyphMetric)::Vector{UInt8}
    m.pw <= 0 && return UInt8[]
    out = Vector{UInt8}(undef, Int(m.pw) * Int(m.ph))
    k = 1
    for r in 0:(m.ph - Int32(1))
        row = Int(m.py + r) * Int(atlas.width) + Int(m.px)
        for c in 0:(m.pw - Int32(1))
            out[k] = atlas.pixels[row + c + 1]
            k += 1
        end
    end
    return out
end

function _reg_pad_file(path::String, prefix::Vector{UInt8}, n::Int)::Nothing
    length(prefix) <= n || error("prefix longer than cap")
    open(path, "w") do io
        write(io, prefix)
        truncate(io, n)
    end
    return nothing
end

# sgui rejects a trailing NUL line as an unknown record. Pad with one '#' comment
# so the file is exactly `n` bytes and still deserializes.
function _reg_pad_comment(path::String, prefix::Vector{UInt8}, n::Int)::Nothing
    length(prefix) < n || error("prefix leaves no room for a comment")
    prefix[end] == UInt8('\n') || error("prefix must end with a newline")
    open(path, "w") do io
        write(io, prefix)
        remain = n - length(prefix)
        write(io, UInt8('#'))
        remain > 1 && write(io, fill(UInt8(' '), remain - 1))
    end
    return nothing
end

function _reg_silent_writer(fifo::String)
    return run(pipeline(`bash -c $_REG_WRITER_SH _ $fifo`; stdout = devnull, stderr = devnull); wait = false)
end

function _reg_writer_ready(proc, fifo::String)::Bool
    # Bash inherits fd 3 until `exec 3<>` replaces it. A mismatch is not fatal;
    # keep polling until that redirect is the fifo or the writer exits.
    t0 = time()
    while (time() - t0) < 2.0
        process_running(proc) || return false
        if Sys.islinux()
            fd = "/proc/$(getpid(proc))/fd/3"
            if islink(fd)
                try
                    Base.samefile(readlink(fd), fifo) && return true
                catch
                end
            end
        else
            sleep(0.25)
            return process_running(proc)
        end
        sleep(0.02)
    end
    return false
end

function _reg_child(cmd::Cmd, ready_s::Float64, work_s::Float64)
    out_pipe = Pipe()
    err_pipe = Pipe()
    proc = run(pipeline(cmd; stdout = out_pipe, stderr = err_pipe); wait = false)
    close(out_pipe.in)
    close(err_pipe.in)
    lines = String[]
    reader = @async begin
        while !eof(out_pipe)
            push!(lines, readline(out_pipe))
        end
    end
    err_task = @async read(err_pipe, String)
    t0 = time()
    while !("READY" in lines) && process_running(proc) && (time() - t0) < ready_s
        sleep(0.02)
    end
    ready = "READY" in lines
    t1 = time()
    while process_running(proc) && (time() - t1) < work_s
        sleep(0.02)
    end
    timed_out = process_running(proc)
    if timed_out
        kill(proc, Base.SIGKILL)
        wait(proc)
    else
        wait(proc)
    end
    wait(reader)
    close(out_pipe)
    err = fetch(err_task)
    close(err_pipe)
    ready = "READY" in lines
    code = timed_out ? -1 : proc.exitcode
    return (; ready, timed_out, code, lines, err)
end

@testset "Shared non-blocking regular-file open (#11)" begin
    @testset "Caps, fd fstat, and Windows reserved names" begin
        @test Strata.FONT_MAX_FILE_BYTES == 67_108_864
        @test Strata.AUDIO_MAX_FILE_BYTES == 67_108_864
        @test Strata.SETTINGS_MAX_FILE_BYTES == 1_048_576
        @test Strata.SGUI_MAX_FILE_BYTES == 1_048_576
        @test Strata._PNG_MAX_FILE_BYTES == 1 << 30

        plat = read(joinpath(@__DIR__, "..", "src", "platform.jl"), String)
        @test occursin("Cint(0x0004) : Cint(2048)", plat)
        @test occursin("Cint(0x1000000) : Cint(0x80000)", plat)
        b0 = findfirst("BEGIN read_regular_file", plat)
        b1 = findfirst("END read_regular_file", plat)
        @test b0 !== nothing && b1 !== nothing
        body = plat[first(b0):first(b1)]
        @test occursin("jl_fstat", body)
        @test occursin("_REG_S_IFREG", body)
        @test occursin("CreateFileW", body)
        @test occursin("GetFileType", body)
        @test occursin("GetFileSizeEx", body)
        @test occursin("PLATFORM_O_NONBLOCK", body)
        @test occursin("_PLATFORM_O_CLOEXEC", body)
        @test !occursin("jl_lstat", body)
        @test !occursin("ccall(:stat", body)
        @test !occursin("ccall(:lstat", body)
        @test !occursin("2048", body)

        @test Strata._path_is_win_reserved_device("CON")
        @test Strata._path_is_win_reserved_device("NUL")
        @test Strata._path_is_win_reserved_device("aux.wav")
        @test Strata._path_is_win_reserved_device("COM1")
        @test Strata._path_is_win_reserved_device("con:")
        @test Strata._path_is_win_reserved_device("C:\\foo\\AUX.txt")
        @test Strata._path_is_win_reserved_device("NUL.tar.gz")
        @test Strata._path_is_win_reserved_device("\\\\.\\pipe\\strata")
        @test Strata._path_is_win_reserved_device("//./pipe/strata")
        @test Strata._path_is_win_reserved_device("\\\\?\\pipe\\x")
        @test !Strata._path_is_win_reserved_device("\\\\?\\C:\\ok.txt")
        @test !Strata._path_is_win_reserved_device("C:\\Windows\\Fonts\\arial.ttf")
        @test !Strata._path_is_win_reserved_device("COM10")
        @test !Strata._path_is_win_reserved_device("readme.txt")
        @test !Strata._path_is_win_reserved_device("auxiliary")
        @test !Strata._path_is_win_reserved_device("file.aux")
        # Space before the dot, NTFS alternate data stream, and a UNC pipe share.
        @test Strata._path_is_win_reserved_device("CON .txt")
        @test Strata._path_is_win_reserved_device("AUX .wav")
        @test Strata._path_is_win_reserved_device("CON:stream")
        @test Strata._path_is_win_reserved_device(raw"AUX:$DATA")
        @test Strata._path_is_win_reserved_device("\\\\localhost\\pipe\\strata")
        @test Strata._path_is_win_reserved_device("//localhost/pipe/strata")
        @test Strata._path_is_win_reserved_device("\\\\?\\UNC\\localhost\\pipe\\x")
        @test !Strata._path_is_win_reserved_device("\\\\localhost\\share\\file.txt")
        @test !Strata._path_is_win_reserved_device("file:stream")
        @test !Strata._path_is_win_reserved_device("COM10:stream")

        @test isfile(_REG_STUDIO)
        me = read(@__FILE__, String)
        # The needle is split so this assertion is not a copy of the forbidden call.
        @test !occursin("dirname(" * "Base.active_project())", me)
        @test occursin("include(studio_jl)", me)
        ttf = read(joinpath(@__DIR__, "..", "src", "ttf_atlas.jl"), String)
        @test !occursin("_FontByteRoot", ttf)
        p0 = findfirst("function _pack_ft_face!", ttf)
        p1 = findfirst("function _pack_ft_face_glyphs!", ttf)
        @test p0 !== nothing && p1 !== nothing && first(p0) < first(p1)
        pack = ttf[first(p0):first(p1)]
        @test occursin("GC.@preserve bytes", pack)
        @test occursin("finally", pack)
        @test occursin("_ft_done_face", pack)
        cts = code_typed(Strata._pack_ft_face!, (
            Strata._FTProcs, Ptr{Cvoid}, String, Int, Int32, Int32,
            Vector{UInt8}, Vector{Strata.GlyphMetric}, Int, Int32, Int32, Int32,
        ); optimize = true)
        @test length(cts) == 1
        @test any(stmt -> stmt isa Expr && stmt.head === :gc_preserve_end, cts[1][1].code)
    end

    @testset "Loader size caps" begin
        mktempdir() do td
            font = _REG_FONT
            @test isfile(font)

            # PNG keeps the 1 GiB cap. Exactly at the cap is opened (bad signature).
            # One byte over is rejected before the body is read.
            png_at = joinpath(td, "at.png")
            png_over = joinpath(td, "over.png")
            open(png_at, "w") do io
                truncate(io, Strata._PNG_MAX_FILE_BYTES)
            end
            open(png_over, "w") do io
                truncate(io, Strata._PNG_MAX_FILE_BYTES + 1)
            end
            err_at = try
                load_png(png_at)
                nothing
            catch e
                e
            end
            @test err_at isa ErrorException && occursin("Invalid PNG signature", err_at.msg)
            err_over = try
                load_png(png_over)
                nothing
            catch e
                e
            end
            @test err_over isa ErrorException && occursin("Unable to read PNG file", err_over.msg)

            ini_prefix = Vector{UInt8}(codeunits("[theme]\nbg = #11223344\n"))
            ini_at = joinpath(td, "at.ini")
            ini_over = joinpath(td, "over.ini")
            _reg_pad_file(ini_at, ini_prefix, Strata.SETTINGS_MAX_FILE_BYTES)
            _reg_pad_file(ini_over, ini_prefix, Strata.SETTINGS_MAX_FILE_BYTES + 1)
            base = dark_theme()
            got = load_theme_ini(ini_at; base = base)
            @test color_r(got.bg) == 0x11 && color_g(got.bg) == 0x22 && color_b(got.bg) == 0x33
            over_th = load_theme_ini(ini_over; base = base)
            @test over_th.bg == base.bg
            ok_g, _, _, gw, gh, _ = load_window_geometry!(ini_at)
            @test ok_g == false && gw == 0 && gh == 0
            geo_prefix = Vector{UInt8}(codeunits("[window]\nx = 3\ny = 4\nw = 800\nh = 600\nmaximized = false\n"))
            geo_at = joinpath(td, "geo.ini")
            geo_over = joinpath(td, "geo_over.ini")
            _reg_pad_file(geo_at, geo_prefix, Strata.SETTINGS_MAX_FILE_BYTES)
            _reg_pad_file(geo_over, geo_prefix, Strata.SETTINGS_MAX_FILE_BYTES + 1)
            ok_at, gx, gy, gw2, gh2, mx = load_window_geometry!(geo_at)
            @test ok_at && gx == Int32(3) && gy == Int32(4) && gw2 == Int32(800) && gh2 == Int32(600) && mx == false
            ok_bad, _, _, bw, bh, _ = load_window_geometry!(geo_over)
            @test ok_bad == false && bw == 0 && bh == 0

            sc = DesignScene("capscene")
            design_add_node!(sc, Int32(1), DW_PANEL, "root", "Root")
            pref = Vector{UInt8}(codeunits(sgui_serialize(sc)))
            sgui_at = joinpath(td, "at.sgui")
            sgui_over = joinpath(td, "over.sgui")
            _reg_pad_comment(sgui_at, pref, Strata.SGUI_MAX_FILE_BYTES)
            _reg_pad_comment(sgui_over, pref, Strata.SGUI_MAX_FILE_BYTES + 1)
            loaded_sc = DesignScene("blank")
            @test sgui_load_file!(loaded_sc, sgui_at)
            @test loaded_sc.name == "capscene"
            blank = DesignScene("blank")
            @test sgui_load_file!(blank, sgui_over) == false

            # Audio cap is also exercised by a valid WAV in test_sprites_audio.jl.
            # Here the shared reader accepts exactly 64 MiB and rejects one byte over,
            # and the loader rejects the over-cap path.
            aud_at = joinpath(td, "at.wav")
            aud_over = joinpath(td, "over.wav")
            open(aud_at, "w") do io
                truncate(io, Strata.AUDIO_MAX_FILE_BYTES)
            end
            open(aud_over, "w") do io
                truncate(io, Strata.AUDIO_MAX_FILE_BYTES + 1)
            end
            ab, ac = Strata.read_regular_file(aud_at, Strata.AUDIO_MAX_FILE_BYTES)
            @test ac == Strata.READ_FILE_OK && length(ab) == Strata.AUDIO_MAX_FILE_BYTES
            ab = UInt8[]
            ob, oc = Strata.read_regular_file(aud_over, Strata.AUDIO_MAX_FILE_BYTES)
            @test oc == Strata.READ_FILE_TOO_BIG && isempty(ob)
            eng = audio_init!(; headless = true)
            @test audio_load_wav!(eng, aud_over) == Int32(0)
            audio_shutdown!(eng)

            font_at = joinpath(td, "at.ttf")
            font_over = joinpath(td, "over.ttf")
            cp(font, font_at)
            cp(font, font_over)
            open(font_at, "a") do io
                truncate(io, Strata.FONT_MAX_FILE_BYTES)
            end
            open(font_over, "a") do io
                truncate(io, Strata.FONT_MAX_FILE_BYTES + 1)
            end
            at_atlas = load_sdf_font(font_at; base_px = 16, atlas_size = 256,
                                     mono_path = "", bold_path = "", use_cache = false)
            @test at_atlas.loaded
            at_atlas = empty_sdf_atlas()
            t_over = @elapsed over_atlas = load_sdf_font(font_over; base_px = 16, atlas_size = 256,
                                                          mono_path = "", bold_path = "", use_cache = false)
            @test !over_atlas.loaded
            @test t_over < 2.0

            dir_b, dir_c = Strata.read_regular_file(td, 64)
            @test dir_c == Strata.READ_FILE_NOT_REGULAR && isempty(dir_b)
            if !Sys.iswindows()
                zb, zc = Strata.read_regular_file("/dev/zero", 64)
                @test zc == Strata.READ_FILE_NOT_REGULAR && isempty(zb)
            end
            hello = joinpath(td, "hello.bin")
            write(hello, b"hello")
            hb, hc = Strata.read_regular_file(hello, 64)
            @test hc == Strata.READ_FILE_OK && hb == b"hello"
        end
    end

    @testset "Memory face matches master and survives GC" begin
        font = _REG_FONT
        atlas = load_sdf_font(font; base_px = 32, atlas_size = 1024,
                              mono_path = "", bold_path = "", use_cache = false)
        @test atlas.loaded
        @test _reg_fnv(atlas.pixels) == _REG_ATLAS_HASH
        for _ in 1:5
            GC.gc()
        end
        @test _reg_fnv(atlas.pixels) == _REG_ATLAS_HASH
        m_e = ensure_glyph!(atlas, UInt32(0x00e9))
        @test m_e.valid && m_e.pw > 0
        e_bytes = _reg_glyph_bytes(atlas, m_e)
        for _ in 1:5
            GC.gc()
        end
        m_n = ensure_glyph!(atlas, UInt32(0x00f1))
        @test m_n.valid && m_n.pw > 0
        n_bytes = _reg_glyph_bytes(atlas, m_n)
        fresh = load_sdf_font(font; base_px = 32, atlas_size = 1024,
                              mono_path = "", bold_path = "", use_cache = false)
        fe = ensure_glyph!(fresh, UInt32(0x00e9))
        fn = ensure_glyph!(fresh, UInt32(0x00f1))
        @test _reg_glyph_bytes(fresh, fe) == e_bytes
        @test _reg_glyph_bytes(fresh, fn) == n_bytes
        @test fe.advance == m_e.advance && fn.advance == m_n.advance
    end

    @testset "POSIX FIFO, directory, and /dev/zero" begin
        if Sys.iswindows()
            @test_skip "POSIX FIFO loaders require a POSIX fifo"
        else
            mktempdir() do td
                font = _REG_FONT
                ini = joinpath(td, "warm.ini")
                write(ini, "[theme]\nbg = #11223344\n")
                geo = joinpath(td, "warm_geo.ini")
                write(geo, "[window]\nx = 1\ny = 2\nw = 100\nh = 80\n")
                sc = DesignScene("warm")
                design_add_node!(sc, Int32(1), DW_PANEL, "root", "Root")
                sgui = joinpath(td, "warm.sgui")
                write(sgui, sgui_serialize(sc))
                png = joinpath(td, "warm.png")
                @test export_png(png, Texture2D(2, 2))
                wav = joinpath(td, "warm.wav")
                open(wav, "w") do io
                    write(io, b"RIFF", UInt32(36 + 8), b"WAVE")
                    write(io, b"fmt ", UInt32(16), UInt16(1), UInt16(1), UInt32(44100), UInt32(88200), UInt16(2), UInt16(16))
                    write(io, b"data", UInt32(4), Int16(1), Int16(-1))
                end
                fifo_nw = joinpath(td, "nowriter.fifo")
                fifo_sw = joinpath(td, "silent.fifo")
                run(`mkfifo $fifo_nw`)
                run(`mkfifo $fifo_sw`)
                spaced = joinpath(td, "a b")
                mkdir(spaced)
                fifo_q = joinpath(spaced, "quoted.fifo")
                run(`mkfifo $fifo_q`)
                quoted = _reg_silent_writer(fifo_q)
                try
                    @test _reg_writer_ready(quoted, fifo_q)
                finally
                    if process_running(quoted)
                        kill(quoted, Base.SIGKILL)
                        wait(quoted)
                    end
                end
                writer = _reg_silent_writer(fifo_sw)
                @test _reg_writer_ready(writer, fifo_sw)
                proj = Base.active_project()
                child = raw"""
                using Strata
                font, ini, geo, sgui, png, wav, fifo_nw, fifo_sw, dirp, studio_jl = ARGS
                include(studio_jl)
                load_sdf_font(font; base_px = 16, atlas_size = 256, mono_path = "", bold_path = "", use_cache = false)
                load_theme_ini(ini)
                load_window_geometry!(geo)
                sgui_load_file!(DesignScene("w"), sgui)
                load_png(png)
                eng = audio_init!(; headless = true)
                audio_load_wav!(eng, wav)
                audio_shutdown!(eng)
                isempty(_studio_read_file_text(ini)) && exit(2)
                println("READY")
                flush(stdout)
                base = dark_theme()
                function bad(label)
                    println("FAIL " * label)
                    flush(stdout)
                    exit(3)
                end
                function check(path)
                    a = load_sdf_font(path; base_px = 16, atlas_size = 256, mono_path = "", bold_path = "", use_cache = false)
                    a.loaded && bad("font " * path)
                    load_theme_ini(path; base = base).bg == base.bg || bad("theme " * path)
                    ok, _, _, _, _, _ = load_window_geometry!(path)
                    ok && bad("geo " * path)
                    sgui_load_file!(DesignScene("z"), path) && bad("sgui " * path)
                    try
                        load_png(path)
                        bad("png " * path)
                    catch e
                        e isa ErrorException || bad("png-type " * path)
                    end
                    eng2 = audio_init!(; headless = true)
                    r = audio_load_wav!(eng2, path)
                    audio_shutdown!(eng2)
                    r == Int32(0) || bad("audio " * path)
                    bytes, code = Strata.read_regular_file(path, 4096)
                    (code == Strata.READ_FILE_NOT_REGULAR && isempty(bytes)) || bad("read " * path)
                    _studio_read_file_text(path) == "" || bad("studio " * path)
                    return nothing
                end
                for p in (fifo_nw, fifo_sw, dirp, "/dev/zero")
                    check(p)
                end
                println("DONE")
                flush(stdout)
                exit(0)
                """
                cmd = `$(Base.julia_cmd()) --startup-file=no --project=$proj -e $child -- $font $ini $geo $sgui $png $wav $fifo_nw $fifo_sw $td $_REG_STUDIO`
                try
                    r = _reg_child(cmd, 90.0, 8.0)
                    ok = r.ready && !r.timed_out && r.code == 0
                    @test ok || error("ready=$(r.ready) timeout=$(r.timed_out) code=$(r.code)\n" *
                                      join(r.lines, "\n") * "\n" * r.err)
                finally
                    if process_running(writer)
                        kill(writer, Base.SIGKILL)
                        wait(writer)
                    end
                end
            end
        end
    end

    @testset "Windows reserved device names" begin
        if Sys.iswindows()
            proj = Base.active_project()
            child = raw"""
            using Strata
            studio_jl = ARGS[1]
            include(studio_jl)
            println("READY")
            flush(stdout)
            names = ("CON", "NUL", "aux.wav", "COM1", "\\\\.\\pipe\\strata_no_such_pipe")
            base = dark_theme()
            for path in names
                a = load_sdf_font(path; base_px = 16, atlas_size = 128, mono_path = "", bold_path = "", use_cache = false)
                a.loaded && exit(3)
                load_theme_ini(path; base = base).bg == base.bg || exit(4)
                ok, _, _, _, _, _ = load_window_geometry!(path)
                ok && exit(5)
                sgui_load_file!(DesignScene("z"), path) && exit(6)
                try
                    load_png(path)
                    exit(7)
                catch e
                    e isa ErrorException || exit(8)
                end
                eng = audio_init!(; headless = true)
                r = audio_load_wav!(eng, path)
                audio_shutdown!(eng)
                r == Int32(0) || exit(9)
                _studio_read_file_text(path) == "" || exit(10)
            end
            println("DONE")
            exit(0)
            """
            cmd = `$(Base.julia_cmd()) --startup-file=no --project=$proj -e $child -- $_REG_STUDIO`
            r = _reg_child(cmd, 90.0, 8.0)
            ok = r.ready && !r.timed_out && r.code == 0
            @test ok || error("ready=$(r.ready) timeout=$(r.timed_out) code=$(r.code)\n" *
                              join(r.lines, "\n") * "\n" * r.err)
        else
            @test_skip "Windows device-name opens run only on Windows"
        end
    end
end
