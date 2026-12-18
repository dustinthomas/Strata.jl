mutable struct _StressPayload
    id::Int64
    vals::Vector{Int64}
    checksum::Int64
end

@testset "SnapshotBridge{T} Lock-Free Triple Buffer (M2-S1)" begin
    @testset "Single-threaded lifecycle & burst coalescing" begin
        b = SnapshotBridge(
            _StressPayload(0, zeros(Int64, 8), 0),
            _StressPayload(0, zeros(Int64, 8), 0),
            _StressPayload(0, zeros(Int64, 8), 0),
        )
        snap0, seq0, upd0 = acquire_latest!(b)
        @test !upd0
        @test seq0 == UInt64(0)
        @test snapshot_seq(b) == UInt64(0)
        @test snap0 === reader_buffer(b)

        # Single publish -> acquire -> repeat idle
        w = writer_buffer(b)
        w.id = 1
        seq1 = publish!(b)
        @test seq1 == UInt64(1)
        snap1, got_seq1, upd1 = acquire_latest!(b)
        @test upd1
        @test got_seq1 == UInt64(1)
        @test snap1.id == 1
        @test snapshot_seq(b) == UInt64(1)

        _, got_seq1b, upd1b = acquire_latest!(b)
        @test !upd1b
        @test got_seq1b == UInt64(1)

        # Burst of 5 publishes coalesces cleanly to latest without touching reader slot
        for k in 2:6
            wk = writer_buffer(b)
            @test wk !== snap1
            wk.id = k
            publish!(b)
        end
        snap6, got_seq6, upd6 = acquire_latest!(b)
        @test upd6
        @test got_seq6 == UInt64(6)
        @test snap6.id == 6
    end

    @testset "Concurrent SPSC stress test (5,000 publishes, zero torn reads)" begin
        b = SnapshotBridge(
            _StressPayload(0, zeros(Int64, 16), 0),
            _StressPayload(0, zeros(Int64, 16), 0),
            _StressPayload(0, zeros(Int64, 16), 0),
        )
        done = Threads.Atomic{Bool}(false)
        n_pub = 5000

        prod = Threads.@spawn begin
            for id in 1:n_pub
                w = writer_buffer(b)
                w.id = Int64(id)
                csum = Int64(0)
                @inbounds for k in 1:16
                    v = Int64(id) * Int64(7) + Int64(k)
                    w.vals[k] = v
                    csum += v
                end
                w.checksum = csum
                publish!(b)
            end
            done[] = true
        end

        last_seq = UInt64(0)
        last_id = Int64(0)
        torn = 0
        acquired = 0
        while true
            was_done = done[]
            snap, seq, upd = acquire_latest!(b)
            if upd
                acquired += 1
                if seq <= last_seq || snap.id < last_id
                    torn += 1
                end
                expected_csum = Int64(0)
                @inbounds for k in 1:16
                    v = snap.vals[k]
                    if v != snap.id * Int64(7) + Int64(k)
                        torn += 1
                    end
                    expected_csum += v
                end
                if snap.checksum != expected_csum
                    torn += 1
                end
                last_seq = seq
                last_id = snap.id
            elseif was_done
                break
            else
                yield()
            end
        end
        wait(prod)
        @test torn == 0
        @test last_seq == UInt64(n_pub)
        @test last_id == Int64(n_pub)
        @test acquired >= 1
    end

    @testset "Zero allocations & zero dynamic dispatch on SnapshotBridge{T}" begin
        b = SnapshotBridge(() -> _StressPayload(0, zeros(Int64, 4), 0))
        @test b.slots[1] !== b.slots[2] && b.slots[2] !== b.slots[3]
        # Warmup
        writer_buffer(b); publish!(b); acquire_latest!(b); acquire_latest!(b); reader_buffer(b); snapshot_seq(b)
        @test (@allocated writer_buffer(b)) == 0
        @test (@allocated reader_buffer(b)) == 0
        @test (@allocated snapshot_seq(b)) == 0
        @test (@allocated publish!(b)) == 0
        @test (@allocated acquire_latest!(b)) == 0 # updated == true path
        @test (@allocated acquire_latest!(b)) == 0 # updated == false path

        TBridge = SnapshotBridge{_StressPayload}
        assert_zero_dynamic_dispatch(writer_buffer, (TBridge,))
        assert_zero_dynamic_dispatch(reader_buffer, (TBridge,))
        assert_zero_dynamic_dispatch(snapshot_seq, (TBridge,))
        assert_zero_dynamic_dispatch(publish!, (TBridge,))
        assert_zero_dynamic_dispatch(acquire_latest!, (TBridge,))
    end
end

include(joinpath(@__DIR__, "..", "examples", "gpu_fields", "producer.jl"))

@testset "Bounded field handoff and independent recording" begin
    H = HeatExperiment
    x, y, a, b = H.plate(7, 5)
    H.heat_step!(b, a)
    @test b[2, 3] == 309f0
    @test b[3, 3] == 293f0
    @test b[1, 3] == 373f0
    @test (@allocated HeatExperiment.heat_step!(b, a)) == 0

    for hz in (0, 10, 60, 120)
        field = H.GridSnapshot(x, y, "K", a)
        stream, counts = H.FieldStream(field), H.DisplayCounts()
        recorded = Float32[]
        for frame in 1:60
            target = fld(frame * hz, 60)
            while length(recorded) < target
                marker = Float32(length(recorded) + 1)
                push!(recorded, marker)
                @test H.submit!(stream, fill!(b, marker), x, y, "K") == length(recorded)
                fill!(b, NaN32)
            end
            H.present!(stream, counts) do held, seq, fresh
                @test seq == target
                @test held !== field
                if seq > 0
                    @test all(==(recorded[Int(seq)]), held.samples)
                end
            end
        end
        @test counts.displayed == min(hz, 60)
        @test counts.repeated == max(60 - hz, 0)
        @test counts.superseded == max(hz - 60, 0)
        @test length(recorded) == hz
    end

    stream = H.FieldStream(H.GridSnapshot(x, y, "K", a))
    fill!(b, 10f0)
    counts = H.DisplayCounts()
    @test (@allocated HeatExperiment.submit!(stream, b, x, y, "K")) == 0
    # Advance the writer many times while the reader holds its first slot.
    new_x, new_y, c, _ = H.plate(9, 6)
    H.present!(stream, counts) do held, seq, fresh
        @test fresh && seq == 1
        before = copy(held.samples)
        producer = Threads.@spawn begin
            for i in 2:100
                HeatExperiment.submit!(stream, fill!(c, Float32(i)), new_x, new_y, "Pa")
            end
        end
        fetch(producer)
        @test isequal(held.samples, before)
        @test held.unit == "K"
    end
    function read_marker(held, seq, fresh)
        return held.samples[1]
    end
    @test H.present!(read_marker, stream, counts) == 100
    @test counts.superseded == 98
    @test (@allocated HeatExperiment.present!(read_marker, stream, counts)) == 0
    H.present!(stream, counts) do held, seq, fresh
        @test !fresh && seq == 100 && held.unit == "Pa"
        @test size(held.samples) == (9, 6)
    end
end
