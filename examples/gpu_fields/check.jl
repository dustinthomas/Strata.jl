include("pass.jl")
using Test

# Standing wave on a rectangular membrane. One million samples, varying
# amplitude. The samples stay resident between solver updates.
function modegrid(w, h)
    return Float32[sinpi(3*(x-.5)/w)*sinpi(2*(y-.5)/h) for x in 1:w, y in 1:h]
end

function colorize!(image, grid, amplitude)
    pixels = image.pixels
    @assert length(pixels) == length(grid)
    # Generated samples and amplitude are finite and bounded by one.
    @inbounds @simd for i in eachindex(grid)
        z = clamp(grid[i]*amplitude, -1f0, 1f0)
        t = abs(z)
        r = ifelse(z < 0, .1f0, 1f0)
        g = ifelse(z < 0, .82f0, .58f0)
        b = ifelse(z < 0, 1f0, .17f0)
        red = unsafe_trunc(UInt32, 0.5f0 + 255f0*(.08f0 + t*(r-.08f0)))
        green = unsafe_trunc(UInt32, 0.5f0 + 255f0*(.115f0 + t*(g-.115f0)))
        blue = unsafe_trunc(UInt32, 0.5f0 + 255f0*(.19f0 + t*(b-.19f0)))
        pixels[i] = 0xff000000 | (red << 16) | (green << 8) | blue
    end
    texture_mark_dirty!(image)
end

function frame!(pass, list, tex, grid, amplitude, mode)
    g = pass.backend
    mode == :stream && @assert publish!(pass,grid)
    if mode == :cpu
        colorize!(tex,grid,amplitude)
    elseif mode != :cached
        @assert render_field!(pass,list,tex,amplitude)
    end
    execute!(g,list,rgba(6,12,22))
    ccall(g.procs.glFinish,Cvoid,())
end

function matches(a,b)
    length(a) == length(b) || return false
    for i in eachindex(a), shift in (0,8,16,24)
        abs(Int((a[i] >> shift) & 255)-Int((b[i] >> shift) & 255)) <= 2 || return false
    end
    return true
end

function orbit_cpu!(tex,phase)
    sn, cs = sincos(phase)
    w, h = Int(tex.width), Int(tex.height)
    for y in 1:h, x in 1:w
        u, v = (x-.5f0)/w, (y-.5f0)/h
        a, b = (u-.32f0)*5f0, (v-.5f0)*2.5f0
        d = a*a+b*b
        route = clamp(1f0-abs(v-(.6f0-.32f0*u))*60f0,0f0,1f0)
        light = a*sn - b*.4f0 + sqrt(max(0f0,1f0-d))*cs
        z = d<1f0 ? .2f0+.72f0*max(0f0,light) : .02f0+.8f0*route
        tex.pixels[(y-1)*w+x] = rgba(round(Int,102z),round(Int,178.5f0z),round(Int,255z)).argb
    end
    texture_mark_dirty!(tex)
end

function compare!(g, atlas, out)
    pass = FieldPass(g,shader("heat.frag"))
    @test pass !== nothing
    @test FieldPass(g,"#version 330 core\ninvalid") === nothing
    try
        for (w,h) in ((256,128),(1024,1024))
            grid = modegrid(w,h)
            tex = Texture2D(w,h)
            list = DrawList(256)
            @test !render_field!(pass,list,tex,1f0)
            @test publish!(pass,grid)
            if w == 1024
                draw!(list,Rect(0,0,1,1),Texture2D(1,1))
            end
            set_clip!(list,0f0,0f0,1024f0,w==256 ? 990f0 : 1024f0)
            draw!(list,Rect(0,0,1024,1024),tex)
            draw_sdf_text!(list,atlas,20f0,18f0,"Displacement   /   Mode (3, 2)",22f0,rgba(255,255,255))
            pixels = zeros(UInt32,1024^2)
            reference = similar(pixels)
            for mode in (:cpu,:resident,:stream,:cached)
                times = Float64[]
                for i in 1:80
                    amplitude = i/80f0
                    start = time_ns()
                    alloc = @allocated frame!(pass,list,tex,grid,amplitude,mode)
                    elapsed = time_ns()-start
                    i <= 20 && continue
                    @assert alloc == 0
                    push!(times,elapsed/1e6)
                end
                sort!(times)
                println((w,h,mode,times[30],times[57]))
                @test S.dev_capture_frame_png!(g,pixels,joinpath(out,"$w-$mode.png"))
                if mode == :cpu
                    copyto!(reference,pixels)
                else
                    @test matches(reference,pixels)
                end
            end
            # Return to normal upload. Invalidate the rendered version first.
            colorize!(tex,grid,-1f0)
            execute!(g,list,rgba(6,12,22))
            @test S.dev_capture_frame_png!(g,pixels,joinpath(out,"$w-fallback.png"))
            @test !matches(reference,pixels)
        end
    finally
        close(pass)
        close(pass)
    end
    @test !publish!(pass,modegrid(4,4))
    orbit = FieldPass(g,shader("orbit.frag"))
    try
        list = DrawList(64)
        tex = Texture2D(512,256)
        draw!(list,Rect(0,0,512,256),tex)
        @test render_field!(orbit,list,tex,1f0)
        execute!(g,list,rgba(0,0,0))
        pixels = UInt32[]
        @test S.dev_capture_frame_png!(g,pixels,joinpath(out,"orbit.png"))
        orbit_cpu!(tex,1f0)
        execute!(g,list,rgba(0,0,0))
        reference = UInt32[]
        @test S.gl_read_framebuffer!(g,reference)
        @test matches(reference,pixels)
    finally
        close(orbit)
    end
end

@testset "Experimental field passes" begin
    atlas = S._load_app_atlas(AppConfig())
    for i in 1:2
        out = joinpath("build","fields-$i")
        mkpath(out)
        g = gl_create_backend("Fields",1024,1024,atlas;hidden=true,vsync=false)
        try
            compare!(g,atlas,out)
        finally
            gl_destroy!(g)
        end
    end
end
