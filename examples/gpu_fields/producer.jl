module HeatExperiment
# Standalone two-thread experiment. No tasks or timers in the rendering loop.
using Strata
include("grid.jl")
include("handoff.jl")
using .ScalarFields, .FieldHandoff

include("heat.jl")

# Wall clock scheduling is confined to this standalone harness.
function wait_for_tick(start, tick, hz)
    delay = tick / hz - (time_ns() - start) * 1e-9
    delay > 0 && sleep(delay)
end

function produce!(stream, history, hz, start)
    x, y, a, b = plate(320, 180)
    for i in eachindex(history)
        wait_for_tick(start, i, hz)
        i == hz ÷ 4 && sleep(0.05)  # stalled solver
        if i == hz ÷ 2
            x, y, a, b = plate(257, 129) # restart with a different discretization
        end
        heat_step!(b, a)
        a, b = b, a
        # Record independently of the display before handing off this grid.
        history[i] = sum(a)
        submit!(stream, a, x, y, "K") == i || error("publication order")
    end
end

function exercise(hz)
    x, y, a, _ = plate(320, 180)
    stream = FieldStream(GridSnapshot(x, y, "K", a))
    history = zeros(Float32, hz)
    counts = DisplayCounts()
    function inspect(grid, seq, fresh)
        checksum = sum(grid.samples)
        # Hold the slot through a delayed upload even if the producer laps us.
        fresh && seq <= hz ÷ 3 && sleep(0.02)
        sum(grid.samples) == checksum || error("torn read")
        seq == 0 || checksum == history[Int(seq)] || error("wrong generation")
        size(grid.samples) == (grid.x.count, grid.y.count) || error("wrong shape")
        return seq
    end
    start = time_ns()
    writer = Threads.@spawn produce!(stream, history, hz, start)
    for i in 1:60
        wait_for_tick(start, i, 60)
        present!(inspect, stream, counts)
    end
    fetch(writer)
    present!(inspect, stream, counts) == hz || error("final publication lost")
    counts.displayed + counts.superseded == hz || error("accounting mismatch")
    counts.displayed + counts.repeated == 61 || error("frame count mismatch")
    all(>(0), history) || error("missing recording")
    println(hz, " Hz  displayed=", counts.displayed, "  repeated=", counts.repeated,
            "  superseded=", counts.superseded, "  recorded=", length(history))
end

if abspath(PROGRAM_FILE) == @__FILE__
    Threads.nthreads() >= 2 || error("Run with --threads=2")
    for hz in (0, 10, 60, 120)
        exercise(hz)
    end
end
end
