include("pass.jl")
using Test

# Single-threaded simulation of a producer and display sharing a latest-value
# mailbox. Only swap buffers after the last sample has been written.
mutable struct Snapshots
    current::Matrix{Float32}
    staging::Matrix{Float32}
    generation::Int
    displayed::Int
end

function Snapshots(w,h)
    w > 0 && h > 0 || throw(ArgumentError("grid dimensions must be positive"))
    return Snapshots(zeros(Float32,w,h), zeros(Float32,w,h), 0, -1)
end

function commit_grid!(s::Snapshots)
    s.current, s.staging = s.staging, s.current
    s.generation += 1
    return nothing
end

# Use an exactly representable value for every sample in one solver step.
marker(i) = Float32(i % 256) / 256f0

function produce!(s::Snapshots)
    fill!(s.staging,marker(s.generation+1))
    commit_grid!(s)
end

function upload_latest!(pass, s)
    s.displayed == s.generation && return false
    publish!(pass,s.current) || error("grid upload unavailable")
    s.displayed = s.generation
    return true
end

function check_integrity!(s)
    z = marker(s.generation)
    for v in s.current
        v == z || error("mixed solver generations")
    end
end

function display!(pass, s, list, image, amplitude)
    uploaded = upload_latest!(pass,s)
    render_field!(pass,list,image,amplitude) || error("field pass unavailable")
    execute!(pass.backend,list,rgba(0,0,0))
    ccall(pass.backend.procs.glFinish,Cvoid,())
    return uploaded
end

function simulate(pass, hz, list, image)
    s = Snapshots(1024,1024)
    # Prime the initial state and warm both the upload and reuse paths.
    @test display!(pass,s,list,image,1f0)
    @test !display!(pass,s,list,image,0f0)
    shown = 0
    uploaded = Float64[]
    reused = Float64[]
    for frame in 1:60
        while s.generation < fld(frame*hz,60)
            produce!(s)
        end
        check_integrity!(s)
        before = s.displayed
        start = time_ns()
        alloc = @allocated display!(pass,s,list,image,cospi(frame/30f0))
        elapsed = (time_ns()-start)/1e6
        @test alloc == 0
        @test s.displayed == fld(frame*hz,60)
        if s.displayed != before
            shown += 1
            push!(uploaded,elapsed)
        else
            push!(reused,elapsed)
        end
    end
    @test s.generation == hz
    @test shown == min(hz,60)
    println((;hz,produced=s.generation,shown,superseded=s.generation-shown,
             repeated=60-shown,bytes=shown*sizeof(s.current),
             upload_frames_ms=timings(uploaded),reuse_frames_ms=timings(reused)))
end

function timings(times)
    isempty(times) && return nothing
    sort!(times)
    n = length(times)
    return (median=times[cld(n,2)], p95=times[cld(95n,100)])
end

# Synchronize upload alone in a separate loop to avoid adding a second
# synchronization point to the frame measurements.
function measure_upload(pass)
    s = Snapshots(1024,1024)
    times = Float64[]
    for i in 1:80
        produce!(s)
        t0 = time_ns()
        uploaded = upload_latest!(pass,s)
        ccall(pass.backend.procs.glFinish,Cvoid,())
        elapsed = (time_ns()-t0)/1e6
        @test uploaded
        i > 20 && push!(times,elapsed)
    end
    println("Upload alone (ms) ", timings(times))
end

function checks(g)
    pass = FieldPass(g,shader("heat.frag"))
    try
        image = Texture2D(1024,1024)
        list = DrawList(32)
        draw!(list,Rect(0,0,1024,1024),image)
        measure_upload(pass)
        for hz in (0,10,60,120)
            simulate(pass,hz,list,image)
        end
        # A fresh producer must publish even if its initial sequence is zero.
        for (w,h) in ((256,128),(512,512),(512,512))
            s = Snapshots(w,h)
            @test upload_latest!(pass,s)
            k = length(s.current) ÷ 2
            fill!(view(s.staging,1:k),marker(1))
            @test !upload_latest!(pass,s)
            @test all(iszero,s.current)
            fill!(view(s.staging,k+1:length(s.staging)),marker(1))
            commit_grid!(s)
            @test upload_latest!(pass,s)
            @test all(==(marker(1)),s.current)
            @test (pass.width,pass.height) == (w,h)
        end
    finally
        close(pass)
    end
end

@testset "Solver update cadence" begin
    atlas = S._load_app_atlas(AppConfig())
    g = gl_create_backend("Solver cadence",1024,1024,atlas;hidden=true,vsync=false)
    try
        checks(g)
    finally
        gl_destroy!(g)
    end
end
