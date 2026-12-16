using Test
using Strata

# Pkg.test sets JULIA_LOAD_PATH to the test env and drops stdlib. The stock
# worker imports LinearAlgebra, which stays out of the root project.
_shm_test_stdlib_env(body::Function) = withenv("JULIA_LOAD_PATH" => nothing) do
    return body()
end

@testset "M9-S1..S3: Zero-Copy Shared-Memory Worker Bridge (ShmBridge)" begin
    @testset "M9-S1: Pure-Core ShmSpec, ShmLayout & ShmCommand" begin
        @test isbitstype(ShmCommand)
        @test sizeof(ShmCommand) == 64
        @test isbitstype(ShmSpec)
        @test isbitstype(ShmSlotMeta)
        @test isbitstype(ShmLayout)

        spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 64, tex_w = 32, tex_h = 32, log_cap_bytes = 500, cmd_ring_cap = 12)
        @test spec.log_cap_bytes == Int32(512)
        @test spec.cmd_ring_cap == Int32(16)
        lay = compute_shm_layout(spec)
        @test lay.cmd_ring_offset >= Strata.SHM_HEADER_BYTES
        @test lay.log_ring_offset >= lay.cmd_ring_offset + lay.cmd_ring_bytes
        @test lay.slot_offsets[1] >= lay.log_ring_offset + lay.log_ring_bytes
        @test lay.slot_offsets[2] == lay.slot_offsets[1] + lay.slot_stride
        @test lay.slot_offsets[3] == lay.slot_offsets[2] + lay.slot_stride
        @test lay.total_bytes >= lay.slot_offsets[3] + lay.slot_stride

        @test shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(lay.total_bytes), spec)
        @test !shm_validate_header(UInt64(0x1234), UInt64(SHM_VERSION), UInt64(lay.total_bytes), spec)
        @test !shm_validate_header(SHM_MAGIC, UInt64(99), UInt64(lay.total_bytes), spec)
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(64), spec)
        bad_neg_series = ShmSpec(Int32(8), Int32(-1), Int32(64), Int32(32), Int32(32), Int32(512), Int32(16), Int32(0))
        bad_cmd_pow2   = ShmSpec(Int32(8), Int32(2),  Int32(64), Int32(32), Int32(32), Int32(512), Int32(12), Int32(0))
        bad_log_pow2   = ShmSpec(Int32(8), Int32(2),  Int32(64), Int32(32), Int32(32), Int32(300), Int32(16), Int32(0))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(1_000_000), bad_neg_series)
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(1_000_000), bad_cmd_pow2)
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(1_000_000), bad_log_pow2)

        # Upper-bound & checked-arithmetic validation (no InexactError on typemax)
        bad_typemax_tex = ShmSpec(Int32(8), Int32(2), Int32(64), typemax(Int32), typemax(Int32), Int32(512), Int32(16), Int32(0))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), typemax(UInt64), bad_typemax_tex)
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), typemax(UInt64),
                                   ShmSpec(Strata.SHM_MAX_SCALARS + Int32(1), Int32(2), Int32(64), Int32(32), Int32(32), Int32(512), Int32(16), Int32(0)))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), typemax(UInt64),
                                   ShmSpec(Int32(8), Strata.SHM_MAX_SERIES + Int32(1), Int32(64), Int32(32), Int32(32), Int32(512), Int32(16), Int32(0)))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), typemax(UInt64),
                                   ShmSpec(Int32(8), Int32(2), Strata.SHM_MAX_SERIES_LEN + Int32(1), Int32(32), Int32(32), Int32(512), Int32(16), Int32(0)))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), typemax(UInt64),
                                   ShmSpec(Int32(8), Int32(2), Int32(64), Strata.SHM_MAX_TEX_DIM + Int32(1), Int32(32), Int32(512), Int32(16), Int32(0)))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), typemax(UInt64),
                                   ShmSpec(Int32(8), Int32(2), Int32(64), Int32(32), Strata.SHM_MAX_TEX_DIM + Int32(1), Int32(512), Int32(16), Int32(0)))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), typemax(UInt64),
                                   ShmSpec(Int32(8), Int32(2), Int32(64), Int32(32), Int32(32), Strata.SHM_MAX_LOG_CAP_BYTES * Int32(2), Int32(16), Int32(0)))
        @test !shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), typemax(UInt64),
                                   ShmSpec(Int32(8), Int32(2), Int32(64), Int32(32), Int32(32), Int32(512), Strata.SHM_MAX_CMD_RING_CAP * Int32(2), Int32(0)))
        max_spec = ShmSpec(Strata.SHM_MAX_SCALARS, Strata.SHM_MAX_SERIES, Strata.SHM_MAX_SERIES_LEN,
                           Strata.SHM_MAX_TEX_DIM, Strata.SHM_MAX_TEX_DIM, Strata.SHM_MAX_LOG_CAP_BYTES, Strata.SHM_MAX_CMD_RING_CAP, Int32(0))
        max_lay = compute_shm_layout(max_spec)
        @test shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(max_lay.total_bytes), max_spec)

        @test Strata._shm_checked_align64(Int64(-1)) == (false, Int64(0))
        @test Strata._shm_checked_align64(typemax(Int64)) == (false, Int64(0))
        @test Strata._shm_checked_mul_add_align64(Int64(0), typemax(Int64), Int64(2)) == (false, Int64(0))
        @test Strata._shm_checked_mul_add_align64(typemax(Int64), Int64(1), Int64(1)) == (false, Int64(0))
        @test Strata._shm_checked_slot_stride(bad_typemax_tex)[1] == false
        @test Strata._shm_checked_total_bytes(bad_typemax_tex)[1] == false

        @test !shm_is_alive(UInt64(0), UInt64(1000), UInt64(500))
        @test shm_is_alive(UInt64(900), UInt64(1000), UInt64(500))
        @test !shm_is_alive(UInt64(400), UInt64(1000), UInt64(500))
    end

    @testset "M9-S2: In-Memory Triple-Buffer Slabs, CmdRing & LogRing (0 B/frame)" begin
        spec = ShmSpec(; n_scalars = 6, n_series = 2, series_len = 32, tex_w = 16, tex_h = 16, log_cap_bytes = 256, cmd_ring_cap = 8)
        host, worker = shm_create_inmemory(spec; series_labels = ["Wave 1", "Wave 2"])

        @test shm_worker_status(host) == SHM_STATUS_BOOTING
        shm_worker_heartbeat!(worker, SHM_STATUS_READY)
        @test shm_worker_status(host) == SHM_STATUS_READY
        @test shm_worker_pid(host) == Int64(getpid())
        @test shm_worker_alive(host)
        shm_host_heartbeat!(host)

        # Publish 2 frames from worker -> acquire on host
        @test !shm_acquire!(host)
        for frame in 1:3
            sc = shm_writer_scalars(worker)
            xs = shm_writer_xs(worker)
            y1 = shm_writer_ys(worker, 1)
            y2 = shm_writer_ys(worker, 2)
            tex = shm_writer_texture(worker)
            sc[1] = Float64(frame) * 1.5
            xs[1] = -1.0; xs[end] = 1.0
            y1[1] = Float64(frame) * 0.25
            y2[1] = Float64(frame) * -0.5
            tex.pixels[1] = rgba(UInt8(frame * 40), 0x80, 0xff).argb
            shm_writer_set_meta!(worker, Float64(frame) * 0.1, Int64(frame), Int32(32), Int32(1))
            shm_publish!(worker)
        end
        @test shm_acquire!(host)
        m = shm_reader_meta(host)
        @test m.step_count == Int64(3)
        @test m.sim_time ≈ 0.3
        @test shm_reader_scalars(host)[1] ≈ 4.5
        @test shm_reader_ys(host, 1)[1] ≈ 0.75
        @test shm_reader_ys(host, 2)[1] ≈ -1.5
        @test shm_reader_texture(host).pixels[1] == rgba(UInt8(120), 0x80, 0xff).argb
        views = shm_reader_plot_views(host)
        @test length(views) == 2 && views[1].label == "Wave 1"
        @test !shm_acquire!(host)

        # Steady-state 0 allocations on UI read, cmd send, and empty log drain
        lb = LogBuffer(64)
        @test (@allocated shm_acquire!(host)) == 0
        @test (@allocated shm_drain_logs!(host, lb)) == 0
        @test (@allocated shm_reader_meta(host)) == 0
        @test (@allocated shm_reader_plot_views(host)) == 0
        @test (@allocated shm_reader_texture(host)) == 0

        # ShmCmdRing FIFO + full-ring backpressure
        for k in 1:8
            @test shm_send_cmd!(host, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(k), arg_f64 = Float64(k)))
        end
        @test !shm_send_cmd!(host, ShmCommand(SHM_CMD_RESET))
        for k in 1:8
            ok, c = shm_poll_cmd!(worker)
            @test ok && c.kind == SHM_CMD_SET_PARAM && c.param_id == Int32(k) && c.arg_f64 == Float64(k)
        end
        @test !shm_poll_cmd!(worker)[1]
        @test (@allocated shm_send_cmd!(host, ShmCommand(SHM_CMD_RESET))) == 0
        @test (@allocated shm_poll_cmd!(worker)) == 0

        # LogRing wrap-around
        for k in 1:10
            @test shm_push_log!(worker, "Log line $k ok")
            @test shm_drain_logs!(host, lb) == Int32(1)
        end
        @test log_line_count(lb) == Int32(10)
        @test log_get_line(lb, 10) == "Log line 10 ok"

        shm_close!(worker)
        shm_close!(host)
    end

    @testset "M9-S2: Direct shm_attach Happy & Error Paths" begin
        if Sys.iswindows()
            @test Strata._shm_normalize_name("") == "Local\\strata_shm"
            @test Strata._shm_normalize_name("/foo") == "Local\\foo"
            @test Strata._shm_normalize_name("foo") == "Local\\foo"
            @test Strata._shm_normalize_name("Local\\foo") == "Local\\foo"
            @test Strata._shm_normalize_name("Global\\foo") == "Global\\foo"
        else
            @test Strata._shm_normalize_name("") == "/strata_shm"
            @test Strata._shm_normalize_name("foo") == "/foo"
            @test Strata._shm_normalize_name("/foo") == "/foo"
        end

        attach_name = "/strata_attach_$(getpid())"
        spec = ShmSpec(; n_scalars = 4, n_series = 2, series_len = 16, tex_w = 8, tex_h = 8, log_cap_bytes = 512, cmd_ring_cap = 16)
        host = shm_create(attach_name, spec)
        try
            c1 = rgba(255, 0, 0)
            c2 = rgba(0, 255, 0)
            peer = shm_attach(attach_name; series_labels = ["AttachA", "AttachB"], series_colors = [c1, c2])
            try
                @test peer.role == Strata.SHM_WORKER
                pviews = shm_reader_plot_views(peer)
                @test length(pviews) == 2
                @test pviews[1].label == "AttachA" && pviews[1].color == c1
                @test pviews[2].label == "AttachB" && pviews[2].color == c2

                shm_writer_scalars(peer)[1] = 3.5
                shm_writer_texture(peer).pixels[1] = rgba(12, 34, 56).argb
                shm_writer_set_meta!(peer, 0.75, Int64(7), Int32(16), Int32(2))
                shm_publish!(peer)

                @test shm_acquire!(host)
                @test shm_reader_meta(host).step_count == Int64(7)
                @test shm_reader_scalars(host)[1] == 3.5
                @test shm_reader_texture(host).pixels[1] == rgba(12, 34, 56).argb
            finally
                shm_close!(peer)
            end

            Strata._shm_atomic_store!(host.base_ptr, Strata.SHM_OFF_MAGIC, UInt64(0xdeadbeef))
            @test_throws ErrorException shm_attach(attach_name)
        finally
            shm_close!(host)
        end
        if !Sys.iswindows()
            @test !isfile("/dev/shm" * attach_name)
        end
        @test_throws ErrorException shm_attach("/strata_nonexistent_$(getpid())")
    end

    @testset "macOS: POSIX open flags, name length (PSHMNAMLEN) & unique names" begin
        @test Strata._SHM_O_RDWR == Cint(0x0002)
        @test Strata._SHM_O_CREAT == (Sys.isapple() ? Cint(0x0200) : Cint(0x0040))
        @test Strata._SHM_O_EXCL == (Sys.isapple() ? Cint(0x0800) : Cint(0x0080))
        @test Strata._SHM_POSIX_NAME_MAX == (Sys.isapple() ? 31 : 255)
        for tag in ("a", "trunc", "wbpidlive", "x"^(Strata._SHM_POSIX_NAME_MAX + 50))
            nm = Strata._shm_unique_name(tag)
            @test startswith(nm, "/strata_")
            @test ncodeunits(nm) <= Strata._SHM_POSIX_NAME_MAX
        end
        # UTF-8 multi-byte truncation never splits a codepoint
        nm_u2 = Strata._shm_unique_name("é"^Strata._SHM_POSIX_NAME_MAX)
        @test isvalid(nm_u2) && ncodeunits(nm_u2) <= Strata._SHM_POSIX_NAME_MAX && ncodeunits(nm_u2) >= Strata._SHM_POSIX_NAME_MAX - 1
        nm_u4 = Strata._shm_unique_name("😀"^Strata._SHM_POSIX_NAME_MAX)
        @test isvalid(nm_u4) && ncodeunits(nm_u4) <= Strata._SHM_POSIX_NAME_MAX && ncodeunits(nm_u4) >= Strata._SHM_POSIX_NAME_MAX - 3
        @test Strata._shm_unique_name("t") != Strata._shm_unique_name("t")
        ok_lim = try
            Strata._shm_check_posix_name_length("/" * "a"^(Strata._SHM_POSIX_NAME_MAX - 1)) === nothing
        catch
            false
        end
        @test ok_lim
        if !Sys.iswindows()
            err = try
                Strata._shm_check_posix_name_length("/" * "a"^Strata._SHM_POSIX_NAME_MAX)
                nothing
            catch e
                e
            end
            @test err isa ErrorException
            @test occursin("bytes", err.msg)
        end
    end

    # Julia 1.12 lowers ccall(:shm_open, ...) to QuoteNode(:shm_open);
    # Julia 1.13 lowers it to Expr(:tuple, QuoteNode(:shm_open)).
    function _shm_foreigncall_sym(fc)
        t = fc.args[1]
        t = t isa QuoteNode ? t.value : t
        if t isa Symbol
            t
        elseif t isa Expr && t.head === :tuple && !isempty(t.args)
            s = t.args[1]
            s isa QuoteNode ? s.value : (s isa Symbol ? s : nothing)
        elseif t isa Tuple && !isempty(t)
            s = t[1]
            s isa QuoteNode ? s.value : (s isa Symbol ? s : nothing)
        else
            nothing
        end
    end

    function _k_shm_open_fcs(f, types)
        ci = code_lowered(f, types)[1]
        out = Expr[]
        for ex in ci.code
            fc = if ex isa Expr && ex.head == :foreigncall
                ex
            elseif ex isa Expr && ex.head == :(=) && ex.args[2] isa Expr && ex.args[2].head == :foreigncall
                ex.args[2]
            else
                nothing
            end
            fc !== nothing && _shm_foreigncall_sym(fc) === :shm_open && push!(out, fc)
        end
        return out
    end

    @testset "PR58 killers" begin
        if !Sys.iswindows()
            @testset "shm_open is declared variadic (nreq == 2)" begin
                raw = _k_shm_open_fcs(Strata._shm_posix_open_create_raw, (String,))
                att = _k_shm_open_fcs(Strata._shm_os_open, (String, Bool, Int64, UInt32))
                @test length(raw) == 2
                @test length(att) == 1
                @test all(fc -> fc.args[4] == 2, vcat(raw, att))
            end
            @testset "name-length guard reached from create and attach" begin
                long = "/" * "a"^Strata._SHM_POSIX_NAME_MAX   # one byte over the limit
                for create in (true, false)
                    err = try
                        Strata._shm_os_open(long, create, Int64(4096), UInt32(0)); nothing
                    catch e
                        e
                    end
                    @test err isa ErrorException
                    @test err isa ErrorException && occursin("limit on this OS", err.msg)
                end
            end
            @testset "boundary: exactly at limit is accepted (Test Failed, not Error)" begin
                ok = try
                    Strata._shm_check_posix_name_length("/" * "a"^(Strata._SHM_POSIX_NAME_MAX - 1)); true
                catch
                    false
                end
                @test ok
            end
        end
        @testset "unique name: pid embedded, full-width truncation" begin
            nm = Strata._shm_unique_name("x"^(Strata._SHM_POSIX_NAME_MAX + 50))
            @test occursin("_" * string(getpid()) * "_", nm)
            @test ncodeunits(nm) == Strata._SHM_POSIX_NAME_MAX
        end
    end

    @testset "M9-S2: Truncated Mapping & Overflow Header Rejection" begin
        trunc_name = Strata._shm_unique_name("trunc")
        norm_trunc = Strata._shm_normalize_name(trunc_name)
        spec_512 = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 512, tex_h = 512, log_cap_bytes = 512, cmd_ring_cap = 16)
        lay_512 = compute_shm_layout(spec_512)
        @test lay_512.total_bytes > Int64(4096)
        @test shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(lay_512.total_bytes), spec_512)

        if Sys.iswindows()
            h_raw = ccall((:CreateFileMappingA, "kernel32.dll"), Ptr{Cvoid},
                          (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, UInt32, UInt32, Cstring),
                          Ptr{Cvoid}(-1), C_NULL, UInt32(0x04), UInt32(0), UInt32(4096), norm_trunc)
            @test h_raw != C_NULL
            p_raw = ccall((:MapViewOfFile, "kernel32.dll"), Ptr{UInt8},
                          (Ptr{Cvoid}, UInt32, UInt32, UInt32, Csize_t),
                          h_raw, UInt32(0x000f001f), UInt32(0), UInt32(0), Csize_t(4096))
            @test p_raw != C_NULL
            try
                @test Strata._shm_win_section_size(h_raw) == Int64(4096)
                @test Strata._shm_win_view_size(Ptr{Cvoid}(p_raw)) == UInt64(4096)
                unsafe_store!(Ptr{ShmSpec}(p_raw + Strata.SHM_OFF_SPEC), spec_512)
                unsafe_store!(Ptr{UInt64}(p_raw + Strata.SHM_OFF_VERSION), UInt64(SHM_VERSION))
                unsafe_store!(Ptr{UInt64}(p_raw + Strata.SHM_OFF_TOTAL_BYTES), UInt64(lay_512.total_bytes))
                Strata._shm_atomic_store!(p_raw, Strata.SHM_OFF_MAGIC, SHM_MAGIC)

                err_512 = try
                    shm_attach(trunc_name)
                    nothing
                catch e
                    e
                end
                @test err_512 isa ErrorException
                @test occursin("smaller than header layout", err_512.msg)

                bad_ov = ShmSpec(Int32(8), Int32(2), Int32(64), typemax(Int32), typemax(Int32), Int32(512), Int32(16), Int32(0))
                unsafe_store!(Ptr{ShmSpec}(p_raw + Strata.SHM_OFF_SPEC), bad_ov)
                err_ov = try
                    shm_attach(trunc_name)
                    nothing
                catch e
                    e
                end
                @test err_ov isa ErrorException
                @test !(err_ov isa InexactError)
            finally
                ccall((:UnmapViewOfFile, "kernel32.dll"), Cint, (Ptr{Cvoid},), p_raw)
                ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_raw)
            end
        else
            fd = ccall(:shm_open, Cint, (Cstring, Cint, Cuint...),
                       norm_trunc, Strata._SHM_O_CREAT | Strata._SHM_O_EXCL | Strata._SHM_O_RDWR, UInt32(0o600))
            @test fd >= Cint(0)
            p_raw = Ptr{UInt8}(0)
            try
                @test ccall(:ftruncate, Cint, (Cint, Int64), fd, Int64(4096)) == Cint(0)
                fd_sz = Strata._shm_posix_fd_size(fd)
                if Sys.isapple()
                    # macOS xnu rounds POSIX shm ftruncate up to PAGE_SIZE (16 KiB on Apple Silicon)
                    pg = Int64(ccall(:getpagesize, Cint, ()))
                    @test pg > Int64(0)
                    @test fd_sz >= Int64(4096)
                    @test fd_sz % pg == Int64(0)
                    @test fd_sz < lay_512.total_bytes
                else
                    @test fd_sz == Int64(4096)
                end
                p_raw = Ptr{UInt8}(ccall(:mmap, Ptr{Cvoid}, (Ptr{Cvoid}, Csize_t, Cint, Cint, Cint, Int64),
                                         C_NULL, Csize_t(4096), Strata._SHM_PROT_RW, Strata._SHM_MAP_SHARED, fd, Int64(0)))
                @test Ptr{Cvoid}(p_raw) != Strata._SHM_MAP_FAILED && p_raw != C_NULL
                unsafe_store!(Ptr{ShmSpec}(p_raw + Strata.SHM_OFF_SPEC), spec_512)
                unsafe_store!(Ptr{UInt64}(p_raw + Strata.SHM_OFF_VERSION), UInt64(SHM_VERSION))
                unsafe_store!(Ptr{UInt64}(p_raw + Strata.SHM_OFF_TOTAL_BYTES), UInt64(lay_512.total_bytes))
                Strata._shm_atomic_store!(p_raw, Strata.SHM_OFF_MAGIC, SHM_MAGIC)

                err_512 = try
                    shm_attach(trunc_name)
                    nothing
                catch e
                    e
                end
                @test err_512 isa ErrorException
                @test occursin("smaller than header layout", err_512.msg)

                bad_ov = ShmSpec(Int32(8), Int32(2), Int32(64), typemax(Int32), typemax(Int32), Int32(512), Int32(16), Int32(0))
                unsafe_store!(Ptr{ShmSpec}(p_raw + Strata.SHM_OFF_SPEC), bad_ov)
                err_ov = try
                    shm_attach(trunc_name)
                    nothing
                catch e
                    e
                end
                @test err_ov isa ErrorException
                @test !(err_ov isa InexactError)
            finally
                p_raw != C_NULL && Ptr{Cvoid}(p_raw) != Strata._SHM_MAP_FAILED &&
                    ccall(:munmap, Cint, (Ptr{Cvoid}, Csize_t), Ptr{Cvoid}(p_raw), Csize_t(4096))
                fd >= Cint(0) && ccall(:close, Cint, (Cint,), fd)
                ccall(:shm_unlink, Cint, (Cstring,), norm_trunc)
            end
        end

        @testset "M9-S2: Owner/Mode Predicate & Attach Static Verification" begin
            @test Strata._shm_owner_ok(UInt32(1000), UInt32(0o100600), UInt32(1000))
            @test Strata._shm_owner_ok(UInt32(0), UInt32(0o600), UInt32(0))
            @test !Strata._shm_owner_ok(UInt32(1001), UInt32(0o100600), UInt32(1000))
            @test !Strata._shm_owner_ok(UInt32(0), UInt32(0o100600), UInt32(1000))
            @test !Strata._shm_owner_ok(UInt32(1000), UInt32(0o100640), UInt32(1000))
            @test !Strata._shm_owner_ok(UInt32(1000), UInt32(0o100620), UInt32(1000))
            @test !Strata._shm_owner_ok(UInt32(1000), UInt32(0o100610), UInt32(1000))
            @test !Strata._shm_owner_ok(UInt32(1000), UInt32(0o100604), UInt32(1000))
            @test !Strata._shm_owner_ok(UInt32(1000), UInt32(0o100602), UInt32(1000))
            @test !Strata._shm_owner_ok(UInt32(1000), UInt32(0o100601), UInt32(1000))
            @test !Strata._shm_owner_ok(UInt32(1000), UInt32(0o100666), UInt32(1000))

            ci_v = code_lowered(Strata._shm_posix_verify_fd!, (Cint, Int64, Ptr{UInt8}, UInt32))[1]
            ir_verify = string(ci_v)
            @test occursin("_shm_posix_fstat", ir_verify)
            @test occursin("_shm_owner_ok", ir_verify)
            resolve_slot = function (code, x)
                cur = x
                for _ in 1:4
                    cur isa Core.SSAValue || break
                    cur = code[cur.id]
                end
                return cur
            end
            owner_calls = Any[]
            for ex in ci_v.code
                ex isa Expr && ex.head == :call && length(ex.args) == 4 || continue
                fn = resolve_slot(ci_v.code, ex.args[1])
                fn == GlobalRef(Strata, :_shm_owner_ok) && push!(owner_calls, ex)
            end
            @test length(owner_calls) == 1
            s1 = resolve_slot(ci_v.code, owner_calls[1].args[2])
            s3 = resolve_slot(ci_v.code, owner_calls[1].args[4])
            @test s1 isa Core.SlotNumber && s3 isa Core.SlotNumber
            @test s1 != s3
            @test s3 == Core.SlotNumber(5)

            ir_verify_default = string(code_lowered(Strata._shm_posix_verify_fd!, (Cint, Int64, Ptr{UInt8}))[1])
            @test occursin("_shm_current_euid", ir_verify_default)
            @test occursin("geteuid", string(code_lowered(Strata._shm_current_euid, ())[1]))

            @test Strata._SHM_CREATE_MODE == UInt32(0o600)
            ci_raw = code_lowered(Strata._shm_posix_open_create_raw, (String,))[1]
            shm_open_modes = Any[]
            for ex in ci_raw.code
                fc = if ex isa Expr && ex.head == :foreigncall
                    ex
                elseif ex isa Expr && ex.head == :(=) && ex.args[2] isa Expr && ex.args[2].head == :foreigncall
                    ex.args[2]
                else
                    nothing
                end
                if fc !== nothing && _shm_foreigncall_sym(fc) === :shm_open
                    m_unsafe = resolve_slot(ci_raw.code, fc.args[8])
                    m_cconv = (m_unsafe isa Expr && m_unsafe.head == :call) ? resolve_slot(ci_raw.code, m_unsafe.args[3]) : nothing
                    m_val = (m_cconv isa Expr && m_cconv.head == :call) ? resolve_slot(ci_raw.code, m_cconv.args[3]) : nothing
                    push!(shm_open_modes, m_val)
                end
            end
            @test length(shm_open_modes) == 2
            @test all(m -> m == GlobalRef(Strata, :_SHM_CREATE_MODE), shm_open_modes)
            ir_create = string(code_lowered(Strata._shm_posix_open_create, (String,))[1])
            @test occursin("_shm_posix_open_create_raw", ir_create)
            @test occursin(":fchmod", ir_create)
            @test occursin("_shm_posix_fstat", ir_create)
            @test occursin("_shm_owner_ok", ir_create)

            src_txt = read(joinpath(@__DIR__, "..", "src", "shm_bridge.jl"), String)
            idx_attach_fn = findfirst("function shm_attach(", src_txt)
            @test idx_attach_fn !== nothing
            attach_slice = src_txt[first(idx_attach_fn):end]
            idx_v_attach = findfirst("_shm_posix_verify_fd!(fd, lay.total_bytes", attach_slice)
            idx_m_attach = findfirst("ccall(:mmap", attach_slice)
            @test idx_v_attach !== nothing
            @test idx_m_attach !== nothing
            @test first(idx_v_attach) < first(idx_m_attach)

            ir_open = string(code_lowered(Strata._shm_os_open, (String, Bool, Int64, UInt32))[1])
            idx_v_open = findfirst("_shm_posix_verify_fd!", ir_open)
            idx_m_open = findfirst(":mmap", ir_open)
            @test idx_v_open !== nothing
            @test idx_m_open !== nothing
            @test first(idx_v_open) < first(idx_m_open)
        end

        if Sys.isunix()
            @testset "POSIX Mode 0600, O_EXCL Canary/Inode, fchmod Umask & Permission Enforcement" begin
                spec_p = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 8, tex_w = 4, tex_h = 4, log_cap_bytes = 256, cmd_ring_cap = 8)
                lay_p = compute_shm_layout(spec_p)

                # 1. Created object is mode 0600 even under permissive umask(000) or restrictive umask(200) in a child process
                jcmd = Base.julia_cmd()
                jexe = jcmd.exec[1]
                jflags = String[]
                for a in jcmd.exec[2:end]
                    (startswith(a, "--startup-file") || startswith(a, "--project")) && continue
                    push!(jflags, a)
                end
                root_dir = normpath(joinpath(@__DIR__, ".."))
                umask_script = """
                using Strata
                spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 8, tex_w = 4, tex_h = 4, log_cap_bytes = 256, cmd_ring_cap = 8)
                for um in (UInt32(0o000), UInt32(0o200))
                    nm = "/strata_umask_\$(getpid())_\$(um)"
                    old_u = ccall(:umask, UInt32, (UInt32,), um)
                    h = try
                        shm_create(nm, spec)
                    finally
                        ccall(:umask, UInt32, (UInt32,), old_u)
                    end
                    try
                        ok_s, uid_s, mode_s, sz_s = Strata._shm_posix_fstat(h.fd)
                        @assert ok_s
                        @assert uid_s == ccall(:geteuid, UInt32, ())
                        # Linux enforces 0600 via fchmod; xnu (bsd/kern/posix_shm.c) does not
                        # apply the process umask to shm_open, so the stored mode is 0600 under
                        # both umasks on Apple as well.
                        @assert (mode_s & UInt32(0o077)) == UInt32(0) "Group/other bits set under umask=\$(string(um, base=8)): \$(string(mode_s & 0o777, base=8))"
                        @assert (mode_s & UInt32(0o777)) == UInt32(0o600) "Expected 0600 under umask=\$(string(um, base=8)), got \$(string(mode_s & 0o777, base=8))"
                        @assert sz_s >= Strata.compute_shm_layout(spec).total_bytes
                        peer = shm_attach(nm)
                        shm_close!(peer)
                    finally
                        shm_close!(h)
                    end
                end
                # Raw create path (no fchmod) under umask(0) creates mode 0600 on both initial shm_open and EEXIST retry
                raw_nm = "/strata_raw_umask_\$(getpid())"
                old_u = ccall(:umask, UInt32, (UInt32,), UInt32(0o000))
                try
                    fd_r1 = Strata._shm_posix_open_create_raw(raw_nm)
                    try
                        ok1, _, mode1, _ = Strata._shm_posix_fstat(fd_r1)
                        @assert ok1
                        @assert (mode1 & UInt32(0o777)) == UInt32(0o600)
                    finally
                        ccall(:close, Cint, (Cint,), fd_r1)
                    end
                    fd_r2 = Strata._shm_posix_open_create_raw(raw_nm)
                    try
                        ok2, _, mode2, _ = Strata._shm_posix_fstat(fd_r2)
                        @assert ok2
                        @assert (mode2 & UInt32(0o777)) == UInt32(0o600)
                    finally
                        ccall(:close, Cint, (Cint,), fd_r2)
                        ccall(:shm_unlink, Cint, (Cstring,), raw_nm)
                    end
                finally
                    ccall(:umask, UInt32, (UInt32,), old_u)
                end
                """
                @test success(`$jexe $jflags --startup-file=no --project=$root_dir -e $umask_script`)

                # 2. O_EXCL canary + different inode: hold old mapping with canary, shm_create on same name => canary intact & new inode
                excl_name = Strata._shm_unique_name("oexcl")
                fd_old = ccall(:shm_open, Cint, (Cstring, Cint, Cuint...),
                               excl_name, Strata._SHM_O_CREAT | Strata._SHM_O_EXCL | Strata._SHM_O_RDWR, UInt32(0o600))
                @test fd_old >= Cint(0)
                p_old = Ptr{UInt8}(0)
                try
                    @test ccall(:ftruncate, Cint, (Cint, Int64), fd_old, lay_p.total_bytes) == Cint(0)
                    p_old = Ptr{UInt8}(ccall(:mmap, Ptr{Cvoid}, (Ptr{Cvoid}, Csize_t, Cint, Cint, Cint, Int64),
                                             C_NULL, Csize_t(lay_p.total_bytes), Strata._SHM_PROT_RW, Strata._SHM_MAP_SHARED, fd_old, Int64(0)))
                    @test Ptr{Cvoid}(p_old) != Strata._SHM_MAP_FAILED && p_old != C_NULL
                    canary = UInt64(0xCAFEBABE12345678)
                    unsafe_store!(Ptr{UInt64}(p_old), canary)
                    ino_old = stat(Base.RawFD(fd_old)).inode

                    h_new = shm_create(excl_name, spec_p)
                    try
                        @test unsafe_load(Ptr{UInt64}(p_old)) == canary
                        if Sys.isapple()
                            # xnu pshm_stat leaves st_ino == 0; distinct magic vs intact canary proves separate backing
                            @test Strata._shm_atomic_load(h_new.base_ptr, Strata.SHM_OFF_MAGIC) == SHM_MAGIC
                        else
                            @test stat(Base.RawFD(h_new.fd)).inode != ino_old
                        end
                        peer_new = shm_attach(excl_name)
                        shm_close!(peer_new)
                    finally
                        shm_close!(h_new)
                    end
                finally
                    p_old != C_NULL && Ptr{Cvoid}(p_old) != Strata._SHM_MAP_FAILED &&
                        ccall(:munmap, Cint, (Ptr{Cvoid}, Csize_t), Ptr{Cvoid}(p_old), Csize_t(lay_p.total_bytes))
                    fd_old >= Cint(0) && ccall(:close, Cint, (Cint,), fd_old)
                end

                # 3. Stale name with corrupted header => recreated with fresh header, never attached
                corrupt_name = Strata._shm_unique_name("corrupt")
                fd_bad = ccall(:shm_open, Cint, (Cstring, Cint, Cuint...),
                               corrupt_name, Strata._SHM_O_CREAT | Strata._SHM_O_EXCL | Strata._SHM_O_RDWR, UInt32(0o600))
                @test fd_bad >= Cint(0)
                @test ccall(:ftruncate, Cint, (Cint, Int64), fd_bad, lay_p.total_bytes) == Cint(0)
                p_bad = Ptr{UInt8}(ccall(:mmap, Ptr{Cvoid}, (Ptr{Cvoid}, Csize_t, Cint, Cint, Cint, Int64),
                                         C_NULL, Csize_t(lay_p.total_bytes), Strata._SHM_PROT_RW, Strata._SHM_MAP_SHARED, fd_bad, Int64(0)))
                @test Ptr{Cvoid}(p_bad) != Strata._SHM_MAP_FAILED && p_bad != C_NULL
                Strata._shm_atomic_store!(p_bad, Strata.SHM_OFF_MAGIC, UInt64(0xdeadbeef))
                unsafe_store!(Ptr{ShmSpec}(p_bad + Strata.SHM_OFF_SPEC),
                              ShmSpec(Int32(8), Int32(2), Int32(64), typemax(Int32), typemax(Int32), Int32(512), Int32(16), Int32(0)))
                ccall(:munmap, Cint, (Ptr{Cvoid}, Csize_t), Ptr{Cvoid}(p_bad), Csize_t(lay_p.total_bytes))
                ccall(:close, Cint, (Cint,), fd_bad)
                @test_throws ErrorException shm_attach(corrupt_name)
                h_fresh = shm_create(corrupt_name, spec_p)
                try
                    @test Strata._shm_atomic_load(h_fresh.base_ptr, Strata.SHM_OFF_MAGIC) == SHM_MAGIC
                    peer_fresh = shm_attach(corrupt_name)
                    shm_close!(peer_fresh)
                finally
                    shm_close!(h_fresh)
                end

                # 4. Pre-created 0666 permissions => shm_attach rejects it
                perm_name = Strata._shm_unique_name("perm0666")
                fd_perm = if Sys.isapple()
                    old_u = ccall(:umask, UInt32, (UInt32,), UInt32(0o000))
                    try
                        ccall(:shm_open, Cint, (Cstring, Cint, Cuint...),
                              perm_name, Strata._SHM_O_CREAT | Strata._SHM_O_EXCL | Strata._SHM_O_RDWR, UInt32(0o666))
                    finally
                        ccall(:umask, UInt32, (UInt32,), old_u)
                    end
                else
                    ccall(:shm_open, Cint, (Cstring, Cint, Cuint...),
                          perm_name, Strata._SHM_O_CREAT | Strata._SHM_O_EXCL | Strata._SHM_O_RDWR, UInt32(0o600))
                end
                @test fd_perm >= Cint(0)
                try
                    @test ccall(:ftruncate, Cint, (Cint, Int64), fd_perm, lay_p.total_bytes) == Cint(0)
                    if Sys.isapple()
                        ok_p, _, mode_p, _ = Strata._shm_posix_fstat(fd_perm)
                        @test ok_p && (mode_p & UInt32(0o077)) != UInt32(0)
                    else
                        rc_fc = ccall(:fchmod, Cint, (Cint, UInt32), fd_perm, UInt32(0o666))
                        @test rc_fc == Cint(0)
                    end
                    err_perm = try
                        shm_attach(perm_name)
                        nothing
                    catch e
                        e
                    end
                    @test err_perm isa ErrorException
                    @test occursin("insecure permissions", err_perm.msg)
                finally
                    ccall(:close, Cint, (Cint,), fd_perm)
                    ccall(:shm_unlink, Cint, (Cstring,), perm_name)
                end

                # 5. Cross-user attach check: same-user object rejected when expected_uid = geteuid() + 1
                uid_name = Strata._shm_unique_name("uid")
                h_uid = shm_create(uid_name, spec_p)
                try
                    foreign_uid = ccall(:geteuid, UInt32, ()) + UInt32(1)
                    err_uid = try
                        fd_u, _, p_u = Strata._shm_os_open(Strata._shm_normalize_name(uid_name), false, Strata.SHM_HEADER_BYTES, foreign_uid)
                        p_u != C_NULL && ccall(:munmap, Cint, (Ptr{Cvoid}, Csize_t), Ptr{Cvoid}(p_u), Csize_t(Strata.SHM_HEADER_BYTES))
                        fd_u >= Cint(0) && ccall(:close, Cint, (Cint,), fd_u)
                        nothing
                    catch e
                        e
                    end
                    @test err_uid isa ErrorException
                    @test occursin("owned by another user", err_uid.msg)

                    fd_dup = ccall(:dup, Cint, (Cint,), h_uid.fd)
                    @test fd_dup >= Cint(0)
                    err_v = try
                        Strata._shm_posix_verify_fd!(fd_dup, lay_p.total_bytes, Ptr{UInt8}(0), foreign_uid)
                        ccall(:close, Cint, (Cint,), fd_dup)
                        nothing
                    catch e
                        e
                    end
                    @test err_v isa ErrorException
                    @test occursin("owned by another user", err_v.msg)
                finally
                    shm_close!(h_uid)
                end
            end
        else
            @info "POSIX shared-memory mode 0600, O_EXCL, umask, and cross-UID _shm_os_open checks skipped: requires a non-Windows OS"
            @test_skip false # POSIX-only mode 0600, O_EXCL, umask, and cross-UID _shm_os_open checks
        end
    end

    @testset "M9-S3: Real 2-Process Shared-Memory Worker IPC" begin
        shm_name = "/strata_test_$(getpid())"
        spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 64, tex_w = 32, tex_h = 32, log_cap_bytes = 4096, cmd_ring_cap = 32)
        host = shm_create(shm_name, spec)
        lb = LogBuffer(128)
        mktempdir() do td
            worker_log = joinpath(td, "strata_shm_worker_test.log")
            try
                root = normpath(joinpath(@__DIR__, ".."))
                worker_script = joinpath(root, "examples", "shm_worker.jl")
                jcmd = Base.julia_cmd()
                jexe = jcmd.exec[1]
                flag_parts = String[]
                for a in jcmd.exec[2:end]
                    (startswith(a, "--startup-file") || startswith(a, "--project")) && continue
                    push!(flag_parts, a)
                end
            if Base.JLOptions().warn_overwrite == 1 && !any(a -> startswith(a, "--warn-overwrite"), flag_parts)
                push!(flag_parts, "--warn-overwrite=yes")
            end
            qfn = Sys.iswindows() ? Strata._shm_win_quote : Strata._platform_shell_quote
            jflags = join((qfn(a) for a in flag_parts), " ")
            @test _shm_test_stdlib_env() do
                shm_spawn_worker(worker_script, shm_name; project_dir = root, julia_exe = jexe,
                                 julia_flags = jflags, extra_args = "--max-steps=300", log_path = worker_log)
            end

            # Deadlines are unchanged from the original test (15 s startup, 5 s per command ack).
            # The worker now reuses this process's compile cache, so it attaches in about a second;
            # the old failures were a cold-cache compile in the worker, not a lack of time.
            wait_s = 15.0
            cmd_wait_s = 5.0

            # Wait for external Julia worker to attach & publish frames
            got_frame = false
            t0 = time()
            while time() - t0 < wait_s
                shm_acquire!(host)
                shm_drain_logs!(host, lb)
                if shm_reader_meta(host).step_count >= Int64(2)
                    got_frame = true
                    @info "M9-S3 worker first frames after $(round(time() - t0; digits = 2)) s"
                    break
                end
                Strata._shm_sleep_us(UInt32(20_000))
            end
            if !got_frame && isfile(worker_log)
                println(stderr, "=== shm_worker log (got_frame timeout) ===\n", read(worker_log, String))
            end
            @test isfile(worker_log)
            @test got_frame
            Sys.islinux() && (@test shm_reader_scalars(host)[7] > 0.0)
            if Sys.iswindows()
                @test host.win_worker_pid > UInt32(0)
                @test host.win_worker_pid == UInt32(shm_worker_pid(host))
                @test host.win_worker_handle != C_NULL
                @test host.win_job_handle != C_NULL
            end
            @test shm_worker_status(host) == SHM_STATUS_READY
            @test shm_worker_pid(host) > Int64(0)
            @test shm_worker_pid(host) != Int64(getpid())
            @test shm_worker_alive(host)
            @test log_line_count(lb) >= Int32(1)
            @test any(p -> (p & 0x00ffffff) != 0x00000000, shm_reader_texture(host).pixels)

            # Send parameter update and verify worker acknowledges via scalar[1]
            @test shm_send_cmd!(host, ShmCommand(SHM_CMD_SET_PARAM; param_id = Int32(1), arg_f64 = 7.25))
            param_acked = false
            t1 = time()
            while time() - t1 < cmd_wait_s
                shm_acquire!(host)
                if abs(shm_reader_scalars(host)[1] - 7.25) < 1e-4
                    param_acked = true
                    break
                end
                Strata._shm_sleep_us(UInt32(16_000))
            end
            if !param_acked && isfile(worker_log)
                println(stderr, "=== shm_worker log (param_acked timeout) ===\n", read(worker_log, String))
            end
            @test param_acked

            # Graceful shutdown
            @test shm_send_cmd!(host, ShmCommand(SHM_CMD_SHUTDOWN))
            stopped = false
            t2 = time()
            while time() - t2 < cmd_wait_s
                if shm_worker_status(host) == SHM_STATUS_STOPPED
                    stopped = true
                    break
                end
                Strata._shm_sleep_us(UInt32(15_000))
            end
            if !stopped && isfile(worker_log)
                println(stderr, "=== shm_worker log (stopped timeout) ===\n", read(worker_log, String))
            end
            @test stopped
            finally
                shm_close!(host)
            end
        end
        if !Sys.iswindows()
            @test !isfile("/dev/shm" * shm_name)
        else
            @test_throws ErrorException shm_attach(shm_name)
        end
    end

    @testset "M9-S3: Real Host Process Kill Recovery & Clean Client Error" begin
        mktempdir() do td
            host_kill_name = Strata._shm_unique_name("hostkill")
            ready_file = joinpath(td, "host_ready.txt")
            host_script = joinpath(td, "host_proc.jl")
            worker_log = joinpath(td, "host_worker.log")
            root = normpath(joinpath(@__DIR__, ".."))
            worker_script = joinpath(root, "examples", "shm_worker.jl")
            jcmd = Base.julia_cmd()
            jexe = jcmd.exec[1]
            flag_parts = String[]
            for a in jcmd.exec[2:end]
                (startswith(a, "--startup-file") || startswith(a, "--project")) && continue
                push!(flag_parts, a)
            end
            if Base.JLOptions().warn_overwrite == 1 && !any(a -> startswith(a, "--warn-overwrite"), flag_parts)
                push!(flag_parts, "--warn-overwrite=yes")
            end
            qfn = Sys.iswindows() ? Strata._shm_win_quote : Strata._platform_shell_quote
            jflags = join((qfn(a) for a in flag_parts), " ")

            write(host_script, """
            using Strata
            spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 16, tex_h = 16, log_cap_bytes = 2048, cmd_ring_cap = 16)
            h = shm_create($(repr(host_kill_name)), spec)
            wpid = UInt32(0)
            if Sys.iswindows()
                # The host is itself a Pkg.test child. Unset LOAD_PATH here so the
                # grandchild worker can import LinearAlgebra from stdlib.
                ok = withenv("JULIA_LOAD_PATH" => nothing) do
                    shm_spawn_worker($(repr(worker_script)), $(repr(host_kill_name));
                                      project_dir = $(repr(root)), julia_exe = $(repr(jexe)),
                                      julia_flags = $(repr(jflags)), extra_args = "--max-steps=0",
                                      log_path = $(repr(worker_log)), host = h)
                end
                ok || error("host failed to spawn worker")
                t0 = time()
                while time() - t0 < 15.0
                    shm_acquire!(h)
                    if shm_reader_meta(h).step_count >= Int64(1)
                        break
                    end
                    Strata._shm_sleep_us(UInt32(20_000))
                end
                wpid = h.win_worker_pid
            else
                shm_host_heartbeat!(h)
            end
            write($(repr(ready_file)), "\$(getpid()) \$(wpid)\\n")
            while true
                shm_host_heartbeat!(h)
                Strata._shm_sleep_us(UInt32(20_000))
            end
            """)

            host_proc = _shm_test_stdlib_env() do
                run(`$jexe $flag_parts --startup-file=no --project=$root $host_script`; wait = false)
            end
            obs_worker = C_NULL
            client_live = nothing
            spec_rec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 16, tex_h = 16, log_cap_bytes = 2048, cmd_ring_cap = 16)
            try
                t_ready = time()
                while !isfile(ready_file) && (time() - t_ready) < 15.0 && process_running(host_proc)
                    Strata._shm_sleep_us(UInt32(20_000))
                end
                @test isfile(ready_file)
                parts = split(strip(read(ready_file, String)))
                host_pid = parse(Int32, parts[1])
                worker_pid = parse(UInt32, parts[2])
                @test host_pid > Int32(0)

                if Sys.iswindows()
                    @test worker_pid > UInt32(0)
                    obs_worker = ccall((:OpenProcess, "kernel32.dll"), Ptr{Cvoid}, (UInt32, Cint, UInt32),
                                       Strata._WIN_SYNCHRONIZE | Strata._WIN_PROCESS_QUERY_LIMITED_INFORMATION,
                                       Cint(0), worker_pid)
                    @test obs_worker != C_NULL
                    @test Strata._shm_win_process_alive(obs_worker, worker_pid)

                    # Hard-kill the live host process mid-session
                    kill(host_proc, Base.SIGKILL)
                    wait(host_proc)
                    @test !process_running(host_proc)

                    # Worker dies automatically via JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
                    wrc = ccall((:WaitForSingleObject, "kernel32.dll"), UInt32, (Ptr{Cvoid}, UInt32), obs_worker, UInt32(5000))
                    @test wrc == Strata._WIN_WAIT_OBJECT_0
                    @test !Strata._shm_win_process_alive(obs_worker, UInt32(0))

                    # Client attach after host kill errors cleanly with no hang
                    @test_throws ErrorException shm_attach(host_kill_name)

                    # Next shm_create recovers cleanly
                    rec = shm_create(host_kill_name, spec_rec)
                    try
                        peer = shm_attach(host_kill_name)
                        try
                            shm_writer_scalars(peer)[1] = 42.0
                            shm_writer_set_meta!(peer, 0.5, Int64(1), Int32(32), Int32(1))
                            shm_publish!(peer)
                            @test shm_acquire!(rec)
                            @test shm_reader_scalars(rec)[1] == 42.0
                        finally
                            shm_close!(peer)
                        end
                    finally
                        shm_close!(rec)
                    end
                else
                    client_live = shm_attach(host_kill_name)
                    ino_before_kill = stat(Base.RawFD(client_live.fd)).inode

                    # Hard-kill (-9) the live host process mid-session
                    @test ccall(:kill, Cint, (Int32, Cint), host_pid, Cint(9)) == Cint(0)
                    wait(host_proc)
                    @test !process_running(host_proc)

                    # Client operations do not hang after host SIGKILL
                    shm_acquire!(client_live)
                    shm_close!(client_live)
                    client_live = nothing

                    # Stale segment left by SIGKILLed host is recovered cleanly on next shm_create with a fresh inode
                    rec = shm_create(host_kill_name, spec_rec)
                    try
                        if Sys.isapple()
                            # xnu pshm_stat leaves st_ino == 0; verify fresh valid header on recovered segment
                            @test Strata._shm_atomic_load(rec.base_ptr, Strata.SHM_OFF_MAGIC) == SHM_MAGIC
                        else
                            @test stat(Base.RawFD(rec.fd)).inode != ino_before_kill
                        end
                        peer = shm_attach(host_kill_name)
                        try
                            shm_writer_scalars(peer)[1] = 99.0
                            shm_writer_set_meta!(peer, 0.25, Int64(1), Int32(32), Int32(1))
                            shm_publish!(peer)
                            @test shm_acquire!(rec)
                            @test shm_reader_scalars(rec)[1] == 99.0
                        finally
                            shm_close!(peer)
                        end
                    finally
                        shm_close!(rec)
                    end

                    # Once recovered host closes, client attach errors cleanly with no hang
                    @test_throws ErrorException shm_attach(host_kill_name)
                end
            finally
                client_live !== nothing && shm_close!(client_live)
                obs_worker != C_NULL && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), obs_worker)
                if process_running(host_proc)
                    kill(host_proc, Base.SIGKILL)
                    wait(host_proc)
                end
            end
        end
    end

    if Sys.iswindows()
        @testset "Windows ShmBridge Security & Lifetime Hardening (#91)" begin
            @testset "Windows Mapping Explicit Owner-Only DACL" begin
                dacl_name = Strata._shm_unique_name("dacl")
                spec_d = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 8, tex_w = 4, tex_h = 4, log_cap_bytes = 256, cmd_ring_cap = 8)
                host_d = shm_create(dacl_name, spec_d)
                try
                    owner_sid = Strata._shm_win_owner_sid()
                    @test !isempty(owner_sid)
                    pSD = Ref{Ptr{Cvoid}}(C_NULL)
                    rc = ccall((:GetSecurityInfo, "advapi32.dll"), UInt32,
                               (Ptr{Cvoid}, Cint, UInt32, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Ptr{Cvoid}}),
                               host_d.win_handle, Cint(6), UInt32(4), C_NULL, C_NULL, C_NULL, C_NULL, pSD)
                    @test rc == UInt32(0)
                    @test pSD[] != C_NULL
                    try
                        sddl_ptr = Ref{Ptr{UInt8}}(C_NULL)
                        ok_s = ccall((:ConvertSecurityDescriptorToStringSecurityDescriptorA, "advapi32.dll"), Cint,
                                     (Ptr{Cvoid}, UInt32, UInt32, Ptr{Ptr{UInt8}}, Ptr{Cvoid}),
                                     pSD[], UInt32(1), UInt32(4), sddl_ptr, C_NULL)
                        @test ok_s != Cint(0)
                        @test sddl_ptr[] != C_NULL
                        sddl = unsafe_string(sddl_ptr[])
                        ccall((:LocalFree, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid},), Ptr{Cvoid}(sddl_ptr[]))
                        @test startswith(sddl, "D:P(")
                        @test count(==('('), sddl) == 1
                        @test occursin(";" * owner_sid * ")", sddl) ||
                              (endswith(owner_sid, "-500") && occursin(";LA)", sddl))
                        @test !occursin(";WD)", sddl)
                        @test !occursin(";AU)", sddl)
                        @test !occursin(";BU)", sddl)
                        @test !occursin(";BA)", sddl)
                        @test !occursin(";SY)", sddl)

                        # Also verify the binary DACL ACE directly so SDDL trustee aliases (e.g. LA for -500) cannot mask a mismatch
                        dacl_present = Ref{Cint}(0)
                        dacl_defaulted = Ref{Cint}(0)
                        p_dacl = Ref{Ptr{Cvoid}}(C_NULL)
                        ok_dacl = ccall((:GetSecurityDescriptorDacl, "advapi32.dll"), Cint,
                                        (Ptr{Cvoid}, Ptr{Cint}, Ptr{Ptr{Cvoid}}, Ptr{Cint}),
                                        pSD[], dacl_present, p_dacl, dacl_defaulted)
                        @test ok_dacl != Cint(0)
                        @test dacl_present[] != Cint(0)
                        @test p_dacl[] != C_NULL
                        p_ace = Ref{Ptr{Cvoid}}(C_NULL)
                        ok_ace0 = ccall((:GetAce, "advapi32.dll"), Cint,
                                        (Ptr{Cvoid}, UInt32, Ptr{Ptr{Cvoid}}),
                                        p_dacl[], UInt32(0), p_ace)
                        @test ok_ace0 != Cint(0)
                        @test p_ace[] != C_NULL
                        @test unsafe_load(Ptr{UInt8}(p_ace[])) == UInt8(0) # ACCESS_ALLOWED_ACE_TYPE
                        p_ace1 = Ref{Ptr{Cvoid}}(C_NULL)
                        ok_ace1 = ccall((:GetAce, "advapi32.dll"), Cint,
                                        (Ptr{Cvoid}, UInt32, Ptr{Ptr{Cvoid}}),
                                        p_dacl[], UInt32(1), p_ace1)
                        @test ok_ace1 == Cint(0) # strictly 1 ACE
                        p_ace_sid = Ptr{Cvoid}(UInt(p_ace[]) + UInt(8))
                        ace_sid_ptr = Ref{Ptr{UInt8}}(C_NULL)
                        ok_sid = ccall((:ConvertSidToStringSidA, "advapi32.dll"), Cint,
                                       (Ptr{Cvoid}, Ptr{Ptr{UInt8}}),
                                       p_ace_sid, ace_sid_ptr)
                        @test ok_sid != Cint(0)
                        @test ace_sid_ptr[] != C_NULL
                        ace_sid = unsafe_string(ace_sid_ptr[])
                        ccall((:LocalFree, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid},), Ptr{Cvoid}(ace_sid_ptr[]))
                        @test ace_sid == owner_sid
                    finally
                        ccall((:LocalFree, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid},), pSD[])
                    end
                finally
                    shm_close!(host_d)
                end
            end

            @testset "_shm_win_quote CommandLineToArgvW Round-Trip" begin
                function _win_parse_cmdline(cmdline::String)::Vector{String}
                    argc = Ref{Cint}(Cint(0))
                    argv = ccall((:CommandLineToArgvW, "shell32.dll"), Ptr{Ptr{UInt16}},
                                 (Cwstring, Ptr{Cint}), cmdline, argc)
                    argv == C_NULL && error("CommandLineToArgvW failed")
                    try
                        n = Int(argc[])
                        out = Vector{String}(undef, n)
                        for i in 1:n
                            p = unsafe_load(argv, i)
                            units = UInt16[]
                            j = 1
                            while true
                                u = unsafe_load(p, j)
                                u == UInt16(0) && break
                                push!(units, u)
                                j += 1
                            end
                            out[i] = transcode(String, units)
                        end
                        return out
                    finally
                        ccall((:LocalFree, "kernel32.dll"), Ptr{Cvoid}, (Ptr{Cvoid},), Ptr{Cvoid}(argv))
                    end
                end

                # Exact quoting invariants
                @test Strata._shm_win_quote("C:\\dir\\") == "\"C:\\dir\\\\\""
                @test Strata._shm_win_quote("C:\\dir\\\\") == "\"C:\\dir\\\\\\\\\""
                @test Strata._shm_win_quote("a\"b") == "\"a\\\"b\""
                @test Strata._shm_win_quote("a\\\"b") == "\"a\\\\\\\"b\""
                @test Strata._shm_win_quote("a\\\\\"b") == "\"a\\\\\\\\\\\"b\""
                @test Strata._shm_win_quote("C:\\a\\b") == "\"C:\\a\\b\""
                @test Strata._shm_win_quote("") == "\"\""
                @test startswith(Strata._shm_win_quote("foo\tbar"), "\"") && endswith(Strata._shm_win_quote("foo\tbar"), "\"")
                @test startswith(Strata._shm_win_quote("foo bar"), "\"") && endswith(Strata._shm_win_quote("foo bar"), "\"")

                cases = String[
                    "C:\\dir\\",
                    "C:\\dir\\\\",
                    "a\"b",
                    "a\\\"b",
                    "a\\\\\"b",
                    "C:\\a\\b",
                    "\\\\server\\share\\file.jl",
                    "",
                    "foo\tbar",
                    "foo bar",
                    "a \t b",
                    "C:\\R&D\\a&b\\worker.jl",
                    "foo & bar",
                    "",
                ]

                # Individual round-trips (prepend prog.exe because Windows parses argv[0] differently from argv[1..])
                for c in cases
                    parsed = _win_parse_cmdline("prog.exe " * Strata._shm_win_quote(c))
                    @test length(parsed) == 2
                    @test parsed[2] == c
                end

                # Combined multi-argument round-trip (verifies empty args in middle and at end do not vanish)
                combined = join(vcat(["prog.exe"], [Strata._shm_win_quote(c) for c in cases]), " ")
                parsed_all = _win_parse_cmdline(combined)
                @test parsed_all[1] == "prog.exe"
                @test parsed_all[2:end] == cases
            end

            @testset "CreateFileMappingA ERROR_ALREADY_EXISTS (O_EXCL parity)" begin
                dup_name = Strata._shm_unique_name("excl")
                norm_dup = Strata._shm_normalize_name(dup_name)
                spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 8, tex_w = 4, tex_h = 4, log_cap_bytes = 256, cmd_ring_cap = 8)
                h_raw = ccall((:CreateFileMappingA, "kernel32.dll"), Ptr{Cvoid},
                              (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, UInt32, UInt32, Cstring),
                              Ptr{Cvoid}(-1), C_NULL, UInt32(0x04), UInt32(0), UInt32(4096), norm_dup)
                @test h_raw != C_NULL
                p_raw = ccall((:MapViewOfFile, "kernel32.dll"), Ptr{UInt8},
                              (Ptr{Cvoid}, UInt32, UInt32, UInt32, Csize_t),
                              h_raw, UInt32(0x000f001f), UInt32(0), UInt32(0), Csize_t(4096))
                @test p_raw != C_NULL
                unsafe_store!(Ptr{UInt64}(p_raw), UInt64(0x1122334455667788))
                try
                    @test_throws ErrorException shm_create(dup_name, spec)
                    @test unsafe_load(Ptr{UInt64}(p_raw)) == UInt64(0x1122334455667788)
                finally
                    ccall((:UnmapViewOfFile, "kernel32.dll"), Cint, (Ptr{Cvoid},), p_raw)
                    ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_raw)
                end

                host1 = shm_create(dup_name, spec)
                try
                    @test_throws ErrorException shm_create(dup_name, spec)
                finally
                    shm_close!(host1)
                end
            end

            @testset "STARTUPINFOEX Handle-List Isolation & NUL Failure" begin
                tmp_dir = mktempdir()
                try
                    bad_log = joinpath(tmp_dir, "nul_fail.log")
                    res_bad = Strata._shm_win_spawn("cmd.exe /c exit 0", bad_log; nul_path = "\\\\.\\NONEXISTENT_STRATA_NUL_DEVICE_XYZ")
                    @test !res_bad.ok
                    @test res_bad.pid == UInt32(0)
                    @test res_bad.process_handle == C_NULL
                    @test res_bad.job_handle == C_NULL
                    rm(bad_log; force = true)
                    @test !isfile(bad_log)

                    secret_file = joinpath(tmp_dir, "inheritable_parent_secret.txt")
                    child_log = joinpath(tmp_dir, "child_isolated.log")
                    sa = zeros(UInt64, 3)
                    GC.@preserve sa begin
                        psa = Ptr{UInt8}(pointer(sa))
                        unsafe_store!(Ptr{UInt32}(psa), UInt32(24))
                        unsafe_store!(Ptr{Cint}(psa + 16), Cint(1)) # bInheritHandle = TRUE
                    end
                    h_secret = GC.@preserve sa ccall(
                        (:CreateFileA, "kernel32.dll"), Ptr{Cvoid},
                        (Cstring, UInt32, UInt32, Ptr{Cvoid}, UInt32, UInt32, Ptr{Cvoid}),
                        secret_file, UInt32(0x40000000), UInt32(0), pointer(sa),
                        UInt32(2), UInt32(0x00000080), C_NULL
                    )
                    @test h_secret != Strata._WIN_INVALID_HANDLE
                    res = Strata._shm_win_spawn("cmd.exe /c \"echo isolated & ping -n 5 127.0.0.1 >NUL\"", child_log)
                    @test res.ok
                    @test res.pid > UInt32(0)
                    @test res.process_handle != C_NULL
                    @test res.job_handle != C_NULL
                    try
                        ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_secret)
                        h_secret = Strata._WIN_INVALID_HANDLE
                        @test Strata._shm_win_process_alive(res.process_handle, res.pid)
                        del_ok = ccall((:DeleteFileA, "kernel32.dll"), Cint, (Cstring,), secret_file)
                        @test del_ok != Cint(0)
                        @test !isfile(secret_file)
                    finally
                        h_secret != Strata._WIN_INVALID_HANDLE && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), h_secret)
                        res.job_handle != C_NULL && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), res.job_handle)
                        if res.process_handle != C_NULL
                            @test ccall((:WaitForSingleObject, "kernel32.dll"), UInt32, (Ptr{Cvoid}, UInt32), res.process_handle, UInt32(5000)) == Strata._WIN_WAIT_OBJECT_0
                            ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), res.process_handle)
                        end
                    end
                finally
                    rm(tmp_dir; force = true, recursive = true)
                end
            end

            @testset "Job Object KILL_ON_JOB_CLOSE & Real PID/Handle (No pid-0 Respawn)" begin
                kill_name = Strata._shm_unique_name("jobkill")
                spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 16, tex_h = 16, log_cap_bytes = 2048, cmd_ring_cap = 16)
                host = shm_create(kill_name, spec)
                tmp_dir = mktempdir()
                worker_log = joinpath(tmp_dir, "job_kill_worker.log")
                obs_handle = C_NULL
                try
                    root = normpath(joinpath(@__DIR__, ".."))
                    worker_script = joinpath(root, "examples", "shm_worker.jl")
                    jcmd = Base.julia_cmd()
                    jexe = jcmd.exec[1]
                    flag_parts = String[]
                    for a in jcmd.exec[2:end]
                        (startswith(a, "--startup-file") || startswith(a, "--project")) && continue
                        push!(flag_parts, a)
                    end
                    if Base.JLOptions().warn_overwrite == 1 && !any(a -> startswith(a, "--warn-overwrite"), flag_parts)
                        push!(flag_parts, "--warn-overwrite=yes")
                    end
                    jflags = join((Strata._shm_win_quote(a) for a in flag_parts), " ")

                    @test _shm_test_stdlib_env() do
                        shm_spawn_worker(worker_script, kill_name; project_dir = root, julia_exe = jexe,
                                         julia_flags = jflags, extra_args = "--max-steps=0", log_path = worker_log, host = host)
                    end
                    @test host.win_job_handle != C_NULL
                    @test host.win_worker_handle != C_NULL
                    @test host.win_worker_pid > UInt32(0)
                    @test host.win_worker_pid != UInt32(getpid())

                    spawned_pid = host.win_worker_pid
                    obs_handle = ccall((:OpenProcess, "kernel32.dll"), Ptr{Cvoid}, (UInt32, Cint, UInt32),
                                       Strata._WIN_SYNCHRONIZE | Strata._WIN_PROCESS_QUERY_LIMITED_INFORMATION,
                                       Cint(0), spawned_pid)
                    @test obs_handle != C_NULL

                    attached = false
                    t0 = time()
                    while time() - t0 < 15.0
                        shm_acquire!(host)
                        if shm_reader_meta(host).step_count >= Int64(1)
                            attached = true
                            break
                        end
                        Strata._shm_sleep_us(UInt32(20_000))
                    end
                    @test attached
                    @test host.win_worker_pid == UInt32(shm_worker_pid(host))

                    # Polling a live worker must see it alive on every tick without respawning
                    restarts = 0
                    for _ in 1:5
                        if !Strata._shm_win_process_alive(host.win_worker_handle, host.win_worker_pid)
                            restarts += 1
                        end
                        Strata._shm_sleep_us(UInt32(20_000))
                    end
                    @test restarts == 0
                    @test host.win_worker_pid == spawned_pid

                    # Closing host without SHM_CMD_SHUTDOWN closes job handle and kills worker
                    shm_close!(host)
                    @test host.win_job_handle == C_NULL
                    @test host.win_worker_handle == C_NULL
                    @test host.win_worker_pid == UInt32(0)

                    wrc = ccall((:WaitForSingleObject, "kernel32.dll"), UInt32, (Ptr{Cvoid}, UInt32), obs_handle, UInt32(5000))
                    @test wrc == Strata._WIN_WAIT_OBJECT_0
                    @test !Strata._shm_win_process_alive(obs_handle, UInt32(0))
                    @test_throws ErrorException shm_attach(kill_name)
                finally
                    obs_handle != C_NULL && ccall((:CloseHandle, "kernel32.dll"), Cint, (Ptr{Cvoid},), obs_handle)
                    shm_close!(host)
                    rm(tmp_dir; force = true, recursive = true)
                end
            end
        end
    end

    @testset "Reattaching the sole reader preserves frame ownership" begin
        for pending in (false, true), frames in 1:3
            name = Strata._shm_unique_name("reader")
            # Keep the mapping alive without consuming frames from the owner.
            owner = shm_create(name, ShmSpec(; n_scalars = 1))
            try
                writer = shm_attach(name)
                try
                    reader = shm_attach(name)
                    try
                        for frame in 1:frames
                            shm_writer_scalars(writer)[1] = frame
                            shm_publish!(writer)
                            @test shm_acquire!(reader)
                        end
                    finally
                        shm_close!(reader)
                    end

                    if pending
                        shm_writer_scalars(writer)[1] = frames + 1
                        shm_publish!(writer)
                    end
                    reader = shm_attach(name)
                    try
                        @test shm_reader_scalars(reader)[1] == frames
                        @test shm_acquire!(reader) == pending
                        last_frame = frames + pending
                        @test shm_reader_scalars(reader)[1] == last_frame
                        for frame in (last_frame + 1):(last_frame + 3)
                            shm_writer_scalars(writer)[1] = frame
                            shm_publish!(writer)
                            # A write in progress must never reach the reader.
                            shm_writer_scalars(writer)[1] = -1
                            @test shm_reader_scalars(reader)[1] == frame - 1
                            @test shm_acquire!(reader)
                            @test shm_reader_scalars(reader)[1] == frame
                        end
                    finally
                        shm_close!(reader)
                    end
                finally
                    shm_close!(writer)
                end
            finally
                shm_close!(owner)
            end
        end
    end

    @testset "F4a: Race-Proof Worker-Restart Slot Recovery" begin
        @test Strata.SHM_OFF_HOST_READ_SLOT == Int64(104)

        # Pure _shm_recover_worker_slot: all 6 valid (r1, m) permutations
        @test Strata._shm_recover_worker_slot(UInt64(1), UInt64(1)) == (true, Int32(3), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(1), UInt64(2)) == (true, Int32(2), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(2), UInt64(0)) == (true, Int32(3), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(2), UInt64(2)) == (true, Int32(1), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(3), UInt64(0)) == (true, Int32(2), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(3), UInt64(1)) == (true, Int32(1), UInt64(0))

        # All 3 torn (r0 == m) cases -> (false, 0, 0) (kills SR-M3, SR-M4)
        @test Strata._shm_recover_worker_slot(UInt64(1), UInt64(0)) == (false, Int32(0), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(2), UInt64(1)) == (false, Int32(0), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(3), UInt64(2)) == (false, Int32(0), UInt64(0))

        # Out-of-range r1 > 3 or m == 3 (including legacy r1 == 0 with m == 3)
        @test Strata._shm_recover_worker_slot(UInt64(4), UInt64(0)) == (false, Int32(0), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(99), UInt64(1)) == (false, Int32(0), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(0), UInt64(3)) == (false, Int32(0), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(0), (UInt64(42) << 2) | UInt64(3)) == (false, Int32(0), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(1), UInt64(3)) == (false, Int32(0), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(2), UInt64(3)) == (false, Int32(0), UInt64(0))

        # Legacy r1 == 0 succeeds only on the untouched initial triple word (UInt64(1))
        seq_ts = Strata._SHM_DIRTY_BIT | (UInt64(42) << 2) | UInt64(2)
        @test Strata._shm_recover_worker_slot(UInt64(0), UInt64(1)) == (true, Int32(1), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(0), UInt64(0)) == (false, Int32(0), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(0), UInt64(2)) == (false, Int32(0), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(0), Strata._SHM_DIRTY_BIT | UInt64(1)) == (false, Int32(0), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(0), (UInt64(1) << 2) | UInt64(1)) == (false, Int32(0), UInt64(0))
        @test Strata._shm_recover_worker_slot(UInt64(0), seq_ts) == (false, Int32(0), UInt64(0))

        # Sequence extraction & _SHM_SEQ_MASK
        @test Strata._shm_recover_worker_slot(UInt64(2), seq_ts) == (true, Int32(1), UInt64(42))
        max_seq_ts = (Strata._SHM_SEQ_MASK << 2) | UInt64(2)
        @test Strata._shm_recover_worker_slot(UInt64(1), max_seq_ts) == (true, Int32(2), Strata._SHM_SEQ_MASK)

        # Zero-allocation recovery helper
        Strata._shm_recover_worker_slot(UInt64(3), UInt64(1))
        @test (@allocated Strata._shm_recover_worker_slot(UInt64(3), UInt64(1))) == 0

        # In-process shm_create / shm_attach restart tests across 1, 2, 3, 7 frames (with & without acquire)
        spec_r = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8, log_cap_bytes = 256, cmd_ring_cap = 8)
        for do_acq in (false, true), n_pre in (1, 2, 3, 7)
            rname = Strata._shm_unique_name("f4ar")
            host = shm_create(rname, spec_r)
            try
                # SR-M1: _shm_init_header! writes SHM_OFF_HOST_READ_SLOT = 3
                @test Strata._shm_atomic_load(host.base_ptr, Strata.SHM_OFF_HOST_READ_SLOT) == UInt64(3)

                w1 = shm_attach(rname)
                try
                    for k in 1:n_pre
                        tex1 = shm_writer_texture(w1)
                        fill!(tex1.pixels, UInt32(0xAA00_0000 + k))
                        shm_writer_set_meta!(w1, Float64(k), Int64(k), Int32(16), Int32(1))
                        shm_publish!(w1)
                        if do_acq && k == 1
                            @test shm_acquire!(host)
                            @test Strata._shm_atomic_load(host.base_ptr, Strata.SHM_OFF_HOST_READ_SLOT) == UInt64(host.read_idx)
                        end
                    end
                    if do_acq
                        shm_acquire!(host)
                        @test Strata._shm_atomic_load(host.base_ptr, Strata.SHM_OFF_HOST_READ_SLOT) == UInt64(host.read_idx)
                    end
                    prev_seq = w1.prod_seq
                    @test prev_seq == UInt64(n_pre)
                    @test ((Strata._shm_atomic_load(host.base_ptr, Strata.SHM_OFF_TRIPLE_STATE) >> 2) & Strata._SHM_SEQ_MASK) == prev_seq
                    shm_close!(w1)

                    w2 = shm_attach(rname)
                    try
                        ts_now = Strata._shm_atomic_load(host.base_ptr, Strata.SHM_OFF_TRIPLE_STATE)
                        mid_1b = Int32((ts_now & UInt64(3)) + UInt64(1))
                        @test w2.write_idx != host.read_idx
                        @test w2.write_idx != mid_1b
                        @test w2.prod_seq == prev_seq
                        if !do_acq && n_pre == 1
                            @test w2.write_idx == Int32(2)
                        end

                        # B2 pre-publish non-interference: writing into w2's recovered slot before shm_publish!(w2)
                        # must leave host's live read slot (do_acq == true) and pending middle frame (do_acq == false) intact.
                        pre_tex = shm_writer_texture(w2)
                        fill!(pre_tex.pixels, UInt32(0xDEAD_BEEF))
                        shm_writer_set_meta!(w2, -1.0, Int64(9999), Int32(16), Int32(1))
                        if !do_acq
                            @test shm_acquire!(host)
                        end
                        @test shm_reader_texture(host).pixels[1] == UInt32(0xAA00_0000 + n_pre)
                        @test shm_reader_meta(host).step_count == Int64(n_pre)

                        for step in 1:10
                            canary = UInt32(0xCA00_0000 + n_pre * 100 + step)
                            tex2 = shm_writer_texture(w2)
                            fill!(tex2.pixels, canary)
                            shm_writer_set_meta!(w2, Float64(n_pre + step), Int64(n_pre + step), Int32(16), Int32(1))
                            s_out = shm_publish!(w2)
                            @test s_out == prev_seq + UInt64(step)
                            @test shm_acquire!(host)
                            @test Strata._shm_atomic_load(host.base_ptr, Strata.SHM_OFF_HOST_READ_SLOT) == UInt64(host.read_idx)
                            rtex = shm_reader_texture(host)
                            @test rtex.pixels[1] == canary
                            @test rtex.pixels[end] == canary
                            @test shm_reader_meta(host).step_count == Int64(n_pre + step)
                        end

                        # Steady-state 0 B/frame check on shm_publish! and shm_acquire!
                        @test (@allocated shm_publish!(w2)) == 0
                        @test (@allocated shm_acquire!(host)) == 0
                    finally
                        shm_close!(w2)
                    end
                finally
                    shm_close!(w1)
                end
            finally
                shm_close!(host)
            end
        end

        # 2-process worker restart slot-0 recovery test
        r2_name = Strata._shm_unique_name("f4a2p")
        host2 = shm_create(r2_name, spec_r)
        try
            proj_dir = normpath(joinpath(@__DIR__, ".."))
            jcmd = Base.julia_cmd()
            jexe = jcmd.exec[1]
            jflags = String[]
            for a in jcmd.exec[2:end]
                (startswith(a, "--startup-file") || startswith(a, "--project")) && continue
                push!(jflags, a)
            end
            w1_script = """
            using Strata
            w = shm_attach($(repr(r2_name)))
            for k in 1:3
                fill!(shm_writer_texture(w).pixels, UInt32(0x1100_0000 + k))
                shm_writer_set_meta!(w, Float64(k), Int64(k), Int32(16), Int32(1))
                shm_publish!(w)
            end
            shm_close!(w)
            """
            p1 = run(`$jexe $jflags --startup-file=no --project=$proj_dir -e $w1_script`)
            @test success(p1)
            @test shm_acquire!(host2)
            @test Strata._shm_atomic_load(host2.base_ptr, Strata.SHM_OFF_HOST_READ_SLOT) == UInt64(host2.read_idx)
            host_read_before = host2.read_idx

            w2_script = """
            using Strata
            function _run_w2()
                w = shm_attach($(repr(r2_name)))
                ts_w2 = Strata._shm_atomic_load(w.base_ptr, Strata.SHM_OFF_TRIPLE_STATE)
                mid_1b = Int32((ts_w2 & UInt64(3)) + UInt64(1))
                ok = (w.write_idx != Int32($host_read_before)) && (w.write_idx != mid_1b) && (w.prod_seq == UInt64(3))
                for k in 4:8
                    fill!(shm_writer_texture(w).pixels, UInt32(0x2200_0000 + k))
                    shm_writer_set_meta!(w, Float64(k), Int64(k), Int32(16), Int32(1))
                    s = shm_publish!(w)
                    ok &= (s == UInt64(k))
                end
                shm_close!(w)
                return ok
            end
            exit(_run_w2() ? 0 : 1)
            """
            p2 = run(`$jexe $jflags --startup-file=no --project=$proj_dir -e $w2_script`)
            @test success(p2)
            @test shm_acquire!(host2)
            @test shm_reader_meta(host2).step_count == Int64(8)
            @test shm_reader_texture(host2).pixels[1] == UInt32(0x2200_0008)
        finally
            shm_close!(host2)
        end

        # B2: invalid header states and stuck torn state throw ErrorException cleanly
        err_name = Strata._shm_unique_name("f4ae")
        host_err = shm_create(err_name, spec_r)
        try
            Strata._shm_atomic_store!(host_err.base_ptr, Strata.SHM_OFF_HOST_READ_SLOT, UInt64(4))
            @test_throws ErrorException shm_attach(err_name)

            Strata._shm_atomic_store!(host_err.base_ptr, Strata.SHM_OFF_HOST_READ_SLOT, UInt64(1))
            Strata._shm_atomic_store!(host_err.base_ptr, Strata.SHM_OFF_TRIPLE_STATE, UInt64(3))
            @test_throws ErrorException shm_attach(err_name)

            # Permanently stuck torn (r0 == m == 1) exhausts retries and throws ErrorException
            Strata._shm_atomic_store!(host_err.base_ptr, Strata.SHM_OFF_HOST_READ_SLOT, UInt64(2))
            Strata._shm_atomic_store!(host_err.base_ptr, Strata.SHM_OFF_TRIPLE_STATE, UInt64(1))
            @test_throws ErrorException shm_attach(err_name)

            # Legacy host (offset 104 == 0): pristine initial triple word (UInt64(1)) attaches cleanly
            Strata._shm_atomic_store!(host_err.base_ptr, Strata.SHM_OFF_HOST_READ_SLOT, UInt64(0))
            Strata._shm_atomic_store!(host_err.base_ptr, Strata.SHM_OFF_TRIPLE_STATE, UInt64(1))
            w_leg_ok = shm_attach(err_name)
            try
                @test w_leg_ok.write_idx == Int32(1)
                @test w_leg_ok.prod_seq == UInt64(0)
                shm_publish!(w_leg_ok)
            finally
                shm_close!(w_leg_ok)
            end

            # Legacy host (offset 104 == 0) after publish fails closed with actionable error
            leg_err = try
                shm_attach(err_name)
                nothing
            catch e
                e
            end
            @test leg_err isa ErrorException
            @test occursin("legacy", lowercase(leg_err.msg))
            @test occursin("host", lowercase(leg_err.msg))
        finally
            shm_close!(host_err)
        end

        # B1 & B2: -t 2 torn-retry resolution, shm_acquire! seq upgrade, and concurrent acquire vs attach
        mt_name_1 = Strata._shm_unique_name("f4am1")
        mt_name_2 = Strata._shm_unique_name("f4am2")
        proj_dir = normpath(joinpath(@__DIR__, ".."))
        jcmd = Base.julia_cmd()
        jexe = jcmd.exec[1]
        jflags_mt = String[]
        skip_next = false
        for a in jcmd.exec[2:end]
            if skip_next
                skip_next = false
                continue
            end
            (startswith(a, "--startup-file") || startswith(a, "--project") || startswith(a, "--threads=")) && continue
            if a == "-t" || a == "--threads"
                skip_next = true
                continue
            end
            startswith(a, "-t") && continue
            push!(jflags_mt, a)
        end
        mt_f4a_script = """
        using Test, Strata
        function _run_f4a_mt()
            spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8, log_cap_bytes = 256, cmd_ring_cap = 8)
            host1 = shm_create($(repr(mt_name_1)), spec)
            try
                # 1. Torn (r0 == m == 2) resolving mid-retry after >64 iterations sleep backoff
                Strata._shm_atomic_store!(host1.base_ptr, Strata.SHM_OFF_HOST_READ_SLOT, UInt64(3))
                Strata._shm_atomic_store!(host1.base_ptr, Strata.SHM_OFF_TRIPLE_STATE, (UInt64(42) << 2) | UInt64(2))
                t_fix = Threads.@spawn begin
                    Strata._shm_sleep_us(UInt32(5_000))
                    Strata._shm_atomic_store!(host1.base_ptr, Strata.SHM_OFF_HOST_READ_SLOT, UInt64(1))
                end
                w_torn = shm_attach($(repr(mt_name_1)))
                wait(t_fix)
                ok_torn = (w_torn.write_idx == Int32(2)) && (w_torn.prod_seq == UInt64(42))
                shm_close!(w_torn)
                ok_torn || error("torn retry failed")
            finally
                shm_close!(host1)
            end

            host = shm_create($(repr(mt_name_2)), spec)
            try
                # 2. Concurrent shm_publish! vs shm_acquire! (hits b.cons_seq != cur_seq upgrade path)
                w_stress = shm_attach($(repr(mt_name_2)))
                stop_w = Threads.Atomic{Bool}(false)
                t_pub = Threads.@spawn begin
                    for _ in 1:40_000
                        stop_w[] && break
                        shm_publish!(w_stress)
                    end
                end
                for _ in 1:40_000
                    shm_acquire!(host)
                end
                stop_w[] = true
                wait(t_pub)
                shm_acquire!(host)
                final_seq = (Strata._shm_atomic_load(host.base_ptr, Strata.SHM_OFF_TRIPLE_STATE) >> 2) & Strata._SHM_SEQ_MASK
                final_seq == w_stress.prod_seq || error("seq mismatch after concurrent acquire: \$final_seq != \$(w_stress.prod_seq)")
                shm_close!(w_stress)

                # 3. Concurrent shm_acquire! on Thread 1 vs shm_attach on Thread 2
                w_pre = shm_attach($(repr(mt_name_2)))
                for round in 1:20
                    shm_publish!(w_pre)
                    t_acq = Threads.@spawn shm_acquire!(host)
                    w_rec = shm_attach($(repr(mt_name_2)))
                    wait(t_acq)
                    w_rec.write_idx != host.read_idx || error("concurrent attach collided with host.read_idx on round \$round")
                    w_rec.prod_seq == w_pre.prod_seq || error("concurrent attach seq mismatch on round \$round")
                    shm_close!(w_rec)
                end
                shm_close!(w_pre)
                return true
            finally
                shm_close!(host)
            end
        end
        exit(_run_f4a_mt() ? 0 : 1)
        """
        @test success(`$jexe $jflags_mt -t 2 --startup-file=no --project=$proj_dir -e $mt_f4a_script`)
    end

    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(compute_shm_layout, (ShmSpec,))
        assert_zero_dynamic_dispatch(shm_validate_header, (UInt64, UInt64, UInt64, ShmSpec))
        assert_zero_dynamic_dispatch(shm_is_alive, (UInt64, UInt64, UInt64))
        assert_zero_dynamic_dispatch(Strata._shm_recover_worker_slot, (UInt64, UInt64))
        assert_zero_dynamic_dispatch(shm_acquire!, (ShmBridge,))
        assert_zero_dynamic_dispatch(shm_publish!, (ShmBridge,))
        assert_zero_dynamic_dispatch(shm_send_cmd!, (ShmBridge, ShmCommand))
        assert_zero_dynamic_dispatch(shm_poll_cmd!, (ShmBridge,))
        assert_zero_dynamic_dispatch(shm_drain_logs!, (ShmBridge, LogBuffer))
    end
end
