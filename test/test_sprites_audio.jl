@testset "SpriteQuad (UV sub-rect, flip, rotation) & SDL2 Audio Mixer" begin
    @testset "Types & ABI invariants" begin
        @test isbitstype(SpriteQuad)
        @test isbitstype(DrawCommand)
        @test sizeof(DrawCommand) == 36
        @test isbitstype(AudioVoice)
        @test isbitstype(Strata.SDLAudioSpec)
        @test sizeof(Strata.SDLAudioSpec) == 32
    end

    @testset "UV packing round-trip (NaN-free)" begin
        for k in 0:16
            u = Float32(k) / 16.0f0
            v = Float32(16 - k) / 16.0f0
            p = Strata._pack_uv_pair(u, v)
            @test isfinite(p)
            ru, rv = Strata._unpack_uv_pair(p)
            @test ru == u
            @test rv == v
        end
    end

    @testset "SpriteQuad CPU & Tiled CPU parity (crop, flip, 90deg rotate, tint)" begin
        # 4x4 atlas: quadrants are Red (TL), Green (TR), Blue (BL), Yellow (BR)
        tex = Texture2D(4, 4)
        for y in 1:4, x in 1:4
            col = if x <= 2 && y <= 2
                rgba(255, 0, 0)
            elseif x >= 3 && y <= 2
                rgba(0, 255, 0)
            elseif x <= 2 && y >= 3
                rgba(0, 0, 255)
            else
                rgba(255, 255, 0)
            end
            texture_set_pixel!(tex, x, y, col)
        end

        fb1 = Framebuffer(64, 64)
        fb2 = Framebuffer(64, 64)
        list = DrawList(64)
        atlas = empty_sdf_atlas()
        work = TileWork(fb2; ntiles = 4)

        clear!(fb1, rgba(0, 0, 0))
        clear!(fb2, rgba(0, 0, 0))

        # 1. Top-right quadrant (Green) at (4, 4, 8, 8)
        draw!(list, Rect(4.0f0, 4.0f0, 8.0f0, 8.0f0), tex, 0.5f0, 0.0f0, 1.0f0, 0.5f0)
        # 2. Horizontal flip of top half (Green on left, Red on right) at (20, 4, 8, 8)
        draw!(list, Rect(20.0f0, 4.0f0, 8.0f0, 8.0f0), tex, 1.0f0, 0.0f0, 0.0f0, 0.5f0)
        # 3. 90-degree clockwise rotation of full texture at (40, 20, 8, 8)
        draw!(list, Rect(40.0f0, 20.0f0, 8.0f0, 8.0f0), tex, 0.0f0, 0.0f0, 1.0f0, 1.0f0;
              angle = Float32(pi / 2))

        execute!(fb1, list, atlas)
        execute_tiled!(fb2, list, atlas, work)

        @test fb1.pixels == fb2.pixels
        px(x, y) = fb1.pixels[y * Int(fb1.width) + x + 1]
        @test px(8, 8) == rgba(0, 255, 0).argb
        @test px(21, 8) == rgba(0, 255, 0).argb
        @test px(26, 8) == rgba(255, 0, 0).argb

        # Rotated hit_test
        sq = SpriteQuad(40.0f0, 20.0f0, 20.0f0, 4.0f0, UInt16(1), 0.0f0, 0.0f0, 1.0f0, 1.0f0, Float32(pi / 2))
        @test hit_test(sq, Vec2(50.0f0, 22.0f0))
        @test hit_test(sq, Vec2(50.0f0, 30.0f0))
        @test !hit_test(sq, Vec2(42.0f0, 22.0f0))
    end

    @testset "SpriteQuad zero dynamic dispatch & 0 B allocations" begin
        tex = Texture2D(16, 16)
        texture_set_pixel!(tex, 1, 1, rgba(255, 255, 255))
        fb = Framebuffer(64, 64)
        list = DrawList(128)
        atlas = empty_sdf_atlas()
        mesh = MeshBuffer(256, 512, 16)
        slot = push_texture!(list, tex)
        sq = SpriteQuad(4.0f0, 4.0f0, 16.0f0, 16.0f0, slot, 0.0f0, 0.0f0, 0.5f0, 0.5f0, 0.25f0)
        fill = Fill(rgba(255, 255, 255))

        draw!(list, sq, fill)
        execute!(fb, list, atlas)
        tessellate!(mesh, list, atlas, Int32(64), Int32(64))

        @test (@allocated draw!(list, sq, fill)) == 0
        @test (@allocated execute!(fb, list, atlas)) == 0
        @test (@allocated tessellate!(mesh, list, atlas, Int32(64), Int32(64))) == 0
        assert_zero_dynamic_dispatch(draw!, (DrawList, SpriteQuad, Fill))
        assert_zero_dynamic_dispatch(tessellate!, (MeshBuffer, DrawList, SDFFontAtlas, Int32, Int32))
    end

    @testset "WAV parser & headless AudioEngine 0 B/frame" begin
        @test isempty(parse_wav_pcm16(UInt8[1, 2, 3]))
        @test !sdl_key_down(Int32(-1))
        @test !sdl_key_down(Int32(999))

        # Construct valid 44-byte header + 4 PCM16 samples
        wav = IOBuffer()
        write(wav, b"RIFF", UInt32(36 + 8), b"WAVE")
        write(wav, b"fmt ", UInt32(16), UInt16(1), UInt16(1), UInt32(44100), UInt32(88200), UInt16(2), UInt16(16))
        write(wav, b"data", UInt32(8), Int16(1000), Int16(-1000), Int16(2000), Int16(-2000))
        pcm = parse_wav_pcm16(take!(wav))
        @test pcm == Int16[1000, -1000, 2000, -2000]

        eng = audio_init!(headless = true)
        @test eng.dev_id == UInt32(0)
        push!(eng.clips, fill(Int16(10000), 1024))
        cid = Int32(1)
        audio_play!(eng, cid; gain = 0.5f0)
        audio_update!(eng, 0.016f0)
        @test eng.mix_buf[1] > Int16(0)

        @test (@allocated audio_play!(eng, cid; gain = 0.5f0)) == 0
        @test (@allocated audio_update!(eng, 0.016f0)) == 0

        # Trim-safe audio_load_wav! file load, cap, non-regular/FIFO non-blocking rejection & FD hygiene
        @test audio_load_wav!(eng, "") == Int32(0)
        @test audio_load_wav!(eng, "bad\0path.wav") == Int32(0)
        @test audio_load_wav!(eng, joinpath(tempdir(), "nonexistent_strata_audio.wav")) == Int32(0)

        tmp_audio_dir = mktempdir()
        try
            wav_path = joinpath(tmp_audio_dir, "valid.wav")
            wav2 = IOBuffer()
            write(wav2, b"RIFF", UInt32(36 + 8), b"WAVE")
            write(wav2, b"fmt ", UInt32(16), UInt16(1), UInt16(1), UInt32(44100), UInt32(88200), UInt16(2), UInt16(16))
            write(wav2, b"data", UInt32(8), Int16(500), Int16(-500), Int16(1200), Int16(-1200))
            write(wav_path, take!(wav2))
            cid2 = audio_load_wav!(eng, wav_path)
            @test cid2 == Int32(2)
            @test length(eng.clips[2]) == 4
            audio_play!(eng, cid2; gain = 0.75f0)
            audio_update!(eng, 0.016f0)

            # Empty file & directory return 0 without throwing
            empty_wav = joinpath(tmp_audio_dir, "empty.wav")
            write(empty_wav, UInt8[])
            @test audio_load_wav!(eng, empty_wav) == Int32(0)
            @test audio_load_wav!(eng, tmp_audio_dir) == Int32(0)

            # Exact 64 MiB cap boundary: 67_108_864 B loads, 67_108_865 B returns 0
            cap_bytes = 67_108_864
            data_bytes_ok = UInt32(cap_bytes - 44)
            cap_ok_wav = joinpath(tmp_audio_dir, "cap_ok.wav")
            open(cap_ok_wav, "w") do io
                write(io, b"RIFF", UInt32(cap_bytes - 8), b"WAVE")
                write(io, b"fmt ", UInt32(16), UInt16(1), UInt16(1), UInt32(44100), UInt32(88200), UInt16(2), UInt16(16))
                write(io, b"data", data_bytes_ok)
                truncate(io, cap_bytes)
            end
            cid_cap = audio_load_wav!(eng, cap_ok_wav)
            @test cid_cap > Int32(0)
            @test length(eng.clips[Int(cid_cap)]) == (cap_bytes - 44) ÷ 2
            empty!(eng.clips[Int(cid_cap)]) # release 64 MiB sample vector promptly

            cap_over_wav = joinpath(tmp_audio_dir, "cap_over.wav")
            open(cap_over_wav, "w") do io
                write(io, b"RIFF", UInt32(cap_bytes - 7), b"WAVE")
                write(io, b"fmt ", UInt32(16), UInt16(1), UInt16(1), UInt32(44100), UInt32(88200), UInt16(2), UInt16(16))
                write(io, b"data", UInt32(cap_bytes + 1 - 44))
                truncate(io, cap_bytes + 1)
            end
            @test audio_load_wav!(eng, cap_over_wav) == Int32(0)

            if !Sys.iswindows()
                # Non-regular / unreadable paths return 0 with no exception
                @test audio_load_wav!(eng, "/dev/zero") == Int32(0)

                loop_a = joinpath(tmp_audio_dir, "loop_a.wav")
                loop_b = joinpath(tmp_audio_dir, "loop_b.wav")
                symlink(loop_b, loop_a)
                symlink(loop_a, loop_b)
                @test audio_load_wav!(eng, loop_a) == Int32(0)

                long_name = joinpath(tmp_audio_dir, repeat("a", 300) * ".wav")
                @test audio_load_wav!(eng, long_name) == Int32(0)

                if ccall(:geteuid, UInt32, ()) != UInt32(0)
                    unreadable = joinpath(tmp_audio_dir, "chmod000.wav")
                    cp(wav_path, unreadable)
                    chmod(unreadable, 0o000)
                    try
                        @test audio_load_wav!(eng, unreadable) == Int32(0)
                    finally
                        chmod(unreadable, 0o644)
                    end
                end

                # POSIX FIFO & symlink-to-FIFO non-blocking rejection with 5 s timeout guard
                fifo_path = joinpath(tmp_audio_dir, "no_writer.wav")
                run(`mkfifo $fifo_path`)
                fifo_link = joinpath(tmp_audio_dir, "link_fifo.wav")
                symlink(fifo_path, fifo_link)

                proj = Base.active_project()
                fifo_script = """
                using Strata
                eng = audio_init!(; headless = true)
                audio_load_wav!(eng, ARGS[1]) > Int32(0) || exit(2)
                println(stdout, "READY")
                flush(stdout)
                r1 = audio_load_wav!(eng, ARGS[2])
                r2 = audio_load_wav!(eng, ARGS[3])
                audio_shutdown!(eng)
                exit((r1 == Int32(0) && r2 == Int32(0)) ? 0 : 3)
                """
                cmd = `$(Base.julia_cmd()) --startup-file=no --project=$proj -e $fifo_script -- $wav_path $fifo_path $fifo_link`
                out_pipe = Pipe()
                proc = run(pipeline(cmd; stdout = out_pipe, stderr = devnull); wait = false)
                close(out_pipe.in)

                ready = false
                t_start = time()
                ready_task = @async begin
                    while !eof(out_pipe)
                        if readline(out_pipe) == "READY"
                            ready = true
                            break
                        end
                    end
                end
                while !istaskdone(ready_task) && (time() - t_start) < 30.0
                    sleep(0.02)
                end
                @test ready

                t_fifo = time()
                while process_running(proc) && (time() - t_fifo) < 5.0
                    sleep(0.02)
                end
                timed_out = process_running(proc)
                if timed_out
                    kill(proc, Base.SIGKILL)
                    wait(proc)
                end
                close(out_pipe)
                @test !timed_out
                @test timed_out ? false : success(proc)
            end

            if Sys.islinux() && isdir("/proc/self/fd")
                fds_before = length(readdir("/proc/self/fd"))
                eng_fd = audio_init!(; headless = true)
                for _ in 1:200
                    @test audio_load_wav!(eng_fd, wav_path) > Int32(0)
                end
                audio_shutdown!(eng_fd)
                fds_after = length(readdir("/proc/self/fd"))
                @test (fds_after - fds_before) <= 4
            end
        finally
            rm(tmp_audio_dir; recursive = true, force = true)
        end

        audio_shutdown!(eng)
    end

    @testset "parse_wav_pcm16 validation, odd chunks & stereo downmix" begin
        function _le_u16!(buf::Vector{UInt8}, v::UInt16)
            push!(buf, UInt8(v & 0xff), UInt8((v >> 8) & 0xff))
        end
        function _le_u32!(buf::Vector{UInt8}, v::UInt32)
            push!(buf, UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff))
        end
        function _make_wav(chunks::Vector{Tuple{String, Vector{UInt8}}};
                           riff::String = "RIFF", wave::String = "WAVE")::Vector{UInt8}
            body = UInt8[]
            append!(body, codeunits(wave))
            for (cid, payload) in chunks
                append!(body, codeunits(cid))
                _le_u32!(body, UInt32(length(payload)))
                append!(body, payload)
                (length(payload) & 1) == 1 && push!(body, 0x00)
            end
            out = UInt8[]
            append!(out, codeunits(riff))
            _le_u32!(out, UInt32(length(body)))
            append!(out, body)
            return out
        end
        function _fmt_chunk(fmt_tag::UInt16, ch::UInt16, bps::UInt16)::Vector{UInt8}
            p = UInt8[]
            _le_u16!(p, fmt_tag); _le_u16!(p, ch)
            _le_u32!(p, UInt32(44100)); _le_u32!(p, UInt32(44100 * Int(ch) * (Int(bps) ÷ 8)))
            _le_u16!(p, UInt16(Int(ch) * (Int(bps) ÷ 8))); _le_u16!(p, bps)
            return p
        end
        function _pcm_bytes(vals::Vector{Int16})::Vector{UInt8}
            p = UInt8[]
            for s in vals
                _le_u16!(p, reinterpret(UInt16, s))
            end
            return p
        end

        @test isempty(parse_wav_pcm16(zeros(UInt8, 43)))
        @test isempty(parse_wav_pcm16(_make_wav([("fmt ", _fmt_chunk(0x0001, 0x0001, 0x0010)), ("data", _pcm_bytes(Int16[1]))]; riff = "NOPE")))
        @test isempty(parse_wav_pcm16(_make_wav([("fmt ", _fmt_chunk(0x0001, 0x0001, 0x0010)), ("data", _pcm_bytes(Int16[1]))]; wave = "NOPE")))
        @test isempty(parse_wav_pcm16(_make_wav([("fmt ", _fmt_chunk(0x0003, 0x0001, 0x0010)), ("data", _pcm_bytes(Int16[1]))])))
        @test isempty(parse_wav_pcm16(_make_wav([("fmt ", _fmt_chunk(0x0001, 0x0001, 0x0008)), ("data", zeros(UInt8, 4))])))
        @test isempty(parse_wav_pcm16(_make_wav([("fmt ", _fmt_chunk(0x0001, 0x0003, 0x0010)), ("data", zeros(UInt8, 12))])))
        @test isempty(parse_wav_pcm16(_make_wav([("fmt ", _fmt_chunk(0x0001, 0x0000, 0x0010)), ("data", zeros(UInt8, 8))])))
        @test isempty(parse_wav_pcm16(_make_wav([("data", _pcm_bytes(Int16[1, 2])), ("fmt ", _fmt_chunk(0x0001, 0x0001, 0x0010))])))
        @test isempty(parse_wav_pcm16(_make_wav([("fmt ", _fmt_chunk(0x0001, 0x0001, 0x0010)), ("data", UInt8[])])))
        @test isempty(parse_wav_pcm16(_make_wav([("fmt ", _fmt_chunk(0x0001, 0x0001, 0x0010)), ("JUNK", UInt8[1, 2, 3, 4])])))

        # Single-byte magic corruptions for all 4 headers ("RIFF", "WAVE", "fmt ", "data")
        wav_base = _make_wav([("fmt ", _fmt_chunk(0x0001, 0x0001, 0x0010)), ("data", _pcm_bytes(Int16[1000, -2000]))])
        @test parse_wav_pcm16(wav_base) == Int16[1000, -2000]
        for idx in (1, 2, 3, 4, 9, 10, 11, 12, 13, 14, 15, 16, 37, 38, 39, 40)
            bad = copy(wav_base)
            bad[idx] = bad[idx] ⊻ 0x01
            @test isempty(parse_wav_pcm16(bad))
        end

        # 15-byte "fmt " padded to 64 B by _make_wav (parses "fmt ", exits while pos + 7 <= n with no "data")
        # and 36 B + 7 trailing bytes = 43 B (hits early n < 44 guard before the chunk loop)
        wav_trunc_fmt = _make_wav([("JUNK", zeros(UInt8, 20)), ("fmt ", _fmt_chunk(0x0001, 0x0001, 0x0010)[1:15])])
        @test isempty(parse_wav_pcm16(wav_trunc_fmt))
        wav_trail7 = vcat(_make_wav([("fmt ", _fmt_chunk(0x0001, 0x0001, 0x0010))]), UInt8[0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07])
        @test isempty(parse_wav_pcm16(wav_trail7))

        # avail = min(sz, n - body + 1): clamped by remaining bytes when sz > remaining
        wav_hdr = _make_wav([("fmt ", _fmt_chunk(0x0001, 0x0001, 0x0010))])
        trunc_data = copy(wav_hdr)
        append!(trunc_data, codeunits("data"))
        _le_u32!(trunc_data, UInt32(100))
        append!(trunc_data, _pcm_bytes(Int16[111, -222]))
        @test parse_wav_pcm16(trunc_data) == Int16[111, -222]

        # avail = min(sz, n - body + 1): clamped by declared sz when extra trailing bytes follow
        over_data = copy(wav_hdr)
        append!(over_data, codeunits("data"))
        _le_u32!(over_data, UInt32(4))
        append!(over_data, _pcm_bytes(Int16[111, -222, 333, 444]))
        @test parse_wav_pcm16(over_data) == Int16[111, -222]

        # Odd-sized unknown chunk + mono decode
        mono_in = Int16[1000, -2000, 32767]
        wav_mono = _make_wav([("JUNK", UInt8[0xaa, 0xbb, 0xcc]), ("fmt ", _fmt_chunk(0x0001, 0x0001, 0x0010)), ("data", _pcm_bytes(mono_in))])
        @test parse_wav_pcm16(wav_mono) == mono_in

        # Stereo 16-bit PCM downmix: non-extreme pairs (kills Int16(l+r) by value and ÷ 2 via (-1, 0) => -1)
        stereo_in = Int16[1000, 3000, -1000, 3000, -1, 0, 1, 0]
        wav_stereo = _make_wav([("fmt ", _fmt_chunk(0x0001, 0x0002, 0x0010)), ("data", _pcm_bytes(stereo_in))])
        @test parse_wav_pcm16(wav_stereo) == Int16[2000, 1000, -1, 0]

        # Extreme stereo pairs in their own parse call (verifies no Int16 overflow on ±30000)
        stereo_ext = Int16[-30000, -30000, 30000, 30000]
        wav_ext = _make_wav([("fmt ", _fmt_chunk(0x0001, 0x0002, 0x0010)), ("data", _pcm_bytes(stereo_ext))])
        @test parse_wav_pcm16(wav_ext) == Int16[-30000, 30000]
    end
