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
