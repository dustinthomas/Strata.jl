using Test
using Strata

include(joinpath(@__DIR__, "..", "examples", "grpc_shm_viewer", "frame_reader.jl"))
include(joinpath(@__DIR__, "..", "examples", "grpc_shm_viewer", "julia_worker_example.jl"))

function _test_grpc_poll_alloc(host::ShmBridge, stats::GrpcFrameStats)::Int
    return @allocated poll_grpc_frame!(host, stats)
end

@testset "gRPC + ShmBridge frame reader (in-memory, 0 B/frame)" begin
    spec = ShmSpec(
        ; n_scalars = 4,
        n_series = 1,
        series_len = 64,
        tex_w = 16,
        tex_h = 16,
        log_cap_bytes = 256,
        cmd_ring_cap = 8,
    )
    host, worker = shm_create_inmemory(spec)
    try
        stats = GrpcFrameStats()
        @test poll_grpc_frame!(host, stats) == false
        @test stats.frames_received == 0
        @test stats.frames_dropped == 0

        # Worker publishes frame seq=1
        sc = shm_writer_scalars(worker)
        xs = shm_writer_xs(worker)
        ys = shm_writer_ys(worker, 1)
        tex = shm_writer_texture(worker)
        sc[1] = 1.0
        sc[2] = 0.25
        sc[3] = 64.0
        sc[4] = 0.5
        for i in 1:64
            xs[i] = Float64(i - 1)
            ys[i] = sin(0.1 * Float64(i))
        end
        fill!(tex.pixels, UInt32(0xff112233))
        shm_writer_set_meta!(worker, 0.25, Int64(1), Int32(64), Int32(1))
        shm_publish!(worker)

        @test poll_grpc_frame!(host, stats) == true
        @test stats.frames_received == 1
        @test stats.frames_dropped == 0
        @test stats.last_seq == 1
        @test stats.last_sim_time == 0.25
        @test stats.last_valid_len == 64
        @test stats.last_tex_valid == 1
        @test shm_reader_scalars(host)[1] == 1.0
        @test shm_reader_ys(host, 1)[10] ≈ sin(1.0)
        @test shm_reader_texture(host).pixels[1] == UInt32(0xff112233)

        # Worker skips seq 2 and 3, publishes seq 4 -> 2 dropped
        shm_writer_set_meta!(worker, 1.0, Int64(4), Int32(64), Int32(1))
        shm_publish!(worker)
        @test poll_grpc_frame!(host, stats) == true
        @test stats.frames_received == 2
        @test stats.frames_dropped == 2
        @test stats.last_seq == 4

        # Zero-allocation check after warmup in a function barrier (both active and idle branches)
        shm_writer_set_meta!(worker, 1.25, Int64(5), Int32(64), Int32(1))
        shm_publish!(worker)
        @test _test_grpc_poll_alloc(host, stats) == 0
        @test _test_grpc_poll_alloc(host, stats) == 0
        @test stats.frames_received == 3
        @test stats.frames_dropped == 2
    finally
        shm_close!(worker)
        shm_close!(host)
    end
end

@testset "gRPC + ShmBridge Julia-only worker example" begin
    spec = ShmSpec(
        ; n_scalars = 4,
        n_series = 1,
        series_len = 64,
        tex_w = 16,
        tex_h = 16,
        log_cap_bytes = 256,
        cmd_ring_cap = 8,
    )
    host, worker = shm_create_inmemory(spec)
    try
        stats = GrpcFrameStats()
        seq = publish_julia_worker_frame!(worker, Int64(1), 0.5)
        @test seq == UInt64(1)
        @test poll_grpc_frame!(host, stats) == true
        @test stats.frames_received == 1
        @test stats.last_seq == 1
        @test stats.last_valid_len == 64
        @test stats.last_tex_valid == 1
        @test shm_reader_scalars(host)[1] == 1.0
        @test shm_reader_scalars(host)[3] == 64.0
        @test (shm_reader_texture(host).pixels[1] >> 24) == UInt32(0xff)
    finally
        shm_close!(worker)
        shm_close!(host)
    end
end

@testset "gRPC + ShmBridge guide excerpts stay in sync with source" begin
    root = normpath(joinpath(@__DIR__, ".."))
    guide_path = joinpath(root, "docs", "src", "guides", "grpc_shm_trim.md")
    lines = readlines(guide_path)
    excerpts_checked = 0
    i = 1
    while i <= length(lines)
        m = match(r"^<!--\s*excerpt:\s*([^:\s]+):(\d+)-(\d+)\s*-->$", strip(lines[i]))
        if m !== nothing
            rel_path = String(m.captures[1])
            s_line = parse(Int, m.captures[2])
            e_line = parse(Int, m.captures[3])
            j = i + 1
            if j <= length(lines) && strip(lines[j]) == "```"
                j += 1
            end
            while j <= length(lines) && isempty(strip(lines[j]))
                j += 1
            end
            @test j <= length(lines) && startswith(strip(lines[j]), "```")
            k = j + 1
            while k <= length(lines) && strip(lines[k]) != "```"
                k += 1
            end
            @test k <= length(lines)
            doc_block = lines[(j + 1):(k - 1)]
            src_lines = readlines(joinpath(root, rel_path))
            @test 1 <= s_line <= e_line <= length(src_lines)
            @test doc_block == src_lines[s_line:e_line]
            excerpts_checked += 1
            i = k + 1
            continue
        end
        i += 1
    end
    @test excerpts_checked >= 6
end

@testset "gRPC + ShmBridge viewer --frames= headless timing resolution" begin
    base = AppConfig(frames = 20, backend = BACKEND_GL)

    # --frames=10 + --seconds=2.5 must preserve frames=10 and pace at 250ms/frame
    args_eq = String["--headless", "--backend=cpu", "--seconds=2.5", "--frames=10"]
    _, sec_eq = _gv_parse_flags(args_eq)
    cfg_eq, pace_eq = _gv_resolve_headless_timing(parse_app_args(base, args_eq), args_eq, sec_eq)
    @test cfg_eq.frames == 10
    @test pace_eq == UInt32(250_000)

    # --seconds=2.5 without --frames= must compute 250 frames at 10ms/frame
    args_sec = String["--headless", "--backend=cpu", "--seconds=2.5"]
    _, sec_only = _gv_parse_flags(args_sec)
    cfg_sec, pace_sec = _gv_resolve_headless_timing(parse_app_args(base, args_sec), args_sec, sec_only)
    @test cfg_sec.frames == 250
    @test pace_sec == UInt32(10_000)

    # Space-separated --frames 10 is not parsed by parse_app_args -> treated as absent
    args_sp = String["--headless", "--backend=cpu", "--seconds=2.5", "--frames", "10"]
    _, sec_sp = _gv_parse_flags(args_sp)
    cfg_sp, pace_sp = _gv_resolve_headless_timing(parse_app_args(base, args_sp), args_sp, sec_sp)
    @test cfg_sp.frames == 250
    @test pace_sp == UInt32(10_000)
end