end

@testset "Bounded vector paths" begin
    @test_throws ArgumentError VectorPath(1)
    path = VectorPath(5)
    list = DrawList(16)
    a,b,c,d = Vec2(0,0), Vec2(8,0), Vec2(8,8), Vec2(0,8)
    fill, stroke = Fill(rgba(20,40,60)), Stroke(rgba(50,90,120))
    @test !line_to!(path,b) && !close_path!(path)
    @test !move_to!(path,Vec2(Inf,0))
    @test move_to!(path,a)
    @test !quadratic_to!(path,b,c,0)
    @test !cubic_to!(path,b,c,d,5)
    @test !quadratic_to!(path,Vec2(NaN,0),b,3)
    @test path.count == 1
    @test quadratic_to!(path,b,c,2)
    @test path.points[2] == Vec2(6,2)
    @test path.points[3] == c
    @test !draw_path!(list,path,fill)
    @test draw_path!(list,path,stroke) && list.count == 2
    @test move_to!(path,a) && cubic_to!(path,b,c,d,4)
    @test path.points[3] == Vec2(6,4)
    @test path.points[5] == d && !line_to!(path,a)
    @test close_path!(path) && !line_to!(path,a)
    @test !draw_path!(DrawList(4),path,stroke)
    @test draw_path!(list,path,stroke) && list.count == 7
    @test list.commands[7].p3 == 0f0
    reset!(list)
    for contour in ((a,b,c,d,a), (a,d,c,b,a))
        move_to!(path,contour[1])
        for i in 2:5
            @test line_to!(path,contour[i])
        end
        @test close_path!(path) && path.count == 4
        @test draw_path!(list,path,fill)
    end
    @test list.count == 4
    @test (@allocated draw_path!(list,path,fill)) == 0
    @test (@allocated draw_path!(list,path,stroke)) == 0
    for points in ((a,c,b,d), (a,b,Vec2(2,2),d), (a,a,b,c))
        move_to!(path,a)
        for i in 2:4
            line_to!(path,points[i])
        end
        close_path!(path)
        @test !draw_path!(list,path,fill)
        @test list.count == 10
    end
    move_to!(path,a)
    @test (@allocated cubic_to!(path,b,c,d,4)) == 0
    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(draw_path!, (DrawList,VectorPath,Fill))
        assert_zero_dynamic_dispatch(draw_path!, (DrawList,VectorPath,Stroke))
        assert_zero_dynamic_dispatch(cubic_to!, (VectorPath,Vec2,Vec2,Vec2,Int))
    end
end
